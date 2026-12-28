import Foundation
import FasihTextSupport

/// Port of ClaritySynth's `ar_tashkeel.py` as Fasih ships it (after `patch_tashkeel.py`):
/// the diacritization entry point `diacritize_strict` and its helpers.
public enum Tashkeel {
    // MARK: - character classes

    static func isHaraka(_ c: Unicode.Scalar) -> Bool { (0x064B...0x0652).contains(c.value) }
    static func isArabicLetter(_ c: Unicode.Scalar) -> Bool { (0x0621...0x064A).contains(c.value) }

    /// `_DIAC_RE`: `[\u064B-\u065F\u0670\u0640]|[\u0610-\u061A]|[\u06D6-\u06ED]`.
    static func isStrippable(_ c: Unicode.Scalar) -> Bool {
        switch c.value {
        case 0x064B...0x065F, 0x0670, 0x0640, 0x0610...0x061A, 0x06D6...0x06ED: return true
        default: return false
        }
    }

    /// `_strip`: removes harakat, tatweel and Quranic marks.
    static func strip(_ text: String) -> String {
        String(scalars: text.unicodeScalars.filter { !isStrippable($0) })
    }

    // MARK: - corrections

    static let alif: Unicode.Scalar = "\u{0627}", waw: Unicode.Scalar = "\u{0648}", yeh: Unicode.Scalar = "\u{064A}"
    static let damma: Unicode.Scalar = "\u{064F}", kasra: Unicode.Scalar = "\u{0650}", fatha: Unicode.Scalar = "\u{064E}"
    static let nun: Unicode.Scalar = "\u{0646}"

    /// `_is_malformed_diacritization`.
    static func isMalformedDiacritization(_ origWord: String, _ diacWord: String) -> Bool {
        let d = diacWord.scalars
        if d.isEmpty { return false }
        let short: Set<Unicode.Scalar> = ["\u{064E}", "\u{064F}", "\u{0650}"]
        for i in d.indices {
            let ch = d[i]
            let nxt: Unicode.Scalar? = i + 1 < d.count ? d[i + 1] : nil
            if ch == alif, let n = nxt, short.contains(n) { return true }
            if ch == waw && nxt == kasra { return true }
        }
        if d.count >= 2 && d[d.count - 2] == waw && d[d.count - 1] == damma { return true }
        if d.count >= 2 && d[d.count - 2] == yeh && d[d.count - 1] == kasra { return true }
        return false
    }

    /// `_reject_malformed_words`.
    static func rejectMalformedWords(_ original: String, _ diacritized: String) -> String {
        if original.isEmpty || diacritized.isEmpty { return diacritized }
        let o = original.pySplit(" "), d = diacritized.pySplit(" ")
        if o.count != d.count { return diacritized }
        return zip(o, d).map { isMalformedDiacritization($0, $1) ? $0 : $1 }.joined(separator: " ")
    }

    /// `_fix_naa_pronoun`: the ـنا ending (بيتنا, صديقنا) the models mistake for tanween + alif.
    static func fixNaaPronoun(_ original: String, _ diacritized: String) -> String {
        if original.isEmpty || diacritized.isEmpty { return diacritized }
        let tanweens: Set<Unicode.Scalar> = ["\u{064B}", "\u{064C}", "\u{064D}"]
        let marks: Set<Unicode.Scalar> = ["\u{064B}", "\u{064C}", "\u{064D}", "\u{064E}", "\u{064F}", "\u{0650}",
                                          "\u{0651}", "\u{0652}", "\u{0670}"]
        func fixWord(_ o: String, _ d: String) -> String {
            let ob = Array(o.unicodeScalars.filter { !marks.contains($0) })
            guard ob.count >= 2, ob[ob.count - 2] == nun, ob[ob.count - 1] == alif else { return d }
            let chars = d.scalars
            guard let ai = chars.lastIndex(of: alif) else { return d }
            let tailAfterAlif = chars[(ai + 1)...].filter { !marks.contains($0) }
            var j = ai - 1
            while j >= 0 && marks.contains(chars[j]) { j -= 1 }
            if j < 0 { return d }
            if chars[j] != nun {
                let head = chars[...j].filter { !tanweens.contains($0) }
                return String(scalars: head + [nun, fatha, alif] + tailAfterAlif)
            }
            let pre = chars[..<j].filter { !tanweens.contains($0) }
            return String(scalars: pre + [nun, fatha, alif] + tailAfterAlif)
        }
        let o = original.pySplit(" "), d = diacritized.pySplit(" ")
        if o.count != d.count {
            if o.count == 1 && d.count == 1 { return fixWord(original, diacritized) }
            return diacritized
        }
        return zip(o, d).map(fixWord).joined(separator: " ")
    }

    static let hamzaForms: Set<Unicode.Scalar> = ["\u{0621}", "\u{0622}", "\u{0623}", "\u{0624}", "\u{0625}", "\u{0626}"]
    static let hamzaBase: [Unicode.Scalar: Unicode.Scalar] = [
        "\u{0622}": "\u{0627}", "\u{0623}": "\u{0627}", "\u{0625}": "\u{0627}", "\u{0624}": "\u{0648}", "\u{0626}": "\u{064A}",
    ]
    static let bareWeak: Set<Unicode.Scalar> = ["\u{0648}", "\u{064A}", "\u{0649}"]

    static let rxHamzaKasra = re("\u{0623}\u{0650}")
    static let rxHamzaBelow = re("\u{0625}[\u{064E}\u{064F}]")
    static let rxMiaShadda = re("(\u{0645}\u{0650}?\u{0626}\u{064E}?)\u{0651}")
    static let rxMiatan = re("(\u{0645}\u{0650}\u{0626})\u{0652}(?=\u{062A})")
    static let rxWaslKasra = re("([\u{0671}\u{0627}]\u{0644})\u{064E}(\u{0627})(?=[\u{0621}-\u{064A}]\u{0652})")

    /// `_restore_hamza`: Rawi's vocabulary has no composed hamza letters; put the writer's back.
    static func restoreHamza(_ original: String, _ diacritized: String) -> String {
        if original.isEmpty || diacritized.isEmpty { return diacritized }
        let origLetters = Array(original.unicodeScalars.filter { !(isHaraka($0) || $0.value == 0x0670) })
        var out: [Unicode.Scalar] = []
        var oi = 0
        var bare = false
        for ch in diacritized.unicodeScalars {
            if isHaraka(ch) || ch.value == 0x0670 {
                if !bare { out.append(ch) }
                continue
            }
            if (ch == "\u{0654}" || ch == "\u{0655}") && oi != 0 && bareWeak.contains(origLetters[oi - 1]) {
                while let last = out.last, isHaraka(last) { out.removeLast() }
                bare = true
                continue
            }
            if ch == "\u{0653}" || ch == "\u{0654}" || ch == "\u{0655}" { continue }
            bare = false
            if oi < origLetters.count {
                let o = origLetters[oi]
                if hamzaForms.contains(o) && (ch == hamzaBase[o] || ch == o) {
                    out.append(o)
                } else if bareWeak.contains(o) && (ch == "\u{0624}" || ch == "\u{0626}") {
                    out.append(o)
                    bare = true
                } else {
                    out.append(ch)
                }
                oi += 1
            } else {
                out.append(ch)
            }
        }
        var res = String(scalars: out).nfc
        res = rxHamzaKasra.sub("\u{0623}\u{064E}", res)
        res = rxHamzaBelow.sub("\u{0625}\u{0650}", res)
        res = rxMiaShadda.sub(#"\1"#, res)
        res = rxMiatan.sub("\\1\u{064E}", res)
        res = rxWaslKasra.sub("\\1\u{0650}\\2", res)
        return res
    }

    // MARK: - splitting

    static let rxSentenceEnd = re(#"([\.!\?؟。]+["'\u00bb\u201d\)\]]*\s*)"#)
    static let rxCommaRun = re(#"([،؛,;]+\s*)"#)
    static let rxWordsAndSpaces = re(#"\S+\s*|\s+"#)

    /// `_split_sentences`: whole sentences for the diacritizer; over-long ones cut at commas,
    /// then spaces. Joined back, the pieces are the text.
    static func splitSentences(_ text: String, hardLimit: Int = 800) -> [String] {
        let parts = rxSentenceEnd.split(text)
        var sentences: [String] = []
        var buf = ""
        for (i, seg) in parts.enumerated() {
            buf += seg
            if i % 2 == 1 {
                if !buf.isEmpty { sentences.append(buf) }
                buf = ""
            }
        }
        if !buf.isEmpty { sentences.append(buf) }
        var out: [String] = []
        for sent in sentences {
            if sent.pyLen <= hardLimit {
                out.append(sent)
                continue
            }
            var piece = ""
            for seg in rxCommaRun.split(sent) where !seg.isEmpty {
                if piece.pyLen + seg.pyLen <= hardLimit {
                    piece += seg
                } else {
                    if !piece.isEmpty { out.append(piece) }
                    if seg.pyLen > hardLimit {
                        var p2 = ""
                        for var w in rxWordsAndSpaces.findall(seg) {
                            while w.pyLen > hardLimit {
                                if !p2.isEmpty { out.append(p2); p2 = "" }
                                out.append(w.py(nil, hardLimit))
                                w = w.py(hardLimit)
                            }
                            if !p2.isEmpty && p2.pyLen + w.pyLen > hardLimit {
                                out.append(p2)
                                p2 = w
                            } else {
                                p2 += w
                            }
                        }
                        piece = p2
                    } else {
                        piece = seg
                    }
                }
            }
            if !piece.isEmpty { out.append(piece) }
        }
        return out
    }

    static let sentenceStops: Set<Unicode.Scalar> = [".", "!", "?", "؟", "。"]

    /// `_diac_run_chunked`: one sentence at a time, polling `isCancelled` between them.
    static func diacRunChunked(_ fn: (String) -> String, _ runText: String, isCancelled: (() -> Bool)?) -> String {
        if runText.isEmpty || runText.pyStrip.isEmpty { return runText }
        if runText.pyLen <= 800 && !runText.py(nil, -2).unicodeScalars.contains(where: { sentenceStops.contains($0) }) {
            return fn(runText)
        }
        var out = ""
        for piece in splitSentences(runText, hardLimit: 800) {
            if let isCancelled, isCancelled() {
                out += piece
                continue
            }
            if !piece.pyStrip.isEmpty && piece.unicodeScalars.contains(where: isArabicLetter) {
                let r = fn(piece)
                out += r.pyStrip.isEmpty ? piece : r
            } else {
                out += piece
            }
        }
        return out
    }

    // MARK: - entry points

    /// `SHORT_TEXT_WORDS` (2.2, O-09): Rawi reads a word from the sentence around it, and with too little sentence it
    /// guesses. Measured upstream on 250 sentences of the Fasih corpus, a word alone is right 57.9% of the time with
    /// Rawi and 93.0% with Barq (Rawi + Barq 91.9%), and from about 12 words Rawi is as good or better; so when Rawi
    /// or Rawi + Barq is chosen, a text of fewer than 8 Arabic words goes to Barq.
    public static let shortTextWords = 8

    /// `len(_AR_WORD.findall(text))`: the runs of two Arabic letters or more (`[\u0621-\u064A]{2,}`; a mark ends a run).
    static func arabicWordCount(_ text: String, atLeast limit: Int) -> Int {
        var count = 0, run = 0
        for c in text.unicodeScalars {
            if isArabicLetter(c) {
                run += 1
                if run == 2 {
                    count += 1
                    if count >= limit { return count }
                }
            } else {
                run = 0
            }
        }
        return count
    }

    /// `diacritize_strict`: pre-fixes, the chosen backend, then ClaritySynth's shared
    /// post-diacritization corrections. `backend == nil` is the add-on's "off".
    /// `shortTextBackend` (2.2, `_short_text_backend`): given when Rawi or Rawi + Barq is chosen, Barq, used instead
    /// for a text of fewer than `shortTextWords` Arabic words.
    public static func diacritizeStrict(_ text: String, backend: DiacritizerBackend?,
                                        shortTextBackend: (() -> DiacritizerBackend?)? = nil,
                                        isCancelled: (() -> Bool)? = nil) -> String {
        let pre = G2P.applyPreDiacritizationFixes(text)
        var backend = backend
        if backend != nil, let short = shortTextBackend, arabicWordCount(pre, atLeast: shortTextWords) < shortTextWords,
           let barq = short() {
            backend = barq
        }
        let out = diacritizeStrictRaw(pre, backend: backend, isCancelled: isCancelled)
        let fixed = G2P.applyPostDiacritizationFixes(out)
        return fixed.pyStrip.isEmpty ? out : fixed
    }

    static func isArabicScript(_ c: Unicode.Scalar) -> Bool {
        switch c.value {
        case 0x0600...0x06FF, 0x0750...0x077F, 0xFB50...0xFDFF, 0xFE70...0xFEFF: return true
        default: return false
        }
    }

    /// `_diacritize_strict_raw`: Arabic runs go to the backend whole (sentence context);
    /// everything else passes through untouched; the writer's own marks are kept.
    static func diacritizeStrictRaw(_ text: String, backend: DiacritizerBackend?, isCancelled: (() -> Bool)?) -> String {
        if text.isEmpty { return text }
        let letters = text.unicodeScalars.filter(isArabicLetter).count
        if letters <= 1 && text.pyStrip.pyLen <= 1 { return text }
        guard let backend else { return text }

        var runs: [(Bool, String)] = []
        var cur = String.UnicodeScalarView()
        var curAr: Bool?
        for ch in text.unicodeScalars {
            if !ch.pyIsAlpha && !ch.pyCategory.hasPrefix("M") {
                cur.append(ch)
                continue
            }
            let a = isArabicScript(ch)
            if curAr == nil {
                curAr = a
                cur.append(ch)
            } else if a == curAr {
                cur.append(ch)
            } else {
                runs.append((curAr!, String(cur)))
                cur = String.UnicodeScalarView([ch])
                curAr = a
            }
        }
        if !cur.isEmpty { runs.append((curAr ?? false, String(cur))) }

        var out = ""
        for (isAr, chunk) in runs {
            if !isAr || chunk.pyStrip.isEmpty {
                out += chunk
                continue
            }
            var d = diacRunChunked({ backend.diacritize($0, isCancelled: isCancelled) }, chunk, isCancelled: isCancelled)
            if !d.pyStrip.isEmpty {
                d = fixNaaPronoun(chunk, d)
                let ow = chunk.pySplit(" "), dw = d.pySplit(" ")
                if ow.count == dw.count {
                    d = zip(ow, dw).map { G2P.mergeUserMarks($0, $1) }.joined(separator: " ")
                }
                out += d
            } else {
                out += chunk
            }
        }
        return out
    }
}

/// The parts of ClaritySynth's `ar_g2p.py` that diacritization uses (with Fasih's
/// `patch_g2p.py` applied to `_merge_user_marks`).
enum G2P {
    /// `_is_diac_char`.
    static func isDiacChar(_ c: Unicode.Scalar) -> Bool {
        switch c.value {
        case 0x064B...0x0652, 0x0670, 0x0653...0x065F, 0x06D6...0x06ED: return true
        default: return false
        }
    }

    static let userMarks: Set<Unicode.Scalar> = ["\u{064B}", "\u{064C}", "\u{064D}", "\u{064E}", "\u{064F}", "\u{0650}",
                                                 "\u{0651}", "\u{0652}", "\u{0670}"]

    /// `_split_letters_marks`: letters, and the run of marks written on each.
    static func splitLettersMarks(_ w: [Unicode.Scalar]) -> ([Unicode.Scalar], [[Unicode.Scalar]]) {
        var letters: [Unicode.Scalar] = [], marks: [[Unicode.Scalar]] = []
        var cur: [Unicode.Scalar] = []
        for ch in w {
            if userMarks.contains(ch) {
                cur.append(ch)
            } else {
                if !letters.isEmpty { marks.append(cur) }
                letters.append(ch)
                cur = []
            }
        }
        if !letters.isEmpty { marks.append(cur) }
        return (letters, marks)
    }

    /// `_merge_user_marks` (patched): the model's vowelling, with the writer's mark winning
    /// wherever the writer wrote one; a lone shadda keeps the model's vowel.
    static func mergeUserMarks(_ userWord: String, _ modelWord: String) -> String {
        if userWord.isEmpty || modelWord.isEmpty { return userWord }
        if !userWord.unicodeScalars.contains(where: isDiacChar) { return modelWord }
        func isCore(_ c: Unicode.Scalar) -> Bool { (0x0621...0x064A).contains(c.value) || userMarks.contains(c) }
        let u = userWord.scalars
        var start = 0, end = u.count
        while start < end && !isCore(u[start]) { start += 1 }
        while end > start && !isCore(u[end - 1]) { end -= 1 }
        let prefix = u[..<start], core = Array(u[start..<end]), suffix = u[end...]
        if core.isEmpty { return userWord }
        var mcore = modelWord.pyStrip.scalars[...]
        while let f = mcore.first, !isCore(f) { mcore = mcore.dropFirst() }
        while let l = mcore.last, !isCore(l) { mcore = mcore.dropLast() }
        let (ul, um) = splitLettersMarks(core)
        let (ml, mm) = splitLettersMarks(Array(mcore))
        if ul != ml { return userWord }
        let shadda: Unicode.Scalar = "\u{0651}", sukun: Unicode.Scalar = "\u{0652}"
        let tanween: Set<Unicode.Scalar> = ["\u{064B}", "\u{064C}", "\u{064D}"]
        var out: [Unicode.Scalar] = Array(prefix)
        for (i, ch) in ul.enumerated() {
            out.append(ch)
            var pick = um[i].isEmpty ? mm[i] : um[i]
            if !um[i].isEmpty && !mm[i].isEmpty {
                var uV = um[i].filter { $0 != shadda }
                let mV = mm[i].filter { $0 != shadda }
                let sh: [Unicode.Scalar] = (um[i].contains(shadda) || mm[i].contains(shadda)) ? [shadda] : []
                if uV.isEmpty { uV = mV == [sukun] ? [] : mV }
                if !sh.isEmpty && uV == [sukun] { uV = [] }
                pick = sh + uV
            }
            if let p0 = pick.first, tanween.contains(p0), !um[i].isEmpty, ch == "\u{0627}",
               i > 0, let m0 = mm[i - 1].first, tanween.contains(m0) {
                pick = []
            }
            out.append(contentsOf: pick)
        }
        out.append(contentsOf: suffix)
        return String(scalars: out)
    }

    /// `_fix_invalid_shadda`: drops a shadda on a long-vowel alif, on nothing, or doubled.
    static func fixInvalidShadda(_ text: String) -> String {
        let shadda: Unicode.Scalar = "\u{0651}"
        guard text.unicodeScalars.contains(shadda) else { return text }
        let harakat: Set<Unicode.Scalar> = ["\u{064B}", "\u{064C}", "\u{064D}", "\u{064E}", "\u{064F}", "\u{0650}", "\u{0652}", "\u{0670}"]
        let alifMadd: Set<Unicode.Scalar> = ["\u{0627}", "\u{0622}", "\u{0649}"]
        var out: [Unicode.Scalar] = []
        for ch in text.unicodeScalars {
            if ch == shadda {
                var j = out.count - 1
                while j >= 0 && harakat.contains(out[j]) { j -= 1 }
                if j < 0 { continue }
                let base = out[j]
                if base.pyIsSpace || alifMadd.contains(base) || base == shadda { continue }
            }
            out.append(ch)
        }
        return String(scalars: out)
    }

    /// The words `_fix_allah_diacritics` looks at: runs of Arabic letters and marks (2.23: the tatweel too, which the
    /// letters' range holds already).
    ///
    /// 954851b dropped the wasla ٱ from these letters, so ٱللَّهِ, as the Qur'an writes it, was cut after its ٱ and the rest
    /// read as لِلَّهِ: ٱلِلَّهِ, a kasra on the article's lam (قُلْ هُوَ ٱلِلَّهُ أَحَدٌ); 46b2691 (issue #17) put it back, as this
    /// port had kept it: a word written with it is no skeleton of the name and is left as written (the fixed words and the
    /// wasl rules read it).
    static let rxAllahWord = re("[\u{0621}-\u{064A}\u{064B}-\u{0652}\u{0670}\u{0671}\u{0640}]+")
    /// The name's skeletons: [wa|fa]? [a]? [bi|ta|ka]? + allah (+ mim); [wa|fa]? + lillah; ya + allah.
    static let rxAllahCore = re("^((?:[\u{0648}\u{0641}])?(?:\u{0623})?(?:[\u{0628}\u{062A}\u{0643}])?)(\u{0627}\u{0644}\u{0644}\u{0647})(\u{0645}?)$"
                                + "|^((?:[\u{0648}\u{0641}])?\u{0644})(\u{0644}\u{0647})$|^(\u{064A}\u{0627})(\u{0627}?\u{0644}\u{0644}\u{0647})$")
    static let fatha: Unicode.Scalar = "\u{064E}", kasra: Unicode.Scalar = "\u{0650}", damma: Unicode.Scalar = "\u{064F}"
    /// The usual vowel of each prefix, used when none is written.
    static let prefixVowels: [Unicode.Scalar: Unicode.Scalar] = ["\u{0648}": fatha, "\u{0641}": fatha, "\u{0628}": kasra, "\u{062A}": fatha,
                                                                 "\u{0643}": fatha, "\u{0644}": kasra, "\u{0623}": fatha]

    /// `_fix_allah_diacritics`: the divine name and its attached forms, whole words only. 2.23: only the name's own marks
    /// are set (no vowel on the alif and first lam, shadda and fatha on the second lam); a prefix keeps the vowel written
    /// on it (or gets its usual one), and the case ending written on the ha (اللَّهِ) is kept, where the whole word used
    /// to be replaced and the ending lost. وَلِلَّه، فَلِلَّه، أَبِاللَّه، يَاللَّه and فَبِاللَّه are covered too.
    static func fixAllahDiacritics(_ text: String) -> String {
        rxAllahWord.sub(text) { m in
            let tok = m.value
            // the letters (without the tatweel), and the marks written on each (marks before the first letter are not)
            var letters: [Unicode.Scalar] = [], marks: [[Unicode.Scalar]] = []
            for ch in tok.unicodeScalars {
                if userMarks.contains(ch) {
                    if !letters.isEmpty { marks[marks.count - 1].append(ch) }
                } else if ch != "\u{0640}" {
                    letters.append(ch)
                    marks.append([])
                }
            }
            guard let c = rxAllahCore.match(String(scalars: letters)) else { return tok }
            func group(_ n: Int) -> [Unicode.Scalar] { Array((c.group(n) ?? "").unicodeScalars) }
            let pre: [Unicode.Scalar], name: [Unicode.Scalar], mim: Bool
            if !group(2).isEmpty {                      // (prefixes) + الله (+ م)
                (pre, name, mim) = (group(1), group(2), !group(3).isEmpty)
            } else if !group(5).isEmpty {               // (wa|fa) + لِ + لَّه
                (pre, name, mim) = (group(4), group(5), false)
            } else {                                    // يا + (ا)للّه
                (pre, name, mim) = (group(6), group(7), false)
            }
            let ya = pre == ["\u{064A}", "\u{0627}"]
            var out = String.UnicodeScalarView()
            for (i, ch) in pre.enumerated() {
                var mk = marks[i].isEmpty ? (prefixVowels[ch].map { [$0] } ?? []) : marks[i]
                if ya {
                    mk = i == 0 && !marks[i].isEmpty ? marks[i] : (i == 0 ? [fatha] : [])
                }
                out.append(ch)
                out.append(contentsOf: mk)
            }
            let n0 = pre.count
            // the case ending on the ha, as written, without a shadda or sukun
            let end = mim ? [] : marks[n0 + name.count - 1].filter { $0 != "\u{0651}" && $0 != "\u{0652}" }
            if name.count == 4 {
                // الله: alif and first lam unvowelled; after a prefix the alif is a wasla (ٱ), which the grammar drops
                // after any prefixes (أَبِٱللَّه too). (لله: the prefix li- is the first lam, so the name is lam and ha.)
                out.append(pre.isEmpty ? name[0] : "\u{0671}")
                out.append(name[1])
            } else if name.count == 3 && pre.count >= 2 && Array(pre.suffix(2)) == ["\u{064A}", "\u{0627}"] {
                // 46b2691 (issue #20): يا + للّه, the first lam kept, unvowelled (يَاللَّه, not يَالَّه)
                out.append(name[0])
            }
            // the second lam: shadda and fatha (and a written dagger alif)
            out.append(name[name.count - 2])
            out.append(contentsOf: ["\u{0651}", fatha] as [Unicode.Scalar])
            if marks[n0 + name.count - 2].contains("\u{0670}") { out.append("\u{0670}") }
            out.append(name[name.count - 1])
            if mim {
                out.append(contentsOf: [damma, "\u{0645}", "\u{0651}", fatha] as [Unicode.Scalar])     // اللَّهُمَّ
            } else {
                out.append(contentsOf: end)
            }
            return String(out)
        }
    }

    static let digitNames: [Unicode.Scalar: String] = ["0": "صفر", "1": "واحد", "2": "اثنان", "3": "ثلاثة", "4": "أربعة",
                                                       "5": "خمسة", "6": "ستة", "7": "سبعة", "8": "ثمانية", "9": "تسعة"]
    static let rxDigits = re(#"\d+"#)

    /// `_spell_leading_zero_runs`: 0404 is "صفر أربعة صفر أربعة", never four hundred and four.
    /// (Arabic-Indic digits come back as ASCII digits, as in the Python.) Returns nil where
    /// the Python raises (a zero-led run with digits of another script).
    static func spellLeadingZeroRuns(_ text: String) -> String? {
        if text.isEmpty { return text }
        var folded = String.UnicodeScalarView()
        for c in text.unicodeScalars {
            if (0x0660...0x0669).contains(c.value) { folded.append(Unicode.Scalar(c.value - 0x0660 + 0x30)!) }
            else if (0x06F0...0x06F9).contains(c.value) { folded.append(Unicode.Scalar(c.value - 0x06F0 + 0x30)!) }
            else { folded.append(c) }
        }
        var failed = false
        let out = rxDigits.sub(String(folded)) { m in
            let run = m.value.scalars
            if run.count > 1 && run[0] == "0" {
                var names: [String] = []
                for c in run {
                    guard let n = digitNames[c] else { failed = true; return m.value }
                    names.append(n)
                }
                return " " + names.joined(separator: " ") + " "
            }
            return m.value
        }
        return failed ? nil : out
    }

    /// `apply_pre_diacritization_fixes`.
    static func applyPreDiacritizationFixes(_ text: String) -> String {
        if text.isEmpty { return text }
        return spellLeadingZeroRuns(text) ?? text
    }

    static let rxBrackets = re("[\\[\\]\\{\\}\\(\\)\u{FD3E}\u{FD3F}\u{FF08}\u{FF09}\u{FF3B}\u{FF3D}\u{FF5B}\u{FF5D}\u{276A}-\u{2775}\u{2768}-\u{2775}]")
    static let rxMultiSpace = re("[ \\t]{2,}")

    /// `apply_post_diacritization_fixes`: brackets to spaces, الله, impossible shaddas.
    static func applyPostDiacritizationFixes(_ text: String) -> String {
        if text.isEmpty { return text }
        var out = rxBrackets.sub(" ", text)
        out = rxMultiSpace.sub(" ", out)
        out = fixAllahDiacritics(out)
        return fixInvalidShadda(out)
    }
}
