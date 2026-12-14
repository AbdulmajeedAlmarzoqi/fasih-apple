import Foundation

/// RTF to plain text (Fasih 2.2's `rtf_text`): paragraphs, `\uN` characters, `\'hh` bytes in the code page of the
/// document (`\ansicpgN`) or of the font they are in (`\fcharsetN`, as WordPad writes Arabic), and the destinations
/// that are not text (font table, pictures, field codes...) skipped. The system's RTF reader is not used: it drops or
/// garbles Arabic written as `\'hh` bytes, which is how Windows' editors write it.
enum RTFText {
    static func text(_ raw: Data) -> String {
        let s = [UInt8](raw)
        let n = s.count
        var out = ""
        var pending: [UInt8] = []
        var documentCodePage = 1252
        var defaultFont: Int?
        var fontCharsets: [Int: Int] = [:]
        struct State { var skip = false; var uc = 1; var font: Int?; var fontTable = false }
        var state = State()
        var stack: [State] = []
        var lastTableFont: Int?
        var skipChars = 0
        var i = 0

        func encoding() -> String.Encoding {
            var page = documentCodePage
            if let f = state.font ?? defaultFont, let charset = fontCharsets[f], let p = codePage(charset: charset) { page = p }
            let cf = CFStringConvertWindowsCodepageToEncoding(UInt32(page))
            if cf == kCFStringEncodingInvalidId { return .windowsCP1252 }
            return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
        }
        func flush() {
            guard !pending.isEmpty else { return }
            out += String(data: Data(pending), encoding: encoding()) ?? String(data: Data(pending), encoding: .windowsCP1252) ?? ""
            pending.removeAll()
        }
        func isLetter(_ b: UInt8) -> Bool { (b >= 0x61 && b <= 0x7A) || (b >= 0x41 && b <= 0x5A) }
        func isDigit(_ b: UInt8) -> Bool { b >= 0x30 && b <= 0x39 }
        func hex(_ b: UInt8) -> Int? {
            switch b {
            case 0x30...0x39: Int(b - 0x30)
            case 0x41...0x46: Int(b - 0x41 + 10)
            case 0x61...0x66: Int(b - 0x61 + 10)
            default: nil
            }
        }

        while i < n {
            let c = s[i]
            if c == UInt8(ascii: "{") {
                stack.append(state)
                i += 1
                if i + 1 < n, s[i] == UInt8(ascii: "\\"), s[i + 1] == UInt8(ascii: "*") { state.skip = true }
                continue
            }
            if c == UInt8(ascii: "}") {
                flush()
                state = stack.popLast() ?? State()
                i += 1
                continue
            }
            if c == UInt8(ascii: "\\") {
                guard i + 1 < n else { break }
                let next = s[i + 1]
                if next == UInt8(ascii: "'") {
                    // a byte in the code page
                    if i + 3 < n, let hi = hex(s[i + 2]), let lo = hex(s[i + 3]) {
                        if skipChars > 0 {
                            skipChars -= 1
                        } else if !state.skip {
                            pending.append(UInt8(hi * 16 + lo))
                        }
                    }
                    i += 4
                    continue
                }
                flush()
                if !isLetter(next) {
                    // a control symbol
                    if !state.skip {
                        switch next {
                        case UInt8(ascii: "\\"), UInt8(ascii: "{"), UInt8(ascii: "}"): out.unicodeScalars.append(Unicode.Scalar(next))
                        case UInt8(ascii: "~"): out += "\u{00A0}"
                        case 0x0A, 0x0D: out += "\n"
                        default: break
                        }
                    }
                    i += 2
                    continue
                }
                // a control word, its number, and the space that ends it
                var j = i + 1
                while j < n, isLetter(s[j]) { j += 1 }
                let word = String(decoding: s[(i + 1)..<j], as: UTF8.self)
                var arg: Int?
                let numStart = j
                if j < n, s[j] == UInt8(ascii: "-") { j += 1 }
                while j < n, isDigit(s[j]), j - numStart < 10 { j += 1 }
                if j > numStart { arg = Int(String(decoding: s[numStart..<j], as: UTF8.self)) }
                if j < n, s[j] == UInt8(ascii: " ") { j += 1 }
                i = j
                switch word {
                case "ansicpg":
                    if let arg { documentCodePage = arg }
                case "deff":
                    defaultFont = arg
                case "fonttbl":
                    state.skip = true
                    state.fontTable = true
                case "f":
                    if state.fontTable { lastTableFont = arg } else { state.font = arg }
                case "fcharset":
                    if state.fontTable, let f = lastTableFont, let arg { fontCharsets[f] = arg }
                case "bin":
                    i += max(0, arg ?? 0)
                case "uc":
                    state.uc = arg ?? 1
                case "u":
                    if !state.skip, let v = arg {
                        if let scalar = Unicode.Scalar(UInt32(v < 0 ? v + 65536 : v)) { out.unicodeScalars.append(scalar) }
                        skipChars = state.uc
                    }
                case "par", "line", "sect", "page", "row":
                    if !state.skip { out += "\n" }
                case "tab", "cell":
                    if !state.skip { out += "\t" }
                case _ where destinations.contains(word):
                    state.skip = true
                default:
                    break
                }
                continue
            }
            // text: bytes in the code page, like \'hh
            i += 1
            if c == 0x0A || c == 0x0D { continue }
            if skipChars > 0 {
                skipChars -= 1
            } else if !state.skip {
                pending.append(c)
            }
        }
        flush()
        return out
    }

    /// Groups that hold no text of the document.
    static let destinations: Set<String> = [
        "colortbl", "stylesheet", "info", "pict", "header", "footer", "headerl", "headerr", "headerf", "footerl", "footerr",
        "footerf", "object", "listtable", "listoverridetable", "rsidtbl", "themedata", "colorschememapping", "latentstyles",
        "datastore", "xmlnstbl", "generator", "fldinst", "filetbl", "revtbl", "pgdsctbl", "nonshppict", "xe", "tc",
    ]

    /// The Windows code page of an RTF font character set (`\fcharsetN`); nil for the document's own (0, 1) and for
    /// symbol fonts.
    static func codePage(charset: Int) -> Int? {
        [77: 10000, 128: 932, 129: 949, 134: 936, 136: 950, 161: 1253, 162: 1254, 163: 1258, 177: 1255, 178: 1256,
         186: 1257, 204: 1251, 222: 874, 238: 1250][charset]
    }
}
