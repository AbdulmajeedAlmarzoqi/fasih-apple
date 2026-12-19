import CryptoKit
import FasihPhonon
import Foundation
import XCTest

/// CPhonon against upstream's phonon_host.c, sample for sample and block for block: a sequence of requests (the same
/// chain throughout, so what it learns carries over) on a synthetic signal that has what speech has for the chain
/// (an onset after near silence, short and long pauses, a fade, loud peaks, the model's closing silence), across
/// tempo, pitch, gain, tone and pause values, on a fast and on a slow computer (a clock that moves by a fixed step at
/// every reading, so the hold-back decides the same way every run; the first frame may take longer, the model's
/// start-up), waiting before speaking and starting at once (upstream's 'H'), with a stop and a refused request.
///
/// Always: the output's SHA-256 per request against Fixtures/chain_upstream.json, made from upstream's own C. With
/// upstream's checkout (FASIH_REPO, or ../upstream/Fasih beside the package): upstream's file is compiled with
/// Tools/phonon/chain_reference.c (and upstream's Sonic) and run on the same requests, and the outputs compared sample by sample, and the
/// timing log's lines word for word (FASIH_PHONON_WRITE_FIXTURE=1 writes the fixture from it).
final class ChainTests: XCTestCase {
    struct Case {
        var text: String
        var request: PhononRequest
        /// Nanoseconds the clock moves at each reading (what a frame "takes").
        var stepNS: Int64 = 1_000_000
        /// What the first frame takes (the model's start-up); 0: `stepNS`.
        var firstStepNS: Int64 = 0
        var stopAtFrame: Int32 = -1
        /// Upstream's 'H': wait until the sound cannot break (true), or start at once.
        var hold = true
        /// Upstream's 'A' (3.0): seconds of sound still to be heard before this request.
        var ahead: Float = 0
        var frameSize: UInt32 = 1920
        var samples: [Float]
    }

    // MARK: - the signal

    /// A deterministic signal (integer arithmetic only, so it is the same everywhere): segments of near silence and of
    /// voiced sound (two periodic waves and noise under an envelope).
    static func signal(seed: UInt32, segments: [(seconds: Double, voiced: Bool, period: Int, peak: Int)]) -> [Float] {
        var state = seed
        func noise() -> Int {
            state = state &* 1_664_525 &+ 1_013_904_223
            return Int(state >> 16) - 32768
        }
        var out: [Float] = []
        for seg in segments {
            let n = Int(seg.seconds * 24000)
            for i in 0..<n {
                guard seg.voiced else {
                    out.append(Float(noise() / 1024) / 32768)        // about -60 dBFS
                    continue
                }
                let p = seg.period
                let saw = (i % p) * 2 * 1000 / p - 1000                 // -1000...1000
                let q = p * 3 / 7 + 5
                let tri = abs((i % q) * 4000 / q - 2000) - 1000          // -1000...1000
                let ramp = min(i, n - 1 - i, 2400)                       // 100 ms in and out
                let env = ramp * 1000 / 2400                             // 0...1000
                let v = (saw * 6 + tri * 3 + noise() / 33) * env / 1000 * seg.peak / 10000
                out.append(Float(max(-32767, min(32767, v))) / 32768)
            }
        }
        return out
    }

    static func speechLike(seed: UInt32, peak: Int = 16000) -> [Float] {
        signal(seed: seed, segments: [(0.25, false, 0, 0), (0.6, true, 120, peak), (0.05, false, 0, 0),
                                      (0.4, true, 96, peak * 9 / 5), (0.7, false, 0, 0), (0.5, true, 150, peak),
                                      (0.12, false, 0, 0), (0.3, true, 110, peak / 2), (0.8, false, 0, 0)])
    }

    /// 1.2 s of speech, a 0.6 s pause (Phonon's at a comma), 0.5 s of speech (the last words), then the model's own end.
    static let pausedWords = signal(seed: 5, segments: [(1.2, true, 180, 16000), (0.6, false, 0, 0), (0.5, true, 200, 16000),
                                                        (0.25, false, 0, 0)])

    /// A word or a letter: a short sound, then the model's closing silence.
    static func shortWord(seed: UInt32, seconds: Double = 0.12) -> [Float] {
        signal(seed: seed, segments: [(0.1, false, 0, 0), (seconds, true, 140, 16000), (1.6, false, 0, 0)])
    }

    static let longText = "ذَهَبَ الوَلَدُ إِلَى المَدْرَسَةِ صَبَاحًا، وَقَرَأَ كِتَابًا جَدِيدًا عَنْ تَارِيخِ المُدُنِ القَدِيمَةِ."
    static let shortText = "نَعَمْ"
    static let letter = "بَ"

    static func cases() -> [Case] {
        let a = speechLike(seed: 1), b = speechLike(seed: 7, peak: 26000), c = speechLike(seed: 13, peak: 9000)
        func r(_ tempo: Float, _ pitch: Float, _ gain: Float, _ eq: [Float] = [0, 0, 0], _ maxPause: Float = 0.3) -> PhononRequest {
            PhononRequest(tempo: tempo, pitch: pitch, gain: gain, eq: eq, maxPause: maxPause)
        }
        return [
            Case(text: longText, request: r(1, 1, 1), samples: a),
            Case(text: longText, request: r(1.7, 1, 3.5, [-4, 2, -3], 0.18), samples: b),
            Case(text: longText, request: r(1, 1.3, 1), samples: c),
            Case(text: longText, request: r(0.5, 0.7, 2, [9, -9, 9], 0.6), samples: a),
            Case(text: longText, request: r(2.8, 1.1, 15, [2, 0, -1.5], 0.06), samples: b),
            Case(text: longText, request: r(4.6, 1, 1, [0, 0, 0], 0.065), samples: c),
            Case(text: longText, request: r(7.5, 1.6, 0.5, [-12, 12, 0.04], 0.06), samples: a),
            Case(text: longText, request: r(0.4, 0.6, 1, [0, 0, 0], 0.01), samples: b),
            Case(text: longText, request: r(1.005, 1, 1), samples: c),
            // a short text: the early stop in the first long pause, and on a slow computer the word held back whole
            Case(text: shortText, request: r(1, 1, 1), stepNS: 200_000_000, samples: a),
            // a computer slower than the speech: the hold-back
            Case(text: longText, request: r(1, 1, 1), stepNS: 120_000_000, samples: b),
            Case(text: longText, request: r(2.3, 1.2, 1), stepNS: 60_000_000, samples: c),
            // stopped at the tenth frame: what was held back is dropped
            Case(text: longText, request: r(1, 1, 1), stepNS: 150_000_000, stopAtFrame: 10, samples: a),
            Case(text: longText, request: r(1, 1, 1), stopAtFrame: 30, samples: b),
            // refused: out of range
            Case(text: longText, request: r(9, 1, 1), samples: a),
            Case(text: longText, request: r(1, 1, 17), samples: a),
            // frames given in other sizes than 80 ms, and Latin text
            Case(text: "Hello there, 25 friends: this is a test.", request: r(1.3, 0.9, 1.2), frameSize: 1000, samples: c),
            Case(text: "Bonjour à tous", request: r(1, 1, 1), frameSize: 4096, samples: b),
            // silence only: nothing starts, the limiter's 240 samples come out
            Case(text: longText, request: r(1, 1, 1), samples: signal(seed: 3, segments: [(1.0, false, 0, 0)])),
            Case(text: longText, request: r(1.4, 1, 1), samples: a),
            // 2.23: starting at once (the setting's default) on a slow computer, and with a stop
            Case(text: longText, request: r(1, 1, 1), stepNS: 120_000_000, hold: false, samples: b),
            Case(text: longText, request: r(2.3, 1.2, 1), stepNS: 60_000_000, hold: false, samples: c),
            Case(text: longText, request: r(1, 1, 1), stepNS: 150_000_000, stopAtFrame: 10, hold: false, samples: a),
            // the model's start-up in the first frame, then a fast computer: the steady pace decides, not the start
            Case(text: longText, request: r(1, 1, 1), stepNS: 20_000_000, firstStepNS: 700_000_000, samples: b),
            Case(text: longText, request: r(1.7, 1, 1), stepNS: 40_000_000, firstStepNS: 500_000_000, samples: c),
            // a computer near the speech's pace: measured on a few more frames before the sound starts
            Case(text: longText, request: r(1, 1, 1), stepNS: 66_000_000, firstStepNS: 300_000_000, samples: a),
            Case(text: longText, request: r(1, 1, 1), stepNS: 75_000_000, samples: b),
            // a letter or a short word on a slow computer: held whole, and going once its sound has stopped
            Case(text: letter, request: r(1, 1, 1), stepNS: 150_000_000, samples: shortWord(seed: 21)),
            Case(text: letter, request: r(1, 1, 1), stepNS: 150_000_000, hold: false, samples: shortWord(seed: 22)),
            Case(text: shortText, request: r(2, 1, 1), stepNS: 200_000_000, samples: shortWord(seed: 23, seconds: 0.25)),
            // ...and on a computer that keeps up, not held whole
            Case(text: letter, request: r(1, 1, 1), stepNS: 75_000_000, samples: shortWord(seed: 24)),
            Case(text: longText, request: r(1, 1, 1), samples: a),
            // 46b2691: a pause inside a sentence past 70% of the frames expected (the early stop waits 1.5 s), and
            // Sonic at the speeds VoiceOver asks for most
            Case(text: "تم التسليم", request: r(1, 1, 1), samples: pausedWords),
            Case(text: "تم التسليم", request: r(1.4, 1, 1), stepNS: 30_000_000, samples: pausedWords),
            Case(text: longText, request: r(0.964, 1, 1), samples: b),
            Case(text: longText, request: r(2, 1, 1, [0, 0, 0], 0.15), samples: c),
            Case(text: longText, request: r(3.6, 1.05, 1), samples: a),
            Case(text: longText, request: r(2, 1.3, 1), samples: b),
            // 3.0: frames handed over in batches, on a computer that keeps up
            Case(text: longText, request: r(1, 1, 1), stepNS: 60_000_000, frameSize: 5760, samples: b),
            Case(text: longText, request: r(1, 1, 1), stepNS: 60_000_000, frameSize: 5760, samples: c),
            Case(text: longText, request: r(2.3, 1, 1), stepNS: 5_000_000, samples: b),
            Case(text: letter, request: r(2.3, 1, 1), stepNS: 5_000_000, samples: shortWord(seed: 31)),
            // the first frames carry the start-up: the sound starts once three more are known
            Case(text: longText, request: r(2.3, 1, 1), stepNS: 8_000_000, firstStepNS: 120_000_000, samples: c),
            Case(text: longText, request: r(2.3, 1, 1), stepNS: 8_000_000, firstStepNS: 120_000_000, hold: false, samples: a),
            // 3.0 (27f8749): sound still to be heard before a request: it holds back that much less, or nothing
            Case(text: longText, request: r(1, 1, 1), stepNS: 90_000_000, ahead: 0.3, samples: b),
            Case(text: longText, request: r(1, 1, 1), stepNS: 90_000_000, ahead: 8, samples: b),
            Case(text: longText, request: r(2.3, 1, 1), stepNS: 30_000_000, firstStepNS: 200_000_000, ahead: 0.08, samples: c),
            Case(text: letter, request: r(1, 1, 1), stepNS: 150_000_000, ahead: 0.5, samples: shortWord(seed: 41)),
            Case(text: longText, request: r(1, 1, 1), stepNS: 90_000_000, hold: false, ahead: 1, samples: a),
            // 3.0 (45a9c68): a long sentence keeps a cushion on a quick computer, and a word none
            Case(text: longText + " " + longText + " " + longText, request: r(1, 1, 1), stepNS: 10_000_000, samples: a + b + c),
            Case(text: shortText, request: r(1, 1, 1), stepNS: 10_000_000, samples: shortWord(seed: 42, seconds: 0.3)),
        ]
    }

    // MARK: - CPhonon

    /// The output stream as upstream's host writes it: blocks of uint32 count + int16 samples, then uint32 0 (or
    /// 0xFFFFFFFF for a refused request). `log` hears the timing log's lines.
    static func runOurs(_ cases: [Case], log: ((String) -> Void)? = nil) -> [Data] {
        let chain = PhononChain()
        var ns: Int64 = 1000 * 1_000_000_000
        var step: Int64 = 0, first: Int64 = 0, reads = 0
        chain.setClock {
            let sec = ns / 1_000_000_000, nsec = ns % 1_000_000_000
            ns += reads == 0 && first > 0 ? first : step
            reads += 1
            return Double(sec) + Double(nsec) * 1e-9
        }
        var out: [Data] = []
        for c in cases {
            step = c.stepNS
            first = c.firstStepNS
            reads = 0
            chain.hold = c.hold
            var d = Data()
            func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
            var frame = 0
            do {
                let end = try chain.run(c.text, request: c.request, ahead: Double(c.ahead), shouldStop: { Int32(frame) == c.stopAtFrame },
                                        silentFrames: .max, log: log, frames: { _, give in
                    let size = Int(c.frameSize)
                    var at = 0
                    while at < c.samples.count {
                        let n = min(size, c.samples.count - at)
                        let go = c.samples.withUnsafeBufferPointer { give(UnsafeBufferPointer(rebasing: $0[at..<at + n])) }
                        if !go { return .stopped }
                        at += n
                        frame += 1
                    }
                    return .done
                }, audio: { block in
                    u32(UInt32(block.count))
                    d.append(contentsOf: UnsafeRawBufferPointer(block))
                    return true
                })
                _ = end
                u32(0)
            } catch {
                u32(0xFFFF_FFFF)
            }
            out.append(d)
        }
        return out
    }

    static func sha256(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }

    static var fixtureURL: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/chain_upstream.json")
    }

    func testMatchesUpstreamFixture() throws {
        let data = try Data(contentsOf: Self.fixtureURL)
        let want = try JSONDecoder().decode([String].self, from: data)
        let got = Self.runOurs(Self.cases()).map(Self.sha256)
        XCTAssertEqual(got.count, want.count)
        for (k, (g, w)) in zip(got, want).enumerated() {
            XCTAssertEqual(g, w, "request \(k) differs from upstream's output")
        }
    }

    // MARK: - upstream's own C, when its checkout is there

    static var upstream: URL? {
        let env = ProcessInfo.processInfo.environment["FASIH_REPO"]
        let repo = env.map { URL(fileURLWithPath: $0) } ?? URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("upstream/Fasih")
        let host = repo.appendingPathComponent("addon_src/phonon_host/phonon_host.c")
        return FileManager.default.fileExists(atPath: host.path) ? host.deletingLastPathComponent() : nil
    }

    /// Upstream's phonon_host.c compiled with the reference harness, once.
    nonisolated(unsafe) static var builtReference: URL?
    static func reference() throws -> URL {
        if let builtReference { return builtReference }
        guard let dir = upstream else { throw XCTSkip("upstream's checkout not found (set FASIH_REPO)") }
        let tool = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Tools/phonon/chain_reference.c")
        let exe = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-chain-reference-\(getpid())")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        // upstream's host changes the speed with its copy of Sonic (46b2691 on)
        let sonic = dir.deletingLastPathComponent().appendingPathComponent("sonic/sonic.c")
        p.arguments = ["clang", "-O2", "-ffp-contract=off", "-I", dir.path, tool.path, sonic.path, "-o", exe.path]
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw XCTSkip("the reference could not be compiled") }
        builtReference = exe
        return exe
    }

    static func requestFile(_ cases: [Case]) -> Data {
        var d = Data("FPRQ".utf8)
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func put(_ f: Float) { put(f.bitPattern) }
        put(UInt32(cases.count))
        for c in cases {
            let t = Array(c.text.utf8)
            put(UInt32(t.count))
            d.append(contentsOf: t)
            let r = c.request
            for f in [r.tempo, r.pitch, r.gain, r.eq[0], r.eq[1], r.eq[2], r.maxPause] { put(f) }
            put(c.stepNS)
            put(c.firstStepNS)
            put(c.stopAtFrame)
            put(Int32(c.hold ? 1 : 0))
            put(c.ahead)
            put(c.frameSize)
            put(UInt32(c.samples.count))
            for s in c.samples { put(s) }
        }
        return d
    }

    /// Runs upstream's code on the cases; its output split per request.
    static func runUpstream(_ cases: [Case]) throws -> [Data] { try runUpstreamLogged(cases, profile: false).parts }

    /// The same, and its timing log's lines when `profile` (upstream's FASIH_PROFILE_FILE given).
    static func runUpstreamLogged(_ cases: [Case], profile: Bool = true) throws -> (parts: [Data], lines: [String]) {
        let exe = try reference()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-chain-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let req = dir.appendingPathComponent("requests"), out = dir.appendingPathComponent("out")
        let log = dir.appendingPathComponent("timing.log")
        try requestFile(cases).write(to: req)
        let p = Process()
        p.executableURL = exe
        p.arguments = [req.path, out.path] + (profile ? [log.path] : [])
        try p.run()
        p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0)
        let lines = profile ? try String(contentsOf: log, encoding: .utf8).split(separator: "\n").map(String.init) : []
        let all = try Data(contentsOf: out)
        var parts: [Data] = []
        var at = 0
        func u32() -> UInt32 {
            let v = all[all.startIndex + at..<all.startIndex + at + 4].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
            return UInt32(littleEndian: v)
        }
        while at < all.count {
            let start = at
            while true {
                let n = u32()
                at += 4
                if n == 0 || n == 0xFFFF_FFFF { break }
                at += 2 * Int(n)
            }
            parts.append(all[all.startIndex + start..<all.startIndex + at])
        }
        return (parts, lines)
    }

    /// The blocks of a stream (their sizes) and its samples, to say where two differ.
    static func decode(_ d: Data) -> (blocks: [Int], samples: [Int16], end: UInt32) {
        var blocks: [Int] = [], samples: [Int16] = []
        var at = d.startIndex
        while at + 4 <= d.endIndex {
            let n = UInt32(littleEndian: d[at..<at + 4].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
            at += 4
            if n == 0 || n == 0xFFFF_FFFF { return (blocks, samples, n) }
            blocks.append(Int(n))
            d[at..<at + 2 * Int(n)].withUnsafeBytes { b in samples += b.bindMemory(to: Int16.self).map { Int16(littleEndian: $0) } }
            at += 2 * Int(n)
        }
        return (blocks, samples, 1)
    }

    static func compare(_ ours: [Data], _ theirs: [Data], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(ours.count, theirs.count, file: file, line: line)
        for (k, (o, t)) in zip(ours, theirs).enumerated() where o != t {
            let a = decode(o), b = decode(t)
            let first = zip(a.samples, b.samples).enumerated().first { $0.element.0 != $0.element.1 }?.offset
            XCTFail("request \(k): \(a.samples.count) samples in blocks \(a.blocks.prefix(4))... (end \(a.end)), upstream "
                    + "\(b.samples.count) in \(b.blocks.prefix(4))... (end \(b.end)); first sample that differs: \(first.map(String.init) ?? "none")",
                    file: file, line: line)
        }
    }

    func testMatchesUpstreamLive() throws {
        let cases = Self.cases()
        let theirs = try Self.runUpstream(cases)
        let ours = Self.runOurs(cases)
        Self.compare(ours, theirs)
        // every case says something (or is refused, or stopped before anything was released)
        XCTAssertTrue(theirs.contains { $0.count > 1000 })
        if ProcessInfo.processInfo.environment["FASIH_PHONON_WRITE_FIXTURE"] == "1" {
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted]
            try enc.encode(theirs.map(Self.sha256)).write(to: Self.fixtureURL)
        }
    }

    /// With the timing log on (upstream's FASIH_PROFILE_FILE; the app's detailed diagnostics): the same lines as
    /// upstream's, word for word (the log reads the clock once more when the sound starts, as upstream's does, so the
    /// sound is compared again too).
    func testTimingLogMatchesUpstreamLive() throws {
        let cases = Self.cases()
        let theirs = try Self.runUpstreamLogged(cases)
        var lines: [String] = []
        let ours = Self.runOurs(cases, log: { lines.append($0) })
        Self.compare(ours, theirs.parts)
        XCTAssertGreaterThan(theirs.lines.count, cases.count)
        XCTAssertEqual(lines.count, theirs.lines.count)
        for (k, (o, t)) in zip(lines, theirs.lines).enumerated() where o != t {
            XCTFail("line \(k): \(o)\n  upstream: \(t)")
        }
    }

    // MARK: - what the cases show

    /// The chain does what upstream's comments say, on this signal: no silence at either end, the long pause cut to
    /// max_pause, the speed and the limiter's ceiling.
    func testChainBehaviour() {
        let a = Self.speechLike(seed: 1)
        func run(_ r: PhononRequest, text: String = ChainTests.longText) -> [Int16] {
            Self.decode(Self.runOurs([Case(text: text, request: r, samples: a)])[0]).samples
        }
        let plain = run(PhononRequest())
        // the 0.25 s of near silence before the onset is gone, but 10 ms of it is kept
        let firstLoud = plain.firstIndex { abs($0) > 200 } ?? 0
        XCTAssertLessThan(firstLoud, 24000 / 100 + 2400)
        // 0.6 + 0.05 + 0.4 + 0.3 (long pause capped) + 0.5 + 0.12 + 0.3 s and the 40 ms fade: about 2.3 s, not 3.7
        XCTAssertEqual(Double(plain.count) / 24000, 2.31, accuracy: 0.12)
        let fast = run(PhononRequest(tempo: 2, maxPause: 0.15))
        XCTAssertEqual(Double(plain.count) / Double(fast.count), 2, accuracy: 0.25)
        let loud = run(PhononRequest(gain: 15))
        XCTAssertLessThanOrEqual(loud.map { abs(Int($0)) }.max() ?? 0, Int(0.97 * 32767) + 1)
    }

    /// The speed is changed with Sonic (upstream 2.23, as Fasih's own voices): the sound is as much shorter as the speed
    /// asks at every speed VoiceOver asks for (the pauses, capped at max_pause, left aside), the speech is still there,
    /// and near 1 the sound is left as it is. With the pitch changed, the resampling makes part of the speed and Sonic the
    /// rest.
    func testSonicSpeed() {
        // speech without pauses: its length follows the speed alone
        let speech = Self.signal(seed: 4, segments: [(0.1, false, 0, 0), (2.4, true, 150, 16000), (0.2, false, 0, 0)])
        func run(_ r: PhononRequest) -> [Int16] {
            Self.decode(Self.runOurs([Case(text: ChainTests.longText, request: r, samples: speech)])[0]).samples
        }
        let plain = run(PhononRequest())
        for tempo: Float in [0.5, 0.964, 1.4, 2, 3.6, 5] {
            let out = run(PhononRequest(tempo: tempo))
            // in seconds; what the chain adds whatever the speed (10 ms before the onset, the 40 ms fade, the
            // limiter's 10 ms) is within the margin
            let want = Double(plain.count) / 24000 / Double(tempo)
            XCTAssertEqual(Double(out.count) / 24000, want, accuracy: 0.03 * want + 0.05, "tempo \(tempo)")
            XCTAssertTrue(out.contains { abs($0) > 1000 }, "tempo \(tempo)")
        }
        let high = run(PhononRequest(tempo: 2, pitch: 1.3))
        XCTAssertEqual(Double(high.count) / 24000, Double(plain.count) / 24000 / 2, accuracy: 0.08)
        XCTAssertEqual(run(PhononRequest(tempo: 1.005)), plain, "near 1 the sound is left as it is")
        XCTAssertNotEqual(run(PhononRequest(tempo: 1.02)), plain)
    }

    /// A pause inside a sentence, as Phonon makes at a comma (0.6 s), past 70% of the frames expected: the early stop
    /// (upstream 2.23: after 1.5 s of silence, not 0.4 s) goes on past it to the last words (WhatsApp's "message, time,
    /// Delivered"). A model that keeps making silence is still stopped, after 1.5 s.
    func testEarlyStopWaitsPastAPauseInsideASentence() {
        let text = "تم التسليم"      // few letters: the frames expected are passed before the pause
        func spoken(_ samples: [Float]) -> (seconds: Double, frames: Int, ended: Bool) {
            let chain = PhononChain()
            var out = 0, frames = 0
            let end = try? chain.run(text, request: PhononRequest(), silentFrames: .max, frames: { _, give in
                var at = 0
                while at < samples.count {
                    let n = min(1920, samples.count - at)
                    frames += 1
                    let go = samples[at..<at + n].withUnsafeBufferPointer { give($0) }
                    at += n
                    if !go { return .stopped }
                }
                return .done
            }, audio: { out += $0.count; return true })
            return (Double(out) / 24000, frames, end == .done)
        }
        let said = spoken(Self.pausedWords)
        XCTAssertGreaterThan(said.seconds, 1.9, "the last words are heard")
        XCTAssertTrue(said.ended)
        // speech, then nothing but silence: stopped after 1.5 s of it, not at the model's frame limit
        let rambling = spoken(Self.signal(seed: 6, segments: [(1.0, true, 180, 16000), (6.0, false, 0, 0)]))
        XCTAssertLessThan(Double(rambling.frames) * 0.08, 1.0 + 1.5 + 0.25)
        XCTAssertGreaterThan(Double(rambling.frames) * 0.08, 1.0 + 1.5 - 0.1)
        XCTAssertTrue(rambling.ended)
    }

    // MARK: - when the sound starts (2.23)

    /// One request on a chain of its own, on a clock that moves by `step` seconds at every reading
    /// (`first`: what the first frame takes, the model's start-up): how many frames were given when its first sound was
    /// released, how many in all, its sound and the timing log's lines.
    static func firstSound(_ text: String, _ samples: [Float], request: PhononRequest = PhononRequest(), ahead: Double = 0, hold: Bool,
                           step: Double, first: Double = 0, chain given: PhononChain? = nil)
        -> (at: Int?, frames: Int, sound: [Int16], lines: [String]) {
        let chain = given ?? PhononChain()
        var now = 1000.0, reads = 0
        chain.setClock {
            defer {
                now += reads == 0 && first > 0 ? first : step
                reads += 1
            }
            return now
        }
        chain.hold = hold
        var frames = 0, at: Int?, sound: [Int16] = [], lines: [String] = []
        _ = try? chain.run(text, request: request, ahead: ahead, silentFrames: .max, log: { lines.append($0) }, frames: { _, give in
            var k = 0
            while k < samples.count {
                let n = min(1920, samples.count - k)
                frames += 1
                if !(samples[k..<k + n].withUnsafeBufferPointer { give($0) }) { return .stopped }
                k += n
            }
            return .done
        }, audio: { block in
            if at == nil { at = frames }
            sound += block
            return true
        })
        return (at, frames, sound, lines)
    }

    /// Upstream's 'H': waiting, a slow computer (a frame takes 150 ms, 80 ms of speech) holds a long sentence back
    /// until nearly all of it is made; at once (the setting's default), its first sound goes in the frame where the
    /// speech starts (the fourth: 0.25 s of silence before it). The same sound either way.
    func testHoldModeWaitsOrStartsAtOnce() {
        let b = Self.speechLike(seed: 7)
        let wait = Self.firstSound(Self.longText, b, hold: true, step: 0.15)
        let now = Self.firstSound(Self.longText, b, hold: false, step: 0.15)
        XCTAssertEqual(now.at, 4)
        XCTAssertGreaterThan(wait.at ?? 0, 30, "held back")
        XCTAssertEqual(wait.sound, now.sound)
        // a fast computer waits only for a cushion: 0.6 s of sound, the most a long sentence keeps (45a9c68)
        XCTAssertEqual(Self.firstSound(Self.longText, b, hold: true, step: 0.01).at, 11)
        XCTAssertTrue(PhononChain().hold, "upstream's host waits until it is told")
    }

    /// 3.0: the time whoever takes the sound makes the chain wait is not this device's pace: after a sentence whose sound
    /// was taken slowly (0.2 s a block, as a full queue does), the next one starts as soon as on a device never waited for.
    func testWaitingToHandSoundOverIsNotTheDevicesPace() {
        let b = Self.speechLike(seed: 7)
        func secondStart(takenIn wait: Double) -> Int? {
            let chain = PhononChain()
            var now = 1000.0, at: Int?
            chain.setClock { now += 0.005; return now }
            for sentence in 1...2 {
                var frames = 0
                at = nil
                _ = try? chain.run(Self.longText, request: PhononRequest(tempo: 2.3), silentFrames: .max, frames: { _, give in
                    for k in stride(from: 0, to: b.count, by: 1920) {
                        frames += 1
                        if !(b[k..<min(b.count, k + 1920)].withUnsafeBufferPointer { give($0) }) { return .stopped }
                    }
                    return .done
                }, audio: { _ in
                    if at == nil { at = frames }
                    if sentence == 1 { now += wait }
                    return true
                })
            }
            return at
        }
        XCTAssertNotNil(secondStart(takenIn: 0))
        XCTAssertEqual(secondStart(takenIn: 0.2), secondStart(takenIn: 0))
    }

    /// 3.0: waiting, a long sentence keeps a tenth of its sound back, however fast the device (at 2.3x a frame is 35 ms; 84
    /// of them, 0.29 s); at once, the first frame with sound goes.
    func testWaitingKeepsACushionAtRateBoost() {
        let b = Self.speechLike(seed: 7), fast = PhononRequest(tempo: 2.3)
        let now = Self.firstSound(Self.longText, b, request: fast, hold: false, step: 0.002)
        let wait = Self.firstSound(Self.longText, b, request: fast, hold: true, step: 0.002)
        XCTAssertGreaterThan(wait.at ?? 0, now.at ?? .max)
        XCTAssertLessThanOrEqual(wait.at ?? .max, (now.at ?? 0) + 8)
        XCTAssertEqual(wait.sound, now.sound)
    }

    /// The steady pace decides, not the model's start-up: a first frame that takes 0.7 s, then frames made four times
    /// as fast as they are spoken, starts with the cushion alone, as with no start-up; a computer near the speech's pace
    /// holds back more.
    func testSteadyPaceDecides() {
        let b = Self.speechLike(seed: 7)
        XCTAssertEqual(Self.firstSound(Self.longText, b, hold: true, step: 0.02, first: 0.7).at, 11)
        XCTAssertEqual(Self.firstSound(Self.longText, b, hold: true, step: 0.02).at, 11)
        // near the speech's pace (70 ms a frame for 80 ms of speech): measured on eight frames after the first before
        // the sound starts, and then with enough held back
        let near = Self.firstSound(Self.longText, b, hold: true, step: 0.07)
        XCTAssertGreaterThan(near.at ?? 0, 11)
        XCTAssertLessThan(near.at ?? .max, near.frames)
    }

    /// 3.0 (50ac82c): nothing is learned from one sentence to the next: the same sentence starts at the same frame after a
    /// slow sentence, after a quick one and after short words, as on a new chain.
    func testNothingIsLearnedFromTheSentencesBefore() {
        let b = Self.speechLike(seed: 7)
        func start(after before: (PhononChain) -> Void) -> Int? {
            let chain = PhononChain()
            before(chain)
            return Self.firstSound(Self.longText, b, hold: true, step: 0.05, first: 0.2, chain: chain).at
        }
        let alone = start { _ in }
        XCTAssertNotNil(alone)
        XCTAssertEqual(start { for _ in 1...3 { _ = Self.firstSound(Self.longText, b, hold: true, step: 0.15, chain: $0) } }, alone)
        XCTAssertEqual(start { for _ in 1...3 { _ = Self.firstSound(Self.longText, b, hold: true, step: 0.005, chain: $0) } }, alone)
        XCTAssertEqual(start { for k in 1...3 { _ = Self.firstSound(Self.letter, Self.shortWord(seed: UInt32(k)), hold: true, step: 0.02, chain: $0) } }, alone)
    }

    /// 3.0 (27f8749): the sound still to be heard of what came before is a head start: the more there is, the sooner the
    /// next piece starts, for that piece only; the same sound either way.
    func testSoundStillToBeHeardIsAHeadStart() {
        let b = Self.speechLike(seed: 7)
        func start(_ ahead: Double, chain: PhononChain = PhononChain()) -> (at: Int?, sound: [Int16]) {
            let run = Self.firstSound(Self.longText, b, ahead: ahead, hold: true, step: 0.09, chain: chain)
            return (run.at, run.sound)
        }
        let none = start(0), some = start(0.8), plenty = start(20)
        XCTAssertGreaterThan(none.at ?? 0, some.at ?? .max)
        XCTAssertGreaterThan(some.at ?? 0, plenty.at ?? .max)
        XCTAssertEqual(plenty.at, 4, "the speech's first frame")
        XCTAssertEqual(none.sound, plenty.sound)
        let chain = PhononChain()
        _ = start(20, chain: chain)
        XCTAssertEqual(start(0, chain: chain).at, none.at, "for that piece only")
        XCTAssertEqual(start(.nan).at, none.at)
    }

    /// A letter on a computer slower than the speech is held back whole, and goes once its sound has stopped for a
    /// tenth of a second (the second quiet frame after it), not after the model's closing silence (the early stop, 1.5 s
    /// later). On a computer that keeps up it is not held whole.
    func testShortWordGoesOnceItsSoundEnds() {
        let word = Self.shortWord(seed: 21)
        let slow = Self.firstSound(Self.letter, word, hold: true, step: 0.15)
        XCTAssertEqual(slow.at, 5)
        XCTAssertGreaterThan(slow.frames, 7)
        let atOnce = Self.firstSound(Self.letter, word, hold: false, step: 0.15)
        XCTAssertEqual(atOnce.at, 2)
        XCTAssertEqual(slow.sound, atOnce.sound)
        let keepsUp = Self.firstSound(Self.letter, word, hold: true, step: 0.02)
        XCTAssertLessThan(keepsUp.at ?? .max, 5)
    }

    /// The timing log: when the sound starts and why, then what the request took; numbers only, never the text.
    func testTimingLogLines() {
        let run = Self.firstSound(Self.longText, Self.speechLike(seed: 7), hold: true, step: 0.02, first: 0.7)
        XCTAssertEqual(run.lines.count, 2)
        XCTAssertTrue(run.lines[0].hasPrefix("phonon: sound starts "), run.lines[0])
        XCTAssertTrue(run.lines[0].contains(" into the sentence, 11 of about "), run.lines[0])
        XCTAssertTrue(run.lines[0].hasSuffix(" ms held back"), run.lines[0])
        XCTAssertTrue(run.lines[1].hasPrefix("phonon: \(PhononChain.letters(Self.longText)) letters, \(run.frames) frames made in "),
                      run.lines[1])
        XCTAssertTrue(run.lines[1].hasSuffix("x as fast as spoken)"), run.lines[1])
        for line in run.lines { XCTAssertFalse(line.unicodeScalars.contains { $0.value >= 0x0600 && $0.value <= 0x06FF }, line) }
        // the callback is the request's only: the next request without one logs nothing
        let chain = PhononChain()
        var lines: [String] = []
        let x = Self.speechLike(seed: 7)
        for log in [{ (line: String) in lines.append(line) }, nil] {
            _ = try? chain.run(Self.longText, request: PhononRequest(), silentFrames: .max, log: log, frames: { _, give in
                var k = 0
                while k < x.count {
                    let n = min(1920, x.count - k)
                    if !(x[k..<k + n].withUnsafeBufferPointer { give($0) }) { return .stopped }
                    k += n
                }
                return .done
            }, audio: { _ in true })
        }
        XCTAssertEqual(lines.count, 2)
    }
}
