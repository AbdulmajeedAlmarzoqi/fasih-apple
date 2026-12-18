import FasihNeural
import FasihNeuralText
import Foundation
import XCTest

/// The neural voices with their real models: opt-in, as they are downloads (360 MB for the Arabic ones). Set
/// FASIH_NEURAL_MODELS to a folder holding the files as upstream pins them, named as the catalogue's `NeuralFile.name`
/// (mixer128.onnx, fastpitch.onnx, vocos22.onnx, en-mixer128.onnx and en-mixer128.json...) or as their URL's last
/// component (fp_ms.onnx); a missing item is skipped. The models are checked against their SHA-256s and installed
/// (prepared) in a temporary store, once.
final class VoiceTests: XCTestCase {
    static let sentence = "ذَهَبَ الطَّالِبُ إِلَى الْمَدْرَسَةِ صَبَاحًا، وَقَرَأَ كِتَابًا جَمِيلًا."
    static let english = "Hello, my friend. The meeting starts at 5 PM; please bring 2 copies!"

    /// upstream's front end for `sentence` (neural.token_ids with nipponjo's text module)
    static let upstreamIDs: [Int64] = [17, 38, 34, 38, 10, 38, 4, 24, 3, 41, 31, 40, 10, 39, 4, 9, 40, 31, 41, 4, 31, 32, 38,
                                       16, 18, 38, 20, 38, 11, 40, 4, 22, 38, 10, 41, 14, 41, 41, 6, 4, 35, 38, 29, 38, 18, 38,
                                       9, 38, 4, 30, 40, 11, 41, 10, 38, 33, 4, 13, 38, 32, 43, 31, 41, 41, 5, 4, 1]

    nonisolated(unsafe) static var store: NeuralStore?
    nonisolated(unsafe) static var storeDir: URL?

    static func installedStore() throws -> NeuralStore {
        guard let models = ProcessInfo.processInfo.environment["FASIH_NEURAL_MODELS"], !models.isEmpty else {
            throw XCTSkip("FASIH_NEURAL_MODELS is not set")
        }
        if let store { return store }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-neural-voices-\(UUID().uuidString)")
        let s = NeuralStore(folder: dir)
        let base = URL(fileURLWithPath: models)
        for item in NeuralCatalog.items {
            let files = item.files.map { f -> URL? in
                [f.name, f.url.lastPathComponent].map { base.appendingPathComponent($0) }
                    .first { FileManager.default.fileExists(atPath: $0.path) }
            }
            guard files.allSatisfy({ $0 != nil }) else { continue }
            try s.install(item, from: files.map { $0! })
        }
        store = s
        storeDir = dir
        return s
    }

    override class func tearDown() {
        if let storeDir { try? FileManager.default.removeItem(at: storeDir) }
        super.tearDown()
    }

    func speaker(_ model: String, _ vocoder: String) throws -> NeuralSpeaker {
        let s = try Self.installedStore()
        guard let m = NeuralCatalog.item(model), let v = NeuralCatalog.item(vocoder), s.isInstalled(m), s.isInstalled(v) else {
            throw XCTSkip("\(model) or \(vocoder) is not in FASIH_NEURAL_MODELS")
        }
        return try NeuralSpeaker(store: s, model: m, vocoder: v)
    }

    func samples(_ sp: NeuralSpeaker, _ text: String, speaker: Int = 1, rate: Int = 50, boost: Bool = false,
                 outputRate: Int? = nil) throws -> [Int16] {
        var out: [Int16] = []
        let r = try sp.speak(text, speaker: speaker, rate: rate, rateBoost: boost, outputRate: outputRate) { out += $0 }
        XCTAssertEqual(r.samples, out.count)
        XCTAssertTrue(r.failures.isEmpty, "\(r.failures)")
        return out
    }

    static func rms(_ x: [Int16]) -> Double {
        sqrt(x.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(max(1, x.count)))
    }

    static func snr(_ got: [Int16], _ want: [Int16]) -> Double {
        let n = min(got.count, want.count)
        var s = 0.0, e = 0.0
        for i in 0..<n {
            s += Double(want[i]) * Double(want[i])
            e += pow(Double(got[i]) - Double(want[i]), 2)
        }
        return 10 * log10(s / max(e, 1e-9))
    }

    func testEveryPairSpeaksPlausiblyTheSameEachTime() throws {
        var ran = 0
        for model in NeuralCatalog.models {
            for vocoder in NeuralCatalog.vocoders {
                guard let sp = try? speaker(model.id, vocoder.id) else { continue }
                ran += 1
                let text = model.isEnglish ? Self.english : Self.sentence
                let a = try samples(sp, text, speaker: model.speakers.count - 1)
                let seconds = Double(a.count) / Double(sp.sampleRate)
                // about 13 characters a second at rate 50, with the pauses; the models do not differ by 2x
                XCTAssertGreaterThan(seconds, 2.5, "\(model.id) + \(vocoder.id)")
                XCTAssertLessThan(seconds, 9, "\(model.id) + \(vocoder.id)")
                XCTAssertGreaterThan(Self.rms(a), 500, "\(model.id) + \(vocoder.id): too quiet")
                XCTAssertLessThan(a.map { abs(Int($0)) }.max() ?? 0, 32767 * 98 / 100, "the limiter keeps 3% of headroom")
                let b = try samples(sp, text, speaker: model.speakers.count - 1)
                XCTAssertEqual(a, b, "\(model.id) + \(vocoder.id): not the same twice")
            }
        }
        if ran == 0 { throw XCTSkip("no model pair in FASIH_NEURAL_MODELS") }
    }

    func testTheSameSoundAsUpstreamsNeuralHost() throws {
        let sp = try speaker("mixer80", "vocos22")
        XCTAssertEqual(try sp.tokenIDs(Self.sentence), Self.upstreamIDs)
        func fixture(_ name: String) throws -> [Int16] {
            let d = try Data(contentsOf: RunnerTests.fixtures.appendingPathComponent(name))
            return d.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        }
        // upstream's neural_host with ONNX Runtime 1.32 on these ids: speaker 2 at rate 50, then rate 100 with
        // Rate boost (pace 1.5, the rest by WSOLA, as upstream's: Fasih's Sonic is set aside for the comparison)
        sp.voice.useUpstreamSpeed(true)
        defer { sp.voice.useUpstreamSpeed(false) }
        let normal = try samples(sp, Self.sentence, speaker: 1)
        let want = try fixture("upstream_mixer80_vocos22_speaker1.pcm")
        XCTAssertEqual(normal.count, want.count)
        XCTAssertGreaterThan(Self.snr(normal, want), 50)
        let fast = try samples(sp, Self.sentence, speaker: 1, rate: 100, boost: true)
        let wantFast = try fixture("upstream_mixer80_vocos22_speaker1_rate100_boost.pcm")
        XCTAssertEqual(fast.count, wantFast.count)
        XCTAssertGreaterThan(Self.snr(fast, wantFast), 50)
    }

    /// Above the model's own pace, the speed is Sonic's, as Fasih's own voices': as long as upstream's WSOLA makes it,
    /// with other samples (WSOLA's fixed slices are heard as a choppy voice at a screen reader's rates); at the model's
    /// pace alone (no speed-up) the same samples.
    func testSonicSpeedsBeyondTheModelsPace() throws {
        let sp = try speaker("mixer80", "vocos22")
        defer { sp.voice.useUpstreamSpeed(false) }
        // speeds 1.74, 2 and 4.6: the model's pace makes 1.5 of each, Sonic the rest
        for (rate, boost) in [(90, false), (100, false), (100, true)] {
            sp.voice.useUpstreamSpeed(false)
            let sonic = try samples(sp, Self.sentence, speaker: 1, rate: rate, boost: boost)
            sp.voice.useUpstreamSpeed(true)
            let wsola = try samples(sp, Self.sentence, speaker: 1, rate: rate, boost: boost)
            XCTAssertEqual(Double(sonic.count) / Double(wsola.count), 1, accuracy: 0.03, "rate \(rate) boost \(boost)")
            XCTAssertNotEqual(sonic, wsola, "rate \(rate) boost \(boost)")
            XCTAssertGreaterThan(sonic.map { abs(Int($0)) }.max() ?? 0, 3000)
        }
        // speed 1.41: the model's pace alone
        sp.voice.useUpstreamSpeed(false)
        let plain = try samples(sp, Self.sentence, speaker: 1, rate: 75)
        sp.voice.useUpstreamSpeed(true)
        XCTAssertEqual(plain, try samples(sp, Self.sentence, speaker: 1, rate: 75))
    }

    func testTwentyFourKilohertzForTheSpeechExtension() throws {
        for vocoder in ["vocos22", "vocos44"] {
            guard let sp = try? speaker("mixer80", vocoder) else { continue }
            let native = try samples(sp, Self.sentence)
            let at24 = try samples(sp, Self.sentence, outputRate: 24000)
            let expected = Double(native.count) * 24000 / Double(sp.sampleRate)
            XCTAssertEqual(Double(at24.count), expected, accuracy: 8, vocoder)
            XCTAssertEqual(Self.rms(at24), Self.rms(native), accuracy: Self.rms(native) * 0.03, vocoder)
        }
    }

    func testAStopEndsItAtTheNextBlock() throws {
        let sp = try speaker("mixer80", "vocos22")
        let long = Array(repeating: Self.sentence, count: 3).joined(separator: " ")
        let full = try samples(sp, long)
        // stopped once the first sound has come
        var got = 0
        var stop = false
        let r = try sp.speak(long, speaker: 1, shouldStop: { stop }) { b in
            got += b.count
            stop = true
        }
        XCTAssertTrue(r.stopped)
        XCTAssertGreaterThan(got, 0)
        XCTAssertLessThan(got, full.count / 2)
        // stopped before it starts: nothing
        var none = 0
        let r2 = try sp.speak(long, speaker: 1, shouldStop: { true }) { none += $0.count }
        XCTAssertTrue(r2.stopped)
        XCTAssertEqual(none, 0)
        // and the voice speaks the next text whole
        XCTAssertEqual(try samples(sp, long), full)
    }

    func testHoldingBackOnASlowDeviceChangesNothingHeard() throws {
        // upstream's FASIH_NEURAL_SLOW: the vocoder 4 times slower holds the first sound back longer, and the sound
        // is the same
        let sp = try speaker("mixer80", "vocos22")
        let ids = try sp.tokenIDs(Self.sentence)
        var p = sp.parameters(speaker: 1)
        var normal: [Int16] = []
        let fast = try sp.voice.speak(ids: ids, parameters: p) { normal += $0 }
        p.testSlowdown = 4
        var slowed: [Int16] = []
        var blocks = 0
        let slow = try sp.voice.speak(ids: ids, parameters: p) { slowed += $0; blocks += 1 }
        XCTAssertEqual(slowed, normal)
        XCTAssertGreaterThan(slow.firstAudioSeconds ?? 0, fast.firstAudioSeconds ?? 1)
        XCTAssertGreaterThan(blocks, 1)
    }

    /// Fasih 2.23 (19dcccb): a request with a value that is not a number, or out of range, is refused before anything
    /// runs (a NaN gain was full-scale noise), and the voice then speaks as before.
    func testValuesThatAreNotNumbersAreRefused() throws {
        let sp = try speaker("mixer80", "vocos22")
        let ids = try sp.tokenIDs(Self.sentence)
        let good = sp.parameters(speaker: 1)
        var before: [Int16] = []
        try sp.voice.speak(ids: ids, parameters: good) { before += $0 }
        let bad: [(String, (inout NeuralParameters) -> Void)] = [
            ("NaN gain", { $0.gain = .nan }), ("infinite pace", { $0.pace = .infinity }), ("NaN pitch", { $0.pitchMultiplier = .nan }),
            ("NaN pitch offset", { $0.pitchOffset = .nan }), ("NaN denoise", { $0.denoise = .nan }), ("NaN tempo", { $0.tempo = .nan }),
            ("negative gain", { $0.gain = -1 }), ("no pace", { $0.pace = 0 }), ("no tempo", { $0.tempo = 0 }),
        ]
        for (what, change) in bad {
            var p = good
            change(&p)
            var heard = 0
            XCTAssertThrowsError(try sp.voice.speak(ids: ids, parameters: p) { heard += $0.count }, what)
            XCTAssertEqual(heard, 0, what)
        }
        var after: [Int16] = []
        try sp.voice.speak(ids: ids, parameters: good) { after += $0 }
        XCTAssertFalse(after.isEmpty)
        XCTAssertEqual(after, before)
    }

    func testPreparedWeightsAreMappedNotCopied() throws {
        let sp = try speaker("mixer128", "vocos22")
        let w = sp.voice.weights
        // only tensors written as typed values (a few hundred bytes of small constants) are copied
        XCTAssertLessThan(w.copied, 4096)
        XCTAssertGreaterThan(w.mapped, 60_000_000)
        try sp.voice.warmUp()
    }

    func testEnglishTextGoesThroughESpeak() throws {
        let sp = try speaker("en-mixer80", "vocos22")
        let ids = try sp.tokenIDs("Hello, world")
        XCTAssertGreaterThan(ids.count, 10)
        // the comma is kept for the model's pause and a final full stop is added (upstream's ipa_ids)
        XCTAssertEqual(try sp.tokenIDs("Hello world").contains(3), false)
        XCTAssertEqual(ids.filter { $0 == 3 }.count, 1)
        XCTAssertEqual(ids.last, 4)
        XCTAssertEqual(try sp.tokenIDs("   "), [])
        XCTAssertGreaterThan(try samples(sp, "Rate boost.", speaker: 0).count, 5000)
    }
}
