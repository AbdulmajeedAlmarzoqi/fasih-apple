import FasihESpeak
import FasihNeural
import Foundation
import XCTest

/// Fasih 2.23 (38c1b15): only eSpeak NG's own failure is taken for eSpeak's. Upstream's driver turned NVDA's eSpeak off
/// for every English neural voice whenever its helper failed to start, a damaged model included. Here the voices run in
/// the app with eSpeak NG built in, and nothing is turned off for all: a damaged English model fails as a model error,
/// and eSpeak NG, which every English voice reads with, still reads.
final class NeuralFailureTests: XCTestCase {
    func testADamagedEnglishModelIsNotTakenForESpeak() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-neural-damaged-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let model = try XCTUnwrap(NeuralCatalog.item("en-mixer80")), vocoder = try XCTUnwrap(NeuralCatalog.item("vocos22"))
        let modelFile = dir.appendingPathComponent("en-mixer80.onnx"), vocoderFile = dir.appendingPathComponent("vocos22.onnx")
        let config = dir.appendingPathComponent("en-mixer80.json")
        try Data(repeating: 0x5A, count: 4096).write(to: modelFile)
        try Data(repeating: 0x5A, count: 4096).write(to: vocoderFile)
        try Data(#"{"phoneme_id_map": {"a": [5], "b": 6}}"#.utf8).write(to: config)
        XCTAssertThrowsError(try NeuralSpeaker(model: model, modelFile: modelFile, config: config, vocoder: vocoder,
                                               vocoderFile: vocoderFile)) { error in
            guard case NeuralError.model = error else { return XCTFail("a model error, not \(error)") }
        }
        XCTAssertTrue(ESpeak.start())
        XCTAssertFalse((ESpeak.ipa("Hello, my friend.") ?? "").isEmpty)
    }
}
