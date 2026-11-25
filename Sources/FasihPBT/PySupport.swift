import Foundation
import FasihTextSupport

// Small pieces of Python semantics that FasihTextSupport does not cover (yet), kept
// internal to this target: Python's `\s`, `re.escape`, replacement-template parsing with
// Python's errors, `int(str)`, IGNORECASE classes, and a code-point exact dictionary.

// MARK: - Python's \s

/// The members of Python's `\s` for str patterns (`str.isspace()`), in ICU class syntax.
/// ICU's own `\s` lacks U+001C..U+001F, which Python counts as whitespace.
let pyWhitespaceClassBody = "\\t\\n\\x0b\\x0c\\r\\x1c-\\x1f\\x20\\x85\\xa0\\u1680\\u2000-\\u200a\\u2028\\u2029\\u202f\\u205f\\u3000"

/// The scalars of Python's `\s` (used by the rule pre-filter).
let pyWhitespaceScalars: [UInt32] = [0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x1C, 0x1D, 0x1E, 0x1F, 0x20, 0x85, 0xA0, 0x1680]
    + Array(0x2000...0x200A) + [0x2028, 0x2029, 0x202F, 0x205F, 0x3000]

/// Rewrites `\s` (and `\S` outside a class) as Python's explicit set, then compiles with
/// `PyRegex`. Every pattern of this target that uses `\s` goes through here.
func pyRe(_ pattern: String, _ flags: PyRegex.Flags = []) -> PyRegex {
    PyRegex(rewritePyWhitespace(pattern), flags)
}

func rewritePyWhitespace(_ p: String) -> String {
    let s = Array(p.unicodeScalars)
    guard s.contains("\\") else { return p }
    var out = ""
    var i = 0
    var inClass = false
    var classStart = false
    while i < s.count {
        let c = s[i]
        if c == "\\" && i + 1 < s.count {
            let n = s[i + 1]
            if n == "s" {
                out += inClass ? pyWhitespaceClassBody : "[" + pyWhitespaceClassBody + "]"
            } else if n == "S" {
                precondition(!inClass, "\\S inside a class is not supported: \(p)")
                out += "[^" + pyWhitespaceClassBody + "]"
            } else {
                out.unicodeScalars.append(c)
                out.unicodeScalars.append(n)
            }
            classStart = false
            i += 2
            continue
        }
        out.unicodeScalars.append(c)
        if inClass {
            if c == "]" && !classStart {
                inClass = false
            } else if c == "^" && classStart && i > 0 && s[i - 1] == "[" {
                i += 1
                continue  // still at the class start
            }
            classStart = false
        } else if c == "[" {
            inClass = true
            classStart = true
        }
        i += 1
    }
    return out
}

// MARK: - re.escape

/// `re.escape(s)` (Python 3.7+: only the special characters), written so ICU reads it
/// the same way (whitespace as explicit escapes).
func pyEscape(_ s: String) -> String {
    var out = ""
    for c in s.unicodeScalars {
        switch c {
        case "(", ")", "[", "]", "{", "}", "?", "*", "+", "-", "|", "^", "$", "\\", ".", "&", "~", "#":
            out += "\\"
            out.unicodeScalars.append(c)
        case " ": out += "\\x20"
        case "\t": out += "\\t"
        case "\n": out += "\\n"
        case "\r": out += "\\r"
        case "\u{0B}": out += "\\x0b"
        case "\u{0C}": out += "\\x0c"
        default: out.unicodeScalars.append(c)
        }
    }
    return out
}

/// `re.escape(s)` exactly as Python writes it (for the reference pattern strings).
func pyEscapeText(_ s: String) -> String {
    var out = ""
    for c in s.unicodeScalars {
        switch c {
        case "(", ")", "[", "]", "{", "}", "?", "*", "+", "-", "|", "^", "$", "\\", ".", "&", "~", "#",
             " ", "\t", "\n", "\r", "\u{0B}", "\u{0C}":
            out += "\\"
            out.unicodeScalars.append(c)
        default: out.unicodeScalars.append(c)
        }
    }
    return out
}

/// `\uXXXX` / `\UXXXXXXXX`: a literal scalar in a pattern, safe anywhere in ICU and PyRegex.
func icuLiteral(_ v: UInt32) -> String {
    if v <= 0xFFFF {
        let h = String(v, radix: 16, uppercase: true)
        return "\\u" + String(repeating: "0", count: 4 - h.count) + h
    }
    let h = String(v, radix: 16, uppercase: true)
    return "\\U" + String(repeating: "0", count: 8 - h.count) + h
}

// MARK: - replacement templates

/// A Python `re.sub` replacement template, parsed as `re._parser.parse_template` does,
/// including its errors (a bad template raises before any matching, even with no match).
enum PyTemplate: Sendable {
    enum Part: Sendable { case literal(String), group(Int), named(String) }
    struct Failure: Error {}

    case literal(String)
    case parts([Part])
    case failure

    /// `groups`: the pattern's group count; `names`: its named groups.
    init(_ template: String, groups: Int = 0, names: Set<String> = []) {
        guard template.unicodeScalars.contains("\\") else { self = .literal(template); return }
        do {
            self = .parts(try PyTemplate.parse(template, groups: groups, names: names))
        } catch {
            self = .failure
        }
    }

    static func parse(_ t: String, groups: Int, names: Set<String>) throws -> [Part] {
        let s = Array(t.unicodeScalars)
        var parts: [Part] = []
        var lit = String.UnicodeScalarView()
        func flush() { if !lit.isEmpty { parts.append(.literal(String(lit))); lit = String.UnicodeScalarView() } }
        func isDigit(_ c: Unicode.Scalar) -> Bool { c.value >= 0x30 && c.value <= 0x39 }
        func isOct(_ c: Unicode.Scalar) -> Bool { c.value >= 0x30 && c.value <= 0x37 }
        func addGroup(_ g: Int) throws {
            if g > groups { throw Failure() }
            flush()
            parts.append(.group(g))
        }
        var i = 0
        while i < s.count {
            let c = s[i]
            guard c == "\\" else { lit.append(c); i += 1; continue }
            guard i + 1 < s.count else { throw Failure() }  // bad escape (end of pattern)
            let n = s[i + 1]
            i += 2
            if n == "g" {
                guard i < s.count, s[i] == "<" else { throw Failure() }
                guard let close = s[(i + 1)...].firstIndex(of: ">") else { throw Failure() }
                let name = String(String.UnicodeScalarView(s[(i + 1)..<close]))
                i = close + 1
                if !name.isEmpty, name.unicodeScalars.allSatisfy({ isDigit($0) }) {
                    guard let g = Int(name), g < groups + 1 else { throw Failure() }
                    try addGroup(g)
                } else {
                    guard names.contains(name) else { throw Failure() }
                    flush()
                    parts.append(.named(name))
                }
            } else if n == "0" {
                var digits = ""
                if i < s.count, isOct(s[i]) {
                    digits.unicodeScalars.append(s[i]); i += 1
                    if i < s.count, isOct(s[i]) { digits.unicodeScalars.append(s[i]); i += 1 }
                }
                let v = (Int(digits, radix: 8) ?? 0) & 0xFF
                lit.append(Unicode.Scalar(UInt8(v)))
            } else if isDigit(n) {
                var this = String(n)
                var isOctal = false
                if i < s.count, isDigit(s[i]) {
                    this.unicodeScalars.append(s[i]); i += 1
                    let sc = Array(this.unicodeScalars)
                    if isOct(n), isOct(sc[1]), i < s.count, isOct(s[i]) {
                        this.unicodeScalars.append(s[i]); i += 1
                        isOctal = true
                        let v = Int(this, radix: 8)!
                        if v > 0o377 { throw Failure() }
                        lit.append(Unicode.Scalar(UInt8(v)))
                    }
                }
                if !isOctal { try addGroup(Int(this)!) }
            } else {
                switch n {
                case "a": lit.append("\u{07}")
                case "b": lit.append("\u{08}")
                case "f": lit.append("\u{0C}")
                case "n": lit.append("\n")
                case "r": lit.append("\r")
                case "t": lit.append("\t")
                case "v": lit.append("\u{0B}")
                case "\\": lit.append("\\")
                default:
                    if n.isASCII && n.properties.isAlphabetic { throw Failure() }  // bad escape
                    lit.append("\\")
                    lit.append(n)
                }
            }
        }
        flush()
        return parts
    }

    /// The replacement for one match (unmatched groups are empty, as in Python 3.5+).
    func expand(_ m: PyMatch) -> String {
        switch self {
        case .literal(let s): return s
        case .failure: return ""
        case .parts(let parts):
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

    /// The literal text the template can insert (for the rule pre-filter).
    var literalScalars: [UInt32] {
        switch self {
        case .literal(let s): return s.unicodeScalars.map(\.value)
        case .failure: return []
        case .parts(let parts):
            return parts.flatMap { p -> [UInt32] in
                if case .literal(let s) = p { return s.unicodeScalars.map(\.value) }
                return []
            }
        }
    }
}

/// `pattern.sub(template, text)`; throws where Python raises (a bad template).
func pySub(_ rx: PyRegex, _ template: PyTemplate, _ text: String) throws -> String {
    switch template {
    case .failure: throw PyTemplate.Failure()
    case .literal(let s): return rx.sub(text) { _ in s }
    case .parts: return rx.sub(text) { template.expand($0) }
    }
}

// MARK: - int(str)

/// Python's `int(s)` for a str, as base-1000 groups (least significant first) and a sign.
/// nil where Python raises ValueError: not a number, or more than 4300 digits
/// (`sys.get_int_max_str_digits()`).
struct PyInt: Sendable, Equatable {
    var negative: Bool
    var groups: [Int]  // little-endian base 1000, no leading zero groups; [] is 0

    var isZero: Bool { groups.isEmpty }

    init(negative: Bool, groups: [Int]) {
        var g = groups
        while let last = g.last, last == 0 { g.removeLast() }
        self.negative = g.isEmpty ? false : negative
        self.groups = g
    }

    init(_ n: Int) {
        var g: [Int] = []
        var m = n.magnitude
        while m > 0 { g.append(Int(m % 1000)); m /= 1000 }
        self.init(negative: n < 0, groups: g)
    }

    init?(_ s: String) {
        let t = s.pyStrip
        var sc = Array(t.unicodeScalars)
        var negative = false
        if let f = sc.first, f == "+" || f == "-" {
            negative = f == "-"
            sc.removeFirst()
        }
        guard !sc.isEmpty else { return nil }
        var digits: [Int] = []
        var lastUnderscore = true  // no leading underscore
        for c in sc {
            if c == "_" {
                if lastUnderscore { return nil }
                lastUnderscore = true
                continue
            }
            guard c.properties.numericType == .decimal, let v = c.properties.numericValue else { return nil }
            digits.append(Int(v))
            lastUnderscore = false
        }
        if lastUnderscore { return nil }  // trailing underscore
        if digits.count > 4300 { return nil }
        var groups: [Int] = []
        var i = digits.count
        while i > 0 {
            let lo = max(0, i - 3)
            var v = 0
            for d in digits[lo..<i] { v = v * 10 + d }
            groups.append(v)
            i = lo
        }
        self.init(negative: negative, groups: groups)
    }

    /// The value, when it fits an Int.
    var intValue: Int? {
        var v = 0
        for g in groups.reversed() {
            let (m, o1) = v.multipliedReportingOverflow(by: 1000)
            let (a, o2) = m.addingReportingOverflow(g)
            if o1 || o2 { return nil }
            v = a
        }
        return negative ? -v : v
    }

    var negated: PyInt { PyInt(negative: !negative, groups: groups) }
}

// MARK: - IGNORECASE

/// Python's `re.IGNORECASE` for str patterns: a cased literal `c` matches every `ch` whose
/// lowercase (`_sre.unicode_tolower`, the first scalar of the full mapping) is `lower(c)` or
/// one of its `re._casefix` equivalents. ICU's case-insensitive mode uses full case folding
/// instead (ICU: "strasse" matches "straße"; Python: no), so patterns built here spell the
/// classes out and are compiled case-sensitively.
enum PyCase {
    static func lower(_ c: Unicode.Scalar) -> Unicode.Scalar { c.properties.lowercaseMapping.unicodeScalars.first ?? c }
    static func upper(_ c: Unicode.Scalar) -> Unicode.Scalar { c.properties.uppercaseMapping.unicodeScalars.first ?? c }
    static func title(_ c: Unicode.Scalar) -> Unicode.Scalar { c.properties.titlecaseMapping.unicodeScalars.first ?? c }

    /// `_sre.unicode_iscased`.
    static func isCased(_ c: Unicode.Scalar) -> Bool { lower(c) != c || upper(c) != c }

    /// `re._casefix._EXTRA_CASES` (Python 3.14).
    static let fixes: [UInt32: [UInt32]] = [
        0x69: [0x131], 0x73: [0x17F], 0xB5: [0x3BC], 0x131: [0x69], 0x17F: [0x73],
        0x345: [0x3B9, 0x1FBE], 0x390: [0x1FD3], 0x3B0: [0x1FE3], 0x3B2: [0x3D0], 0x3B5: [0x3F5],
        0x3B8: [0x3D1], 0x3B9: [0x345, 0x1FBE], 0x3BA: [0x3F0], 0x3BC: [0xB5], 0x3C0: [0x3D6],
        0x3C1: [0x3F1], 0x3C2: [0x3C3], 0x3C3: [0x3C2], 0x3C6: [0x3D5], 0x3D0: [0x3B2],
        0x3D1: [0x3B8], 0x3D5: [0x3C6], 0x3D6: [0x3C0], 0x3F0: [0x3BA], 0x3F1: [0x3C1],
        0x3F5: [0x3B5], 0x432: [0x1C80], 0x434: [0x1C81], 0x43E: [0x1C82], 0x441: [0x1C83],
        0x442: [0x1C84, 0x1C85], 0x44A: [0x1C86], 0x463: [0x1C87], 0x1C80: [0x432], 0x1C81: [0x434],
        0x1C82: [0x43E], 0x1C83: [0x441], 0x1C84: [0x442, 0x1C85], 0x1C85: [0x442, 0x1C84],
        0x1C86: [0x44A], 0x1C87: [0x463], 0x1C88: [0xA64B], 0x1E61: [0x1E9B], 0x1E9B: [0x1E61],
        0x1FBE: [0x345, 0x3B9], 0x1FD3: [0x390], 0x1FE3: [0x3B0], 0xA64B: [0x1C88],
        0xFB05: [0xFB06], 0xFB06: [0xFB05],
    ]

    /// Characters whose lowercase is `key` but which are not its upper- or titlecase
    /// (Unicode 16: the only six).
    static let otherUppercase: [UInt32: [UInt32]] = [
        0x69: [0x130], 0x3B8: [0x3F4], 0xDF: [0x1E9E], 0x3C9: [0x2126], 0x6B: [0x212A], 0xE5: [0x212B],
    ]

    /// Every scalar that matches the literal `c` under Python's IGNORECASE, sorted.
    static func matchingScalars(_ c: Unicode.Scalar) -> [UInt32] {
        guard isCased(c) else { return [c.value] }
        let lo = lower(c)
        let targets = [lo.value] + (fixes[lo.value] ?? [])
        var out = Set<UInt32>()
        for t in targets {
            guard let x = Unicode.Scalar(t) else { continue }
            var cands: [Unicode.Scalar] = [x, upper(x), title(x)]
            cands += (otherUppercase[t] ?? []).compactMap(Unicode.Scalar.init)
            for y in cands where lower(y).value == t { out.insert(y.value) }
        }
        return out.sorted()
    }

    /// `[a-zA-Z0-9_]` under IGNORECASE: also İ, ı, ſ and the Kelvin sign.
    static let asciiWordIgnoreCase: [UInt32] = Array(0x30...0x39) + Array(0x41...0x5A) + [0x5F] + Array(0x61...0x7A)
        + [0x130, 0x131, 0x17F, 0x212A]
    static let asciiWord: [UInt32] = Array(0x30...0x39) + Array(0x41...0x5A) + [0x5F] + Array(0x61...0x7A)
}

/// An ICU class of exactly these scalars.
func icuClass(_ scalars: [UInt32]) -> String {
    "[" + scalars.map(icuLiteral).joined() + "]"
}

// MARK: - code-point exact dictionaries

/// A string key compared code point by code point, as Python compares str. (Swift's
/// String equality is canonical equivalence: "\u{651}\u{64E}" == "\u{64E}\u{651}" in
/// Swift, but they are different keys in Python.)
struct PyKey: Hashable, Sendable {
    let s: String
    init(_ s: String) { self.s = s }
    static func == (a: PyKey, b: PyKey) -> Bool { a.s.utf8.elementsEqual(b.s.utf8) }
    func hash(into h: inout Hasher) {
        h.combine(s.utf8.count)
        for b in s.utf8 { h.combine(b) }
    }
}

/// A Python `dict` of str to str: insertion ordered, keys compared code point by code
/// point. Assigning an existing key keeps its position and replaces its value, as in Python.
public struct PBTDict: Sendable, Sequence {
    public private(set) var keys: [String] = []
    public private(set) var values: [String] = []
    private var index: [PyKey: Int] = [:]

    public init() {}

    public init(_ pairs: [(String, String)]) {
        for (k, v) in pairs { self[k] = v }
    }

    public var count: Int { keys.count }
    public var isEmpty: Bool { keys.isEmpty }

    public subscript(key: String) -> String? {
        get { index[PyKey(key)].map { values[$0] } }
        set {
            let k = PyKey(key)
            if let v = newValue {
                if let i = index[k] { values[i] = v } else {
                    index[k] = keys.count
                    keys.append(key)
                    values.append(v)
                }
            } else if let i = index.removeValue(forKey: k) {
                keys.remove(at: i)
                values.remove(at: i)
                for (kk, j) in index where j > i { index[kk] = j - 1 }
            }
        }
    }

    /// `key in d`.
    public func contains(_ key: String) -> Bool { index[PyKey(key)] != nil }

    /// `d.items()`, in insertion order.
    public var items: [(key: String, value: String)] { Array(zip(keys, values)).map { (key: $0.0, value: $0.1) } }

    public func makeIterator() -> AnyIterator<(key: String, value: String)> {
        var i = 0
        return AnyIterator {
            guard i < keys.count else { return nil }
            defer { i += 1 }
            return (key: keys[i], value: values[i])
        }
    }
}

// MARK: - small str helpers

extension String {
    /// `not s.strip()` for a non-empty or empty string: true when only Python whitespace.
    var pyIsBlank: Bool { unicodeScalars.allSatisfy { $0.pyIsSpace } }

    /// `s.split(" ")` on code points (keeps empty strings).
    var pySplitSpace: [String] {
        var out: [String] = []
        var cur = String.UnicodeScalarView()
        for c in unicodeScalars {
            if c == " " { out.append(String(cur)); cur = String.UnicodeScalarView() } else { cur.append(c) }
        }
        out.append(String(cur))
        return out
    }

    /// Code-point exact equality (Python's `==` on str).
    func pyEquals(_ other: String) -> Bool { utf8.elementsEqual(other.utf8) }
}

/// `' '.join(parts)`.
@inline(__always)
func spaceJoined(_ parts: [String]) -> String { parts.joined(separator: " ") }

// MARK: - allocation-free strip helpers (loading runs them on every dictionary entry)

extension String {
    /// `s.strip()`, returning `self` when there is nothing to strip.
    var pyStripped: String {
        let u = unicodeScalars
        var lo = u.startIndex
        var hi = u.endIndex
        while lo < hi && u[lo].pyIsSpace { lo = u.index(after: lo) }
        while hi > lo {
            let p = u.index(before: hi)
            if u[p].pyIsSpace { hi = p } else { break }
        }
        if lo == u.startIndex && hi == u.endIndex { return self }
        return String(String.UnicodeScalarView(u[lo..<hi]))
    }

    /// `" " in s.strip()`: a space with a non-whitespace character on each side somewhere.
    var pyStrippedContainsSpace: Bool {
        var seenText = false
        var pendingSpace = false
        for c in unicodeScalars {
            if c.pyIsSpace {
                if seenText && c == " " { pendingSpace = true }
            } else {
                if pendingSpace { return true }
                seenText = true
            }
        }
        return false
    }
}
