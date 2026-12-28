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
            if lang == "fr" {
                // The Phonon target (9.08 s) predates both the v3.1 lexicon and the new duration
                // tree. Fasih 3.2's original French resources give 9.34 s, 8.95 without the tree.
                // Keep the published target for measuring Phonon. Check Elise against v3.2 instead.
                XCTAssertEqual(ref.speakingSeconds, 9.08)
                XCTAssertEqual(speaking, 9.34, accuracy: 0.1, lang)
                XCTAssertEqual(speaking - (try eliseWithoutDurationTree(text)), 0.39, accuracy: 0.05)
            } else {
                XCTAssertEqual(speaking, ref.speakingSeconds ?? 0, accuracy: 0.1, lang)
            }
            for i in 0..<3 { XCTAssertEqual(bands[i], ref.bands[i], accuracy: 0.3, "\(lang) band \(i)") }
        }
        print(lines.map { "PHONON-REFERENCE " + $0 }.joined(separator: "\n"))
    }

    func testEliseMatchesOriginalFrenchResources() throws {
        let repo = ProcessInfo.processInfo.environment["FASIH_REPO"].map { URL(fileURLWithPath: $0) }
            ?? Self.root.deletingLastPathComponent().appendingPathComponent("upstream/Fasih")
        let raw = repo.appendingPathComponent("lang_fr/French")
        guard FileManager.default.fileExists(atPath: raw.appendingPathComponent("dur-mod.dt").path) else {
            throw XCTSkip("Set FASIH_REPO to the Fasih 3.2 checkout")
        }
        var paths = VoiceLibrary.shared.resourcePaths(quality: VoiceQuality())
        let index = try XCTUnwrap(paths.firstIndex { $0.hasSuffix("/languages/French") })
        paths[index] = raw.path
        let reference = try XCTUnwrap(SpeechEngine(dataPath: FasihPaths.shared.engineData.path,
                                                   resourcePaths: paths, pipeline: SynthesisHost.shared.textPipeline()))
        let bundled = try XCTUnwrap(SynthesisHost.shared.currentEngine(settings: FasihSettings()))
        let text = try XCTUnwrap(PhononReference.calibrationText["fr"])
        let a = Self.speak(text, voice: "Aseel", secondary: "Elise", engine: reference)
        let b = Self.speak(text, voice: "Aseel", secondary: "Elise", engine: bundled)
        XCTAssertFalse(a.isEmpty)
        XCTAssertTrue(a.elementsEqual(b), "Bundled French must produce the same samples as the original FSTs and duration tree")
    }

    private func eliseWithoutDurationTree(_ text: String) throws -> Double {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let french = directory.appendingPathComponent("French")
        try fm.createDirectory(at: french, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: directory) }
        var paths = VoiceLibrary.shared.resourcePaths(quality: VoiceQuality())
        let index = try XCTUnwrap(paths.firstIndex { $0.hasSuffix("/languages/French") })
        let original = URL(fileURLWithPath: paths[index])
        let files = try fm.contentsOfDirectory(at: original, includingPropertiesForKeys: nil)
        XCTAssertTrue(files.contains { $0.lastPathComponent == "dur-mod.dt" })
        for file in files where file.lastPathComponent != "dur-mod.dt" {
            try fm.createSymbolicLink(at: french.appendingPathComponent(file.lastPathComponent), withDestinationURL: file)
        }
        paths[index] = french.path
        let engine = try XCTUnwrap(SpeechEngine(dataPath: FasihPaths.shared.engineData.path,
                                               resourcePaths: paths, pipeline: SynthesisHost.shared.textPipeline()))
        return PhononMeasure.speakingSeconds(PhononMeasure.floats(Self.speak(text, voice: "Aseel", secondary: "Elise", engine: engine)))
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
