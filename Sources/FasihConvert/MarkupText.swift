import Foundation

/// The text of an XML or HTML document, read leniently (a web page or an e-book chapter need not be well formed): tags
/// mark paragraphs, tabs and line breaks, some elements are skipped with all they hold, and entities are decoded.
/// Fasih 2.2 does this with regular expressions (`_xml_paragraphs`) and Python's `HTMLParser`.
struct MarkupText {
    /// Elements that end a paragraph (and begin one, with `blockStarts`): a line ends there unless it just did, so
    /// blocks inside blocks make no empty lines.
    var blocks: Set<String> = []
    /// Whether a block's start also ends the line before it (HTML, where text may stand between blocks).
    var blockStarts = false
    /// Elements skipped with their content.
    var skipped: Set<String> = []
    /// Elements whose content is raw text up to their end tag (HTML's script and style).
    var raw: Set<String> = []
    /// When set, text counts only inside these elements (Word's `w:t`).
    var textOnlyIn: Set<String>?
    var tabs: Set<String> = []
    var breaks: Set<String> = []
    /// An element standing for spaces, and the attribute giving how many (OpenDocument's `text:s`, `text:c`).
    var spaces: (element: String, count: String)?
    /// Elements whose start ends what is skipped so far (HTML's body, when a head is not closed).
    var resets: Set<String> = []
    /// Elements inside which white space is kept as written (HTML's pre); elsewhere, when `collapse` is on, runs of white
    /// space, line ends included, are one space, as browsers and e-book readers show them.
    var preformatted: Set<String> = []
    var collapse = true
    /// Element names compared without case (HTML).
    var ignoreCase = false

    /// The document's text: paragraphs on lines of their own.
    func text(_ source: String) -> String {
        var out = ""
        out.reserveCapacity(source.utf8.count / 2)
        var skipStack: [String] = []
        var textDepth = 0
        var preDepth = 0
        let s = Array(source.utf8)
        let n = s.count
        var i = 0
        var pendingSpace = false

        func emitText(_ bytes: ArraySlice<UInt8>, decode: Bool) {
            guard skipStack.isEmpty, textOnlyIn == nil || textDepth > 0 else { return }
            var t = String(decoding: bytes, as: UTF8.self)
            if decode { t = Self.decodeEntities(t) }
            if collapse && preDepth == 0 {
                var collapsed = ""
                collapsed.reserveCapacity(t.utf8.count)
                for c in t.unicodeScalars {
                    if c.properties.isWhitespace && c != "\u{00A0}" {
                        pendingSpace = true
                        continue
                    }
                    if pendingSpace {
                        // one space between words; none at the start of a line
                        if let last = collapsed.unicodeScalars.last ?? out.unicodeScalars.last, last != "\n", last != "\t", last != " " {
                            collapsed.append(" ")
                        }
                        pendingSpace = false
                    }
                    collapsed.unicodeScalars.append(c)
                }
                out += collapsed
            } else {
                out += t
            }
        }
        func emit(_ c: String) {
            guard skipStack.isEmpty else { return }
            out += c
            pendingSpace = false
        }
        /// The end of a paragraph: a line end, unless the text is empty or a line just ended.
        func endLine() {
            guard skipStack.isEmpty else { return }
            pendingSpace = false
            if let last = out.unicodeScalars.last, last != "\n" { out += "\n" }
        }

        while i < n {
            if s[i] != UInt8(ascii: "<") {
                var j = i
                while j < n && s[j] != UInt8(ascii: "<") { j += 1 }
                emitText(s[i..<j], decode: true)
                i = j
                continue
            }
            // comments, CDATA, declarations and processing instructions
            if Self.starts(s, i, "<!--") {
                i = Self.find(s, i + 4, "-->").map { $0 + 3 } ?? n
                continue
            }
            if Self.starts(s, i, "<![CDATA[") {
                let end = Self.find(s, i + 9, "]]>") ?? n
                emitText(s[(i + 9)..<end], decode: false)
                i = min(n, end + 3)
                continue
            }
            if i + 1 < n && (s[i + 1] == UInt8(ascii: "!") || s[i + 1] == UInt8(ascii: "?")) {
                i = Self.findByte(s, i + 2, UInt8(ascii: ">")).map { $0 + 1 } ?? n
                continue
            }
            // a tag: <name attributes>, </name>, <name/>
            var j = i + 1
            let closing = j < n && s[j] == UInt8(ascii: "/")
            if closing { j += 1 }
            let nameStart = j
            while j < n, Self.isNameByte(s[j]) { j += 1 }
            if j == nameStart {
                // not a tag ("a < b")
                emitText(s[i..<(i + 1)], decode: false)
                i += 1
                continue
            }
            var name = String(decoding: s[nameStart..<j], as: UTF8.self)
            if ignoreCase { name = name.lowercased() }
            // the rest of the tag, quotes respected
            var quote: UInt8 = 0
            let attrStart = j
            while j < n {
                let b = s[j]
                if quote != 0 {
                    if b == quote { quote = 0 }
                } else if b == UInt8(ascii: "\"") || b == UInt8(ascii: "'") {
                    quote = b
                } else if b == UInt8(ascii: ">") {
                    break
                }
                j += 1
            }
            let selfClosing = j > attrStart && s[j - 1] == UInt8(ascii: "/")
            let attributes = s[attrStart..<min(j, n)]
            i = min(n, j + 1)

            if closing {
                if let k = skipStack.lastIndex(of: name) {
                    skipStack.removeSubrange(k...)
                    continue
                }
                if !skipStack.isEmpty { continue }
                if textOnlyIn?.contains(name) == true { textDepth = max(0, textDepth - 1) }
                if preformatted.contains(name) { preDepth = max(0, preDepth - 1) }
                if blocks.contains(name) { endLine() }
                continue
            }
            if resets.contains(name) { skipStack.removeAll() }
            if raw.contains(name) && !selfClosing {
                // up to its end tag, unread
                let end = Self.findEndTag(s, i, name) ?? n
                i = end
                continue
            }
            if skipped.contains(name) {
                if !selfClosing { skipStack.append(name) }
                continue
            }
            if !skipStack.isEmpty { continue }
            if blocks.contains(name) && (blockStarts || selfClosing) { endLine() }
            if tabs.contains(name) { emit("\t") }
            if breaks.contains(name) { emit("\n") }
            if let sp = spaces, name == sp.element {
                let count = Self.attribute(sp.count, in: attributes).flatMap { Int($0) } ?? 1
                emit(String(repeating: " ", count: max(1, min(count, 1000))))
            }
            if !selfClosing {
                if textOnlyIn?.contains(name) == true { textDepth += 1 }
                if preformatted.contains(name) { preDepth += 1 }
            }
        }
        return out
    }

    // MARK: - bytes

    static func isNameByte(_ b: UInt8) -> Bool {
        (b >= 0x61 && b <= 0x7A) || (b >= 0x41 && b <= 0x5A) || (b >= 0x30 && b <= 0x39)
            || b == UInt8(ascii: ":") || b == UInt8(ascii: "_") || b == UInt8(ascii: "-") || b == UInt8(ascii: ".") || b >= 0x80
    }

    static func starts(_ s: [UInt8], _ i: Int, _ prefix: String) -> Bool {
        let p = Array(prefix.utf8)
        guard i + p.count <= s.count else { return false }
        for k in 0..<p.count where s[i + k] != p[k] { return false }
        return true
    }

    static func find(_ s: [UInt8], _ from: Int, _ needle: String) -> Int? {
        let p = Array(needle.utf8)
        guard !p.isEmpty, s.count >= p.count else { return nil }
        var i = from
        while i <= s.count - p.count {
            if s[i] == p[0] && starts(s, i, needle) { return i }
            i += 1
        }
        return nil
    }

    static func findByte(_ s: [UInt8], _ from: Int, _ b: UInt8) -> Int? {
        var i = from
        while i < s.count {
            if s[i] == b { return i }
            i += 1
        }
        return nil
    }

    /// Where `</name` starts from `from` on, without case (raw text elements are HTML's).
    static func findEndTag(_ s: [UInt8], _ from: Int, _ name: String) -> Int? {
        let p = Array(("</" + name).lowercased().utf8)
        var i = from
        while i + p.count <= s.count {
            if s[i] == UInt8(ascii: "<") {
                var match = true
                for k in 0..<p.count {
                    var b = s[i + k]
                    if b >= 0x41 && b <= 0x5A { b += 0x20 }
                    if b != p[k] { match = false; break }
                }
                if match { return i }
            }
            i += 1
        }
        return nil
    }

    // MARK: - attributes

    /// The value of attribute `name` in a tag's attribute text, entities decoded.
    static func attribute(_ name: String, in tag: ArraySlice<UInt8>) -> String? {
        attributes(of: tag)[name.lowercased()]
    }

    /// The attributes of a tag (names in lowercase).
    static func attributes(of bytes: ArraySlice<UInt8>) -> [String: String] {
        var out: [String: String] = [:]
        let s = Array(bytes)
        var i = 0
        while i < s.count {
            while i < s.count, !isNameByte(s[i]) { i += 1 }
            let start = i
            while i < s.count, isNameByte(s[i]) { i += 1 }
            guard i > start else { break }
            let name = String(decoding: s[start..<i], as: UTF8.self).lowercased()
            while i < s.count, s[i] == 0x20 || s[i] == 0x09 || s[i] == 0x0A || s[i] == 0x0D { i += 1 }
            guard i < s.count, s[i] == UInt8(ascii: "=") else { out[name] = ""; continue }
            i += 1
            while i < s.count, s[i] == 0x20 || s[i] == 0x09 || s[i] == 0x0A || s[i] == 0x0D { i += 1 }
            guard i < s.count else { break }
            var value: ArraySlice<UInt8>
            if s[i] == UInt8(ascii: "\"") || s[i] == UInt8(ascii: "'") {
                let q = s[i]
                let end = findByte(s, i + 1, q) ?? s.count
                value = s[(i + 1)..<end]
                i = end + 1
            } else {
                let begin = i
                while i < s.count, s[i] != 0x20, s[i] != 0x09, s[i] != 0x0A, s[i] != 0x0D, s[i] != UInt8(ascii: ">") { i += 1 }
                value = s[begin..<i]
            }
            out[name] = decodeEntities(String(decoding: value, as: UTF8.self))
        }
        return out
    }

    /// Every tag named `name` (without case), with its attributes, in document order.
    static func tags(_ name: String, in source: String) -> [[String: String]] {
        let s = Array(source.utf8)
        let want = name.lowercased()
        var out: [[String: String]] = []
        var i = 0
        while let lt = findByte(s, i, UInt8(ascii: "<")) {
            var j = lt + 1
            let start = j
            while j < s.count, isNameByte(s[j]) { j += 1 }
            let tag = String(decoding: s[start..<j], as: UTF8.self).lowercased()
            // a name with a prefix matches too (opf:item)
            let local = tag.split(separator: ":").last.map(String.init) ?? tag
            let end = findByte(s, j, UInt8(ascii: ">")) ?? s.count
            if tag == want || local == want { out.append(attributes(of: s[j..<end])) }
            i = end
        }
        return out
    }

    // MARK: - entities

    /// `&amp;`, `&#1575;`, `&#x627;` and HTML's named entities.
    static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = ""
        out.reserveCapacity(s.utf8.count)
        var rest = Substring(s)
        while let amp = rest.firstIndex(of: "&") {
            out += rest[..<amp]
            let after = rest[rest.index(after: amp)...]
            if let semi = after.prefix(32).firstIndex(of: ";") {
                let name = after[..<semi]
                if let decoded = entity(String(name)) {
                    out += decoded
                    rest = after[after.index(after: semi)...]
                    continue
                }
            }
            out += "&"
            rest = after
        }
        out += rest
        return out
    }

    static func entity(_ name: String) -> String? {
        if name.hasPrefix("#") {
            let digits = name.dropFirst()
            let value = digits.first == "x" || digits.first == "X" ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
            guard let value, value != 0, let scalar = Unicode.Scalar(value) else { return nil }
            return String(Character(scalar))
        }
        return namedEntities[name]
    }

    /// XML's entities and HTML's common ones (those books and web pages use).
    static let namedEntities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}",
        "ensp": "\u{2002}", "emsp": "\u{2003}", "thinsp": "\u{2009}", "zwnj": "\u{200C}", "zwj": "\u{200D}",
        "lrm": "\u{200E}", "rlm": "\u{200F}", "shy": "\u{00AD}", "ndash": "–", "mdash": "—", "hellip": "…",
        "lsquo": "‘", "rsquo": "’", "sbquo": "‚", "ldquo": "“", "rdquo": "”", "bdquo": "„", "laquo": "«",
        "raquo": "»", "lsaquo": "‹", "rsaquo": "›", "bull": "•", "middot": "·", "copy": "©", "reg": "®",
        "trade": "™", "deg": "°", "plusmn": "±", "times": "×", "divide": "÷", "micro": "µ", "para": "¶",
        "sect": "§", "euro": "€", "pound": "£", "yen": "¥", "cent": "¢", "curren": "¤", "frac12": "½",
        "frac14": "¼", "frac34": "¾", "sup1": "¹", "sup2": "²", "sup3": "³", "iexcl": "¡", "iquest": "¿",
        "prime": "′", "Prime": "″", "dagger": "†", "Dagger": "‡", "permil": "‰", "larr": "←", "rarr": "→",
        "uarr": "↑", "darr": "↓", "harr": "↔", "minus": "−", "ordf": "ª", "ordm": "º", "not": "¬",
        "agrave": "à", "aacute": "á", "acirc": "â", "auml": "ä", "ccedil": "ç", "egrave": "è", "eacute": "é",
        "ecirc": "ê", "euml": "ë", "icirc": "î", "iuml": "ï", "ocirc": "ô", "ouml": "ö", "ugrave": "ù",
        "uacute": "ú", "ucirc": "û", "uuml": "ü", "ntilde": "ñ", "szlig": "ß", "oelig": "œ", "aelig": "æ",
        "Agrave": "À", "Aacute": "Á", "Acirc": "Â", "Ccedil": "Ç", "Egrave": "È", "Eacute": "É", "Ecirc": "Ê",
        "Icirc": "Î", "Ocirc": "Ô", "Ugrave": "Ù", "Ucirc": "Û", "Uuml": "Ü", "Ouml": "Ö", "Auml": "Ä",
        "Ntilde": "Ñ", "OElig": "Œ", "AElig": "Æ",
    ]
}
