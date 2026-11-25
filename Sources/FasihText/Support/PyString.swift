import Foundation

// Python `str` semantics for the ported pipeline.
//
// Python strings are sequences of code points; Swift's `String` iterates grapheme
// clusters, and an Arabic letter with its harakat is ONE cluster. Ported code must work
// on `unicodeScalars` (or these helpers), never on `Character`s, or every length,
// index and per-character loop changes meaning.

public extension Unicode.Scalar {
    /// `unicodedata.category(ch)`: the two-letter general category ("Lo", "Mn", "Nd", ...).
    var pyCategory: String {
        switch properties.generalCategory {
        case .uppercaseLetter: return "Lu"
        case .lowercaseLetter: return "Ll"
        case .titlecaseLetter: return "Lt"
        case .modifierLetter: return "Lm"
        case .otherLetter: return "Lo"
        case .nonspacingMark: return "Mn"
        case .spacingMark: return "Mc"
        case .enclosingMark: return "Me"
        case .decimalNumber: return "Nd"
        case .letterNumber: return "Nl"
        case .otherNumber: return "No"
        case .connectorPunctuation: return "Pc"
        case .dashPunctuation: return "Pd"
        case .openPunctuation: return "Ps"
        case .closePunctuation: return "Pe"
        case .initialPunctuation: return "Pi"
        case .finalPunctuation: return "Pf"
        case .otherPunctuation: return "Po"
        case .mathSymbol: return "Sm"
        case .currencySymbol: return "Sc"
        case .modifierSymbol: return "Sk"
        case .otherSymbol: return "So"
        case .spaceSeparator: return "Zs"
        case .lineSeparator: return "Zl"
        case .paragraphSeparator: return "Zp"
        case .control: return "Cc"
        case .format: return "Cf"
        case .surrogate: return "Cs"
        case .privateUse: return "Co"
        case .unassigned: return "Cn"
        @unknown default: return "Cn"
        }
    }

    /// `ch.isalpha()`: categories Lu, Ll, Lt, Lm, Lo.
    var pyIsAlpha: Bool {
        switch properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: return true
        default: return false
        }
    }

    /// `ch.isdecimal()`.
    var pyIsDecimal: Bool { properties.numericType == .decimal }
    /// `ch.isdigit()`: decimal digits and other digits (superscripts...).
    var pyIsDigit: Bool { properties.numericType == .decimal || properties.numericType == .digit }
    /// `ch.isnumeric()`.
    var pyIsNumeric: Bool { properties.numericType != nil }
    /// `ch.isalnum()`.
    var pyIsAlnum: Bool { pyIsAlpha || pyIsNumeric }

    /// `ch.isspace()`.
    var pyIsSpace: Bool {
        switch value {
        case 0x09...0x0D, 0x1C...0x20, 0x85, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000:
            return true
        default:
            return false
        }
    }

    var pyIsUpper: Bool { properties.isUppercase }
    var pyIsLower: Bool { properties.isLowercase }
}

public extension String {
    /// The code points, as Python sees the string.
    var scalars: [Unicode.Scalar] { Array(unicodeScalars) }

    /// `len(s)`.
    var pyLen: Int { unicodeScalars.count }

    init(scalars: some Sequence<Unicode.Scalar>) {
        var v = String.UnicodeScalarView()
        v.append(contentsOf: scalars)
        self.init(v)
    }

    /// `s[a:b]` with Python's rules (negative indexes count from the end, out-of-range clamps).
    func py(_ a: Int? = nil, _ b: Int? = nil) -> String {
        let sc = scalars
        let n = sc.count
        func norm(_ i: Int) -> Int { i < 0 ? max(0, n + i) : min(i, n) }
        let lo = a.map(norm) ?? 0
        let hi = b.map(norm) ?? n
        return lo < hi ? String(scalars: sc[lo..<hi]) : ""
    }

    /// `s[i]` (negative counts from the end).
    func py(at i: Int) -> Unicode.Scalar {
        let sc = scalars
        return sc[i < 0 ? sc.count + i : i]
    }

    /// `s.strip()` / `lstrip()` / `rstrip()` with Python's whitespace.
    var pyStrip: String { String(scalars: scalars.drop(while: { $0.pyIsSpace }).reversed().drop(while: { $0.pyIsSpace }).reversed()) }
    var pyLStrip: String { String(scalars: scalars.drop(while: { $0.pyIsSpace })) }
    var pyRStrip: String { String(scalars: Array(scalars.reversed().drop(while: { $0.pyIsSpace }).reversed())) }

    /// `s.strip(chars)`.
    func pyStrip(_ chars: String) -> String {
        let set = Set(chars.unicodeScalars)
        return String(scalars: scalars.drop(while: { set.contains($0) }).reversed().drop(while: { set.contains($0) }).reversed())
    }
    func pyLStrip(_ chars: String) -> String {
        let set = Set(chars.unicodeScalars)
        return String(scalars: scalars.drop(while: { set.contains($0) }))
    }
    func pyRStrip(_ chars: String) -> String {
        let set = Set(chars.unicodeScalars)
        return String(scalars: Array(scalars.reversed().drop(while: { set.contains($0) }).reversed()))
    }

    /// `s.split()`: runs of whitespace, no empty strings.
    var pySplit: [String] {
        var out: [String] = []
        var cur = String.UnicodeScalarView()
        for c in unicodeScalars {
            if c.pyIsSpace {
                if !cur.isEmpty { out.append(String(cur)); cur = String.UnicodeScalarView() }
            } else {
                cur.append(c)
            }
        }
        if !cur.isEmpty { out.append(String(cur)) }
        return out
    }

    /// `s.split(sep)` (keeps empty strings, as Python does).
    func pySplit(_ sep: String, maxsplit: Int = -1) -> [String] {
        precondition(!sep.isEmpty)
        var out: [String] = []
        var rest = Substring(self)
        var n = 0
        while maxsplit < 0 || n < maxsplit, let r = rest.range(of: sep, options: .literal) {
            out.append(String(rest[..<r.lowerBound]))
            rest = rest[r.upperBound...]
            n += 1
        }
        out.append(String(rest))
        return out
    }

    /// `s.isalpha()` etc.: every character, and not empty.
    var pyIsAlpha: Bool { !isEmpty && unicodeScalars.allSatisfy { $0.pyIsAlpha } }
    var pyIsDigit: Bool { !isEmpty && unicodeScalars.allSatisfy { $0.pyIsDigit } }
    var pyIsDecimal: Bool { !isEmpty && unicodeScalars.allSatisfy { $0.pyIsDecimal } }
    var pyIsNumeric: Bool { !isEmpty && unicodeScalars.allSatisfy { $0.pyIsNumeric } }
    var pyIsSpace: Bool { !isEmpty && unicodeScalars.allSatisfy { $0.pyIsSpace } }
    var pyIsAlnum: Bool { !isEmpty && unicodeScalars.allSatisfy { $0.pyIsAlnum } }

    /// `s.isupper()`: at least one cased character and no lowercase one.
    var pyIsUpper: Bool {
        var cased = false
        for c in unicodeScalars {
            if c.properties.isLowercase { return false }
            if c.properties.isUppercase { cased = true }
        }
        return cased
    }

    var pyIsLower: Bool {
        var cased = false
        for c in unicodeScalars {
            if c.properties.isUppercase { return false }
            if c.properties.isLowercase { cased = true }
        }
        return cased
    }

    /// `s.count(sub)` (non-overlapping).
    func pyCount(_ sub: String) -> Int {
        guard !sub.isEmpty else { return pyLen + 1 }
        var n = 0
        var rest = Substring(self)
        while let r = rest.range(of: sub, options: .literal) {
            n += 1
            rest = rest[r.upperBound...]
        }
        return n
    }

    /// `s.replace(old, new)` on code points (never on grapheme clusters).
    func pyReplace(_ old: String, _ new: String, _ count: Int = -1) -> String {
        guard !old.isEmpty else { return self }
        var out = ""
        var rest = Substring(self)
        var n = 0
        while count < 0 || n < count, let r = rest.range(of: old, options: .literal) {
            out += rest[..<r.lowerBound]
            out += new
            rest = rest[r.upperBound...]
            n += 1
        }
        out += rest
        return out
    }

    /// `s.find(sub)` in code points, -1 if absent.
    func pyFind(_ sub: String) -> Int {
        guard let r = range(of: sub, options: .literal) else { return -1 }
        return self[..<r.lowerBound].unicodeScalars.count
    }

    /// `sub in s` on code points.
    func pyContains(_ sub: String) -> Bool {
        sub.isEmpty || range(of: sub, options: .literal) != nil
    }

    func pyStartsWith(_ p: String) -> Bool { unicodeScalars.starts(with: p.unicodeScalars) }
    func pyEndsWith(_ p: String) -> Bool { unicodeScalars.reversed().starts(with: p.unicodeScalars.reversed()) }

    /// `unicodedata.normalize(form, s)`.
    var nfc: String { precomposedStringWithCanonicalMapping }
    var nfd: String { decomposedStringWithCanonicalMapping }
    var nfkc: String { precomposedStringWithCompatibilityMapping }
    var nfkd: String { decomposedStringWithCompatibilityMapping }

    /// `s.translate(table)` with a code-point map (nil value = delete).
    func pyTranslate(_ table: [Unicode.Scalar: String?]) -> String {
        var out = String.UnicodeScalarView()
        for c in unicodeScalars {
            if let mapped = table[c] {
                if let m = mapped { out.append(contentsOf: m.unicodeScalars) }
            } else {
                out.append(c)
            }
        }
        return String(out)
    }

    /// `s.lower()` / `s.upper()`.
    var pyLower: String { lowercased() }
    var pyUpper: String { uppercased() }
}

/// Code-point string literal helper: `u(0x064E)` -> "\u{064E}".
@inline(__always)
public func u(_ v: UInt32) -> String { String(Unicode.Scalar(v)!) }
