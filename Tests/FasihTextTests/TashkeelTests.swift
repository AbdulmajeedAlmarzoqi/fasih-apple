import XCTest
import FasihTextSupport
@testable import FasihText

final class TashkeelTests: XCTestCase {
    static let models = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/Models")

    static let rawi = RawiDiacritizer(modelURL: models.appendingPathComponent("rawi_fasih.rawn"),
                                      vocabURL: models.appendingPathComponent("rawi_vocab.json"))
    static let barq = BarqDiacritizer(modelURL: models.appendingPathComponent("barq.tash"))

    func testModelsLoad() {
        XCTAssertNotNil(Self.rawi)
        XCTAssertNotNil(Self.barq)
    }

    /// Rawi chosen: since 2.2 a text of fewer than 8 Arabic words goes to Barq (the add-on's default).
    func testDiacritizeStrictRawi() throws {
        let rawi = try XCTUnwrap(Self.rawi), barq = try XCTUnwrap(Self.barq)
        try Golden.check("ar_tashkeel.diacritize_strict") { Tashkeel.diacritizeStrict($0, backend: rawi, shortTextBackend: { barq }) }
    }

    /// Rawi on short text too (`FASIH_SHORT_TEXT_BARQ=0`).
    func testDiacritizeStrictRawiWithoutShortTextRule() throws {
        let rawi = try XCTUnwrap(Self.rawi)
        try Golden.check("ar_tashkeel.diacritize_strict.no_short_barq") { Tashkeel.diacritizeStrict($0, backend: rawi) }
    }

    func testDiacritizeStrictBarq() throws {
        let barq = try XCTUnwrap(Self.barq)
        try Golden.check("ar_tashkeel.diacritize_strict.barq") { Tashkeel.diacritizeStrict($0, backend: barq) }
    }

    func testMergeUserMarks() {
        // the cases of tests/test_arabic.py in Fasih
        for (user, model, want) in [("شدّ", "شَدَّ", "شَدَّ"), ("محمّد", "مُحَمَّدٌ", "مُحَمَّدٌ"),
                                    ("أُكلت", "أَكَلَتْ", "أُكَلَتْ"), ("التفاحةُ", "التُّفَّاحَةَ", "التُّفَّاحَةُ"),
                                    ("علَم", "عَلَّمَ", "عَلَّمَ"), ("كتاب", "كِتَابٌ", "كِتَابٌ")] {
            XCTAssertEqual(G2P.mergeUserMarks(user, model).nfc, want.nfc, "\(user) + \(model)")
        }
    }

    func testSplitSentencesKeepsText() {
        let long = String(repeating: "كلمة طويلة، ", count: 120) + "نهاية. " + String(repeating: "ب", count: 900)
        let parts = Tashkeel.splitSentences(long)
        XCTAssertEqual(parts.joined(), long)
        XCTAssertTrue(parts.allSatisfy { $0.pyLen <= 800 })
    }

    func testRawiSpeed() throws {
        let rawi = try XCTUnwrap(Self.rawi)
        let sentence = "أعلنت وزارة الصحة اليوم عن تسجيل إصابات جديدة بالفيروس فيما تعافى عدد من الأشخاص خلال الساعات الماضية"
        measure { _ = rawi.diacritize(sentence + String(Int.random(in: 0...1_000_000))) }
    }
}
