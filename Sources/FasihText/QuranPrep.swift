import Foundation
import FasihTextSupport

/// Port of Fasih's scripts/quran_prep.py (3.1). Convert the signs used by the Tanzil and
/// King Fahd texts, the mushafs of India and Pakistan and the Warsh reading to ordinary
/// vowelled spelling. Keep the source order of the rules, including the order of marks.
enum QuranPrep {
    private typealias Rules = [(PyRegex, String)]

    private static func apply(_ rules: Rules, to text: String) -> String {
        rules.reduce(text) { $1.0.sub($1.1, $0) }
    }

    static let signs = re("[ؐ-ؗٓ-ٰٞٱۖ-ۭ࣓-࣢ࣰ-ࣲ]")
    private static let asianSigns = re("[ؐ-࣓ؗ٘-࣢]|ا[ٰٖ]|ا[َ-ِ](?=.*ۡ)|ۡ.*ا[َ-ِ]|ِيۡ|ُوۡ|ه[ٖٗ]", .dotAll)
    private static let warshSigns = re("ا[َ-ِ]?[۪۬]|[اأ][َ-ِ]۟|(?<![ء-غف-يٱً-ْ])ا۟(?=[ء-غف-يٱ])|اَۢ|[ب-ي]ّ?۪(?!ى)|[ب-ن]ّ?[َ-ِ]ّ?ٓ")
    private static let warshAlif = re("^[^ء-غف-يٱ]*ا(?:[ُِ]|َ(?!ل(?:ْ|[ء-غف-يٱ])))|[ً-ࣰِ-ࣲ][اى]?ْ?ۖ?\\s+ا(?:[ُِٰ]|َ(?!ل(?:ْ|[ء-غف-يٱ])))|[َ-ِ]اَ|لذ[َِ]|اليْ|لّ?ِّ?لهِ|(?<![ء-غف-يٱً-ْ])(?:[وفأ]َ)?(?:[وفبك][َِ])?ال[َُ]ا[ء-غف-يٱ]")
    private static let mushaf = re("[ۖۥۦࣰ-ࣲ]|َيٰ|[ويىٰ]ٓ|َآ(?:[ءئؤأإ\\s])")
    private static let mushafSpelling = re("ٱ.*[ٰٓۖ-ۭۜۢ]|[ٰٓۖ-ۭۜۢ].*ٱ|[ےۓ۟ۡۤ-ۦ۪-ࣰ۬-ࣲ]", .dotAll)
    private static let notWarsh = re("[ؐ-ٖؗ-٘ٱۗ-࣓ۚۡ-࣢]")
    private static let quranic = re("[ؐ-ٖؗ-ٜ٘ٞۖ-ۭ࣓-࣢ࣰ-ࣲ]|ٱ.*ٰ|ٰ.*ٱ", .dotAll)
    private static let notWords = re("(?<![ء-غف-يٱً-ْٰ])(?:كهيعص|عسق|طه)(?![ء-غف-يٱً-ْٰ])")
    private static let word = re("[ء-غف-يٱ][ء-غف-يٱً-ْٰ]*")
    private static let names = ["ا": "أَلِفْ", "ل": "لَامْ", "م": "مِيمْ", "ص": "صَادْ", "ر": "رَا", "ك": "كَافْ", "ه": "هَا", "ي": "يَا", "ع": "عَيْنْ", "ط": "طَا", "س": "سِينْ", "ح": "حَا", "ق": "قَافْ", "ن": "نُونْ"]
    private static let opening = Set("الر الم المر المص حم ص طس طسم طه عسق ق كهيعص ن يس".pySplit)
    private static let tan = ["ً": "َ", "ٌ": "ُ", "ٍ": "ِ"]
    private static let untan = ["َ": "ً", "ُ": "ٌ", "ِ": "ٍ"]
    private static let startVowel = ["۬": "أَ", "۪": "إِ", "۟": "أُ"]
    private static let shadda = Set("إلا التي الذي الذين المدرس ثم حتى كل محمد مدرس والتي والذي والذين وحتى وكل".pySplit)

    private static let shaddaFirst: Rules = [
        (re("([ً-ࣰِٰٖٗٞ-ࣲ])ّ"), "ّ\\1"),
        (re("([ۭۢ])([ْۡ])"), "\\2\\1"),
    ]
    private static let yaSeat: Rules = [
        (re("ئْ(?=[اىً-ِ])"), "يْئ"),
        (re("ئْ(?=[اً-ِ])"), "يْئ"),     // شَئْاً, in Warsh texts
    ]
    private static let yaHamza = re("(?<=ِ)ي((?:[َ-ِ]?ٓ|ٓ[َ-ِ]?))ٔ")
    private static let tatweel: Rules = [
        (re("ـ(?:َٔ|َٔ)ا"), "آ"),     // ٱلْـَٔاخِرَة
        (re("ـ([ً-ࣰٰٖ۪ۭٓٗٞ۟ۡۢ۬-ࣲ]*)[ٕٔ]"), "ئ\\1"),     // on the line, inside a word: سُـِٔلَ
        (re("ا([ً-ࣰٰٖ۪ۭٓٗٞ۟ۡۢ۬-ࣲ]*)ٕ"), "إ\\1"),
    ]
    private static let seatedHamza = re("([اويى])([ً-ࣰٰٖ۪ۭٓٗٞ۟ۡۢ۬-ࣲ]*)[ٕٔ]")
    private static let remainingHamza: Rules = [
        (re("(?<=ر)َْ?ٰٔ[ْۡ]?(?=تُ)"), "َأْ"),     // فَٱدَّٰرَٰٔتُمْ
        (re("َٰٔ"), "آ"),     // ٱلَٰٔنَ
        (re("([ً-ْ])[ٕٔ]"), "ء\\1"),
    ]
    private static let alifMadda: Rules = [
        (re("ئَ?ٰ"), "آ"),     // ٱلْـَٔاخِرَة
        (re("أَ?ٓ"), "آ"),
    ]

    /// _compose: shadda before the short vowel, hamza and seat in a single character.
    private static func compose(_ input: String) -> String {
        var t = apply(shaddaFirst, to: input).pyReplace("ٰٓ", "ٰٓ")
        t = apply(yaSeat, to: t)
        t = yaHamza.sub(t) { "يئ" + $0.group(1)!.pyReplace("ٓ", "") }
        t = apply(tatweel, to: t)
        let seat = ["ا": "أ", "و": "ؤ", "ي": "ئ", "ى": "ئ"]
        t = seatedHamza.sub(t) { seat[$0.group(1)!]! + $0.group(2)! }
        t = apply(remainingHamza, to: t).pyReplace("ٔ", "ء").pyReplace("ٕ", "").pyReplace("ـ", "")
        return apply(alifMadda, to: t)
    }

    private static let asianPauses: Rules = [
        (re("[ؕࣝ-ࣟ]"), "ۚ"),     // ط، قف، وقفة: a pause
        (re("[ؐ-࣓ؔؖؗ٘-ࣜ࣠-࣢]"), ""),
    ]
    private static let asianSpelling: Rules = [
        (re("(?<![ء-غف-يٱً-ْ])ۨ|(?<=[ً-ٍ])ۨ|ۨ(?=\\s)"), ""),     // the n joining a tanween
        (re("(ل[َِ]?ل)ّٰ(?=ه)"), "\\1َّ"),     // اللّٰه، لِلّٰه
        (re("(?<![ء-غف-يٱً-ْ])اِ?ۨ"), "ا"),
        (re("هٗ(?![ء-غف-يٱ])"), "هُۥ"),     // لَهٗ: as لَهُۥ
        (re("هٖ(?![ء-غف-يٱ])"), "هِۦ"),
        (re("ٗو?"), "ُو"),
        (re("ٖ[يى]?"), "ِي"),
        (re("اٰ(?:[يى](?![ء-غف-يٱً-ْٰ]))?"), "آ"),     // اٰمَنُوا، رَاٰي
        (re("اٖي?"), "إِي"),     // اٖلٰفِهِمْ
        (re("(?<=[َْ])اً"), "أً"),     // مَلْجَاً، خِطْاً
        (re("ٰ[يى]ْ?(?![ء-غف-يٱً-ْٰ])"), "َى"),     // عَلٰي
        (re("ٰ[يى](?=[ء-غف-يٱ])"), "َا"),     // مُرْسٰىهَا
        (re("ٰو(?![ً-ْٰ])ا?"), "َا"),     // الصَّلٰوة، الرِّبٰوا
        (re("(?<=[ًَ])ي(?![ء-غف-يٱً-ْ])"), "ى"),
        (re("َ?ٰ"), "َا"),
        (re("(ُ)وْ"), "\\1و"),
        (re("(ِ)يْ"), "\\1ي"),
        (re("(?<![ء-غف-يٱً-ْ])اَ(?=ل(?:ّ[َٰ]?[ذت]|ل?َّ?ه|لّ|[ء-غف-يٱ]ّ))"), "ا"),
        (re("(?<=[َِ])ا(?=ي[ْۡ])"), ""),     // وَجِايْٓءَ
        (re("ا(?=[ٌَُْ])"), "أ"),
        (re("ا(?=[ٍِ])"), "إ"),
        (re("(?<![ء-غف-يٱً-ْ])(لَ)ا?إِ?ا(?=لَ)"), "\\1إِ"),     // لَاۡاِلَي
    ]

    /// _asian: the signs and long vowels of the mushafs of India and Pakistan.
    private static func asian(_ text: String) -> String {
        apply(asianSpelling, to: apply(asianPauses, to: text).pyReplace("ۡ", "ْ"))
    }

    private static let warshLetters: Rules = [
        (re("ءِيْ(?![ء-غف-يٱ])"), "ءِ"),
        (re("(?<=ءَ)اٰ۬"), "ا"),     // ءَاٰ۬مَنتُمْ
        (re("س۬(ي|(?=ئ))"), "سِي"),     // س۬ےٓءَ
    ]
    private static let openingCandidate = re("(?<!\\S)[^\\sۚ]{2,16}")
    private static let articleLam = re("(ال|لِل|[وفبك][َِ]ال)۬ل۪يْ")
    private static let alLai = re("ا([َ-ِ]?)(۬?)ل۪يْ|(?<=ا)ل۪يْ")
    private static let warshAlifs: Rules = [
        (re("(?<=ٰ)۪"), ""),
        (re("(?<=[ء-غف-يٱّ])(?<!ا)۪"), "َ"),
        (re("اَ(?=[ۢۚ]|\\s|$)"), "َا"),     // نُشُراَۢ
    ]
    private static let warshTanween = re("([اي])([ًࣰ])(?![ء-غف-يٱ])")
    private static let warshArticle: Rules = [
        (re("(ا[َ-ِ]?[۬ٱ]?ل|(?<![ء-غف-يٱ])(?:[وف]َ)?لّ?[َِ]ل)(?=(?:ذ[َِ]|تِ|هِ|يْ)|ٰ)"), "\\1َّ"),
        (re("(?<=۬ل)ش(?=َ)"), "شّ"),     // اَ۬لشَفَٰعَةَ, a shadda missing from the text
        (re("(?<![ء-غف-يٱً-ْ])((?:أَ)?[وفبك][َِ](?:بِ)?)ال(?=ّ?[َ-ِ]ا(?!لَ?ه))"), "\\1ٱل"),
        (re("(?<![ء-غف-يٱً-ْ])([وفبك][َِ])ا[َ-ِ]?۬(?=ل)"), "\\1ٱ"),     // وَاَ۬للَّهُ
        (re("((?:(?<![ء-يَ-ِ])ا|ٱ|ا(?=[َ-ِ]?۬))[َ-ِ]?۬?ل|(?<![ء-غف-يٱ])(?:[وف]َ)?لِل|(?<![ء-غف-يٱ])وَلَل)(ّ?[ُِ])ا"), "\\1\\2"),
        (re("((?:(?<![ء-يَ-ِ])ا|ٱ|ا(?=[َ-ِ]?۬))[َ-ِ]?۬?لَ|(?<![ء-غف-يٱ])(?:[وف]َ)?[لِ]*لِلَ|(?<![ء-غف-يٱ])وَلَلَ)ا(?!ٓ?(?:\\s|$|[ۚ]))(?!خِر|خَر|زِف|يٰ|يَ|مِن|فِل|ثِم|مِر|كِل|صَال|صَا|فَاق|ذَان|نَ|ٰ|لٰ)"), "\\1"),
        (re("اَ۟(?=نزِلَ|لْقِيَ|شْهِدُوا)"), "أَأُ"),
        (re("اوْ۟ن|اَوْ۟ن"), "اَؤُن"),
        (re("([أا]َ)۟(?=ذَ|نّ|لَٰه)"), "\\1ئِ"),
        (re("(?<!\\S)اوْ(?=لَٰ)"), "أُو"),     // أَوْلِيَآءُۖ اوْلَٰٓئِكَ
    ]
    private static let warshInitialHamza: Rules = [
        (re("(?<!\\S)ا[َ-ِ]?۪(?=لَ(?:ي|ا)|لّ|نّ|ذَا|[نذ][َِْ]?(?:\\s|$)|خْوَ|بْرَٰ)"), "إِ"),
        (re("(?<!\\S)ا[َ-ِ]?۬(?=لَ(?:آ|ا)(?![ء-غف-يٱ])|نْ\\s|[ء-غف-يٱ](?<!ل))"), "أَ"),
        (re("(?<!\\S)ا[َُ]?[۟۬]?لَ(?=\\s+(?:لُوط|فِرْعَوْن))"), "آلَ"),     // جَآءَ ا۟لَ لُوطٍ
    ]
    private static let finalHamza = re("(?<=[َ-ِ])ا(?=[َُ])")
    private static let onlyLetters = re("[^ء-ي]")
    private static let spaces = re(#"(\s+)"#)
    private static let initialAlif = re("ا([َ-ِ]?)([۪۬۟]?)(ٰ?)(.*)", .dotAll)
    private static let joinedAllah = re("^([وفب][َِ])ا(?=لل)")
    private static let longAllah = re("^ٓ?للَّ(?=ه)")
    private static let tanweenEnd = re("([ً-ࣰٍ-ࣲ])[اى]?$")
    private static let initialLamNun = re(#"لّ|ن[َِْ]?(?:\W|$)"#)
    private static let vowelledHamza = re("ء[َ-ِ]$")
    private static let umma = re(#"مَّ(?:\W|$)|مَّة"#)
    private static let finalBare = re("([ء-غف-يٱ])ّ?([َ-ِْ])ا?$")
    private static let voicedLetter = re("[ء-غف-يٱ][ً-ْ]")
    private static let finalAlif = re("ا$")
    private static let lostLam = re("^ٓ?ل(?=[ء-غف-يٱ]ّ)")
    private static let finalVowel = re("[َ-ِ](?=ا?$)")

    /// _warsh: translate Warsh's marks into Uthmani spelling before applying the common rules.
    /// A dropped hamza passes its vowel to the preceding letter (قَدَ اَفْلَحَ). In ordinary
    /// spelling restore the hamza instead of joining the two words.
    private static func warsh(_ input: String, assimilate: Bool) -> String {
        var t = input.pyReplace("\u{200F}", "").pyReplace("۞", "").pyReplace("ۖ", "ۚ")
        t = apply(warshLetters, to: t)
        t = openingCandidate.sub(t) { m in
            let w = onlyLetters.sub("", m.value).pyReplace("أ", "ا")
            return opening.contains(w) && (m.value.pyContains("ٓ") || w == "طه") ? open(w) : m.value
        }
        t = articleLam.sub("\\1", t)
        t = alLai.sub(t) { m in (m.group(1).map { "ا" + $0 + (m.group(2) ?? "") } ?? "") + "لَّايْ" }
        t = apply(warshAlifs, to: t)
        t = warshTanween.sub(t) { $0.group(2)! + ($0.group(1)! == "ا" ? "ا" : "ى") }
        t = apply(warshArticle, to: t).pyReplace("أَ۟", "أَؤُ")
        t = apply(warshInitialHamza, to: t)
        let vowels = ["َ": "أَ", "ُ": "أُ", "ِ": "إِ"]
        let endVowels = ["ً": "َ", "ࣰ": "َ", "ٌ": "ُ", "ࣱ": "ُ", "ٍ": "ِ", "ࣲ": "ِ"]
        var out: [String] = []
        var prev = ""
        for var w in spaces.split(t) {
            if w.isEmpty || w.pyIsSpace { out.append(w); continue }
            let start = prev.isEmpty || out.last?.pyContains("\n") == true || "ۚ،.؛؟:".unicodeScalars.contains(prev.py(at: -1))
            if let m = initialAlif.match(w) {
                var har = m.group(1)!
                let dot = m.group(2)!, dag = !m.group(3)!.isEmpty
                var rest = joinedAllah.sub("\\1ٱ", m.group(4)!)
                if dag { rest = longAllah.sub("للَّا", rest) }
                let wasl = !dot.isEmpty && (!har.isEmpty || dot != "۟")
                let tan = tanweenEnd.search(prev)
                if dot == "۟" && har.isEmpty { har = "ُ" }
                if har.isEmpty && dot.isEmpty && !dag && initialLamNun.match(rest) != nil && vowelledHamza.search(prev) != nil {
                    har = "ِ"
                }
                if wasl && umma.match(rest) != nil && dot == "۟" {
                    w = "أُ" + rest
                } else if start && (wasl || !har.isEmpty || dag) {
                    let first = wasl ? (rest.pyStartsWith("ل") ? "ٱ" : startVowel[dot]!) : (dag ? "آ" : vowels[har]!)
                    w = first + rest
                } else if wasl {
                    if let tan, !har.isEmpty, out.count >= 2 {
                        let vowel = endVowels[tan.group(1)!]!
                        if rest.pyStartsWith("لُّ") {
                            out[out.count - 2] = tan.before + vowel + "لْ"
                            w = "لُ" + rest.py(3)
                        } else {
                            out[out.count - 2] = tan.before + vowel + "ن" + har
                            w = "ٱ" + rest
                        }
                    } else { w = "ٱ" + rest }
                } else if !har.isEmpty || dag {
                    let bare = finalBare.search(prev)
                    if let tan, assimilate, out.count >= 2 {
                        let prevStem = tan.before + endVowels[tan.group(1)!]! + "ن"
                        prev = prevStem + (har.isEmpty ? "َ" : har) + (dag ? "ا" : "") + rest
                        out.removeLast()
                        out[out.count - 1] = prev
                        continue
                    }
                    if let bare, bare.group(1) != "ء", assimilate, out.count >= 2 {
                        prev = finalAlif.sub("", prev) + (dag ? "ا" + lostLam.sub("", rest) : rest)
                        out.removeLast()
                        out[out.count - 1] = prev
                        continue
                    }
                    w = (dag ? "آ" : vowels[har]!) + rest
                    if let bare, tan == nil, bare.group(1) != "ء", out.count >= 2 {
                        out[out.count - 2] = finalVowel.sub("ْ", prev)
                    }
                } else if vowelledHamza.search(prev) != nil && voicedLetter.match(rest) != nil && !rest.pyStartsWith("ل") {
                    w = "أَ" + rest
                }
            }
            out.append(w)
            prev = w
        }
        return finalHamza.sub("أ", out.joined().pyReplace("۬", "").pyReplace("۪", ""))
    }

    // Stop signs stay distinct from punctuation written by the author until the final pass.
    private static let pause = "\u{02}"
    private static let stops: Rules = [
        (re("(?<=[ًࣰٌٍ-ࣲَانلْۡه])ۜ(?=[\\sۖ-ۚ]|$)"), "\u{02}"),
        (re("\\s*[ۗۘۚ]"), "\u{02}"),
        (re("(?:\\s*\u{02})+"), "\u{02}"),
    ]

    /// vowelled: count the King Fahd Complex's own sukun and tanween as marks too.
    private static func vowelled(_ text: String) -> Bool {
        var letters = 0, marks = 0
        for c in text.unicodeScalars {
            switch c.value {
            case 0x0621...0x064A, 0x0671: letters += 1
            case 0x064B...0x0652, 0x0656, 0x0657, 0x065E, 0x0670, 0x06E1, 0x08F0...0x08F2: marks += 1
            default: break
            }
        }
        return letters > 1 && marks * 2 >= letters
    }

    private static let openingWord = re("(?<![ء-غف-يٱً-ْ])[ء-يّٰ]{1,8}(?![ء-غف-يٱً-ْ])")
    private static let startWords = re(#"(\s*(?:[^\s]+\s+){3}[اٱ]لر[َّ]*حِيمِ?)?((?:\s*(?<![ء-غف-يٱً-ْ])[ا-ي]{1,5}(?![ء-غف-يٱً-ْ]))+)"#)

    /// _open: name the letters opening a sura.
    private static func open(_ text: String) -> String {
        openingWord.sub(text) { m in
            let w = onlyLetters.sub("", m.value)
            if w == "طسم" { return "طَا سِيمْ مِيمْ" }
            if w == "طه" { return "طَاهَا" }
            return opening.contains(w) ? w.unicodeScalars.map { names[String($0)]! }.joined(separator: " ") : m.value
        }
    }

    /// _start: unmarked opening letters at the start of a verse, or after the basmalah.
    private static func start(_ text: String) -> String {
        guard let m = startWords.match(text) else { return text }
        return (m.group(1) ?? "") + open(m.group(2)!) + m.after
    }

    private static let nameOfGod: Rules = [
        (re("((?:[اٱ]َ?|(?<![ء-غف-يٱً-ْ])(?:[وف]َ)?لِ)[۪۬]?ل)ل(?=ه[ً-ْ]*(?:[^ء-غف-يٱً-ْ]|$|م))"), "\\1لَّ"),
        (re("(?<![ء-غف-يٱً-ْ])((?:[وف]َ)?لِل)(?=هِ(?:[^ء-غف-يٱً-ْ]|$))"), "\\1َّ"),
    ]
    private static let kingFahd = re("[ٱࣰۡ-ࣲ]")
    private static let beforeWasl = re("([َ-ِ])(ٔ?ا?\\s+ا?)ِ?ۨ")
    private static let smallBeforePause = re("ۖ([ۥۦ])")
    private static let openingMim = re("(?<=لٓم)[َّ]+(?=ٓ)")
    private static let openingMadda = re("(?<![ء-غف-يٱً-ْ])[ا-يّٰ]{1,5}ٓ[ا-يّٰٓ]*(?![ء-غف-يٱً-ْ])")
    private static let openingMarks = re("[ّٰٓ]")
    private static let initialIlah = re("(?<![ء-غف-يٱً-ْ])اِ(?=لَ?ٰه)")
    private static let silentLetters: Rules = [
        (re("([ًࣰٗ])\\s+([ىا])(?![ء-غف-يٱً-ْ])"), "\\1\\2"),     // هُدࣰ ى، أَحَدࣰ ا in some files
        (re("َ?ا([ًࣰ])(?![ء-غف-يٱ])"), "\\1ا"),     // كِتَاباً: كِتَابًا
        (re("(?<=[ء-غف-يٱ])ي([ًࣰ])(?![ء-غف-يٱ])"), "\\1ى"),     // هُديً
        (re("وٓ(?=ا)"), "و"),     // قَالُوٓا۟
        (re("(ُو|و[ْۡ])ا[ْ۟](?![ء-غف-يٱ])"), "\\1ا"),     // قَالُوا: as usual
        (re("[ء-غف-يٱ]۟|اْ"), ""),
    ]
    private static let kingFahdSilent = re("(?<=ُ)وْ(?=[ء-غف-يٱ])|(?<=إِ)يْ|(?<=ي[ْۡ])يْ")
    private static let specialSigns: Rules = [
        (re("ص([ً-ْۡ]*)ۜ(?=[ً-ْۡ]*[ء-غف-يٱ])"), "س\\1"),     // وَيَبْصُۜطُ: s
        (re("ۜ(?=ص)|(?<=ص)ۜ|ۣ"), ""),
        (re("[۪ٜ][ىي]ٰ?(?=ه)"), "ِي"),     // مَجْر۪ىٰهَا: imala, nearest to a long i
        (re("[۪-ٜ۬]"), ""),
    ]
    private static let smallCircle: Rules = [
        (re("ا۠(?=\\s*(?:[\u{02}.]|[۝-۞۩\\d\\s]*$))"), "ا"),     // أَنَا۠: its alif is said only when stopping
        (re("[ء-غف-يٱ]۠"), ""),
    ]
    private static let longAlif = re("(?<=َ)(?:آ|آ(?=ٓ))")
    private static let longAlifSigned = re("(?<=َ)(?:آ|آ(?=ٓ))(?<!بُرَآ)(?<!وَنَآ)(?=[ءئؤ\u{02}]|[ء-غف-يٱ]ّ|(?<!وَّآ)(?<!رَآ)(?:[^ء-غف-يٱً-ْ]|$))")
    private static let longAlifPlain = re("(?<=َ)(?:آ|آ(?=ٓ))(?<!بُرَآ)(?<!وَنَآ)(?=[ءئؤ\u{02}]|[ء-غف-يٱ]ّ|(?<!وَّآ)(?<!رَآ)(?:(?<=[منهذي]َآ)|(?<=َّآ)|(?<=لَآ)(?<!مَلَآ))(?:[^ء-غف-يٱً-ْ]|$))")
    private static let smallLetters: Rules = [
        (re("(?<=ْ)(?:ِۧ|ِۧ)"), "يِ"),     // يُحْـِۧىَ: yuḥyiya
        (re("(?<=ِ)(?:ِّۧ|ِّۧ)"), "يِّ"),     // وَلِـِّۧىَ
    ]
    private static let shortPronoun = re("(ه[ُِ])[ۥ-ۧ](?=\\s*(?:[\u{02}.]|[۝-۞۩\\d\\s]*$))")
    private static let shortWarsh = re("(?<=[ب-ن]ِ)ۦ(?=\\s*(?:[\u{02}.]|[۝-۞۩\\d\\s]*$))")
    private static let daggerAlif: Rules = [
        (re("[ۦۧ]"), "ي"),
        (re("(ل[َِ]?لّ)َ?ٰ(?=ه)"), "\\1َ"),
        (re("(?<!َ)ىٰ(?![ء-غف-يٱً-ْ])"), "ى"),     // علىٰ، موسىٰ, with no other mark
        (re("(?<!َ)(?:ىٰ(?=[ء-غف-يٱ])|وٰ(?=ة))"), "َا"),
        (re("َ?ٰ[يى](?![ء-غف-يٱً-ْٰ])"), "َى"),
        (re("َ?ٰ[يى](?=[ء-غف-يٱ])"), "َا"),
        (re("أَا(?=ذْ)"), "أَ"),     // لَأَا۟ذْبَحَنَّهُ
    ]
    private static let finalYa = re("(?<=َ)ي(?![ء-غف-يٱً-ْٰ])")
    private static let spelling: Rules = [
        (re("(?<=َ)[ىي]ٰ"), "ى"),
        (re("(?<=َ)وٰا?"), "ا"),
        (re("اٰ"), "آ"),
        (re("َ?ٰ"), "َا"),
        (re("(?<=َ)ى(?=[ء-غف-يٱ])"), "ا"),     // هَدَىٰهُمْ
        (re("ءَا(?=[ء-غف-يٱ])"), "آ"),     // ءَاذَان
        (re("(?<=ِ)ى|ى(?=[ٌ-ْ])"), "ي"),     // فِى، ٱلنَّبِىُّ، شَىْء: ي
        (re("ى(?=ًا)"), "ي"),
        (re("(?<=يْ)[ىي](?=[ء-غف-يٱ])"), ""),     // بِأَيْيْدٍ
        (re("يْ?(?=يّ)"), ""),     // بِأَييِّكُمُ
        (re("(?<=[سل]َأُ)و(?=رِي|صَلّ)"), ""),     // سَأُورِيكُمْ
        (re("أُوْ?(?=ل(?:َا[ئءت]|ُو|ِي))"), "أُ"),     // أُولَٰئِكَ، أُولِي
        (re("آا?للَّ(?=ه)"), "آلَّا"),     // آللَّهُ، آلذَّكَرَيْنِ
        (re("آا?ل(?=[ء-غف-يٱ]ّ)"), "آ"),
        (re("(?<=لَ)ل(?=[ت-ن]ّ)(?!ل)"), ""),     // وَلَلدَّارُ
        (re("(?<=[ٌٍ])ا(?![ء-غف-يٱ])|(?<=ؤُ)ا(?![ء-غف-يٱ])"), ""),     // ٱمْرُؤٌا۟، شُرَكَٰٓؤُا۟
        (re("يَسُئُ"), "يَسُوءُ"),     // لِيَسُـُٔوا۟
    ]
    private static let stripSigns = re("[ۖ-ۭ]")
    private static let iqlab = re("([ً-ِ])(?:[ۭۢ][اى]?|[اى][ۭۢ])(?=\\s+ب)")
    private static let smallTanween = re("([َ-ِ])[ۭۢ](?=[اى]?(?:[\\s\u{02}]|$))")
    private static let nasalNun = re("نْ?[ۭۢ](?=\\s*ب)")
    private static let assimilationTanween = re("([ً-ٍ])[اى]?([ \u{00A0}]{1,2})([لرمن])ّ")
    private static let assimilationLetter = re("(?<=[َ-ِ])([ب-غف-ه])ْ?([ \u{00A0}]{1,2})([ب-ه])ّ")
    private static let assimilation: Rules = [
        (re("(?<=[ً-ْ])[تدذ]ْ?(?=تّ)|(?<=[ً-ْ])هْ?(?=هّ)|(?<=[ً-ْ])قْ?(?=كّ)|(?<=[ً-ْ])كْ?(?=كّ)"), ""),     // عَاهَدتُّمْ
        (re("(طْ?ت)ّ"), "\\1"),     // بَسَطْتَّ
    ]
    private static let initialShadda = re("(?<![ء-غف-يٱً-ْ])([ء-غف-يٱ])ّ")
    private static let bareNun = re("(?<=[َ-ِ])ن(?=[ت-ك])")
    private static let shortNun = re("(?<![ء-غف-يٱً-ْ])((?:[وفألب][َِ])?(?:[معأل]َ|[مإ]ِ|لَ[ٰا]?كِ)ن)(?=\\s+[ء-ئب-ي])")
    private static let lastNun = re("(?<=[َ-ِ])ن(?=\\s+[ء-ئب-ي])")
    private static let lastMim = re("((?:ه[ُِ]|كُ|تُ)م)(?=\\s+[ء-ئب-ي])")
    private static let waslAfterTanween = re("([ً-ٍ])[اى]?(?=[ \u{00A0}]{1,2}(?:ٱ|ا(?![ً-ْ])))")
    private static let waslAfterLam = re("(?<![ء-غف-يٱً-ْ])((?:[وف]َ)?لَ)ا(?=[ء-ه]ْ[ء-غف-يٱ]|تّ)")
    private static let waqfHamza = re("([اأ]ء?)ً(?=\\s*(?:\u{02}|$))")
    private static let waqfWord = re("([ء-غف-يٱ][ء-غف-يٱً-ْ]*)(?=\u{02})")
    private static let extraSpaces = re("(?<=\\S)  +(?=\\S)")
    private static let ordinarySigns: [Unicode.Scalar: String?] = [
        "ۡ": "ْ", "ࣰ": "ً", "ࣱ": "ٌ", "ࣲ": "ٍ", "ٗ": "ً", "ٞ": "ٌ", "ٖ": "ٍ",
        "ۖ": nil, "ۙ": nil, "ۛ": nil, "ۜ": nil, "ۤ": nil, "۝": " ", "۞": " ", "۩": " ",
    ]

    /// to_plain: the spelling a voice can read, with pausal forms at the mushaf's stops.
    static func toPlain(_ input: String, waqf: Bool, assimilate: Bool) -> String {
        var text = notWords.sub(input) { open($0.value) }
        if ["المص", "طسم"].contains(text.pyStrip(" \t\r\n.:،")) { text = open(text) }
        let signed = signs.search(text) != nil
        let full = vowelled(text)
        guard signed || full else { return text }

        text = apply(nameOfGod, to: text)
        let isMushaf = mushafSpelling.search(text) != nil
        let isQuranic = quranic.search(text) != nil
        let kfc = kingFahd.search(text) != nil
        text = text.pyReplace("آ", "آ").pyReplace("ۓ", "ۓ")
        var t = beforeWasl.sub(text) { untan[$0.group(1)!]! + $0.group(2)! }
        let yeh = t.pyContains("ے")
        t = smallBeforePause.sub("\\1ۖ", t)
        t = compose(yeh && notWarsh.search(t) == nil ? t.pyReplace("ے", "ي") : t)
        let isWarsh = notWarsh.search(t) == nil && (yeh || warshSigns.search(t) != nil ||
            (!t.pyContains("بِاَ") && warshAlif.search(t) != nil && mushaf.search(t) != nil))
        if isWarsh { t = warsh(t, assimilate: assimilate) }
        // Read the opening letters before any other rule can turn them into a word.
        t = openingMim.sub("", t)
        t = openingMadda.sub(t) { m in
            opening.contains(openingMarks.sub("", m.value)) ? open(m.value.pyReplace("ٓ", "")) : m.value
        }
        t = initialIlah.sub("إِ", t)
        let isAsian = !isWarsh && !t.pyContains("ٱ") && asianSigns.search(t) != nil
        if isAsian { t = asian(t) }
        t = apply(silentLetters, to: t)
        if kfc { t = kingFahdSilent.sub("", t) }
        t = apply(specialSigns, to: t.pyReplace("۟", ""))
        t = apply(stops, to: t)
        t = apply(smallCircle, to: t).pyTranslate(ordinarySigns)

        // Madda lengthens a vowel, but an initial alif with madda is a hamza and long a.
        let long = isMushaf || isWarsh || isAsian ? longAlif : (signed ? longAlifSigned : longAlifPlain)
        t = long.sub("ا", t).pyReplace("آ", "آ").pyReplace("ٓ", "")
        t = apply(smallLetters, to: t)
        if waqf {
            t = shortPronoun.sub("\\1", t)
            if isWarsh { t = shortWarsh.sub("", t) }
        }
        t = apply(daggerAlif, to: t.pyReplace("ۥ", "و").pyReplace("ۨ", "نْ"))
        if full && isQuranic { t = finalYa.sub("ى", t) }
        t = apply(spelling, to: t)
        if !full { return stripSigns.sub("", t).pyReplace(pause, "،") }
        t = start(t)

        // Iqlab: a small mim over nun or beside tanween becomes m before ب.
        if assimilate { t = iqlab.sub(t) { (tan[$0.group(1)!] ?? $0.group(1)!) + "مْ" } }
        t = smallTanween.sub(t) { untan[$0.group(1)!]! }
        t = nasalNun.sub("نۢ", t)
        t = t.pyReplace("نۢ", assimilate ? "مْ" : "نْ").pyReplace("ۢ", "").pyReplace("ۭ", "")
        if assimilate {
            t = assimilationTanween.sub(t) { m in
                let consonant = m.group(3)!
                return tan[m.group(1)!]! + consonant + "ْ" + m.group(2)! + consonant
            }
            t = assimilationLetter.sub(t) { $0.group(3)! + "ْ" + $0.group(2)! + $0.group(3)! }
            t = apply(assimilation, to: t)
        }
        t = initialShadda.sub("\\1", t)
        t = stripSigns.sub("", t)
        if isQuranic {
            t = fillSukun(t)
        } else {
            // In ordinary spelling only a nun or mim can be left unmarked like this.
            t = word.sub(t) { m in
                let w = bareNun.sub("نْ", m.value)
                return complete(w) ? w : m.value
            }
            t = shortNun.sub("\\1ْ", t)
            let filled = lastNun.sub("نْ", t)
            if filled != t && filled.pyCount(" ") >= 3 && written(filled).allSatisfy(\.done) { t = filled }
            t = lastMim.sub("\\1ْ", t)
        }
        if assimilate { t = waslAfterTanween.sub(t) { tan[$0.group(1)!]! + "نِ" } }
        t = waslAfterLam.sub("\\1ٱ", t)
        if waqf {
            if signed { t = waqfHamza.sub("\\1َا", t) }
            t = waqfWord.sub(t) { ArPrep.waqfWord($0.group(1)!) }
        }
        return extraSpaces.sub(" ", t.pyReplace(pause, "،"))
    }

    private static let plainWord = re("[ء-غف-يٱ][ء-غف-يٱً-ْ]*")
    private static let notLetterOrMark = re("[^ء-غف-يٱً-ْٰ]")
    private static let missingFatha = re("(?:[وف]َ?)?(?:ه[ُِ]|(?:لَق|بَق|رَض|نَس|خَف|خَش|حَظ|فَن)ِ)[وي]")
    private static let bareMarks = re("[ً-ْٰ]")
    private static let skip = Set("اىٱآٰ".unicodeScalars)
    private static let wawVowels = Set("ًٌٍُ".unicodeScalars)
    private static let punctuation = Set("،؛؟,.:;!?\n".unicodeScalars)

    private static func isMark(_ c: Unicode.Scalar) -> Bool { (0x064B...0x0652).contains(c.value) }
    private static func isVowel(_ c: Unicode.Scalar) -> Bool { (0x064B...0x0650).contains(c.value) }

    private static func silentLam(_ w: [Unicode.Scalar], _ i: Int) -> Bool {
        w[i] == "ل" && i + 2 < w.count && isMark(w[i + 2]) &&
            (w[i + 2] == "ّ" || (i + 3 < w.count && w[i + 3] == "ّ"))
    }

    /// fill_sukun: an unmarked consonant in a fully vowelled text is silent.
    private static func fillSukun(_ text: String) -> String {
        let letters = text.scalars
        return plainWord.sub(text) { m in
            let w = m.value.scalars
            guard w.contains(where: isMark) else { return m.value }
            var out = String.UnicodeScalarView()
            for (i, c) in w.enumerated() {
                out.append(c)
                if i == 0 || skip.contains(c) || isMark(c) || (i + 1 < w.count && isMark(w[i + 1])) { continue }
                if (c == "و" && wawVowels.contains(w[i - 1])) || (c == "ي" && w[i - 1] == "ِ") || c == "ة" { continue }
                if silentLam(w, i) { continue }
                if i == w.count - 1 && m.end() < letters.count && letters[m.end()] == "،" { continue }
                out.append("ْ")
            }
            return String(out)
        }
    }

    /// complete: the writer supplied every necessary mark. A word at a pause can omit
    /// the final vowel. A shadda still needs a vowel of its own.
    static func complete(_ input: String, last: Bool = false) -> Bool {
        let cleaned = notLetterOrMark.sub("", input)
        let w = cleaned.scalars
        guard w.contains(where: isMark), last || missingFatha.fullmatch(cleaned) == nil else { return false }
        for (i, c) in w.enumerated() {
            if c == "ّ", !(i + 1 < w.count && isVowel(w[i + 1])),
               !isVowel(w[i > 0 ? i - 1 : w.count - 1]), !(last && i == w.count - 1) { return false }
            if isMark(c) || skip.contains(c) { continue }
            if i + 1 < w.count ? isMark(w[i + 1]) || w[i + 1] == "ٰ" : last { continue }
            var j = i - 1
            while j >= 0 && w[j] == "ّ" { j -= 1 }
            if j >= 0 && ((c == "و" && wawVowels.contains(w[j])) || (c == "ي" && w[j] == "ِ")) { continue }
            if !silentLam(w, i) { return false }
        }
        return true
    }

    /// _written: keep track of complete words before dictionary or diacritizer changes.
    private static func written(_ text: String) -> [(text: String, done: Bool)] {
        let line = text + "\n"
        let full = vowelled(line)
        let sc = line.scalars
        return word.finditer(line).map { ($0.value, complete($0.value, last: full && punctuation.contains(sc[$0.end()]))) }
    }

    /// keep_written: the diacritizer fills missing vowels. Match on the bare spelling,
    /// with up to three words' allowance for dictionary expansions and omissions.
    static func keepWritten(_ before: String, _ after: String) -> String {
        guard before.unicodeScalars.contains(where: isMark) else { return after }
        func bare(_ w: String) -> String { bareMarks.sub("", w).pyReplace("ٱ", "ا") }
        let old = written(before).map { ($0.text, $0.done, bare($0.text)) }
        var k = 0
        return word.sub(after) { m in
            let key = bare(m.value)
            for j in k..<min(k + 4, old.count) where old[j].2 == key {
                k = j + 1
                let (value, done, _) = old[j]
                return done && (!shadda.contains(key) || value.pyContains("ّ")) ? value : m.value
            }
            return m.value
        }
    }
}
