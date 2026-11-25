import Foundation

/// Python `re` semantics on top of ICU (`NSRegularExpression`).
///
/// Fasih's text pipeline was written in Python. Porting its regular expressions one to
/// one is only safe if they behave the same, and Python's `re` and ICU differ in ways
/// that matter for Arabic:
///
/// * Python's `\w` matches letters, digits and `_` only. ICU's `\w` also matches marks,
///   so Arabic harakat (U+064B..U+0652) are word characters in ICU but not in Python.
///   `\w`, `\W`, `\b` and `\B` are therefore rewritten with Python's definition.
/// * Inside a character class ICU treats `[` as a nested set and `&&` / `--` as set
///   operators; Python treats them as literals. They are escaped.
/// * Python treats a `{` that does not start a valid repetition as a literal; ICU
///   rejects it. Such braces are escaped.
/// * `(?P<name>…)` and `(?P=name)` become `(?<name>…)` and `\k<name>`; `\Z` becomes `\z`.
/// * Only `\n` ends a line (`.`, `^`, `$`), as in Python (ICU's UNIX_LINES mode).
///
/// Positions reported by `PyMatch.start` / `end` are code-point offsets, like Python's,
/// so ported index arithmetic keeps its meaning. Replacement templates use Python's
/// syntax (`\1`, `\g<1>`, `\g<name>`).
public final class PyRegex: @unchecked Sendable {
    public struct Flags: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let ignoreCase = Flags(rawValue: 1)
        public static let multiline = Flags(rawValue: 2)
        public static let dotAll = Flags(rawValue: 4)
        public static let verbose = Flags(rawValue: 8)
    }

    public let pattern: String
    public let icuPattern: String
    let regex: NSRegularExpression

    public init(_ pattern: String, _ flags: Flags = []) {
        self.pattern = pattern
        let translated = PyRegex.translate(pattern, verbose: flags.contains(.verbose))
        self.icuPattern = translated
        var options: NSRegularExpression.Options = [.useUnixLineSeparators]
        if flags.contains(.ignoreCase) { options.insert(.caseInsensitive) }
        if flags.contains(.multiline) { options.insert(.anchorsMatchLines) }
        if flags.contains(.dotAll) { options.insert(.dotMatchesLineSeparators) }
        if flags.contains(.verbose) { options.insert(.allowCommentsAndWhitespace) }
        do {
            regex = try NSRegularExpression(pattern: translated, options: options)
            fullRegex = try NSRegularExpression(pattern: "(?:" + translated + ")\\z", options: options)
        } catch {
            fatalError("PyRegex: cannot compile \(pattern.debugDescription) (ICU: \(translated.debugDescription)): \(error)")
        }
    }

    // MARK: - matching

    /// `re.search`: the first match at or after code-point offset `pos` (and before `endpos`).
    public func search(_ string: String, _ pos: Int = 0, _ endpos: Int? = nil) -> PyMatch? {
        let text = PyText(string)
        let lo = text.utf16Offset(ofScalar: pos)
        let hi = endpos.map { text.utf16Offset(ofScalar: $0) } ?? text.ns.length
        guard lo <= hi else { return nil }
        guard let r = regex.firstMatch(in: string, options: PyRegex.boundsOptions(endpos: endpos),
                                       range: NSRange(location: lo, length: hi - lo)) else { return nil }
        return PyMatch(result: r, text: text)
    }

    /// `re.match`: a match that starts exactly at `pos`.
    public func match(_ string: String, _ pos: Int = 0) -> PyMatch? {
        let text = PyText(string)
        let lo = text.utf16Offset(ofScalar: pos)
        guard let r = regex.firstMatch(in: string, options: [.anchored, .withTransparentBounds, .withoutAnchoringBounds],
                                       range: NSRange(location: lo, length: text.ns.length - lo)) else { return nil }
        return PyMatch(result: r, text: text)
    }

    /// `re.fullmatch`: the whole string (from `pos`) matches.
    public func fullmatch(_ string: String, _ pos: Int = 0) -> PyMatch? {
        // Wrapping in a group anchored at the end gives Python's semantics (backtracking
        // until the match covers everything), which "first match, then compare length" does not.
        let text = PyText(string)
        let lo = text.utf16Offset(ofScalar: pos)
        guard let r = fullRegex.firstMatch(in: string, options: [.anchored, .withTransparentBounds],
                                           range: NSRange(location: lo, length: text.ns.length - lo)),
              NSMaxRange(r.range) == text.ns.length else { return nil }
        return PyMatch(result: r, text: text)
    }

    /// `(?:pattern)\z` keeps every group number of the original pattern. Built with the
    /// regex (not lazily: a shared static regex may be used from several threads at once).
    private let fullRegex: NSRegularExpression

    /// `re.finditer`.
    public func finditer(_ string: String, _ pos: Int = 0, _ endpos: Int? = nil) -> [PyMatch] {
        let text = PyText(string)
        let lo = text.utf16Offset(ofScalar: pos)
        let hi = endpos.map { text.utf16Offset(ofScalar: $0) } ?? text.ns.length
        guard lo <= hi else { return [] }
        return regex.matches(in: string, options: PyRegex.boundsOptions(endpos: endpos),
                             range: NSRange(location: lo, length: hi - lo)).map { PyMatch(result: $0, text: text) }
    }

    /// `re.findall`: whole matches when the pattern has no group, the single group's text
    /// when it has one, and tuples (arrays) of groups otherwise.
    public func findall(_ string: String) -> [String] {
        finditer(string).map { m in
            regex.numberOfCaptureGroups == 0 ? m.value : (m.group(1) ?? "")
        }
    }

    public func findallGroups(_ string: String) -> [[String]] {
        finditer(string).map { m in (1...max(1, regex.numberOfCaptureGroups)).map { m.group($0) ?? "" } }
    }

    public var groupCount: Int { regex.numberOfCaptureGroups }

    /// Lookarounds always see the whole string, as in Python. Without `endpos`, `^` matches
    /// only at the real start of the string (Python's rule for `pos`); with `endpos`, `$`
    /// must match there, which in ICU also lets `^` match at `pos` (no code here relies on
    /// `^` together with both `pos` and `endpos`).
    static func boundsOptions(endpos: Int?) -> NSRegularExpression.MatchingOptions {
        endpos == nil ? [.withTransparentBounds, .withoutAnchoringBounds] : [.withTransparentBounds]
    }

    // MARK: - substitution

    /// `re.sub` with a Python replacement template (`\1`, `\g<name>`, `\n`, `\\`).
    public func sub(_ template: String, _ string: String, count: Int = 0) -> String {
        let parts = PyRegex.parseTemplate(template)
        return sub(string, count: count) { m in
            var out = ""
            for p in parts {
                switch p {
                case .literal(let s): out += s
                case .group(let g): out += m.group(g) ?? ""
                case .named(let n): out += m.group(named: n) ?? ""
                }
            }
            return out
        }
    }

    /// `re.sub` with a function.
    public func sub(_ string: String, count: Int = 0, _ replace: (PyMatch) -> String) -> String {
        subn(string, count: count, replace).0
    }

    public func subn(_ string: String, count: Int = 0, _ replace: (PyMatch) -> String) -> (String, Int) {
        let text = PyText(string)
        var results = regex.matches(in: string, options: [.withTransparentBounds],
                                    range: NSRange(location: 0, length: text.ns.length))
        if count > 0 && results.count > count { results = Array(results.prefix(count)) }
        if results.isEmpty { return (string, 0) }
        var out = ""
        var last = 0
        for r in results {
            out += text.ns.substring(with: NSRange(location: last, length: r.range.location - last))
            out += replace(PyMatch(result: r, text: text))
            last = NSMaxRange(r.range)
        }
        out += text.ns.substring(from: last)
        return (out, results.count)
    }

    /// `re.split` (groups in the pattern are kept in the result, as in Python).
    public func split(_ string: String, maxsplit: Int = 0) -> [String] {
        let text = PyText(string)
        var results = regex.matches(in: string, options: [.withTransparentBounds],
                                    range: NSRange(location: 0, length: text.ns.length))
        if maxsplit > 0 && results.count > maxsplit { results = Array(results.prefix(maxsplit)) }
        var out: [String] = []
        var last = 0
        for r in results {
            // Python 3.7+ splits on empty matches too, which is what ICU's match list gives
            out.append(text.ns.substring(with: NSRange(location: last, length: r.range.location - last)))
            for g in stride(from: 1, through: regex.numberOfCaptureGroups, by: 1) {
                let gr = r.range(at: g)
                out.append(gr.location == NSNotFound ? "" : text.ns.substring(with: gr))
            }
            last = NSMaxRange(r.range)
        }
        out.append(text.ns.substring(from: last))
        return out
    }

    // MARK: - template parsing

    enum TemplatePart { case literal(String), group(Int), named(String) }

    static func parseTemplate(_ t: String) -> [TemplatePart] {
        var parts: [TemplatePart] = []
        var lit = ""
        let s = Array(t.unicodeScalars)
        var i = 0
        func flush() { if !lit.isEmpty { parts.append(.literal(lit)); lit = "" } }
        while i < s.count {
            let c = s[i]
            guard c == "\\", i + 1 < s.count else { lit.unicodeScalars.append(c); i += 1; continue }
            let n = s[i + 1]
            if n == "g", i + 2 < s.count, s[i + 2] == "<", let close = s[(i + 3)...].firstIndex(of: ">") {
                let name = String(String.UnicodeScalarView(s[(i + 3)..<close]))
                flush()
                if let g = Int(name) { parts.append(.group(g)) } else { parts.append(.named(name)) }
                i = close + 1
            } else if n.properties.numericType == .decimal, n.isASCII {
                // up to two digits, as Python
                var digits = String(n)
                var j = i + 2
                if j < s.count, s[j].isASCII, s[j].properties.numericType == .decimal { digits.unicodeScalars.append(s[j]); j += 1 }
                flush()
                parts.append(.group(Int(digits)!))
                i = j
            } else {
                switch n {
                case "n": lit += "\n"
                case "t": lit += "\t"
                case "r": lit += "\r"
                case "\\": lit += "\\"
                case "a": lit += "\u{07}"
                case "f": lit += "\u{0C}"
                case "v": lit += "\u{0B}"
                default: lit += "\\"; lit.unicodeScalars.append(n)  // Python keeps unknown ASCII-letter escapes as errors; others literal
                }
                i += 2
            }
        }
        flush()
        return parts
    }

    // MARK: - pattern translation

    /// Python's `\s` (`str.isspace`): ICU's lacks U+001C...U+001F.
    static let spaceClass = "\\t\\n\\x{0B}\\f\\r\\x{1C}-\\x{1F} \\x{85}\\x{A0}\\x{1680}\\x{2000}-\\x{200A}\\x{2028}\\x{2029}\\x{202F}\\x{205F}\\x{3000}"
    /// Python's `\w`: letters, digits (any script) and the underscore. No marks.
    static let wordClass = "\\p{L}\\p{N}_"
    static let wordAhead = "(?=[\\p{L}\\p{N}_])"
    static let boundary = "(?:(?<=[\\p{L}\\p{N}_])(?![\\p{L}\\p{N}_])|(?<![\\p{L}\\p{N}_])(?=[\\p{L}\\p{N}_]))"
    static let nonBoundary = "(?:(?<=[\\p{L}\\p{N}_])(?=[\\p{L}\\p{N}_])|(?<![\\p{L}\\p{N}_])(?![\\p{L}\\p{N}_]))"

    static func translate(_ p: String, verbose: Bool) -> String {
        let s = Array(p.unicodeScalars)
        var out = ""
        var i = 0
        var inClass = false
        var classStart = false  // right after "[" or "[^": a "]" there is literal
        while i < s.count {
            let c = s[i]
            if c == "\\" && i + 1 < s.count {
                let n = s[i + 1]
                switch n {
                case "w": out += inClass ? wordClass : "[" + wordClass + "]"
                case "W":
                    precondition(!inClass, "PyRegex: \\W inside a character class is not supported: \(p)")
                    out += "[^" + wordClass + "]"
                case "b":
                    out += inClass ? "\\x{08}" : boundary
                case "B":
                    out += nonBoundary
                case "Z": out += "\\z"
                case "s": out += inClass ? spaceClass : "[" + spaceClass + "]"
                case "S":
                    precondition(!inClass, "PyRegex: \\S inside a character class is not supported: \(p)")
                    out += "[^" + spaceClass + "]"
                default:
                    out.unicodeScalars.append(c); out.unicodeScalars.append(n)
                }
                classStart = false
                i += 2
                continue
            }
            if inClass {
                if c == "]" && !classStart {
                    inClass = false
                    out += "]"
                } else if c == "]" {
                    out += "\\]"
                } else if c == "[" || c == "&" || c == "{" || c == "}" {
                    out += "\\"; out.unicodeScalars.append(c)
                } else if c == "-" && i + 1 < s.count && s[i + 1] == "-" {
                    out += "\\-"
                } else if c == "^" && classStart && out.hasSuffix("[") {
                    out += "^"
                    i += 1
                    continue  // still at the class start: "[^]...]" keeps "]" literal
                } else {
                    out.unicodeScalars.append(c)
                }
                classStart = false
                i += 1
                continue
            }
            switch c {
            case "[":
                inClass = true
                classStart = true
                out += "["
            case "(":
                // (?P<name>  -> (?<name>,  (?P=name) -> \k<name>
                if i + 2 < s.count && s[i + 1] == "?" && s[i + 2] == "P" && i + 3 < s.count {
                    if s[i + 3] == "<" {
                        out += "(?<"
                        i += 4
                        continue
                    } else if s[i + 3] == "=", let close = s[(i + 4)...].firstIndex(of: ")") {
                        out += "\\k<" + String(String.UnicodeScalarView(s[(i + 4)..<close])) + ">"
                        i = close + 1
                        continue
                    }
                }
                // (?u) and (?a) carry no meaning here
                if i + 3 < s.count && s[i + 1] == "?" && (s[i + 2] == "u") && s[i + 3] == ")" {
                    i += 4
                    continue
                }
                out += "("
            case "{":
                if validRepetition(s, at: i) {
                    out += "{"
                    if i + 1 < s.count && s[i + 1] == "," { out += "0" }   // Python's {,n} is {0,n}
                } else {
                    out += "\\{"
                }
            case "}":
                // a "}" that closes a valid repetition was copied by the "{" branch below
                if closesRepetition(s, at: i) { out += "}" } else { out += "\\}" }
            case "#" where verbose:
                // a comment to the end of the line, copied as is (ICU understands it too)
                out += "#"
            default:
                out.unicodeScalars.append(c)
            }
            i += 1
        }
        return out
    }

    /// `{m}`, `{m,}`, `{,n}`, `{m,n}` (Python accepts `{,n}`; ICU needs `{0,n}`, handled by callers rarely).
    static func validRepetition(_ s: [Unicode.Scalar], at i: Int) -> Bool {
        guard let close = s[(i + 1)...].firstIndex(of: "}") else { return false }
        let body = String(String.UnicodeScalarView(s[(i + 1)..<close]))
        if body.isEmpty { return false }
        let parts = body.split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count <= 2 else { return false }
        let digits = parts.allSatisfy { $0.allSatisfy { $0.isASCII && $0.isNumber } }
        guard digits else { return false }
        if parts.count == 1 { return !parts[0].isEmpty }
        return !(parts[0].isEmpty && parts[1].isEmpty)
    }

    static func closesRepetition(_ s: [Unicode.Scalar], at i: Int) -> Bool {
        guard let open = s[..<i].lastIndex(of: "{") else { return false }
        if open > 0 && s[open - 1] == "\\" { return false }
        return validRepetition(s, at: open) && s[(open + 1)...].firstIndex(of: "}") == i
    }
}

/// A match, with Python's code-point positions.
public struct PyMatch {
    let result: NSTextCheckingResult
    let text: PyText

    /// The text of group `i` (0 = the whole match), or nil if it did not take part.
    public func group(_ i: Int = 0) -> String? {
        let r = result.range(at: i)
        return r.location == NSNotFound ? nil : text.ns.substring(with: r)
    }

    public func group(named name: String) -> String? {
        let r = result.range(withName: name)
        return r.location == NSNotFound ? nil : text.ns.substring(with: r)
    }

    /// The whole match (`m.group(0)`), never nil.
    public var value: String { group(0) ?? "" }

    public func start(_ i: Int = 0) -> Int {
        let r = result.range(at: i)
        return r.location == NSNotFound ? -1 : text.scalarOffset(ofUTF16: r.location)
    }

    public func end(_ i: Int = 0) -> Int {
        let r = result.range(at: i)
        return r.location == NSNotFound ? -1 : text.scalarOffset(ofUTF16: NSMaxRange(r))
    }

    /// The string the match was made on.
    public var string: String { text.string }

    /// Text before / after the whole match (`text[:m.start()]`, `text[m.end():]`).
    public var before: String { text.ns.substring(to: result.range.location) }
    public var after: String { text.ns.substring(from: NSMaxRange(result.range)) }

    public var lastIndex: Int? {
        for g in stride(from: result.numberOfRanges - 1, through: 1, by: -1) where result.range(at: g).location != NSNotFound {
            return g
        }
        return nil
    }
}

/// A string with lazily built maps between UTF-16 and code-point offsets.
final class PyText {
    let string: String
    let ns: NSString
    private var u16ToScalar: [Int]?
    private var scalarToU16: [Int]?
    private let ascii: Bool

    init(_ s: String) {
        string = s
        ns = s as NSString
        // When every character is a single UTF-16 unit, offsets are the same in both.
        ascii = s.utf16.count == s.unicodeScalars.count
    }

    private func build() {
        var a: [Int] = []
        var b: [Int] = []
        a.reserveCapacity(ns.length + 1)
        b.reserveCapacity(ns.length + 1)
        var sc = 0
        for u in string.unicodeScalars {
            b.append(a.count)
            a.append(sc)
            if u.value > 0xFFFF { a.append(sc) }
            sc += 1
        }
        a.append(sc)
        b.append(ns.length)
        u16ToScalar = a
        scalarToU16 = b
    }

    func scalarOffset(ofUTF16 o: Int) -> Int {
        if ascii { return o }
        if u16ToScalar == nil { build() }
        return u16ToScalar![min(max(o, 0), u16ToScalar!.count - 1)]
    }

    func utf16Offset(ofScalar o: Int) -> Int {
        if ascii { return min(max(o, 0), ns.length) }
        if scalarToU16 == nil { build() }
        return scalarToU16![min(max(o, 0), scalarToU16!.count - 1)]
    }
}

/// Shorthand for building a regex once at file scope: `let rx = re("...")`.
@inline(__always)
public func re(_ pattern: String, _ flags: PyRegex.Flags = []) -> PyRegex { PyRegex(pattern, flags) }
