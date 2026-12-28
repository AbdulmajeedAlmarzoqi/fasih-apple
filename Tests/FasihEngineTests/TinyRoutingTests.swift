import XCTest
@testable import FasihEngine
@testable import FasihKit
import FasihText

final class TinyRoutingTests: XCTestCase {
    override class func setUp() { EngineTests.setUp() }

    /// Exercise actual ORT sessions, the extension's SSML routing and the separate reader of the installed list.
    func testVoiceOverRouting() throws {
        guard let path = ProcessInfo.processInfo.environment["FASIH_TINY_MODELS"] else {
            throw XCTSkip("Set FASIH_TINY_MODELS")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        var reading = TinyOptions()
        let host = TinyHost(folder: folder, reading: { reading })
        let engine = NeuralRoutingTests.engine
        engine.tinyVoices = host
        defer { engine.tinyVoices = nil; SpeechEngine.messageObserver = nil }
        let reader = TinyHost(folder: folder)
        var ids = [String: String]()
        for key in ["arcs", "ar21", "en", "fa", "ur"] {
            let model = try XCTUnwrap(TinyCatalogModel.all.first { $0.key == key })
            try host.install(model, from: URL(fileURLWithPath: path).appendingPathComponent(key + ".onnx"))
            ids[key] = model.name(try XCTUnwrap(model.voices.first))
        }
        reader.refresh()
        XCTAssertEqual(reader.voices.count, host.voices.count)
        XCTAssertEqual(Set(reader.voices.map { SystemVoices.identifier(for: $0) }).count, reader.voices.count)
        let bi = try XCTUnwrap(ids["arcs"]), en = try XCTUnwrap(ids["en"])
        var calls = [(String, String)]()
        SpeechEngine.messageObserver = { calls.append(($0, $1)) }
        func speak(_ ssml: String, _ voice: String) {
            calls.removeAll()
            var o = SpeakOptions()
            o.secondaryVoice = en
            let sink = EngineTests.Collect()
            engine.speak(
                SSMLReader.read("<speak>" + ssml + "</speak>"), primary: voice, options: o, sink: sink,
                cancel: CancelToken())
            XCTAssertGreaterThan(sink.samples.count, 1500)
            XCTAssertGreaterThan(sink.samples.map { abs(Int($0)) }.max() ?? 0, 100)
        }
        speak("ذهب الطالب إلى المدرسة. Hello, my friend.", try XCTUnwrap(ids["ar21"]))
        XCTAssertEqual(Set(calls.map(\.0)), [ids["ar21"]!, en])
        speak("راجعت الـ meeting مع John Smith اليوم", bi)
        XCTAssertEqual(Set(calls.map(\.0)), [bi])
        XCTAssertTrue(calls.contains { $0.1.contains("meeting") })
        speak("05:45 PM", bi)
        XCTAssertTrue(calls.map(\.1).joined().lowercased().contains("five"), "\(calls)")
        reading.bilingual = false
        speak("راجعت الـ meeting اليوم", bi)
        XCTAssertEqual(Set(calls.map(\.0)), [bi, en])
        for (key, text) in [("fa", "سلام دنیا"), ("ur", "آپ کیسے ہیں")] {
            let id = try XCTUnwrap(ids[key])
            XCTAssertEqual(SynthesisHost.resolveMain(id, in: engine), id)
            speak(text, id)
            XCTAssertEqual(calls.first?.0, id)
            XCTAssertEqual(calls.first?.1, text)
            speak(text + " Hello", id)
            XCTAssertEqual(Set(calls.map(\.0)), [id, en])
            speak("<lang xml:lang=\"\(key)\">\(text)</lang>", bi)
            XCTAssertEqual(calls.first?.0, id)
            XCTAssertEqual(calls.first?.1, text)
        }
        let model = try XCTUnwrap(host.voice(bi)?.model)
        try host.remove(model)
        reader.refresh()
        XCTAssertNil(reader.voice(bi))
        XCTAssertNil(host.voice(bi))
        XCTAssertNotNil(reader.voice(en))
        XCTAssertThrowsError(try host.install(model, from: URL(fileURLWithPath: path).appendingPathComponent("en.onnx")))
        XCTAssertNil(host.voice(bi))
    }
}
