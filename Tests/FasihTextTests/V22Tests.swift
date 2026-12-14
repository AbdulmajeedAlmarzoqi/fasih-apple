import XCTest
import FasihPBT
import FasihTextSupport
@testable import FasihText

/// Fasih 2.2's text changes against the original Python at upstream bd87202 (Tests/Corpus/*_v22.txt): URLs and
/// accented Latin, AM/PM and currency codes in Arabic, keycaps, footnote marks, other scripts, a hamza on a tatweel,
/// the writer's own harakat, light case on hamza, full case endings, lone letters, proofreading, the reading switches,
/// the short-text rule, each dictionary entry once, and the English, French and bilingual front ends.
final class V22PipelineTests: XCTestCase {
    func run(_ golden: String, diacritize: Bool = true, pipeline: ArabicPipeline = PipelineTests.pipeline,
             _ change: (inout ArabicPipeline.Options) -> Void = { _ in }) throws {
        var o = ArabicPipeline.Options()
        o.diacritizer = .rawi           // ref.py's default
        change(&o)
        try Golden.check(golden) { pipeline.process($0, diacritize: diacritize, options: o) }
    }

    func testRawiBarq() throws { try run("pipeline_v22_rawi_barq") { $0.diacritizer = .rawiBarq } }
    func testRawi() throws { try run("pipeline_v22_rawi") }
    func testBarq() throws { try run("pipeline_v22_barq") { $0.diacritizer = .barq } }
    func testFullCase() throws { try run("pipeline_v22_fullcase") { $0.fullCase = true } }
    func testNoWaqf() throws { try run("pipeline_v22_nowaqf") { $0.pausalEnding = false } }
    func testMixedArabic() throws { try run("pipeline_v22_mixed_arabic") { $0.mixedPriority = .arabic } }
    func testMixedSecondary() throws { try run("pipeline_v22_mixed_secondary") { $0.mixedPriority = .secondary } }
    func testNoEmoji() throws { try run("pipeline_v22_noemoji") { $0.readEmojis = false } }
    func testQuran() throws { try run("pipeline_v22_quran") }
    func testQuranFullCase() throws { try run("pipeline_v22_quran_fullcase") { $0.fullCase = true } }
    func testRules() throws { try run("pipeline_v22_rules") }
    func testCharacters() throws { try run("pipeline_v22_chars", diacritize: false) }
    func testCharactersAsWords() throws { try run("pipeline_v22_chars_word") }

    func testProofreading() throws {
        try run("pipeline_v22_proofing") { $0.proofreading = true }
        try run("pipeline_v22_proofing_rawi_barq") { $0.proofreading = true; $0.diacritizer = .rawiBarq }
    }

    /// The driver's reading switches (`options["textnorm"]`), all off, and the Hijri date on.
    func testReadingSwitches() throws {
        try run("pipeline_v22_switches_off") {
            $0.textnorm.counted = false; $0.textnorm.dates = false; $0.textnorm.hijri = false; $0.textnorm.times = false
            $0.textnorm.currency = false; $0.textnorm.abbrev = false; $0.textnorm.honorifics = false; $0.textnorm.phone = false
        }
        try run("pipeline_v22_switches_hijri") { $0.textnorm.hijri = true }
    }

    /// Each entry once, on the text as written (Tests/Corpus/pbt_userdic_v22/user-dic.json: foo -> bar, bar -> baz...).
    func testUserDictionary() throws {
        let p = ArabicPipeline(textResources: PipelineTests.resources.appendingPathComponent("Text"),
                               models: PipelineTests.resources.appendingPathComponent("Models"))
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Corpus/pbt_userdic_v22/user-dic.json")
        let entries = try UserDictionary.readEntries(contentsOf: file)
        p.setUserDictionary(entries.map { (original: $0.original, replacement: $0.replacement) })
        try run("pipeline_v22_userdic", pipeline: p)
    }

    /// The short-text rule off (`FASIH_SHORT_TEXT_BARQ=0`): Rawi and Rawi + Barq on short lines too.
    func testWithoutShortTextRule() throws {
        try run("pipeline_rawi.no_short_barq") { $0.shortTextBarq = false }
        try run("pipeline_rawi_barq.no_short_barq") { $0.shortTextBarq = false; $0.diacritizer = .rawiBarq }
        try run("pipeline_v22_rawi.no_short_barq") { $0.shortTextBarq = false }
        try run("pipeline_v22_rawi_barq.no_short_barq") { $0.shortTextBarq = false; $0.diacritizer = .rawiBarq }
    }
}

final class V22StageTests: XCTestCase {
    func testLightCase() throws {
        try Golden.check("ar_prep.light_case.v22", ArPrep.lightCase)
        try Golden.check("ar_prep.pausal_ending.v22", ArPrep.pausalEnding)
    }

    func testUthmani() throws { try Golden.check("arabic_pipeline._uthmani.v22", ArabicPipeline.uthmani) }

    /// tests/test_arabic.py (c76f711, b6590c6): light case keeps -an after alif and hamza, and on a hamza over alif.
    func testLightCaseHamza() {
        XCTAssertEqual(ArPrep.lightCase("فَبِنَاءً عَلَى طَلَبِكُمْ"), "فَبِنَاءً عَلَى طَلَبِكُمْ")
        XCTAssertEqual(ArPrep.lightCase("ارْتَكَبَ خَطَأً كَبِيرًا هُنَا"), "ارْتَكَبَ خَطَأً كَبِيرًا هُنَا")
        XCTAssertEqual(ArPrep.lightCase("كِتَابٌ جَدِيدٌ هُنَا"), "كِتَاب جَدِيد هُنَا")
    }

    /// tests/test_arabic.py (4db2ee9): proofreading sets a verse number apart and makes صلى a pause.
    func testProofreadingUthmani() {
        XCTAssertTrue(holds(ArabicPipeline.uthmani("ٱلدِّينِ ۝٣ إِيَّاكَ", proofing: true), "، ٣،"))
        XCTAssertTrue(holds(ArabicPipeline.uthmani("رَبِّهِمۡۖ وَ", proofing: true), "،"))
        XCTAssertFalse(holds(ArabicPipeline.uthmani("رَبِّهِمۡۖ وَ"), "،"))
    }

    /// The fixed-word table never replaces harakat the writer typed (fee8e6e).
    func testAuthoredWords() {
        let p = PipelineTests.pipeline
        XCTAssertEqual(ArabicPipeline.authored("سافرت إلى عُمَان أمس"), ["عمان"])
        XCTAssertEqual(p.fixedWords("عُمَان", authored: ["عمان"]), "عُمَان")
        XCTAssertNotEqual(p.fixedWords("عُمَان"), "عُمَان")
    }

    /// A tatweel carrying a hamza is kept for `_uthmani` (dd56653).
    func testTatweelHamza() {
        XCTAssertEqual(ArabicPipeline.cleanInvisible("سُـِٔلَ"), "سُـِٔلَ")
        XCTAssertEqual(ArabicPipeline.cleanInvisible("مـحـمـد"), "محمد")
        XCTAssertEqual(ArabicPipeline.uthmani("سُـِٔلَ"), "سُءِلَ")
    }

    /// Scripts no voice reads (7005628), URLs as one island (fdb0628), AM/PM and currency codes in Arabic.
    func testMixedText() {
        XCTAssertEqual(ArabicPipeline.otherScript("مرحبا Привет мир"), "مرحبا  نَصٌّ بِلُغَةٍ أُخْرَى ")
        let (_, keep) = ArabicPipeline.protect("افتح https://example.com/a?b=1&c=2 الآن", mode: .auto)
        XCTAssertEqual(keep, ["https://example.com/a?b=1&c=2"])
        XCTAssertEqual(ArabicPipeline.protect("قهوة café لذيذة", mode: .auto).1, ["café"])
        XCTAssertEqual(ArabicPipeline.arabicAttached("الساعة 5 PM"), "الساعة 5 مساءً")
        XCTAssertEqual(ArabicPipeline.arabicAttached("الرسم 20 USD."), "الرسم 20 دولار.")
    }
}

/// Whether `text` holds `part`, code point by code point after NFC (Swift's `contains` compares Characters: a letter
/// with its harakat is one, so "وَّل" is not found in "وَّلُ").
func holds(_ text: String, _ part: String) -> Bool {
    (text.nfc as NSString).range(of: part.nfc, options: .literal).location != NSNotFound
}

/// tests/test_arabic.py's full-pipeline checks of 2.2 (Rawi alone, without the short-text rule, as they are written).
final class V22UpstreamPipelineTests: XCTestCase {
    func process(_ s: String, diacritize: Bool = true, _ change: (inout ArabicPipeline.Options) -> Void = { _ in }) -> String {
        var o = ArabicPipeline.Options()
        o.diacritizer = .rawi
        o.shortTextBarq = false
        change(&o)
        return PipelineTests.pipeline.process(s, diacritize: diacritize, options: o)
    }

    /// 58732a5: expectations brought to light case endings (a pause at a comma or colon, no case ending mid-phrase).
    func testPipeline() {
        for (src, want) in [("أما بعد", "أَمَّا بَعْد"), ("من الصبر", "مِنَ ٱلصَّبْر"), ("شدّ الحبل", "شَدَّ ٱلحَبْل"),
                            ("مصدراً ومنبعاً،", "مَصْدَرًا وَمَنْبَعَا،"), ("السلام عليكم", "السَّلَام عَلَيْكُمْ"),
                            ("ّ", "شَدَّة"), ("ش", "شِين"), ("ل", "لَام"), ("45", "خَمْسَةٌ وَأَرْبَعُون"), ("فتًى.", "فَتَى.")] {
            XCTAssertEqual(process(src).nfc, want.nfc, src)
        }
        for (src, want) in [("لتاريخ الأمة الإسلامية، كما", "ٱلْإِسْلَامِيَّة،"), ("رأيت كتابا جميلا: كما", "جَمِيلَا:"),
                            ("هذا حق. ثم", "حَقّ."), ("قبل أن يصبحوا", "قَبْلَ"), ("السلام عليكم", "السَّلَام "),
                            ("الشاشة الرئيسية، ثم", "ثُمّ")] {
            XCTAssertTrue(holds(process(src), want), "\(src) -> \(process(src))")
        }
        for (src, want) in [("أنا أحب اللعب: I like playing", "I like playing"), ("اضغط Ctrl+C للنسخ", "Ctrl+C"),
                            ("راسلني على test@example.com", "test@example.com"), ("الفصل IV", "رَابِع")] {
            XCTAssertTrue(holds(process(src), want), "\(src) -> \(process(src))")
        }
        XCTAssertTrue(holds(process("أنا أحب اللعب: I like playing") { $0.mixedPriority = .arabic }, "وَّل"))
        XCTAssertEqual(process("123") { $0.mixedPriority = .secondary }, "123")
        XCTAssertFalse(process("مر\u{200C}حبا بكم").unicodeScalars.contains("\u{200C}"))
        XCTAssertEqual(process("\u{200C}", diacritize: false), "مَانِعُ ٱلْوَصْل")
        XCTAssertEqual(process("ـ", diacritize: false), "تَطْوِيل")
        XCTAssertFalse(process("مـحـمـد رسول الله").unicodeScalars.contains("\u{0640}"))
    }

    /// 58732a5 (L-23): a lone letter keeps its authored vowel.
    func testLoneLetter() {
        XCTAssertTrue(process("بَّ").unicodeScalars.contains("\u{064E}"))
        XCTAssertTrue(process("بَّ") { $0.shortTextBarq = true; $0.diacritizer = .rawiBarq }.unicodeScalars.contains("\u{064E}"))
    }

    /// d46aa2e (O-09): fewer than 8 Arabic words go to Barq when Rawi or Rawi + Barq is chosen, and only then.
    func testShortTextBackend() throws {
        XCTAssertEqual(Tashkeel.arabicWordCount("كتبت", atLeast: 8), 1)
        XCTAssertEqual(Tashkeel.arabicWordCount("الواجب كتبت", atLeast: 8), 2)
        XCTAssertEqual(Tashkeel.arabicWordCount("ذهب الولد إلى المدرسة صباحا ثم عاد مساء", atLeast: 8), 8)
        XCTAssertEqual(Tashkeel.arabicWordCount("كَتَبَ", atLeast: 8), 0, "a mark ends a run, as in [\\u0621-\\u064A]{2,}")
        let rawi = try XCTUnwrap(TashkeelTests.rawi), barq = try XCTUnwrap(TashkeelTests.barq)
        let one = "كتبت"
        XCTAssertEqual(Tashkeel.diacritizeStrict(one, backend: rawi, shortTextBackend: { barq }),
                       Tashkeel.diacritizeStrict(one, backend: barq), "one word to Barq")
        let eight = "ذهب الولد إلى المدرسة صباحا ثم عاد مساء"
        XCTAssertEqual(Tashkeel.diacritizeStrict(eight, backend: rawi, shortTextBackend: { barq }),
                       Tashkeel.diacritizeStrict(eight, backend: rawi), "8 words stay with Rawi")
        // Barq chosen stays Barq, and the rule can be turned off
        var o = ArabicPipeline.Options()
        o.diacritizer = .barq
        XCTAssertEqual(PipelineTests.pipeline.process(one, options: o), process(one) { $0.diacritizer = .barq })
    }

    /// The cancel callback reaches the diacritizer (22e7ec9).
    func testCancelIsPolled() {
        var polls = 0
        var o = ArabicPipeline.Options()
        o.diacritizer = .rawi
        _ = PipelineTests.pipeline.process("هذه جملة أولى. وهذه جملة ثانية. وهذه ثالثة.", options: o,
                                           isCancelled: { polls += 1; return false })
        XCTAssertGreaterThan(polls, 0)
    }
}

final class V22DriverTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        FrPrep.setResources(PipelineTests.resources.appendingPathComponent("Text"))   // fr_h_aspire.txt
    }

    var homographs: EnHomographs { PipelineTests.pipeline.englishHomographs }

    func testEnglish() throws {
        try Golden.checkJSON("en_prep.prepare.v22") { (try? EnPrep.prepareChecked($0)) ?? Golden.Raised() }
        try Golden.check("driver.en.english_v22") { Segmentation.en($0) }
        try Golden.check("driver.en_homographs.english_v22") { Segmentation.en($0, homographs: self.homographs) }
        // an American voice: month first (db5df14)
        try Golden.check("driver.en_us.english_v22") { Segmentation.en($0, homographs: self.homographs, dayFirst: false) }
        try Golden.check("driver.en_bilingual.english_v22") { Segmentation.enBilingual($0, homographs: self.homographs) }
        try Golden.check("driver.caps_words.english_v22", Segmentation.capsWords)
    }

    func testFrench() throws {
        try Golden.checkJSON("fr_prep.prepare.v22") { FrPrep.prepareChecked($0) ?? Golden.Raised() }
        try Golden.check("driver.fr.french_v22", Segmentation.fr)
    }

    /// tests/test_french.py (e4ce02c): liaison and the verb aliases.
    func testFrenchLiaison() {
        for (text, want) in [("les amis", "les \u{203F}zamis"), ("les haras", "les haras"), ("les héros", "les héros"),
                             ("A-t-elle fini ?", "A-t-elle fini ?"), ("Dit-il.", "Dit-\u{203F}til."),
                             ("Nous mentions la date.", "Nous mentions la date."),
                             ("Ils président le comité.", "Ils présidentvb le comité.")] {
            XCTAssertEqual(FrPrep.prepare(text), want, text)
        }
        XCTAssertGreaterThan(FrPrep.hAspire().count, 1600)
        XCTAssertTrue(FrPrep.hAspire().contains("haras"))
        for gone in ["convergent", "mentions", "intentions", "exceptions", "éditions"] {
            XCTAssertFalse(FrPrep.entVerbs.contains(gone) || FrPrep.tionsVerbs.contains(gone), gone)
        }
    }

    func testBilingual() throws {
        try Golden.check("driver.en_bilingual.bilingual_v22") { Segmentation.enBilingual($0, homographs: self.homographs) }
        try Golden.check("driver.caps_words.bilingual_v22", Segmentation.capsWords)
        let p = PipelineTests.pipeline
        var o = ArabicPipeline.Options()
        o.longRunBreaks = true
        try Golden.checkJSON("driver.bilingual.bilingual_v22") { line in
            Segmentation.splitByScript(p.process(line, options: o)).map {
                [$0.isArabic, $0.isArabic ? $0.text : Segmentation.enBilingual($0.text, homographs: self.homographs)] as [Any]
            }
        }
    }

    enum Piece: Equatable { case text(String), char(Bool) }

    static func pieces(_ line: String) -> [Piece] {
        line.pySplit("\t").map { $0 == "<char on>" ? .char(true) : $0 == "<char off>" ? .char(false) : .text($0) }
    }

    static func attach(_ seq: [Piece], arabicFirst: Bool = false) -> [Piece] {
        Segmentation.attachLoneNumbers(seq, arabicFirst: arabicFirst,
                                       text: { if case .text(let t) = $0 { return t } else { return nil } },
                                       characterMode: { if case .char(let on) = $0 { return on } else { return nil } },
                                       make: { .text($0) })
    }

    static func plain(_ seq: [Piece]) -> [Any] {
        seq.map { p -> Any in
            switch p {
            case .text(let t): return t
            case .char(let on): return on ? "<char on>" : "<char off>"
            }
        }
    }

    /// `_attach_lone_numbers` (a67b1f5, issue #3).
    func testListNumbers() throws {
        try Golden.checkJSON("driver.attach_lone_numbers.sequences_v22") { Self.plain(Self.attach(Self.pieces($0))) }
        try Golden.checkJSON("driver.attach_lone_numbers_arabic_first.sequences_v22") {
            Self.plain(Self.attach(Self.pieces($0), arabicFirst: true))
        }
        // the cases of tests/test_arabic.py
        XCTAssertEqual(Self.attach([.text("list"), .text("1. "), .text("Open the file menu."), .text(" Next.")]),
                       [.text("list"), .text("1. Open the file menu."), .text(" Next.")])
        XCTAssertEqual(Self.attach([.text("1. "), .text("افتح الملف")]), [.text("1. "), .text("افتح الملف")])
        XCTAssertEqual(Self.attach([.text("1. "), .text("Open")], arabicFirst: true), [.text("1. "), .text("Open")])
        XCTAssertEqual(Array(Self.attach([.char(true), .text("1"), .text("a")]).dropFirst()), [.text("1"), .text("a")])
    }
}
