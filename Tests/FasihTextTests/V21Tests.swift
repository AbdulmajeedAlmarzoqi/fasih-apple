import XCTest
import FasihTextSupport
@testable import FasihText

/// Fasih 2.1's text changes against the original Python: Rawi + Barq, the Qur'an's Uthmani
/// marks, fixed words, pauses in long sentences, written case endings, wasl at the start of
/// speech, no silent sentences, and the English, French and bilingual front ends
/// (Tests/Corpus/{quran,arabic_v21,english,french_v21,bilingual}.txt).
final class V21PipelineTests: XCTestCase {
    func run(_ golden: String, diacritize: Bool = true, _ change: (inout ArabicPipeline.Options) -> Void) throws {
        var o = ArabicPipeline.Options()
        change(&o)
        let p = PipelineTests.pipeline
        try Golden.check(golden) { p.process($0, diacritize: diacritize, options: o) }
    }

    func testDefaultIsRawiBarq() {
        XCTAssertEqual(ArabicPipeline.Options().diacritizer, .rawiBarq)
        XCTAssertEqual(DiacritizerKind(rawValue: "rawi_barq"), .rawiBarq)
        XCTAssertEqual(PipelineTests.pipeline.backend(.rawiBarq)?.id, "rawi_barq")
    }

    func testRawiBarq() throws { try run("pipeline_rawi_barq") { $0.diacritizer = .rawiBarq } }
    func testV21Rawi() throws { try run("pipeline_v21_rawi") { $0.diacritizer = .rawi } }
    func testV21Barq() throws { try run("pipeline_v21_barq") { $0.diacritizer = .barq } }
    func testV21RawiBarq() throws { try run("pipeline_v21_rawi_barq") { $0.diacritizer = .rawiBarq } }
    /// `long_run_breaks`, which the driver sets for bilingual voices: a pause in every stretch of
    /// more than 14 words without punctuation (ALL and arabic_v21.txt).
    func testLongRunBreaks() throws { try run("pipeline_long_run_breaks") { $0.diacritizer = .rawi; $0.longRunBreaks = true } }
    func testV21FullCase() throws { try run("pipeline_v21_fullcase") { $0.diacritizer = .rawi; $0.fullCase = true } }
    func testV21NoWaqf() throws { try run("pipeline_v21_nowaqf") { $0.diacritizer = .rawi; $0.pausalEnding = false } }
    func testV21Khaled() throws { try run("pipeline_v21_khaled") { $0.diacritizer = .rawi; $0.loneAlifTanween = true } }
    func testCharactersKhaled() throws {
        try run("pipeline_chars_khaled", diacritize: false) { $0.diacritizer = .rawi; $0.loneAlifTanween = true }
    }

    func testRawiBarqSpeed() throws {
        let p = PipelineTests.pipeline
        var o = ArabicPipeline.Options()
        o.diacritizer = .rawiBarq
        _ = p.process("تهيئة", options: o)
        let text = "أعلنت وزارة الصحة اليوم عن تسجيل 1234 إصابة جديدة بالفيروس، فيما تعافى 567 شخصا خلال الأربع والعشرين ساعة الماضية."
        measure { _ = p.process(text + String(Int.random(in: 0...99)), options: o) }
    }
}

final class V21TashkeelTests: XCTestCase {
    static let hybrid: RawiDiacritizer? = {
        guard let r = TashkeelTests.rawi, let b = TashkeelTests.barq else { return nil }
        return RawiDiacritizer(hybridOf: r, partner: b)
    }()

    /// 2.2: fewer than 8 Arabic words go to Barq (`_short_text_backend`), unless the rule is off.
    func testDiacritizeStrictRawiBarq() throws {
        let h = try XCTUnwrap(Self.hybrid), barq = try XCTUnwrap(TashkeelTests.barq)
        try Golden.check("ar_tashkeel.diacritize_strict.rawi_barq") { Tashkeel.diacritizeStrict($0, backend: h, shortTextBackend: { barq }) }
        try Golden.check("ar_tashkeel.diacritize_strict.rawi_barq.no_short_barq") { Tashkeel.diacritizeStrict($0, backend: h) }
    }

    func testDiacritizeStrictRawiBarqV21() throws {
        let h = try XCTUnwrap(Self.hybrid), barq = try XCTUnwrap(TashkeelTests.barq)
        try Golden.check("ar_tashkeel.diacritize_strict.rawi_barq.v21") { Tashkeel.diacritizeStrict($0, backend: h, shortTextBackend: { barq }) }
    }

    /// Rawi's confidence: one value per character, and the same classes as without it.
    func testConfidenceKeepsClasses() throws {
        let r = try XCTUnwrap(TashkeelTests.rawi)
        let ids = r.encode(Tashkeel.strip("ذهب الولد إلى المدرسة في الصباح".nfd))
        let plain = try XCTUnwrap(r.classes(ids))
        let (cls, conf) = try XCTUnwrap(r.classesWithConfidence(ids))
        XCTAssertEqual(cls, plain)
        XCTAssertEqual(conf.count, ids.count)
        XCTAssertTrue(conf.allSatisfy { $0 >= 0 && $0 <= 1 })
    }
}

final class V21StageTests: XCTestCase {
    func testUthmani() throws { try Golden.check("arabic_pipeline._uthmani.quran", ArabicPipeline.uthmani) }
    func testFixedWords() throws {
        let p = PipelineTests.pipeline
        try Golden.check("arabic_pipeline._fixed_words.v21") { p.fixedWords($0) }
    }
    func testPhraseBreaks() throws {
        let p = PipelineTests.pipeline
        try Golden.check("arabic_pipeline._phrase_breaks.v21") { p.phraseBreaks($0) }
    }
    func testPhraseBreaksRules() throws {
        try Golden.check("arabic_pipeline._phrase_breaks_rules.v21", ArabicPipeline.phraseBreaksRules)
    }
    func testEngineSafe() throws { try Golden.check("arabic_pipeline._engine_safe.v21", ArabicPipeline.engineSafe) }
    func testMarkWasl() throws { try Golden.check("ar_prep.mark_wasl.v21", ArPrep.markWasl) }

    func testPySum() {
        // Python 3.12+ sums floats with Neumaier's compensation: 0.1 + 0.2 + 0.3 is 0.6 there
        XCTAssertEqual(ArabicPipeline.pySum([0.1, 0.2, 0.3]), 0.6)
        XCTAssertEqual(ArabicPipeline.pySum([1e100, 1.0, -1e100]), 1.0)
    }

    func testPauseModelLoads() throws {
        let m = try XCTUnwrap(PipelineTests.pipeline.pauseModel())
        XCTAssertEqual(m.bias, -2.725)
        XCTAssertEqual(m.w.count, 63822)
        XCTAssertEqual(m.w["w=عن"], -2.291)
    }
}

final class V21DriverTests: XCTestCase {
    func testEngineTidy() throws { try Golden.check("driver.engine_tidy.v21", Segmentation.engineTidy) }
    func testSay() throws { try Golden.check("driver.say.v21") { Segmentation.messageTexts([$0])[0] } }

    func testSentenceGroups() throws {
        try Golden.checkJSON("driver.sentence_groups") { Segmentation.sentenceGroups($0) }
    }

    func testLeadingPunctuationIsFast() {
        // the Python regex backtracks exponentially here (seconds for 30 dots); this must not
        let text = String(repeating: ".", count: 2000) + "a"
        let start = Date()
        XCTAssertEqual(Segmentation.engineTidy(text), text)
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.5)
    }

    // English
    func testEnPrep() throws {
        try Golden.checkJSON("en_prep.prepare") { (try? EnPrep.prepareChecked($0)) ?? Golden.Raised() }
    }
    func testEnHomographs() throws {
        let h = EnHomographs(resources: PipelineTests.resources.appendingPathComponent("Text"))
        XCTAssertFalse(h.keys.isEmpty)
        try Golden.check("en_homographs.disambiguate") { h.disambiguate($0) }
    }
    func testDriverEn() throws { try Golden.check("driver.en.english") { Segmentation.en($0) } }
    func testDriverEnHomographs() throws {
        let h = PipelineTests.pipeline.englishHomographs
        try Golden.check("driver.en_homographs.english") { Segmentation.en($0, homographs: h) }
    }
    /// (2.2: a bilingual voice's English has the homograph keys)
    func testDriverEnBilingualEnglish() throws {
        let h = PipelineTests.pipeline.englishHomographs
        try Golden.check("driver.en_bilingual.english") { Segmentation.enBilingual($0, homographs: h) }
    }

    // French
    override class func setUp() {
        super.setUp()
        FrPrep.setResources(PipelineTests.resources.appendingPathComponent("Text"))   // fr_h_aspire.txt
    }

    func testFrPrep() throws {
        try Golden.checkJSON("fr_prep.prepare.v21") { FrPrep.prepareChecked($0) ?? Golden.Raised() }
    }
    func testDriverFr() throws { try Golden.check("driver.fr.french_v21", Segmentation.fr) }
    func testFrenchLetterNames() throws {
        try Golden.check("driver.fr_letter.french_v21") { line in
            let one = line.pyStrip
            return one.pyLen == 1 ? FrPrep.letterName(one) : nil
        }
    }

    // bilingual voices
    func testEnBilingual() throws {
        let h = PipelineTests.pipeline.englishHomographs
        try Golden.check("driver.en_bilingual.bilingual") { Segmentation.enBilingual($0, homographs: h) }
    }
    func testEnSpellVowelless() throws { try Golden.check("driver.en_spell_vowelless.bilingual", Segmentation.enSpellVowelless) }
    func testEnBilingualBreaks() throws {
        try Golden.check("driver.en_bilingual_breaks.bilingual") { Segmentation.enBilingualBreaks($0) }
    }
    func testEnglishLetters() throws { try Golden.check("driver.en_letters.bilingual", Segmentation.englishLetters) }
    func testSplitBilingual() throws {
        try Golden.checkJSON("driver.split.bilingual") { line in
            Segmentation.splitByScript(line).map { [$0.isArabic, $0.text] as [Any] }
        }
    }
    /// A whole line as a bilingual voice is given it: the pipeline (Rawi + Barq, with
    /// `long_run_breaks`), the script split, and `_en_bilingual` on the Latin runs.
    func testBilingualLine() throws {
        let p = PipelineTests.pipeline
        var o = ArabicPipeline.Options()
        o.longRunBreaks = true
        try Golden.checkJSON("driver.bilingual.bilingual") { line in
            Segmentation.splitByScript(p.process(line, options: o)).map {
                [$0.isArabic, $0.isArabic ? $0.text : Segmentation.enBilingual($0.text, homographs: p.englishHomographs)] as [Any]
            }
        }
    }

    func testNumberWords() throws {
        XCTAssertEqual(try EnPrep.words(0), "zero")
        XCTAssertEqual(try EnPrep.words(999_999), "nine hundred ninety-nine thousand nine hundred ninety-nine")
        XCTAssertEqual(try EnPrep.words(1_000_000), "one million")
        XCTAssertEqual(try EnPrep.words(-15), "five")
        XCTAssertThrowsError(try EnPrep.words(-21))
        XCTAssertEqual(try EnPrep.words(digits: "12345678901234567890"),
                       "twelve million three hundred forty-five thousand six hundred seventy-eight trillion "
                       + "nine hundred one billion two hundred thirty-four million five hundred sixty-seven thousand eight hundred ninety")
    }
}
