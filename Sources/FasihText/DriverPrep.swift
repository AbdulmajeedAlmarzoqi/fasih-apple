import Foundation
import FasihTextSupport

/// The 2.1 text helpers of Fasih's NVDA driver (`addon_src/synthDrivers/fasih/__init__.py`):
/// what is done to each piece of text before it becomes an engine message, and the English and
/// French front ends as the driver calls them for the secondary voice and for bilingual voices.
public extension Segmentation {
    // MARK: - _engine_tidy (2.0.1)

    /// `_LONE_PUNCT`: a punctuation run standing on its own.
    internal static let lonePunctClass = "[.!?:;\u{2026}\u{061f}\u{061b}\u{06d4},\u{060c}\"'\u{00ab}\u{00bb}\u{201c}\u{201d}\u{2018}\u{2019}()\\[\\]{}\\-\u{2013}\u{2014}*/\\\\|~]"
    internal static let lonePunct: Set<Unicode.Scalar> = Set(".!?:;\u{2026}\u{061f}\u{061b}\u{06d4},\u{060c}\"'\u{00ab}\u{00bb}\u{201c}\u{201d}\u{2018}\u{2019}()[]{}-\u{2013}\u{2014}*/\\|~".unicodeScalars)
    /// `_ALONE_PUNCT`.
    internal static let rxAlonePunct = re("(?<=\\S)\\s+(" + lonePunctClass + "+)(?=\\s|$)")

    /// `_LEAD_PUNCT.sub("", text)`, `^(\s*P+)+(?=\s|$)`, without the regex: its nested loops
    /// backtrack exponentially when the run is not followed by a space or the end (Python takes
    /// seconds on 30 dots before a letter). What it removes is the longest start of the text
    /// made of spaces and punctuation that ends with punctuation and is followed by a space or
    /// the end of the text.
    internal static func removeLeadingPunct(_ text: String) -> String {
        let sc = text.scalars
        var run = 0
        while run < sc.count && (sc[run].pyIsSpace || lonePunct.contains(sc[run])) { run += 1 }
        var e = run
        while e > 0 {
            if lonePunct.contains(sc[e - 1]) && (e == sc.count || sc[e].pyIsSpace) {
                return String(scalars: sc[e...])
            }
            e -= 1
        }
        return text
    }

    /// `_engine_tidy` (2.0.1): the engine drops a whole sentence, and often what follows it, when
    /// the sentence starts with a punctuation run standing on its own (": كان", "... السلام", or
    /// "». يا" after the text was cut at a sentence end). Such a run is removed at the start of a
    /// message and attached to the word before it elsewhere, so its pause is kept and every word
    /// is spoken. 2.22: a message that is only punctuation is kept as it is; it was emptied, so nothing at all reached
    /// the engine.
    static func engineTidy(_ input: String) -> String {
        if input.isEmpty { return input }
        let rest = removeLeadingPunct(input)
        var text = rest.pyStrip.isEmpty ? input : rest
        while true {
            let new = rxAlonePunct.sub(#"\1"#, text)
            if new == text { return text }
            text = new
        }
    }

    internal static let rxLeadingWasl = re("^(\\s*)\u{0671}")

    /// A wasl alif at the start of a message spoken as a plain alif (the driver's `say`).
    static func speakLeadingWasl(_ text: String) -> String { rxLeadingWasl.sub("\\1\u{0627}", text) }

    /// What the driver's `say` does to the items of each message: `_engine_tidy` on every text,
    /// and a wasl alif at the start of the first text with something to say spoken as a plain
    /// alif (each message starts speech anew, after another voice or a pause).
    static func messageTexts(_ texts: [String]) -> [String] {
        var out = texts.map(engineTidy)
        if let i = out.firstIndex(where: { !$0.pyStrip.isEmpty }) {
            out[i] = speakLeadingWasl(out[i])
        }
        return out
    }

    // MARK: - the secondary voice's front ends

    /// `_fr`: French for a French voice (liaison, abbreviations, numbers, letters, homographs).
    static func fr(_ text: String) -> String { FrPrep.prepare(text) }

    /// `_en`: English for an English voice; `homographs` (the keys of the American English
    /// lexicon) only for a language whose lexicon has them. `dayFirst` (2.2, O-04) follows the voice's own English:
    /// British and Arabic-accented voices read 04/12/2026 as 4 December, an American voice as April 12.
    static func en(_ text: String, homographs: EnHomographs? = nil, dayFirst: Bool = true) -> String {
        EnPrep.prepare(text, dayFirst: dayFirst, homographs: homographs)
    }

    /// `_other_prep` (2.2): German, Norwegian and Turkish voices get numbers, dates, times and abbreviations in words
    /// (de_prep, nb_prep, tr_prep); `language` is the voice's ("de", "nb_NO", "tr_TR"), Norwegian's no and nn read as
    /// nb. Text for a voice of any other language is left as it is.
    static func other(_ language: String, _ text: String) -> String {
        var code = language.pyLower.py(nil, 2)
        if code == "no" || code == "nn" { code = "nb" }
        switch code {
        case "de": return DePrep.prepare(text)
        case "nb": return NbPrep.prepare(text)
        case "tr": return TrPrep.prepare(text)
        default: return text
        }
    }

    // MARK: - capitals for a bilingual voice (2.2)

    /// `_SHORT_EN`: English's short words, read as words in capitals too (not IT, US).
    internal static let shortEnglish = Set("a an the in on at of to for by and or but if is are was be its as so no not do my we he me up".pySplit)
    internal static let rxCaps = re(#"\b[A-Z]{2,}\b"#)
    internal static let rxLatinWord = re(#"\b[A-Za-z]+\b"#)
    internal static let rxCapsVowel = re("[AEIOUY]")
    internal static let rxThreeConsonants = re("[^AEIOUY]{3}")

    /// `_caps_as_word`: a capitalised word that reads as a word (a vowel, at least four letters, never three
    /// consonants in a row: NASA, COVID, JAWS, UNESCO), or one of English's short words.
    static func capsAsWord(_ w: String) -> Bool {
        if shortEnglish.contains(w.pyLower) { return true }
        return w.pyLen >= 4 && rxCapsVowel.search(w) != nil && rxThreeConsonants.search(w) == nil
    }

    /// `_caps_words`: a word in capitals is spelled by the bilingual language whatever it is (NASA, COVID, and even IN
    /// and THE in a heading). The words that read as words, and every word of a heading in capitals, are passed as
    /// words (Nasa); USB, PDF, NVDA, HTML, ISBN are still spelled.
    static func capsWords(_ text: String) -> String {
        let caps = rxCaps.findall(text)
        let heading = caps.count >= 3 && Double(caps.count) >= 0.6 * Double(rxLatinWord.findall(text).count)
        return rxCaps.sub(text) { m in
            let w = m.value
            return heading || capsAsWord(w) ? w.py(nil, 1).pyUpper + w.py(1).pyLower : w
        }
    }

    // MARK: - list numbers (2.2)

    /// `_is_lone_number`: digits and no letter.
    static func isLoneNumber(_ text: String) -> Bool {
        text.unicodeScalars.contains(where: \.pyIsDigit) && !text.unicodeScalars.contains(where: \.pyIsAlpha)
    }

    /// `_starts_latin`: the first letter is not Arabic.
    static func startsLatin(_ text: String) -> Bool {
        guard let first = text.unicodeScalars.first(where: \.pyIsAlpha) else { return false }
        return !isArabic(first)
    }

    /// `_ends_latin` (2.22): the last letter is not Arabic.
    static func endsLatin(_ text: String) -> Bool {
        guard let last = text.unicodeScalars.last(where: \.pyIsAlpha) else { return false }
        return !isArabic(last)
    }

    /// `_attach_lone_numbers` (2.2, issue #3): a list item's number comes as its own piece ('1. ', then 'Open file.');
    /// a piece with no letters went to the Arabic voice, so English list items were read «واحد. Open file». A piece
    /// that is only a number is joined to the piece right after it when that one starts with Latin text. Left alone in
    /// character mode, when a command sits between them, when the next piece is Arabic, and when Arabic is chosen
    /// first for mixed text. 2.22: a number sent on its own after English text ('Page ', then '5') stays with that
    /// text; it was read alone, in Arabic, in the middle of an English phrase (English text after it takes it first).
    /// `text` gives a piece's text (nil: a command), `characterMode` the state a character mode command sets (nil:
    /// another piece), `make` a text piece.
    static func attachLoneNumbers<T>(_ seq: [T], arabicFirst: Bool, text: (T) -> String?, characterMode: (T) -> Bool?,
                                     make: (String) -> T) -> [T] {
        if arabicFirst { return seq }
        var out: [T] = []
        var charMode = false
        func glue(_ a: String, _ b: String) -> String {
            a + ((a.unicodeScalars.last?.pyIsSpace ?? false) || (b.unicodeScalars.first?.pyIsSpace ?? false) ? "" : " ") + b
        }
        for (k, original) in seq.enumerated() {
            var item = original
            let next = k + 1 < seq.count ? text(seq[k + 1]) : nil
            if let on = characterMode(item) {
                charMode = on
            } else if let t = text(item), !charMode, let last = out.last, let prev = text(last), isLoneNumber(prev), startsLatin(t) {
                out.removeLast()
                item = make(glue(prev, t))
            } else if let t = text(item), !charMode, let last = out.last, let prev = text(last), isLoneNumber(t), endsLatin(prev),
                      !(next.map(startsLatin) ?? false) {
                out.removeLast()
                item = make(glue(prev, t))
            }
            out.append(item)
        }
        return out
    }

    /// `_EN_LETTERS`: English letter names, as words the bilingual voices' English dictionary knows.
    static let englishLetterNames: [Unicode.Scalar: String] = Dictionary(uniqueKeysWithValues: zip(
        "abcdefghijklmnopqrstuvwxyz".unicodeScalars,
        ["ay", "bee", "see", "dee", "ee", "ef", "gee", "aitch", "eye", "jay", "kay", "el", "em", "en", "oh", "pee", "cue", "ar",
         "ess", "tee", "you", "vee", "double you", "ex", "why", "zee"]))

    /// The driver's spelling of Latin letters for a bilingual voice in character mode: each
    /// letter named in English (`_EN_LETTERS`, others as they are), spaces left out.
    static func englishLetters(_ chunk: String) -> String {
        chunk.unicodeScalars.filter { !$0.pyIsSpace }.map { c -> String in
            let low = String(c).pyLower.unicodeScalars
            if low.count == 1, let name = englishLetterNames[low.first!] { return name }
            return String(c)
        }.joined(separator: " ")
    }

    internal static let lettersIn: [String: [Unicode.Scalar: String]] = [
        "de": "a,be,ce,de,e,eff,ge,ha,i,jott,ka,ell,emm,enn,o,pe,ku,err,ess,te,u,vau,we,ix,ypsilon,zett",
        "es": "a,be,ce,de,e,efe,ge,hache,i,jota,ka,ele,eme,ene,o,pe,cu,erre,ese,te,u,uve,uve doble,equis,i griega,zeta",
        "pt": "á,bê,cê,dê,é,efe,gê,agá,i,jota,cá,ele,eme,ene,ó,pê,quê,erre,esse,tê,u,vê,dáblio,xis,ípsilon,zê",
        "it": "a,bi,ci,di,e,effe,gi,acca,i,i lunga,cappa,elle,emme,enne,o,pi,cu,erre,esse,ti,u,vu,doppia vu,ics,ipsilon,zeta",
    ].mapValues { Dictionary(uniqueKeysWithValues: zip("abcdefghijklmnopqrstuvwxyz".unicodeScalars, $0.pySplit(","))) }

    /// _letter_in: spell a Latin letter in the language of the selected voice.
    static func letterIn(_ c: String, language: String) -> String {
        let language = language.pyLower.py(0, 2)
        if language == "fr" { return FrPrep.letterName(c) ?? c }
        let lower = c.pyLower.unicodeScalars
        guard lower.count == 1, let letter = lower.first else { return c }
        return (language == "en" ? englishLetterNames : lettersIn[language] ?? [:])[letter] ?? c
    }

    internal static let tinyFrench = re(#"[àâçéèêëîïôûùœæ]|\b(?:[ldnsjmtc]|qu)['’]|\b(?:le|la|les|des|du|un|une|et|est|pour|dans|avec|sur|au|aux|merci|bonjour|beaucoup|je|tu|nous|vous)\b"#, .ignoreCase)
    internal static let tinyAmPm = re(#"(?<![\w'.])([AP])M(?![\w'])"#)
    internal static let tinyA = re(#"(?<![\w'])(?:A|ay)(?= (?:[A-Z]|zero|one|two|three|four|five|six|seven|eight|nine|ten)\b)|(?<=\b[A-Z] )A(?![\w'])|(?<![\w'])a(?= dot )"#)

    /// _en_tiny: spell numbers and A in an English run within a bilingual Tiny-voca sentence.
    static func enTiny(_ text: String, french: Bool = false) -> String {
        if french && tinyFrench.search(text) != nil { return fr(text) }
        let prepared = enSpellVowelless(enNumbers(en(text)))
        return tinyA.sub("eh", tinyAmPm.sub(#"\1 M"#, prepared))
    }

    // MARK: - English neural and Phonon voices (a847f53)

    internal static let latinPunctuation: [Unicode.Scalar: Unicode.Scalar] = [
        "\u{060C}": ",", "\u{061B}": ";", "\u{061F}": "?", "\u{066B}": ".", "\u{066C}": ",",
    ]
    internal static let rxNameDot = re(#"(?<=[A-Za-z]{2})\.(?=[a-z][A-Za-z])"#)

    /// `latin_text`: Latin text as an English neural or Phonon voice is given it. Arabic punctuation that rides along with
    /// a Latin run (زر Save، مفعّل) is an unknown sign to an English model, and Phonon voiced the comma: it is given in its
    /// Latin form. A dot inside a name (package.json, www.example.com) is no sentence end, yet Phonon paused there for
    /// more than a second: it becomes a space, only between two runs of two or more letters, the second starting
    /// lowercase, so single letters (U.S.), numbers (2.2) and a full stop missing its space (Done.Next) keep theirs. These
    /// rules are English ones: a voice of another language gets its text unchanged.
    static func neuralLatin(_ text: String, language: String) -> String {
        guard language.lowercased().hasPrefix("en") else { return text }
        var t = text
        if t.unicodeScalars.contains(where: { latinPunctuation[$0] != nil }) {
            t = String(String.UnicodeScalarView(t.unicodeScalars.map { latinPunctuation[$0] ?? $0 }))
        }
        return t.unicodeScalars.contains(".") ? rxNameDot.sub(" ", t) : t
    }

    // MARK: - bilingual voices (2.1)

    internal static let rxSmallBeforeCapitals = re(#"\b([a-z])([A-Z]{2,})\b"#)
    internal static let rxJoinedWords = re(#"(?<=[a-z])(?=[A-Z][a-z])"#)
    internal static let rxLettersBeforeDigits = re(#"\b([A-Za-z]{1,3})(?=\d)"#)
    internal static let rxDigitsInText = re(#"(?<![\d.,])(\d{1,3}(?:,\d{3})+|\d+)(?:\.(\d+))?(?![\d])"#)

    /// `_en_bilingual`: English for a bilingual voice: as for the English voices, plus every
    /// number still written in digits spelled in English words, because the bilingual language
    /// reads digits in Arabic ("3 files" said ثلاثة files).
    /// `homographs`: the English homograph keys (2.2: the bilingual language's English dictionary is the same CMU one
    /// as the English voices', with the keys: "I read it yesterday" / "close the door" are read right).
    static func enBilingual(_ input: String, homographs: EnHomographs? = nil) -> String {
        // 2.2: NASA, COVID and headings in capitals are read as words
        var text = capsWords(input)
        // names written joined up are read as their words (PlanetBlindTech, WhatsApp, YouTube), and a small letter before
        // capitals is spelled (iOS = i O S): the bilingual language's English dictionary knows the words, not the brands
        text = rxSmallBeforeCapitals.sub(text) { m in
            m.group(1)! + " " + m.group(2)!.unicodeScalars.map { String($0) }.joined(separator: " ")
        }
        text = rxJoinedWords.sub(" ", text)
        return enBilingualBreaks(enSpellVowelless(enNumbers(en(text, homographs: homographs))))
    }

    /// _en_numbers: say digits that are still present after English text preparation.
    internal static func enNumbers(_ input: String) -> String {
        var t = input
        // up to three letters glued to digits are an abbreviation, spelled (mp3 = M P three, H264 = H two hundred...)
        t = rxLettersBeforeDigits.sub(t) { m in m.group(1)!.pyUpper.unicodeScalars.map { String($0) }.joined(separator: " ") + " " }
        // digits glued to letters too (4K): " four", spaced so the letters stay a word of their own
        var failed = false
        let sc = t.scalars
        let spelled = rxDigitsInText.sub(t) { m in
            if failed { return m.value }
            do {
                var out = try EnPrep.words(digits: m.group(1)!.pyReplace(",", ""))
                if let frac = m.group(2) {
                    out += try " point " + frac.unicodeScalars.map { try EnPrep.words(digits: String($0)) }.joined(separator: " ")
                }
                let before = m.start() > 0 && sc[m.start() - 1].pyIsAlpha ? " " : ""
                let after = m.end() < sc.count && sc[m.end()].pyIsAlpha ? " " : ""
                return before + out + after
            } catch {
                failed = true
                return m.value
            }
        }
        // (the Python logs a failure and goes on with the text as it was before this step)
        if !failed { t = spelled }
        return t
    }

    /// `_VOWELLESS`: a word of two or more letters without a vowel (https, ftp, nvm): the
    /// bilingual language said nothing for it. Spelled.
    internal static let rxVowelless = re(#"(?<![\w'])([BCDFGHJKLMNPQRSTVWXZbcdfghjklmnpqrstvwxz]{2,})(?![\w'])"#)
    internal static let keepVowelless: Set<String> = ["hmm", "shh", "psst", "brr", "nth", "pfft", "grr"]

    /// `_en_spell_vowelless`.
    static func enSpellVowelless(_ t: String) -> String {
        rxVowelless.sub(t) { m in
            let w = m.group(1)!
            return keepVowelless.contains(w.pyLower) ? w : w.pyUpper.unicodeScalars.map { String($0) }.joined(separator: " ")
        }
    }

    /// `_PHRASE_START`: words a phrase may start with. A long English stretch without punctuation
    /// got no pause from the bilingual language (its phrasing was learned on Arabic) and its last
    /// words ran together; a comma before one of these, near the middle, gives the breath a
    /// reader would take.
    internal static let phraseStart: Set<String> = ["and", "but", "or", "so", "because", "that", "which", "who", "where", "when",
                                                    "while", "if", "are", "is", "was", "were", "to", "for", "with", "from", "after",
                                                    "before", "until", "although"]
    internal static let rxPhraseSplit = re("([.,;:!?()\\[\\]{}\n\u{060c}\u{061b}\u{061f}-]+\\s*)")

    /// `_en_bilingual_breaks`.
    static func enBilingualBreaks(_ t: String, longest: Int = 11) -> String {
        var out: [String] = []
        for part in rxPhraseSplit.split(t) {
            var words = part.pySplit(" ")
            while words.filter({ !$0.isEmpty }).count > longest {
                let real = words.indices.filter { !words[$0].isEmpty }
                let mid = real.count / 2
                var cands: [(k: Int, i: Int)] = []
                for (k, i) in real.enumerated() where 4 <= k && k <= real.count - 4 && phraseStart.contains(words[i].pyLower) {
                    cands.append((k, i))
                }
                // min(cands, key=distance to the middle): the first of the nearest
                guard var best = cands.first else { break }
                for c in cands.dropFirst() where abs(c.k - mid) < abs(best.k - mid) { best = c }
                let i = best.i
                let j = real[best.k - 1]
                words[j] += ","
                out.append(words[..<i].joined(separator: " ") + " ")
                words = Array(words[i...])
            }
            out.append(words.joined(separator: " "))
        }
        return out.joined()
    }
}
