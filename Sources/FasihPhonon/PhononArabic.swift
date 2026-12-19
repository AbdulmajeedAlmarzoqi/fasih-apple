import FasihTextSupport

/// Upstream's `phonon.prep_arabic` (Fasih 2.23, synthDrivers/fasih/phonon.py): Fasih's Arabic text, diacritized by Fasih
/// or as the user wrote it, as an Arabic Phonon model is given it. Every haraka reaches the model; what changes is only
/// what its tokenizer has no piece for, and the last word of a sentence whose final haraka Fasih kept.
///
/// Matches upstream code point for code point (Tests/FasihPhononTests, on a fixture made by upstream's own function).
public enum PhononArabic {
    /// Quranic pause signs and small marks: the model has no tokens for them.
    static let quranicMarks = PyRegex("[\u{06D6}-\u{06ED}\u{08D3}-\u{08FF}]")
    static let quotes = PyRegex("[\u{00AB}\u{00BB}\u{201C}\u{201D}]")
    /// A vowel or tanween written before its shadda: the tokenizer's pieces have the shadda first.
    static let vowelThenShadda = PyRegex("([\u{064B}-\u{0650}])\u{0651}")
    /// `_SENT_END`: the last word of a sentence, the quotes or brackets after it, and the mark that ends it.
    static let sentenceEnd = PyRegex("([^\\s.!?\u{061F}\u{060C},:\"]+)([\"')\\]\u{00BB}]*)(\\s*)([.!?\u{061F}]+)")
    /// `_TEXT_END` (3.0): the last word of the text, which ends a sentence only where what is said ends (`ends`).
    static let textEnd = PyRegex("([^\\s.!?\u{061F}\u{060C},:\"]+)([\"')\\]\u{00BB}]*)(\\s*)$")
    /// `_say_final`'s word: its last letter, the marks on it, a final alif (or alif maqsura) and marks after that.
    static let lastLetter = PyRegex("^(.*?)([\u{0621}-\u{064A}])([\u{064B}-\u{0652}]*)([\u{0627}\u{0649}]?)([\u{064B}-\u{0652}]*)$")
    static let spaces = PyRegex("[ \t]+")

    /// `prep_arabic`: `finalVowels` is the setting "Say the final haraka of a sentence when Fasih keeps it" (on by
    /// default). `ends` (3.0): the text ends what is said, so its last word ends a sentence even with no full stop; a
    /// piece that goes on (cut before a bookmark, Latin text, or at a space in a long sentence) has its last word read as
    /// it is written (وَدَخَلَ, not وَدَخَلَا).
    public static func prepare(_ text: String, finalVowels: Bool = true, ends: Bool = true) -> String {
        var scalars = String.UnicodeScalarView()
        for c in text.unicodeScalars {
            switch c.value {
            case 0x0640: continue                                    // tatweel
            case 0x0671: scalars.append("\u{0627}")                  // alif wasla: no token of its own
            case 0x061B: scalars.append("\u{060C}")                  // ؛ and ; have no token: a comma's pause
            case 0x003B: scalars.append(",")
            default: scalars.append(c)
            }
        }
        var t = String(scalars)
        t = quranicMarks.sub("", t)
        t = quotes.sub("\"", t)
        t = vowelThenShadda.sub("\u{0651}\\1", t)
        if finalVowels {
            t = sentenceEnd.sub(t) { m in
                sayFinal(m.group(1) ?? "") + (m.group(2) ?? "") + (m.group(3) ?? "") + (m.group(4) ?? "")
            }
            if ends {
                t = textEnd.sub(t.pyRStrip) { m in sayFinal(m.group(1) ?? "") + (m.group(2) ?? "") + (m.group(3) ?? "") }
            }
        }
        return spaces.sub(" ", t).pyStrip
    }

    /// `_say_final`: a word that ends a sentence with a haraka Fasih kept (Full case endings, or no waqf). Phonon stops
    /// on the last consonant there whatever the marks say, so the vowel is written out as a letter (البَابُ -> البَابُو,
    /// كِتَابٌ -> كِتَابُنْ, المَدْرَسَةِ -> المَدْرَسَتِي). The model is never told the sentence goes on, so its falling
    /// tune at the end stays as it is. A long vowel, a sukun or no mark: the word is left as it is.
    static func sayFinal(_ word: String) -> String {
        guard let m = lastLetter.match(word) else { return word }
        let head = m.group(1) ?? "", alif = m.group(4) ?? ""
        var letter = m.group(2) ?? ""
        let marks = (m.group(3) ?? "") + (m.group(5) ?? "")
        let shadda = marks.unicodeScalars.contains("\u{0651}") ? "\u{0651}" : ""
        guard let vowel = marks.unicodeScalars.first(where: { (0x064B...0x0650).contains($0.value) }) else { return word }
        if !alif.isEmpty && vowel != "\u{064B}" { return word }
        if letter == "\u{0629}" { letter = "\u{062A}" }                // ta marbuta that is read: ت
        let said: String
        switch vowel {
        case "\u{064F}": said = "\u{064F}\u{0648}"                    // ُ -> ُو
        case "\u{0650}": said = "\u{0650}\u{064A}"                    // ِ -> ِي
        case "\u{064E}": said = "\u{064E}\u{0627}"                    // َ -> َا
        case "\u{064C}": said = "\u{064F}\u{0646}\u{0652}"            // ٌ -> ُنْ
        case "\u{064D}": said = "\u{0650}\u{0646}\u{0652}"            // ٍ -> ِنْ
        default: said = "\u{064E}\u{0646}\u{0652}"                    // ً -> َنْ
        }
        return head + letter + shadda + said
    }
}
