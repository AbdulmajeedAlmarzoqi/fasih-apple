// The Arabic text front end of Fasih 2.2's neural voices: diacritized Arabic to the models'
// symbol ids.
//
// Port of Fasih's neural.py (`token_ids`, `fix_text` and its helpers `_allah`, `_said`,
// `_bare`, `_ending_dropped`, `_long_after_ka_wa`, `_long_final_naa`) and of the synth
// driver's `_neural_pieces` and pause between pieces (__init__.py), by Riad Assoum (Fasih,
// GPL-3.0). The phonetiser they feed is in ArabicPhonetiser.swift: Nawar Halabi's Arabic
// Phonetiser (CC BY-NC 4.0) as nipponjo's tts_arabic adapts it (MIT), with Fasih's patch.
//
// Checked against the Python, code point for code point, on a fixture
// (Tests/FasihNeuralTextTests). Arabic literals are written as \u{} escapes: typed, Arabic
// marks lose their order.

import FasihTextSupport

/// The neural voices' Arabic front end: Fasih's fixes of the diacritized text, the
/// phonetiser, Fasih's fixes of its symbols, and the symbol ids the models read. Also the
/// pieces the driver reads a long text in, and the pause it puts between two of them.
///
/// Pure functions of their input; safe from any thread.
public enum NeuralArabic {
    /// The models' 44 symbols (tts_arabic's `symbols`); a symbol's index is its id.
    public static let symbols: [String] = ArabicPhonetiser.symbols

    /// `neural.fix_text`: Fasih's diacritized text as the neural front end reads it right:
    /// the name of God with its prefix and long a; hamzat al-wasl said at the start of speech
    /// or after a pause; the silent alif after waw al-jama'a and fathatan dropped; -an on
    /// alif maqsura as -an inside a sentence and -ā at a pause; the dagger alif as a long a;
    /// words whose spelling hides a long vowel or shows a silent letter (هذا، ذلك، لكن،
    /// أولئك، الرحمن، عمرو...) as they are said; ta marbuta at a pause as -ah, and the vowel of
    /// a final ha inside a sentence.
    public static func fixText(_ text: String) -> String {
        String(scalars: fixText(Array(text.unicodeScalars)))
    }

    /// The symbols `tokenIDs` gives ids for (after Fasih's two fixes of the phonetiser's
    /// output), as strings: "k", "aa", "_dbl_", "_+_", "_eos_"...
    public static func tokens(_ text: String) -> [String] {
        frontEnd(text).filter { ArabicPhonetiser.phonToID[$0] != nil }
    }

    /// `neural.token_ids`: diacritized Arabic to the models' symbol ids. Fasih's fixes, then
    /// anything that is not Arabic or punctuation becomes a space; a text that ends in a
    /// letter gets " ." so its last word is not cut short. Empty when no Arabic is left.
    public static func tokenIDs(_ text: String) -> [Int64] {
        frontEnd(text).compactMap { ArabicPhonetiser.phonToID[$0] }
    }

    /// `_neural_pieces`: a neural voice's text in pieces it reads well: whole sentences (split
    /// at the spaces after . ! ? ؟ ۔), and a sentence longer than `limit` characters (code
    /// points) cut after the last comma (، or ,) of its first `limit` characters when that
    /// comma is at least a third of the way in, else after the last space there, else after
    /// `limit + 1` characters, as in the Python. The driver strips the text first. 2.23: `limit` is the user's
    /// ("Longest piece of a sentence"); 0 leaves every sentence whole.
    public static func pieces(_ text: String, limit: Int = 400) -> [String] {
        precondition(limit >= 0, "limit cannot be negative")
        var out: [String] = []
        for sentence in sentences(Array(text.unicodeScalars)) {
            var sent = sentence
            while limit > 0 && sent.count > limit {
                let head = sent[..<limit]
                var cut = max(head.lastIndex(of: A.arabicComma) ?? -1, head.lastIndex(of: ",") ?? -1)
                if cut < limit / 3 {
                    cut = head.lastIndex(of: " ") ?? -1
                }
                if cut <= 0 {
                    cut = limit
                }
                out.append(String(scalars: sent[...cut]))
                sent = Array(sent[(cut + 1)...])
            }
            if sent.contains(where: { !$0.pyIsSpace }) {
                out.append(String(scalars: sent))
            }
        }
        return out
    }

    /// `_clauses` (3.0): pieces for a voice that is heard only once a piece is all made ("Wait before speaking"): the
    /// clauses of each, cut only at a space after a comma, a semicolon or a colon, where the voices pause anyway; never
    /// between two words, where the last word of a piece would be read as at a pause.
    public static func clauses(_ pieces: [String]) -> [String] {
        pieces.flatMap { piece -> [String] in
            var out: [String] = []
            var cur = String.UnicodeScalarView()
            var last: Unicode.Scalar?
            for c in piece.unicodeScalars {
                // the spaces after the mark go with the cut: stripped from what follows
                if c.pyIsSpace, let last, isClauseEnd(last) {
                    out.append(String(cur).pyStrip)
                    cur = String.UnicodeScalarView()
                } else {
                    cur.append(c)
                }
                last = c
            }
            out.append(String(cur).pyStrip)
            return out.filter { !$0.isEmpty }
        }
    }

    /// ، , ؛ ; :
    private static func isClauseEnd(_ c: Unicode.Scalar) -> Bool {
        switch c {
        case "\u{060C}", ",", "\u{061B}", ";", ":": return true
        default: return false
        }
    }

    /// The silence the driver plays between a piece and the next one: 380 ms after a piece
    /// that ends in . ! ? ؟ or ۔ (trailing spaces aside), 160 ms after one that ends at a comma,
    /// a semicolon or a colon, and none after one cut between two words (3.0). As in the Python, a piece with nothing but spaces counts as an ending (its
    /// last character is "", which `in` finds in any string).
    public static func pauseMilliseconds(afterPiece piece: String) -> Int {
        let end = piece.unicodeScalars.reversed().first { !$0.pyIsSpace }
        guard let end else { return 380 }
        switch end {
        case ".", "!", "?", "\u{061F}", "\u{06D4}": return 380
        default: return isClauseEnd(end) ? 160 : 0
        }
    }

    // MARK: - token_ids

    /// `token_ids` up to the id filter: the tokens after `_long_after_ka_wa` and
    /// `_long_final_naa` (some are not symbols, such as a phoneme doubled twice).
    static func frontEnd(_ text: String) -> [String] {
        let fixed = fixText(Array(text.unicodeScalars))
        // [^ء-ْٰ .,;:!?،؛؟\n] -> " "; [،؛;:] -> ","; ؟ -> "?"; \s+ -> " "; strip()
        var t: [Unicode.Scalar] = []
        t.reserveCapacity(fixed.count + 2)
        var space = false
        for var c in fixed {
            let v = c.value
            switch v {
            case 0x0621...0x0652, 0x0670, 0x20, 0x2E, 0x21, 0x3F, 0x2C, 0x0A: break
            case 0x3B, 0x3A, 0x060C, 0x061B: c = ","
            case 0x061F: c = "?"
            default: c = " "
            }
            if c == " " || c == "\n" {
                space = true
                continue
            }
            if space && !t.isEmpty { t.append(" ") }
            space = false
            t.append(c)
        }
        guard !t.isEmpty else { return [] }
        // _AR_LETTER: the text ends in a letter (and its marks)
        var j = t.count
        while j > 0, isMark(t[j - 1]) { j -= 1 }
        if j > 0, (0x0621...0x064A).contains(t[j - 1].value) {
            t += [" ", "."]
        }
        let phonemes = ArabicPhonetiser.processUtterance(Buckwalter.fromArabic(t))
        var tokens = ArabicPhonetiser.phonemesToTokens(phonemes)
        tokens = longAfterKaWa(t, tokens)
        tokens = longFinalNaa(tokens)
        return tokens
    }

    /// [ً-ْٰ]: harakat, shadda, sukun and the dagger alif.
    @inline(__always)
    static func isMark(_ c: Unicode.Scalar) -> Bool {
        (0x064B...0x0652).contains(c.value) || c.value == 0x0670
    }

    /// The punctuation `_long_after_ka_wa` and `_long_final_naa` skip.
    @inline(__always)
    static func isPauseToken(_ t: String) -> Bool {
        t == "." || t == "," || t == "?" || t == "!" || t == ArabicPhonetiser.eos
    }

    /// `_long_after_ka_wa`: the phonetiser reads ka- or wa- followed by an alif as ka-/wa- +
    /// the article's silent alif, so كَانَ، وَاحِدٌ came out with a short a. Where the alif is
    /// a real long vowel (the letter after it has a vowel of its own), the word's first vowel
    /// is made long again. Words and token groups must line up, or nothing changes.
    static func longAfterKaWa(_ text: [Unicode.Scalar], _ tokens: [String]) -> [String] {
        let words = text.split(separator: " ").filter { w in
            !w.allSatisfy { $0 == "." || $0 == "," || $0 == "!" || $0 == "?" }
        }
        var groups: [[String]] = []
        var cur: [String] = []
        for tk in tokens {
            if tk == ArabicPhonetiser.separator {
                groups.append(cur)
                cur = []
            } else {
                cur.append(tk)
            }
        }
        if !cur.isEmpty { groups.append(cur) }
        groups = groups.filter { $0.contains { !isPauseToken($0) } }
        guard groups.count == words.count else { return tokens }
        var fix = Set<Int>()
        for (k, w) in words.enumerated() where startsWithLongKaWa(Array(w)) {
            let g = groups[k]
            if g.count > 1 && g[1] == "a" { fix.insert(k) }
        }
        guard !fix.isEmpty else { return tokens }
        var out: [String] = []
        out.reserveCapacity(tokens.count)
        var k = 0
        var first = true
        var seg: [String] = []
        for var tk in tokens {
            if tk == ArabicPhonetiser.separator {
                out.append(tk)
                if seg.contains(where: { !isPauseToken($0) }) { k += 1 }
                first = true
                seg = []
                continue
            }
            if first {
                seg = []
                first = false
            }
            seg.append(tk)
            if fix.contains(k) && seg.count == 2 && tk == "a" { tk = "aa" }
            out.append(tk)
        }
        return out
    }

    /// `^[كو]َ?ا[ء-ي](?![ْ])[ً-ّ]`: ka- or wa-, an alif, then a letter with a vowel or shadda.
    static func startsWithLongKaWa(_ w: [Unicode.Scalar]) -> Bool {
        guard let c = w.first, c == A.kaf || c == A.waw else { return false }
        func rest(_ j: Int) -> Bool {
            j + 2 < w.count && w[j] == A.alif && (0x0621...0x064A).contains(w[j + 1].value)
                && w[j + 2] != A.sukun && (0x064B...0x0651).contains(w[j + 2].value)
        }
        return (w.count > 1 && w[1] == A.fatha && rest(2)) || rest(1)
    }

    /// `_long_final_naa`: -nā at the end of a word inside a sentence, and a long a at a
    /// pause, have their long vowel given twice (they came out too short to be heard).
    static func longFinalNaa(_ tokens: [String]) -> [String] {
        var out: [String] = []
        out.reserveCapacity(tokens.count + 4)
        for (k, tk) in tokens.enumerated() {
            out.append(tk)
            guard tk == "aa" else { continue }
            let next = k + 1 < tokens.count ? tokens[k + 1] : ""
            if k > 0 && tokens[k - 1] == "n" && next == ArabicPhonetiser.separator
                && k + 2 < tokens.count && tokens[k + 2] != ArabicPhonetiser.eos {
                out.append("aa")
            } else if next == "." || next == "," || next == "?" || next == "!" {
                out.append("aa")
            }
        }
        return out
    }

    // MARK: - fix_text

    /// The Arabic characters the fixes name.
    enum A {
        static let hamzaAbove: Unicode.Scalar = "\u{0623}"
        static let hamzaBelow: Unicode.Scalar = "\u{0625}"
        static let alif: Unicode.Scalar = "\u{0627}"
        static let ba: Unicode.Scalar = "\u{0628}"
        static let taMarbuta: Unicode.Scalar = "\u{0629}"
        static let fa: Unicode.Scalar = "\u{0641}"
        static let kaf: Unicode.Scalar = "\u{0643}"
        static let lam: Unicode.Scalar = "\u{0644}"
        static let nun: Unicode.Scalar = "\u{0646}"
        static let ha: Unicode.Scalar = "\u{0647}"
        static let waw: Unicode.Scalar = "\u{0648}"
        static let alifMaqsura: Unicode.Scalar = "\u{0649}"
        static let ya: Unicode.Scalar = "\u{064A}"
        static let fathatan: Unicode.Scalar = "\u{064B}"
        static let fatha: Unicode.Scalar = "\u{064E}"
        static let damma: Unicode.Scalar = "\u{064F}"
        static let kasra: Unicode.Scalar = "\u{0650}"
        static let shadda: Unicode.Scalar = "\u{0651}"
        static let sukun: Unicode.Scalar = "\u{0652}"
        static let daggerAlif: Unicode.Scalar = "\u{0670}"
        static let wasla: Unicode.Scalar = "\u{0671}"
        static let arabicComma: Unicode.Scalar = "\u{060C}"
    }

    /// `_HARAKAT`: U+064B...U+0652 and the dagger alif.
    @inline(__always)
    static func isHaraka(_ c: Unicode.Scalar) -> Bool { isMark(c) }

    /// `_P`: . , ! ? ، ؛ ؟ ; :
    @inline(__always)
    static func isP(_ c: Unicode.Scalar) -> Bool {
        switch c {
        case ".", ",", "!", "?", "\u{060C}", "\u{061B}", "\u{061F}", ";", ":": return true
        default: return false
        }
    }

    /// Python's `$` (no MULTILINE): the end, or just before a "\n" that ends the string.
    @inline(__always)
    static func isEnd(_ s: [Unicode.Scalar], _ p: Int) -> Bool {
        p == s.count || (p == s.count - 1 && s[p] == "\n")
    }

    static func fixText(_ text: [Unicode.Scalar]) -> [Unicode.Scalar] {
        typealias P = ArabicPhonetiser
        // ([ً-ِ])ّ -> ّ\1: shadda first, as the front end expects
        var t = P.scan(text) { s, i, out in
            guard (0x064B...0x0650).contains(s[i].value), i + 1 < s.count, s[i + 1] == A.shadda else { return 0 }
            out += [A.shadda, s[i]]
            return 2
        }
        // ُوْ?ا(?=$|\s|_P) -> ُو: waw al-jama'a's silent alif
        t = P.scan(t) { s, i, out in
            guard s[i] == A.damma, i + 2 < s.count, s[i + 1] == A.waw else { return 0 }
            var j = i + 2
            if s[j] == A.sukun { j += 1 }
            guard j < s.count, s[j] == A.alif else { return 0 }
            let after = j + 1
            guard after == s.count || s[after].pyIsSpace || isP(s[after]) else { return 0 }
            out += [A.damma, A.waw]
            return after - i
        }
        // (?:ًا|اً)(?=$|_P) -> َا: -an at a pause is -ā
        t = P.scan(t) { s, i, out in
            guard i + 1 < s.count,
                  (s[i] == A.fathatan && s[i + 1] == A.alif) || (s[i] == A.alif && s[i + 1] == A.fathatan),
                  isEnd(s, i + 2) || isP(s[i + 2]) else { return 0 }
            out += [A.fatha, A.alif]
            return 2
        }
        // inside: -an
        t = P.replacing(t, [A.fathatan, A.alif], [A.fathatan])
        t = P.replacing(t, [A.alif, A.fathatan], [A.fathatan])
        // (?:ًى|ىً)(?=$|_P) -> َى; then (?:ًى|ىً) -> ً
        t = P.scan(t) { s, i, out in
            guard i + 1 < s.count,
                  (s[i] == A.fathatan && s[i + 1] == A.alifMaqsura) || (s[i] == A.alifMaqsura && s[i + 1] == A.fathatan),
                  isEnd(s, i + 2) || isP(s[i + 2]) else { return 0 }
            out += [A.fatha, A.alifMaqsura]
            return 2
        }
        t = P.scan(t) { s, i, out in
            guard i + 1 < s.count,
                  (s[i] == A.fathatan && s[i + 1] == A.alifMaqsura) || (s[i] == A.alifMaqsura && s[i + 1] == A.fathatan) else { return 0 }
            out.append(A.fathatan)
            return 2
        }
        // َ?ٰ -> َا: the dagger alif
        t = P.scan(t) { s, i, out in
            if s[i] == A.daggerAlif {
                out += [A.fatha, A.alif]
                return 1
            }
            guard s[i] == A.fatha, i + 1 < s.count, s[i + 1] == A.daggerAlif else { return 0 }
            out += [A.fatha, A.alif]
            return 2
        }

        let toks = words(t)
        let lastWord = toks.lastIndex { !$0.isEmpty && !$0.first!.pyIsSpace }

        var out: [Unicode.Scalar] = []
        out.reserveCapacity(t.count + t.count / 4)
        var first = true
        for (k, tok) in toks.enumerated() {
            if tok.isEmpty || tok.first!.pyIsSpace {
                out += tok
                continue
            }
            let (a, z) = withoutPunctuation(tok)
            if a > tok.startIndex { first = true }
            let pause = z < tok.endIndex || k == lastWord
            var w = allah(Array(tok[a..<z]), first: first)
            w = said(w, pause: pause)
            if first { w = waslSaid(w) }
            if pause && w.count > 2 && w.last == A.taMarbuta {
                w[w.count - 1] = A.ha                            // ta marbuta at a pause: -ah
            } else if !pause && w.count > 2 && w.last == A.ha && !bare(w).suffix(2).elementsEqual([A.lam, A.ha]) {
                // a final ha with no vowel inside a sentence: its vowel is said
                w.append(w[w.count - 2] == A.kasra || w[w.count - 2] == A.ya ? A.kasra : A.damma)
            }
            out += tok[tok.startIndex..<a]
            for c in w { out.append(c == A.wasla ? A.alif : c) }
            out += tok[z..<tok.endIndex]
            first = z < tok.endIndex
        }
        return out
    }

    /// `re.split("(\\s+)", t)`: words and the runs of space between them.
    static func words(_ t: [Unicode.Scalar]) -> [ArraySlice<Unicode.Scalar>] {
        var toks: [ArraySlice<Unicode.Scalar>] = []
        var start = 0
        var i = 0
        while i < t.count {
            if t[i].pyIsSpace {
                let runStart = i
                while i < t.count && t[i].pyIsSpace { i += 1 }
                toks.append(t[start..<runStart])
                toks.append(t[runStart..<i])
                start = i
            } else {
                i += 1
            }
        }
        toks.append(t[start..<t.count])
        return toks
    }

    /// `^(_P*)(.*?)(_P*)$`: where the word itself starts and ends in a token.
    static func withoutPunctuation(_ tok: ArraySlice<Unicode.Scalar>) -> (start: Int, end: Int) {
        var a = tok.startIndex
        while a < tok.endIndex && isP(tok[a]) { a += 1 }
        var z = tok.endIndex
        while z > a && isP(tok[z - 1]) { z -= 1 }
        return (a, z)
    }

    /// `_wasl_said`: a word starting with hamzat al-wasl at the start of speech or after a pause: the hamza is said.
    static func waslSaid(_ w: [Unicode.Scalar]) -> [Unicode.Scalar] {
        guard w.count > 2, w[0] == A.wasla || w[0] == A.alif else { return w }
        if w[1] == A.lam { return [A.hamzaAbove, A.fatha] + w[1...] }       // ٱلْ at the start of speech: أَلْ
        if w[1] == A.damma { return [A.hamzaAbove] + w[1...] }             // اُنْظُرْ: أُنْظُرْ
        // ٱذْهَبُوا at the start of speech: إِذْهَبُوا
        if w[2] == A.sukun || w[2] == A.shadda { return [A.hamzaBelow, A.kasra] + w[1...] }
        return w
    }

    // MARK: - the name of God

    /// `_ALLAH`
    static let allahPattern = PyRegex(
        "^([\u{0648}\u{0641}\u{062A}\u{0628}][\u{064E}\u{0650}]?)?(\u{0644}\u{0650}?)?[\u{0671}\u{0627}]?"
            + "\u{0644}\u{0644}?[\u{0651}\u{064E}\u{0670}]*\u{0627}?\u{0647}([\u{064B}-\u{0652}]*)$")

    /// لِلَّاه
    static let lillah: [Unicode.Scalar] = ["\u{0644}", "\u{0650}", "\u{0644}", "\u{0651}", "\u{064E}", "\u{0627}", "\u{0647}"]
    /// للَّاه
    static let llah: [Unicode.Scalar] = ["\u{0644}", "\u{0644}", "\u{0651}", "\u{064E}", "\u{0627}", "\u{0647}"]

    /// `_allah`: the name of God in any of its written forms, spelled so the front end reads
    /// it right (it knows only the bare word): its prefix (bi-, wa-, fa-, ta-, li-) kept, its
    /// a long; alone, hamzat al-wasl is said only at the start of speech.
    static func allah(_ word: [Unicode.Scalar], first: Bool) -> [Unicode.Scalar] {
        // the pattern needs a ha and a lam
        guard word.contains(A.ha), word.contains(A.lam),
              let m = allahPattern.match(String(scalars: word)) else { return word }
        let pre = Array((m.group(1) ?? "").unicodeScalars)
        let lam = m.group(2).map { Array($0.unicodeScalars) }
        let end = Array((m.group(3) ?? "").unicodeScalars)
        if lam == nil {
            let core = word[(pre.count)...]
            var doubled = false
            for k in core.indices.dropLast() where core[k] == A.lam && core[k + 1] == A.lam {
                doubled = true
                break
            }
            if !doubled { return word }
        }
        if lam != nil { return pre + lillah + end }                 // لِلَّهِ، وَلِلَّهِ
        if !pre.isEmpty { return pre + llah + end }                 // بِٱللَّهِ، وَٱللَّهِ، تَٱللَّهِ، فَٱللَّهُ
        return (first ? [A.hamzaAbove, A.fatha] : [A.wasla]) + llah + end
    }

    // MARK: - words said otherwise than written

    /// `_SAID`: words whose written form hides a long vowel or shows a letter that is not
    /// said, by their bare letters (alif wasla as alif), as they are said with their case
    /// ending. Keys and values compare code point for code point.
    static let saidTable: [[Unicode.Scalar]: [Unicode.Scalar]] = {
        let pairs: [(String, String)] = [
            ("\u{0647}\u{0630}\u{0627}", "\u{0647}\u{064E}\u{0627}\u{0630}\u{064E}\u{0627}"),
            ("\u{0647}\u{0630}", "\u{0647}\u{064E}\u{0627}\u{0630}\u{064E}"),
            ("\u{0647}\u{0630}\u{0647}", "\u{0647}\u{064E}\u{0627}\u{0630}\u{0650}\u{0647}\u{0650}"),
            ("\u{0647}\u{0630}\u{0627}\u{0646}", "\u{0647}\u{064E}\u{0627}\u{0630}\u{064E}\u{0627}\u{0646}\u{0650}"),
            ("\u{0647}\u{0630}\u{064A}\u{0646}", "\u{0647}\u{064E}\u{0627}\u{0630}\u{064E}\u{064A}\u{0652}\u{0646}\u{0650}"),
            ("\u{0647}\u{0624}\u{0644}\u{0627}\u{0621}", "\u{0647}\u{064E}\u{0627}\u{0624}\u{064F}\u{0644}\u{064E}\u{0627}\u{0621}\u{0650}"),
            ("\u{0630}\u{0644}\u{0643}", "\u{0630}\u{064E}\u{0627}\u{0644}\u{0650}\u{0643}\u{064E}"),
            ("\u{0630}\u{0644}\u{0643}\u{0645}", "\u{0630}\u{064E}\u{0627}\u{0644}\u{0650}\u{0643}\u{064F}\u{0645}\u{0652}"),
            ("\u{0630}\u{0644}\u{0643}\u{0645}\u{0627}", "\u{0630}\u{064E}\u{0627}\u{0644}\u{0650}\u{0643}\u{064F}\u{0645}\u{064E}\u{0627}"),
            ("\u{0623}\u{0648}\u{0644}\u{0626}\u{0643}", "\u{0623}\u{064F}\u{0644}\u{064E}\u{0627}\u{0626}\u{0650}\u{0643}\u{064E}"),
            ("\u{0623}\u{0648}\u{0644}\u{0648}", "\u{0623}\u{064F}\u{0644}\u{064F}\u{0648}"),
            ("\u{0623}\u{0648}\u{0644}\u{064A}", "\u{0623}\u{064F}\u{0644}\u{0650}\u{064A}"),
            ("\u{0627}\u{0644}\u{0631}\u{062D}\u{0645}\u{0646}", "\u{0627}\u{0644}\u{0631}\u{0651}\u{064E}\u{062D}\u{0652}\u{0645}\u{064E}\u{0627}\u{0646}\u{0650}"),
            ("\u{0631}\u{062D}\u{0645}\u{0646}", "\u{0631}\u{064E}\u{062D}\u{0652}\u{0645}\u{064E}\u{0627}\u{0646}\u{064F}"),
            ("\u{0625}\u{0644}\u{0647}", "\u{0625}\u{0650}\u{0644}\u{064E}\u{0627}\u{0647}\u{064C}"),
            ("\u{0627}\u{0644}\u{0625}\u{0644}\u{0647}", "\u{0627}\u{0644}\u{0652}\u{0625}\u{0650}\u{0644}\u{064E}\u{0627}\u{0647}\u{064F}"),
            ("\u{0627}\u{0644}\u{0644}\u{0647}\u{0645}", "\u{0627}\u{0644}\u{0644}\u{0651}\u{064E}\u{0627}\u{0647}\u{064F}\u{0645}\u{0651}\u{064E}"),
            ("\u{0637}\u{0647}", "\u{0637}\u{064E}\u{0627}\u{0647}\u{064E}\u{0627}"),
            ("\u{062F}\u{0627}\u{0648}\u{062F}", "\u{062F}\u{064E}\u{0627}\u{0648}\u{064F}\u{0648}\u{062F}\u{064F}"),
            ("\u{0639}\u{0645}\u{0631}\u{0648}", "\u{0639}\u{064E}\u{0645}\u{0652}\u{0631}\u{064C}"),
            ("\u{0645}\u{0627}\u{0626}\u{0629}", "\u{0645}\u{0650}\u{0626}\u{064E}\u{0629}\u{064C}"),
        ]
        var d: [[Unicode.Scalar]: [Unicode.Scalar]] = [:]
        for (k, v) in pairs { d[Array(k.unicodeScalars)] = Array(v.unicodeScalars) }
        return d
    }()

    /// `_PREFIX`: wa-, fa-, bi-, ka-, li-.
    @inline(__always)
    static func isPrefix(_ c: Unicode.Scalar) -> Bool {
        c == A.waw || c == A.fa || c == A.ba || c == A.kaf || c == A.lam
    }

    /// `_bare`: without harakat, alif wasla as alif.
    static func bare(_ w: [Unicode.Scalar]) -> [Unicode.Scalar] {
        var out: [Unicode.Scalar] = []
        out.reserveCapacity(w.count)
        for c in w where !isHaraka(c) { out.append(c == A.wasla ? A.alif : c) }
        return out
    }

    /// `_ending_dropped`: the word at a pause: its last short vowels or nunation go.
    static func endingDropped(_ w: [Unicode.Scalar]) -> [Unicode.Scalar] {
        var end = w.count
        while end > 0 && (0x064B...0x0650).contains(w[end - 1].value) { end -= 1 }
        return Array(w[..<end])
    }

    /// `_said`: a word of `_SAID`, with up to two one-letter prefixes (each with its vowel as
    /// written, else kasra for bi- and li-, fatha for the others), as it is said; at a pause
    /// its ending goes, unless it ends in alif. لكن and its forms get a long a after the
    /// lam. Any other word is unchanged.
    static func said(_ w: [Unicode.Scalar], pause: Bool) -> [Unicode.Scalar] {
        let b = bare(w)
        // أَوَلَوْ (even if) is different from أُولُو.
        if b.elementsEqual("أولو".unicodeScalars), w.starts(with: "أَوَ".unicodeScalars) { return w }
        var hit = saidTable[b]
        var pre: [Unicode.Scalar] = []
        var k = 0
        for nPre in 1...2 {
            if hit != nil || b.count <= nPre + 1 || !isPrefix(b[nPre - 1]) { break }
            k += 1
            while k < w.count && isHaraka(w[k]) { k += 1 }
            hit = saidTable[Array(b[nPre...])]
            if hit != nil {
                // re.findall("([^H])([H]*)", w[:k])
                pre = []
                let head = w[..<min(k, w.count)]
                var p = head.startIndex
                while p < head.endIndex {
                    let ch = head[p]
                    if isHaraka(ch) {
                        p += 1
                        continue
                    }
                    var q = p + 1
                    while q < head.endIndex && isHaraka(head[q]) { q += 1 }
                    pre.append(ch)
                    if q > p + 1 {
                        pre += head[(p + 1)..<q]
                    } else {
                        pre.append(ch == A.ba || ch == A.lam ? A.kasra : A.fatha)
                    }
                    p = q
                }
            }
        }
        guard let said = hit else {
            // لكن and its forms (لكنّ، لكنه، ولكن...): ^([وف][H]*)?(ل)[H]*(ك.*)$
            if let (lead, rest) = lakin(w), bare(Array(rest)).starts(with: [A.kaf, A.nun]) {
                return Array(lead) + [A.lam, A.fatha, A.alif] + rest
            }
            return w
        }
        var out = pre + said
        if pause && said.last != A.alif {
            out = endingDropped(out)
        }
        return out
    }

    /// `^([وف][H]*)?(ل)[H]*(ك.*)$`: group 1 (empty when absent) and group 3.
    static func lakin(_ w: [Unicode.Scalar]) -> (ArraySlice<Unicode.Scalar>, ArraySlice<Unicode.Scalar>)? {
        var i = 0
        if let c = w.first, c == A.waw || c == A.fa {
            var j = 1
            while j < w.count && isHaraka(w[j]) { j += 1 }
            // without its lam the group cannot be left out either: the lam would be و or ف
            guard j < w.count, w[j] == A.lam else { return nil }
            i = j
        }
        let lead = w[..<i]
        guard i < w.count, w[i] == A.lam else { return nil }
        i += 1
        while i < w.count && isHaraka(w[i]) { i += 1 }
        guard i < w.count, w[i] == A.kaf else { return nil }
        // `.` does not match "\n"; a word has none
        return (lead, w[i...])
    }

    // MARK: - pieces

    /// `re.split("(?<=[.!?؟۔])\s+", text)`.
    static func sentences(_ s: [Unicode.Scalar]) -> [[Unicode.Scalar]] {
        var out: [[Unicode.Scalar]] = []
        var start = 0
        var i = 0
        while i < s.count {
            if s[i].pyIsSpace, i > 0, isSentenceEnd(s[i - 1]) {
                out.append(Array(s[start..<i]))
                while i < s.count && s[i].pyIsSpace { i += 1 }
                start = i
            } else {
                i += 1
            }
        }
        out.append(Array(s[start..<s.count]))
        return out
    }

    @inline(__always)
    static func isSentenceEnd(_ c: Unicode.Scalar) -> Bool {
        c == "." || c == "!" || c == "?" || c == "\u{061F}" || c == "\u{06D4}"
    }
}
