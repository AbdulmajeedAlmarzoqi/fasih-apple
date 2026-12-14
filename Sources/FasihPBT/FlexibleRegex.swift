import Foundation
import FasihTextSupport
import os

// dictionary_manager.py: the patterns of a dictionary entry.

/// `AR_LETTER`
let arLetter = "[\\u0621-\\u064A\\u0670\\u0671]"
/// `TASHKEEL_PATTERN`
let tashkeelPattern = "[\\u064B-\\u065F\\u0670\\u0640]*"
/// `AR_ANY_PRECEDING`
let arAnyPreceding = "[\\u0621-\\u064A\\u0670\\u0671\\u064B-\\u065F\\u0640]"

/// The marks `build_flexible_regex` removes from an entry: `[\u064B-\u065F\u0670\u0640]`.
@inline(__always)
func isFlexMark(_ c: Unicode.Scalar) -> Bool {
    (c.value >= 0x064B && c.value <= 0x065F) || c.value == 0x0670 || c.value == 0x0640
}

/// A compiled dictionary pattern (`build_flexible_regex`): the word matches however it is
/// diacritized (harakat and tatweel may follow every letter), with the usual alif, hamza,
/// ya and waw variants, and never inside a longer word.
public struct FlexibleRegex: @unchecked Sendable {
    /// The pattern as the Python writes it (`pat.pattern`), for reference and tests.
    public let pattern: String
    /// Python compiles it with `re.IGNORECASE` (the entry has no Arabic character).
    public let ignoreCase: Bool
    /// The user dictionary's form: the attached prefixes و ف ب ل ك are matched (and kept)
    /// as the group `pre`.
    public let hasPrefixGroup: Bool
    /// The pattern actually compiled: literals spelled `\uXXXX`, Python's `\s` and
    /// IGNORECASE classes written out, compiled case-sensitively.
    let icuPattern: String
    /// Compiled on first use: the pre-filter skips most rules for a given text, so most of
    /// them are never compiled, and loading the dictionaries stays fast.
    let compiled: LazyRegex
    var regex: PyRegex { compiled.regex }
    /// One class per character of the entry: a match uses at least one character of each,
    /// so a text without any of them cannot match (a pre-filter; it never changes results).
    let required: [[UInt32]]

    /// False when the text cannot contain a match. `present` must hold (at least) every
    /// scalar of the text.
    @inline(__always)
    func mayMatch(_ present: Set<UInt32>) -> Bool {
        for cls in required where !cls.contains(where: { present.contains($0) }) { return false }
        return true
    }

    /// `build_flexible_regex(orig, caps_exact)`: nil where the Python returns None.
    public init?(_ orig: String, capsExact: Bool = false) {
        guard let p = FlexibleRegex.build(orig, capsExact: capsExact) else { return nil }
        self = p
    }

    init(pattern: String, ignoreCase: Bool, hasPrefixGroup: Bool, icuPattern: String, required: [[UInt32]]) {
        self.pattern = pattern
        self.ignoreCase = ignoreCase
        self.hasPrefixGroup = hasPrefixGroup
        self.icuPattern = icuPattern
        self.required = required
        self.compiled = LazyRegex(icuPattern)
    }

    static let leadArabic = "(?<!" + arAnyPreceding + ")"
    /// 2.2: not inside a word joined by an apostrophe either (the "ai" of j'ai, the "s" of it's), nor next to an
    /// accented letter (as the Python writes it: a raw string, so the escapes are in the pattern's text).
    static let leadLatin = #"(?<![a-zA-Z0-9_\u00C0-\u024F'\u2019])"#
    static let tailLatin = #"(?![a-zA-Z0-9_\u00C0-\u024F]|['\u2019][a-zA-Z])"#

    /// The scalars of `[a-zA-Z0-9_\u00C0-\u024F]`, and with `'` and `’`, as Python matches them without and with
    /// IGNORECASE (which adds ɓ, ẞ, the Kelvin sign and the like: every character whose lowercase is one of theirs).
    static let latinWord: [UInt32] = Array(0x30...0x39) + Array(0x41...0x5A) + [0x5F] + Array(0x61...0x7A) + Array(0xC0...0x24F)
    static let latinWordApostrophe: [UInt32] = latinWord + [0x27, 0x2019]
    static func ignoringCase(_ cls: [UInt32]) -> [UInt32] {
        var out = Set<UInt32>()
        for v in cls {
            guard let c = Unicode.Scalar(v) else { continue }
            out.formUnion(PyCase.matchingScalars(c))
        }
        return out.sorted()
    }
    static let latinWordIgnoreCase = ignoringCase(latinWord)
    static let latinWordApostropheIgnoreCase = ignoringCase(latinWordApostrophe)
    static let asciiLetters: [UInt32] = Array(0x41...0x5A) + Array(0x61...0x7A)
    static let asciiLettersIgnoreCase = ignoringCase(asciiLetters)

    /// The pattern parts of `build_flexible_regex(orig, caps_exact)`, without compiling. `capsExact` (2.2, the default
    /// rules): an entry written in capitals (AI, HA, APK) is an abbreviation and matches capitals only, so the words ai
    /// (French j'ai), ha and la are read as words.
    static func parts(_ orig: String, capsExact: Bool = false) -> (python: String, icu: String, ignoreCase: Bool, required: [[UInt32]])? {
        // if not orig or not orig.strip(): return None
        let stripped = orig.pyStripped
        if stripped.isEmpty { return nil }
        // clean = re.sub(r"[\u064B-\u065F\u0670\u0640]", "", orig.strip())
        let clean = stripped.unicodeScalars.filter { !isFlexMark($0) }
        guard let first = clean.first, let last = clean.last else { return nil }

        func inArabicBlock(_ c: Unicode.Scalar) -> Bool { c.value >= 0x0600 && c.value <= 0x06FF }
        func isAlnumOrUnderscore(_ c: Unicode.Scalar) -> Bool { c.pyIsAlnum || c == "_" }
        // has_arabic: the first character is Arabic, or any character of the loop is
        let hasArabic = inArabicBlock(first) || first == "\u{0670}" || first == "\u{0671}" || clean.contains(where: inArabicBlock)
        // flags = 0 if has_arabic or (caps_exact and clean.isupper() and re.search("[A-Z]", clean)) else re.IGNORECASE
        let cleanString = String(String.UnicodeScalarView(clean))
        let capitals = capsExact && cleanString.pyIsUpper && clean.contains(where: { ("A"..."Z").contains($0) })
        let ignoreCase = !hasArabic && !capitals

        var py = ""
        var icu = ""
        var required: [[UInt32]] = []

        if inArabicBlock(first) || first == "\u{0670}" || first == "\u{0671}" {
            py += leadArabic
            icu += leadArabic
        } else if isAlnumOrUnderscore(first) {
            py += leadLatin
            icu += "(?<!" + icuClass(ignoreCase ? latinWordApostropheIgnoreCase : latinWordApostrophe) + ")"
        }

        for ch in clean {
            if ch == " " {
                py += "\\s+"
                icu += "[" + pyWhitespaceClassBody + "]+"
                required.append(pyWhitespaceScalars)
            } else if inArabicBlock(ch) {
                // Fasih: a hamza the user typed is never changed into another one (وإما must not
                // become وأمّا). A bare alif in the text may still match an entry with hamza.
                let set: [Unicode.Scalar]
                switch ch {
                case "\u{0627}", "\u{0671}": set = ["\u{0627}", "\u{0671}"]  // ا ٱ -> [اٱ]
                case "\u{0623}": set = ["\u{0623}", "\u{0627}"]               // أ -> [أا]
                case "\u{0625}": set = ["\u{0625}", "\u{0627}"]               // إ -> [إا]
                case "\u{0622}": set = ["\u{0622}"]                           // آ -> [آ]
                case "\u{0647}": set = ["\u{0647}"]                           // ه -> [ه]
                case "\u{0629}": set = ["\u{0629}"]                           // ة -> [ة]
                case "\u{064A}", "\u{0649}": set = ["\u{064A}", "\u{0649}"]  // ي ى -> [يى]
                case "\u{0648}", "\u{0624}": set = ["\u{0648}", "\u{0624}"]  // و ؤ -> [وؤ]
                case "\u{0626}", "\u{0621}": set = ["\u{0626}", "\u{0621}"]  // ئ ء -> [ئء]
                default: set = []
                }
                if set.isEmpty {
                    py += pyEscapeText(String(ch)) + tashkeelPattern
                    icu += icuLiteral(ch.value) + tashkeelPattern
                    required.append([ch.value])
                } else {
                    py += "[" + String(String.UnicodeScalarView(set)) + "]" + tashkeelPattern
                    icu += icuClass(set.map(\.value)) + tashkeelPattern
                    required.append(set.map(\.value))
                }
            } else {
                py += pyEscapeText(String(ch))
                let cls = ignoreCase ? PyCase.matchingScalars(ch) : [ch.value]
                icu += cls.count == 1 ? icuLiteral(cls[0]) : icuClass(cls)
                required.append(cls)
            }
        }

        if inArabicBlock(last) || last == "\u{0670}" || last == "\u{0671}" {
            let tail = "(?!" + tashkeelPattern + arLetter + ")"
            py += tail
            icu += tail
        } else if isAlnumOrUnderscore(last) {
            py += tailLatin
            icu += "(?!" + icuClass(ignoreCase ? latinWordIgnoreCase : latinWord) + "|" + icuClass([0x27, 0x2019])
                + icuClass(ignoreCase ? asciiLettersIgnoreCase : asciiLetters) + ")"
        }
        return (py, icu, ignoreCase, required)
    }

    static func build(_ orig: String, capsExact: Bool = false) -> FlexibleRegex? {
        guard let p = parts(orig, capsExact: capsExact) else { return nil }
        return FlexibleRegex(pattern: p.python, ignoreCase: p.ignoreCase, hasPrefixGroup: false,
                             icuPattern: p.icu, required: p.required)
    }

    /// `"(?P<pre>[وف]?[بلك]?" + TASHKEEL_PATTERN + ")"`
    static let prefixGroup = "(?P<pre>[\u{0648}\u{0641}]?[\u{0628}\u{0644}\u{0643}]?" + tashkeelPattern + ")"

    /// The user dictionary's pattern (load_user_dictionary): an Arabic entry also matches
    /// after the attached prefixes و ف ب ل ك (لجبران, وجبران), which are kept.
    static func buildUser(_ orig: String) -> FlexibleRegex? {
        guard let p = parts(orig) else { return nil }
        let lead = leadArabic
        if p.python.pyStartsWith(lead) {
            return FlexibleRegex(pattern: lead + prefixGroup + p.python.py(lead.pyLen),
                                 ignoreCase: p.ignoreCase, hasPrefixGroup: true,
                                 icuPattern: lead + prefixGroup + p.icu.py(lead.pyLen),
                                 required: p.required)
        }
        return FlexibleRegex(pattern: p.python, ignoreCase: p.ignoreCase, hasPrefixGroup: false,
                             icuPattern: p.icu, required: p.required)
    }
}

/// A dictionary entry with its pattern (`CompiledRule`).
public struct CompiledRule: Sendable {
    public let original: String
    public let replacement: String
    public let pattern: FlexibleRegex
    /// The replacement as a Python template (`apply_default_rules` passes it to `re.sub`).
    let template: PyTemplate
    /// What a substitution may add to the text (for the pre-filter).
    let addedScalars: [UInt32]
    /// `_latin_to_arabic(rule)` (2.2): written in Latin letters, read in Arabic ones.
    let latinToArabic: Bool

    init(original: String, replacement: String, pattern: FlexibleRegex, asTemplate: Bool) {
        self.original = original
        self.replacement = replacement
        self.pattern = pattern
        latinToArabic = isLatinToArabic(original, replacement)
        if asTemplate {
            template = PyTemplate(replacement, groups: pattern.hasPrefixGroup ? 1 : 0,
                                  names: pattern.hasPrefixGroup ? ["pre"] : [])
            addedScalars = template.literalScalars
        } else {
            template = .literal(replacement)
            addedScalars = replacement.unicodeScalars.map(\.value)
        }
    }
}

/// The set of scalars of a text (for `FlexibleRegex.mayMatch`).
@inline(__always)
func scalarSet(_ s: String) -> Set<UInt32> {
    var set = Set<UInt32>(minimumCapacity: 64)
    for u in s.unicodeScalars { set.insert(u.value) }
    return set
}

/// A `PyRegex` compiled once, on first use, from any thread.
final class LazyRegex: @unchecked Sendable {
    let pattern: String
    private let state = OSAllocatedUnfairLock<PyRegex?>(initialState: nil)

    init(_ pattern: String) { self.pattern = pattern }

    var regex: PyRegex {
        state.withLock { r in
            if let r { return r }
            let compiled = PyRegex(pattern)
            r = compiled
            return compiled
        }
    }

    var isCompiled: Bool { state.withLock { $0 != nil } }
}
