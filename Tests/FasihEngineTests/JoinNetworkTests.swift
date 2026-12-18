import CryptoKit
@testable import FasihEngine
@testable import FasihKit
import FasihText
import Foundation
import XCTest

/// A premium voice's join network (Fasih 2.2's Voice networks): learned by the app (JoinNetwork.learn, Fasih's
/// fasih-us-learn), the same file every time; loaded by the engine mapped from join.fasihnet, choosing the same units
/// as Fasih's own load (its codes expanded to floats in memory); never learned by the engine. Opt-in, as learning
/// takes a minute or more:
///   FASIH_PREMIUM_VOICE   an installed premium voice's data folder (copied for each test, never changed)
/// Run alone, in release: swift test -c release --filter JoinNetworkTests
final class JoinNetworkTests: XCTestCase {
    override class func setUp() { EngineTests.setUp() }

    static let texts = PremiumMemoryTests.texts + [
        "هل قرأت الكتاب الذي أعطيتك إياه أمس؟",
        "تقع المدينة على ساحل البحر، ويزورها آلاف السياح كل صيف.",
    ]

    /// A temporary copy (an APFS clone) of FASIH_PREMIUM_VOICE, with its units.map written as the app does.
    static func voiceCopy(_ tag: String, name: String? = nil) throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["FASIH_PREMIUM_VOICE"] else {
            throw XCTSkip("set FASIH_PREMIUM_VOICE to an installed premium voice's data folder (it is copied, not changed)")
        }
        let fm = FileManager.default
        let dst = fm.temporaryDirectory.appendingPathComponent("JoinNetworkTests-\(tag)-\(UUID().uuidString)")
        try fm.copyItem(at: URL(fileURLWithPath: path), to: dst)
        for sub in (try? fm.subpathsOfDirectory(atPath: dst.path)) ?? [] {
            try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: dst.appendingPathComponent(sub).path)
        }
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dst.path)
        for f in JoinNetwork.deviceFiles { try? fm.removeItem(at: dst.appendingPathComponent(f)) }
        try? fm.removeItem(at: dst.appendingPathComponent("units.map"))
        try UnitTable.writeMap(in: dst)
        if let name {
            // several copies in one engine: each its own name
            let info = dst.appendingPathComponent("voice.info")
            let lines = try String(contentsOf: info, encoding: .utf8).split(separator: "\n").map {
                $0.hasPrefix("name=") ? "name=\(name)" : String($0)
            }
            try? fm.removeItem(at: info)
            try (lines.joined(separator: "\n") + "\n").write(to: info, atomically: true, encoding: .utf8)
        }
        return dst
    }

    static func sha256(_ url: URL) throws -> String {
        SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
    }

    /// The network learned once for the tests that need one (from the first copy learned in this process).
    nonisolated(unsafe) static var learnedNetwork: Data?

    static func learn(_ folder: URL, progress: @escaping (Double) -> Bool = { _ in true }) throws -> (JoinNetwork.Outcome, TimeInterval) {
        let t = Date()
        let outcome = try JoinNetwork.learn(in: folder, progress: progress)
        let time = Date().timeIntervalSince(t)
        if case .learned = outcome, learnedNetwork == nil {
            learnedNetwork = try Data(contentsOf: folder.appendingPathComponent(JoinNetwork.fileName))
        }
        return (outcome, time)
    }

    static func network() throws -> Data {
        if let d = learnedNetwork { return d }
        let folder = try voiceCopy("learn")
        defer { try? FileManager.default.removeItem(at: folder) }
        let (outcome, time) = try learn(folder)
        print("[join net] learned in \(String(format: "%.0f", time)) s: \(outcome)")
        return try XCTUnwrap(learnedNetwork, "\(outcome)")
    }

    /// Learning the same voice twice gives the same file (a fixed seed, a fixed number of steps, one thread), which
    /// the engine accepts; progress goes from 0 to 1; the switch is left as it was.
    func testLearningIsDeterministic() throws {
        let folder = try Self.voiceCopy("deterministic")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent(JoinNetwork.fileName)
        XCTAssertFalse(JoinNetwork.isPresent(in: folder))
        XCTAssertNil(JoinNetwork.validity(in: folder))
        var fractions: [Double] = []
        let (first, t1) = try Self.learn(folder) { fractions.append($0); return true }
        guard case .learned(let accuracy, let plain) = first else { return XCTFail("\(first)") }
        XCTAssertGreaterThan(accuracy, plain, "the network ranks the real next unit first more often")
        XCTAssertEqual(fractions, fractions.sorted(), "progress only goes forward")
        XCTAssertEqual(fractions.last, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path + ".part"))
        let sha1 = try Self.sha256(file)
        let valid = try XCTUnwrap(JoinNetwork.validity(in: folder))
        XCTAssertEqual(valid.accuracy, accuracy)
        XCTAssertEqual(valid.plainAccuracy, plain)
        XCTAssertFalse(JoinNetwork.isEnabled(in: folder), "learning does not switch it on")

        try FileManager.default.removeItem(at: file)
        let (second, t2) = try Self.learn(folder)
        XCTAssertEqual(second, first)
        XCTAssertEqual(try Self.sha256(file), sha1, "the same network twice")
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
        print(String(format: "[join net] learned twice in %.0f s and %.0f s: %.1f%% held out (plain join cost %.1f%%), %.1f MB, SHA-256 %@",
                     t1, t2, accuracy * 100, plain * 100, Double(size) / 1_048_576, sha1))
    }

    /// A stop (progress returning false, or the cancel token) writes nothing.
    func testCancelledLearningWritesNothing() throws {
        let folder = try Self.voiceCopy("cancel")
        defer { try? FileManager.default.removeItem(at: folder) }
        var calls = 0
        let outcome = try JoinNetwork.learn(in: folder) { _ in calls += 1; return calls < 3 }
        XCTAssertEqual(outcome, .cancelled)
        let token = CancelToken()
        token.cancel()
        XCTAssertEqual(try JoinNetwork.learn(in: folder, cancel: token), .cancelled)
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertFalse(files.contains { $0.hasPrefix("join.fasihnet") }, "\(files)")
    }

    /// The switch, and the files a saved voice pack leaves out.
    func testSwitch() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("JoinNetworkTests-switch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertFalse(JoinNetwork.isEnabled(in: folder))
        try JoinNetwork.setEnabled(true, in: folder)
        try JoinNetwork.setEnabled(true, in: folder)
        XCTAssertTrue(JoinNetwork.isEnabled(in: folder))
        XCTAssertFalse(JoinNetwork.isValid(in: folder), "no network: nothing to use")
        try Data("not a network".utf8).write(to: folder.appendingPathComponent(JoinNetwork.fileName))
        XCTAssertTrue(JoinNetwork.isPresent(in: folder))
        XCTAssertFalse(JoinNetwork.isValid(in: folder), "not a voice's network")
        try JoinNetwork.setEnabled(false, in: folder)
        XCTAssertFalse(JoinNetwork.isEnabled(in: folder))
        try JoinNetwork.remove(in: folder)
        XCTAssertFalse(JoinNetwork.isPresent(in: folder))
        XCTAssertEqual(JoinNetwork.deviceFiles, ["join.fasihnet", "join.fasihnet.part", "join.on"])
    }

    final class Collect: SpeechSink {
        var samples: [Int16] = []
        func write(_ s: [Int16]) { samples += s }
        func mark(_ name: String) {}
    }

    struct Speaker {
        let engine: SpeechEngine
        let options: SpeakOptions
        func say(_ text: String, _ voice: String) -> [Int16] {
            var o = options
            o.arabicVoice = voice
            let sink = Collect()
            engine.speak(SpeechSequence(text: text), primary: voice, options: o, sink: sink, cancel: CancelToken())
            return sink.samples
        }
    }

    func speaker(_ folders: [URL]) throws -> Speaker {
        let settings = FasihSettings()
        let pipeline = SynthesisHost.shared.textPipeline()
        pipeline.preload(options: settings.pipelineOptions)
        let paths = VoiceLibrary.shared.resourcePaths(quality: settings.engineQuality) + folders.map(\.path)
        let engine = try XCTUnwrap(SpeechEngine(dataPath: FasihPaths.shared.engineData.path, resourcePaths: paths, pipeline: pipeline))
        return Speaker(engine: engine, options: settings.speakOptions(forSystem: true))
    }

    /// Memory in use by malloc, in MB (unlike the footprint, not hidden by memory an earlier test freed).
    static func heapMB() -> Double {
        var s = malloc_statistics_t()
        malloc_zone_statistics(nil, &s)
        return Double(s.size_in_use) / 1_048_576
    }

    /// The network mapped from join.fasihnet (its codes read where they lie, as half floats) chooses exactly the units
    /// Fasih's own load chooses (the codes expanded into floats in memory, FASIH_JOIN_NET_FLOATS=1): the audio is the
    /// same sample for sample. And it does choose: without the switch, every text may sound different. Loading the
    /// network mapped allocates next to nothing, where the expanded codes take 96 bytes a unit.
    func testMappedNetworkChoosesAsFloats() throws {
        let net = try Self.network()
        let floats = try Self.voiceCopy("floats", name: "JN Floats")
        let mapped = try Self.voiceCopy("mapped", name: "JN Mapped")
        let off = try Self.voiceCopy("off", name: "JN Off")
        defer { for f in [floats, mapped, off] { try? FileManager.default.removeItem(at: f) } }
        for f in [floats, mapped, off] { try net.write(to: f.appendingPathComponent(JoinNetwork.fileName)) }
        for f in [floats, mapped] { try JoinNetwork.setEnabled(true, in: f) }
        let s = try speaker([floats, mapped, off])
        s.engine.warm(["Aseel"])

        // each voice loads (and loads its network) at its first sentence
        setenv("FASIH_JOIN_NET_FLOATS", "1", 1)
        var h0 = Self.heapMB()
        let firstFloats = s.say(Self.texts[0], "JN Floats")
        let floatsMB = Self.heapMB() - h0
        unsetenv("FASIH_JOIN_NET_FLOATS")
        h0 = Self.heapMB()
        let firstMapped = s.say(Self.texts[0], "JN Mapped")
        let mappedMB = Self.heapMB() - h0
        let header = try FileHandle(forReadingFrom: mapped.appendingPathComponent("units.bin")).read(upToCount: 12) ?? Data()
        let units = header.count == 12 ? Int(header[8]) | Int(header[9]) << 8 | Int(header[10]) << 16 | Int(header[11]) << 24 : 0
        let codesMB = Double(units * 96) / 1_048_576
        XCTAssertEqual(firstFloats, firstMapped, Self.texts[0])
        var differs = 0
        for text in Self.texts {
            let a = s.say(text, "JN Floats"), b = s.say(text, "JN Mapped"), c = s.say(text, "JN Off")
            XCTAssertFalse(a.isEmpty, text)
            XCTAssertEqual(a, b, "mapped and expanded networks choose alike: \(text)")
            if a != c { differs += 1 }
        }
        XCTAssertGreaterThan(differs, 0, "the network changes the choices")
        print(String(format: "[join net] mapped = floats for %d texts; %d of them differ without the network; the voice's first "
                     + "sentence allocated %.1f MB with the codes expanded, %.1f MB mapped (the codes: %.1f MB as floats)",
                     Self.texts.count, differs, floatsMB, mappedMB, codesMB))
        XCTAssertGreaterThan(floatsMB, 0.9 * codesMB, "FASIH_JOIN_NET_FLOATS expands the codes, as Fasih's load does")
        XCTAssertLessThan(mappedMB, floatsMB - 0.9 * codesMB, "mapped, the codes are not copied into memory")
    }

    /// Voice Details' comparison: the same sentence with the network and without it, each from an engine of its own
    /// reading the voice through links, says what a voice switched on and one switched off say; the voice's own switch
    /// and files are not changed, whatever its switch is.
    func testTheComparisonSaysTheVoiceWithAndWithoutItsNetwork() throws {
        let net = try Self.network()
        let voice = try Self.voiceCopy("compare", name: "JN Compare")
        let on = try Self.voiceCopy("compare-on", name: "JN Compare On")
        let off = try Self.voiceCopy("compare-off", name: "JN Compare Off")
        defer { for f in [voice, on, off] { try? FileManager.default.removeItem(at: f) } }
        for f in [voice, on, off] { try net.write(to: f.appendingPathComponent(JoinNetwork.fileName)) }
        try JoinNetwork.setEnabled(true, in: on)
        let s = try speaker([on, off])
        let text = try XCTUnwrap(Self.texts.first { s.say($0, "JN Compare On") != s.say($0, "JN Compare Off") })
        let files = Set(try FileManager.default.contentsOfDirectory(atPath: voice.path))
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("JoinNetworkTests-compare-work-\(UUID().uuidString)")
        let settings = FasihSettings()
        let (with, without) = try NetworkComparison.render(data: voice, text: text, settings: settings, workFolder: work)
        XCTAssertFalse(with.isEmpty)
        XCTAssertNotEqual(with, without, "the network changes the joins")
        // as the app's own speech says it, with the voice's switch on and off
        var o = settings.speakOptions(forSystem: false)
        o.secondaryVoice = nil
        let app = Speaker(engine: s.engine, options: o)
        XCTAssertEqual(with, app.say(text, "JN Compare On"))
        XCTAssertEqual(without, app.say(text, "JN Compare Off"))
        XCTAssertFalse(JoinNetwork.isEnabled(in: voice), "the person's switch is left off")
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: voice.path)), files)
        XCTAssertFalse(FileManager.default.fileExists(atPath: work.path), "the links are removed")
        // the voice switched on: the same two
        try JoinNetwork.setEnabled(true, in: voice)
        let again = try NetworkComparison.render(data: voice, text: text, settings: settings, workFolder: work)
        XCTAssertEqual(again.with, with)
        XCTAssertEqual(again.without, without)
        XCTAssertTrue(JoinNetwork.isEnabled(in: voice), "and left on")
        print("[join net] comparison: \(with.count) samples with the network, \(without.count) without")
    }

    /// The engine never learns: a voice switched on without a network speaks with the plain join cost and writes
    /// nothing. When the app's network appears, the voice, still loaded, takes it at its next look at the switch
    /// (at most two seconds), and then speaks as a voice that had it from the start.
    func testEngineNeverLearnsAndTakesALaterNetwork() throws {
        let net = try Self.network()
        let late = try Self.voiceCopy("late", name: "JN Late")
        let ready = try Self.voiceCopy("ready", name: "JN Ready")
        let off = try Self.voiceCopy("plain", name: "JN Plain")
        defer { for f in [late, ready, off] { try? FileManager.default.removeItem(at: f) } }
        try JoinNetwork.setEnabled(true, in: late)
        try net.write(to: ready.appendingPathComponent(JoinNetwork.fileName))
        try JoinNetwork.setEnabled(true, in: ready)
        let s = try speaker([late, ready, off])
        // a text the network says differently
        let text = try XCTUnwrap(Self.texts.first { s.say($0, "JN Ready") != s.say($0, "JN Plain") })
        let before = s.say(text, "JN Late")
        XCTAssertEqual(before, s.say(text, "JN Plain"), "no network yet: the plain join cost")
        Thread.sleep(forTimeInterval: 2.5)
        _ = s.say(Self.texts[0], "JN Late")
        let files = try FileManager.default.contentsOfDirectory(atPath: late.path)
        XCTAssertFalse(files.contains { $0.hasPrefix("join.fasihnet") }, "the engine learned nothing: \(files)")

        try net.write(to: late.appendingPathComponent(JoinNetwork.fileName))
        Thread.sleep(forTimeInterval: 2.5)
        let after = s.say(text, "JN Late")
        XCTAssertEqual(after, s.say(text, "JN Ready"), "the network learned later is used")
        XCTAssertNotEqual(after, before)
    }
}
