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
                (item.archive == nil ? [f.name, f.url.lastPathComponent] : [f.name]).map { base.appendingPathComponent($0) }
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

    /// The settings upstream starts with, its recorded sounds' (a noise reduction of 10; the app starts with none).
    static let upstreams = NeuralSound(noiseReduction: 10)

    func samples(_ sp: NeuralSpeaker, _ text: String, speaker: Int = 1, rate: Int = 50, boost: Bool = false,
                 outputRate: Int? = nil, sound: NeuralSound = upstreams) throws -> [Int16] {
        var out: [Int16] = []
        let r = try sp.speak(text, speaker: speaker, rate: rate, rateBoost: boost, outputRate: outputRate, sound: sound) { out += $0 }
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
        // upstream's neural_host with ONNX Runtime 1.32 on these ids: speaker 2 at rate 50, sample for sample
        let normal = try samples(sp, Self.sentence, speaker: 1)
        let want = try fixture("upstream_mixer80_vocos22_speaker1.pcm")
        XCTAssertEqual(normal.count, want.count)
        XCTAssertGreaterThan(Self.snr(normal, want), 50)
        // and at rate 100 with Rate boost (pace 1.5, the rest by Sonic): 3.0's host
        let fast = try samples(sp, Self.sentence, speaker: 1, rate: 100, boost: true)
        let wantFast = try fixture("upstream_mixer80_vocos22_speaker1_rate100_boost.pcm")
        XCTAssertEqual(fast.count, wantFast.count)
        XCTAssertGreaterThan(Self.snr(fast, wantFast), 40)
        // 3.0: the pitch is Sonic's too, at the same length
        var high: [Int16] = []
        try sp.speak(Self.sentence, speaker: 1, pitch: 75, sound: Self.upstreams) { high += $0 }
        let wantHigh = try fixture("upstream_mixer80_vocos22_speaker1_pitch75.pcm")
        XCTAssertEqual(high.count, wantHigh.count)
        XCTAssertGreaterThan(Self.snr(high, wantHigh), 40)
        XCTAssertEqual(Double(high.count) / Double(normal.count), 1, accuracy: 0.01)
    }

    /// Khaled Neural (3.0): a model of the vowelled letters, as upstream's neural.py and neural_host speak it, with its
    /// noise reduction at the default and at 60.
    func testKhaledSoundsAsUpstreams() throws {
        let sp = try speaker("khaled", "vocos22")
        let text = "ٱلْإِنْسَانُ كَائِنٌ ٱجْتِمَاعِيٌّ، وَوَسَائِلُ ٱلدِفَاعِ كَثِيرَةٌ."
        XCTAssertEqual(try sp.tokenIDs(text).count, 71)
        func fixture(_ name: String) throws -> [Int16] {
            let d = try Data(contentsOf: RunnerTests.fixtures.appendingPathComponent(name))
            return d.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        }
        for (level, name) in [(10, "upstream_khaled_vocos22.pcm"),
                              (60, "upstream_khaled_vocos22_denoise60.pcm")] {
            var got: [Int16] = []
            let r = try sp.speak(text, speaker: 0, sound: NeuralSound(noiseReduction: level)) { got += $0 }
            XCTAssertTrue(r.failures.isEmpty)
            let want = try fixture(name)
            XCTAssertEqual(got.count, want.count, name)
            XCTAssertGreaterThan(Self.snr(got, want), 50, name)
        }
    }

    /// The loudness stays where it was at any noise reduction (the gain upstream measured).
    func testNoiseReductionKeepsTheLoudness() throws {
        for model in ["khaled", "mixer80"] {
            guard let sp = try? speaker(model, "vocos22") else { continue }
            func loudness(_ level: Int) throws -> Double {
                var out: [Int16] = []
                try sp.speak(Self.sentence, speaker: 0, sound: NeuralSound(noiseReduction: level)) { out += $0 }
                return 20 * log10(Self.rms(out))
            }
            let usual = try loudness(10)
            // one gain for every voice, so at the very end of the setting a voice may be a little off
            for (level, off) in [(0, 1.0), (50, 1.5), (100, 3.0)] {
                XCTAssertEqual(try loudness(level), usual, accuracy: off, "\(model) at \(level)")
            }
        }
    }

    /// Whatever the model may do itself, the speed is the one asked for: Sonic makes the rest. Upstream's host spoke at the
    /// model's own pace from 4x on, reached at 1.0x with Rate boost at 100.
    func testTheSpeedIsTheSameWhateverTheModelsPace() throws {
        let sp = try speaker("mixer80", "vocos22")
        func seconds(_ tenths: Int) throws -> Double {
            var n = 0
            try sp.speak(Self.sentence, speaker: 1, rate: 100, rateBoost: true, sound: NeuralSound(maximumPaceTenths: tenths)) { n += $0.count }
            return Double(n) / Double(sp.sampleRate)
        }
        let usual = try seconds(15)
        for tenths in [10, 12, 20] { XCTAssertEqual(try seconds(tenths), usual, accuracy: 0.12 * usual, "\(tenths)") }
    }

    /// Above the model's own pace (1.5 unless changed), Sonic makes the rest of the speed: a sentence at speed s lasts what it lasts at
    /// the pace alone (rate 79: speed 1.49) times 1.49 / s.
    func testSonicSpeedsBeyondTheModelsPace() throws {
        let sp = try speaker("mixer80", "vocos22")
        let atPace = try samples(sp, Self.sentence, speaker: 1, rate: 79)
        let pace = pow(2, 29.0 / 50)
        // speeds 1.74, 2 and 4.6
        for (rate, boost) in [(90, false), (100, false), (100, true)] {
            let speed = pow(2, Double(rate - 50) / 50) * (boost ? NeuralProsody.rateBoost : 1)
            let out = try samples(sp, Self.sentence, speaker: 1, rate: rate, boost: boost)
            XCTAssertEqual(Double(out.count) / Double(atPace.count), pace / speed, accuracy: 0.05 * pace / speed,
                           "rate \(rate) boost \(boost)")
            XCTAssertGreaterThan(out.map { abs(Int($0)) }.max() ?? 0, 3000)
        }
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

    /// "Wait before speaking" (3.0): a long sentence goes clause by clause, with the pause of a comma between them, and each
    /// is given whole, at once; a text of one clause is the same sound as without it.
    func testWaitingBeforeSpeaking() throws {
        let sp = try speaker("mixer80", "vocos22")
        let waits = NeuralSound(waitBeforeSpeaking: true)
        XCTAssertTrue(sp.parameters(speaker: 1, sound: waits).waitsForTheWhole)
        XCTAssertFalse(sp.parameters(speaker: 1).waitsForTheWhole)
        func blocks(_ text: String, _ sound: NeuralSound) throws -> (pieces: Int, blocks: [[Int16]]) {
            var out: [[Int16]] = []
            let r = try sp.speak(text, speaker: 1, sound: sound) { out.append(Array($0)) }
            return (r.pieces, out)
        }
        let one = "ذَهَبَ الطَّالِبُ إِلَى الْمَدْرَسَةِ صَبَاحًا ثُمَّ عَادَ إِلَى الْبَيْتِ بَعْدَ الظُّهْرِ مَعَ أَصْدِقَائِهِ."
        let held = try blocks(one, waits), now = try blocks(one, NeuralSound())
        XCTAssertEqual(held.pieces, 1)
        XCTAssertEqual(held.blocks.flatMap { $0 }, now.blocks.flatMap { $0 })
        var p = sp.parameters(speaker: 1, sound: waits), first = 0
        let stats = try sp.voice.speak(ids: sp.tokenIDs(one), parameters: p) { if first == 0 { first = $0.count } }
        XCTAssertEqual(first, stats.samples, "all of it at once")
        // a slow device: nothing is heard before all of it is made
        p.testSlowdown = 4
        let slow = try sp.voice.speak(ids: sp.tokenIDs(one), parameters: p) { _ in }
        XCTAssertGreaterThan(slow.firstAudioSeconds ?? 0, 0.9 * slow.totalSeconds)
        // two clauses: 160 ms of silence between them
        let two = try blocks(Self.sentence, waits)
        XCTAssertEqual(two.pieces, 2)
        XCTAssertTrue(two.blocks.contains { $0.count == 22050 * 160 / 1000 && $0.allSatisfy { $0 == 0 } })
        XCTAssertEqual(try blocks(Self.sentence, NeuralSound()).pieces, 1)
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
