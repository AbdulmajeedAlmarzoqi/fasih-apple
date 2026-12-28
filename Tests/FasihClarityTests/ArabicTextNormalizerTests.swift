import Foundation
import XCTest
#if DEBUG
@testable import FasihClarity
#else
import FasihClarity
#endif

/// Golden tests of ArabicTextNormalizer against ClaritySynth's ar_textnorm.py
/// (Tools/golden/make_goldens.sh). Outputs are compared code point by code point:
/// Swift's `==` on String would accept canonically equivalent text.
final class ArabicTextNormalizerTests: XCTestCase {
    typealias Options = ArabicTextNormalizer.Options

    /// Checks every case of a golden file; reports the first differences and the count.
    /// `fn` returns nil where the Python raised (recorded as {"error": ...}).
    func checkGolden(_ name: String, file: StaticString = #filePath, line: UInt = #line,
                     _ fn: (String) -> String?) throws {
        let cases = try Golden.load(name)
        XCTAssertFalse(cases.isEmpty, "\(name) has no cases", file: file, line: line)
        var bad: [String] = []
        for c in cases {
            let want = c.output as? String
            let got = fn(c.input)
            let same: Bool
            switch (want, got) {
            case let (w?, g?): same = g.unicodeScalars.elementsEqual(w.unicodeScalars)
            case (nil, nil): same = true
            default: same = false
            }
            if !same {
                bad.append("in:   \(c.input.debugDescription)\n  want: \((want ?? "<raises>").debugDescription)\n  got:  \((got ?? "<raises>").debugDescription)")
            }
        }
        if !bad.isEmpty {
            XCTFail("\(name): \(bad.count) of \(cases.count) differ\n" + bad.prefix(20).joined(separator: "\n"),
                    file: file, line: line)
        }
    }

    func checkNormalize(_ name: String, _ options: Options = .init(),
                        file: StaticString = #filePath, line: UInt = #line) throws {
        try checkGolden(name, file: file, line: line) { ArabicTextNormalizer.normalize($0, options: options) }
    }

    // MARK: - normalize, default options (as Fasih's pipeline calls it)

    func testGoldenPipelineCorpus() throws {
        try checkNormalize("ar_textnorm.normalize")
    }

    func testGoldenNumbers() throws {
        try checkNormalize("ar_textnorm.normalize.numbers")
    }

    func testGoldenDatesAndTimes() throws {
        try checkNormalize("ar_textnorm.normalize.dates")
    }

    func testGoldenMisc() throws {
        try checkNormalize("ar_textnorm.normalize.misc")
    }

    func testGoldenHijriCorpusWithDefaults() throws {
        try checkNormalize("ar_textnorm.normalize.hijri")
    }

    func testGoldenOptionsCorpusWithDefaults() throws {
        try checkNormalize("ar_textnorm.normalize.options")
    }

    /// Seeded random lines made of the tokens the normalizer reacts to (numbers in four
    /// scripts, dates, times, money, units, abbreviations, symbols), half of them mixed
    /// with harakat, emoji, other digits and unusual spaces.
    func testGoldenRandom() throws {
        try checkNormalize("ar_textnorm.normalize.random")
    }

    /// What Fasih 2.1 changed: clock times (الواحدة, «إلا ربعا» from the next hour, الساعة not
    /// said twice) against durations (after a word for a recording or a call, h:mm:ss, 0:ss,
    /// 3:21 / 4:05) and ranges, ordinals after a definite noun, one and two after their noun,
    /// ISO and dotted dates, codes and phone numbers read digit by digit, °C and °F, ½ ¾ and
    /// thousands written with dots.
    func testGoldenVersion21() throws {
        try checkNormalize("ar_textnorm.normalize.v21")
    }

    // MARK: - normalize with options

    func testGoldenHijriDates() throws {
        try checkNormalize("ar_textnorm.normalize.opt_hijri", Options(hijri: true))
        try checkNormalize("ar_textnorm.normalize.opt_hijri_dates", Options(overrides: ["hijri": true]))
    }

    func testGoldenEachSwitchOff() throws {
        for k in ["numbers", "ordinals", "dates", "times", "currency", "percent", "phone", "symbols", "abbrev", "math", "roman"] {
            try checkNormalize("ar_textnorm.normalize.opt_no_\(k)", Options(overrides: [k: false]))
        }
    }

    func testGoldenAllSwitchesOff() throws {
        let off = Options(numbers: false, ordinals: false, dates: false, hijri: false, times: false, currency: false,
                          percent: false, phone: false, symbols: false, abbrev: false, math: false, roman: false,
                          counted: false, honorifics: false)
        try checkNormalize("ar_textnorm.normalize.opt_all_off", off)
        var keys: [String: Bool] = ["unknown": true]
        for k in ["numbers", "ordinals", "dates", "times", "currency", "percent", "phone", "symbols", "abbrev", "math", "roman",
                  "counted", "honorifics"] {
            keys[k] = false
        }
        XCTAssertEqual(Options(overrides: keys), off)
    }

    // MARK: - Fasih 2.2

    /// The minor unit of a currency ($12.50, سنت), extra digits read as a decimal ($0.005), dates that do not exist
    /// (31/02, 29/02 of a common year), and the new switches (counted, honorifics; phone and abbrev also guard the
    /// code and page passes), each off on the options corpus and Tests/Corpus/ar_textnorm_v22.txt.
    func testGoldenVersion22() throws {
        try checkNormalize("ar_textnorm.normalize.v22")
        for k in ["counted", "honorifics", "phone", "abbrev"] {
            try checkNormalize("ar_textnorm.normalize.opt_no_\(k)_v22", Options(overrides: [k: false]))
        }
    }

    /// Fasih 2.22 (98e13b4): the Arabic percent sign (٪) is read, after a number and alone, as % is
    /// (Tests/Corpus/ar_textnorm_v222.txt, and with the percent switch off).
    func testGoldenVersion222() throws {
        try checkNormalize("ar_textnorm.normalize.v222")
        try checkNormalize("ar_textnorm.normalize.opt_no_percent_v222", Options(overrides: ["percent": false]))
        // tests/test_arabic.py
        for (src, want) in [("نسبة 50٪ من", "نسبة خمسون بالمئة من"), ("نسبة ٥٠٪ من", "نسبة خمسون بالمئة من"),
                            ("نسبة 50% من", "نسبة خمسون بالمئة من")] {
            XCTAssertEqual(ArabicTextNormalizer.normalize(src), want, src)
        }
    }

    /// Fasih 3.0's review (upstream 7255e18, in 3.0.1; Tests/Corpus/ar_textnorm_v301.txt, and with the switches it adds to
    /// turned off): dates year first and in the American order, ISO time stamps, AM and PM, a decimal comma before a scale
    /// word, the titles د. and م. at a line's start, and أ.د. without a stray full stop.
    func testDatesTimesAndTitlesOfV301() throws {
        try checkNormalize("ar_textnorm.normalize.v301")
        for k in ["dates", "times", "abbrev"] {
            try checkNormalize("ar_textnorm.normalize.opt_no_\(k)_v301", Options(overrides: [k: false]))
        }
    }

    /// After Fasih 3.0 (upstream 21039dd, in 3.0.2): a د. after a line that starts with ج. is the list's fourth item; before
    /// a name it is still دكتور.
    func testFourthListItemOfV302() throws {
        try checkNormalize("ar_textnorm.normalize.v302")
    }

    /// Fasih 2.23's audit (upstream df4bd10 and 91d217a, Tests/Corpus/ar_textnorm_v223_audit.txt, and with the switches
    /// it touches off): amounts with thousands and decimals (1,500.75) or a currency word (2.50 دولار, never 3 دولارات), an
    /// hour alone with its part of the day (الساعة 13, الساعة 0), a written ص giving way to a 24-hour time (15:30 ص), a
    /// phone number with +1 or (555) read digit by digit, and a run of 16 digits or more spelled digit by digit.
    func testGoldenVersion223Audit() throws {
        try checkNormalize("ar_textnorm.normalize.v223_audit")
        for k in ["phone", "currency", "times", "percent"] {
            try checkNormalize("ar_textnorm.normalize.opt_no_\(k)_v223_audit", Options(overrides: [k: false]))
        }
        // tests/test_arabic.py (aaa331c; 46b2691: the minor unit vowelled, a price before a full stop, a numbered item
        // before a year range)
        for (src, want) in [("المبلغ 1,500.75 دولار", "المبلغ ألف وخمسمئة دولار وخمسة وسبعون سِنْت"),
                            ("السعر 2.50 دولار", "السعر اثنان دولار وخمسون سِنْت"),
                            ("السعر $12.50.", "السعر اثنا عشر دولار وخمسون سِنْت."),
                            ("(3) 2020-2021", "(ثلاثة) ألفان وعشرون إلى ألفين وواحد وعشرين"), ("لدي 3 دولارات", "لدي ثلاثة دولارات"),
                            ("الساعة 13", "الساعة الواحدة مساء"), ("الساعة 0", "الساعة الثانية عشرة ليلا"),
                            ("الساعة 15:30 ص", "الساعة الثالثة والنصف مساء"),
                            ("الساعة 10:05:30", "الساعة العاشرة وخمس دقائق وثلاثون ثانية صباحا"),
                            ("من 10 - 20 صفحة", "من عشرة إلى عشرين صفحة")] {
            XCTAssertEqual(ArabicTextNormalizer.normalize(src), want, src)
        }
        XCTAssertFalse(ArabicTextNormalizer.normalize("اتصل على +1 (555) 123-4567").contains("إلى"), "a phone number, not a range")
        XCTAssertFalse(ArabicTextNormalizer.normalize("(03) 123 4567").contains("إلى"), "an area code of two digits")
        XCTAssertFalse(ArabicTextNormalizer.normalize("$12.50.75").contains("دولار"), "a number's own decimals are no price")
        let t0 = Date()
        _ = ArabicTextNormalizer.normalize("الرقم " + String(repeating: "7", count: 20000) + " انتهى")
        XCTAssertLessThan(Date().timeIntervalSince(t0), 3, "20,000 digits in under 3 s")
    }

    /// Fasih's tests/test_arabic.py (0e0bdce): the Arabic reading switches, each one off reads the text as written.
    func testReadingSwitches() {
        let cases: [(String, [String: Bool], String)] = [
            ("وصلت 2 رسالة", [:], "وصلت رسالتان"), ("وصلت 2 رسالة", ["counted": false], "وصلت اثنان رسالة"),
            ("منذ 2 ساعة", ["counted": false], "منذ اثنان ساعة"), ("5 دقائق", ["counted": false], "خمسة دقائق"),
            ("5 دقائق", [:], "خمس دقائق"), ("1 رسالة", ["counted": false], "واحد رسالة"),
            ("قال (رض)", ["honorifics": false], "قال (رض)"), ("ص 45", ["abbrev": false], "ص خمسة وأربعون"),
            ("الرمز 4829", ["phone": false], "الرمز أربعة آلاف وثمانمئة وتسعة وعشرون"),
        ]
        for (src, opts, want) in cases {
            XCTAssertEqual(ArabicTextNormalizer.normalize(src, options: Options(overrides: opts)), want, "\(opts) \(src)")
        }
        XCTAssertTrue(Options().counted && Options().honorifics)
    }

    func testDaysInMonth() {
        XCTAssertEqual(ArabicTextNormalizer.daysInMonth(2026, 2), 28)
        XCTAssertEqual(ArabicTextNormalizer.daysInMonth(2024, 2), 29)
        XCTAssertEqual(ArabicTextNormalizer.daysInMonth(1900, 2), 28)
        XCTAssertEqual(ArabicTextNormalizer.daysInMonth(2000, 2), 29)
        XCTAssertEqual(ArabicTextNormalizer.daysInMonth(2026, 4), 30)
        XCTAssertEqual(ArabicTextNormalizer.normalize("موعدنا 31/02/2026"), ArabicTextNormalizer.normalize("موعدنا 31/02/2026"))
        XCTAssertFalse(ArabicTextNormalizer.normalize("موعدنا 31/02/2026").contains("فبراير"))
        XCTAssertTrue(ArabicTextNormalizer.normalize("موعدنا 29/02/2024").contains("فبراير"))
    }

    // MARK: - fold_digits

    func testGoldenFoldDigits() throws {
        try checkGolden("ar_textnorm.fold_digits") { ArabicTextNormalizer.foldDigits($0) }
        XCTAssertEqual(ArabicTextNormalizer.foldDigits(""), "")
        XCTAssertEqual(ArabicTextNormalizer.foldDigits("٠١٢٣٤٥٦٧٨٩ ۰۱۲۳۴۵۶۷۸۹ ५"), "0123456789 0123456789 ५")
    }

    // MARK: - API

    /// 3.1–3.2: explicit Hijri months, dashed dates, genitive ordinals and abbreviations.
    func testArabicDatesAndAbbreviationsV32() throws {
        try checkGolden("ar_textnorm.normalize.v32") { ArabicTextNormalizer.normalize($0) }
    }

    func testDefaultsAndEdges() {
        XCTAssertEqual(Options(), Options.defaults)
        XCTAssertFalse(Options().hijri)
        XCTAssertEqual(Options(overrides: ["hijri": true, "colour": false]), Options(hijri: true))
        // empty and blank text come back as they are
        XCTAssertEqual(ArabicTextNormalizer.normalize(""), "")
        XCTAssertEqual(ArabicTextNormalizer.normalize(" \t\n"), " \t\n")
        XCTAssertEqual(ArabicTextNormalizer.normalize("\u{1C}"), "\u{1C}")
        XCTAssertEqual(ArabicTextNormalizer.normalize("في 25/7/2026 ارتفعت الأسعار 15% إلى 1500$"),
                       "في الخامس والعشرين من يوليو ألفين وستة وعشرين ارتفعت الأسعار خمسة عشر بالمئة إلى ألف وخمسمئة دولار")
    }

    /// Where the Python raised inside a replacement (`int()` of more than 4300 digits), the whole input came back
    /// unchanged. Fasih 2.23 spells a run of 16 digits or more digit by digit before any rule reads a number, and caps
    /// the amounts at 15 digits on each side of the point, so these are read now, as the Python reads them (the digits
    /// joined by thousands commas too: a later rule spells a number that long).
    func testLongNumbersAreSpelledWherePythonRaised() {
        let one = "و\u{064E}اح\u{0650}د\u{0652}", zero = "ص\u{0650}ف\u{0652}ر\u{0652}"     // وَاحِدْ صِفْرْ, as _spell_digits says them
        func same(_ got: String, _ want: String, _ what: String) {
            XCTAssertTrue(got.unicodeScalars.elementsEqual(want.unicodeScalars), "\(what): got \(got.prefix(80))… \(got.suffix(40))")
        }
        same(ArabicTextNormalizer.normalize("السعر 5." + String(repeating: "1", count: 4301) + "$ و 3 كتب"),
             "السعر خمسة. " + Array(repeating: one, count: 4301).joined(separator: " ") + " $ وثلاثة كتب", "4301 digits after a point")
        same(ArabicTextNormalizer.normalize("السعر 1" + String(repeating: ",111", count: 1500) + "$ و 3 كتب"),
             "السعر " + Array(repeating: one, count: 4501).joined(separator: " ") + "$ وثلاثة كتب", "4501 digits in thousands")
        same(ArabicTextNormalizer.normalize("5." + String(repeating: "0", count: 4300) + "$"),
             "خمسة. " + Array(repeating: zero, count: 4300).joined(separator: " ") + " $", "4300 digits after a point")
    }

    /// The normalizer is stateless: concurrent calls give the same results.
    func testConcurrentCalls() throws {
        let cases = try Golden.load("ar_textnorm.normalize.misc").prefix(200)
        let inputs = cases.map(\.input)
        let wants = cases.map { $0.output as? String }
        let lock = NSLock()
        var failures = 0
        DispatchQueue.concurrentPerform(iterations: 8) { k in
            for (i, s) in inputs.enumerated() where i % 8 == k || k == 0 {
                if ArabicTextNormalizer.normalize(s) != wants[i] {
                    lock.lock(); failures += 1; lock.unlock()
                }
            }
        }
        XCTAssertEqual(failures, 0)
    }

    // MARK: - performance

    /// A long paragraph full of numbers, dates, times, money and units. Run in release mode:
    /// `swift test -c release --filter FasihClarityTests.ArabicTextNormalizerTests/testPerformanceLongParagraph`.
    func testPerformanceLongParagraph() {
        let sentence = "في 25/7/2026 الساعة 14:30 ارتفعت الأسعار 15% إلى 1500$ بعد أن كانت 1,250,000 ريال، "
            + "وبيع 3 سيارات و 12 كتابا خلال 20 دقيقة، والإصدار 2.5.1 صدر في 2 مايو 2024، "
            + "اتصل على +966 50 123 4567 أو اقرأ ص 45 من الفصل IV، المسافة 120 كم/س والوزن 2.5 كغ، "
            + "حضر 21 طالبة و 103 طلاب في القرن الـ21 منذ عام 1990م، "
        let paragraph = String(repeating: sentence, count: 12)  // about 3,500 characters, 300 numbers
        XCTAssertGreaterThan(paragraph.unicodeScalars.count, 3500)
        _ = ArabicTextNormalizer.normalize(paragraph)  // compile the regular expressions once
        let runs = 20
        let start = Date()
        var length = 0
        for _ in 0..<runs {
            length += ArabicTextNormalizer.normalize(paragraph).utf16.count
        }
        let perCall = Date().timeIntervalSince(start) / Double(runs)
        XCTAssertGreaterThan(length, 0)
        print(String(format: "ArabicTextNormalizer: %.2f ms per %d-character paragraph", perCall * 1000, paragraph.unicodeScalars.count))
        #if !DEBUG
        XCTAssertLessThan(perCall, 0.050, "normalize took \(perCall * 1000) ms for a 3,500-character paragraph")
        #endif
        let short = "تم نسخ 3 عناصر إلى الحافظة"
        let t0 = Date()
        for _ in 0..<200 {
            _ = ArabicTextNormalizer.normalize(short)
        }
        let perShort = Date().timeIntervalSince(t0) / 200
        print(String(format: "ArabicTextNormalizer: %.3f ms per short screen-reader string", perShort * 1000))
        #if !DEBUG
        XCTAssertLessThan(perShort, 0.005, "normalize took \(perShort * 1000) ms for a short string")
        #endif
    }

    /// Long runs of digits, letters or spaces stay linear (Python's `re` takes seconds on
    /// the first: its patterns retry `\d+` from every digit). 2.23: a run of 16 digits or more is spelled digit by
    /// digit first, and the amounts, percentages and phone numbers are anchored; runs of 20,000 digits, and runs of the
    /// characters those patterns go over (dots, commas, spaces and dashes between digits, brackets, plus signs).
    func testLongRunsStayFast() {
        let digits = String(repeating: "7", count: 20000)
        let inputs = [String(repeating: "1", count: 4400), "2" + String(repeating: "0", count: 4400) + ".5$",
                      String(repeating: "ب", count: 4000) + " 5", "5" + String(repeating: " ", count: 4000) + "5",
                      String(repeating: "الـ", count: 1300) + "5",
                      "الرقم " + digits + " انتهى", "$" + digits, digits + "$", digits + "%", digits + " دولار", "+" + digits,
                      "(" + digits + ")", digits + "." + digits + "€", "الساعة " + digits,
                      String(repeating: "1.", count: 5000) + "5%", String(repeating: "1,", count: 5000) + "500.75 دولار",
                      String(repeating: "123,", count: 3000) + "456", "+1 " + String(repeating: "2 ", count: 5000) + "x",
                      "+1 (" + String(repeating: "5", count: 3000) + ")", String(repeating: "+1 ", count: 3000),
                      String(repeating: "(5) ", count: 3000) + "123-4567", "+1" + String(repeating: " -.", count: 3000),
                      String(repeating: "12 ", count: 5000) + "ريال", String(repeating: "1.5 ", count: 4000) + "$"]
        for s in inputs {
            let t0 = Date()
            let out = ArabicTextNormalizer.normalize(s)
            let dt = Date().timeIntervalSince(t0)
            XCTAssertFalse(out.isEmpty)
            XCTAssertLessThan(dt, 0.5, "normalize took \(dt * 1000) ms on a run of \(s.unicodeScalars.count) characters")
        }
    }

    #if DEBUG
    // MARK: - internals (debug builds only: @testable)

    /// ar_textnorm's private number-word helpers, called alone on integers.
    func testGoldenNumberWords() throws {
        func int(_ s: String) -> Int { Int(s)! }
        try checkGolden("ar_textnorm._ar_cardinal") { ArabicTextNormalizer.arCardinal(int($0)) }
        try checkGolden("ar_textnorm._cardinal") { ArabicTextNormalizer.cardinal($0) }
        try checkGolden("ar_textnorm._ordinal") { ArabicTextNormalizer.ordinal(int($0)) }
        try checkGolden("ar_textnorm._ordinal_definite") { ArabicTextNormalizer.ordinalDefinite(int($0)) }
        // _ordinal_def is only ever called with n >= 0 (it raises IndexError below -1)
        try checkGolden("ar_textnorm._ordinal_def") { s in
            let n = int(s)
            if n < -1 || (n > 100 && ArabicTextNormalizer.arCardinal(n) == nil) { return nil }
            return ArabicTextNormalizer.ordinalDef(n)
        }
    }

    /// Every month start of the Umm al-Qura table converts to day 1 of its Hijri month, and
    /// the day before to the last day of the previous month.
    func testUmmAlQuraMonthStarts() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let rjdEpoch = DateComponents(calendar: cal, year: 1858, month: 11, day: 16).date!  // RJD 0 (hijridate's day numbers)
        let starts = UmmAlQura.monthStarts
        for i in 0..<(starts.count - 1) {
            let date = cal.date(byAdding: .day, value: Int(starts[i]), to: rjdEpoch)!
            let c = cal.dateComponents([.year, .month, .day], from: date)
            let h = UmmAlQura.hijri(year: c.year!, month: c.month!, day: c.day!)
            let months = i + UmmAlQura.hijriOffset
            if (c.year!, c.month!, c.day!) >= (1924, 8, 1) && (c.year!, c.month!, c.day!) <= (2077, 11, 16) {
                XCTAssertEqual(h?.year, months / 12 + 1, "\(c)")
                XCTAssertEqual(h?.month, months % 12 + 1, "\(c)")
                XCTAssertEqual(h?.day, 1, "\(c)")
            } else {
                XCTAssertNil(h)
            }
        }
        XCTAssertNil(UmmAlQura.hijri(year: 1924, month: 7, day: 31))
        XCTAssertNotNil(UmmAlQura.hijri(year: 1924, month: 8, day: 1))
        XCTAssertNotNil(UmmAlQura.hijri(year: 2077, month: 11, day: 16))
        XCTAssertNil(UmmAlQura.hijri(year: 2077, month: 11, day: 17))
        XCTAssertNil(UmmAlQura.hijri(year: 2023, month: 2, day: 29))
        XCTAssertEqual(UmmAlQura.ordinal(1, 1, 1), 1)
        XCTAssertEqual(UmmAlQura.ordinal(2026, 11, 25), 739_945)
    }

    func testPythonSpaceTranslation() {
        XCTAssertEqual(widenPythonSpace(#"a\s+b"#), #"a[\s\x1C-\x1F]+b"#)
        XCTAssertEqual(widenPythonSpace(#"[\d\s\-]{6,}"#), #"[\d\s\x1C-\x1F\-]{6,}"#)
        XCTAssertEqual(widenPythonSpace(#"[^\s]\\s"#), #"[^\s\x1C-\x1F]\\s"#)
        XCTAssertEqual(widenPythonSpace(#"[]\s]"#), #"[]\s\x1C-\x1F]"#)
        XCTAssertNotNil(pyre(#"^\s$"#).match("\u{1F}"))
        XCTAssertEqual(pyEscape("ر.س$"), #"ر\.س\$"#)
    }
    #endif
}
