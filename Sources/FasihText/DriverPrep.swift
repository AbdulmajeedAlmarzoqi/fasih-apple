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
    /// is spoken.
    static func engineTidy(_ input: String) -> String {
        if input.isEmpty { return input }
        var text = removeLeadingPunct(input)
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
    /// lexicon) only for a language whose lexicon has them.
    static func en(_ text: String, homographs: EnHomographs? = nil) -> String { EnPrep.prepare(text, homographs: homographs) }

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

    // MARK: - bilingual voices (2.1)

    internal static let rxSmallBeforeCapitals = re(#"\b([a-z])([A-Z]{2,})\b"#)
    internal static let rxJoinedWords = re(#"(?<=[a-z])(?=[A-Z][a-z])"#)
    internal static let rxLettersBeforeDigits = re(#"\b([A-Za-z]{1,3})(?=\d)"#)
    internal static let rxDigitsInText = re(#"(?<![\d.,])(\d{1,3}(?:,\d{3})+|\d+)(?:\.(\d+))?(?![\d])"#)

    /// `_en_bilingual`: English for a bilingual voice: as for the English voices, plus every
    /// number still written in digits spelled in English words, because the bilingual language
    /// reads digits in Arabic ("3 files" said ثلاثة files).
    static func enBilingual(_ input: String) -> String {
        // names written joined up are read as their words (PlanetBlindTech, WhatsApp, YouTube), and a small letter before
        // capitals is spelled (iOS = i O S): the bilingual language's English dictionary knows the words, not the brands
        var text = rxSmallBeforeCapitals.sub(input) { m in
            m.group(1)! + " " + m.group(2)!.unicodeScalars.map { String($0) }.joined(separator: " ")
        }
        text = rxJoinedWords.sub(" ", text)
        var t = en(text)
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
        return enBilingualBreaks(enSpellVowelless(t))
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
