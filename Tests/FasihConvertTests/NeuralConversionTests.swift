import FasihEngine
@testable import FasihConvert
import FasihKit
import FasihNeural
import Foundation
import XCTest

/// Convert to Audio with a neural voice (`NeuralRendererFactory`): opt-in, with FASIH_NEURAL_MODELS set as for
/// FasihNeuralTests (a folder of the models as upstream pins them). Arabic goes to the neural voice, English to
/// Fasih's voice for other languages, or to an English neural voice when that is the secondary voice.
final class NeuralConversionTests: XCTestCase {
    nonisolated(unsafe) static var store: NeuralStore?

    override class func setUp() {
        FasihPaths.overrideBundleData = ConversionTests.root.appendingPathComponent("Resources")
        FasihPaths.overrideSupport = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-tests-\(UUID().uuidString)")
    }

    func installed(_ ids: [String], in given: NeuralStore? = nil) throws -> NeuralStore {
        guard let models = ProcessInfo.processInfo.environment["FASIH_NEURAL_MODELS"], !models.isEmpty else {
            throw XCTSkip("FASIH_NEURAL_MODELS is not set")
        }
        let store = given ?? Self.store ?? NeuralStore(folder: FileManager.default.temporaryDirectory
            .appendingPathComponent("fasih-neural-convert-\(UUID().uuidString)"))
        if given == nil { Self.store = store }
        for id in ids {
            let item = try XCTUnwrap(NeuralCatalog.item(id))
            if store.isInstalled(item) { continue }
            let files = item.files.map { f in
                [f.name, f.url.lastPathComponent].map { URL(fileURLWithPath: models).appendingPathComponent($0) }
                    .first { FileManager.default.fileExists(atPath: $0.path) }
            }
            guard files.allSatisfy({ $0 != nil }) else { throw XCTSkip("\(id) is not in FASIH_NEURAL_MODELS") }
            try store.install(item, from: files.map { $0! })
        }
        return store
    }

    override class func tearDown() {
        if let store { try? FileManager.default.removeItem(at: store.folder) }
        super.tearDown()
    }

    func testBilingualTextWithANeuralVoice() throws {
        let store = try installed(["mixer80", "vocos22"])
        let factory = try NeuralRendererFactory(voice: ConversionVoice(voice: "neural:mixer80:1"), settings: FasihSettings(),
                                                store: store)
        XCTAssertEqual(factory.sampleRate, 24000)
        var outputs: [[Int16]] = []
        for workers in [1, 2] {
            let writer = ConversionTests.MemoryWriter()
            let conversion = AudioConversion(text: ConversionTests.bilingual, factory: factory, workers: workers)
            let summary = try conversion.run(into: writer)
            // about 25 seconds of speech, Arabic and English
            XCTAssertGreaterThan(summary.audioSeconds, 10)
            XCTAssertLessThan(summary.audioSeconds, 50)
            let f = writer.samples.map { Float($0) / 32768 }
            XCTAssertGreaterThan(EncoderTests.rms(f), 0.02, "not silent")
            outputs.append(writer.samples)
        }
        XCTAssertEqual(outputs[0], outputs[1], "one worker or two give the same file")
    }

    func testAnEnglishNeuralVoiceReadsTheLatinText() throws {
        let store = try installed(["mixer80", "en-mixer80", "vocos22"])
        let factory = try NeuralRendererFactory(voice: ConversionVoice(voice: "neural:mixer80:0", secondaryVoice: "neural:en-mixer80:0"),
                                                settings: FasihSettings(), store: store)
        XCTAssertNotNil(factory.english)
        let summary = try AudioConversion(text: "The second paragraph is in English. ثم تعود العربية.", factory: factory, workers: 1)
            .run(into: ConversionTests.MemoryWriter())
        XCTAssertGreaterThan(summary.audioSeconds, 2)
    }

    /// One of Fasih's voices with an English neural voice as its secondary voice: each worker's engine has the neural
    /// voices installed in the App Group (`NeuralHost`), and the English goes to the neural voice, as in the app.
    func testAFasihVoiceWithAnEnglishNeuralSecondaryVoice() throws {
        // the App Group's folder as the app reads it, which under tests is always a temporary one: never the voices of
        // the person running the tests (this test once removed them)
        let folder = FasihPaths.shared.neuralVoices
        let temporary = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path
        guard folder.resolvingSymlinksInPath().path.hasPrefix(temporary) else {
            return XCTFail("the neural voices' folder is not a temporary one: \(folder.path)")
        }
        let store = try installed(["en-mixer80", "vocos22"], in: NeuralStore(folder: folder))
        defer { for item in store.installedItems { try? store.remove(item) } }
        let lock = NSLock()
        var voices: [String] = []
        SpeechEngine.messageObserver = { v, _ in
            lock.lock()
            voices.append(v)
            lock.unlock()
        }
        defer { SpeechEngine.messageObserver = nil }
        let factory = EngineRendererFactory(voice: ConversionVoice(voice: "Aseel", secondaryVoice: "neural:en-mixer80:0"),
                                            settings: FasihSettings())
        let writer = ConversionTests.MemoryWriter()
        let summary = try AudioConversion(text: "مرحبا بكم في فصيح. The second sentence is in English.", factory: factory,
                                          workers: 1).run(into: writer)
        XCTAssertGreaterThan(summary.audioSeconds, 2)
        XCTAssertTrue(voices.contains("neural:en-mixer80:0"), "\(voices)")
        XCTAssertTrue(voices.contains("Aseel"), "\(voices)")
        XCTAssertFalse(voices.contains("Bdl"), "\(voices)")
    }

    func testANeuralVoiceThatIsNotInstalledCannotStart() throws {
        let store = NeuralStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent("fasih-empty-\(UUID().uuidString)"))
        XCTAssertThrowsError(try NeuralRendererFactory(voice: ConversionVoice(voice: "neural:mixer128:0"), settings: FasihSettings(),
                                                       store: store)) { e in
            XCTAssertEqual(e as? ConversionError, .voiceUnavailable)
        }
    }
}
