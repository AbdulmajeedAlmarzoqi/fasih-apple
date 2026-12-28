import CryptoKit
@testable import FasihEngine
@testable import FasihKit
import FasihText
import Foundation
import XCTest

/// A premium voice's join network (Fasih 2.2's Voice networks): learned by the app (JoinNetwork.learn, Fasih's
/// fasih-us-learn), the same file every time; loaded by the engine mapped from join.fasihnet, choosing the same units
/// as Fasih's own load (its codes kept in half precision); never learned by the engine. Opt-in, as learning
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
    /// the engine accepts; progress goes from 0 to 1, as the time goes; the switch is left as it was. The file is of
    /// this version (Fasih 3.1's 3), and its header holds the accuracies Voice Details shows.
    func testLearningIsDeterministic() throws {
        let folder = try Self.voiceCopy("deterministic")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent(JoinNetwork.fileName)
        XCTAssertFalse(JoinNetwork.isPresent(in: folder))
        XCTAssertNil(JoinNetwork.validity(in: folder))
        XCTAssertEqual(JoinNetwork.condition(in: folder), .none)
        var fractions: [Double] = []
        var times: [TimeInterval] = []
        let start = Date()
        let (first, t1) = try Self.learn(folder) { fractions.append($0); times.append(Date().timeIntervalSince(start)); return true }
        guard case .learned(let accuracy, let plain) = first else { return XCTFail("\(first)") }
        XCTAssertGreaterThan(accuracy, plain, "the network ranks the real next unit first more often")
        XCTAssertEqual(fractions, fractions.sorted(), "progress only goes forward")
        XCTAssertEqual(fractions.last, 1)
        // the fraction goes as the time does (learning four passes takes most of it, measuring the units a quarter):
        // a quarter, a half and three quarters are said within a tenth of the time from when they are reached
        let total = try XCTUnwrap(times.last)
        for q in [0.25, 0.5, 0.75] {
            let at = try XCTUnwrap(zip(fractions, times).first { $0.0 >= q }?.1)
            XCTAssertEqual(at / total, q, accuracy: 0.1, "\(Int(q * 100))% said after \(Int(100 * at / total))% of the time")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path + ".part"))
        let sha1 = try Self.sha256(file)
        let valid = try XCTUnwrap(JoinNetwork.validity(in: folder))
        XCTAssertEqual(valid.accuracy, accuracy)
        XCTAssertEqual(valid.plainAccuracy, plain)
        let header = try XCTUnwrap(JoinNetwork.header(in: folder))
        XCTAssertEqual(header.version, JoinNetwork.version, "the engine writes the version FasihLearn.h says")
        XCTAssertEqual(header.version, 3)
        XCTAssertTrue(header.isCurrent)
        XCTAssertEqual(header.accuracy, JoinNetwork.Accuracy(network: accuracy, plain: plain), "read from the file, as learned")
        XCTAssertEqual(JoinNetwork.condition(in: folder), .learned(header.accuracy))
        XCTAssertFalse(JoinNetwork.isEnabled(in: folder), "learning does not switch it on")

        try FileManager.default.removeItem(at: file)
        let (second, t2) = try Self.learn(folder)
        XCTAssertEqual(second, first)
        XCTAssertEqual(try Self.sha256(file), sha1, "the same network twice")
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
        print(String(format: "[join net] learned twice in %.0f s and %.0f s: %.1f%% held out (plain join cost %.1f%%), %.1f MB, SHA-256 %@",
                     t1, t2, accuracy * 100, plain * 100, Double(size) / 1_048_576, sha1))
        print("[join net] progress said at " + [0.25, 0.5, 0.75].compactMap { q in
            zip(fractions, times).first { $0.0 >= q }.map { String(format: "%.0f%%: %.0f%% of the time", q * 100, 100 * $0.1 / total) }
        }.joined(separator: ", "))
    }

    /// A network file as `join_net::build` writes its header: version, units, phones, stamp, scale, accuracies.
    static func header(version: UInt32, units: UInt32 = 100, network: Double = 0.95, plain: Double = 0.58, magic: UInt32 = 0x314E_4A46) -> Data {
        var d = Data()
        for v in [magic, version, units, 40] { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        withUnsafeBytes(of: UInt64(1234).littleEndian) { d.append(contentsOf: $0) }
        for v in [1.0, plain, network] { withUnsafeBytes(of: v.bitPattern.littleEndian) { d.append(contentsOf: $0) } }
        return d + Data(repeating: 0, count: 64)
    }

    /// The header, read without the voice: its version, and the accuracies Voice Details shows. A file of version 1
    /// (learned before Fasih 2.23) is out of date, learned by an earlier Fasih; one of this version that is not the
    /// voice's (no voice here), or no network at all, is out of date for other recordings.
    func testTheHeaderSaysTheVersionAndTheAccuracies() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("JoinNetworkTests-header-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent(JoinNetwork.fileName)
        XCTAssertEqual(JoinNetwork.condition(in: folder), .none)
        try Self.header(version: 3, network: 0.9523, plain: 0.5763).write(to: file)
        let h = try XCTUnwrap(JoinNetwork.header(in: folder))
        XCTAssertEqual(h, JoinNetwork.Header(version: 3, units: 100, phones: 40, accuracy: .init(network: 0.9523, plain: 0.5763)))
        XCTAssertTrue(h.isCurrent)
        XCTAssertEqual(JoinNetwork.condition(in: folder), .outdated(.otherRecordings), "not this (missing) voice's")
        for version in [1, 2] {
            try Self.header(version: UInt32(version)).write(to: file)
            XCTAssertEqual(JoinNetwork.header(in: folder)?.version, version)
            XCTAssertEqual(JoinNetwork.header(in: folder)?.isCurrent, false)
            XCTAssertEqual(JoinNetwork.condition(in: folder), .outdated(.earlierFasih))
        }
        try Self.header(version: 2, magic: 0x1234_5678).write(to: file)
        XCTAssertNil(JoinNetwork.header(in: folder), "not a network")
        XCTAssertEqual(JoinNetwork.condition(in: folder), .outdated(.otherRecordings))
        try Data(Self.header(version: 2).prefix(47)).write(to: file)
        XCTAssertNil(JoinNetwork.header(in: folder), "too short")
        // what diagnostics say of it, from the header alone
        XCTAssertEqual(Diagnostics.network(on: true, present: true, header: h), "on, learned 95.2% (57.6% without)")
        XCTAssertEqual(Diagnostics.network(on: true, present: true, header: JoinNetwork.Header(version: 1, units: 1, phones: 1, accuracy: .init(network: 0.9, plain: 0.5))),
                       "on, learned by an earlier Fasih (version 1), not used")
        XCTAssertEqual(Diagnostics.network(on: false, present: false, header: nil), "off, not learned")
        XCTAssertEqual(Diagnostics.network(on: false, present: true, header: nil), "off, damaged, not used")
    }

    /// A network from elsewhere (iCloud) that doesn't fit the voice takes nothing's place: the voice's own file stays,
    /// and the copy is deleted.
    func testANetworkThatDoesNotFitReplacesNothing() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("JoinNetworkTests-install-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let own = Self.header(version: 1)
        try own.write(to: folder.appendingPathComponent(JoinNetwork.fileName))
        let incoming = folder.appendingPathComponent(JoinNetwork.fileName + ".icloud")
        try Self.header(version: 3).write(to: incoming)
        XCTAssertFalse(JoinNetwork.install(incoming, in: folder))
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(JoinNetwork.fileName)), own)
        XCTAssertFalse(FileManager.default.fileExists(atPath: incoming.path))
    }

    /// A network learned by an earlier Fasih (version 1, as Fasih 2.2 wrote it before 2.23, here the same network with
    /// its version changed): the engine doesn't use it (the voice speaks with the plain joins, its switch on), Voice
    /// Details says it is out of date, and a copy of it from elsewhere never takes the place of this version's. Learned
    /// again, the voice uses it; and this version's from elsewhere takes the old one's place.
    func testANetworkOfAnEarlierFasihIsNotUsedUntilItLearnsAgain() throws {
        let net = try Self.network()
        var v1 = net
        v1.replaceSubrange(4..<8, with: withUnsafeBytes(of: UInt32(1).littleEndian) { Data($0) })
        let old = try Self.voiceCopy("v1", name: "JN Old")
        let ready = try Self.voiceCopy("v2", name: "JN New")
        let plain = try Self.voiceCopy("v1-plain", name: "JN No Net")
        defer { for f in [old, ready, plain] { try? FileManager.default.removeItem(at: f) } }
        try v1.write(to: old.appendingPathComponent(JoinNetwork.fileName))
        try net.write(to: ready.appendingPathComponent(JoinNetwork.fileName))
        for f in [old, ready] { try JoinNetwork.setEnabled(true, in: f) }
        XCTAssertEqual(JoinNetwork.condition(in: old), .outdated(.earlierFasih))
        XCTAssertNil(JoinNetwork.validity(in: old))
        XCTAssertEqual(JoinNetwork.header(in: old)?.isCurrent, false)
        let s = try speaker([old, ready, plain])
        let text = try XCTUnwrap(Self.texts.first { s.say($0, "JN New") != s.say($0, "JN No Net") })
        XCTAssertEqual(s.say(text, "JN Old"), s.say(text, "JN No Net"), "a version 1 network is not used")
        XCTAssertTrue(JoinNetwork.isEnabled(in: old), "its switch stays as the person left it")

        // a version 1 copy from elsewhere doesn't take this version's place
        let incoming = ready.appendingPathComponent(JoinNetwork.fileName + ".icloud")
        try v1.write(to: incoming)
        XCTAssertFalse(JoinNetwork.install(incoming, in: ready))
        XCTAssertEqual(try Data(contentsOf: ready.appendingPathComponent(JoinNetwork.fileName)), net)
        // this version's from elsewhere takes the old one's, with its date (when it was learned)
        let learned = Date(timeIntervalSince1970: 1_800_000_000)
        try net.write(to: incoming)
        try FileManager.default.setAttributes([.modificationDate: learned], ofItemAtPath: incoming.path)
        let other = try Self.voiceCopy("v2-other", name: "JN Other")
        defer { try? FileManager.default.removeItem(at: other) }
        try v1.write(to: other.appendingPathComponent(JoinNetwork.fileName))
        let incomingOther = other.appendingPathComponent(JoinNetwork.fileName + ".icloud")
        try FileManager.default.moveItem(at: incoming, to: incomingOther)
        XCTAssertTrue(JoinNetwork.install(incomingOther, in: other))
        XCTAssertEqual(JoinNetwork.condition(in: other), .learned(try XCTUnwrap(JoinNetwork.header(of: other.appendingPathComponent(JoinNetwork.fileName))).accuracy))
        XCTAssertEqual(try XCTUnwrap(JoinNetwork.fileInfo(in: other)).learned.timeIntervalSince1970, learned.timeIntervalSince1970, accuracy: 1)

        // learned again: the engine, which looks at the file every two seconds, takes it
        let (outcome, time) = try Self.learn(old)
        guard case .learned = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(JoinNetwork.header(in: old)?.version, JoinNetwork.version)
        XCTAssertEqual(try Data(contentsOf: old.appendingPathComponent(JoinNetwork.fileName)), net, "the same network as learned anew")
        Thread.sleep(forTimeInterval: 2.5)
        XCTAssertEqual(s.say(text, "JN Old"), s.say(text, "JN New"), "learned again, it is used")
        print(String(format: "[join net] a version 1 network: not used; learned again in %.0f s", time))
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
    /// Fasih's own load chooses (the codes copied into memory, FASIH_JOIN_NET_FLOATS=1): the audio is the
    /// same sample for sample. And it does choose: without the switch, every text may sound different. Loading the
    /// network mapped allocates next to nothing. Fasih 3.1.2 also keeps the in-memory copy in half precision.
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
        // Warm the entire pipeline and shared premium code before either measurement.
        // In isolation the first run also pays for lazy dictionaries and the decoder.
        XCTAssertFalse(s.say(Self.texts[0], "JN Off").isEmpty)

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
        // Two 12-value codes per unit, each a 16-bit float in both the file and the upstream engine.
        let codesMB = Double(units * 2 * 12 * MemoryLayout<UInt16>.stride) / 1_048_576
        XCTAssertGreaterThan(codesMB, 0)
        XCTAssertEqual(firstFloats, firstMapped, Self.texts[0])
        var differs = 0
        for text in Self.texts {
            let a = s.say(text, "JN Floats"), b = s.say(text, "JN Mapped"), c = s.say(text, "JN Off")
            XCTAssertFalse(a.isEmpty, text)
            XCTAssertEqual(a, b, "mapped and copied networks choose alike: \(text)")
            if a != c { differs += 1 }
        }
        XCTAssertGreaterThan(differs, 0, "the network changes the choices")
        print(String(format: "[join net] mapped = copied for %d texts; %d of them differ without the network; the voice's first "
                     + "sentence allocated %.1f MB with the codes copied, %.1f MB mapped (the codes: %.1f MB as half floats)",
                     Self.texts.count, differs, floatsMB, mappedMB, codesMB))
        XCTAssertGreaterThan(floatsMB, 0.9 * codesMB, "the in-memory comparison loads every code")
        XCTAssertLessThan(floatsMB, codesMB + 8, "half-precision codes stay compact even when read into memory")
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
