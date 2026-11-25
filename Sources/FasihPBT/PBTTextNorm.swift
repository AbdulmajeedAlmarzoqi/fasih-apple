import Foundation
import FasihTextSupport

/// PlanetBlindTech's Arabic text normalization as Fasih ships it (pbt/pbt_textnorm.py):
/// presentation-form cleanup, names of single characters, detection of pre-diacritized
/// spellings, the fixes applied after diacritization (tanween, bare hamza, shadda order),
/// and the module's number / Latin normalizer (`normalize`, `ArNorm`, `Num2WordsAr`,
/// `LatinTransliterator`).
///
/// Functions that read the dictionaries take the loaded `DictionaryManager` (the Python
/// reads dictionary_manager's module globals).
public enum PBTTextNorm {
    // MARK: - presentation forms, digits

    /// `PF_MAP`: Arabic presentation forms (and Persian ک ی ۀ) to the standard letters.
    public static let pfMap: [Unicode.Scalar: String] = {
        var m: [Unicode.Scalar: String] = [:]
        for (k, v) in PBTStrings.pfMap { m[k.unicodeScalars.first!] = v }
        return m
    }()

    /// `SHADDA`
    public static let shadda: Unicode.Scalar = "\u{0651}"

    /// `normalize_presentation_forms(text)`: drops invisible format characters (zero-width
    /// and bidi controls, word joiner, BOM, soft hyphen) and maps presentation forms.
    public static func normalizePresentationForms(_ text: String) -> String {
        if text.isEmpty { return text }
        var sb = String.UnicodeScalarView()
        for c in text.unicodeScalars {
            let code = c.value
            if (0x200B <= code && code <= 0x200F) || (0x202A <= code && code <= 0x202E)
                || (0x2060 <= code && code <= 0x2069) || code == 0xFEFF || code == 0x00AD {
                continue
            }
            if let m = pfMap[c] { sb.append(contentsOf: m.unicodeScalars) } else { sb.append(c) }
        }
        return String(sb)
    }

    /// `fold_digits(text)`: Arabic-Indic and Persian digits to ASCII.
    public static func foldDigits(_ text: String) -> String {
        if text.isEmpty { return text }
        var sb = String.UnicodeScalarView()
        for c in text.unicodeScalars {
            if c.value >= 0x0660 && c.value <= 0x0669 {
                sb.append(Unicode.Scalar(0x30 + (c.value - 0x0660))!)
            } else if c.value >= 0x06F0 && c.value <= 0x06F9 {
                sb.append(Unicode.Scalar(0x30 + (c.value - 0x06F0))!)
            } else {
                sb.append(c)
            }
        }
        return String(sb)
    }

    // MARK: - names

    /// `is_pre_diacritized_spelling(text)`: the text is exactly one of the dictionary's
    /// character, diacritic or symbol names (already vowelled, so it is not diacritized again).
    public static func isPreDiacritizedSpelling(_ text: String, dictionaries: DictionaryManager) -> Bool {
        if text.isEmpty { return false }
        return dictionaries.isSpellingValue(text)
    }

    /// `name_lone_diacritics(marks)`
    public static func nameLoneDiacritics(_ marks: String, dictionaries dm: DictionaryManager) -> String? {
        let charNames = dm.charNames
        let diacNames = dm.diacriticNames

        let core = Array(marks.pyReplace("\u{0640}", "").unicodeScalars)
        if core.isEmpty {
            if let v = diacNames["\u{0640}"] { return v }
            if let v = charNames["\u{0640}"] { return v }
            return PBTStrings.kashida
        }

        if core.count == 1 {
            let c = String(core[0])
            if let v = diacNames[c] { return v }
            if let v = charNames[c] { return v }
        }

        if core.count == 2 {
            let c1 = core[0], c2 = core[1]
            if c1 == shadda || c2 == shadda {
                let vowel = c1 == shadda ? c2 : c1
                switch vowel {
                case "\u{064E}": return PBTStrings.shaddaFatha
                case "\u{064F}": return PBTStrings.shaddaDamma
                case "\u{0650}": return PBTStrings.shaddaKasra
                case "\u{064B}": return PBTStrings.shaddaFathatan
                case "\u{064C}": return PBTStrings.shaddaDammatan
                case "\u{064D}": return PBTStrings.shaddaKasratan
                default: break
                }
            }
        }

        var names: [String] = []
        for c in core {
            // diac_names.get(c) or char_names.get(c): an empty name counts as missing
            let s = String(c)
            guard let nm = nonEmpty(diacNames[s]) ?? nonEmpty(charNames[s]) else { return nil }
            names.append(nm)
        }
        return spaceJoined(names)
    }

    @inline(__always)
    static func nonEmpty(_ s: String?) -> String? { (s?.isEmpty ?? true) ? nil : s }

    /// `_EXTRA_LETTERS` (Fasih): letters of other languages written in Arabic script, and
    /// the lam-alef ligatures.
    public static let extraLetters = PBTDict(PBTStrings.extraLetters)

    /// `[\u064B-\u0652\u0670]`
    @inline(__always)
    static func isHarakah(_ c: Unicode.Scalar) -> Bool {
        (c.value >= 0x064B && c.value <= 0x0652) || c.value == 0x0670
    }

    static let trailingTanweenRx = PyRegex("[\u{064B}-\u{064D}]$")

    /// `get_single_char_name(text)`: the spoken name of a single character (letter, mark,
    /// symbol, emoji, whitespace). Where the Python returns None (no name), this returns ""
    /// (never a name with the shipped data), which the pipeline's `_step` treats the same way:
    /// it keeps its input.
    public static func getSingleCharName(_ text: String, dictionaries dm: DictionaryManager) -> String {
        singleCharName(text, dm) ?? ""
    }

    /// `get_single_char_name(text)`, with Python's None as nil.
    static func singleCharName(_ text: String, _ dm: DictionaryManager) -> String? {
        if text.isEmpty { return nil }

        if text.pyEquals(" ") || text.pyEquals("\u{00A0}") || text.pyIsBlank {
            if text.unicodeScalars.contains("\n") { return PBTStrings.newLine }
            if text.unicodeScalars.contains("\t") { return PBTStrings.indent }
            return PBTStrings.space
        }

        let t = foldDigits(text).pyStrip
        if t.isEmpty { return nil }

        let charNames = dm.charNames
        let symbols = dm.symbols
        let diacNames = dm.diacriticNames

        if let v = charNames[t] { return v }
        if let v = extraLetters[t] { return v }
        if let v = symbols[t] { return v }
        if let v = diacNames[t] { return v }

        if t.pyEquals("...") || t.pyEquals("..") { return PBTStrings.ellipsisName }
        if t.pyEquals("--") || t.pyEquals(PBTStrings.emDashes) { return PBTStrings.longDashName }

        // DIACRITIC_ONLY_RE = ^[\u064B-\u065F\u0670\u0640\u06D6-\u06ED]+$
        if t.unicodeScalars.allSatisfy({
            ($0.value >= 0x064B && $0.value <= 0x065F) || $0.value == 0x0670 || $0.value == 0x0640
                || ($0.value >= 0x06D6 && $0.value <= 0x06ED)
        }) {
            if let lone = nameLoneDiacritics(t, dictionaries: dm), !lone.isEmpty { return lone }
        }

        if let fromEmoji = dm.getEmojiOrSymbolName(t), !fromEmoji.isEmpty { return fromEmoji }

        let bareTrimmed = String(scalars: t.unicodeScalars.filter { !isHarakah($0) })
        if !bareTrimmed.isEmpty && (charNames.contains(bareTrimmed) || extraLetters.contains(bareTrimmed)) {
            // Fasih: a letter with its marks is named with them (بَّ -> باء شدة فتحة), as a
            // teacher spells it; the shadda first, then the vowel or tanween
            // (base = char_names.get(...) or _EXTRA_LETTERS[...]; an empty name with no
            // extra letter raises KeyError in Python: unreachable with the shipped data)
            guard let base = nonEmpty(charNames[bareTrimmed]) ?? extraLetters[bareTrimmed] else { return nil }
            // sorted(re.findall(...), key=lambda c: c != shadda): stable, shaddas first
            let found = t.unicodeScalars.filter(isHarakah)
            let marks = found.filter { $0 == shadda } + found.filter { $0 != shadda }
            if !marks.isEmpty {
                let names = marks.map { c -> String? in
                    nonEmpty(diacNames[String(c)]) ?? nameLoneDiacritics(String(c), dictionaries: dm)
                }
                let parts = [base] + names.compactMap { x in (x?.isEmpty ?? true) ? nil : x }
                return spaceJoined(parts.map { trailingTanweenRx.sub("", $0) })
            }
            return base
        }

        return nil
    }

    // MARK: - characters with their marks

    /// `CharWithDiac`: a base character and the marks that follow it.
    public struct CharWithDiac: Sendable, Equatable {
        public var base: Unicode.Scalar
        public var diac: String
        public init(base: Unicode.Scalar, diac: String = "") {
            self.base = base
            self.diac = diac
        }
    }

    /// `_DIAC_RE = [\u064B-\u0652\u0653\u0670]`
    @inline(__always)
    static func isDiac(_ c: Unicode.Scalar) -> Bool {
        (c.value >= 0x064B && c.value <= 0x0653) || c.value == 0x0670
    }

    /// `parse_chars_with_diac(word)`
    public static func parseCharsWithDiac(_ word: String) -> [CharWithDiac] {
        let w = Array(word.unicodeScalars)
        var pairs: [CharWithDiac] = []
        var i = 0
        let n = w.count
        while i < n {
            let base = w[i]
            i += 1
            var diac = String.UnicodeScalarView()
            while i < n && isDiac(w[i]) {
                diac.append(w[i])
                i += 1
            }
            pairs.append(CharWithDiac(base: base, diac: String(diac)))
        }
        return pairs
    }

    /// `is_alif_char(c)`: ا or ى
    public static func isAlifChar(_ c: Unicode.Scalar) -> Bool { c == "\u{0627}" || c == "\u{0649}" }

    /// `is_tanween(c)`
    public static func isTanween(_ c: Unicode.Scalar) -> Bool { c == "\u{064B}" || c == "\u{064C}" || c == "\u{064D}" }

    /// `contains_tanween(diac)`
    public static func containsTanween(_ diac: String) -> Bool { diac.unicodeScalars.contains(where: isTanween) }

    /// `remove_tanween(diac)`
    public static func removeTanween(_ diac: String) -> String { String(scalars: diac.unicodeScalars.filter { !isTanween($0) }) }

    /// `keep_only_tanween(diac)`
    public static func keepOnlyTanween(_ diac: String) -> String { String(scalars: diac.unicodeScalars.filter(isTanween)) }

    @inline(__always)
    static func isShortVowel(_ c: Unicode.Scalar) -> Bool { c == "\u{064E}" || c == "\u{064F}" || c == "\u{0650}" }

    /// `remove_short_vowels(diac)`
    public static func removeShortVowels(_ diac: String) -> String { String(scalars: diac.unicodeScalars.filter { !isShortVowel($0) }) }

    /// `sanitize_char_vowels(base, diac)`: at most a shadda and one vowel (the last tanween,
    /// else the last short vowel, else a sukun). Other marks (madda, dagger alif) are dropped.
    public static func sanitizeCharVowels(_ base: Unicode.Scalar, _ diac: String) -> String {
        if diac.isEmpty { return diac }
        let d = diac.unicodeScalars
        let vowels = d.filter(isShortVowel)
        let hasShadda = d.contains(shadda)
        let tanweens = d.filter(isTanween)
        let hasSukun = d.contains("\u{0652}")

        var res = String.UnicodeScalarView()
        if hasShadda { res.append(shadda) }
        if let t = tanweens.last {
            res.append(t)
        } else if let v = vowels.last {
            res.append(v)
        } else if hasSukun {
            res.append("\u{0652}")
        }
        return String(res)
    }

    static func joined(_ pairs: [CharWithDiac]) -> String {
        var out = String.UnicodeScalarView()
        for cd in pairs {
            out.append(cd.base)
            out.append(contentsOf: cd.diac.unicodeScalars)
        }
        return String(out)
    }

    // MARK: - fixes after diacritization

    /// `fix_bare_hamza_vowel(text)`: a word-initial أ / إ (or one after ال) without a vowel
    /// gets its fatha / kasra; every letter keeps at most a shadda and one vowel; NFC.
    public static func fixBareHamzaVowel(_ text: String) -> String {
        if text.isEmpty { return text }
        let hamzaAbove: Unicode.Scalar = "\u{0623}"
        let hamzaBelow: Unicode.Scalar = "\u{0625}"
        let fatha = "\u{064E}"
        let kasra = "\u{0650}"

        let words = text.pySplitSpace
        var outAll: [String] = []
        outAll.reserveCapacity(words.count)
        for word in words {
            var pairs = parseCharsWithDiac(word)
            for i in pairs.indices {
                if pairs[i].diac.isEmpty || pairs[i].diac.pyEquals(String(shadda)) {
                    let isWordInitial = i == 0
                    let isAfterLam = i >= 2 && pairs[i - 1].base == "\u{0644}" && pairs[i - 2].base == "\u{0627}"
                    if isWordInitial || isAfterLam {
                        if pairs[i].base == hamzaAbove {
                            pairs[i].diac += fatha
                        } else if pairs[i].base == hamzaBelow {
                            pairs[i].diac += kasra
                        }
                    }
                }
                pairs[i].diac = sanitizeCharVowels(pairs[i].base, pairs[i].diac)
            }
            outAll.append(joined(pairs))
        }
        return spaceJoined(outAll).nfc
    }

    /// `dedupe_tanween(text)`: a tanween on the letter before a final alif moves to the
    /// alif (or is dropped when the alif has one), and a letter before a medial alif gets a
    /// fatha; NFC.
    public static func dedupeTanween(_ text: String) -> String {
        if text.isEmpty { return text }
        let words = text.pySplitSpace
        var outAll: [String] = []
        outAll.reserveCapacity(words.count)
        for word in words {
            var pairs = parseCharsWithDiac(word)
            let n = pairs.count
            if n >= 2 {
                for i in 0..<(n - 1) {
                    let isLastAlif = (i + 1 == n - 1) && isAlifChar(pairs[i + 1].base)
                    if !isLastAlif { continue }
                    let consT = containsTanween(pairs[i].diac)
                    let alifT = containsTanween(pairs[i + 1].diac)
                    if consT && alifT {
                        pairs[i].diac = removeTanween(pairs[i].diac)
                    } else if consT && !alifT {
                        let moved = keepOnlyTanween(pairs[i].diac)
                        pairs[i].diac = removeTanween(pairs[i].diac)
                        pairs[i + 1].diac = removeShortVowels(pairs[i + 1].diac) + moved
                    }
                }

                for i in 0..<(n - 1) {
                    if pairs[i + 1].base == "\u{0627}" && i + 1 < n - 1 {
                        let d = pairs[i].diac
                        if d.isEmpty || d.pyEquals("\u{0652}") {
                            pairs[i].diac = "\u{064E}"
                        } else if d.unicodeScalars.contains(shadda) && !d.unicodeScalars.contains(where: isShortVowel) {
                            pairs[i].diac = d + "\u{064E}"
                        }
                    }
                }
            }
            outAll.append(joined(pairs))
        }
        return spaceJoined(outAll).nfc
    }

    // MARK: - the -na pronoun

    /// `NAA_MARKS`
    static let naaMarks: Set<Unicode.Scalar> = ["\u{064B}", "\u{064C}", "\u{064D}", "\u{064E}", "\u{064F}", "\u{0650}", "\u{0651}", "\u{0652}", "\u{0670}"]

    /// `is_naa_mark(c)`
    public static func isNaaMark(_ c: Unicode.Scalar) -> Bool { naaMarks.contains(c) }

    /// `naa_bare(s)`
    public static func naaBare(_ s: String) -> String { String(scalars: s.unicodeScalars.filter { !isNaaMark($0) }) }

    /// `fix_naa_word(o, d)`: a word written ending in نا (original `o`) is diacritized
    /// (`d`) with نَا (or نَّا).
    public static func fixNaaWord(_ o: String, _ d: String) -> String {
        let nun: Unicode.Scalar = "\u{0646}"
        let alif: Unicode.Scalar = "\u{0627}"
        let fatha: Unicode.Scalar = "\u{064E}"
        let tanweens: Set<Unicode.Scalar> = ["\u{064B}", "\u{064C}", "\u{064D}"]

        let ob = naaBare(o)
        if !ob.pyEndsWith("\u{0646}\u{0627}") { return d }

        let chars = Array(d.unicodeScalars)
        let n = chars.count
        var ai = -1
        for k in stride(from: n - 1, through: 0, by: -1) where chars[k] == alif {
            ai = k
            break
        }
        if ai < 0 { return d }

        let tail = chars[(ai + 1)..<n].filter { !isNaaMark($0) }
        var j = ai - 1
        while j >= 0 && isNaaMark(chars[j]) { j -= 1 }
        if j < 0 { return d }

        let hadShadda = chars[(j + 1)..<ai].contains(shadda)
        var out = String.UnicodeScalarView()
        let keepUpTo = chars[j] != nun ? j + 1 : j  // the nun itself is written again
        for k in 0..<keepUpTo where !tanweens.contains(chars[k]) { out.append(chars[k]) }
        out.append(nun)
        if hadShadda { out.append(shadda) }
        out.append(fatha)
        out.append(alif)
        out.append(contentsOf: tail)
        return String(out)
    }

    /// `fix_naa_pronoun(original, diacritized)`: `fix_naa_word` word by word.
    public static func fixNaaPronoun(_ original: String, _ diacritized: String) -> String {
        if original.isEmpty || diacritized.isEmpty { return diacritized }
        let oWords = original.pySplitSpace
        let dWords = diacritized.pySplitSpace
        if oWords.count != dWords.count {
            if oWords.count == 1 && dWords.count == 1 {
                return fixNaaWord(original, diacritized)
            }
            return diacritized
        }
        return spaceJoined(zip(oWords, dWords).map { fixNaaWord($0, $1) })
    }

    // MARK: - mark order

    static let tanweenAlifRx = PyRegex("(?<![\\u0648\\u0648\\u0651])\\u064B\\u0627")

    /// `swap_tanween_fatha_alif(text)`: ًا -> اً (not after و or a shadda), and ًى -> ىً.
    public static func swapTanweenFathaAlif(_ text: String) -> String {
        if text.isEmpty { return text }
        var res = tanweenAlifRx.sub(text) { _ in "\u{0627}\u{064B}" }
        res = res.pyReplace("\u{064B}\u{0649}", "\u{0649}\u{064B}")
        return res
    }

    static let shaddaPairRx = PyRegex("(\\u0651)([\\u064B-\\u0650\\u0652\\u0670])|([\\u064B-\\u0650\\u0652\\u0670])(\\u0651)")
    static let harakahShaddaRx = PyRegex("([\\u064B-\\u0650\\u0652\\u0670])(\\u0651)")
    static let shaddaHarakahRx = PyRegex("(\\u0651)([\\u064B-\\u0650\\u0652\\u0670])")

    /// `swap_shadda_harakah(text)`: reverses the order of a shadda and a harakah wherever
    /// they are together (shadda + harakah -> harakah + shadda, and the other way).
    public static func swapShaddaHarakah(_ text: String) -> String {
        if text.isEmpty { return text }
        return shaddaPairRx.sub(text) { m in
            m.group(1) != nil ? (m.group(2)! + m.group(1)!) : (m.group(4)! + m.group(3)!)
        }
    }

    /// `shadda_before_harakah(text)`: [harakah][shadda] -> [shadda][harakah].
    public static func shaddaBeforeHarakah(_ text: String) -> String {
        if text.isEmpty { return text }
        return harakahShaddaRx.sub("\\2\\1", text)
    }

    /// `harakah_before_shadda(text)`: [shadda][harakah] -> [harakah][shadda].
    public static func harakahBeforeShadda(_ text: String) -> String {
        if text.isEmpty { return text }
        return shaddaHarakahRx.sub("\\2\\1", text)
    }

    static let sukoonTanweenRx = pyRe(PBTStrings.sukoonTanweenPattern)
    static let sukoonTaRx = pyRe(PBTStrings.sukoonTaPattern)
    static let sukoonDiacRx = pyRe(PBTStrings.sukoonDiacPattern)

    /// `sukoonize_end_of_sentence(text)`: the last word loses its final vowel (pausal form),
    /// unless it ends in tanween fath; a final ة loses its marks.
    public static func sukoonizeEndOfSentence(_ text: String) -> String {
        if text.isEmpty || text.pyIsBlank { return text }
        if sukoonTanweenRx.search(text) != nil { return text }
        if sukoonTaRx.search(text) != nil {
            return sukoonTaRx.sub("\\1", text)
        }
        return sukoonDiacRx.sub("\\1\\2\\3", text)
    }

    // MARK: - normalize

    /// `normalize(text, is_single_char_request)`: tatweel and presentation forms removed,
    /// Latin words transliterated, then a single character is named (if asked) or numbers,
    /// dates, times, symbols... are read (`ArNorm.normalize`).
    public static func normalize(_ text: String, isSingleCharRequest: Bool = false, dictionaries dm: DictionaryManager) -> String {
        if text.isEmpty || text.pyIsBlank { return text }
        var t = text.pyReplace("\u{0640}", "")
        t = normalizePresentationForms(t)
        t = LatinTransliterator.transliterate(t)
        if isSingleCharRequest {
            if let single = singleCharName(t, dm), !single.isEmpty {
                return single
            }
        }
        return ArNorm.normalize(foldDigits(t), dictionaries: dm)
    }
}
