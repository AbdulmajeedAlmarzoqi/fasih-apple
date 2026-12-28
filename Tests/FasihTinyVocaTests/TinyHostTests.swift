import XCTest
import FasihKit
@testable import FasihTinyVoca

final class TinyHostTests: XCTestCase {
    private func newFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func sample() throws -> (TinyModel, URL) {
        guard let path = ProcessInfo.processInfo.environment["FASIH_TINY_MODELS"] else {
            throw XCTSkip("Set FASIH_TINY_MODELS")
        }
        let m = try XCTUnwrap(TinyModel.all.first { $0.key == "ar21" })
        return (m, URL(fileURLWithPath: path).appendingPathComponent("ar21.onnx"))
    }

    private func unmeasured(_ m: TinyModel) throws -> TinyModel {
        let json = try JSONSerialization.data(withJSONObject: ["symbols": m.symbols, "voices": ["speaker"]])
        return try XCTUnwrap(TinyDiscovery.parse(
            json, repo: "reader/tiny-voca-ar", revision: m.revision, path: "model.onnx", size: m.size,
            hash: m.sha256, languages: ["ar"], license: m.license))
    }

    func testPartialModelNeverBecomesASystemVoice() throws {
        let folder = try newFolder()
        let m = try XCTUnwrap(TinyModel.all.first)
        try Data([1,2,3]).write(to: folder.appendingPathComponent(m.key + "-" + m.sha256 + ".onnx"))
        let host = TinyHost(folder: folder)
        XCTAssertTrue(host.voices.isEmpty)
        XCTAssertThrowsError(try host.measureAgain())
    }

    func testFailedManifestCommitLeavesNoWeightsOrVoices() throws {
        let folder = try newFolder()
        let (base, url) = try sample()
        let model = try unmeasured(base)
        let manifest = folder.appendingPathComponent(model.key + "-" + model.sha256 + ".json")
        try FileManager.default.createDirectory(at: manifest, withIntermediateDirectories: false)
        let host = TinyHost(folder: folder)
        XCTAssertThrowsError(try host.install(model, from: url))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [manifest.lastPathComponent])
        host.refresh()
        XCTAssertTrue(host.voices.isEmpty)
    }

    func testCancelledInstallLeavesCurrentModelAndVoicesUntouched() async throws {
        let folder = try newFolder()
        let (model, url) = try sample()
        let host = TinyHost(folder: folder)
        try host.install(model, from: url)
        let before = host.voices.map(\.id)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try host.install(try unmeasured(model), from: url)
        }
        do {
            try await task.value
            XCTFail("The cancelled install must throw")
        } catch is CancellationError {}
        host.refresh()
        XCTAssertEqual(host.voices.map(\.id), before)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 1)
    }

    func testLongClausePausesFollowPieceLimitAndRate() throws {
        let folder = try newFolder()
        let (model, url) = try sample()
        let host = TinyHost(folder: folder, reading: { TinyReading() })
        try host.install(model, from: url)
        let voice = try XCTUnwrap(host.voices.first)
        func pauses(limit: Int, rate: Int) throws -> [Int] {
            var pauses: [Int] = []
            try host.speak("مَرْحَبًا، كَيْفَ حَالُكُمْ؟", voice: voice.id, rate: rate, pitch: 50, volume: 50,
                           rateBoost: false, sampleRate: 24000, pieceLimit: limit, ends: true, shouldStop: { false }) { block in
                if block.count > 1000 && block.allSatisfy({ $0 == 0 }) { pauses.append(block.count) }
            }
            return pauses
        }
        XCTAssertEqual(try pauses(limit: 12, rate: 50), [3840])
        XCTAssertEqual(try pauses(limit: 12, rate: 100), [1920])
        XCTAssertEqual(try pauses(limit: 0, rate: 50), [])
    }
}
