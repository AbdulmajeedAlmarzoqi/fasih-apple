import Foundation
import FasihTextSupport

/// Port of Fasih's `scripts/ar_prep.py`: Arabic text preparation shared by training and
/// the add-on. Input: diacritized Arabic. Output: text for the RHVoice Arabic language.
/// The one thing RHVoice's per-word rules cannot see is the neighbouring word, so
/// connected-speech hamzat al-wasl is marked here: a word-initial bare alif (ا, no hamza)
/// that follows another word in the same phrase becomes U+0671 (ٱ) and loses its vowel mark.
public enum ArPrep {
    static let alef = "\u{0627}", wasla = "\u{0671}"
    /// `MARKS` inside a character class: U+064B..U+0652 and U+0670.
    static let marks = "\u{064B}-\u{0652}\u{0670}"
    static let rxWord = re("[\u{0621}-\u{064A}\u{0671}\u{067E}\u{0686}\u{0698}\u{06A4}\u{06A8}\u{06AF}\u{06A9}\u{06CC}\u{064B}-\u{0652}\u{0670}\u{0640}]+")  // پ چ ژ ڤ ڨ گ ک ی are letters too
    static let rxPhraseBreak = re(#"[.,;:!?،؛؟۔()\[\]{}"«»\n\-–—]"#)

    static let rxCompose: [(PyRegex, String)] = [
        ("\u{0627}", "\u{0654}", "\u{0623}"), ("\u{0627}", "\u{0655}", "\u{0625}"), ("\u{0627}", "\u{0653}", "\u{0622}"),
        ("\u{0648}", "\u{0654}", "\u{0624}"), ("\u{064A}", "\u{0654}", "\u{0626}"), ("\u{0649}", "\u{0654}", "\u{0626}"),
    ].map { (t: (String, String, String)) in
        (re(t.0 + "([" + marks + "]*)" + t.1), t.2 + #"\1"#)
    }
    static let rxUnreadable = re("[\u{0610}-\u{061A}\u{0653}-\u{065F}\u{06D6}-\u{06ED}]")
    static let maqsurah = re("َ?ىَ?ً(?![ء-يٱً-ْٰ])")
    static let silentAlifBeforeHamza = re("(?<=مِ)ا(?=ئ)")
    static let silentFinalAlif = re("(?<=[َّ]وُ)ا(?![ء-يً-ْ])|(?<=ؤُ)ا(?![ء-يً-ْ])")
    static let lexicalLam = re("(?<![ء-ي])((?:[وفب][َِ])?[اٱ]ل)ْ(?!تَ[ء-ي]َ(?:ا[ء-ي]|[ء-ي](?:ُّ|ُّ)))(?=ت(?:َ(?:قَ(?:ى|ا|ط|يْ|وْ|ت|مَ)|فَ?(?:ّ|ت)|زَ|م[َِ]?س|هَ?م|حَ?[قم]|بَ?س|صَ?ق|جَ?أ|قِ)|ِ(?:قَا|زَا|فَا|مَاس|هَا|حَا|بَا|صَا|جَاء)))")
    static let rxSunLam = re("(?<![\u{0621}-\u{064A}\u{067E}\u{0686}\u{0698}\u{06A4}\u{06A8}\u{06AF}\u{06A9}\u{06CC}])((?:[\u{0648}\u{0641}\u{0628}\u{0643}][\u{064E}\u{0650}]?)?(?:[\u{0627}\u{0671}][\u{064E}]?\u{0644}|\u{0644}\u{0650}?\u{0644}))\u{0652}"
                             + "([\u{062A}\u{062B}\u{062F}\u{0630}\u{0631}\u{0632}\u{0633}\u{0634}\u{0635}\u{0636}\u{0637}\u{0638}\u{0644}\u{0646}])([\u{064B}-\u{0652}]*)")
    static let rxLoneMarks = re("(^|(?<=[^\u{0621}-\u{064A}\u{067E}\u{0686}\u{0698}\u{06A4}\u{06A8}\u{06AF}\u{06A9}\u{06CC}\u{0671}\u{064B}-\u{0652}\u{0670}]))[\u{064B}-\u{0652}\u{0670}]+")
    static let rxFinalYa = re("([\u{0628}-\u{063A}\u{0641}-\u{0648}])(?=\u{064A}(?![\u{0621}-\u{064A}\u{067E}\u{0686}\u{0698}\u{06A4}\u{06A8}\u{06AF}\u{06A9}\u{06CC}\u{064B}-\u{0652}\u{0670}]))")

    /// `normalize`.
    public static func normalize(_ input: String) -> String {
        var text = input
        for (rx, repl) in rxCompose { text = rx.sub(repl, text) }
        // other combining marks (Quranic signs, stray hamza/madda) are not readable by the voice
        text = rxUnreadable.sub("", text)
        text = text.pyReplace("\u{0640}", "")  // tatweel
        // 3.1: a word-final maqsura carrying its own tanween is not a ya. Omit the silent
        // alif in مِائَة and after a vowelled waw. Protect a root lam such as الْتَقَى.
        text = maqsurah.sub("ًى", text)
        text = silentAlifBeforeHamza.sub("", text)
        text = silentFinalAlif.sub("", text)
        text = lexicalLam.sub("\\1\u{01}", text)
        // sukun written on the lam of the article before a sun letter (الْسَّلَام, لِلْتَّفَاعُل):
        // the lam is not pronounced, so drop the sukun and make sure the sun letter has its shadda.
        text = rxSunLam.sub(text) { m in
            var marks = m.group(3) ?? ""
            if !marks.unicodeScalars.contains("\u{0651}") { marks = "\u{0651}" + marks }
            return (m.group(1) ?? "") + (m.group(2) ?? "") + marks
        }
        text = text.pyReplace("\u{01}", "\u{0652}")
        text = rxLoneMarks.sub("", text)  // marks with no letter
        // a word-final ي after a consonant with no mark is the long vowel ī (في، الذي، التي):
        // without the kasra it was read as the consonant y.
        text = rxFinalYa.sub("\\1\u{0650}", text)
        return text
    }

    /// `_END`: a word at the end of the text or of a sentence, or before a Latin word (26ece60: a placeholder while the
    /// pipeline runs, spoken on its own, so the word before it ends an utterance). A prefix goes on into the Latin word,
    /// joined (وNVDA) or typed apart (ب Windows), so it keeps its vowel.
    static let rxEnd = re("(?![\u{0648}\u{0641}\u{0628}\u{0643}\u{0644}][\u{064B}-\u{0652}]*\\s+[\u{E000}-\u{F8FF}])([\u{0621}-\u{064A}\u{067E}\u{0686}\u{0698}\u{06A4}\u{06A8}\u{06AF}\u{06A9}\u{06CC}\u{0671}][\u{0621}-\u{064A}\u{067E}\u{0686}\u{0698}\u{06A4}\u{06A8}\u{06AF}\u{06A9}\u{06CC}\u{0671}\u{064B}-\u{0652}\u{0670}]*)(?=\\s*(?:[.!?\u{061F}\u{06D4}\\n]|$)|\\s+[\u{E000}-\u{F8FF}])")
    static let rxTanAlif = re("\u{064B}\u{0627}$|\u{0627}\u{064B}$")
    static let rxTanAlifSub = re("(\u{064B}\u{0627}|\u{0627}\u{064B})$")
    static let rxTanYa = re("\u{064B}\u{0649}$|\u{0649}\u{064B}$")
    static let rxTanYaSub = re("(\u{064B}\u{0649}|\u{0649}\u{064B})$")
    static let rxTehMarbuta = re("\u{0629}[\u{064B}-\u{0652}]*$")
    static let rxFinalMarks = re("[\u{064B}-\u{0652}]+$")
    static let rxVowelsOnly = re("[\u{064B}-\u{0650}]")

    /// `_waqf_word`: classical pause on one word: the final short vowel or tanween goes;
    /// -atun/-atin/-atan -> -ah; -an (tanween fath + alif) -> -aa.
    static func waqfWord(_ w: String) -> String {
        // 2.23: the final fatha of اللَّهُمَّ is part of the word, not a case ending
        if rxMarksClass.sub("", w) == "\u{0627}\u{0644}\u{0644}\u{0647}\u{0645}" { return w }
        if rxTanAlif.search(w) != nil { return rxTanAlifSub.sub("\u{064E}\u{0627}", w) }
        if rxTanYa.search(w) != nil { return rxTanYaSub.sub("\u{064E}\u{0649}", w) }  // فَتًى -> فَتَى
        if rxTehMarbuta.search(w) != nil { return rxTehMarbuta.sub("\u{0629}", w) }
        // drop the final short vowel or tanween, whatever order it has with a shadda (حَقٌّ، ثُمَّ)
        return rxFinalMarks.sub(w) { m in rxVowelsOnly.sub("", m.value) }
    }

    /// `pausal_ending`: waqf on the last word of each sentence.
    public static func pausalEnding(_ text: String) -> String {
        rxEnd.sub(text) { m in waqfWord(m.group(1) ?? "") }
    }

    static let rxPhraseEnd = re("([\u{0621}-\u{064A}\u{067E}\u{0686}\u{0698}\u{06A4}\u{06A8}\u{06AF}\u{06A9}\u{06CC}\u{0671}][\u{0621}-\u{064A}\u{067E}\u{0686}\u{0698}\u{06A4}\u{06A8}\u{06AF}\u{06A9}\u{06CC}\u{0671}\u{064B}-\u{0652}\u{0670}]*)(?=\\s*[,:\u{060C}\u{061B};])")
    static let rxMarksClass = re("[" + marks + "]")
    static let rxKafTaVowel = re("[\u{0643}\u{062A}][\u{064F}\u{0650}]$")
    static let rxTanDammKasr = re("[\u{064C}\u{064D}]$")
    static let rxTanFath = re("\u{064B}$")
    static let rxFinalDammaKasra = re("\u{0651}?[\u{064F}\u{0650}]$")
    static let rxShaddaDammaKasra = re("\u{0651}[\u{064F}\u{0650}]$")

    /// `light_case`: everyday reading, no case endings in the middle of a phrase.
    /// Tanween and a final damma or kasra are dropped, and a comma or colon is a pause like a
    /// full stop. Kept: the vowel before hamzat al-wasl, words in ة, the feminine ـكِ ـتِ, fatha.
    public static func lightCase(_ input: String) -> String {
        let text = rxPhraseEnd.sub(input) { m in waqfWord(m.group(1) ?? "") }
        let sc = text.scalars
        func slice(_ a: Int, _ b: Int) -> String { a < b ? String(scalars: sc[a..<b]) : "" }
        let words = rxWord.finditer(text)
        var out = ""
        var pos = 0
        for (i, m) in words.enumerated() {
            var w = m.value
            let nxt: PyMatch? = i + 1 < words.count ? words[i + 1] : nil
            let joined = nxt != nil && rxPhraseBreak.search(slice(m.end(), nxt!.start())) == nil
            let nfirst = nxt.map { String($0.value.unicodeScalars.prefix(1)) } ?? ""
            let beforeWasl = joined && (nfirst == alef || nfirst == wasla)
            let bare = rxMarksClass.sub("", w)
            if joined && !beforeWasl && bare.pyLen > 2 && !bare.pyEndsWith("\u{0629}") && rxKafTaVowel.search(w) == nil {
                if rxTanDammKasr.search(w) != nil {
                    w = w.py(nil, -1)  // tanween damm/kasr
                } else if rxTanFath.search(w) != nil && !bare.pyEndsWith("\u{0627}") && !bare.pyEndsWith("\u{0649}")
                            && !bare.pyEndsWith("\u{0627}\u{0621}") && !bare.pyEndsWith("\u{0623}") {
                    // tanween fath without alif; 2.2: after alif and hamza (binaa'an) and on a hamza over alif
                    // (khata'an, mabda'an) the spelling has no room for the alif, and the -an is read as on an
                    // alif (shukran)
                    w = w.py(nil, -1)
                } else if rxFinalDammaKasra.search(w) != nil && rxShaddaDammaKasra.search(w) == nil {
                    w = w.py(nil, -1)  // final damma / kasra
                }
            }
            out += slice(pos, m.start()) + w
            pos = m.end()
        }
        out += slice(pos, sc.count)
        return out
    }

    static let rxPluralM = re("(هم|كم|تم)$")

    /// `_helping_vowel`: two silent letters meet across hamzat al-wasl (مِنْ ٱلصَّبْرِ): fatha
    /// after مِن, damma after the plural مْ (هُمْ، كُمْ، تُمْ), kasra otherwise.
    static func helpingVowel(_ word: String) -> String {
        guard word.pyEndsWith("\u{0652}") else { return word }
        let bare = rxMarksClass.sub("", word)
        let v: String
        if ["من", "ومن", "فمن"].contains(bare) { v = "\u{064E}" }
        else if rxPluralM.search(bare) != nil { v = "\u{064F}" }
        else { v = "\u{0650}" }
        return word.py(nil, -1) + v
    }

    // the vowel may share its letter with a shadda, in either order (صَلَّى ٱللَّهُ -> صَلَّ ٱللَّهُ, ṣalla-llāhu)
    static let rxLongVowelEnds = [re("\u{0651}?\u{064E}\u{0651}?[\u{0627}\u{0649}]\u{0652}?$"),
                                  re("\u{0651}?\u{0650}\u{0651}?\u{064A}\u{0652}?$"),
                                  re("\u{0651}?\u{064F}\u{0651}?\u{0648}\u{0627}?\u{0652}?$")]
    static let rxLongVowelLetters = re("[\u{0627}\u{0649}\u{064A}\u{0648}\u{0652}]")

    /// `_short_before_wasl`: a final long vowel is shortened before hamzat al-wasl
    /// (بِهَذَا ٱلصَّوْتِ -> بِهَذَ ٱلصَّوْتِ). Only the spoken form changes.
    static func shortBeforeWasl(_ word: String) -> String {
        for rx in rxLongVowelEnds {
            if let m = rx.search(word) { return m.before + rxLongVowelLetters.sub("", m.value) }
        }
        return word
    }

    /// `_QAT` (7255e18): a word-initial alif written without its hamza is not always hamzat al-wasl. Most chat and web
    /// Arabic leaves the hamza out (انا، الى، احمد), and every such alif after another word became a wasla, so انا احمد was
    /// read "na ḥmad". These common words get their hamza back; the article and the closed wasl list stay wasl; a vowel
    /// the diacritizer put on the alif means a hamza (fatha or damma: أ, kasra: إ); with none, the alif stays wasl as
    /// before (imperatives such as اكتب, and maṣdars such as اجتماع, are wasl, and cannot be told from a hamza by their
    /// letters alone). Each word's first letter, as written with its hamza (only that letter is used).
    static let hamzaFirst: [String: String] = [
        "انا": "أ", "الى": "إ", "ان": "أ", "او": "أ", "اي": "أ", "اذا": "إ", "اذ": "إ", "الا": "إ", "اما": "أ", "انت": "أ",
        "انتم": "أ", "انتما": "أ", "انتن": "أ", "اين": "أ", "امس": "أ", "اول": "أ", "اولى": "أ", "اخ": "أ", "اخي": "أ",
        "اخت": "أ", "اختي": "أ", "اب": "أ", "ابي": "أ", "ام": "أ", "امي": "أ", "احمد": "أ", "ارض": "أ", "اكثر": "أ",
        "اقل": "أ", "احد": "أ", "احدى": "إ", "اخرى": "أ", "اخر": "آ", "اهل": "أ", "امام": "أ", "اثناء": "أ", "انه": "أ",
        "انها": "أ", "اننا": "أ", "اني": "أ", "انني": "أ", "ايضا": "أ", "اعرف": "أ", "اريد": "أ", "احب": "أ", "اكون": "أ",
        "امر": "أ", "اسرة": "أ", "اسبوع": "أ", "اسماء": "أ", "اطفال": "أ", "اكبر": "أ", "اصغر": "أ", "افضل": "أ", "احسن": "أ",
        "اسئلة": "أ", "اجل": "أ", "امين": "أ", "ايام": "أ", "ايها": "أ", "اية": "أ", "انسان": "إ", "اسلام": "إ", "اذن": "إ",
        "ابراهيم": "إ", "اسماعيل": "إ", "اسحاق": "إ", "ادريس": "إ", "الياس": "إ",
    ]
    /// `_WASL_WORDS`: the closed list of nouns that start with hamzat al-wasl.
    static let waslWords: Set<String> = ["ابن", "ابنة", "ابنا", "ابنان", "ابنين", "اسم", "اسمه", "اسمها", "اسمي", "اسمك", "امرأة",
                                         "امرؤ", "امرئ", "امرأ", "اثنان", "اثنين", "اثنتان", "اثنتين", "ايم", "ايمن", "است"]
    static let rxMarksOrTatweel = re("[" + marks + "\u{0640}]")
    static let rxVowelledAlif = re("^\u{0627}\u{0651}?([\u{064E}\u{064F}\u{0650}])")

    /// `_hamza_alif`: a word starting with a bare alif, written without its hamza: the word with its hamza back, or nil if
    /// the alif is (or may be) hamzat al-wasl.
    static func hamzaAlif(_ w: String) -> String? {
        let bare = rxMarksOrTatweel.sub("", w)
        if let h = hamzaFirst[bare] {
            // the hamza on the alif, the diacritizer's marks kept on the rest of the word
            var rest = w.py(1)
            if h == "\u{0622}" {        // آ: the long vowel is in the letter, no mark on it
                rest = rxLeadingMarks.sub("", rest)
                return rest.pyStartsWith(alef) ? h + rest.py(1) : h + rest
            }
            return h + rest
        }
        if bare.pyStartsWith("\u{0627}\u{0644}") || waslWords.contains(bare) { return nil }
        guard let m = rxVowelledAlif.match(w) else { return nil }
        return (m.group(1) == "\u{0650}" ? "\u{0625}" : "\u{0623}") + w.py(1)
    }

    static let rxLoneAlif = re("[" + alef + wasla + marks + "\u{0640}]+")
    static let rxLeadingMarks = re("^[" + marks + "]+")

    static let prefixWasl = re("^((?:(?:وَ)?تَ(?=الل)|(?:[أل]َ)?(?:[وف]َ(?:بِ)?|بِ)))ا(?=[ء-كم-ه]ْ[ء-ي]|ت(?:ّ[َ-ِ]|[َ-ِ]ّ)[ء-ي]|[دطضز](?:ّ[َ-ِ]|[َ-ِ]ّ)[ء-ي][ً-ْ]*[ء-ي]|(?<=تَا)لل|لْت[َِ][ف-قزمهحبصج]َ?[ىطتمسقصا])")
    static let foreign: Set<String> = Set("فابيوس فارجاس فارما فارنهايت فازلين فاست فاستر فاستيان فاسكو فاغنر فاكس فالكون فالكونز فالنتاين فانتا فانتازيا فانتوم فاندام فاندربيلت فاندوم فانز فانسي فانكوفر واتر واتس واتسآب واتساب وارسو وارن وارنر وارويك واشنطن واشنطون واطسون والت والتر والدورف والمارت واندا وانغ".pySplit)
    static let foreignSuffix = re("(?:ات|يون|يين|ية|ي|ا)$")
    static let beforeArticle = re("^((?:أَ(?:فَ)?|لَ)بِ)ا(?=ل)")

    /// _wasl_after_prefix: a short vowel before the silent alif in وَاسْتَمَعَ، بِاسْمِ.
    /// A foreign name such as واتساب may have a long vowel there.
    static func waslAfterPrefix(_ word: String) -> String {
        guard word.unicodeScalars.contains("ا") else { return word }
        let bare = rxMarksClass.sub("", word)
        if foreign.contains(bare) || foreign.contains(foreignSuffix.sub("", bare)) { return word }
        return prefixWasl.sub("\\1" + wasla, beforeArticle.sub("\\1" + wasla, word))
    }

    static let startU = re("^ا(?=[ء-ي](?:(?:ْ[ء-ي]ّ?|ّ)ُ|ُّ))")
    static let uDefective: Set<String> = Set("ابلوا اتلوا اخلوا ادعوا ادنوا ارجوا اسموا اشكوا اعفوا اغدوا اغزوا امحوا".pySplit)
    static let weakVerb = re("(ا[ء-ي]{2}و)(?:ا|ه|ها|هم|هما|هن|ني|نا)")
    static let initialNoun = re("ا(?:بن|سم|مرؤ)(?:ه|ك|نا|$)")

    /// _start_damma: start اُكْتُبْ with u, but اِمْشُوا with i (the damma belongs to the ending).
    static func startDamma(_ word: String) -> String {
        let bare = rxMarksClass.sub("", word)
        if bare.pyStartsWith("ال") || initialNoun.match(bare) != nil { return word }
        if let weak = weakVerb.fullmatch(bare), !uDefective.contains(weak.group(1)! + "ا"), !word.pyContains("ّ") {
            return word
        }
        return startU.sub("اُ", word)
    }

    static let rxWrittenAlifVowel = re("(?:(?<=^)|(?<=[\\s\"'(\u{00AB}]))((?:[\u{0648}\u{0641}\u{0628}\u{0643}\u{0644}][\u{064E}\u{0650}]?)?)\u{0627}[\u{064E}\u{064F}\u{0650}]")

    /// `script_wasl` (21039dd): `markWasl` for a recording script: a vowel the writer put on a bare alif at a word's start
    /// (اُكْتُبْ، اِسْتَمِعْ) shows hamzat al-wasl, not a hamza, so it is taken off first, as the reading path does;
    /// `markWasl` would take it for the diacritizer's and give the word a glottal stop the speaker did not say.
    public static func scriptWasl(_ input: String) -> String { markWasl(rxWrittenAlifVowel.sub("\\1\u{0627}", input)) }

    /// `mark_wasl`.
    public static func markWasl(_ input: String) -> String { markWasl(input, shorten: true) }

    /// `mark_wasl(text, shorten)`: hamzat al-wasl in connected speech. `shorten` false (2.23, for Phonon voices, which
    /// were trained on ordinary spelling) keeps a long vowel before it as written (فِي ٱلْبَيْتِ, not فِ ٱلْبَيْتِ); the
    /// helping vowels are given either way (مِنَ ٱلْبَيْتِ).
    public static func markWasl(_ input: String, shorten: Bool) -> String {
        let text = normalize(input)
        let sc = text.scalars
        func slice(_ a: Int, _ b: Int) -> String { a < b ? String(scalars: sc[a..<b]) : "" }
        var out: [String] = []
        var prevWord = false
        var last: Int?
        var pos = 0
        for m in rxWord.finditer(text) {
            let gap = slice(pos, m.start())
            if rxPhraseBreak.search(gap) != nil { prevWord = false }
            var w = m.value
            if rxLoneAlif.fullmatch(w) != nil {
                out.append(gap)  // a lone alif is a typo, not a word
                pos = m.end()
                continue
            }
            // 2.23: a word already written with the wasla (ٱللَّه, as the fixed-word table writes it) joins too: the
            // sukun before it takes its helping vowel (مِنَ ٱللَّه) and a long vowel before it is shortened (عَلَى ٱللَّه)
            if w.pyStartsWith(alef), let hamza = hamzaAlif(w) {
                w = hamza       // a hamza, not a wasla: the word stands on its own
            } else if prevWord && (w.pyStartsWith(alef) || w.pyStartsWith(wasla)) {
                if w.pyStartsWith(alef) { w = wasla + rxLeadingMarks.sub("", w.py(1)) }
                if let last {
                    out[last] = helpingVowel(out[last])
                    if shorten { out[last] = shortBeforeWasl(out[last]) }
                }
            } else if w.pyStartsWith(alef) {
                w = startDamma(w)
            } else if w.pyStartsWith(wasla) {
                let plain = alef + w.py(1)
                let changed = startDamma(plain)
                if changed != plain { w = changed }
            }
            w = waslAfterPrefix(w)
            out.append(gap)
            out.append(w)
            last = out.count - 1
            prevWord = true
            pos = m.end()
        }
        out.append(slice(pos, sc.count))
        return out.joined()
    }
}
