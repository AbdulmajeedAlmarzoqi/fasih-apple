import AVFAudio
@testable import FasihEngine
@testable import FasihKit
import FasihNeural
import FasihText
import Foundation
import XCTest

/// The neural voices speaking through the engine (`NeuralHost`), as the app and the speech extension speak them, and as
/// the system is offered them. Without models: the settings. With FASIH_NEURAL_MODELS (a folder of the
/// models as upstream pins them, as for FasihNeuralTests): real voices, installed into the App Group's neural folder.
final class NeuralVoicesTests: XCTestCase {
    override class func setUp() { EngineTests.setUp() }

    /// The shared host's store (the App Group's folder, a temporary one in tests), with these items installed.
    func installed(_ ids: [String]) throws -> NeuralHost {
        guard let models = ProcessInfo.processInfo.environment["FASIH_NEURAL_MODELS"], !models.isEmpty else {
            throw XCTSkip("FASIH_NEURAL_MODELS is not set")
        }
        let host = NeuralHost.shared
        for id in ids {
            let item = try XCTUnwrap(NeuralCatalog.item(id))
            if host.store.isInstalled(item) { continue }
            let files = item.files.map { f in
                [f.name, f.url.lastPathComponent].map { URL(fileURLWithPath: models).appendingPathComponent($0) }
                    .first { FileManager.default.fileExists(atPath: $0.path) }
            }
            guard files.allSatisfy({ $0 != nil }) else { throw XCTSkip("\(id) is not in FASIH_NEURAL_MODELS") }
            try host.store.install(item, from: files.map { $0! })
        }
        host.refresh()
        return host
    }

    override func tearDown() {
        // the other tests see no neural voice
        let host = NeuralHost.shared
        host.close()
        for item in host.store.installedItems { try? host.store.remove(item) }
        host.refresh()
        super.tearDown()
    }

    final class Collect: SpeechSink {
        var samples: [Int16] = []
        var marks: [(Int, String)] = []
        func write(_ s: [Int16]) { samples += s }
        func mark(_ name: String) { marks.append((samples.count, name)) }
    }

    func engine() throws -> SpeechEngine {
        let e = try XCTUnwrap(SynthesisHost.shared.currentEngine(settings: FasihSettings()))
        XCTAssertTrue(e.neuralVoices === NeuralHost.shared)
        return e
    }

    // MARK: - without models

    func testNoVoicesWithoutModels() throws {
        let store = NeuralStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent("fasih-neural-\(UUID().uuidString)"))
        let host = NeuralHost(store: store, vocoder: { nil })
        XCTAssertTrue(host.voices.isEmpty)
        XCTAssertNil(host.language(of: "neural:mixer128:0"))
    }

    /// FastPitch's memory grows with the square of the piece it reads: never more than 400 characters at once, whatever
    /// the user's limit ("No Limit" included), or the system would end the speech extension. The others take the user's.
    func testFastPitchIsNeverGivenALongPiece() throws {
        let fastpitch = try XCTUnwrap(NeuralCatalog.item("fastpitch")), mixer = try XCTUnwrap(NeuralCatalog.item("mixer128"))
        XCTAssertEqual([0, 100, 400, 4000].map(fastpitch.pieceLimit), [400, 100, 400, 400])
        XCTAssertEqual([0, 100, 400, 4000].map(mixer.pieceLimit), [0, 100, 400, 4000])
    }

    /// The vocoder setting is kept, and settings without it read as before.
    func testVocoderSetting() throws {
        var s = FasihSettings()
        XCTAssertNil(s.neuralVocoder)
        s.neuralVocoder = "vocos44"
        let back = try JSONDecoder().decode(FasihSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back.neuralVocoder, "vocos44")
        let old = try JSONDecoder().decode(FasihSettings.self, from: Data(#"{"voice": "Riad"}"#.utf8))
        XCTAssertEqual(old.voice, "Riad")
        XCTAssertNil(old.neuralVocoder)
    }

    /// The neural voices' own settings (3.0.1) are kept, settings without them read as before, and a value out of range is
    /// brought into it.
    func testSoundSettings() throws {
        var s = FasihSettings()
        XCTAssertEqual(s.neuralSound, NeuralSound())
        s.neuralNoiseReduction = 40
        s.neuralMaximumPaceTenths = 20
        s.neuralWaitBeforeSpeaking = true
        func decode(_ json: String) throws -> FasihSettings { try JSONDecoder().decode(FasihSettings.self, from: Data(json.utf8)) }
        let back = try JSONDecoder().decode(FasihSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back.neuralSound, NeuralSound(noiseReduction: 40, maximumPaceTenths: 20, waitBeforeSpeaking: true))
        XCTAssertEqual(try decode(#"{"voice": "Riad"}"#).neuralSound, NeuralSound())
        XCTAssertEqual(try decode(#"{"neuralNoiseReduction": 300, "neuralMaximumPaceTenths": 1}"#).neuralSound,
                       NeuralSound(noiseReduction: 100, maximumPaceTenths: 10))
    }

    /// A zip that is not the one pinned is refused before anything is unpacked, and nothing is installed.
    func testAZipThatIsNotThePinnedOneIsRefused() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-neural-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let zip = folder.appendingPathComponent("khaled-neural.zip")
        try Data("PK".utf8).write(to: zip)
        let store = NeuralStore(folder: folder.appendingPathComponent("Neural"))
        let khaled = try XCTUnwrap(NeuralCatalog.item("khaled"))
        XCTAssertThrowsError(try NeuralInstaller.install(khaled, from: [zip], into: store)) {
            guard case NeuralError.checksumMismatch(file: "khaled-neural.zip", _, _) = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertThrowsError(try NeuralInstaller.install(khaled, from: [], into: store))
        XCTAssertFalse(store.isInstalled(khaled))
    }

    // MARK: - with models

    /// Khaled Neural (3.0.1) from its one download, the zip: one voice, named as the person is, a man's to the system, and
    /// heard.
    func testKhaledFromItsZip() throws {
        let host = try installed(["vocos22"])
        let zip = URL(fileURLWithPath: ProcessInfo.processInfo.environment["FASIH_NEURAL_MODELS"]!).appendingPathComponent("khaled-neural.zip")
        guard FileManager.default.fileExists(atPath: zip.path) else { throw XCTSkip("khaled-neural.zip is not in FASIH_NEURAL_MODELS") }
        try NeuralInstaller.install(try XCTUnwrap(NeuralCatalog.item("khaled")), from: [zip], into: host.store)
        host.refresh()
        let voice = try XCTUnwrap(host.voice("neural:khaled:0"))
        XCTAssertEqual(voice.name, "Khaled")
        XCTAssertEqual(voice.nameArabic, "خالد")
        XCTAssertEqual(SystemVoices.neuralVoices(arabicNames: true, version: "1").map(\.name), ["خالد العصبي (فصيح)"])
        let offered = try XCTUnwrap(SystemVoices.neuralVoices(arabicNames: false, version: "1").first)
        XCTAssertEqual(offered.name, "Khaled Neural (Fasih)")
        XCTAssertEqual(offered.gender, .male)
        let facts = VoiceDetails.facts(neural: voice, size: nil)
        XCTAssertEqual(facts.gender, "male")
        XCTAssertTrue(facts.rows.contains(.author("Riad Assoum")))
        let sink = Collect()
        try engine().speak(SpeechSequence(text: "ذهب الطالب إلى المدرسة صباحا."), primary: "neural:khaled:0", options: SpeakOptions(),
                           sink: sink, cancel: CancelToken())
        XCTAssertGreaterThan(sink.samples.count, 24000)
        XCTAssertGreaterThan(EngineTests.rms(sink.samples), 800)
    }

    /// An Arabic neural voice reads the Arabic, Bdl the English; the sound is the voice's (24 kHz, heard), the marks
    /// come after their text.
    func testANeuralVoiceSpeaks() throws {
        let host = try installed(["mixer80", "vocos22"])
        XCTAssertEqual(host.voices.map(\.id), ["neural:mixer80:0", "neural:mixer80:1", "neural:mixer80:2", "neural:mixer80:3"])
        XCTAssertEqual(host.language(of: "neural:mixer80:2"), "ar")
        let e = try engine()
        let sink = Collect()
        var messages: [String] = []
        SpeechEngine.messageObserver = { v, m in messages.append(v) }
        defer { SpeechEngine.messageObserver = nil }
        let seq = SSMLReader.read(#"<speak>مرحبا بكم في فصيح. <mark name="m1"/>Press OK to continue.<mark name="m2"/> ثم اضغط زر الإغلاق.</speak>"#)
        e.speak(seq, primary: "neural:mixer80:1", options: SpeakOptions(), sink: sink, cancel: CancelToken())
        XCTAssertEqual(messages, ["neural:mixer80:1", "Bdl", "neural:mixer80:1"])
        XCTAssertEqual(sink.marks.map(\.1), ["m1", "m2"])
        XCTAssertGreaterThan(sink.marks[0].0, 24000 / 2, "the first sentence is heard before m1")
        XCTAssertGreaterThan(sink.samples.count, 3 * 24000)
        XCTAssertGreaterThan(EngineTests.rms(sink.samples), 800)
        try EngineTests.writeWAV(sink.samples, to: EngineTests.wavDir.appendingPathComponent("neural-mixer80.wav"))
        XCTAssertEqual(host.openVoices, ["mixer80+vocos22"])
    }

    /// An English neural voice as the secondary voice; one model of each language open at a time, the one used before
    /// closed when the voice changes; the vocoder chosen.
    func testEnglishAndOneModelPerLanguage() throws {
        let host = try installed(["mixer80", "mixer128", "en-mixer80", "vocos22", "vocos44"])
        let e = try engine()
        var o = SpeakOptions()
        o.secondaryVoice = "neural:en-mixer80:0"
        XCTAssertEqual(e.secondaryVoice(o), "neural:en-mixer80:0")
        let sink = Collect()
        e.speak(SpeechSequence(text: "اضغط على Open file ثم انتظر"), primary: "neural:mixer80:0", options: o, sink: sink, cancel: CancelToken())
        XCTAssertGreaterThan(EngineTests.rms(sink.samples), 800)
        XCTAssertEqual(host.openVoices, ["en-mixer80+vocos22", "mixer80+vocos22"])
        e.speak(SpeechSequence(text: "مرحبا"), primary: "neural:mixer128:3", options: o, sink: Collect(), cancel: CancelToken())
        XCTAssertEqual(host.openVoices, ["en-mixer80+vocos22", "mixer128+vocos22"])
        // the voice changed to one of Fasih's: what is not needed is closed
        host.keep(only: ["Aseel", "neural:en-mixer80:0"])
        XCTAssertEqual(host.openVoices, ["en-mixer80+vocos22"])
        // Vocos 44 kHz, chosen
        let chosen = NeuralHost(store: host.store, vocoder: { "vocos44" })
        let s44 = Collect()
        e.neuralVoices = chosen
        defer { e.neuralVoices = NeuralHost.shared }
        e.speak(SpeechSequence(text: "مرحبا بكم"), primary: "neural:mixer128:0", options: SpeakOptions(), sink: s44, cancel: CancelToken())
        XCTAssertEqual(chosen.openVoices, ["mixer128+vocos44"])
        XCTAssertGreaterThan(EngineTests.rms(s44.samples), 800)
    }

    /// FastPitch as the system's voice, on iPhone and iPad too: offered to the system, and speaking a sentence of 2,000
    /// characters with "No Limit" chosen, in pieces it has the memory for.
    func testFastPitchIsASystemVoice() throws {
        let host = try installed(["fastpitch", "vocos22"])
        XCTAssertEqual(host.voices.map(\.id), (0..<4).map { "neural:fastpitch:\($0)" })
        let offered = SystemVoices.providerVoices().map(\.identifier).filter { $0.contains(".neural.") }
        XCTAssertEqual(offered, (0..<4).map { SystemVoices.prefix + "neural.fastpitch.\($0)" })
        let long = String(repeating: "ذَهَبَ الطَّالِبُ إِلَى الْمَدْرَسَةِ صَبَاحًا وَقَرَأَ كِتَابًا جَمِيلًا ثُمَّ عَادَ ", count: 24)
        XCTAssertGreaterThan(long.unicodeScalars.count, 1900)
        let sp = try host.speaker(for: try XCTUnwrap(host.voice("neural:fastpitch:1")))
        var heard = 0
        let r = try sp.speak(long, speaker: 1, pieceLimit: 0) { heard += $0.count }
        XCTAssertTrue(r.failures.isEmpty)
        XCTAssertGreaterThanOrEqual(r.pieces, 5)
        XCTAssertGreaterThan(Double(heard) / Double(sp.sampleRate), 60, "all of it is spoken")
    }

    /// A stop ends a neural voice's long reading within a moment.
    func testStoppingANeuralVoice() throws {
        _ = try installed(["mixer80", "vocos22"])
        let e = try engine()
        let long = String(repeating: "هذه جملة طويلة تتكرر كثيرا لاختبار الإيقاف السريع للكلام، وهي تقرأ بصوت عصبي. ", count: 30)
        let token = CancelToken()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.4) { token.cancel() }
        let start = Date()
        e.speak(SpeechSequence(text: long), primary: "neural:mixer80:0", options: SpeakOptions(), sink: Collect(), cancel: token)
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.2)
    }

    /// Through the host, as the app and the speech extension speak: the voice kept (not replaced by Aseel), the request
    /// spoken; the system is offered the voices, each under its language, and finds them by their identifiers.
    func testTheHostAndTheSystemVoices() throws {
        let host = try installed(["mixer80", "en-mixer80", "vocos22"])
        let e = try engine()
        XCTAssertEqual(SynthesisHost.resolve("neural:mixer80:2", in: e), "neural:mixer80:2")
        XCTAssertEqual(SynthesisHost.resolve("neural:mixer128:2", in: e), "Aseel", "not installed")
        let done = expectation(description: "spoken")
        let sink = Collect()
        SynthesisHost.shared.speak(SpeechSequence(text: "مرحبا بكم"), voice: "neural:mixer80:2", forSystem: true, sink: sink) { ok in
            XCTAssertTrue(ok)
            done.fulfill()
        }
        wait(for: [done], timeout: 30)
        XCTAssertGreaterThan(EngineTests.rms(sink.samples), 800)

        let voices = SystemVoices.providerVoices()
        let arabic = try XCTUnwrap(voices.first { $0.identifier == SystemVoices.prefix + "neural.mixer80.0" })
        XCTAssertEqual(arabic.primaryLanguages, ["ar-001"])
        XCTAssertTrue(arabic.name.hasSuffix("(Fasih)") || arabic.name.hasSuffix("(فصيح)"), arabic.name)
        XCTAssertGreaterThan(arabic.voiceSize, 50_000_000)
        let english = try XCTUnwrap(voices.first { $0.identifier == SystemVoices.prefix + "neural.en-mixer80.0" })
        XCTAssertEqual(english.primaryLanguages, ["en-US"])
        XCTAssertEqual(voices.filter { $0.identifier.contains(".neural.") }.count, 5)
        XCTAssertEqual(SystemVoices.engineVoice(forIdentifier: "com.abdulmajeedalmarzoqi.fasih.synth." + arabic.identifier),
                       "neural:mixer80:0")
        XCTAssertEqual(SystemVoices.engineVoice(forIdentifier: SystemVoices.prefix + "neural.en-mixer80.0"), "neural:en-mixer80:0")
        XCTAssertNil(SystemVoices.engineVoice(forIdentifier: SystemVoices.prefix + "neural.mixer128.0"))
        XCTAssertEqual(host.voices.count, 5)
    }
}
