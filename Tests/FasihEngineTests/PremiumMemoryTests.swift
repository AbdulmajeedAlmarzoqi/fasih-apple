import CryptoKit
@testable import FasihEngine
@testable import FasihKit
import FasihText
import Foundation
import XCTest

/// A premium voice's memory, as the system counts it against the speech extension's limit (the
/// physical footprint: memory written to, not file pages mapped for reading), and its audio, which a
/// change to how the voice is loaded must leave sample for sample the same. Opt-in, as a pack is
/// 80-270 MB:
///   FASIH_PREMIUM_VOICE     an installed premium voice's data folder, or
///   FASIH_PREMIUM_ZIP + FASIH_PREMIUM_OUT   a downloaded pack, installed there as the app does
///   FASIH_PREMIUM_EXPECTED  optional: a file of the audio's SHA-256s; written if missing, else compared
/// Run it alone, in release: swift test -c release --filter PremiumMemoryTests
final class PremiumMemoryTests: XCTestCase {
    override class func setUp() { EngineTests.setUp() }

    static let texts = [
        "السلام عليكم ورحمة الله وبركاته. مرحبا بكم في فصيح.",
        "أعلنت وزارة الصحة اليوم عن تسجيل 1234 إصابة جديدة، فيما تعافى 567 شخصًا خلال الأربع والعشرين ساعة الماضية.",
        "زر موافق. مربع اختيار غير محدد. تم نسخ 3 عناصر إلى الحافظة.",
        "إذا الشعب يومًا أراد الحياة، فلا بد أن يستجيب القدر. ولا بد لليل أن ينجلي، ولا بد للقيد أن ينكسر.",
    ]

    func premiumFolder() throws -> URL {
        let env = ProcessInfo.processInfo.environment
        if let v = env["FASIH_PREMIUM_VOICE"] { return URL(fileURLWithPath: v) }
        guard let zip = env["FASIH_PREMIUM_ZIP"], let out = env["FASIH_PREMIUM_OUT"] else {
            throw XCTSkip("set FASIH_PREMIUM_VOICE, or FASIH_PREMIUM_ZIP and FASIH_PREMIUM_OUT")
        }
        let root = URL(fileURLWithPath: out)
        let data = root.appendingPathComponent("data")
        if !FileManager.default.fileExists(atPath: data.appendingPathComponent("units.bin").path) {
            try? FileManager.default.removeItem(at: root)
            try ZipArchive(url: URL(fileURLWithPath: zip)).extract(to: root)
            try UnitTable.rebuild(in: data)
        }
        return data
    }

    final class Collect: SpeechSink {
        var samples: [Int16] = []
        func write(_ s: [Int16]) { samples += s }
        func mark(_ name: String) {}
    }

    /// FASIH_PREMIUM_MAP=write: writes the voice's units.map first; =remove: removes it (the voice is then built in
    /// memory, as before). Unset: as the folder is.
    func prepareMap(_ folder: URL) throws {
        switch ProcessInfo.processInfo.environment["FASIH_PREMIUM_MAP"] {
        case "write":
            let t = Date()
            try UnitTable.writeMap(in: folder)
            print("[premium memory] units.map written in \(String(format: "%.2f", Date().timeIntervalSince(t))) s")
        case "remove":
            try? FileManager.default.removeItem(at: folder.appendingPathComponent("units.map"))
        default: break
        }
    }

    func testPremiumVoiceMemoryAndAudio() throws {
        let folder = try premiumFolder()
        try prepareMap(folder)
        let mapped = UnitTable.mapIsCurrent(in: folder)
        let info = try String(contentsOf: folder.appendingPathComponent("voice.info"), encoding: .utf8)
        let name = try XCTUnwrap(info.split(whereSeparator: \.isNewline).first { $0.hasPrefix("name=") }).dropFirst(5)
        let settings = FasihSettings()
        let pipeline = SynthesisHost.shared.textPipeline()
        pipeline.preload(options: settings.pipelineOptions)
        let base = ProcessMemory.footprintMB

        let paths = VoiceLibrary.shared.resourcePaths(quality: settings.engineQuality) + [folder.path]
        let engine = try XCTUnwrap(SpeechEngine(dataPath: FasihPaths.shared.engineData.path, resourcePaths: paths, pipeline: pipeline))
        XCTAssertTrue(engine.voices.contains { $0.name == name }, "\(engine.voices.map(\.name))")
        let created = ProcessMemory.footprintMB

        let t0 = Date()
        engine.warm([String(name)])
        let loadTime = Date().timeIntervalSince(t0)
        let loaded = ProcessMemory.footprintMB

        var hashes: [String] = []
        var options = settings.speakOptions(forSystem: true)
        options.arabicVoice = String(name)
        for text in Self.texts {
            let sink = Collect()
            engine.speak(SpeechSequence(text: text), primary: String(name), options: options, sink: sink, cancel: CancelToken())
            XCTAssertGreaterThan(sink.samples.count, 24000, text)
            let bytes = sink.samples.withUnsafeBytes { Data($0) }
            hashes.append(SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
        }
        let spoke = ProcessMemory.footprintMB
        print("[premium memory] \(name) \(mapped ? "from units.map" : "built in memory"): text pipeline \(base) MB; engine \(created) MB; voice loaded \(loaded) MB "
              + "(+\(loaded - created) MB in \(String(format: "%.2f", loadTime)) s); after speaking \(spoke) MB; \(ProcessMemory.summary)")

        if let expected = ProcessInfo.processInfo.environment["FASIH_PREMIUM_EXPECTED"] {
            let url = URL(fileURLWithPath: expected)
            if let old = try? String(contentsOf: url, encoding: .utf8) {
                XCTAssertEqual(old.split(separator: "\n").map(String.init), hashes, "the voice's audio changed")
            } else {
                try hashes.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
                print("[premium memory] audio hashes written to \(expected)")
            }
        }
    }
}
