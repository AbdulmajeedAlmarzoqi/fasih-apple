import FasihEngine
@testable import FasihKit
@testable import FasihPhonon
import FasihText
import Foundation
import XCTest

/// The Phonon voices with Gradium's models (opt-in: `Bundles`, every language given): the voices listed, every language
/// speaking, the roles, the chain on real frames against upstream's C, calibration, and the whole path (text, pipeline,
/// Phonon, chain) into WAVs (FASIH_PHONON_WAVS: a folder for them).
final class HostTests: XCTestCase {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    override class func setUp() {
        FasihPaths.overrideBundleData = root.appendingPathComponent("Resources")
        FasihPaths.overrideSupport = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-tests-\(UUID().uuidString)")
    }

    /// Every model given, compiled for the CPU.
    static func store() throws -> PhononStore {
        let s = try Bundles.store()
        for m in s.installedModels() { _ = try Bundles.store(compiling: m.key) }
        return s
    }

    static func host(_ store: PhononStore, reading: PhononReading = PhononReading()) -> PhononHost {
        PhononHost(store: store, computeUnit: .cpu, calibrates: false, reading: { reading })
    }

    func testVoices() throws {
        let store = try Self.store()
        let host = Self.host(store)
        let voices = host.voices
        XCTAssertFalse(voices.isEmpty)
        if store.installedModels().contains(where: { $0.key == "ar" }) {
            XCTAssertEqual(voices.prefix(6).map(\.id), ["Ammar", "Asma", "Bilal", "Suhaib", "Tala", "Zainab"].map { "phonon:ar:\($0)" })
            XCTAssertEqual(host.voice("phonon:ar:Bilal")?.nameArabic, "بلال")
            XCTAssertEqual(host.voice("phonon:ar:Asma")?.gender, "female")
        }
        if store.installedModels().contains(where: { $0.key == "base" }) {
            XCTAssertEqual(host.voice("phonon:base:Freya")?.language, "en")
            XCTAssertEqual(host.voice("phonon:base:Coralie")?.language, "fr")
            XCTAssertNotNil(host.voice("phonon:base:Captain Silas Blackwater"))
            XCTAssertEqual(host.voice("phonon:base:Freya")?.region, "GB", "Freya's catalogue locale is en-gb")
        }
        let byLanguage = Dictionary(grouping: voices, by: \.language).mapValues(\.count)
        print("PHONON-VOICES \(voices.count) voices: \(byLanguage.sorted { $0.key < $1.key })")
        // what the host looks at every 3 s (the stamp), and what it reads when that changed (the list)
        func ms(_ body: () -> Void) -> Double {
            let t0 = Date()
            for _ in 0..<20 { body() }
            return Date().timeIntervalSince(t0) * 1000 / 20
        }
        print(String(format: "PHONON-LIST %d models: listing %.2f ms, stamp %.3f ms", store.installedModels().count,
                     ms { _ = store.voices() }, ms { _ = store.installStamp() }))
        // the default voice of a model is not offered
        XCTAssertFalse(voices.contains { $0.name.lowercased() == "default" })
        XCTAssertTrue(host.secondaryVoices().allSatisfy { $0.language != "ar" })
    }

    /// One voice of each model speaks a line of its language through the host (Italian on the Neural Engine: it is
    /// silent on the CPU).
    func testEveryLanguageSpeaks() throws {
        let store = try Self.store()
        let host = Self.host(store)
        var lines: [String] = []
        // the first voice of each language of each model
        let firsts = Dictionary(grouping: host.voices, by: { "\($0.model)/\($0.language)" }).mapValues { $0[0] }
        for (_, v) in firsts.sorted(by: { $0.key < $1.key }) {
            let model = v.model
            do {
                let text = v.isArabic ? "ذَهَبَ الوَلَدُ إِلَى المَدْرَسَةِ." : PhononReference.target(for: v.language).text
                var out: [Int16] = []
                let t0 = Date()
                try host.start(v.id)
                try host.speak(text, voice: v.id, rate: 50, pitch: 50, volume: 50, rateBoost: false, sampleRate: 24000,
                               pieceLimit: 400, shouldStop: { false }) { out += $0 }
                let seconds = Double(out.count) / 24000
                lines.append(String(format: "%@ %@ (%@): %.2f s of speech in %.2f s, %.1f dB RMS", model, v.name, v.language, seconds,
                                    Date().timeIntervalSince(t0), 20 * log10(max(1e-9, Self.rms(out) / 32768))))
                XCTAssertGreaterThan(seconds, 0.5, "\(v.id)")
                XCTAssertGreaterThan(Self.rms(out), 300, "\(v.id)")
            }
        }
        XCTAssertLessThanOrEqual(host.openModels.count, 2, "one model per role: \(host.openModels)")
        print(lines.map { "PHONON-SPEAKS " + $0 }.joined(separator: "\n"))
    }

    /// Gradium's Italian model makes only silence on the CPU: told within 1.6 s, not after its frame limit.
    func testSilentModelIsTold() throws {
        let store = try Self.store()
        guard store.installedModels().contains(where: { $0.key == "it" }) else { throw XCTSkip("no Italian bundle given") }
        let s = try PhononSpeaker(folder: store.directory(ofModel: "it"), language: "it", computeUnit: .cpu)
        let t0 = Date()
        XCTAssertThrowsError(try s.prepare(voice: "Giulia", language: "it", temperature: nil)) { e in
            XCTAssertEqual(e as? PhononError, .silent)
        }
        try s.prepare(voice: "Giulia", language: "it", temperature: nil, warm: "")
        XCTAssertThrowsError(try s.speak("Buongiorno a tutti.", voice: "Giulia", language: "it") { _ in }) { e in
            XCTAssertEqual(e as? PhononError, .silent)
        }
        XCTAssertLessThan(Date().timeIntervalSince(t0), 10)
        // the host opens it on the Neural Engine
        let host = Self.host(store)
        try host.start("phonon:it:Giulia")
        var out: [Int16] = []
        try host.speak("Buongiorno a tutti.", voice: "phonon:it:Giulia", rate: 50, pitch: 50, volume: 50, rateBoost: false,
                       sampleRate: 24000, pieceLimit: 400, shouldStop: { false }) { out += $0 }
        XCTAssertGreaterThan(out.count, 24000 / 2)
    }

    /// 3.0 on the model: a short text said again with the same voice and settings is the same sound, given at once; one
    /// that was stopped is not kept, nor a long one, nor any by a conversion's host.
    func testShortTextsSaidAgain() throws {
        let store = try Self.store()
        let host = Self.host(store)
        let s = try host.speaker(for: try XCTUnwrap(host.voice("phonon:ar:Bilal")))
        func say(_ text: String, rate: Int = 50, stop: Bool = false, with host: PhononHost) throws -> (sound: [Int16], took: Double) {
            var out: [Int16] = []
            let t0 = Date()
            try host.speak(text, voice: "phonon:ar:Bilal", rate: rate, pitch: 50, volume: 50, rateBoost: false, sampleRate: 24000,
                           pieceLimit: 400, shouldStop: { stop && !out.isEmpty }) { out += $0 }
            return (out, Date().timeIntervalSince(t0))
        }
        _ = try say("رَابِط", stop: true, with: host)
        XCTAssertEqual(s.shortTextCount, 0, "a take that was stopped")
        let first = try say("رَابِط", with: host), again = try say("رَابِط", with: host)
        XCTAssertGreaterThan(first.sound.count, 2400)
        XCTAssertEqual(again.sound, first.sound)
        XCTAssertLessThan(again.took, first.took / 4)
        XCTAssertNotEqual(try say("رَابِط", rate: 70, with: host).sound, first.sound)
        XCTAssertEqual(s.shortTextCount, 2)
        _ = try say("ذَهَبَ الوَلَدُ إِلَى المَدْرَسَةِ مَعَ أَصْدِقَائِهِ.", with: host)
        XCTAssertEqual(s.shortTextCount, 2)
        let file = ConversionHost.make(store)
        _ = try say("رَابِط", with: file)
        XCTAssertEqual(try file.speaker(for: try XCTUnwrap(file.voice("phonon:ar:Bilal"))).shortTextCount, 0)
    }

    /// A host as a conversion makes it: no short text kept.
    private enum ConversionHost {
        static func make(_ store: PhononStore) -> PhononHost {
            PhononHost(store: store, computeUnit: .cpu, calibrates: false, shortTextBytes: 0, reading: { PhononReading() })
        }
    }

    func testRoles() throws {
        let store = try Self.store()
        let keys = Set(store.installedModels().map(\.key))
        guard keys.contains("ar"), keys.contains("ja"), keys.contains("ko") else { throw XCTSkip("needs the ar, ja and ko bundles") }
        let host = Self.host(store)
        let ja = try XCTUnwrap(host.otherVoices.first { $0.model == "ja" }), ko = try XCTUnwrap(host.otherVoices.first { $0.model == "ko" })
        try host.start("phonon:ar:Bilal")
        try host.start(ja.id)
        XCTAssertEqual(host.openModels, ["ar", "ja"])
        try host.start(ko.id)
        XCTAssertEqual(host.openModels, ["ar", "ko"], "the secondary voice's model replaced")
        host.keep(only: ["phonon:ar:Bilal", "Aseel"])
        XCTAssertEqual(host.openModels, ["ar"])
        host.close()
        XCTAssertEqual(host.openModels, [])
    }

    /// 2.23 on the model: with the variation left as the model's, a short piece is read with less of it and a long one
    /// with the model's own again (Gradium's export says its own); a variation that is set is kept; the hold follows the
    /// setting (starting at once by default).
    func testShortPieceVariationAndHold() throws {
        let store = try Bundles.store(compiling: "ar")
        let s = try PhononSpeaker(folder: store.directory(ofModel: "ar"), language: "ar", computeUnit: .cpu)
        XCTAssertNotNil(s.ownTemperature)
        var heard = 0
        try s.speak("نَعَمْ", voice: "Bilal", language: "ar", reading: PhononReading(variation: -1)) { heard += $0.count }
        XCTAssertEqual(s.temperature, PhononProsody.shortVariation)
        XCTAssertFalse(s.chain.hold)
        XCTAssertGreaterThan(heard, 2400)
        try s.speak(ChainTests.longText, voice: "Bilal", language: "ar",
                    reading: PhononReading(variation: -1, waitBeforeSpeaking: true)) { _ in }
        XCTAssertNil(s.temperature, "the model's own again")
        XCTAssertTrue(s.chain.hold)
        try s.speak("نَعَمْ", voice: "Bilal", language: "ar", reading: PhononReading(variation: 70)) { _ in }
        XCTAssertEqual(s.temperature, 0.7)
        XCTAssertFalse(s.chain.hold)
    }

    /// 2.23's timing log: with detailed diagnostics on, each piece's lines (when its sound starts and why, what it took)
    /// are in the diagnostics, numbers only; with them off none, and never from a conversion's host.
    func testTimingLogInDiagnostics() throws {
        let store = try Bundles.store(compiling: "ar")
        var on = FasihSettings()
        on.detailedDiagnostics = true
        SettingsStore.shared.save(on)
        defer { SettingsStore.shared.save(FasihSettings()) }
        func phonon() -> [String] {
            DiagnosticsFile.shared.flush()
            return DiagnosticsFile.shared.lines().filter { $0.contains("phonon: ") }
        }
        let before = phonon().count
        let text = "ذَهَبَ الوَلَدُ إِلَى المَدْرَسَةِ. ثُمَّ عَادَ إِلَى البَيْتِ."
        func say(_ host: PhononHost) throws {
            try host.speak(text, voice: "phonon:ar:Bilal", rate: 50, pitch: 50, volume: 50, rateBoost: false,
                           sampleRate: 24000, pieceLimit: 400, shouldStop: { false }) { _ in }
        }
        try say(Self.host(store))
        let lines = Array(phonon().dropFirst(before))
        XCTAssertEqual(lines.count, 4, "two pieces, two lines each: \(lines)")
        XCTAssertEqual(lines.filter { $0.contains("phonon: sound starts ") && $0.hasSuffix(" ms held back") }.count, 2)
        XCTAssertEqual(lines.filter { $0.contains(" frames made in ") && $0.hasSuffix("x as fast as spoken)") }.count, 2)
        for line in lines {
            XCTAssertTrue(line.contains("\tengine\t"), line)
            XCTAssertFalse(line.unicodeScalars.contains { $0.value >= 0x0600 && $0.value <= 0x06FF }, line)
        }
        try say(PhononHost(store: store, computeUnit: .cpu, calibrates: false, logsTiming: false, reading: { PhononReading() }))
        XCTAssertEqual(phonon().count, before + 4, "a conversion's host logs nothing")
        SettingsStore.shared.save(FasihSettings())
        try say(Self.host(store))
        XCTAssertEqual(phonon().count, before + 4, "diagnostics off: nothing")
    }

    /// A model whose files changed (an update put another in place) is closed when the host next looks at the store,
    /// so the next sentence opens the new one; one whose files did not change stays open.
    func testAModelWhoseFilesChangedIsClosed() throws {
        let store = try Bundles.store(compiling: "ar")
        let host = Self.host(store)
        host.listLifetime = 0
        try host.start("phonon:ar:Bilal")
        XCTAssertEqual(host.openModels, ["ar"])
        let listed = host.listings
        _ = host.voices
        XCTAssertEqual(host.openModels, ["ar"], "nothing changed")
        XCTAssertEqual(host.listings, listed)
        let manifest = store.directory(ofModel: "ar").appendingPathComponent("bundle.json")
        try Data(contentsOf: manifest).write(to: manifest, options: .atomic)
        _ = host.voices
        XCTAssertEqual(host.openModels, [], "its files changed: closed")
        XCTAssertEqual(host.listings, listed + 1)
        try host.start("phonon:ar:Bilal")
        XCTAssertEqual(host.openModels, ["ar"])
    }

    /// A stop is heard at the next frame: the call returns at once.
    func testStop() throws {
        let store = try Bundles.store(compiling: "ar")
        let host = Self.host(store)
        var given = 0
        let t0 = Date()
        try host.speak(ChainTests.longText + " " + ChainTests.longText, voice: "phonon:ar:Bilal", rate: 50, pitch: 50, volume: 50,
                       rateBoost: false, sampleRate: 24000, pieceLimit: 400, shouldStop: { given > 2400 }) { given += $0.count }
        XCTAssertLessThan(Date().timeIntervalSince(t0), 1.5)
    }

    /// The chain on the model's own frames (Bilal, no variation) against upstream's C, over a grid of tempo, pitch,
    /// gain, tone and pause values, in one sequence (so what the chain learns carries over), waiting before speaking
    /// and at once, on a fast computer, a slow one and one whose first frame carries the model's start-up.
    func testRealFramesMatchUpstream() throws {
        let store = try Bundles.store(compiling: "ar")
        _ = try ChainTests.reference()
        let model = try PhononModel(folder: store.directory(ofModel: "ar"), language: "ar", computeUnit: .cpu)
        try model.setVoice("Bilal")
        try model.setTemperature(0)
        var takes: [(String, [Float])] = []
        for text in [ChainTests.longText, "هَلْ فَهِمْتُمُ القِصَّةَ؟ نَعَمْ، فَهِمْنَاهَا جَيِّدًا.", "نَعَمْ"] {
            let t = PhononArabic.prepare(text, finalVowels: true)
            var x: [Float] = []
            _ = try model.speak(t) { x += $0; return true }
            takes.append((t, x))
        }
        var cases: [ChainTests.Case] = []
        let grid: [PhononRequest] = [
            PhononRequest(), PhononRequest(tempo: 1.52, pitch: 1, gain: 1.6, eq: [-1.5, 0.8, -2], maxPause: 0.2),
            PhononRequest(tempo: 4.6, pitch: 1.12, gain: 2, eq: [0, 0, 0], maxPause: 0.065),
            PhononRequest(tempo: 0.5, pitch: 0.79, gain: 0.25, eq: [2, -4, 2], maxPause: 0.6),
            PhononRequest(tempo: 7.5, pitch: 1.6, gain: 15, eq: [-4, 2, -4], maxPause: 0.06),
            PhononRequest(tempo: 1.1, pitch: 1.33, gain: 1, eq: [0, 0, 0], maxPause: 0.3),
        ]
        for (k, r) in grid.enumerated() {
            for (text, x) in takes {
                cases.append(ChainTests.Case(text: text, request: r, stepNS: k == 3 || k == 4 ? 150_000_000 : 2_000_000,
                                             firstStepNS: k == 1 ? 400_000_000 : 0, hold: k != 4, samples: x))
            }
        }
        ChainTests.compare(ChainTests.runOurs(cases), try ChainTests.runUpstream(cases))
    }

    // MARK: - calibration and the whole path

    nonisolated(unsafe) static var measured: [String: PhononCalibration] = [:]

    /// Measures voices (the app's work), once, saved in the store as the app saves them.
    static func calibrated(_ ids: [String], store: PhononStore) throws -> [String: PhononCalibration] {
        let host = Self.host(store)
        for id in ids where measured[id] == nil {
            let info = try XCTUnwrap(host.voice(id))
            let t0 = Date()
            measured[id] = try PhononHost.calibrate(info, store: store)
            print(String(format: "PHONON-CALIBRATION %@: %@ in %.1f s", id, "\(measured[id]!)", Date().timeIntervalSince(t0)))
        }
        return measured
    }

    func testCalibration() throws {
        let store = try Bundles.store(compiling: "ar")
        let ids = ["phonon:ar:Bilal", "phonon:ar:Asma"]
        let cal = try Self.calibrated(ids, store: store)
        for id in ids {
            let c = try XCTUnwrap(cal[id])
            XCTAssertEqual(c.v, 1)
            XCTAssertTrue((0.7...1.45).contains(c.pace))
            XCTAssertTrue((-18...18).contains(c.gainDB))
            XCTAssertTrue(c.eq.allSatisfy { (-4...2).contains($0) })
            XCTAssertEqual(store.calibrations.calibration(of: id), c, "saved for the extension")
            // measured again with it applied: as loud as Fasih's voices, and as fast
            let host = Self.host(store)
            var out: [Int16] = []
            let s = try PhononSpeaker(folder: store.directory(ofModel: "ar"), language: "ar", computeUnit: .cpu)
            try s.prepare(voice: try XCTUnwrap(host.voice(id)).name, language: "ar", temperature: 0)
            let text = PhononArabic.prepare(PhononReference.calibrationText["ar"]!, finalVowels: true)
            _ = try s.speakPiece(text, request: PhononProsody.request(rate: 50, pitch: 50, volume: 50, rateBoost: false,
                                                                      calibration: c)) { out += $0; return true }
            let x = PhononMeasure.floats(out)
            XCTAssertEqual(PhononMeasure.lufs(x), PhononReference.all["ar"]!.lufs, accuracy: 1.0, id)
        }
    }

    /// The whole path, as the app speaks: SSML-less text through the speech engine (pipeline with standard spelling,
    /// pieces, Phonon, the chain, calibration), Bilal and Asma at rate 50 and 80, pitch 50 and 70; WAVs written when
    /// FASIH_PHONON_WAVS names a folder, and their loudness against Aseel's.
    func testWholePath() throws {
        let store = try Bundles.store(compiling: "ar")
        _ = try Self.calibrated(["phonon:ar:Bilal", "phonon:ar:Asma"], store: store)
        let host = Self.host(store)
        let engine = try XCTUnwrap(SynthesisHost.shared.currentEngine(settings: FasihSettings()))
        engine.phononVoices = host
        defer { engine.phononVoices = PhononHost.shared }
        let text = "ذهب الولد إلى المدرسة صباحا، وقرأ كتابا جديدا عن تاريخ المدن القديمة. ثم عاد إلى البيت وساعد أمه في ترتيب الحديقة قبل غروب الشمس."
        let wavs = ProcessInfo.processInfo.environment["FASIH_PHONON_WAVS"].map { URL(fileURLWithPath: $0) }
        if let wavs { try FileManager.default.createDirectory(at: wavs, withIntermediateDirectories: true) }
        func say(_ voice: String, rate: Int, pitch: Int) -> [Int16] {
            var o = FasihSettings().speakOptions(forSystem: false)
            o.params = .nvda(rate: rate, pitch: pitch, volume: 50, rateBoost: false)
            let sink = ReferenceTests.Collect()
            engine.speak(SpeechSequence(text: text), primary: voice, options: o, sink: sink, cancel: CancelToken())
            return sink.samples
        }
        let aseel = say("Aseel", rate: 50, pitch: 50)
        let aseelLUFS = PhononMeasure.lufs(PhononMeasure.floats(aseel))
        var lines = [String(format: "Aseel rate 50: %.2f s, %.2f LUFS", Double(aseel.count) / 24000, aseelLUFS)]
        if let wavs { try Self.writeWAV(aseel, to: wavs.appendingPathComponent("engine-Aseel-r50-p50.wav")) }
        for name in ["Bilal", "Asma"] {
            for (rate, pitch) in [(50, 50), (80, 50), (50, 70), (80, 70)] {
                let out = say("phonon:ar:\(name)", rate: rate, pitch: pitch)
                let lufs = PhononMeasure.lufs(PhononMeasure.floats(out))
                lines.append(String(format: "%@ rate %d pitch %d: %.2f s, %.2f LUFS (%+.2f dB from Aseel)", name, rate, pitch,
                                    Double(out.count) / 24000, lufs, lufs - aseelLUFS))
                XCTAssertGreaterThan(out.count, 24000 * 3)
                XCTAssertEqual(lufs, aseelLUFS, accuracy: 3, "\(name) at \(rate)/\(pitch)")
                if let wavs { try Self.writeWAV(out, to: wavs.appendingPathComponent("engine-\(name)-r\(rate)-p\(pitch).wav")) }
            }
        }
        print(lines.map { "PHONON-PATH " + $0 }.joined(separator: "\n"))
    }

    static func rms(_ s: [Int16]) -> Double {
        guard !s.isEmpty else { return 0 }
        return sqrt(s.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(s.count))
    }

    static func writeWAV(_ s: [Int16], to url: URL) throws {
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + s.count * 2)); d.append(contentsOf: Array("WAVEfmt ".utf8))
        u32(16); u16(1); u16(1); u32(24000); u32(48000); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(UInt32(s.count * 2))
        s.withUnsafeBytes { d.append(contentsOf: $0) }
        try d.write(to: url)
    }
}
