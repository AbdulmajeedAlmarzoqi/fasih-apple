import XCTest
@testable import FasihTinyVoca
import FasihPhonon

final class TinyMeasureTests: XCTestCase {
    func testAllCatalogueLanguagesHaveASentence() {
        XCTAssertEqual(Set(TinySpeaker.calibrationText.keys), Set(TinyModel.all.map(\.code)))
        XCTAssertTrue(TinySpeaker.calibrationText.values.allSatisfy { !$0.isEmpty })
    }

    func testSyllables() {
        let pieces: [Piece] = [
            .word([("p", 0), ("aɪ", 1), ("n", 0), ("ə", 0), ("a\u{303}", 0)]),
            .symbols([("zh/sh", 0), ("zh/ao3", 0), ("en/p", 0), ("en/ɛ", 0)]),
            .latin([("u", 0)]), .mark("."),
        ]
        XCTAssertEqual(TinySpeaker.syllables(pieces), 5)
    }

    func testMeasurementUsesUnscaledAudio() throws {
        let pcm = (0..<48_000).map { Float(sin(Double($0) * (2 * .pi * 220 / 24_000)) * 0.1) }
        var requests = [PhononRequest]()
        let result = try TinySpeaker.measured(language: "de", gender: "M", syllables: { 10 }) {
            requests.append($0)
            return pcm
        }
        XCTAssertEqual(result.pace, 1.16)
        XCTAssertEqual(requests.count, 3)
        XCTAssertEqual(requests[0], PhononRequest(maxPause: 0.25))
        for (sent, saved) in zip(try XCTUnwrap(requests.last).eq, result.eq) {
            XCTAssertEqual(Double(sent), saved, accuracy: 0.005)
        }
        XCTAssertTrue(result.eq.allSatisfy { (-4...2).contains($0) })
        XCTAssertTrue((-18...18).contains(result.gainDB))
        let ref = try TinySpeaker.measured(
            language: "ar", gender: "F",
            syllables: {
                XCTFail(); return 0
            }
        ) { _ in pcm }
        XCTAssertEqual(ref.pace, 0.6)
        let unknown = try TinySpeaker.measured(language: "other", gender: nil, syllables: { 9 }) { _ in pcm }
        XCTAssertEqual(unknown.pace, 1)
    }

    func testRejectsInsufficientAudio() {
        for bad in [[Float](repeating: 0, count: 24_000), [Float](repeating: 0.2, count: 11_999)] {
            XCTAssertThrowsError(try TinySpeaker.measured(language: "ar", gender: nil, syllables: { 0 }) { _ in bad })
        }
    }

    func testDownloadedModelsCanBeMeasuredWithoutUsingTheirSavedCalibration() throws {
        guard let path = ProcessInfo.processInfo.environment["FASIH_TINY_MODELS"] else {
            throw XCTSkip("Set FASIH_TINY_MODELS")
        }
        for key in ["ar21", "de64"] {
            let model = try XCTUnwrap(TinyModel.all.first { $0.key == key })
            var voice = try XCTUnwrap(model.voices.first)
            let url = URL(fileURLWithPath: path).appendingPathComponent(key + ".onnx")
            let session = try TinySpeaker(model: model, file: url)
            let first = try session.measure(voice)
            voice.cal = PhononCalibration(gainDB: 18, pace: 2, eq: [-4, 2, -4])
            // Some ONNX graphs use a random noise source. Two fresh takes vary by
            // a few hundredths of a dB, far below the settings we just assigned.
            let again = try session.measure(voice)
            XCTAssertEqual(again.gainDB, first.gainDB, accuracy: 0.2)
            XCTAssertEqual(again.pace, first.pace, accuracy: 0.02)
            for (a, b) in zip(again.eq, first.eq) { XCTAssertEqual(a, b, accuracy: 0.2) }
            XCTAssertTrue((0.6...2).contains(first.pace))
            XCTAssertTrue((-18...18).contains(first.gainDB))
            XCTAssertEqual(first.eq.count, 3)
        }
    }
}
