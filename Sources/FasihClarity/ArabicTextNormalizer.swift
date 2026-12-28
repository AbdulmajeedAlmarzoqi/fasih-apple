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
        /// Fasih 2.2: number and counted noun agree: 2 رسالة -> رسالتان, 3 رسائل -> ثلاث رسائل,
        /// منذ 2 ساعة -> منذ ساعتين
        public var counted: Bool
        /// Fasih 2.2: ﷺ (ص) (رض) (ع) -> صلى الله عليه وسلم, رضي الله عنه, عليه السلام
        public var honorifics: Bool

        public init(numbers: Bool = true, ordinals: Bool = true, dates: Bool = true, hijri: Bool = false,
                    times: Bool = true, currency: Bool = true, percent: Bool = true, phone: Bool = true,
                    symbols: Bool = true, abbrev: Bool = true, math: Bool = true, roman: Bool = true,
                    counted: Bool = true, honorifics: Bool = true) {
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
            self.counted = counted
            self.honorifics = honorifics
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
                case "counted": counted = v
                case "honorifics": honorifics = v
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
        // 2.23: the currency written as a word, so 2.50 دولار is two dollars and fifty cents, as 2.50 ريال already was
        ("دولار", "دولار"), ("يورو", "يورو"), ("جنيه", "جنيه"),
    ]

    /// `_SYMBOLS`, in the Python's insertion order.
    static let symbols: [(String, String)] = [
        ("&", "و"), ("@", "آت"), ("#", "رقم"), ("%", "بالمئة"), ("\u{066A}", "بالمئة"), ("‰", "بالألف"),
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
    static let abbreviationEdge = #"(?<![\u0621-\u0652\u0670-\u06D3A-Za-z0-9_.])"#
    static let earlyAbbreviations: [(String, PyRegex, String)] = [
        ("ج", pyre(abbreviationEdge + #"ج\.\s?م\.\s?ع(?![\u0621-\u0652])(?:\.(?=\s*[\u0621-\u064A(]))?"#), "جمهورية مصر العربية"),
        ("ص", pyre(abbreviationEdge + #"ص\.?\s?ب\.?(?=\s*:?\s*\d)"#), "صُنْدُوق بَرِيد"),
        ("أ", pyre(abbreviationEdge + #"أ\.\s?([شف])\.\s?([أب])\.?(?=\s|$|[،؛:!?؟)])"#), #"أ.\1.\2"#),
        ("ق", pyre(#"(?<=\d)(\s*)ق\.\s+م(?![\u0621-\u0652])"#), #"\1ق.م"#),
        ("س", pyre(abbreviationEdge + #"س\.\s?ت\.?(?=\s*:?\s*\d)"#), "سجل تجاري"),
    ]
    static let abbreviations: [(String, String)] = [
        ("أ.د.", "أستاذ دكتور"), ("أ.د", "أستاذ دكتور"), ("ص.ب", "صُنْدُوق بَرِيد"),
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

    /// 2.23: a run of 16 digits or more (a hash, a code, a log line) is no number anyone reads: it is spelled digit by
    /// digit before the other rules, which would otherwise spend time on it that grows with its square
    static let rxLongDigitRun = pyre(#"\d{16,}"#)
    static let rxJoiners = pyre("[\u{FE0E}\u{FE0F}\u{200D}]")
    /// 2.23: also before a decimal part (1,500.75): the commas were read out
    static let rxThousands = pyre(#"(?<![\d,.])\d{1,3}(?:,\d{3})+(?![\d,])"#)
    static let rxDottedThousands = pyre(#"(?<![\d.])\d{1,3}(?:\.\d{3}){2,}(?![\d.])"#)
    static let rxDottedThousandsBeforeCurrency = pyre(#"(?<![\d.])(\d{1,3})\.(\d{3})(?=\s*(?:ل\.ل|ليرة|ل\.س|دينار|ريال|درهم|جنيه|\$|€))"#)
    /// 7255e18: a decimal comma before a scale word (1,5 مليون, 2,75 مليار): one number, not two
    static let rxDecimalComma = pyre(#"(?<![\d,.])(\d{1,3}),(\d{1,2})(?=\s*(?:مليون|ملايين|مليار|مليارات|ألف|آلاف|بالمئة|بالمائة|%))"#)
    /// 7255e18: an ISO time stamp (2026-12-19T10:30): the date, then the time after الساعة (the T went to the English voice)
    static let rxIsoTimestamp = pyre(#"(?<![\d./-])(\d{4})-(\d{1,2})-(\d{1,2})T(?=\d{1,2}:\d{2})"#)
    static let rxIsoDate = pyre(#"(?<![\d./-])(\d{4})-(\d{1,2})-(\d{1,2})(?![\d/-]|\.\d)"#)
    static let rxDashedDate = pyre(#"(?<![\d./-])(\d{1,2})-(\d{1,2})-(\d{4})(?![\d/-]|\.\d)"#)
    static let rxDottedDate = pyre(#"(?<![\d./])(\d{1,2})\.(\d{1,2})\.(\d{4})(?!\d|\.\d)"#)
    /// Python: `((?:رمز|...|code)\s*:?\s*)(\d[\d\s-]{2,}\d)`. Not in the Python: `\s*:?\s*` is an
    /// atomic group, which changes no match (a match needs a digit right after the spaces
    /// and the colon, and giving any of them back puts a space or the colon where that digit
    /// must be) but keeps a keyword followed by a long run of spaces linear (Python's `re`
    /// retries the two `\s*` against each other: quadratic in the length of the run).
    static let rxCode = pyre(#"((?:رمز|الرمز|كود|الكود|رقم الهاتف|رقم الجوال|رقم الموبايل|الهاتف|هاتف|جوال|موبايل|رقم الحساب|رمز التحقق|"#
                             + #"كلمة المرور|الرقم السري|PIN|OTP|code)(?>\s*:?\s*))(\d[\d\s-]{2,}\d)"#)
    /// literals one of which every match of `rxCode` contains (to skip the pass without them)
    static let codeLiterals = ["رمز", "كود", "هاتف", "جوال", "موبايل", "رقم الحساب", "كلمة المرور", "الرقم السري", "PIN", "OTP", "code"]
    static let rxHyphenPhone = pyre(#"(?<![\d-])(\d{2,3})-(\d{6,7})(?![\d-])"#)
    static let rxCelsius = pyre(#"(\d)\s*°\s*(?:م|C|س)(?![\u0621-\u064Aa-zA-Z])"#)
    static let rxFahrenheit = pyre(#"(\d)\s*°\s*F(?![a-zA-Z])"#)
    /// A fraction, its word, and the fraction after a number (3½ is ثلاثة ونصف, not "three half": Fasih 2.1.1).
    static let vulgarFractions: [(fraction: String, word: String, afterDigit: PyRegex)] = [
        ("½", "نصف"), ("¼", "ربع"), ("¾", "ثلاثة أرباع"), ("⅓", "ثلث"), ("⅔", "ثلثان"),
    ].map { ($0.0, $0.1, pyre(#"([\d\u0660-\u0669])\s*"# + $0.0)) }
    static let rxNegative = pyre(#"(?:(?<=^)|(?<=[\s(:=]))[-−](?=\d)"#)
    static let rxPageRef = pyre(#"(?<![\u0600-\u06FF\w])(ص|ج|ع|ط)\.?\s*(\d{1,4})(?!\d)"#)
    static let pageWords: [String: String] = ["ص": "صفحة", "ج": "الجزء", "ع": "العدد", "ط": "الطبعة"]
    static let rxWawSpace = pyre(#"(?<![\u0621-\u064A])و\s+(?=\d)"#)
    static let rxUnderscore = pyre(#"(?<=[\u0621-\u064A\w])_(?=[\u0621-\u064A\w])"#)
    /// 2.23: a phone number with a country code (+1) or an area code in brackets ((555)), read digit by digit before the
    /// range rules see its dashes (+1 (555) 123-4567 was read as a range "...إلى أربعة آلاف..."). 46b2691: an area code
    /// in brackets without a country code has 2 to 4 digits, so a numbered item before a year range, (3) 2020-2021, is not one.
    static let rxDialledNumber = pyre(#"(?<![\w+])(?:\+\d{1,3}[\s\-.]*(?:\(\d{1,4}\)[\s\-.]*)?|\(\d{2,4}\)[\s\-.]*)\d[\d\s\-.]{4,}\d(?!\d)"#)
    static let rxSpacedRange = pyre(#"(?<=\d) [-–] (?=\d)"#)
    static let rxVersionWord = pyre(#"((?:ال)?(?:إصدار|اصدار|نسخة|تحديث)\s+|[vV]\s?)(\d+)\.(\d+)(?![\d.])"#)
    /// 21039dd: a د. right after a line that starts with ج. is the list's fourth item, not a doctor
    static let rxFourthItem = pyre(#"((?:^|\n)[ \t]*ج[.)-][^\n]*\n[ \t]*)د\.(?=\s)"#)
    /// 7255e18: not د. and م. at a line's start: those are the titles دكتور and مهندس, «د. علي حسن», far more often than a
    /// list's fourth or thirteenth item
    static let rxListLetter = pyre(#"(?:(?<=^)|(?<=\n))\s*(?:([أبجدهوزحطي])[)-]|([أبجهوزحطي])\.)\s+"#)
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
        (#"كم\s*/\s*س(?:اعة)?"#, "كيلومتر في الساعة", ["كم"]), (#"كم|كلم"#, "كيلومتر", ["كم", "كلم"]), (#"سم"#, "سنتيمتر", ["سم"]),
        (#"مم"#, "مليمتر", ["مم"]), (#"كغ|كجم"#, "كيلوغرام", ["كغ", "كجم"]), (#"غ|جم"#, "غرام", ["غ", "جم"]),
        (#"مل"#, "مليلتر", ["مل"]), (#"ل(?!\.)"#, "لتر", ["ل"]), (#"م²"#, "متر مربع", ["م²"]),
        (#"km/h"#, "كيلومتر في الساعة", ["km/h"]), (#"kg"#, "كيلوغرام", ["kg"]), (#"km"#, "كيلومتر", ["km"]),
        (#"cm"#, "سنتيمتر", ["cm"]), (#"GB|غيغا|ج\.ب|جب"#, "غيغابايت", ["GB", "غيغا", "ج.ب", "جب"]),
        (#"MB|ميغا|م\.ب|مب"#, "ميغابايت", ["MB", "ميغا", "م.ب", "مب"]),
        (#"KB|ك\.ب|كب"#, "كيلوبايت", ["KB", "ك.ب", "كب"]), (#"TB"#, "تيرابايت", ["TB"]),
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
        // Before currencies: ج.م is an Egyptian pound, ج.م.ع is the republic.
        if o.abbrev {
            for (letter, rx, said) in earlyAbbreviations where t.fastContains(letter) {
                t = rx.sub(said, t)
            }
        }
        if containsDigit(t) {
            t = rxLongDigitRun.sub(t) { m in " " + spellDigits(m.value) + " " }
        }
        t = t.fastReplace("\u{066B}", ".").fastReplace("\u{066C}", ",")
        // honorifics written as one sign or as a bracketed letter (2.2: a reading switch)
        if o.honorifics {
            for (a, b) in honorifics {
                t = t.fastReplace(a, b)
            }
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
        if digits && t.fastContains(".") {
            // 2.1: 1.500.000 (dots between groups of three, as in Lebanon) is a thousands separator, not a version
            t = rxDottedThousands.sub(t) { m in m.value.fastReplace(".", "") }
            t = rxDottedThousandsBeforeCurrency.sub(#"\1\2"#, t)
        }
        if digits && t.fastContains(",") {
            t = rxDecimalComma.sub(#"\1.\2"#, t)
        }
        // dates written year first (2026-12-05) or with dots (05.12.2026) are dates, not sums or versions
        if digits && t.fastContains("-") {
            if t.fastContains("T") {
                t = rxIsoTimestamp.sub(#"\3/\2/\1 الساعة "#, t)
            }
            t = rxIsoDate.sub(#"\3/\2/\1"#, t)
        }
        if digits && t.fastContains(".") {
            t = rxDottedDate.sub(#"\1/\2/\3"#, t)
        }
        // codes and phone numbers are read digit by digit: رمز التحقق 482913, 71-234567, 03 123 456
        // (2.2: only with the phone switch on)
        if o.phone && digits && codeLiterals.contains(where: { t.fastContains($0) }) {
            t = rxCode.sub(t) { m in m.group(1)! + spellDigits(rxNonDigit.sub("", m.group(2)!)) }
        }
        if o.phone && digits && t.fastContains("-") {
            t = rxHyphenPhone.sub(t) { m in spellDigits(m.group(1)! + m.group(2)!) }
        }
        // Try the date only after the phone rules, so رقم الهاتف 01-10-2030 stays a phone number.
        if digits && t.fastContains("-") {
            t = rxDashedDate.sub(t) { m in
                let d = digitsInt(m.group(1)!), mo = digitsInt(m.group(2)!), y = digitsInt(m.group(3)!)
                guard (1...12).contains(mo), d >= 1, d <= (y < 1700 ? 30 : daysInMonth(y, mo)) else { return m.value }
                return m.value.fastReplace("-", "/")
            }
        }
        // degrees and fractions
        if digits && t.fastContains("°") {
            t = rxCelsius.sub(#"\1 درجة مئوية"#, t)
            t = rxFahrenheit.sub(#"\1 درجة فهرنهايت"#, t)
        }
        for f in vulgarFractions where t.fastContains(f.fraction) {
            t = f.afterDigit.sub(#"\1 و"# + f.word + " ", t)
            t = t.fastReplace(f.fraction, " \(f.word) ")
        }
        // -5 at the start of a number (not a range like 3-5)
        if digits && containsAny(t, "-", "−") {
            t = rxNegative.sub("سالب ", t)
        }
        if digits {
            // ص 45 / ج 2 / ع 3 before a number (2.2: only with the abbreviations switch on)
            if o.abbrev {
                t = rxPageRef.sub(t) { m in pageWords[m.group(1)!]! + " " + cardinal(m.group(2)!) }
            }
            // "و 11" -> "و11": the waw belongs to the number
            t = rxWawSpace.sub("و", t)
        }
        // file names: تقرير_المبيعات_2025 -> words
        if t.fastContains("_") {
            t = rxUnderscore.sub(" ", t)
        }
        // 2.23: +1 (555) 123-4567, digit by digit (every match starts with + or a bracket)
        if o.phone && digits && containsAny(t, "+", "(") {
            t = rxDialledNumber.sub(t) { m in
                (m.value.pyStartsWith("+") ? " زائد " : " ") + spellDigits(rxNonDigit.sub("", m.value)) + " "
            }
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
            if t.fastContains("د.") { t = rxFourthItem.sub(#"\1د)"#, t) }
            t = rxListLetter.sub(t) { m in listLetters[(m.group(1) ?? m.group(2))!]! + "، " }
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
    /// 7255e18: year first with slashes (2026/12/19; with dashes it is turned round before this)
    static let rxYearFirstDate = pyre(#"\b(\d{4})[/\-](\d{1,2})[/\-](\d{1,2})\b"#)

    static let rxHijriDayFirst = pyre(#"(?<![\d/\-])(\d{1,2})[/\-](\d{1,2})[/\-](\d{3,4})\s*هجري"#)
    static let rxHijriYearFirst = pyre(#"(?<![\d/\-])(\d{3,4})[/\-](\d{1,2})[/\-](\d{1,2})\s*(?:هـ|هجري|ه(?![\u0621-\u064A]))"#)
    static let rxGenitiveDay = pyre(#"(?<![\u0621-\u064A])[وف]?(?:[بل]?(?:يوم|تاريخ|صباح|مساء|ليلة|فجر)|[وف](?:في|من|حتى|منذ|قبل|بعد|إلى))\s*$"#)

    /// _gen_day uses only the preceding word without its vowels. Scanning and
    /// normalizing the entire prefix at every date was quadratic for a long list.
    /// Keep one scalar array per substitution, created only when a date occurs.
    private static func replaceDates(_ rx: PyRegex, _ text: String, _ replace: (PyMatch, Bool) -> String) -> String {
        var sc: [Unicode.Scalar] = []
        func mark(_ c: Unicode.Scalar) -> Bool { (0x064B...0x0652).contains(c.value) || c.value == 0x0670 }
        return rx.sub(text) { m in
            if sc.isEmpty { sc = text.scalars }
            var end = m.start()
            while end > 0 && (sc[end - 1].pyIsSpace || mark(sc[end - 1])) { end -= 1 }
            var start = end
            while start > 0 && (isArabicLetter(sc[start - 1]) || mark(sc[start - 1])) { start -= 1 }
            let word = String(scalars: sc[start..<end].filter { !mark($0) })
            return replace(m, genBefore.contains(word) || rxGenitiveDay.fullmatch(word) != nil)
        }
    }

    /// `_x_dates(t, opts)`
    static func xDates(_ t: String, _ o: Options) -> String {
        guard o.dates else { return t }
        guard containsDigit(t) else { return t }
        var t = replaceDates(rxMonthNameDate, t) { m, gen in
            let d = digitsInt(m.group(1)!)
            guard 1 <= d && d <= 31 else { return m.value }
            let year = m.group(3).map { " " + cardinal($0, gen: true) } ?? ""
            return "\(ordinalDef(d, gen: gen)) من \(m.group(2)!)\(year)"
        }
        guard containsAny(t, "/", "-") else { return t }
        // A date that explicitly names the Hijri calendar already uses a Hijri month.
        // This is independent of the option to append a Gregorian date's Hijri equivalent.
        func hijri(_ m: PyMatch, gen: Bool, yearFirst: Bool) -> String {
            let d = digitsInt(m.group(yearFirst ? 3 : 1)!), mo = digitsInt(m.group(2)!)
            let y = digitsInt(m.group(yearFirst ? 1 : 3)!)
            guard (1...31).contains(d), (1...12).contains(mo) else { return m.value }
            let month = hijriMonths[mo].fastReplace("ذو ", "ذي ")
            return "\(ordinalDef(d, gen: gen)) من \(month) \(cardinal(y, gen: true)) هجري"
        }
        t = replaceDates(rxHijriDayFirst, t) { hijri($0, gen: $1, yearFirst: false) }
        t = replaceDates(rxHijriYearFirst, t) { hijri($0, gen: $1, yearFirst: true) }
        func said(_ m: PyMatch, gen: Bool, yearFirst: Bool) -> String {
            var d = digitsInt(m.group(yearFirst ? 3 : 1)!)
            var mo = digitsInt(m.group(2)!)
            if !(1 <= d && d <= 31 && 1 <= mo && mo <= 12) {
                // 7255e18: the American order (12/19/2026): a "month" over 12 with a day of 12 or less is the other way round
                guard !yearFirst && 1 <= d && d <= 12 && 13 <= mo && mo <= 31 else { return m.value }
                (d, mo) = (mo, d)
            }
            var y = digitsInt(m.group(yearFirst ? 1 : 3)!)
            if y < 100 {  // 25/7/26 -> 2026 heuristic
                y += y < 50 ? 2000 : 1900
            }
            if d > daysInMonth(y, mo) {
                return m.value  // 2.2: 31/02/2026 is not a date
            }
            var out = "\(ordinalDef(d, gen: gen)) من \(months[mo]) \(cardinal(y, gen: true))"
            if o.hijri, let h = UmmAlQura.hijri(year: y, month: mo, day: d) {
                out += " الموافق \(ordinalDefinite(h.day)) من \(hijriMonths[h.month]) \(cardinal(h.year)) هجري"
            }
            return out
        }
        t = replaceDates(rxYearFirstDate, t) { said($0, gen: $1, yearFirst: true) }
        t = replaceDates(rxNumericDate, t) { said($0, gen: $1, yearFirst: false) }
        return t
    }

    /// `calendar.monthrange(y, mo)[1]`: the days of a month of the proleptic Gregorian calendar.
    public static func daysInMonth(_ y: Int, _ mo: Int) -> Int {
        let leap = y % 4 == 0 && (y % 100 != 0 || y % 400 == 0)
        return [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][mo - 1]
    }

    /// 7255e18: AM and PM too (3:30 PM was read "صباحا PM", the English left as it was). As in the Python, the two are an
    /// alternation with no group around it, so in `rxBareHour` the second goes without its space.
    static let periodWords = #"(?:صباحا|صباحًا|صباحاً|مساء|مساءً|مساءا|ظهرا|ظهرًا|ليلا|ليلًا|فجرا|فجرًا|عصرا|عصرًا|ص|م)(?![\u0621-\u064A])"#
        + #"|(?:[AaPp]\.?[Mm]\.?)(?![A-Za-z])"#
    static let rxAmPm = pyre(#"[AaPp]\.?[Mm]\.?"#)
    /// a time, as a clock shows it or as a duration: 14:30, 1:02:03, 10:30 م
    static let rxClockOrDuration = pyre(#"(?<![\d:])(\d{1,2}):(\d{2})(?::(\d{2}))?(?![\d:])(?:\s*("# + periodWords + #"))?"#)
    /// an hour alone after الساعة
    static let rxBareHour = pyre(#"(?<=الساعة\s)(\d{1,2})(?![\d:.,٫])(\s*"# + periodWords + #")?"#)
    /// `dur_words`: the words for a recording, a call or a video
    static let durWordList = ["فيديو", "الفيديو", "مقطع", "المقطع", "صوتية", "صوتي", "المدة", "مدة", "الطول", "طول", "أغنية",
                              "الأغنية", "حلقة", "الحلقة", "بودكاست", "تسجيل", "التسجيل", "مكالمة", "المكالمة", "التشغيل"]
    static let durWords = "(?:" + durWordList.joined(separator: "|") + ")"
    /// `dur_words` by their first code point, each list in the pattern's order
    static let durWordsByFirst: [Unicode.Scalar: [[Unicode.Scalar]]] = Dictionary(
        grouping: durWordList.map { Array($0.unicodeScalars) }, by: { $0[0] })
    /// The longest of `dur_words` (المكالمة), in code points.
    static let durWordMaxLength = durWordList.map(\.unicodeScalars.count).max()!
    static let rxDurWords = pyre(durWords)
    static let rxLengthWord = pyre(#"(?:ال)?(?:مدة|طول)$"#)
    static let rxTwoLetters = pyre(#"[\u0621-\u064A]{2,}"#)

    /// `hour_name(hh)` of `_x_times`. 2.1: one o'clock is الساعة الواحدة, not الأولى (the ordinal
    /// is for the first hour of a period)
    static func hourName(_ hh: Int) -> String {
        hh == 1 ? "الواحدة" : ordinalDef(hh, fem: true)
    }

    /// `day_part(h)` of `_x_times`: the hour on a 12-hour clock and the part of the day.
    static func dayPart(_ h: Int) -> (Int, String) {
        if h == 0 {
            return (12, "ليلا")
        }
        if h < 12 {
            return (h, "صباحا")
        }
        if h == 12 {
            return (12, "ظهرا")
        }
        return (h - 12, "مساء")
    }

    /// The `to` table of `_x_times`: 2.1: twenty to and a quarter to are counted from the next
    /// hour: 12:45 is الواحدة إلا ربعا
    static func minutesTo(_ mi: Int) -> String? {
        switch mi {
        case 40: return "إلا ثلثا"
        case 45: return "إلا ربعا"
        case 50: return "إلا عشر دقائق"
        case 55: return "إلا خمس دقائق"
        default: return nil
        }
    }

    /// `dur(h, mi, se)` of `_x_times`. Durations: what a phone shows for a recording, a call or a
    /// video (0:05, 1:23, 00:01:23, 3:21 / 4:05)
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

    /// `written(given, h, period)` of `_x_times` (2.23): the part of the day written after the time, unless the 24-hour
    /// value says otherwise (15:30 ص is in the afternoon, الساعة 0 ص at midnight).
    static func written(_ given: String, _ h: Int, _ period: String) -> String {
        var g = given.pyStrip
        if rxAmPm.fullmatch(g) != nil {
            g = g.pyStartsWith("A") || g.pyStartsWith("a") ? "صباحا" : "مساء"
            if h >= 13 || h == 0 { return period }
            if h == 12 { return g == "مساء" ? "ظهرا" : "ليلا" }
        }
        g = g == "ص" ? "صباحا" : (g == "م" ? "مساء" : g)
        if (h >= 13 || h == 0) && (g.pyStartsWith("ص") || g.pyStartsWith("فجر")) {
            return period
        }
        return g
    }

    /// `_x_times(t, opts)`
    static func xTimes(_ t: String, _ o: Options) -> String {
        guard o.times else { return t }
        guard containsDigit(t) else { return t }
        var t = t
        // every match of the first pattern has a colon
        if t.fastContains(":") {
            // `last`: where the time before ended, and whether it was read as a duration
            var last = (end: -1, dur: false)
            // the code points of `m.string` (the text the matches are made on), made at the first match
            var sc: [Unicode.Scalar] = []
            t = rxClockOrDuration.sub(t) { m in
                if sc.isEmpty {
                    sc = Array(m.string.unicodeScalars)
                }
                return timesOne(m, sc, &last)
            }
        }
        // an hour alone after الساعة: الساعة 1 م is الساعة الواحدة مساء, الساعة 3 is الساعة الثالثة
        if t.fastContains("الساعة") && containsDigit(t) {
            t = rxBareHour.sub(t) { m in timesBare(m) }
        }
        return t
    }

    /// `one(m)` of `_x_times`: a time read as a clock time or as a duration. `sc` holds the
    /// code points of `m.string`; `last` is the Python's `last` dict, shared by the matches of
    /// one substitution.
    static func timesOne(_ m: PyMatch, _ sc: [Unicode.Scalar], _ last: inout (end: Int, dur: Bool)) -> String {
        let hours = m.group(1)!
        let h = digitsInt(hours)
        let mi = digitsInt(m.group(2)!)
        let se = m.group(3)
        let given = m.group(4)
        let start = m.start()
        let end = m.end()
        // 1. a clock time: ص/م (or صباحا, مساء...) right after it, or الساعة right before it
        let clock = !(given ?? "").isEmpty || clockWordBefore(sc, start)
        if !clock {
            // 2. a duration: hours:minutes:seconds, a lone 0:ss, the time after a word for a recording (in the same
            //    clause), or the second of two times joined by / or من after a duration (3:21 / 4:05)
            let joined = last.dur && isWordBetween(sc, last.end, start, joinWordScalars)
            // the start or the end of a range (من 10:00 إلى 11:30, 9:00 - 9:45) is a clock time
            let range = rangeAfter(sc, end)
                || (!last.dur && last.end >= 0 && isWordBetween(sc, last.end, start, rangeWordScalars))
            // (the Python searches ctx before testing range_; nothing depends on the order)
            if !range {
                let ctx = durContext(sc, start)
                if se != nil || hours == "0" || joined || ctx != nil {
                    last = (end, true)
                    if let se {
                        return duration(h, mi, digitsInt(se))
                    }
                    // مدة الرحلة 2:30 is two hours and a half; المدة 2:30 (a recording's) two minutes and a half
                    // (ctx.group(0)[:len(ctx.group(0)) - len(ctx.group(1))] is the word)
                    if let ctx, rxLengthWord.match(ctx.word) != nil, rxTwoLetters.search(ctx.rest) != nil,
                       rxDurWords.search(ctx.rest) == nil, h <= 23 {
                        return duration(h, mi, 0)
                    }
                    return duration(0, h, mi)
                }
            }
        }
        last = (end, false)
        guard 0 <= h && h <= 23 && 0 <= mi && mi <= 59 && (se == nil || digitsInt(se!) <= 59) else {
            return m.value
        }
        var out = replClock(h, mi, given, sc, start)
        if let se, digitsInt(se) != 0 {
            // 12:00:05 ص: the seconds before the part of the day
            let s = digitsInt(se)
            let sec = "و\(cardinal(s, fem: true)) \(3 <= s && s <= 10 ? "ثوان" : "ثانية")"
            let (words, period) = rpartitionSpace(out)
            if dayParts.contains(period) || dayPartStarts.contains(where: { period.pyStartsWith($0) }) {
                out = "\(words) \(sec) \(period)"
            } else {
                // 2.23: no part of the day: the seconds simply come last
                out = "\(out) \(sec)"
            }
        }
        // (given never ends with a space: the pattern's period words have none)
        let spaceAfter = given?.unicodeScalars.last?.pyIsSpace ?? false
        return out + (spaceAfter ? " " : "")
    }

    /// `repl_clock(h, mi, given, before)` of `_x_times`, `before` being `m.string[:start]`
    /// (`sc` holds the code points of `m.string`).
    static func replClock(_ h: Int, _ mi: Int, _ given: String?, _ sc: [Unicode.Scalar], _ start: Int) -> String {
        let to = minutesTo(mi)
        let part = dayPart(to != nil ? (h + 1) % 24 : h)
        let hh = part.0
        var period = part.1
        if let given, !given.isEmpty {
            period = written(given, h, period)
            if to != nil && h % 12 == 11 {  // 11:45 م is a quarter to midnight; 11:45 ص a quarter to noon
                period = period == "مساء" ? "ليلا" : "ظهرا"
            }
        }
        // «الساعة الآن 1:00»: the word is already there, it is not said twice
        let said = hourWordSaid(sc, start)
        var base = (said ? "" : "الساعة ") + hourName(hh)
        if let to {
            base += " " + to
        } else if mi == 15 {
            base += " والربع"
        } else if mi == 20 {
            base += " والثلث"
        } else if mi == 30 {
            base += " والنصف"
        } else if mi == 1 {
            base += " ودقيقة"
        } else if mi == 2 {
            base += " ودقيقتان"
        } else if mi != 0 {
            base += " و\(cardinal(mi, fem: true)) \(3 <= mi && mi <= 10 ? "دقائق" : "دقيقة")"
        }
        return base + (period.isEmpty ? "" : " " + period)
    }

    /// `bare(m)` of `_x_times`: an hour alone after الساعة (الساعة 1 م, الساعة 3). 2.23: an hour alone says its part of
    /// the day when the hour carries one (الساعة 13, الساعة 0), and a written ص that the 24-hour value contradicts gives
    /// way to it; 1 to 12 alone stay as written.
    static func timesBare(_ m: PyMatch) -> String {
        let h = digitsInt(m.group(1)!)
        guard 0 <= h && h <= 24 else { return m.value }
        let g = (m.group(2) ?? "").pyStrip
        var (hh, period) = dayPart(h % 24)
        if 1 <= h && h <= 12 {
            (hh, period) = (h, "")
        }
        if !g.isEmpty {
            period = written(g, h % 24, period)
        }
        return m.value.py(nil, m.start(1) - m.start()) + hourName(hh) + (period.isEmpty ? "" : " " + period)
    }

    // MARK: - what `_x_times` looks at around a time
    //
    // The Python searches its patterns in `m.string[:m.start()]` (and matches one in
    // `m.string[m.end():]`, and two in the text between two times): a copy of the text before
    // (after) every time and a search from its start, quadratic in a text full of times, and
    // a regular expression run for every time. The patterns only ever look at the end of the
    // text before (the start of the text after), so they are scanned by hand from the time.
    // Each function says why that finds exactly what the Python's pattern finds.

    static let saaScalars = Array("ساعة".unicodeScalars)
    static let tamamScalars = Array("تمام".unicodeScalars)
    /// `(?:إلى|الى|حتى|-|–)`, the words of a range
    static let rangeWordScalars = ["إلى", "الى", "حتى", "-", "–"].map { Array($0.unicodeScalars) }
    /// `(?:/|من|of)`, what joins the two times of a duration (3:21 / 4:05)
    static let joinWordScalars = ["/", "من", "of"].map { Array($0.unicodeScalars) }

    /// `clock_before.search(before)`: `(?:الساعة|ساعة|في تمام|تمام)\s*$` in the text before
    /// `start`. The words end with a letter, so a match ends where the spaces at the end of
    /// the text start (a `$` before a final newline changes nothing, the newline being a
    /// space): the text before, without its final spaces, ends with ساعة or تمام (الساعة and
    /// في تمام end with those).
    static func clockWordBefore(_ sc: [Unicode.Scalar], _ start: Int) -> Bool {
        var i = start
        while i > 0 && sc[i - 1].pyIsSpace {
            i -= 1
        }
        return endsWith(sc, i, saaScalars) || endsWith(sc, i, tamamScalars)
    }

    /// `said = re.search(r"ساعة(?:\s+\S+){0,2}\s*$", before)` of `repl_clock`. After ساعة come
    /// at most two words (runs of non-spaces, each after spaces) and spaces to the end: one of
    /// the last three words of the text before `start` ends with ساعة.
    static func hourWordSaid(_ sc: [Unicode.Scalar], _ start: Int) -> Bool {
        var i = start
        while i > 0 && sc[i - 1].pyIsSpace {
            i -= 1
        }
        var words = 0
        while i > 0 {
            // sc[i - 1] ends a word
            if endsWith(sc, i, saaScalars) {
                return true
            }
            words += 1
            if words == 3 {
                return false
            }
            while i > 0 && !sc[i - 1].pyIsSpace {
                i -= 1
            }
            while i > 0 && sc[i - 1].pyIsSpace {
                i -= 1
            }
        }
        return false
    }

    /// `re.fullmatch(r"\s*(?:" + words + r")\s*", m.string[a:b])`, for `joined` (the words
    /// `/ من of`) and the second half of `range_` (the words of a range): the text between `a`
    /// and `b`, without the spaces at its ends, is one of the words (none of which starts or
    /// ends with a space). Compared as code points, as Python does.
    static func isWordBetween(_ sc: [Unicode.Scalar], _ a: Int, _ b: Int, _ words: [[Unicode.Scalar]]) -> Bool {
        var i = a
        var j = b
        while i < j && sc[i].pyIsSpace {
            i += 1
        }
        while j > i && sc[j - 1].pyIsSpace {
            j -= 1
        }
        return words.contains { $0.count == j - i && sc[i..<j].elementsEqual($0) }
    }

    /// The first half of `range_`: `re.match(r"\s*(?:إلى|الى|حتى|-|–)\s*\d{1,2}:\d{2}", m.string[m.end():])`.
    /// The words start with a non-space and differ in their first code point, so each step has
    /// a single way to match.
    static func rangeAfter(_ sc: [Unicode.Scalar], _ end: Int) -> Bool {
        let n = sc.count
        var i = end
        while i < n && sc[i].pyIsSpace {
            i += 1
        }
        guard let w = rangeWordScalars.first(where: { startsWith(sc, i, $0) }) else { return false }
        i += w.count
        while i < n && sc[i].pyIsSpace {
            i += 1
        }
        func digit(_ j: Int) -> Bool { j < n && isDigit(sc[j]) }
        func colon(_ j: Int) -> Bool { j < n && sc[j] == ":" }
        // \d{1,2}:\d{2}, with two digits first, then one
        return digit(i) && ((digit(i + 1) && colon(i + 2) && digit(i + 3) && digit(i + 4))
                            || (colon(i + 1) && digit(i + 2) && digit(i + 3)))
    }

    /// `ctx = re.search(dur_words + r"([^\d\n.؛;]{0,16})$", before)`: the word for a recording
    /// and group 1 (what follows it), nil if no match. Searched by hand back from `start`
    /// rather than from the start of the text: a match ends at `E`, the end of the text before
    /// `start` or, when that text ends with a newline, before it (`$`; the newline is not in
    /// the class); it starts at the first position, then with the first of `dur_words` in the
    /// pattern's order, from which a word and at most 16 code points of the class reach `E`
    /// (the words that can start at a position are those that start with its code point).
    static func durContext(_ sc: [Unicode.Scalar], _ start: Int) -> (word: String, rest: String)? {
        let end = start > 0 && sc[start - 1] == "\n" ? start - 1 : start
        // [^\d\n.؛;]
        func inClass(_ c: Unicode.Scalar) -> Bool { !(isDigit(c) || c == "\n" || c == "." || c == "؛" || c == ";") }
        // where the code points of the class before `end` start (looked at no further back
        // than group 1 can reach): a match's group 1 lies in them
        var classStart = end
        while classStart > max(0, end - 16) && inClass(sc[classStart - 1]) {
            classStart -= 1
        }
        for p in max(0, classStart - durWordMaxLength)..<end {
            guard let words = durWordsByFirst[sc[p]] else { continue }
            for w in words {
                let q = p + w.count
                if q <= end && q >= classStart && startsWith(sc, p, w) {
                    return (String(scalars: w), String(scalars: sc[q..<end]))
                }
            }
        }
        return nil
    }

    /// The parts of the day the seconds go before (`one(m)` of `_x_times`), whole and as the start of a written one.
    static let dayParts: Set<String> = ["صباحا", "مساء", "ظهرا", "عصرا", "ليلا", "فجرا"]
    static let dayPartStarts = ["صباح", "مساء", "ظهر", "عصر", "ليل", "فجر"]

    /// `s.rpartition(" ")` without the separator: what comes before the last space and after it (`("", s)` with none).
    static func rpartitionSpace(_ s: String) -> (String, String) {
        let sc = Array(s.unicodeScalars)
        guard let i = sc.lastIndex(of: " ") else { return ("", s) }
        return (String(scalars: sc[..<i]), String(scalars: sc[(i + 1)...]))
    }

    static func endsWith(_ sc: [Unicode.Scalar], _ end: Int, _ w: [Unicode.Scalar]) -> Bool {
        end >= w.count && sc[(end - w.count)..<end].elementsEqual(w)
    }

    static func startsWith(_ sc: [Unicode.Scalar], _ at: Int, _ w: [Unicode.Scalar]) -> Bool {
        at + w.count <= sc.count && sc[at..<(at + w.count)].elementsEqual(w)
    }

    /// `\d`: a decimal digit of any script (Python's and ICU's `\d`, general category Nd)
    @inline(__always)
    static func isDigit(_ c: Unicode.Scalar) -> Bool {
        c.isASCII ? (c.value >= 0x30 && c.value <= 0x39) : c.properties.generalCategory == .decimalNumber
    }

    /// Not in the Python: prefixed to `\d+\.\d+` of `_x_numbers` to keep it linear (2.23 anchors the amounts, the
    /// percentages and the permilles itself, with `(?<![\d.])`). It changes no match: a match that starts inside a run
    /// of digits also exists from the start of that run, which the scan reaches first, and no match stops inside a run
    /// of digits, so the next search never starts inside one.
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

    /// symbol-suffixed or symbol-prefixed amounts: 1500$  $1500  20 ر.س. 2.23: the amount anchored and capped (a long
    /// digit run made each try scan the rest: quadratic), and a symbol that ends with an Arabic letter (ريال, دولار, ر.س)
    /// not followed by another (3 دولارات is counted, not an amount).
    static let currencyRules: [CurrencyRule] = longestFirst(currencies).map { sym, unit in
        let esym = pyEscape(sym)
        let word = sym.unicodeScalars.last.map { (0x0621...0x064A).contains($0.value) } ?? false
        return CurrencyRule(
            symbol: sym,
            unit: unit,
            amountFirst: pyre(#"(?<![\d.])(\d{1,15}(?:\.\d{1,15})?)\s*"# + esym + (word ? #"(?![\u0621-\u064A])"# : "")),
            // 2.23 (46b2691): a full stop may follow, as at the end of a sentence ($12.50.); a number's own decimals may not
            symbolFirst: ["$", "£", "€", "¥"].contains(sym) ? pyre(esym + #"\s*(\d{1,15}(?:\.\d{1,15})?)(?!\d|\.\d)"#) : nil)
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

    /// `_MINOR` (2.2): the minor unit of a currency, so $12.50 is «اثنا عشر دولارًا وخمسون سنتًا»
    /// rather than «...و خمسون».
    static let minorUnits: [String: String] = [
        "دولار": "سنت", "يورو": "سنت", "جنيه": "قرش", "جنيه مصري": "قرش", "ريال": "هللة", "درهم": "فلس",
        "دينار كويتي": "فلس", "دينار بحريني": "فلس", "دينار أردني": "قرش", "دينار عراقي": "فلس",
        "ريال قطري": "درهم", "ريال عماني": "بيسة", "ليرة لبنانية": "قرش", "ليرة سورية": "قرش",
    ]

    /// `_MINOR_VOWELLED` (46b2691): the minor unit written vowelled, so the diacritizer has nothing to guess (سِنْت, not
    /// سَنْتَ).
    static let minorVowelled: [String: String] = ["سنت": "سِنْت", "قرش": "قِرْش", "فلس": "فِلْس", "هللة": "هَلَلَة"]

    /// `_amount_words(num, unit, gen)`
    static func amountWords(_ num: String, _ unit: String, gen: Bool = false) throws -> String {
        if num.fastContains(".") {
            let parts = num.pySplit(".", maxsplit: 1)
            let whole = parts[0]
            let frac = parts[1]
            let w = cardinal(whole, gen: gen)
            let nonZero = try !frac.isEmpty && pyIntIsNonZero(frac)
            if !nonZero {
                return "\(w) \(unit)"
            }
            if let minor = minorUnits[unit], frac.pyLen <= 2 {
                // cents and the like: the fractional part counts the minor unit, which is named
                let padded = frac.pyLen < 2 ? frac + String(repeating: "0", count: 2 - frac.pyLen) : frac
                return "\(w) \(unit) و\(cardinal(padded)) \(minorVowelled[minor] ?? minor)"
            }
            // 2.2: more digits than the minor unit has ($0.005), or no minor unit (yen): read as a decimal, never cut
            return "\(cardinalDec(num)) \(unit)"
        }
        return "\(cardinal(num, gen: gen)) \(unit)"
    }

    /// 2.22: the Arabic percent sign (U+066A) too; it was left after the number and dropped by the engine.
    /// 2.23: anchored and capped, as the amounts are.
    static let rxPercent = pyre(#"(?<![\d.])(\d{1,15}(?:\.\d{1,15})?)\s*[%\u066a]"#)
    static let rxPermille = pyre(#"(?<![\d.])(\d{1,15}(?:\.\d{1,15})?)\s*‰"#)

    /// `_x_percent(t, opts)`
    static func xPercent(_ t: String, _ o: Options) -> String {
        guard o.percent else { return t }
        var t = t
        if t.fastContains("%") || t.fastContains("\u{066A}") {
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

    /// The nouns of `_x_ordinals` that take the ordinal after them (`masc` and `fem`).
    static let ordinalNounsMasc = "الفصل|الباب|الدرس|الجزء|الطابق|القرن|المجلد|الصف|العدد|المؤتمر|البند|المستوى|الأسبوع|اليوم|المركز|الشوط|الجيل|"
        + "المقطع|المحور|الموسم|المهرجان|الكتاب|الإصحاح|العقد|الحزب|الربع|الفصل الدراسي|الاجتماع|المقال|السطر|التمرين|السؤال"
    static let ordinalNounsFem = "الصفحة|الحلقة|المرحلة|السورة|الآية|الدورة|النسخة|الطبعة|السنة|الجولة|المادة|الفقرة|الدرجة|العالمية|القمة|"
        + "الوحدة|المحاضرة|الحصة|المباراة|الليلة|الخطوة|المسألة|القاعدة|الجلسة|الفئة|المجموعة|الحركة|المرة|الدقيقة"
    /// `fem.split("|")` (as a set: the noun is one of the pattern's words, code point for code point)
    static let ordinalNounsFemSet = Set(ordinalNounsFem.pySplit("|"))
    /// (also after و or ف: الفصل 1 والفصل 2)
    static let rxCountedNounOrdinal = pyre(#"(?<![\u0621-\u064A])((?:[وف])?(?:"# + ordinalNounsMasc + "|" + ordinalNounsFem
                                           + #"))\s+(\d{1,2})(?![\d.,:/٫])(?!\s*(?:من|/)\s*\d)"#)

    /// `re.sub("^[وف](?=ال)", "", noun)`: the noun without the و or ف joined to its ال.
    static func withoutWawFa(_ noun: String) -> String {
        let sc = noun.unicodeScalars
        guard let first = sc.first, first == "و" || first == "ف" else { return noun }
        let rest = sc.dropFirst()
        return rest.starts(with: "ال".unicodeScalars) ? String(scalars: rest) : noun
    }

    /// `_x_ordinals(t, opts)`
    static func xOrdinals(_ t: String, _ o: Options) -> String {
        guard o.ordinals else { return t }
        guard containsDigit(t) && t.fastContains("ال") else { return t }
        // 2.1: a definite counted noun takes the ordinal: الفصل 3 -> الفصل الثالث, الصفحة 12 -> الصفحة الثانية عشرة,
        // الحرب العالمية 2 -> الحرب العالمية الثانية (rooms, buses and lines keep their number: الغرفة 12)
        let t = rxCountedNounOrdinal.sub(t) { m in
            let n = digitsInt(m.group(2)!)
            guard n >= 1 else { return m.value }
            let noun = m.group(1)!
            return noun + " " + ordinalDef(n, fem: ordinalNounsFemSet.contains(withoutWawFa(noun)))
        }
        // الـ21 / الـ 21 / ال21 -> definite ordinal, feminine after a feminine noun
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
    /// The tail of the `_int_repl` pattern of `_x_numbers` (see `subAfterWord`): a run of
    /// digits, and what follows it (group 2: `(?=(\s*[\u0621-\u064A\u064B-\u0652]*))`).
    static let rxIntegerTail = pyre(#"(?<!\d)(\d+)(?!\d)(?=(\s*[\u0621-\u064A\u064B-\u0652]*))"#)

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
        // 2.1: one and two come after their noun, two as the dual: 1 رسالة جديدة -> رسالة واحدة جديدة,
        // منذ 2 ساعة -> منذ ساعتين, 2 رسائل -> رسالتان (a plural is turned to its singular first)
        // (2.2: with the counted switch off, the number is read as written: 2 رسالة -> اثنان رسالة)
        if o.counted && containsAny(t, "1", "2") {
            // the text the matches are in, for what follows a match (`m.string[m.end():]`)
            let source = Array(t.unicodeScalars)
            t = subAfterWord(rxOneTwoTail, t) { before, m in
                oneTwo(before, m.group(1)!, m.group(2)!, wahidAfter: startsWithWahid(source, at: m.end()))
            }
        }
        // look at the word before (case) and the word after (gender)
        t = subAfterWord(rxIntegerTail, t) { before, m in intRepl(before, m.group(1)!, m.group(2) ?? "", counted: o.counted) }
        return t
    }

    /// The tail of the `_one_two` pattern of `_x_numbers` (see `subAfterWord`): the digit and
    /// its noun.
    static let rxOneTwoTail = pyre(#"(?<![\d.,])([12])\s+([\u0621-\u064A][\u0621-\u064A\u064B-\u0652]+)"#)

    /// `re.sub(r"((?:^|[\u0621-\u064A]+)\s*)?" + tail, f, t)` for a `tail` whose matches start with a
    /// digit: the patterns of `_one_two` and `_int_repl` in `_x_numbers`, whose group 1 is the
    /// word before the number. `replace` gets group 1 (`m.group(1) or ""`) and the match of
    /// the tail, and returns nil for the whole match unchanged (`return m.group(0)`).
    ///
    /// Not through the whole pattern: over its optional group 1 ICU takes about a microsecond
    /// per letter of Arabic text that holds few numbers (it tries look-behinds at every letter
    /// where a match then fails), several times the cost of all the other passes, while the
    /// tail alone skips to the digits. So the tail finds the matches and group 1 is added by
    /// hand, as Python's leftmost match takes it:
    /// * group 1 only holds letters and spaces, never the digit a tail starts with, so the
    ///   tail's matches are those of the whole pattern, with the same ends;
    /// * group 1 is the spaces right before the digit, after the whole run of Arabic letters
    ///   before them (the scan reaches its first letter before the others) or after the start
    ///   of the text (`^`, tried first); with neither there is no group 1 and the match starts
    ///   at the digit. Nothing before the end of the match before is taken: Python's scan
    ///   goes on from there.
    static func subAfterWord(_ tail: PyRegex, _ t: String, _ replace: (String, PyMatch) -> String?) -> String {
        let matches = tail.finditer(t)
        guard !matches.isEmpty else { return t }
        let sc = Array(t.unicodeScalars)
        var out: [Unicode.Scalar] = []
        out.reserveCapacity(sc.count + sc.count / 2)
        var last = 0  // the end of the match before
        for m in matches {
            let d = m.start()
            var w = d
            while w > last && sc[w - 1].pyIsSpace {
                w -= 1
            }
            var r = w
            while r > last && isArabicLetter(sc[r - 1]) {
                r -= 1
            }
            // ^\s*, or [\u0621-\u064A]+\s*, or no group 1
            let s = w == 0 ? 0 : (r < w ? r : d)
            out.append(contentsOf: sc[last..<s])
            if let replacement = replace(String(scalars: sc[s..<d]), m) {
                out.append(contentsOf: replacement.unicodeScalars)
            } else {
                out.append(contentsOf: sc[s..<m.end()])
            }
            last = m.end()
        }
        out.append(contentsOf: sc[last...])
        return String(scalars: out)
    }

    /// `re.match("^[وفبلك]?ال", s)`: s starts with ال, or with one of و ف ب ل ك and then ال.
    static func startsWithArticle(_ s: String) -> Bool {
        let sc = Array(s.unicodeScalars.prefix(3))
        func al(_ i: Int) -> Bool { sc.count >= i + 2 && sc[i] == "\u{0627}" && sc[i + 1] == "\u{0644}" }
        return al(0) || (sc.count == 3 && "وفبلك".unicodeScalars.contains(sc[0]) && al(1))
    }

    /// `re.match(r"\s*واحد", text[at:])`: what follows a match starts with واحد (or واحدة).
    static func startsWithWahid(_ sc: [Unicode.Scalar], at: Int) -> Bool {
        var i = at
        while i < sc.count && sc[i].pyIsSpace { i += 1 }
        let wahid = Array("واحد".unicodeScalars)
        return i + wahid.count <= sc.count && Array(sc[i..<(i + wahid.count)]) == wahid
    }

    /// `_one_two(m)` of `_x_numbers`: a count of one or two said after its noun. `before` is
    /// `m.group(1) or ""`, `number` and `noun` groups 2 and 3; nil stands for `m.group(0)`,
    /// the match left as it is. `wahidAfter`: the text after the match starts with واحد.
    static func oneTwo(_ before: String, _ number: String, _ noun: String, wahidAfter: Bool = false) -> String? {
        let n = digitsInt(number)
        let bare = String(scalars: noun.unicodeScalars.filter { !(0x064B...0x0652).contains($0.value) })
        let prevWord = lastArabicRun(before) ?? ""
        if countStop.contains(bare) || bare.pyLen < 2 || startsWithArticle(bare)
            || (prevWord.pyStartsWith("ال") && !genBefore.contains(prevWord)) {
            return nil  // not a counted noun, or the number labels the noun before it (المرتبة 1)
        }
        // 2.1.1: the noun is already a dual, as WhatsApp writes it (2 رسالتان, 2 ساعتين, 2 كتابان): the number
        // is dropped and the dual kept as written, instead of being made dual again (رسالتانان)
        if n == 2 && isDual(bare) {
            return before + noun
        }
        if n == 1 && wahidAfter {
            return before + noun  // 1 رسالة واحدة: واحدة is already there
        }
        let sing = singular[bare] ?? bare
        if sing == bare && (femBroken.contains(bare) || mascAt.contains(bare) || bare.pyEndsWith("ات")) {
            return nil  // a plural whose singular is not known: left to the general rule
        }
        // prev = re.findall("[\u0621-\u064A]+", m.group(1) or ""); gen = bool(prev) and prev[-1] in _GEN_BEFORE
        let gen = lastArabicRun(before).map { genBefore.contains($0) } ?? false
        let fem = sing.pyEndsWith("ة") || femSing.contains(sing)
        if n == 1 {
            return before + sing + (fem ? " واحدة" : " واحد")
        }
        if sing.pyEndsWith("ة") {
            return before + sing.py(nil, -1) + (gen ? "تين" : "تان")
        }
        if sing.pyEndsWith("ى") || sing.pyEndsWith("ا") || sing.pyEndsWith("ء") {
            return nil
        }
        return before + sing + (gen ? "ين" : "ان")
    }

    /// `_int_repl(m)` of `_x_numbers`: `before` is `m.group(1) or ""`, `s` group 2 (the number)
    /// and `follow` `m.group(3) or ""`. `counted`: `opts.get("counted", True)` (2.2).
    static func intRepl(_ before: String, _ s: String, _ follow: String, counted: Bool = true) -> String {
        let after = ""
        // A number with a leading zero (06, 007) is a code, not a cardinal;
        // a long run (phone numbers, IDs) is read digit by digit.
        if (s.pyLen > 1 && s.firstScalar == "0") || s.pyLen >= 10 {
            return before + spellDigits(s) + after
        }
        // prev = re.findall("[\u0621-\u064A]+", before); gen = bool(prev) and prev[-1] in _GEN_BEFORE
        let prev = lastArabicRun(before)
        let gen = (prev.map { genBefore.contains($0) } ?? false) && counted
        // noun = re.match(r"\s*([\u0621-\u064A\u064B-\u0652]+)", follow)
        let noun = leadingVowelledWord(follow)
        let n = digitsInt(s)
        // one and two follow their noun (كتاب واحد), so the next word says nothing
        let fem = noun != nil && pyMod(n, 100) != 1 && pyMod(n, 100) != 2 && counted ? nounGender(noun!, n) : false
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
    static let rxShortYearAH = pyre(#"((?:سنة|عام)\s+)(\d{1,2})\s*(?:هـ|ه)(?=\.?(?:$|[\s.,،؛:!?؟)\]»]))"#)
    static let rxYearAD = pyre(#"(?<![\d:])(\d{3,4})\s*م(?=\.?(?:$|[\s.,،؛:!?؟)\]»]))"#)
    static let rxYearAH = pyre(#"(?<![\d:])(\d{3,4})\s*(?:هـ|ه)(?=\.?(?:$|[\s.,،؛:!?؟)\]»]))"#)
    static let abbrevRules: [(String, PyRegex, String)] = longestFirst(abbreviations).map { ab, full in
        let esc = pyEscape(ab)
        let pattern: String
        if ab.pyEndsWith(".") && ab.pyLen == 2 {
            // a one-letter title (د. م. أ. ت.) only before a following word,
            // never at the end of a sentence where it is just a word's last letter
            let notMetres = ab == "م." ? #"(?<!\d\s)"# : ""
            pattern = #"(?<!"# + abbrevWord + #")"# + notMetres + esc
                + #"(?=\s*[\u0621-\u064A])(?!\s*(?![دم]\.)[\u0621-\u064A](?!"# + abbrevWord + #"))"#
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
                t = rxShortYearAH.sub(#"\1\2 هجري"#, t)
                t = rxYearAH.sub(#"\1 هجري"#, t)
            }
        }
        for (ab, rx, template) in abbrevRules where t.fastContains(ab) {
            t = rx.sub(template, t)
        }
        return t.fastContains(" ") ? rxSpaceBeforePunctuation.sub("", t) : t
    }
}
