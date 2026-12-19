import FasihTextSupport
import XCTest
@testable import FasihText

/// Fasih's changes after 3.0 (upstream 7c8177a), in 3.0.2, with the fix of Tools/reference/patches: letters standing alone
/// are named, a prefix joined to a Latin word or a quotation mark is not one of them and keeps its vowel, the word before a
/// Latin word is in its pausal form, الى and ألى are read إِلَى, a built-in phrase leaves its first word's case to the
/// sentence, and an ISO time stamp is read whole. Against the original Python (Tests/Corpus/*_v302.txt).
final class V302PipelineTests: XCTestCase {
    func run(_ golden: String, _ change: (inout ArabicPipeline.Options) -> Void = { _ in }) throws {
        var o = ArabicPipeline.Options()
        o.diacritizer = .rawi           // ref.py's default
        change(&o)
        let p = PipelineTests.pipeline
        try Golden.check(golden) { p.process($0, options: o) }
    }

    func testRawi() throws { try run("pipeline_v302_rawi") }
    func testRawiBarq() throws { try run("pipeline_v302_rawi_barq") { $0.diacritizer = .rawiBarq } }
    func testBarq() throws { try run("pipeline_v302_barq") { $0.diacritizer = .barq } }
    func testFullCase() throws { try run("pipeline_v302_fullcase") { $0.fullCase = true } }
    func testNoPause() throws { try run("pipeline_v302_nowaqf") { $0.pausalEnding = false } }
    func testMixedArabic() throws { try run("pipeline_v302_mixed_arabic") { $0.mixedPriority = .arabic } }
    func testMixedSecondary() throws { try run("pipeline_v302_mixed_secondary") { $0.mixedPriority = .secondary } }
}

final class V302TextTests: XCTestCase {
    func assertSame(_ got: String, _ want: String, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(Golden.same(got, want), "\(what): got «\(got)», want «\(want)»", file: file, line: line)
    }

    /// tests/test_arabic.py, and the cases reported with the fix (issue 32).
    func testLettersStandingAlone() {
        let pbt = PipelineTests.pipeline.pbt
        for (src, want) in [("ش.ق.ز", "شِين قَاف زَاي"), ("أشرطة أخطاء المحور ص", "أشرطة أخطاء المحور صَاد"), ("رمز (ص)", "رمز (صَاد)"),
                            ("اضغط ع ثم", "اضغط عَيْن ثم"), ("NVDA ش", "NVDA شِين"), ("الحرف ل", "الحرف لاَم"), ("و الله", "و الله"),
                            ("ب 50 ريال", "ب 50 ريال"), ("كتب", "كتب"), ("تع.مح", "تع.مح"), ("القراءة أ", "القراءة أَلِف"),
                            ("و\u{E000}", "و\u{E000}"), ("أرسلها ب\u{E000}", "أرسلها ب\u{E000}"), ("«نعم» و«لا»", "«نعم» و«لا»"),
                            ("\"نعم\" و\"لا\"", "\"نعم\" و\"لا\""), ("(أ) و(ب)", "(أَلِف) و(بَاء)"), ("نعم و/أو لا", "نعم و/أو لا"),
                            ("حرف \"ب\" هنا", "حرف \"بَاء\" هنا"), ("الخيار «ب»", "الخيار «بَاء»"), ("أ/ب/ج", "أَلِف/بَاء/جِيم")] {
            assertSame(ArabicPipeline.nameLoneLetters(src, nameOf: pbt.getSingleCharName), want, src)
        }
    }

    /// Only a whole word before a Latin word is pausal: a prefix keeps its vowel.
    func testTheWordBeforeALatinWord() throws {
        for (src, want) in [("الْقِرَاءَةُ بَاءٌ \u{E000} وَسِيلَةُ", "الْقِرَاءَةُ بَاء \u{E000} وَسِيلَة"), ("وَ\u{E000}", "وَ\u{E000}"),
                            ("وَبِ\u{E000}", "وَبِ\u{E000}"), ("بِ \u{E000}", "بِ \u{E000}"), ("\u{E000} وَ \u{E001}", "\u{E000} وَ \u{E001}"),
                            ("القِرَاءَةُ \u{E000}", "القِرَاءَة \u{E000}"), ("كِتَابِ \u{E000}", "كِتَاب \u{E000}")] {
            assertSame(ArPrep.pausalEnding(src), want, src)
        }
        try Golden.check("ar_prep.pausal_ending.v302", ArPrep.pausalEnding)
    }

    /// A vowel written on hamzat al-wasl in a recording script is not a hamza.
    func testWaslWrittenWithItsVowel() throws {
        try Golden.check("ar_prep.script_wasl.v302", ArPrep.scriptWasl)
        XCTAssertFalse(ArPrep.scriptWasl("قَالَ اُكْتُبْ").contains("أ"))
    }

    /// An ISO time stamp is taken whole, its seconds and time zone with it.
    func testTimeStamps() {
        for src in ["نشر في 2026-12-19T10:30", "آخر تحديث 2026-12-19T10:30:00Z من الخادم", "في 2026-12-19T10:30:00+03:00"] {
            let got = ArabicPipeline.arabicAttached(src)
            XCTAssertTrue(got.contains("19/12/2026 الساعة 10:30") && !got.contains("T"), got)
        }
    }
}
