import XCTest
@testable import FasihText

final class SegmentationTests: XCTestCase {
    func testSplitByScript() throws {
        var bad = 0
        for c in try Golden.load("driver.split") {
            let want = (c.output as! [[Any]]).map { Segmentation.Run(isArabic: $0[0] as! Bool, text: $0[1] as! String) }
            let got = Segmentation.splitByScript(c.input)
            if got != want { bad += 1; print("split differs:", c.input, got, want) }
        }
        XCTAssertEqual(bad, 0)
    }

    func testSentences() throws {
        var bad = 0
        for c in try Golden.load("driver.sentences") {
            let want = c.output as! [String]
            let got = Segmentation.sentences(c.input)
            if got != want { bad += 1; print("sentences differ:", c.input.debugDescription, got, want) }
        }
        XCTAssertEqual(bad, 0)
    }

    func testLongTextGroups() {
        let text = String(repeating: "هذه جملة طويلة جدا، تتكرر كثيرا بلا نقطة ", count: 40)
        let parts = Segmentation.sentences(text)
        XCTAssertEqual(parts.joined(), text)
        XCTAssertTrue(parts.count > 1)
    }

    func testLatin() throws { try Golden.check("driver.latin", LatinTransliteration.toArabic) }
}
