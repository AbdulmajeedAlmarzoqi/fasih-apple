import FasihTextSupport
import XCTest
@testable import FasihText

/// Fasih 3.0's review (upstream 7255e18), in 3.0.1: words written without their hamza, the vowelled check on the text as
/// typed, a madda on a long alif, times with AM or PM and temperatures after Arabic, dates year first and in the American
/// order, titles at a line's start, and sentences that end with a number. Against the original Python
/// (Tests/Corpus/*_v301.txt; FasihClarityTests has ar_textnorm's own corpus).
final class V301PipelineTests: XCTestCase {
    func run(_ golden: String, _ change: (inout ArabicPipeline.Options) -> Void = { _ in }) throws {
        var o = ArabicPipeline.Options()
        o.diacritizer = .rawi           // ref.py's default
        change(&o)
        let p = PipelineTests.pipeline
        try Golden.check(golden) { p.process($0, options: o) }
    }

    func testRawi() throws { try run("pipeline_v301_rawi") }
    func testRawiBarq() throws { try run("pipeline_v301_rawi_barq") { $0.diacritizer = .rawiBarq } }
    func testBarq() throws { try run("pipeline_v301_barq") { $0.diacritizer = .barq } }
    func testFullCase() throws { try run("pipeline_v301_fullcase") { $0.fullCase = true } }
    func testNoPause() throws { try run("pipeline_v301_nowaqf") { $0.pausalEnding = false } }
    func testMixedArabic() throws { try run("pipeline_v301_mixed_arabic") { $0.mixedPriority = .arabic } }
    func testMixedSecondary() throws { try run("pipeline_v301_mixed_secondary") { $0.mixedPriority = .secondary } }
    func testQuran() throws { try run("pipeline_v301_quran") }
    func testQuranProofreading() throws { try run("pipeline_v301_quran_proofing") { $0.proofreading = true } }
}

final class V301TextTests: XCTestCase {
    func assertSame(_ got: String, _ want: String, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(Golden.same(got, want), "\(what): got «\(got)», want «\(want)»", file: file, line: line)
    }

    /// tests/test_arabic.py: the article and the closed wasl list join, a sukun before them takes its helping vowel; an
    /// alif written without its hamza gets the hamza back where the word is known or vowelled.
    func testWordsWrittenWithoutTheirHamza() throws {
        for (src, want) in [("مِنْ الصَّبْرِ", "مِنَ ٱلصَّبْرِ"), ("قال ابن خلدون", "قال ٱبن خلدون"), ("ثُمَّ اكْتُبْ", "ثُمَّ ٱكْتُبْ"),
                            ("فِي البَيْتِ", "فِ ٱلبَيْتِ"), ("قَالَ انَا احْمَد", "قَالَ أنَا أحْمَد"), ("ذهبت الى البيت", "ذهبت إلى ٱلبيت"),
                            ("قَالَ اِلَى", "قَالَ إِلَى"), ("قَالَ اَكْتُبُ", "قَالَ أَكْتُبُ"), ("انا هنا", "أنا هنا"),
                            ("وَهُوَ ٱلرَّحِيمُ", "وَهُوَ ٱلرَّحِيمُ"), ("رأيت اخر يوم", "رأيت آخر يوم")] {
            assertSame(ArPrep.markWasl(src), want, src)
        }
        try Golden.check("ar_prep.mark_wasl.v301", ArPrep.markWasl)
    }

    /// A madda on a long alif only lengthens it; at a word's start the alif with madda is آ.
    func testMaddaOnALongAlif() throws {
        for (src, want) in [("ٱلسَّمَا\u{0653}ءِ", "ٱلسَّمَاءِ"), ("ٱلضَّا\u{0653}لِّينَ", "ٱلضَّالِّينَ"), ("جَا\u{0653}ءَ", "جَاءَ"),
                            ("ا\u{0653}لْ", "آلْ"), ("أُو۟لَٰٓئِكَ", "أُلَائِكَ")] {
            assertSame(ArabicPipeline.uthmani(src), want, src)
        }
        try Golden.check("arabic_pipeline._uthmani.v301") { ArabicPipeline.uthmani($0) }
    }

    /// A sentence that ends with a number ends there, in Arabic and English; an ordinal before a small letter or a month
    /// still does not end one.
    func testSentencesThatEndWithANumber() throws {
        for (text, count) in [("Bu bina Osmanlı döneminde yapıldı ve 21. yüzyılın başında onarıldı.", 1),
                              ("Am 3. Oktober 1990 kam er nach einer langen Reise endlich heim.", 1),
                              ("بنى أهل القرية المدرسة القديمة عام 1990. ثم عاد إلى البيت بعد ذلك بسنين.", 2),
                              ("He waited beside the old school, at item 4. Then he went home quietly.", 2),
                              ("هذه جملة أولى طويلة بما يكفي. وهذه جملة ثانية طويلة أيضا.", 2)] {
            XCTAssertEqual(Segmentation.sentences(text).count, count, text)
        }
        try Golden.checkJSON("driver.sentences.v301") { Segmentation.sentences($0) }
        try Golden.checkJSON("driver.sentence_groups.v301") { Segmentation.sentenceGroups($0) }
    }
}
