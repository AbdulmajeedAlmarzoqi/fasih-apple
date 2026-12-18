import XCTest
import FasihPBT
import FasihTextSupport
@testable import FasihText

/// The reading fixes upstream added to Fasih 2.23 after 8216663, in its audit (bf60fdb: df4bd10, 954851b, 91d217a,
/// 4c283bb and their tests, aaa331c), against the original Python (Tests/Corpus/*_v223_audit.txt): the name of God
/// keeping the case ending written on it and vowelled with every prefix (وَلِلَّه، فَلِلَّه، أَبِاللَّه، يَاللَّه، فَبِاللَّه),
/// joined عبد names split after و، ف، ب or ل, and ar_textnorm's numbers (amounts, an hour alone, phone numbers, long runs
/// of digits; FasihClarityTests has their own corpus) as the whole pipeline reads them.
final class V223AuditPipelineTests: XCTestCase {
    func run(_ golden: String, _ change: (inout ArabicPipeline.Options) -> Void = { _ in }) throws {
        var o = ArabicPipeline.Options()
        o.diacritizer = .rawi           // ref.py's default
        change(&o)
        let p = PipelineTests.pipeline
        try Golden.check(golden) { p.process($0, options: o) }
    }

    func testRawi() throws { try run("pipeline_v223_audit_rawi") }
    func testRawiBarq() throws { try run("pipeline_v223_audit_rawi_barq") { $0.diacritizer = .rawiBarq } }
    func testBarq() throws { try run("pipeline_v223_audit_barq") { $0.diacritizer = .barq } }
    func testFullCase() throws { try run("pipeline_v223_audit_fullcase") { $0.fullCase = true } }
    func testNoPause() throws { try run("pipeline_v223_audit_nowaqf") { $0.pausalEnding = false } }
    func testProofreading() throws { try run("pipeline_v223_audit_proofing") { $0.proofreading = true } }
}

final class V223AuditTextTests: XCTestCase {
    func assertSame(_ got: String, _ want: String, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(Golden.same(got, want), "\(what): got «\(got)», want «\(want)»", file: file, line: line)
    }

    /// ar_g2p (954851b): only the name's own marks are set, the case ending written on the ha is kept, a prefix keeps
    /// its written vowel or gets its usual one, and لله، ولله، فلله، أبالله، يالله، فبالله are vowelled too.
    func testTheNameOfGod() throws {
        try Golden.check("ar_g2p._fix_allah_diacritics.v223_audit", G2P.fixAllahDiacritics)
        // tests/test_arabic.py (aaa331c), compared as it compares them (NFC: the order of a shadda and its vowel does not
        // matter to the voice), as Swift's == does
        for (src, want) in [("لله", "ل\u{0650}ل\u{064E}\u{0651}ه"), ("ولله", "و\u{064E}ل\u{0650}ل\u{064E}\u{0651}ه"),
                            ("الله\u{0650}", "الل\u{064E}\u{0651}ه\u{0650}"), ("أبالله", "أ\u{064E}ب\u{0650}\u{0671}لل\u{064E}\u{0651}ه"),
                            ("اللهم.", "الل\u{064E}\u{0651}ه\u{064F}م\u{064E}\u{0651}."), ("عبدالله", "عبدالله"),
                            ("الله،", "الل\u{064E}\u{0651}ه،")] {
            XCTAssertEqual(G2P.fixAllahDiacritics(src), want, src)
        }
        // and code point for code point, as the Python writes them (the shadda before its fatha)
        assertSame(G2P.fixAllahDiacritics("فبالله وتالله"),
                   "ف\u{064E}ب\u{0650}\u{0671}لل\u{0651}\u{064E}ه و\u{064E}ت\u{064E}\u{0671}لل\u{0651}\u{064E}ه", "two prefixes")
        assertSame(G2P.fixAllahDiacritics("ي\u{064E}ا الله\u{064F}"), "ي\u{064E}ا الل\u{0651}\u{064E}ه\u{064F}", "يا apart: the name alone")
        assertSame(G2P.fixAllahDiacritics("الله\u{064F}م\u{064E}\u{0651}"), "الل\u{0651}\u{064E}ه\u{064F}م\u{0651}\u{064E}",
                   "اللهم keeps its own ending")
        assertSame(G2P.fixAllahDiacritics("الل\u{0651}\u{0670}ه\u{0650}"), "الل\u{0651}\u{064E}\u{0670}ه\u{0650}",
                   "a written dagger alif stays")
        assertSame(G2P.fixAllahDiacritics("الله\u{0652} الله\u{0650}\u{0651}"), "الل\u{0651}\u{064E}ه الل\u{0651}\u{064E}ه\u{0650}",
                   "no sukun or shadda on the ha")
        assertSame(G2P.fixAllahDiacritics("الإله اللهو"), "الإله اللهو", "words merely holding the letters")
    }

    /// arabic_pipeline's `_ABD` (4c283bb): a joined عبد name is split after a joined و، ف، ب or ل too.
    func testJoinedAbdNames() {
        let split = { (s: String) in ArabicPipeline.abd.sub("\\1 ", s) }
        for (src, want) in [("عبدالله", "عبد الله"), ("وعبدالرحمن", "وعبد الرحمن"), ("فعبدالله", "فعبد الله"),
                            ("بعبدالعزيز", "بعبد العزيز"), ("لعبدالكريم", "لعبد الكريم"), ("مع عبدالرحمن", "مع عبد الرحمن"),
                            ("وعبداللطيف وعبدالسلام", "وعبد اللطيف وعبد السلام")] {
            assertSame(split(src), want, src)
        }
        // another letter before it, or two: one word, left alone
        for src in ["كعبدالله", "العبدالله", "وبعبدالله", "عبدال", "معبدالله"] {
            assertSame(split(src), src, src)
        }
    }
}
