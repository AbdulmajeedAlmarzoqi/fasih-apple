import Foundation
import FasihTextSupport

/// Modern-Standard-Arabic text normalisation for ClaritySynth: a port of
/// `third_party/claritysynth/ar_textnorm.py` as the Fasih NVDA add-on ships it.
///
/// Turns raw written text into fully *spoken* Arabic so the diacritizer and
/// neural voice receive words, not digits and glyphs:
///
///     "في 25/7/2026 ارتفعت الأسعار 15% إلى 1500$"
///     -> "في الخامس والعشرون من يوليو ألفين وستة وعشرين ارتفعت الأسعار
///         خمسة عشر بالمئة إلى ألف وخمسمئة دولار"
///
/// It is deliberately conservative: anything it is unsure about is left untouched for
/// the rest of the pipeline, and it fails soft (where the Python raises, the original
/// text is returned unchanged). The output is the Python's, code point for code point.
///
/// The normalizer is stateless: only precompiled regular expressions and constant tables,
/// shared by every thread. Nothing depends on the current date (two-digit years are read
/// 2000-2049 or 1950-1999 by a fixed rule).
public enum ArabicTextNormalizer {
    /// Feature switches (`DEFAULTS`). ClaritySynth maps these to NVDA settings; every one can
    /// be turned off independently so a user who dislikes, say, Hijri dates can keep the rest.
    /// Fasih's pipeline uses the defaults.
    public struct Options: Sendable, Hashable {
        /// 2026 -> ألفان وستة وعشرون
        public var numbers: Bool
        /// الـ21 -> الحادي والعشرون
        public var ordinals: Bool
        /// 25/7/2026 -> الخامس والعشرين من يوليو...
        public var dates: Bool
        /// also append the Hijri equivalent of a date
        public var hijri: Bool
        /// 14:30 -> الساعة الثانية والنصف (24h aware)
        public var times: Bool
        /// 1500$ / 20 ر.س -> ... دولار / ... ريال
        public var currency: Bool
        /// 15% -> خمسة عشر بالمئة
        public var percent: Bool
        /// long digit runs read digit-by-digit
        public var phone: Bool
        /// & @ + = ... spoken as Arabic words
        public var symbols: Bool
        /// د. -> دكتور ، ص -> صفحة (context aware)
        public var abbrev: Bool
        /// 3+2 -> ثلاثة زائد اثنان
        public var math: Bool
        /// القرن XXI -> الحادي والعشرون
        public var roman: Bool

        public init(numbers: Bool = true, ordinals: Bool = true, dates: Bool = true, hijri: Bool = false,
                    times: Bool = true, currency: Bool = true, percent: Bool = true, phone: Bool = true,
                    symbols: Bool = true, abbrev: Bool = true, math: Bool = true, roman: Bool = true) {
            self.numbers = numbers
            self.ordinals = ordinals
            self.dates = dates
            self.hijri = hijri
            self.times = times
            self.currency = currency
            self.percent = percent
            self.phone = phone
            self.symbols = symbols
            self.abbrev = abbrev
            self.math = math
            self.roman = roman
        }

        /// The defaults overridden by a Python-style `opts` mapping: keys that are not
        /// switches are ignored, as `normalize(text, opts)` does.
        public init(overrides: [String: Bool]) {
            self.init()
            for (k, v) in overrides {
                switch k {
                case "numbers": numbers = v
                case "ordinals": ordinals = v
                case "dates": dates = v
                case "hijri": hijri = v
                case "times": times = v
                case "currency": currency = v
                case "percent": percent = v
                case "phone": phone = v
                case "symbols": symbols = v
                case "abbrev": abbrev = v
                case "math": math = v
                case "roman": roman = v
                default: break
                }
            }
        }

        public static let defaults = Options()
    }

    // MARK: - public entry points

    /// `normalize(text, opts)`: expand numbers, dates, symbols, etc. in `text` to spoken MSA.
    ///
    /// Fails soft: where the Python raises, the original text is returned unchanged.
    public static func normalize(_ text: String, options: Options = .init()) -> String {
        if text.isEmpty || text.unicodeScalars.allSatisfy({ $0.pyIsSpace }) {
            return text
        }
        do {
            let t = try normalizeText(text, options)
            return t.isEmpty ? text : t
        } catch {
            return text
        }
    }

    /// `fold_digits(text)`: convenience for callers that only want the digit-fold.
    public static func foldDigits(_ text: String) -> String {
        text.isEmpty ? text : toAsciiDigits(text)
    }

    // MARK: - small helpers

    static let digitFold: [Unicode.Scalar: String?] = {
        var table: [Unicode.Scalar: String?] = [:]
        let ascii = Array("0123456789".unicodeScalars)
        for (a, d) in zip("٠١٢٣٤٥٦٧٨٩".unicodeScalars, ascii) { table[a] = String(d) }
        for (a, d) in zip("۰۱۲۳۴۵۶۷۸۹".unicodeScalars, ascii) { table[a] = String(d) }
        return table
    }()

    /// `_to_ascii_digits(s)`: fold Arabic-Indic / eastern digits to ASCII so one code path
    /// handles all three. Spoken output is Arabic regardless of the input glyphs.
    static func toAsciiDigits(_ s: String) -> String {
        // fast path: nothing to fold
        guard s.unicodeScalars.contains(where: { (0x0660...0x0669).contains($0.value) || (0x06F0...0x06F9).contains($0.value) }) else {
            return s
        }
        return s.pyTranslate(digitFold)
    }

    // MARK: - month names

    /// Gregorian month names as spoken across most of the Arab world (Levant/Gulf use
    /// these borrowed forms in everyday MSA).
    static let months = ["", "يناير", "فبراير", "مارس", "أبريل", "مايو", "يونيو",
                         "يوليو", "أغسطس", "سبتمبر", "أكتوبر", "نوفمبر", "ديسمبر"]

    static let hijriMonths = ["", "محرم", "صفر", "ربيع الأول", "ربيع الآخر",
                              "جمادى الأولى", "جمادى الآخرة", "رجب", "شعبان",
                              "رمضان", "شوال", "ذو القعدة", "ذو الحجة"]

    // MARK: - currency, symbol and abbreviation tables

    /// `_CURRENCY`, in the Python's insertion order.
    static let currencies: [(String, String)] = [
        ("$", "دولار"), ("USD", "دولار"), ("£", "جنيه"), ("GBP", "جنيه"),
        ("€", "يورو"), ("EUR", "يورو"), ("¥", "ين"),
        ("ر.س", "ريال"), ("ريال", "ريال"), ("SAR", "ريال"),
        ("د.إ", "درهم"), ("درهم", "درهم"), ("AED", "درهم"),
        ("ج.م", "جنيه مصري"), ("د.ك", "دينار كويتي"), ("د.ع", "دينار عراقي"),
        ("ل.ل", "ليرة لبنانية"), ("ل.س", "ليرة سورية"), ("د.أ", "دينار أردني"),
        ("ر.ق", "ريال قطري"), ("د.ب", "دينار بحريني"), ("ر.ع", "ريال عماني"),
    ]

    /// `_SYMBOLS`, in the Python's insertion order.
    static let symbols: [(String, String)] = [
        ("&", "و"), ("@", "آت"), ("#", "رقم"), ("%", "بالمئة"), ("‰", "بالألف"),
        ("+", "زائد"), ("=", "يساوي"), ("≠", "لا يساوي"), ("<", "أصغر من"),
        (">", "أكبر من"), ("≤", "أصغر أو يساوي"), ("≥", "أكبر أو يساوي"),
        ("±", "زائد أو ناقص"), ("×", "ضرب"), ("÷", "قسمة"), ("√", "جذر"),
        ("∞", "ما لا نهاية"), ("π", "باي"), ("°", "درجة"), ("µ", "ميكرو"),
        ("©", "حقوق النشر"), ("®", "علامة مسجلة"), ("™", "علامة تجارية"),
        ("§", "فقرة"), ("†", "خنجر"), ("•", "،"), ("◦", "،"), ("▪", "،"), ("★", "نجمة"), ("☆", "نجمة"),
        ("→", "يؤدي إلى"), ("←", "من"), ("↔", "ذهابا وإيابا"), ("⇒", "إذن"),
    ]

    /// Abbreviations that are safe to expand in MSA (`_ABBREV`, insertion order). These are
    /// expanded ONLY when they appear as a complete token (bounded by non-letters), and the
    /// dotted forms only when the dot is actually present — otherwise short forms would
    /// match the START of ordinary words (e.g. "مج" inside "مجلة", "مجلس", "مجموعة").
    /// Bare-letter forms that are common word prefixes are deliberately NOT listed, because
    /// they cannot be told apart from a normal word without a terminating dot.
    static let abbreviations: [(String, String)] = [
        ("أ.د", "أستاذ دكتور"), ("ص.ب", "صندوق بريد"),
        ("ق.م", "قبل الميلاد"), ("ب.م", "بعد الميلاد"), ("إلخ", "إلى آخره"),
        ("ا.هـ", "انتهى"),
        ("د.", "دكتور"), ("م.", "مهندس"), ("أ.", "أستاذ"),
        ("ت.", "توفي"), ("ولد.", "ولد"),
    ]

    static let roman: [String: Int] = [
        "XXI": 21, "XIX": 19, "XVIII": 18, "XVII": 17,
        "XVI": 16, "XIV": 14, "XIII": 13, "XII": 12,
        "XI": 11, "VIII": 8, "VII": 7, "VI": 6,
        "XX": 20, "XV": 15, "IX": 9, "IV": 4,
        "X": 10, "V": 5, "III": 3, "II": 2, "I": 1,
    ]

    /// `sorted(d.items(), key=len, reverse=True)` (or `key=-len`): a stable sort, so equal
    /// lengths keep their insertion order.
    static func longestFirst(_ items: [(String, String)]) -> [(String, String)] {
        items.enumerated().sorted { a, b in
            a.element.0.pyLen != b.element.0.pyLen ? a.element.0.pyLen > b.element.0.pyLen : a.offset < b.offset
        }.map(\.element)
    }

    // MARK: - normalize

    static let honorifics: [(String, String)] = [
        ("\u{FDFA}", " صلى الله عليه وسلم "), ("\u{FDFB}", " جل جلاله "), ("\u{FDFD}", " بسم الله الرحمن الرحيم "),
        ("(ص)", " صلى الله عليه وسلم "), ("(صلعم)", " صلى الله عليه وسلم "), ("(رض)", " رضي الله عنه "),
        ("(رضي)", " رضي الله عنه "), ("(ع)", " عليه السلام "), ("(عليه السلام)", " عليه السلام "),
        ("(رحمه الله)", " رحمه الله "), ("(تعالى)", " تعالى "),
    ]

    static let rxJoiners = pyre("[\u{FE0E}\u{FE0F}\u{200D}]")
    static let rxThousands = pyre(#"(?<![\d,])\d{1,3}(?:,\d{3})+(?![\d,]|\.\d)"#)
    static let rxNegative = pyre(#"(?:(?<=^)|(?<=[\s(:=]))[-−](?=\d)"#)
    static let rxPageRef = pyre(#"(?<![\u0600-\u06FF\w])(ص|ج|ع|ط)\.?\s*(\d{1,4})(?!\d)"#)
    static let pageWords: [String: String] = ["ص": "صفحة", "ج": "الجزء", "ع": "العدد", "ط": "الطبعة"]
    static let rxWawSpace = pyre(#"(?<![\u0621-\u064A])و\s+(?=\d)"#)
    static let rxUnderscore = pyre(#"(?<=[\u0621-\u064A\w])_(?=[\u0621-\u064A\w])"#)
    static let rxSpacedRange = pyre(#"(?<=\d) [-–] (?=\d)"#)
    static let rxVersionWord = pyre(#"((?:ال)?(?:إصدار|اصدار|نسخة|تحديث)\s+|[vV]\s?)(\d+)\.(\d+)(?![\d.])"#)
    static let rxListLetter = pyre(#"(?:(?<=^)|(?<=\n))\s*([أبجدهوزحطي])[).-]\s+"#)
    static let listLetters: [String: String] = [
        "أ": "أَلِفْ", "ب": "بَاءْ", "ج": "جِيمْ", "د": "دَالْ", "ه": "هَاءْ", "و": "وَاوْ", "ز": "زَايْ",
        "ح": "حَاءْ", "ط": "طَاءْ", "ي": "يَاءْ",
    ]
    struct UnitRule {
        let rx: PyRegex
        let template: String
        /// the literals one of which every match contains (to skip the pass without them)
        let literals: [String]
    }

    /// units after a number (the unit pattern, its word, and its literals)
    static let unitRules: [UnitRule] = [
        (#"كم\s*/\s*س(?:اعة)?"#, "كيلومتر في الساعة", ["كم"]), (#"كم"#, "كيلومتر", ["كم"]), (#"سم"#, "سنتيمتر", ["سم"]),
        (#"مم"#, "مليمتر", ["مم"]), (#"كغ|كجم"#, "كيلوغرام", ["كغ", "كجم"]), (#"غ|جم"#, "غرام", ["غ", "جم"]),
        (#"مل"#, "مليلتر", ["مل"]), (#"ل"#, "لتر", ["ل"]), (#"م²"#, "متر مربع", ["م²"]),
        (#"km/h"#, "كيلومتر في الساعة", ["km/h"]), (#"kg"#, "كيلوغرام", ["kg"]), (#"km"#, "كيلومتر", ["km"]),
        (#"cm"#, "سنتيمتر", ["cm"]), (#"GB|غيغا"#, "غيغابايت", ["GB", "غيغا"]), (#"MB|ميغا"#, "ميغابايت", ["MB", "ميغا"]),
        (#"KB"#, "كيلوبايت", ["KB"]), (#"TB"#, "تيرابايت", ["TB"]),
    ].map { (u, w, literals) in
        UnitRule(rx: pyre(#"(\d)\s*(?:"# + u + #")(?![\u0621-\u064Aa-zA-Z²/])"#), template: #"\1 "# + w, literals: literals)
    }
    static let rxRange = pyre(#"(?<=\d)[-–](?=\d)(?!\d{1,2}[-/]\d)"#)
    static let rxSpaces = pyre(#"\s{2,}"#)

    /// The body of `normalize` inside its `try`.
    ///
    /// Not in the Python: a pass is skipped when the text lacks a character that every
    /// match of its pattern contains (a digit, or a literal such as "%" or "$"). This
    /// changes nothing in the result, only avoids running ICU over the whole text about a
    /// hundred times when most patterns cannot match. No pass ever adds a digit, so a text
    /// without digits stays without them.
    static func normalizeText(_ text: String, _ o: Options) throws -> String {
        var t = toAsciiDigits(text)
        t = t.fastReplace("\u{066B}", ".").fastReplace("\u{066C}", ",")
        // honorifics written as one sign or as a bracketed letter
        for (a, b) in honorifics {
            t = t.fastReplace(a, b)
        }
        // emoji presentation selectors and joiners carry no sound
        if containsAny(t, "\u{FE0E}", "\u{FE0F}", "\u{200D}") {
            t = rxJoiners.sub("", t)
        }
        let digits = containsDigit(t)
        // 1,250,000 -> 1250000 (groups of exactly three digits only)
        if digits && t.fastContains(",") {
            t = rxThousands.sub(t) { m in m.value.fastReplace(",", "") }
        }
        // -5 at the start of a number (not a range like 3-5)
        if digits && containsAny(t, "-", "−") {
            t = rxNegative.sub("سالب ", t)
        }
        if digits {
            // ص 45 / ج 2 / ع 3 before a number
            t = rxPageRef.sub(t) { m in pageWords[m.group(1)!]! + " " + cardinal(m.group(2)!) }
            // "و 11" -> "و11": the waw belongs to the number
            t = rxWawSpace.sub("و", t)
        }
        // file names: تقرير_المبيعات_2025 -> words
        if t.fastContains("_") {
            t = rxUnderscore.sub(" ", t)
        }
        // "1 - 20" is a range too, unless the text is arithmetic
        if !t.fastContains("=") && digits && containsAny(t, " - ", " – ") {
            t = rxSpacedRange.sub(" إلى ", t)
        }
        // a version number after its word: الإصدار 2026.3 -> ألفان وستة وعشرون نقطة ثلاثة
        if digits && t.fastContains(".") {
            t = rxVersionWord.sub(t) { m in
                m.group(1)! + cardinal(m.group(2)!) + " نقطة " + cardinal(m.group(3)!)
            }
        }
        // list letters: "أ) صواب" -> "ألف، صواب"
        if containsAny(t, ")", ".", "-") {
            t = rxListLetter.sub(t) { m in listLetters[m.group(1)!]! + "، " }
        }
        // units after a number
        if digits {
            for rule in unitRules where rule.literals.contains(where: { t.fastContains($0) }) {
                t = rule.rx.sub(rule.template, t)
            }
        }
        // 3-5 is a range
        if digits && containsAny(t, "-", "–") {
            t = rxRange.sub(" إلى ", t)
        }
        // Order is important: dates/times/currency must run before the bare-number pass so
        // their digits are consumed with the right meaning.
        t = xAbbrev(t, o)
        if digits {
            t = xDates(t, o)
            t = xTimes(t, o)
            t = try xCurrency(t, o)
            t = xPercent(t, o)
            t = xMath(t, o)
        }
        t = xRoman(t, o)
        if digits {
            t = xOrdinals(t, o)
            t = xPhone(t, o)
            t = xNumbers(t, o)
        }
        t = xSymbols(t, o)
        return rxSpaces.sub(" ", t).fastStrip
    }

    // MARK: - individual transformers
    //
    // Each takes the working string and returns it. Order matters: dates/times/currency
    // must run before the bare-number pass so their digits are consumed with the right
    // meaning.

    /// 2 مايو 2024 / 15 كانون الثاني -> الثاني من مايو ألفين وأربعة وعشرين
    static let rxMonthNameDate: PyRegex = {
        var names = Set(months.dropFirst() + hijriMonths.dropFirst())
        names.formUnion([
            "أبريل", "ابريل", "إبريل", "اغسطس", "اكتوبر", "أيار", "حزيران", "تموز", "آب", "أيلول",
            "تشرين الأول", "تشرين الثاني", "كانون الأول", "كانون الثاني", "شباط", "آذار", "نيسان",
            "جانفي", "فيفري", "أفريل", "ماي", "جوان", "جويلية", "أوت",
        ])
        // Longest first. Python's order among names of the same length follows the set's
        // (randomised) iteration order; it cannot change a match, since two different
        // names of the same length never match at the same place.
        let sorted = names.sorted { a, b in a.pyLen != b.pyLen ? a.pyLen > b.pyLen : Array(a.unicodeScalars).lexicographicallyPrecedes(Array(b.unicodeScalars)) }
        let alternation = sorted.joined(separator: "|")
        return pyre(#"(?<!\d)(\d{1,2})\s+("# + alternation + #")(?![\u0621-\u064A])(?:\s+(\d{3,4})(?!\d))?"#)
    }()
    /// d/m/y or d-m-y with 1-2 digit day/month and 2-4 digit year
    static let rxNumericDate = pyre(#"\b(\d{1,2})[/\-](\d{1,2})[/\-](\d{2,4})\b"#)

    /// `_x_dates(t, opts)`
    static func xDates(_ t: String, _ o: Options) -> String {
        guard o.dates else { return t }
        guard containsDigit(t) else { return t }
        var t = rxMonthNameDate.sub(t) { m in
            let d = digitsInt(m.group(1)!)
            guard 1 <= d && d <= 31 else { return m.value }
            let year = m.group(3).map { " " + cardinal($0, gen: true) } ?? ""
            return "\(ordinalDef(d)) من \(m.group(2)!)\(year)"
        }
        guard containsAny(t, "/", "-") else { return t }
        t = rxNumericDate.sub(t) { m in
            let d = digitsInt(m.group(1)!)
            let mo = digitsInt(m.group(2)!)
            guard 1 <= d && d <= 31 && 1 <= mo && mo <= 12 else { return m.value }
            var y = digitsInt(m.group(3)!)
            if y < 100 {  // 25/7/26 -> 2026 heuristic
                y += y < 50 ? 2000 : 1900
            }
            var out = "\(ordinalDef(d)) من \(months[mo]) \(cardinal(y, gen: true))"
            if o.hijri, let h = UmmAlQura.hijri(year: y, month: mo, day: d) {
                out += " الموافق \(ordinalDefinite(h.day)) من \(hijriMonths[h.month]) \(cardinal(h.year)) هجري"
            }
            return out
        }
        return t
    }

    static let periodWords = #"(?:صباحا|صباحًا|صباحاً|مساء|مساءً|مساءا|ظهرا|ظهرًا|ليلا|ليلًا|فجرا|فجرًا|عصرا|عصرًا|ص|م)(?![\u0621-\u064A])"#
    static let rxDuration3 = pyre(#"(?<![\d:])(\d{1,2}):(\d{2}):(\d{2})(?![\d:])"#)
    static let rxDurationZero = pyre(#"(?<![\d:])0:(\d{2})(?![\d:])"#)
    static let rxDurationAfterWord = pyre(#"((?:فيديو|مقطع|صوتية|صوتي|المدة|مدة|الطول|طول|أغنية|حلقة|بودكاست)[^\d\n]{0,12}?)(?<![\d:])(\d{1,2}):(\d{2})(?![\d:])"#)
    static let rxHourWord = pyre(#"(?:ال)?ساعة\s+(?=\d{1,2}:\d{2})"#)
    static let rxClock = pyre(#"(?<![\d:])(\d{1,2}):(\d{2})(?![\d:])(\s*"# + periodWords + #")?"#)

    /// durations: 1:02:03, 0:45, and m:ss after a word for a recording
    static func duration(_ h: Int, _ mi: Int, _ se: Int) -> String {
        var parts: [String] = []
        for (n, one, two, few, many) in [(h, "ساعة", "ساعتان", "ساعات", "ساعة"), (mi, "دقيقة", "دقيقتان", "دقائق", "دقيقة"),
                                         (se, "ثانية", "ثانيتان", "ثوان", "ثانية")] {
            if n == 1 {
                parts.append(one)
            } else if n == 2 {
                parts.append(two)
            } else if n != 0 {
                parts.append("\(cardinal(n, fem: true)) \(3 <= n && n <= 10 ? few : many)")
            }
        }
        let joined = parts.joined(separator: " و")
        return joined.isEmpty ? "صفر ثانية" : joined
    }

    /// `_x_times(t, opts)`
    static func xTimes(_ t: String, _ o: Options) -> String {
        guard o.times else { return t }
        // every pattern here has a colon
        guard t.fastContains(":") && containsDigit(t) else { return t }
        var t = rxDuration3.sub(t) { m in
            duration(digitsInt(m.group(1)!), digitsInt(m.group(2)!), digitsInt(m.group(3)!))
        }
        t = rxDurationZero.sub(t) { m in duration(0, 0, digitsInt(m.group(1)!)) }
        t = rxDurationAfterWord.sub(t) { m in
            m.group(1)! + duration(0, digitsInt(m.group(2)!), digitsInt(m.group(3)!))
        }
        t = rxHourWord.sub("", t)
        return rxClock.sub(t) { m in
            let h = digitsInt(m.group(1)!)
            let mi = digitsInt(m.group(2)!)
            guard 0 <= h && h <= 23 && 0 <= mi && mi <= 59 else { return m.value }
            let hh: Int
            var period: String
            if h == 0 {
                (hh, period) = (12, "منتصف الليل")
            } else if h < 12 {
                (hh, period) = (h, "صباحا")
            } else if h == 12 {
                (hh, period) = (12, "ظهرا")
            } else {
                (hh, period) = (h - 12, "مساء")
            }
            if let given = m.group(3), !given.isEmpty {
                let g = given.pyStrip
                period = g == "ص" ? "صباحا" : (g == "م" ? "مساء" : g)
            }
            var base = "الساعة \(ordinalDef(hh, fem: true))"
            if mi == 15 {
                base += " والربع"
            } else if mi == 30 {
                base += " والنصف"
            } else if mi == 45 {
                base += " إلا ربعا"
            } else if mi == 1 {
                base += " ودقيقة"
            } else if mi == 2 {
                base += " ودقيقتان"
            } else if mi != 0 {
                base += " و\(cardinal(mi, fem: true)) \(3 <= mi && mi <= 10 ? "دقائق" : "دقيقة")"
            }
            return base + " " + period
        }
    }

    /// Not in the Python: prefixed to the patterns that start with `\d+`
    /// (`(\d+(?:\.\d+)?)\s*<currency>`, the same before `%` and `‰`, and `\d+\.\d+`) to keep
    /// them linear. It changes no match: a match that starts inside a run of digits also
    /// exists from the start of that run, which the scan reaches first, and none of these
    /// matches stops inside a run of digits, so the next search never starts inside one.
    /// Without it ICU retries `\d+` from every digit of a run, and a long run of digits
    /// costs quadratic time (Python's `re` does the same: 5 seconds for 4,400 digits).
    static let noDigitBefore = #"(?<!\d)"#

    /// Not in the Python either, for the same reason: `[\u0621-\u064A]+` that opens an
    /// optional group (the word before a number) only from the start of a word. A match
    /// that takes the word from one of its middle letters also exists from its first letter,
    /// which the scan reaches first, and these matches end on a digit, so the next search
    /// never starts inside a word. Without it every letter of a long word retries the rest
    /// of the word (quadratic in the length of a run of letters, as in Python).
    static let noLetterBefore = #"(?<![\u0621-\u064A])"#

    struct CurrencyRule {
        let symbol: String
        let unit: String
        /// amount then symbol
        let amountFirst: PyRegex
        /// symbol then amount (mostly $, £, €)
        let symbolFirst: PyRegex?
    }

    /// symbol-suffixed or symbol-prefixed amounts: 1500$  $1500  20 ر.س
    static let currencyRules: [CurrencyRule] = longestFirst(currencies).map { sym, unit in
        let esym = pyEscape(sym)
        return CurrencyRule(
            symbol: sym,
            unit: unit,
            amountFirst: pyre(noDigitBefore + #"(\d+(?:\.\d+)?)\s*"# + esym),
            symbolFirst: ["$", "£", "€", "¥"].contains(sym) ? pyre(esym + #"\s*(\d+(?:\.\d+)?)"#) : nil)
    }

    /// `_x_currency(t, opts)`
    static func xCurrency(_ t: String, _ o: Options) throws -> String {
        guard o.currency else { return t }
        guard containsDigit(t) else { return t }
        var t = t
        for rule in currencyRules where t.fastContains(rule.symbol) {
            t = try pySubThrowing(rule.amountFirst, t) { m in
                try amountWords(m.group(1)!, rule.unit, gen: genAt(m.before))
            }
            if let rx = rule.symbolFirst {
                t = try pySubThrowing(rx, t) { m in
                    try amountWords(m.group(1)!, rule.unit, gen: genAt(m.before))
                }
            }
        }
        return t
    }

    /// `_amount_words(num, unit, gen)`
    static func amountWords(_ num: String, _ unit: String, gen: Bool = false) throws -> String {
        if num.fastContains(".") {
            let parts = num.pySplit(".", maxsplit: 1)
            let whole = parts[0]
            let frac = parts[1]
            let w = cardinal(whole, gen: gen)
            // read fractional part as sub-unit count (piastres/fils/cents feel)
            if !frac.isEmpty, try pyIntIsNonZero(frac) {
                let padded = frac.pyLen < 2 ? frac + String(repeating: "0", count: 2 - frac.pyLen) : frac
                return "\(w) \(unit) و\(cardinal(padded.py(nil, 2)))"
            }
            return "\(w) \(unit)"
        }
        return "\(cardinal(num, gen: gen)) \(unit)"
    }

    static let rxPercent = pyre(noDigitBefore + #"(\d+(?:\.\d+)?)\s*%"#)
    static let rxPermille = pyre(noDigitBefore + #"(\d+(?:\.\d+)?)\s*‰"#)

    /// `_x_percent(t, opts)`
    static func xPercent(_ t: String, _ o: Options) -> String {
        guard o.percent else { return t }
        var t = t
        if t.fastContains("%") {
            t = rxPercent.sub(t) { m in cardinalDec(m.group(1)!) + " بالمئة" }
        }
        if t.fastContains("‰") {
            t = rxPermille.sub(t) { m in cardinalDec(m.group(1)!) + " بالألف" }
        }
        return t
    }

    /// `_cardinal_dec(num)`
    static func cardinalDec(_ num: String) -> String {
        if num.fastContains(".") {
            let parts = num.pySplit(".", maxsplit: 1)
            return "\(cardinal(parts[0])) فاصلة \(spellDigits(parts[1]))"
        }
        return cardinal(num)
    }

    static let rxPlus = pyre(#"(?<=\d)\s*\+\s*(?=\d)"#)
    static let rxMinus = pyre(#"(?<=\d)\s*[-−]\s*(?=\d)"#)
    static let rxTimesSign = pyre(#"(?<=\d)\s*[×x]\s*(?=\d)"#)
    static let rxDivide = pyre(#"(?<=\d)\s*÷\s*(?=\d)"#)
    static let rxSimpleFraction = pyre(#"(?<![\d/])(\d)/(\d{1,2})(?![\d/])"#)
    static let rxSlash = pyre(#"(?<=\d)\s*/\s*(?=\d)"#)
    static let rxEquals = pyre(#"(?<=\d)\s*=\s*"#)

    /// The `fr` table of `_x_math` and `_x_numbers`.
    static func simpleFraction(_ a: Int, _ b: Int) -> String? {
        switch (a, b) {
        case (1, 2): return "نصف"
        case (1, 3): return "ثلث"
        case (2, 3): return "ثلثان"
        case (1, 4): return "ربع"
        case (3, 4): return "ثلاثة أرباع"
        case (1, 5): return "خمس"
        case (1, 8): return "ثمن"
        case (1, 10): return "عشر"
        default: return nil
        }
    }

    static func replaceSimpleFractions(_ t: String) -> String {
        rxSimpleFraction.sub(t) { m in
            simpleFraction(digitsInt(m.group(1)!), digitsInt(m.group(2)!)) ?? m.value
        }
    }

    /// `_x_math(t, opts)`
    static func xMath(_ t: String, _ o: Options) -> String {
        guard o.math else { return t }
        guard containsDigit(t) else { return t }
        var t = t
        // only between digits, so we never touch a hyphen inside words
        if t.fastContains("+") {
            t = rxPlus.sub(" زائد ", t)
        }
        if containsAny(t, "-", "−") {
            t = rxMinus.sub(" ناقص ", t)
        }
        if containsAny(t, "×", "x") {
            t = rxTimesSign.sub(" ضرب ", t)
        }
        if t.fastContains("÷") {
            t = rxDivide.sub(" قسمة ", t)
        }
        if t.fastContains("/") {
            t = replaceSimpleFractions(t)
            t = rxSlash.sub(" على ", t)
        }
        if t.fastContains("=") {
            t = rxEquals.sub(" يساوي ", t)
        }
        return t
    }

    static let rxPhone = pyre(#"\+?\d[\d\s\-]{6,}\d"#)
    static let rxNonDigit = pyre(#"\D"#)

    /// `_x_phone(t, opts)`: 7+ digit runs (optionally +country) read digit by digit
    static func xPhone(_ t: String, _ o: Options) -> String {
        guard o.phone else { return t }
        guard containsDigit(t) else { return t }
        return rxPhone.sub(t) { m in
            let s = m.value
            let plus = s.pyStartsWith("+")
            let digits = rxNonDigit.sub("", s)
            let out = spellDigits(digits)
            return plus ? ("زائد " + out) : out
        }
    }

    /// Python: `([\u0621-\u064A]+\s+)?(?<![\u0621-\u064A])ال(?:ـ\s*)?(\d{1,3})(?!\d)`. The noun is
    /// only tried from the start of a word (`noLetterBefore`): the same matches, without
    /// retrying the rest of the word from each of its letters.
    static let rxOrdinal = pyre(#"("# + noLetterBefore + #"[\u0621-\u064A]+\s+)?(?<![\u0621-\u064A])ال(?:ـ\s*)?(\d{1,3})(?!\d)"#)

    /// `_x_ordinals(t, opts)`: الـ21 / الـ 21 / ال21 -> definite ordinal, feminine after a
    /// feminine noun
    static func xOrdinals(_ t: String, _ o: Options) -> String {
        guard o.ordinals else { return t }
        guard containsDigit(t) && t.fastContains("ال") else { return t }
        return rxOrdinal.sub(t) { m in
            let noun = m.group(1) ?? ""
            let fem = !noun.isEmpty && noun.pyRStrip.pyEndsWith("ة")
            return noun + ordinalDef(digitsInt(m.group(2)!), fem: fem)
        }
    }

    static let rxRoman = pyre(#"\b(?=[IVX]+\b)[IVX]{1,5}\b"#)

    /// `_x_roman(t, opts)`: only uppercase standalone tokens, to avoid hitting English words
    static func xRoman(_ t: String, _ o: Options) -> String {
        guard o.roman else { return t }
        guard containsAny(t, "I", "V", "X") else { return t }
        return rxRoman.sub(t) { m in
            let tok = m.value
            if let v = roman[tok] {
                return ordinal(v)
            }
            return tok
        }
    }

    static let rxVersionNumber = pyre(#"(?<![\d.])\d+(?:\.\d+){2,}(?![\d.])"#)
    static let rxDecimal = pyre(noDigitBefore + #"\d+\.\d+"#)
    /// Python: `((?:^|[\u0621-\u064A]+)\s*)?(?<!\d)(\d+)(?!\d)(?=(\s*[\u0621-\u064A\u064B-\u0652]*))`,
    /// with the word before tried only from its start (`noLetterBefore`).
    static let rxInteger = pyre(#"((?:^|"# + noLetterBefore + #"[\u0621-\u064A]+)\s*)?(?<!\d)(\d+)(?!\d)(?=(\s*[\u0621-\u064A\u064B-\u0652]*))"#)

    /// The last match of `[\u0621-\u064A]+` in `s` (`re.findall(...)[-1]`), nil if none.
    /// These small patterns run once per number on a few characters, so they are scanned
    /// by hand rather than through ICU.
    static func lastArabicRun(_ s: String) -> String? {
        let sc = s.unicodeScalars
        guard let last = sc.lastIndex(where: isArabicLetter) else { return nil }
        var start = last
        while start > sc.startIndex {
            let p = sc.index(before: start)
            guard isArabicLetter(sc[p]) else { break }
            start = p
        }
        return String(sc[start...last])
    }

    /// Group 1 of `re.match(r"\s*([\u0621-\u064A\u064B-\u0652]+)", s)`, nil if no match:
    /// the letters and harakat (U+0621..U+0652) right after any leading whitespace.
    static func leadingVowelledWord(_ s: String) -> String? {
        let sc = s.unicodeScalars
        guard let start = sc.firstIndex(where: { !$0.pyIsSpace }) else { return nil }
        let end = sc[start...].firstIndex(where: { !(0x0621...0x0652).contains($0.value) }) ?? sc.endIndex
        return start < end ? String(sc[start..<end]) : nil
    }

    /// `_x_numbers(t, opts)`
    static func xNumbers(_ t: String, _ o: Options) -> String {
        guard o.numbers else { return t }
        guard containsDigit(t) else { return t }
        var t = t
        let dot = t.fastContains(".")
        // versions and addresses: 2.5.1 -> اثنان نقطة خمسة نقطة واحد
        if dot {
            t = rxVersionNumber.sub(t) { m in
                m.value.pySplit(".").map { x in
                    !(x.pyLen > 1 && x.firstScalar == "0") ? cardinal(x) : spellDigits(x)
                }.joined(separator: " نقطة ")
            }
        }
        // simple fractions
        if t.fastContains("/") {
            t = replaceSimpleFractions(t)
        }
        if dot {
            t = rxDecimal.sub(t) { m in cardinalDec(m.value) }
        }
        // look at the word before (case) and the word after (gender)
        t = rxInteger.sub(t) { m in intRepl(m) }
        return t
    }

    /// `_int_repl(m)` of `_x_numbers`
    static func intRepl(_ m: PyMatch) -> String {
        let s = m.group(2)!
        let before = m.group(1) ?? ""
        let after = ""
        let follow = m.group(3) ?? ""
        // A number with a leading zero (06, 007) is a code, not a cardinal;
        // a long run (phone numbers, IDs) is read digit by digit.
        if (s.pyLen > 1 && s.firstScalar == "0") || s.pyLen >= 10 {
            return before + spellDigits(s) + after
        }
        // prev = re.findall("[\u0621-\u064A]+", before); gen = bool(prev) and prev[-1] in _GEN_BEFORE
        let prev = lastArabicRun(before)
        let gen = prev.map { genBefore.contains($0) } ?? false
        // noun = re.match(r"\s*([\u0621-\u064A\u064B-\u0652]+)", follow)
        let noun = leadingVowelledWord(follow)
        let n = digitsInt(s)
        // one and two follow their noun (كتاب واحد), so the next word says nothing
        let fem = noun != nil && pyMod(n, 100) != 1 && pyMod(n, 100) != 2 ? nounGender(noun!, n) : false
        return before + cardinal(s, fem: fem, gen: gen) + after
    }

    static let rxRaqmHash = pyre(#"(رقم\s*)#"#)

    /// `_x_symbols(t, opts)`
    static func xSymbols(_ t: String, _ o: Options) -> String {
        guard o.symbols else { return t }
        var t = t
        if t.fastContains("©") && t.fastContains("حقوق") {
            t = t.fastReplace("©", " ")  // "جميع الحقوق محفوظة ©"
        }
        if t.fastContains("#") {
            t = rxRaqmHash.sub(#"\1"#, t)  // "رقم #4521"
        }
        for (sym, word) in symbols where t.fastContains(sym) {
            t = t.fastReplace(sym, " \(word) ")
        }
        return t
    }

    /// Anything that can be part of a word: letters, harakat, tatweel, digits,
    /// Persian/Urdu letters and presentation forms. An abbreviation must stand
    /// alone: whitespace, punctuation or the edge of the text on both sides.
    static let abbrevWord = #"[\u0610-\u061A\u0620-\u065F\u0660-\u0669\u0670-\u06D3\u06D5-\u06ED\u06FA-\u06FF\uFB50-\uFDFF\uFE70-\uFEFFA-Za-z0-9_]"#
    /// years: "632م" / "1990 م." / "1445هـ" -> ميلادي / هجري
    static let rxYearAD = pyre(#"(?<![\d:])(\d{3,4})\s*م(?=\.?(?:$|[\s.,،؛:!?؟)\]»]))"#)
    static let rxYearAH = pyre(#"(?<![\d:])(\d{3,4})\s*(?:هـ|ه)(?=\.?(?:$|[\s.,،؛:!?؟)\]»]))"#)
    static let abbrevRules: [(String, PyRegex, String)] = longestFirst(abbreviations).map { ab, full in
        let esc = pyEscape(ab)
        let pattern: String
        if ab.pyEndsWith(".") && ab.pyLen == 2 {
            // a one-letter title (د. م. أ. ت.) only before a following word,
            // never at the end of a sentence where it is just a word's last letter
            pattern = #"(?<!"# + abbrevWord + #")"# + esc + #"(?=\s*[\u0621-\u064A])"#
        } else {
            pattern = #"(?<!"# + abbrevWord + #")"# + esc + #"(?!"# + abbrevWord + #")"#
        }
        return (ab, pyre(pattern), full + " ")
    }
    /// Python: ` +(?=[.,،؛:!?؟])`; `(?<! )` keeps it linear on long runs of spaces (a match
    /// that starts inside a run of spaces also exists from its start, and a match always
    /// ends before a punctuation mark, so the next search never starts inside a run).
    static let rxSpaceBeforePunctuation = pyre(#"(?<! ) +(?=[.,،؛:!?؟])"#)

    /// `_x_abbrev(t, opts)`
    static func xAbbrev(_ t: String, _ o: Options) -> String {
        guard o.abbrev else { return t }
        var t = t
        if containsDigit(t) {
            if t.fastContains("م") {
                t = rxYearAD.sub(#"\1 ميلادي"#, t)
            }
            if t.fastContains("ه") {
                t = rxYearAH.sub(#"\1 هجري"#, t)
            }
        }
        for (ab, rx, template) in abbrevRules where t.fastContains(ab) {
            t = rx.sub(template, t)
        }
        return t.fastContains(" ") ? rxSpaceBeforePunctuation.sub("", t) : t
    }
}
