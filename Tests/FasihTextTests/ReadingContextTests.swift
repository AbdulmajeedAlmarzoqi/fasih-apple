import XCTest
@testable import FasihText

/// A Roman numeral following an Arabic word belongs to that word's voice.
/// A page of chapter headings must retain the same behavior at every offset.
final class ReadingContextTests: XCTestCase {
    func testRepeatedHeadingsAfterMixedWhitespace() {
        let text = String(repeating: "📗 الفصل\u{00A0}\t IV؛ البابُ\n XII، ", count: 1_500)
        let (hidden, held) = ArabicPipeline.protect(text, mode: .auto)
        XCTAssertTrue(held.isEmpty)
        XCTAssertEqual(hidden, text)
    }

    func testEnglishAndNonRomanIslandsStayProtected() {
        let text = "IV؛ الفصل IV؛ الفصل NVDA؛ الفصل: XI"
        let (hidden, held) = ArabicPipeline.protect(text, mode: .auto)
        XCTAssertEqual(held, ["IV", "NVDA", "XI"])
        XCTAssertEqual(ArabicPipeline.unprotect(hidden, held), text)
    }
}
