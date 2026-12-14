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

    /// Footprint (dirty memory: what the speech extension's limit counts) and resident memory (every page in memory,
    /// the mapped ones read included), in MB.
    static func memory() -> (footprint: Double, resident: Double) {
        guard let i = ProcessMemory.vmInfo() else { return (-1, -1) }
        return (Double(i.phys_footprint) / 1_048_576, Double(i.resident_size) / 1_048_576)
    }

    /// Loading a premium voice from its units.map stays a mapping: fast, and a few MB of the process's own, as the
    /// unit table is not read through at load (Fasih 2.2 computes the speaker's mean pitch and the join network's
    /// stamp from every unit; units.map revision 2 keeps both). Prints the time, footprint and resident memory the
    /// load adds, and after speaking.
    func testMappedLoadStaysFastAndLight() throws {
        var folder = try premiumFolder()
        var copy: URL?
        defer { if let copy { try? FileManager.default.removeItem(at: copy) } }
        if !UnitTable.mapIsCurrent(in: folder) {
            // the voice's folder is left as it is: a copy (an APFS clone) gets the units.map the app would write
            let c = FileManager.default.temporaryDirectory.appendingPathComponent("PremiumMemoryTests-\(UUID().uuidString)")
            try FileManager.default.copyItem(at: folder, to: c)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: c.path)
            try? FileManager.default.removeItem(at: c.appendingPathComponent("units.map"))
            try UnitTable.writeMap(in: c)
            copy = c; folder = c
        }
        XCTAssertTrue(UnitTable.mapIsCurrent(in: folder))
        let info = try String(contentsOf: folder.appendingPathComponent("voice.info"), encoding: .utf8)
        let name = String(try XCTUnwrap(info.split(whereSeparator: \.isNewline).first { $0.hasPrefix("name=") }).dropFirst(5))
        let settings = FasihSettings()
        let pipeline = SynthesisHost.shared.textPipeline()
        pipeline.preload(options: settings.pipelineOptions)
        let paths = VoiceLibrary.shared.resourcePaths(quality: settings.engineQuality) + [folder.path]
        let engine = try XCTUnwrap(SpeechEngine(dataPath: FasihPaths.shared.engineData.path, resourcePaths: paths, pipeline: pipeline))
        var options = settings.speakOptions(forSystem: true)
        options.arabicVoice = name
        // the text pipeline and a compact voice first, so what follows is the premium voice's own
        engine.warm(["Aseel"])
        let m0 = Self.memory()
        let t0 = Date()
        engine.warm([name])
        let load = Date().timeIntervalSince(t0)
        let m1 = Self.memory()
        for text in Self.texts {
            let sink = Collect()
            engine.speak(SpeechSequence(text: text), primary: name, options: options, sink: sink, cancel: CancelToken())
            XCTAssertGreaterThan(sink.samples.count, 24000, text)
        }
        let m2 = Self.memory()
        print(String(format: "[premium load] %@ from units.map: loaded in %.3f s; footprint +%.1f MB, resident +%.1f MB; "
                     + "after speaking footprint +%.1f MB, resident +%.1f MB (footprint %.0f MB, resident %.0f MB)",
                     name, load, m1.footprint - m0.footprint, m1.resident - m0.resident,
                     m2.footprint - m0.footprint, m2.resident - m0.resident, m2.footprint, m2.resident))
        XCTAssertLessThan(load, 0.25, "the voice is mapped, not built")
        XCTAssertLessThan(m1.footprint - m0.footprint, 24, "the unit table is mapped, not written in memory")
        // reading the unit table through (Fasih 2.2's loops over every unit) would add most of the file's size
        let mapMB = Double((try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent("units.map").path)[.size] as? Int) ?? 0) / 1_048_576
        XCTAssertLessThan(m1.resident - m0.resident, 0.6 * mapMB, "the unit table is not read through at load")
    }
}
