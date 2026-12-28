import XCTest
@testable import FasihText

/// Fasih 3.1 through 3.2 (05e45a5), checked against the original Python. The corpora include
/// the tests of the Arabic, English and French front ends and inputs seen in mixed text.
final class V32PipelineTests: XCTestCase {
    private func compare(_ name: String, markNumbers: Bool = false, _ change: (inout ArabicPipeline.Options) -> Void = { _ in }) throws {
        var options = ArabicPipeline.Options()
        options.diacritizer = .rawi
        change(&options)
        let pipeline = PipelineTests.pipeline
        try Golden.check("pipeline_v32_" + name) { pipeline.process($0, options: options, markNumbers: markNumbers) }
    }

    func testArabic() throws {
        try compare("rawi")
        try compare("rawi_barq") { $0.diacritizer = .rawiBarq }
        try compare("barq") { $0.diacritizer = .barq }
        try Golden.check("arabic_pipeline._hidden_a.v32", ArabicPipeline.hiddenA)
        try Golden.check("ar_prep.mark_wasl.v32", ArPrep.markWasl)
    }

    func testQuran() throws {
        try Golden.check("arabic_pipeline._uthmani.v32", ArabicPipeline.uthmani)
        try compare("quran")
        try compare("proofing") { $0.proofreading = true }
        try compare("standard") { $0.standardSpelling = true }
    }

    func testKeepWritten() {
        XCTAssertTrue(Golden.same(QuranPrep.keepWritten("كِتَابٌ مُبِينٌ", "كِتَابٌ مُبِيَّنٌ"), "كِتَابٌ مُبِينٌ"))
        XCTAssertTrue(Golden.same(QuranPrep.keepWritten("ثُمّ قال", "ثُمَّ قَالَ"), "ثُمَّ قَالَ"))
        XCTAssertTrue(Golden.same(QuranPrep.keepWritten("إِنْ جاء (زيد)", "إِنَّ جَاءَ زَيْدٌ"), "إِنْ جَاءَ زَيْدٌ"))
    }

    func testStopInRawiDoesNotAffectTheNextRequest() throws {
        let rawi = try XCTUnwrap(TashkeelTests.rawi)
        let text = String(repeating: "هذا نص طويل يقرأه فصيح مع التشكيل ", count: 8)
        let expected = rawi.diacritize(text)
        XCTAssertNotEqual(expected, text)
        for engine in [rawi, try XCTUnwrap(V21TashkeelTests.hybrid)] {
            var polls = 0
            let stopped = engine.diacritize(text) {
                polls += 1
                return polls == 4
            }
            XCTAssertEqual(stopped, text)
            XCTAssertEqual(polls, 4)
            XCTAssertNotEqual(engine.diacritize(text), text)
        }
        XCTAssertEqual(rawi.diacritize(text), expected)
    }

    func testNumbersVoice() throws {
        try compare("secondary", markNumbers: true) { $0.numbersVoice = .secondary }
        try compare("auto", markNumbers: true) { $0.mixedPriority = .secondary }
        let pipeline = PipelineTests.pipeline
        var options = ArabicPipeline.Options()
        options.mixedPriority = .secondary
        options.numbersVoice = .primary
        XCTAssertEqual(options.effectiveNumbersVoice, .primary)
        let text = "الغرفة 5"
        XCTAssertFalse(pipeline.process(text, options: options, markNumbers: true).contains("5"))
        options.numbersVoice = .secondary
        XCTAssertFalse(pipeline.process(text, options: options).contains(ArabicPipeline.numOn))
        XCTAssertEqual(pipeline.process("5", options: options, markNumbers: true), ArabicPipeline.numOn + "5" + ArabicPipeline.numOff)
    }

    /// Regression cases from test_number_voice.py. A number of any length is one run, not
    /// thousands of partial matches. Test the recognition steps before synthesizing words.
    func testLongNumberRuns() {
        let digits = String(repeating: "1", count: 30_000)
        let dotted = String(repeating: "1.", count: 15_000)
        for text in ["ن " + digits, "ن " + dotted + "س", "5" + String(repeating: " ", count: 30_000) + "!",
                     String(repeating: "-", count: 30_000)] {
            let (hidden, held) = ArabicPipeline.protect(text, mode: .auto, markNumbers: true, voice: .secondary)
            let restored = ArabicPipeline.unprotect(hidden, held)
                .replacingOccurrences(of: ArabicPipeline.numOn, with: "")
                .replacingOccurrences(of: ArabicPipeline.numOff, with: "")
            XCTAssertTrue(restored == text)
            XCTAssertLessThanOrEqual(held.count, 1)
            XCTAssertNil(ArabicPipeline.unitAfterNumber.search(text))
            XCTAssertNil(ArabicPipeline.clockArabic.search(text))
        }
        let domain = String(repeating: "a.", count: 1_000) + "org"
        XCTAssertEqual(EnPrep.rxDomain.fullmatch(domain)?.value, domain)
        XCTAssertNil(EnPrep.rxDomain.search(domain + ".invalid"))
    }

    func testUserPronunciationPrecedesSymbolLanguage() {
        let pipeline = ArabicPipeline(textResources: PipelineTests.resources.appendingPathComponent("Text"),
                                      models: PipelineTests.resources.appendingPathComponent("Models"))
        pipeline.setUserDictionary([("@", "عند")])
        XCTAssertTrue(pipeline.hasUserPronunciation("@"))
        XCTAssertFalse(pipeline.hasUserPronunciation("."))
    }

    func testEnglish() throws {
        let model = PipelineTests.pipeline.englishHomographs
        try Golden.check("driver.en.english_v32") { Segmentation.en($0) }
        try Golden.check("driver.en_homographs.english_v32") { Segmentation.en($0, homographs: model) }
        try Golden.check("driver.en_us.english_v32") { Segmentation.en($0, homographs: model, dayFirst: false) }
        try Golden.check("driver.en_bilingual.english_v32") { Segmentation.enBilingual($0, homographs: model) }
    }

    func testFrench() throws {
        FrPrep.setResources(PipelineTests.resources.appendingPathComponent("Text"))
        try Golden.check("driver.fr.french_v32", Segmentation.fr)
    }

    func testLetterNamesAndBilingualNumbers() {
        XCTAssertEqual(Segmentation.letterIn("e", language: "fr-FR"), "euh")
        XCTAssertEqual(Segmentation.letterIn("W", language: "de"), "we")
        XCTAssertEqual(Segmentation.letterIn("W", language: "es"), "uve doble")
        XCTAssertEqual(Segmentation.letterIn("e", language: "en-US"), "ee")
        XCTAssertEqual(Segmentation.letterIn("Z", language: "xx"), "Z")
        XCTAssertEqual(Segmentation.enTiny("3 files"), "three files")
        XCTAssertEqual(Segmentation.enTiny("5 GB"), "five gigabytes")
        XCTAssertEqual(Segmentation.enTiny("les 3 fichiers", french: true), "les trois fichiers")
    }
}
