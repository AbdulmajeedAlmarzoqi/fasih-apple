import XCTest
@testable import FasihText
import FasihTextSupport

/// Fasih 2.23's "Longest piece of a sentence" (upstream 7c0ef2f, bfc7d59): `_sentences` cuts a sentence longer than the
/// user's limit (0: none) at a sentence end, a comma or a space, with `_sentence_groups(piece, size=max(50, limit // 2),
/// most=limit)`. Checked against upstream's own function on long sentences (Tools/golden/make_goldens.sh).
final class PieceLimitTests: XCTestCase {
    static func same(_ a: [String], _ b: [String]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { $0.unicodeScalars.elementsEqual($1.unicodeScalars) }
    }

    func testSentencesAtEachLimit() throws {
        for limit in [0, 100, 400] {
            let cases = try Golden.load("driver.sentences.limit\(limit).v223")
            XCTAssertGreaterThan(cases.count, 250)
            var bad = 0
            for c in cases {
                let want = c.output as! [String]
                let got = Segmentation.sentences(c.input, limit: limit)
                if !Self.same(got, want) {
                    bad += 1
                    if bad <= 3 { XCTFail("limit \(limit): \(c.input.prefix(60))… gives \(got.map(\.count)), want \(want.map(\.count))") }
                }
            }
            XCTAssertEqual(bad, 0, "limit \(limit)")
        }
    }

    /// 400 is what the voices were given before the setting: the default, with the same pieces as before.
    func testFourHundredIsTheDefault() throws {
        XCTAssertEqual(Segmentation.defaultPieceLimit, 400)
        for c in try Golden.load("driver.sentences.limit400.v223") {
            XCTAssertTrue(Self.same(Segmentation.sentences(c.input), c.output as! [String]))
        }
        for c in try Golden.load("driver.sentences") {
            XCTAssertTrue(Self.same(Segmentation.sentences(c.input, limit: 400), c.output as! [String]), c.input)
        }
    }

    /// Whatever the limit, the pieces are the text; none is longer than the limit; 0 leaves every sentence whole.
    func testPiecesAreTheText() throws {
        let text = (try Golden.load("driver.sentences.limit0.v223")).map(\.input).joined(separator: " ")
        let whole = Segmentation.sentences(text, limit: 0)
        XCTAssertEqual(whole.joined(), text)
        for limit in [50, 100, 250, 400, 1000, 4000] {
            let pieces = Segmentation.sentences(text, limit: limit)
            XCTAssertEqual(pieces.joined(), text, "limit \(limit)")
            XCTAssertLessThanOrEqual(pieces.map(\.pyLen).max() ?? 0, limit, "limit \(limit)")
            XCTAssertGreaterThanOrEqual(pieces.count, whole.count, "limit \(limit)")
        }
        // upstream's case (tests/test_phonon.py): two hundred words in one sentence, then a second one (long enough not
        // to join it: a piece under 25 characters does)
        let long = String(repeating: "كلمة ", count: 200) + "نهاية.", second = "وهذه جملة ثانية طويلة بما يكفي."
        XCTAssertEqual(Segmentation.sentences(long + " " + second, limit: 0), [long + " ", second])
        XCTAssertEqual(Segmentation.sentences(long, limit: 400).map(\.pyLen), [400, 400, 206])
    }
}
