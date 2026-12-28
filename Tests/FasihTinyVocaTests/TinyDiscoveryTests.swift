import XCTest
import FasihKit
@testable import FasihTinyVoca

final class TinyDiscoveryTests: XCTestCase {
    private func metadata(_ model: TinyModel, numbers: [String: Int] = ["first": 0, "second": 1]) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "frontend": ["symbols": model.symbols],
            "speakers": numbers, "inputs": ["tokens", "stress", "voice", "speed"],
        ])
    }
    private func parse(
        _ m: TinyModel, _ data: Data, path: String = "onnx/model.onnx", languages: [String] = ["ar"],
        repo: String = "writer/tiny-voca-saudi"
    ) -> TinyModel? {
        TinyDiscovery.parse(
            data, repo: repo, revision: m.revision, path: path, size: m.size, hash: m.sha256, languages: languages,
            license: "apache-2.0")
    }
    func testCatalogMetadata() throws {
        let m = try XCTUnwrap(TinyModel.all.first)
        let data = try metadata(m)
        let model = try XCTUnwrap(parse(m, data))
        XCTAssertTrue(model.validDiscovery)
        XCTAssertTrue(model.untested)
        XCTAssertEqual(model.voices.map(\.id), ["first", "second"])
        XCTAssertEqual(model.dialect, "ars")
        XCTAssertEqual(model.no_pitch, true)
        XCTAssertTrue(model.source!.absoluteString.contains(m.revision))
        XCTAssertNil(parse(m, data, path: "../model.onnx"))
        XCTAssertNil(parse(m, data, repo: "other/../../tiny-voca"))
        XCTAssertNil(parse(m, data, languages: ["ja"], repo: "writer/tiny-voca-other"))
        XCTAssertNil(parse(m, try metadata(m, numbers: ["n": 3])))
        XCTAssertNil(parse(m, try metadata(m, numbers: ["n 1": 1, "n_1": 0])))
        XCTAssertNil(parse(m, Data()))
        XCTAssertEqual(m.localizedTitle("ar"), "العربية 2.1")
        XCTAssertEqual(m.localizedTitle("fr"), "Arabe 2.1")
    }

    func testDiscoveredVoiceSurvivesRelaunch() throws {
        guard let path = ProcessInfo.processInfo.environment["FASIH_TINY_MODELS"] else {
            throw XCTSkip("Set FASIH_TINY_MODELS")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let m = try XCTUnwrap(TinyModel.all.first)
        let item = try XCTUnwrap(parse(m, try metadata(m, numbers: ["first": 0]), repo: "writer/tiny-voca-arabic"))
        let voice = item.name(item.voices[0])
        let app = TinyHost(folder: root)
        try app.install(item, from: URL(fileURLWithPath: path).appendingPathComponent("ar21.onnx"))
        let reader = TinyHost(folder: root)
        XCTAssertNotNil(reader.voice(voice)?.speaker.cal)
        try reader.start(voice)
        try app.remove(item)
        reader.refresh()
        XCTAssertNil(reader.voice(voice))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    func testStopAndReuse() throws {
        guard let path = ProcessInfo.processInfo.environment["FASIH_TINY_MODELS"] else {
            throw XCTSkip("Set FASIH_TINY_MODELS")
        }
        let m = try XCTUnwrap(TinyModel.all.first)
        let session = try TinySpeaker(model: m, file: URL(fileURLWithPath: path).appendingPathComponent("ar21.onnx"))
        let start = DispatchTime.now().uptimeNanoseconds
        var count = 0
        try session.speak(
            String(repeating: "مَرْحَبًا بِكُمْ ", count: 32), speaker: m.voices[0], reading: TinyReading(),
            rate: 50, pitch: 50, volume: 50, rateBoost: false, ends: true,
            shouldStop: { DispatchTime.now().uptimeNanoseconds - start > 15_000_000 }
        ) { count += $0.count }
        XCTAssertEqual(count, 0)
        for rate in [30, 90] {
            var n = 0
            try session.speak(
                "هَلْ هَذَا هُوَ ٱلْكِتَاب؟", speaker: m.voices[0], reading: TinyReading(), rate: rate, pitch: 55,
                volume: 50, rateBoost: false, ends: true, shouldStop: { false }
            ) { n += $0.count }
            XCTAssertGreaterThan(n, 1000)
            if rate == 30 { count = n } else { XCTAssertGreaterThan(count, n * 3 / 2) }
        }
    }
}
