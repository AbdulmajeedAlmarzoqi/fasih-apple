import FasihEngine
import FasihKit
import FasihPhonon
import FasihText
import Foundation
import XCTest

/// upstream's tools/phonon_reference.py through this engine: Fasih's own voices speak the calibration text of their
/// language as the app speaks (rate, pitch and volume 50, the text pipeline and the output stage), and are measured with
/// the measures a Phonon voice is matched with. Fasih for Apple's voices measure as upstream's do, so upstream's
/// references (`PhononReference.all`) are kept.
final class ReferenceTests: XCTestCase {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    override class func setUp() {
        FasihPaths.overrideBundleData = root.appendingPathComponent("Resources")
        FasihPaths.overrideSupport = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-tests-\(UUID().uuidString)")
    }

    final class Collect: SpeechSink {
        var samples: [Int16] = []
        func write(_ s: [Int16]) { samples += s }
        func mark(_ name: String) {}
    }

    /// As the reference tool speaks: `voice` the main voice, `secondary` the secondary voice, at 50.
    static func speak(_ text: String, voice: String, secondary: String? = nil, engine: SpeechEngine) -> [Int16] {
        var o = FasihSettings().speakOptions(forSystem: false)
        o.secondaryVoice = secondary
        let sink = Collect()
        engine.speak(SpeechSequence(text: text), primary: voice, options: o, sink: sink, cancel: CancelToken())
        return sink.samples
    }

    func testFasihVoicesMeasureAsUpstreams() throws {
        let engine = try XCTUnwrap(SynthesisHost.shared.currentEngine(settings: FasihSettings()))
        var lines: [String] = []
        for (lang, secondary, names) in [("ar", nil, ["Aseel", "Riad"]), ("en", "Bdl", ["Aseel"]), ("fr", "Elise", ["Aseel"])] {
            let text = PhononReference.calibrationText[lang]!
            let ms = names.map { PhononMeasure.measure(PhononMeasure.floats(Self.speak(text, voice: $0, secondary: secondary, engine: engine))) }
            let n = Double(ms.count)
            let lufs = ms.map(\.lufs).reduce(0, +) / n, speaking = ms.map(\.speakingSeconds).reduce(0, +) / n
            let bands = (0..<3).map { i in ms.map { $0.bands[i] }.reduce(0, +) / n }
            let ref = PhononReference.all[lang]!
            lines.append(String(format: "%@ (%@): %.2f LUFS (upstream %.2f), speaking %.2f s (%.2f), bands %.2f %.2f %.2f (%.2f %.2f %.2f)",
                                lang, ref.voice, lufs, ref.lufs, speaking, ref.speakingSeconds ?? 0, bands[0], bands[1], bands[2],
                                ref.bands[0], ref.bands[1], ref.bands[2]))
            XCTAssertEqual(lufs, ref.lufs, accuracy: 0.2, lang)
            XCTAssertEqual(speaking, ref.speakingSeconds ?? 0, accuracy: 0.1, lang)
            for i in 0..<3 { XCTAssertEqual(bands[i], ref.bands[i], accuracy: 0.3, "\(lang) band \(i)") }
        }
        print(lines.map { "PHONON-REFERENCE " + $0 }.joined(separator: "\n"))
    }

    /// The measures themselves, as upstream's tests check them.
    func testMeasures() {
        let sine = (0..<48000).map { Float(0.1 * sin(2 * Double.pi * 1000 * Double($0) / 24000)) }
        XCTAssertEqual(PhononMeasure.lufs(sine), -23, accuracy: 0.7)
        let gap = Array(sine[..<12000]) + [Float](repeating: 0, count: 4800) + Array(sine[..<12000])
        XCTAssertEqual(PhononMeasure.speakingSeconds(gap), 1.0, accuracy: 0.03)
        let low = (0..<24000).map { Float(0.1 * sin(2 * Double.pi * 100 * Double($0) / 24000)) }
        let b = PhononMeasure.bands(low)
        XCTAssertGreaterThan(b[0], -1)
        XCTAssertLessThan(b[2], -30)
        XCTAssertEqual(PhononMeasure.lufs([Float](repeating: 0, count: 24000)), -70)
    }
}
