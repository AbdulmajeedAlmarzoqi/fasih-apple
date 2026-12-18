// The phonetiser of the Arabic neural voices: Buckwalter transliteration, phonemes and the
// models' symbols.
//
// Nawar Halabi's Arabic Phonetiser (https://github.com/nawarhalabi/Arabic-Phonetiser,
// CC BY-NC 4.0), as nipponjo adapts it in tts_arabic (https://github.com/nipponjo/tts_arabic,
// MIT): text/phonetise_buckwalter.py, text/symbols.py and text/__init__.py, the files Fasih
// downloads with its neural runtime. With Fasih's patch of `isFixedWord` (neural.py,
// `_fix_fixed_words`, by Riad Assoum, Fasih, GPL-3.0): a word is looked up in the table of
// irregular words with all its letters.
//
// Licence: this file is under CC BY-NC 4.0 (https://creativecommons.org/licenses/by-nc/4.0/),
// for noncommercial use only, unlike the rest of this project (GPL-3.0): it ports Nawar Halabi's
// phonetiser, which keeps that licence in tts_arabic (as tts_arabic's NOTICE.md says). nipponjo's
// own code in tts_arabic is MIT. Only the optional neural voices use this file. See
// licenses/NOTICE.md beside it.
//
// Ported one rule at a time, Python quirks included, and checked against the Python on a
// fixture (Tests/FasihNeuralTextTests). Everything works on code points, never on Swift's
// grapheme clusters.

/// Buckwalter transliteration, as tts_arabic writes it (`arabic_to_buckwalter`,
/// `buckwalter_to_arabic`): one ASCII character per Arabic letter or mark; any other
/// character is kept as it is.
public enum Buckwalter {
    static let pairs: [(UInt32, Unicode.Scalar)] = [
        (0x0628, "b"), (0x0630, "*"), (0x0637, "T"), (0x0645, "m"),
        (0x062A, "t"), (0x0631, "r"), (0x0638, "Z"), (0x0646, "n"),
        (0x062B, "^"), (0x0632, "z"), (0x0639, "E"), (0x0647, "h"),
        (0x062C, "j"), (0x0633, "s"), (0x063A, "g"), (0x062D, "H"),
        (0x0642, "q"), (0x0641, "f"), (0x062E, "x"), (0x0635, "S"),
        (0x0634, "$"), (0x062F, "d"), (0x0636, "D"), (0x0643, "k"),
        (0x0623, ">"), (0x0621, "'"), (0x0626, "}"), (0x0624, "&"),
        (0x0625, "<"), (0x0622, "|"), (0x0627, "A"), (0x0649, "Y"),
        (0x0629, "p"), (0x064A, "y"), (0x0644, "l"), (0x0648, "w"),
        (0x064B, "F"), (0x064C, "N"), (0x064D, "K"), (0x064E, "a"),
        (0x064F, "u"), (0x0650, "i"), (0x0651, "~"), (0x0652, "o"),
    ]

    /// U+0621...U+0652, indexed from U+0621 (nil: not mapped).
    static let fromTable: [Unicode.Scalar?] = {
        var t = [Unicode.Scalar?](repeating: nil, count: 0x0652 - 0x0621 + 1)
        for (a, b) in pairs { t[Int(a) - 0x0621] = b }
        return t
    }()

    /// Indexed by ASCII value (nil: not mapped).
    static let toTable: [Unicode.Scalar?] = {
        var t = [Unicode.Scalar?](repeating: nil, count: 128)
        for (a, b) in pairs { t[Int(b.value)] = Unicode.Scalar(a)! }
        return t
    }()

    @inline(__always)
    static func fromArabic(_ c: Unicode.Scalar) -> Unicode.Scalar {
        let v = c.value
        if v >= 0x0621 && v <= 0x0652, let b = fromTable[Int(v) - 0x0621] { return b }
        return c
    }

    static func fromArabic(_ s: [Unicode.Scalar]) -> [Unicode.Scalar] { s.map(fromArabic) }

    /// `arabic_to_buckwalter`.
    public static func fromArabic(_ s: String) -> String {
        String(scalars: s.unicodeScalars.map(fromArabic))
    }

    /// `buckwalter_to_arabic`.
    public static func toArabic(_ s: String) -> String {
        String(scalars: s.unicodeScalars.map { c in
            if c.value < 128, let a = toTable[Int(c.value)] { return a }
            return c
        })
    }
}

/// The phonetiser: Buckwalter text to phonemes (`process_utterance`), and phonemes to the
/// models' symbols (`phonemes_to_tokens`).
///
/// A word can have several pronunciations in the Python (a table hit, then every
/// combination of the rules' alternatives); only the first is ever read, so only the first
/// is made here: the table's, else the first choice of every alternative.
public enum ArabicPhonetiser {
    // MARK: - symbols (symbols.py)

    static let padding = "_pad_", eos = "_eos_", silence = "_sil_", doubling = "_dbl_", separator = "_+_"

    /// `symbols`: the models' 44 symbols; a symbol's index is its id (`NeuralArabic.symbols`).
    static let symbols: [String] = [
        padding, eos, silence, doubling, separator,
        ".", ",", "?", "!",
        "<", "b", "t", "^", "j", "H", "x", "d", "*", "r", "z", "s", "$", "S", "D", "T", "Z",
        "E", "g", "f", "q", "k", "l", "m", "n", "h", "w", "y", "v",
        "a", "u", "i", "aa", "uu", "ii",
    ]

    /// `phon_to_id`.
    static let phonToID: [String: Int64] = {
        var d: [String: Int64] = [:]
        for (i, s) in symbols.enumerated() { d[s] = Int64(i) }
        return d
    }()

    /// `vowel_map` (its keys are `vowels`).
    static let vowelMap: [String: String] = [
        "aa": "aa", "AA": "aa",
        "uu0": "uu", "uu1": "uu", "UU0": "uu", "UU1": "uu",
        "ii0": "ii", "ii1": "ii", "II0": "ii", "II1": "ii",
        "a": "a", "A": "a",
        "u0": "u", "u1": "u", "U0": "u", "U1": "u",
        "i0": "i", "i1": "i", "I0": "i", "I1": "i",
    ]

    /// `phonemes_to_tokens(phonemes, append_space=True)`: "sil" goes, "+" (between words)
    /// becomes "_+_", a doubled consonant becomes the consonant and "_dbl_", vowels lose
    /// their variants (aa, a, uu, u...), and "_+_", "_eos_" end the list.
    public static func phonemesToTokens(_ phonemes: String) -> [String] {
        var s = Array(phonemes.unicodeScalars)
        s = replacing(s, ["s", "i", "l"], [])
        s = replacing(s, ["+"], ["_", "+", "_"])
        var list: [String] = []
        var cur = String.UnicodeScalarView()
        for c in s {
            if c.pyIsSpace {
                if !cur.isEmpty { list.append(String(cur)); cur = String.UnicodeScalarView() }
            } else {
                cur.append(c)
            }
        }
        if !cur.isEmpty { list.append(String(cur)) }
        // Python enumerates the list while inserting into it: an inserted "_dbl_" is visited too.
        var i = 0
        while i < list.count {
            let phon = list[i].unicodeScalars
            if phon.count == 2, vowel(list[i]) == nil, phon.first == phon.last {
                list[i] = String(phon.first!)
                list.insert(doubling, at: i + 1)
            }
            if let v = vowel(list[i]) { list[i] = v }
            i += 1
        }
        list.append(separator)
        list.append(eos)
        return list
    }

    /// `vowel_map[p]` for a vowel, nil for anything else (the keys are ASCII: a string with
    /// any other character is never one, whatever Swift's canonical equivalence says).
    @inline(__always)
    static func vowel(_ p: String) -> String? {
        p.utf8.count <= 3 && p.utf8.allSatisfy({ $0 < 128 }) ? vowelMap[p] : nil
    }

    // MARK: - process_utterance

    /// `process_utterance`: the phonemes of each word separated by " ", words by " + ";
    /// punctuation rides on the word before it.
    public static func processUtterance(_ buckwalter: String) -> String {
        processUtterance(Array(buckwalter.unicodeScalars))
    }

    /// One entry of `phonemes`: a word's phonemes (a list), or a punctuation mark that had
    /// no word before it (a Python string, which later punctuation is added to and which
    /// is joined character by character: the same text as a list of those characters).
    enum Entry {
        case list([String])
        case chars(String)
    }

    static func processUtterance(_ buckwalter: [Unicode.Scalar]) -> String {
        var phonemes: [Entry] = []
        for word in preprocess(buckwalter) {
            if word == ["-"] || word == ["s", "i", "l"] {
                phonemes.append(.list(["sil"]))
                continue
            }
            if word.count == 1, isPunctuation(word[0]) {
                let p = String(word[0])
                // `phonemes[-1] += phonemes_word`: a list is extended by the string's
                // characters (one here), a string is concatenated
                if let last = phonemes.indices.last {
                    switch phonemes[last] {
                    case .list(let l): phonemes[last] = .list(l + [p])
                    case .chars(let s): phonemes[last] = .chars(s + p)
                    }
                } else {
                    phonemes.append(.chars(p))
                }
                continue
            }
            phonemes.append(.list(processWord(word)))
        }
        var out = ""
        for (k, e) in phonemes.enumerated() {
            if k > 0 { out += " + " }
            switch e {
            case .list(let l): out += l.joined(separator: " ")
            case .chars(let s): out += s.unicodeScalars.map { String($0) }.joined(separator: " ")
            }
        }
        return out
    }

    // MARK: - preprocess_utterance

    /// `preprocess_utterance`: normalisation, the hamza a short vowel implies, punctuation
    /// split from the word before it, then `split(' ')`.
    static func preprocess(_ input: [Unicode.Scalar]) -> [[Unicode.Scalar]] {
        var u = input
        u = replacing(u, ["A", "F"], ["F"])
        u = replacing(u, ["\u{0640}"], [])
        u = replacing(u, ["o"], [])
        u = replacing(u, ["a", "A"], ["A"])
        u = replacing(u, ["a", "Y"], ["Y"])
        u = replacing(u, [" ", "A"], [" "])
        u = replacing(u, ["F"], ["a", "n"])
        u = replacing(u, ["N"], ["u", "n"])
        u = replacing(u, ["K"], ["i", "n"])
        u = replacing(u, ["|"], [">", "A"])
        u = replacing(u, ["i", "~"], ["~", "i"])
        u = replacing(u, ["a", "~"], ["~", "a"])
        u = replacing(u, ["u", "~"], ["~", "u"])
        u = replacing(u, ["A", "i"], ["<", "i"])
        u = replacing(u, ["A", "a"], [">", "a"])
        u = replacing(u, ["A", "u"], [">", "u"])
        // re.sub('^>([^auAw])', '>a\\1')
        if u.count >= 2, u[0] == ">", !"auAw".unicodeScalars.contains(u[1]) {
            u.insert("a", at: 1)
        }
        // re.sub(' >([^auAw ])', ' >a\\1')
        u = scan(u) { s, i, out in
            guard s[i] == " ", i + 2 < s.count, s[i + 1] == ">", !"auAw ".unicodeScalars.contains(s[i + 2]) else { return 0 }
            out += [" ", ">", "a", s[i + 2]]
            return 3
        }
        // re.sub('<([^i])', '<i\\1')
        u = scan(u) { s, i, out in
            guard s[i] == "<", i + 1 < s.count, s[i + 1] != "i" else { return 0 }
            out += ["<", "i", s[i + 1]]
            return 2
        }
        // re.sub("(\S)(\.|\?|,|!)", "\\1 \\2")
        u = scan(u) { s, i, out in
            guard !s[i].pyIsSpace, i + 1 < s.count, isPunctuation(s[i + 1]) else { return 0 }
            out += [s[i], " ", s[i + 1]]
            return 2
        }
        return u.split(separator: " ", omittingEmptySubsequences: false).map(Array.init)
    }

    /// A left-to-right, non-overlapping substitution (`re.sub`): `step` writes the
    /// replacement of a match at `i` and returns its length, or returns 0 for no match.
    static func scan(_ s: [Unicode.Scalar],
                     _ step: ([Unicode.Scalar], Int, inout [Unicode.Scalar]) -> Int) -> [Unicode.Scalar] {
        var out: [Unicode.Scalar] = []
        out.reserveCapacity(s.count + 8)
        var i = 0
        while i < s.count {
            let n = step(s, i, &out)
            if n > 0 { i += n } else { out.append(s[i]); i += 1 }
        }
        return out
    }

    /// `str.replace(old, new)`: left to right, non-overlapping.
    static func replacing(_ s: [Unicode.Scalar], _ old: [Unicode.Scalar], _ new: [Unicode.Scalar]) -> [Unicode.Scalar] {
        guard let first = old.first, s.contains(first) else { return s }
        var out: [Unicode.Scalar] = []
        out.reserveCapacity(s.count)
        var i = 0
        let n = old.count
        while i < s.count {
            if s[i] == first, i + n <= s.count, s[i..<(i + n)].elementsEqual(old) {
                out += new
                i += n
            } else {
                out.append(s[i])
                i += 1
            }
        }
        return out
    }

    // MARK: - character classes

    /// `punctuation`
    @inline(__always)
    static func isPunctuation(_ c: Unicode.Scalar) -> Bool { c == "." || c == "," || c == "?" || c == "!" }

    /// `consonants`
    @inline(__always)
    static func isConsonant(_ c: Unicode.Scalar) -> Bool {
        switch c {
        case ">", "<", "}", "&", "'", "b", "t", "^", "j", "H", "x", "d", "*", "r",
             "z", "s", "$", "S", "D", "T", "Z", "E", "g", "f", "q", "k", "l", "m", "n", "h", "|":
            return true
        default:
            return false
        }
    }

    /// `emphatics`
    @inline(__always)
    static func isEmphatic(_ c: Unicode.Scalar) -> Bool {
        switch c {
        case "D", "S", "T", "Z", "g", "x", "q": return true
        default: return false
        }
    }

    /// `forwardEmphatics`
    @inline(__always)
    static func isForwardEmphatic(_ c: Unicode.Scalar) -> Bool { c == "g" || c == "x" }

    /// `diacritics`
    @inline(__always)
    static func isDiacritic(_ c: Unicode.Scalar) -> Bool { isDiacriticWithoutShadda(c) || c == "~" }

    /// `diacriticsWithoutShadda`
    @inline(__always)
    static func isDiacriticWithoutShadda(_ c: Unicode.Scalar) -> Bool {
        switch c {
        case "o", "a", "u", "i", "F", "N", "K": return true
        default: return false
        }
    }

    /// `c in vowelMap`
    @inline(__always)
    static func inVowelMap(_ c: Unicode.Scalar) -> Bool {
        switch c {
        case "A", "Y", "w", "y", "a", "u", "i": return true
        default: return false
        }
    }

    /// `unambiguousConsonantMap`: every one maps to itself, but the hamzas to "<".
    @inline(__always)
    static func unambiguous(_ c: Unicode.Scalar) -> String? {
        switch c {
        case "b", "*", "T", "m", "t", "r", "Z", "n", "^", "z", "E", "h",
             "j", "s", "g", "H", "q", "f", "x", "S", "$", "d", "D", "k":
            return String(c)
        case ">", "'", "}", "&", "<":
            return "<"
        default:
            return nil
        }
    }

    // MARK: - fixed words

    enum Fixed {
        case one(String)
        case many([String])
    }

    /// `fixedWords`: words with irregular pronunciations, by their letters.
    static let fixedWords: [String: Fixed] = [
        "h*A": .many(["h aa * aa", "h aa * a"]),
        "h*h": .many(["h aa * i0 h i0", "h aa * i1 h"]),
        "h*An": .many(["h aa * aa n i0", "h aa * aa n"]),
        "h&lA'": .many(["h aa < u0 l aa < i0", "h aa < u0 l aa <"]),
        "*lk": .many(["* aa l i0 k a", "* aa l i0 k"]),
        "k*lk": .many(["k a * aa l i0 k a", "k a * aa l i1 k"]),
        "*lkm": .one("* aa l i0 k u1 m"),
        ">wl}k": .many(["< u0 l aa < i0 k a", "< u0 l aa < i1 k"]),
        "Th": .one("T aa h a"),
        "lkn": .many(["l aa k i0 nn a", "l aa k i1 n"]),
        "lknh": .one("l aa k i0 nn a h u0"),
        "lknhm": .one("l aa k i0 nn a h u1 m"),
        "lknk": .many(["l aa k i0 nn a k a", "l aa k i0 nn a k i0"]),
        "lknkm": .one("l aa k i0 nn a k u1 m"),
        "lknkmA": .one("l aa k i0 nn a k u0 m aa"),
        "lknnA": .one("l aa k i0 nn a n aa"),
        "AlrHmn": .many(["rr a H m aa n i0", "rr a H m aa n"]),
        "Allh": .many(["ll aa h i0", "ll aa h", "ll AA h u0", "ll AA h a", "ll AA h", "ll A"]),
        "h*yn": .many(["h aa * a y n i0", "h aa * a y n"]),
        "nt": .one("n i1 t"),
        "fydyw": .one("v i0 d y uu1"),
        "lndn": .one("l A n d u1 n"),
    ]

    /// Fasih's `isFixedWord` (neural.py, `_fix_fixed_words`): the word's first pronunciation
    /// from the table, looked up with all its letters (only the vowel marks go). For a
    /// pronunciation list, the one whose last phoneme suits the word's last letter. When that
    /// letter is not mapped, the Python compares with the letter itself as a string (`in` is
    /// then a substring test).
    static func fixedPronunciation(_ word: [Unicode.Scalar]) -> [String]? {
        let letters = word.filter { !"aiuo~FNK`".unicodeScalars.contains($0) }
        // the table's keys are ASCII: any other character means no hit
        guard letters.allSatisfy({ $0.isASCII }), let hit = fixedWords[String(scalars: letters)] else { return nil }
        switch hit {
        case .one(let p):
            return p.pySplit(" ")
        case .many(let list):
            let lastChoices: [String]?
            var lastString = ""
            if let c = word.last {
                switch c {
                case "a": lastChoices = ["a", "A"]
                case "A": lastChoices = ["aa"]
                case "u": lastChoices = ["u0"]
                case "i": lastChoices = ["i0"]
                default:
                    if let m = unambiguous(c) { lastChoices = [m] } else { lastChoices = nil; lastString = String(c) }
                }
            } else {
                lastChoices = nil
            }
            for p in list {
                let phones = p.pySplit(" ")
                let end = phones.last!
                let ok: Bool
                if let choices = lastChoices {
                    ok = choices.contains(end)
                } else {
                    // `end in last`, last a string of at most one character
                    ok = end.isEmpty || end.unicodeScalars.elementsEqual(lastString.unicodeScalars)
                }
                if ok { return phones }
            }
            return nil
        }
    }

    // MARK: - process_word

    /// One element of `phones`: a phoneme, or a list of alternatives, of which only the first
    /// is ever read. A shadda doubles a phoneme's string and a list's length (its first
    /// alternative stays).
    struct Phone {
        var value: String
        var alternatives: Bool

        init(_ value: String, alternatives: Bool = false) {
            self.value = value
            self.alternatives = alternatives
        }

        mutating func double() {
            if !alternatives { value += value }
        }
    }

    /// `process_word` for a word that is not punctuation: its first pronunciation, after the
    /// clean-up of duplicate vowels, y and w.
    static func processWord(_ w: [Unicode.Scalar]) -> [String] {
        if let fixed = fixedPronunciation(w) {
            return cleanUp(fixed)
        }
        let word: [Unicode.Scalar] = ["b", "b"] + w + ["e", "e"]
        var emphatic = false
        var phones: [Phone] = []
        phones.reserveCapacity(w.count + 2)
        for index in 2..<(word.count - 2) {
            let letter = word[index]
            let letter1 = word[index + 1]
            let letter2 = word[index + 2]
            let letter_1 = word[index - 1]
            let letter_2 = word[index - 2]
            // Non-emphatic consonants end the emphatic context. (The Python's list of
            // exceptions is `emphatics + [u'r'""", u'l'"""]`, whose last item is the string
            // "r, u'l'": ra and lam end it too.)
            if (isConsonant(letter) || letter == "w" || letter == "y") && !isEmphatic(letter) {
                emphatic = false
            }
            if isEmphatic(letter) { emphatic = true }
            if isEmphatic(letter1) && !isForwardEmphatic(letter1) { emphatic = true }

            if let c = unambiguous(letter) { phones.append(Phone(c)) }

            if letter == "l" {
                // the article's lam before a sun letter is not said
                if !isDiacritic(letter1) && !inVowelMap(letter1) && letter2 == "~" {
                    phones.append(Phone(""))
                } else {
                    phones.append(Phone("l"))
                }
            }

            if letter == "~" && letter_1 != "w" && letter_1 != "y" && !phones.isEmpty {
                phones[phones.count - 1].double()
            }

            if letter == "|" {
                // maddaMap: [<, aa] or [<, AA]
                phones.append(Phone("<", alternatives: true))
            }

            if letter == "p" {
                phones.append(Phone(isDiacritic(letter1) ? "t" : ""))
            }

            guard inVowelMap(letter) else { continue }

            if letter == "w" || letter == "y" {
                let isW = letter == "w"
                let long = isW ? (emphatic ? "UU0" : "uu0") : (emphatic ? "II0" : "ii0")
                if isDiacriticWithoutShadda(letter1) || letter1 == "A" || letter1 == "Y"
                    || ((letter1 == "w" || letter1 == "y")
                        && !(isDiacritic(letter2) || letter2 == "A" || letter2 == "w" || letter2 == "y"))
                    || (isDiacriticWithoutShadda(letter_1) && (isConsonant(letter1) || letter1 == "e")) {
                    if (isW && letter_1 == "u" && !(letter1 == "a" || letter1 == "i" || letter1 == "A" || letter1 == "Y"))
                        || (!isW && letter_1 == "i" && !(letter1 == "a" || letter1 == "u" || letter1 == "A" || letter1 == "Y")) {
                        phones.append(Phone(long))
                    } else if letter1 == "A" && isW && letter2 == "e" {
                        phones.append(Phone("w", alternatives: true))  // [w, uu0]
                    } else {
                        phones.append(Phone(String(letter)))
                    }
                } else if letter1 == "~" {
                    if letter_1 == "a" || (isW && (letter_1 == "i" || letter_1 == "y")) || (!isW && (letter_1 == "w" || letter_1 == "u")) {
                        phones.append(Phone(String(letter)))
                        phones.append(Phone(String(letter)))
                    } else {
                        phones.append(Phone(isW ? "uu0" : "ii0"))
                        phones.append(Phone(String(letter)))
                    }
                } else if (isConsonant(letter_1) || letter_1 == "u" || letter_1 == "i") && letter1 == "e" {
                    // a final waw or ya could be shortened: [uu0, u0]
                    phones.append(Phone(long, alternatives: true))
                } else {
                    phones.append(Phone(long))
                }
            }

            if letter == "u" || letter == "i" {
                // kasra and damma are milder before a final silent consonant
                let mild = (unambiguous(letter1) != nil || letter1 == "l") && letter2 == "e" && word.count > 7
                let v = letter == "u" ? (emphatic ? "U" : "u") : (emphatic ? "I" : "i")
                phones.append(Phone(v + (mild ? "1" : "0")))
            }

            if letter == "a" || letter == "A" || letter == "Y" {
                if letter == "A" && (letter_1 == "w" || letter_1 == "k") && letter_2 == "b" {
                    // wa-/ka- + the article's alif: [a, aa]
                    phones.append(Phone("a", alternatives: true))
                } else if letter == "A" && (letter_1 == "u" || letter_1 == "i") {
                    // nothing
                } else if letter == "A" && letter_1 == "w" && letter1 == "e" {
                    // waw al-jama'a: [aa, '']
                    phones.append(Phone("aa", alternatives: true))
                } else if (letter == "A" || letter == "Y") && letter1 == "e" {
                    // [aa, a] or [AA, A]
                    phones.append(Phone(emphatic ? "AA" : "aa", alternatives: true))
                } else if letter == "a" {
                    phones.append(Phone(emphatic ? "A" : "a"))
                } else {
                    phones.append(Phone(emphatic ? "AA" : "aa"))
                }
            }
        }
        var pronunciation: [String] = []
        pronunciation.reserveCapacity(phones.count)
        for p in phones where !p.value.isEmpty { pronunciation.append(p.value) }
        return cleanUp(pronunciation)
    }

    /// The Python's house keeping of a pronunciation: duplicate vowels merge, duplicate y and
    /// w double. `prevLetter` is the phoneme before it was changed; the indexes to delete are
    /// deleted from the last one listed to the first.
    static func cleanUp(_ input: [String]) -> [String] {
        var p = input
        var prevLetter = ""
        var toDelete: [Int] = []
        for i in 0..<p.count {
            let letter = p[i]
            switch letter {
            case "aa", "uu0", "ii0", "AA", "UU0", "II0":
                if prevLetter.lowercased() == String(letter.dropFirst()).lowercased() {
                    toDelete.append(i - 1)
                    p[i] = String(p[i - 1].unicodeScalars.first!) + p[i - 1]
                }
            case "u0", "i0":
                if prevLetter.lowercased() == letter.lowercased() {
                    toDelete.append(i - 1)
                    p[i] = p[i - 1]
                }
            case "y", "w":
                if prevLetter == letter {
                    p[i - 1] += p[i - 1]
                    toDelete.append(i)
                }
            default:
                break
            }
            prevLetter = letter
        }
        // the indexes only grow and none comes twice: deleted from the last, each is in range
        for k in toDelete.reversed() where k < p.count {
            p.remove(at: k)
        }
        return p
    }
}
