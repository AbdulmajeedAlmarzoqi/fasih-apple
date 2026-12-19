import FasihText
import FasihTextSupport
import Foundation

/// The languages Fasih's trainer makes voices in: RHVoice language folders of the app's data, and (Fasih 2.2) the
/// languages Fasih reads with a language pack, which must be installed to train a voice in them.
public enum TrainingLanguage: String, CaseIterable, Codable, Sendable {
    case arabic = "Arabic", english = "English", french = "French", arabicEnglish = "ArabicEnglish"
    case german = "German", norwegian = "Norwegian", turkish = "Turkish"

    /// The SSML language the labeller is given (the bilingual language answers to ar; Norwegian is Bokmål, nb).
    var ssmlCode: String {
        switch self {
        case .english: "en"
        case .french: "fr"
        case .german: "de"
        case .norwegian: "nb"
        case .turkish: "tr"
        case .arabic, .arabicEnglish: "ar"
        }
    }

    /// Whether the language comes from a language pack (German, Norwegian, Turkish) rather than with the app.
    public var needsLanguagePack: Bool { [.german, .norwegian, .turkish].contains(self) }

    /// Fasih 2.2's front end of a language that has one of its own (de_prep, nb_prep, tr_prep); the text unchanged
    /// for the others.
    func prepareOther(_ text: String) -> String {
        switch self {
        case .german: DePrep.prepare(text)
        case .norwegian: NbPrep.prepare(text)
        case .turkish: TrPrep.prepare(text)
        default: text
        }
    }
}

/// The text of each recording as the labeller reads it (the original's scripts/make_ssml.py and full_labels.py).
public enum TrainingText {
    /// make_ssml.py: one recording is one sentence, so a sentence end inside the line becomes a comma (the pause stays).
    /// 2.23: only a sentence end, and after the language's own front end, so an ordinal (3. Oktober), a thousands dot
    /// (1.250) or a decimal (1.5) is labelled as the reader says it.
    public static func sentence(_ text: String, _ language: TrainingLanguage) -> String {
        let t = text.trimmingCharacters(in: .whitespaces)
        switch language {
        case .arabicEnglish: return BiPrep.trainingText(t)
        case .english: return SentenceEnds.endsToCommas(t)
        case .french: return SentenceEnds.endsToCommas(FrPrep.prepare(t))
        // 2.2: German, Norwegian and Turkish as French: their own front end, then the commas
        case .german, .norwegian, .turkish: return SentenceEnds.endsToCommas(language.prepareOther(t))
        case .arabic: return ArPrep.scriptWasl(SentenceEnds.endsToCommas(t, comma: "\u{060C}"))
        }
    }

    /// full_labels.py's text for the aligned labels. For Arabic it marks wasl without make_ssml.py's comma step, as the
    /// original does: the aligned pauses decide the phrasing there.
    public static func alignedSentence(_ text: String, _ language: TrainingLanguage) -> String {
        switch language {
        case .arabic: return ArPrep.scriptWasl(text)
        default: return sentence(text, language)
        }
    }

    /// xml.sax.saxutils.escape
    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }

    /// One SSML document, one <s> per sentence, as make_ssml.py writes it.
    public static func ssml(_ sentences: [String], _ language: TrainingLanguage) -> String {
        "<speak xml:lang=\"\(language.ssmlCode)\">\n" + sentences.map { "<s>" + escape($0) + "</s>\n" }.joined() + "</speak>\n"
    }
}

/// The original's scripts/sentence_ends.py (2.23), which make_ssml.py and full_labels.py share: a sentence end inside a
/// training line becomes a comma. A stop is a sentence end only when what follows starts a sentence (a capital letter,
/// an Arabic letter, a quote or a bracket) and, for a full stop, when it does not end an abbreviation (Mr., Dr., p.m.,
/// e.g.) or sit between digits.
enum SentenceEnds {
    static let abbreviations: Set<String> = [
        "mr", "mrs", "ms", "dr", "st", "prof", "jr", "sr", "vs", "etc", "no", "mt", "ave", "inc", "ltd", "co",
        "fig", "vol", "dept", "gen", "sen", "rep", "gov", "capt", "lt", "col", "sgt", "rev", "hr", "min", "approx",
        "bzw", "ca", "usw", "nr", "str", "dkk", "nok", "kr", "vb", "örn",
    ]
    /// `_STOP`: stops before a space and what starts a sentence (`_NEXT`).
    private static let stop = PyRegex("([.!?\u{061F}\u{06D4}]+)(?=\\s+[A-Z\u{00C0}-\u{00DE}\u{0130}\u{0621}-\u{064A}\u{0622}-\u{06D3}\"'(\u{00AB}\u{201C}\u{2018}\u{060C}])")
    private static let lastWord = PyRegex(#"([^\s.]+)$"#)
    private static let initials = PyRegex(#"(?:^|\s)(?:\w\.)+\w$"#)

    /// `ends_to_commas`.
    static func endsToCommas(_ t: String, comma: String = ",") -> String {
        stop.sub(t) { m in
            let stops = m.group(1) ?? ""
            if stops.unicodeScalars.allSatisfy({ $0 == "." }) {
                let before = m.before
                let w = casefold(lastWord.search(before)?.group(1) ?? "")
                // Mr. Smith, p.m. Then, J. Smith: an abbreviation, not an end
                if abbreviations.contains(w) || initials.search(before) != nil || (w.pyLen == 1 && w.pyIsAlpha) { return stops }
                if before.unicodeScalars.last?.pyIsDigit == true && m.after.pyLStrip.unicodeScalars.first?.pyIsDigit == true {
                    return stops
                }
            }
            return comma
        }
    }

    /// `str.casefold()`: Foundation's case folding, which gives every abbreviation, length and letter test above the
    /// same answer as Python's (they differ only in mappings between letters, Cherokee for one).
    static func casefold(_ s: String) -> String { s.folding(options: .caseInsensitive, locale: nil) }
}

/// The training part of the original's scripts/bi_prep.py (Fasih's bilingual Arabic + English voices).
enum BiPrep {
    private static let glue = PyRegex(#"(?<![ء-ْٰٱ])"#
        + #"((?:[وف][َ]?)?(?:[بلك][َِ]?)?(?:[اٱ]?ل[ْ]?)?)[ً-ْ]*ـ* ?(?=[A-Za-z])"#)
    private static let art = PyRegex(#"^((?:[وف]َ?)?(?:[بك]ِ?)?)[اٱ]?لْ?$"#)
    private static let liArt = PyRegex(#"^((?:[وف]َ?)?)لِ?لْ?$"#)
    private static let waFa = PyRegex("^([وف])(?!\u{064E})")
    private static let biKa = PyRegex("([بك])(?!\u{0650})")
    private static let waFaAny = PyRegex("([وف])(?![\u{064E}\u{0650}])")
    private static let biLiKa = PyRegex("([بلك])(?![\u{064E}\u{0650}])")
    private static let glued = PyRegex(#"\b([A-Za-z]+)(\d+)\b"#)
    private static let spaced = PyRegex(#"(\b[A-Za-z]{2,}) (\d{1,3})\b"#)

    /// _prefix: an Arabic prefix in front of an English word gets its marks; the article loses its hamza.
    static func prefix(_ p: String) -> String {
        if p.isEmpty { return "" }
        // Python counts code points: a letter with its mark is one Swift Character
        if let m = liArt.match(p), p.unicodeScalars.filter({ $0 == "ل" }).count == 2 {
            return waFa.sub("\\1\u{064E}", m.group(1) ?? "") + "لِلْ"
        }
        if let m = art.match(p), p.unicodeScalars.contains("ل") {
            var lead = m.group(1) ?? ""
            lead = waFa.sub("\\1\u{064E}", lead)
            lead = biKa.sub("\\1\u{0650}", lead)
            return lead + (lead.isEmpty ? "الْ" : "ٱلْ")
        }
        var q = waFaAny.sub("\\1\u{064E}", p)
        q = biLiKa.sub("\\1\u{0650}", q)
        return q
    }

    private static let ones = "zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen".split(separator: " ").map(String.init)
    private static let tens = "_ _ twenty thirty forty fifty sixty seventy eighty ninety".split(separator: " ").map(String.init)

    /// en_number: 0...999 in English words; larger numbers digit by digit.
    static func number(_ n: Int) -> String {
        if n < 20 { return ones[n] }
        if n < 100 { return tens[n / 10] + (n % 10 != 0 ? "-" + ones[n % 10] : "") }
        if n < 1000 { return ones[n / 100] + " hundred" + (n % 100 != 0 ? " and " + number(n % 100) : "") }
        return String(n).map { ones[Int(String($0))!] }.joined(separator: " ")
    }

    /// Python's int() of a run of (any script's) decimal digits.
    static func intValue(_ digits: String) -> Int {
        digits.unicodeScalars.reduce(0) { $0 * 10 + Int($1.properties.numericValue ?? 0) }
    }

    /// english_digits: digits on an English word, or right after one, are read in English.
    static func englishDigits(_ line: String) -> String {
        let a = glued.sub(line) { ($0.group(1) ?? "") + " " + number(intValue($0.group(2) ?? "0")) }
        return spaced.sub(a) { ($0.group(1) ?? "") + " " + number(intValue($0.group(2) ?? "0")) }
    }

    /// script_text without a diacritizer: prefixes split off English words.
    static func scriptText(_ line: String) -> String {
        glue.sub(line) { m in
            let g = m.group(1) ?? ""
            return g.isEmpty ? (m.group(0) ?? "") : prefix(g) + " "
        }
    }

    /// training_text: a recorded sentence as its reader said it.
    static func trainingText(_ line: String) -> String { ArPrep.scriptWasl(englishDigits(scriptText(line))) }
}
