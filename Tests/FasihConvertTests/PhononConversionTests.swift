import AVFoundation
import FasihEngine
@testable import FasihConvert
import FasihKit
import FasihPhonon
import Foundation
import XCTest

/// Convert to Audio with Phonon voices (2.23): an Arabic Phonon voice as the voice, a Phonon voice of another language
/// as the voice for other languages, through every worker's engine with one model per role speaking for one worker at a
/// time. The models' turns, the workers and a voice that is not installed are tested without them; the conversions with
/// Gradium's models are opt-in, as for FasihPhononTests: FASIH_PHONON_BUNDLES, a folder of Core ML bundles (cloned into
/// a temporary store and compiled there; the folder given is never written).
///   FASIH_PHONON_CONVERT_OUT=<folder>: a short Arabic text converted with Bilal to MP3 and Opus there, timed.
///   FASIH_PHONON_BENCHMARK=1: a longer text with Bilal on 1, 2 and 3 workers, timed.
final class PhononConversionTests: XCTestCase {
    override class func setUp() { ConversionTests.setUp() }

    override class func tearDown() {
        if let store { try? FileManager.default.removeItem(at: store.folder) }
        store = nil
        compiled = []
        super.tearDown()
    }

    // MARK: - without the models

    /// A model speaks for one caller at a time, in the order they asked; one stopped while it waits leaves the line.
    func testOneWorkerAtATimeInTurn() {
        let turns = ConversionPhononVoices.Turns()
        let lock = NSLock()
        var inside = 0, most = 0, order: [Int] = []
        let first = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        let group = DispatchGroup()
        func enter(_ k: Int) {
            lock.lock()
            inside += 1
            most = max(most, inside)
            order.append(k)
            lock.unlock()
        }
        func leave() {
            lock.lock()
            inside -= 1
            lock.unlock()
        }
        // the first holds the model until the others are in line
        DispatchQueue.global().async(group: group) {
            turns.take(unless: { false }) {
                enter(0)
                first.signal()
                release.wait()
                leave()
            }
        }
        first.wait()
        for k in 1...4 {
            DispatchQueue.global().async(group: group) {
                turns.take(unless: { false }) {
                    enter(k)
                    Thread.sleep(forTimeInterval: 0.01)
                    leave()
                }
            }
            // each in line before the next asks
            while turns.waiting < k { Thread.sleep(forTimeInterval: 0.001) }
        }
        // a caller stopped while it waits leaves without its turn
        let stop = NSLock()
        var stopped = false
        var ran = false
        DispatchQueue.global().async(group: group) {
            let r: Int? = turns.take(unless: { stop.lock(); defer { stop.unlock() }; return stopped }) {
                ran = true
                return 1
            }
            XCTAssertNil(r)
        }
        while turns.waiting < 5 { Thread.sleep(forTimeInterval: 0.001) }
        stop.lock()
        stopped = true
        stop.unlock()
        while turns.waiting > 4 { Thread.sleep(forTimeInterval: 0.001) }
        release.signal()
        XCTAssertEqual(group.wait(timeout: .now() + 10), .success)
        XCTAssertEqual(most, 1, "one at a time")
        XCTAssertEqual(order, [0, 1, 2, 3, 4], "in the order they asked")
        XCTAssertFalse(ran)
        XCTAssertEqual(turns.waiting, 0)
    }

    /// With a Phonon voice as the voice, two workers at most (the model speaks for one at a time); with a Phonon voice
    /// for other languages only, as many as with Fasih's voices. On iPhone and iPad, each model's memory is kept free
    /// before a second worker.
    func testWorkers() {
        let fasih = ConversionWorkers.recommended(premium: false)
        XCTAssertEqual(ConversionWorkers.recommended(premium: false, phononModels: 1, phononMain: true), min(fasih, 2))
        XCTAssertEqual(ConversionWorkers.recommended(premium: false, phononModels: 2, phononMain: true), min(fasih, 2))
        #if os(macOS)
        XCTAssertEqual(ConversionWorkers.recommended(premium: false, phononModels: 1, phononMain: false), fasih)
        #endif
        let mb: UInt64 = 1 << 20
        let two = UInt64(2 * ConversionWorkers.compactWorkerMB + ConversionWorkers.marginMB) * mb
        XCTAssertEqual(ConversionWorkers.iOSWorkers(premium: false, cores: 6, available: two), 2)
        XCTAssertEqual(ConversionWorkers.iOSWorkers(premium: false, cores: 6, available: two, phononModels: 1), 1)
        XCTAssertEqual(ConversionWorkers.iOSWorkers(premium: false, cores: 6, available: two + 2 * 150 * mb, phononModels: 2), 2)
    }

    /// A Phonon voice that is not installed (or not compiled, or on an Intel Mac) is not one: the conversion is read by
    /// the add-on's fallback voice, as for a Fasih voice that was removed, and a secondary one by Fasih's voice.
    func testAPhononVoiceNotInstalled() throws {
        let empty = PhononStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent("fasih-phonon-none-\(UUID().uuidString)"))
        let phonon = ConversionPhononVoices(store: empty, reading: PhononReading())
        let factory = EngineRendererFactory(voice: ConversionVoice(voice: "phonon:ar:Bilal", secondaryVoice: "phonon:base:Zoey"),
                                            settings: FasihSettings(), phonon: phonon)
        XCTAssertFalse(factory.phononReadsTheText)
        XCTAssertEqual(factory.phononModels, [])
        XCTAssertEqual(factory.maximumWorkers, ConversionWorkers.recommended(premium: false))
        let voices = try spokenVoices {
            let summary = try AudioConversion(text: "مرحبا بكم. Press OK.", factory: factory, workers: 1).run(into: ConversionTests.MemoryWriter())
            XCTAssertGreaterThan(summary.audioSeconds, 1)
        }
        XCTAssertTrue(voices.contains("Aseel"), "\(voices)")
        XCTAssertTrue(voices.contains("Bdl"), "\(voices)")
        XCTAssertFalse(voices.contains { $0.hasPrefix("phonon:") }, "\(voices)")
        XCTAssertEqual(phonon.host.openModels, [])
    }

    /// A Phonon voice that is offered but cannot start (its model does not load): Aseel reads instead, as the engine has
    /// it read in the app's speech, and the factory tells the app; the conversion is not left silent.
    func testAPhononVoiceThatCannotStart() throws {
        let fm = FileManager.default
        let store = PhononStore(folder: fm.temporaryDirectory.appendingPathComponent("fasih-phonon-broken-\(UUID().uuidString)"))
        defer { try? fm.removeItem(at: store.folder) }
        // a bundle that looks installed and compiled, whose model is not one
        let dir = store.directory(ofModel: "ar")
        try fm.createDirectory(at: dir.appendingPathComponent("flow-c1200.mlmodelc"), withIntermediateDirectories: true)
        try Data("not a model".utf8).write(to: dir.appendingPathComponent("flow-c1200.mlmodelc/model.mil"))
        let manifest = #"{"built": 1, "files": [{"path": "flow-c1200.mlpackage/Manifest.json", "size": 1, "sha256": "0"}], "#
            + #""languages": ["ar"], "voices": ["Bilal"]}"#
        try Data(manifest.utf8).write(to: dir.appendingPathComponent("bundle.json"))
        let phonon = ConversionPhononVoices(store: store, reading: PhononReading())
        guard PhononModel.isSupported else {
            XCTAssertTrue(phonon.voices.isEmpty, "none offered on an Intel Mac")
            return
        }
        XCTAssertEqual(phonon.voices.map(\.id), ["phonon:ar:Bilal"])
        let factory = EngineRendererFactory(voice: ConversionVoice(voice: "phonon:ar:Bilal"), settings: FasihSettings(), phonon: phonon)
        XCTAssertTrue(factory.phononReadsTheText)
        let writer = ConversionTests.MemoryWriter()
        let voices = try spokenVoices {
            let summary = try AudioConversion(text: "مرحبا بكم في فصيح. هذه جملة ثانية.", factory: factory, workers: 2).run(into: writer)
            XCTAssertGreaterThan(summary.audioSeconds, 1)
        }
        XCTAssertTrue(voices.contains("Aseel"), "\(voices)")
        XCTAssertEqual(factory.fallback?.voice, "phonon:ar:Bilal")
        XCTAssertEqual(factory.fallback?.standIn, "Aseel")
        XCTAssertNil(store.calibrations.calibration(of: "phonon:ar:Bilal"))
    }

    // MARK: - with Gradium's models (opt-in)

    nonisolated(unsafe) static var store: PhononStore?
    nonisolated(unsafe) static var compiled: Set<String> = []

    /// A temporary store with the models given (cloned, compiled there for this Mac), and `keys` among them; skips the
    /// test when FASIH_PHONON_BUNDLES is not set or lacks one.
    func phononStore(_ keys: [String]) throws -> PhononStore {
        guard let dir = ProcessInfo.processInfo.environment["FASIH_PHONON_BUNDLES"], !dir.isEmpty else {
            throw XCTSkip("FASIH_PHONON_BUNDLES is not set")
        }
        guard PhononModel.isSupported else { throw XCTSkip("Phonon voices need Apple silicon") }
        let fm = FileManager.default
        let store = Self.store ?? PhononStore(folder: fm.temporaryDirectory.appendingPathComponent("fasih-phonon-convert-\(UUID().uuidString)"))
        if Self.store == nil {
            try fm.createDirectory(at: store.folder, withIntermediateDirectories: true)
            Self.store = store
            // the bundles, each in a folder of its own (at most two levels down), and Gradium's catalogue beside them
            let base = URL(fileURLWithPath: dir)
            var bundles: [URL] = []
            for a in (try? fm.contentsOfDirectory(atPath: base.path)) ?? [] {
                let u = base.appendingPathComponent(a)
                if fm.fileExists(atPath: u.appendingPathComponent("bundle.json").path) { bundles.append(u); continue }
                for b in (try? fm.contentsOfDirectory(atPath: u.path)) ?? [] where fm.fileExists(atPath: u.appendingPathComponent(b).appendingPathComponent("bundle.json").path) {
                    bundles.append(u.appendingPathComponent(b))
                }
            }
            for src in bundles {
                guard let key = PhononStore.key(forBundle: src), !fm.fileExists(atPath: store.directory(ofModel: key).path) else { continue }
                try fm.copyItem(at: src, to: store.directory(ofModel: key))
            }
            if let data = try? Data(contentsOf: base.appendingPathComponent("voices.jsonl")) {
                store.saveDetails(PhononStore.details(fromCatalog: data))
            }
        }
        for key in keys where !Self.compiled.contains(key) {
            guard store.installedModels().contains(where: { $0.key == key }) else { throw XCTSkip("no \(key) bundle in FASIH_PHONON_BUNDLES") }
            try store.compile(model: key)
            Self.compiled.insert(key)
        }
        return store
    }

    /// The voices the engines gave text to while `body` ran.
    func spokenVoices(_ body: () throws -> Void) rethrows -> Set<String> {
        let lock = NSLock()
        var voices: Set<String> = []
        SpeechEngine.messageObserver = { v, _ in
            lock.lock()
            voices.insert(v)
            lock.unlock()
        }
        defer { SpeechEngine.messageObserver = nil }
        try body()
        lock.lock()
        defer { lock.unlock() }
        return voices
    }

    /// Seconds of speech a text of `characters` letters may plausibly take at the normal rate: 5 to 25 a second.
    func assertPlausible(_ seconds: Double, characters: Int, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertGreaterThan(seconds, Double(characters) / 25, what, file: file, line: line)
        XCTAssertLessThan(seconds, Double(characters) / 5, what, file: file, line: line)
    }

    static let arabic = """
    ذهب الولد إلى المدرسة صباحا، وقرأ كتابا جديدا عن تاريخ المدن القديمة. ثم عاد إلى البيت وساعد أمه في ترتيب الحديقة.

    وفي المساء جلست الأسرة معا، وتحدثوا عن رحلتهم القادمة إلى البحر في الخامس عشر من الشهر.
    """

    /// Bilal reads the Arabic: measured before he first speaks (saved for the app's speech), on at most two workers, the
    /// file as long as the text, and not silent; the English is read by Fasih's voice for other languages (Automatic).
    func testAnArabicPhononVoice() throws {
        let store = try phononStore(["ar"])
        let phonon = ConversionPhononVoices(store: store, reading: PhononReading())
        XCTAssertNil(store.calibrations.calibration(of: "phonon:ar:Bilal"))
        let factory = EngineRendererFactory(voice: ConversionVoice(voice: "phonon:ar:Bilal"), settings: FasihSettings(), phonon: phonon)
        XCTAssertTrue(factory.phononReadsTheText)
        XCTAssertEqual(factory.phononModels, ["ar"])
        XCTAssertEqual(factory.maximumWorkers, min(2, ConversionWorkers.recommended(premium: false)))
        let text = Self.arabic + "\n\nThe last line is in English."
        let writer = ConversionTests.MemoryWriter()
        let conversion = AudioConversion(text: text, factory: factory, workers: 6)
        XCTAssertLessThanOrEqual(conversion.workerCount, 2, "bounded by the factory")
        let start = Date()
        var summary: AudioConversion.Summary?
        let voices = try spokenVoices { summary = try conversion.run(into: writer) }
        let s = try XCTUnwrap(summary)
        print(String(format: "PHONON-CONVERT Bilal: %.1f s of speech in %.1f s on %d workers", s.audioSeconds,
                     Date().timeIntervalSince(start), s.workers))
        XCTAssertLessThanOrEqual(s.workers, 2)
        assertPlausible(s.audioSeconds, characters: text.count, "Bilal")
        XCTAssertGreaterThan(EncoderTests.rms(writer.samples.map { Float($0) / 32768 }), 0.02, "not silent")
        XCTAssertTrue(voices.contains("phonon:ar:Bilal"), "\(voices)")
        XCTAssertFalse(voices.contains("Aseel"), "Bilal started: \(voices)")
        XCTAssertTrue(voices.contains("Bdl"), "\(voices)")
        XCTAssertNotNil(store.calibrations.calibration(of: "phonon:ar:Bilal"), "measured, and saved for the app's speech")
        XCTAssertEqual(phonon.host.openModels, ["ar"])
    }

    /// Aseel reads the Arabic and a Phonon voice of English the Latin text, on as many workers as Aseel alone.
    func testAPhononSecondaryVoice() throws {
        let store = try phononStore(["base"])
        let phonon = ConversionPhononVoices(store: store, reading: PhononReading())
        let english = try XCTUnwrap(phonon.voices.first { $0.language == "en" }).id
        let factory = EngineRendererFactory(voice: ConversionVoice(voice: "Aseel", secondaryVoice: english), settings: FasihSettings(),
                                            phonon: phonon)
        XCTAssertFalse(factory.phononReadsTheText)
        XCTAssertEqual(factory.phononModels, ["base"])
        XCTAssertEqual(factory.maximumWorkers, ConversionWorkers.recommended(premium: false))
        let writer = ConversionTests.MemoryWriter()
        var summary: AudioConversion.Summary?
        let start = Date()
        let voices = try spokenVoices {
            summary = try AudioConversion(text: ConversionTests.bilingual, factory: factory, workers: 3).run(into: writer)
        }
        let s = try XCTUnwrap(summary)
        print(String(format: "PHONON-CONVERT Aseel with %@: %.1f s of speech in %.1f s on %d workers", english, s.audioSeconds,
                     Date().timeIntervalSince(start), s.workers))
        assertPlausible(s.audioSeconds, characters: ConversionTests.bilingual.count, "Aseel and \(english)")
        XCTAssertGreaterThan(EncoderTests.rms(writer.samples.map { Float($0) / 32768 }), 0.02, "not silent")
        XCTAssertTrue(voices.contains(english), "\(voices)")
        XCTAssertTrue(voices.contains("Aseel"), "\(voices)")
        XCTAssertFalse(voices.contains("Bdl"), "the Phonon voice read the English: \(voices)")
        XCTAssertEqual(phonon.host.openModels, ["base"])

        // the English alone, as long as its text
        let latin = "The second paragraph is in English, read by the voice for other languages. It has two sentences."
        let only = ConversionTests.MemoryWriter()
        let t = try AudioConversion(text: latin, factory: factory, workers: 1).run(into: only)
        assertPlausible(t.audioSeconds, characters: latin.count, english)
        XCTAssertGreaterThan(EncoderTests.rms(only.samples.map { Float($0) / 32768 }), 0.02, "not silent")
    }

    /// Gradium's Italian model makes only silence on the CPU: a conversion still hears it (on the Neural Engine, also
    /// where the CPU is the rule), and a main voice falls back to Aseel only when a voice cannot start at all.
    func testItalianIsHeard() throws {
        let store = try phononStore(["it"])
        let reading = PhononReading()
        let italian = "Buongiorno a tutti. Oggi parliamo di musica e di libri antichi."
        for unit in [PhononComputeUnit.neuralEngine, .cpu] {
            let phonon = ConversionPhononVoices(store: store, computeUnit: unit, reading: reading)
            let giulia = try XCTUnwrap(phonon.voices.first { $0.model == "it" }).id
            let factory = EngineRendererFactory(voice: ConversionVoice(voice: "Aseel", secondaryVoice: giulia), settings: FasihSettings(),
                                                phonon: phonon)
            let writer = ConversionTests.MemoryWriter()
            var summary: AudioConversion.Summary?
            let voices = try spokenVoices {
                summary = try AudioConversion(text: italian, factory: factory, workers: 2).run(into: writer)
            }
            let s = try XCTUnwrap(summary)
            print(String(format: "PHONON-CONVERT %@ (%@ rule): %.1f s of speech", giulia, unit.rawValue, s.audioSeconds))
            XCTAssertTrue(voices.contains(giulia), "\(unit): \(voices)")
            assertPlausible(s.audioSeconds, characters: italian.count, "\(giulia) (\(unit))")
            XCTAssertGreaterThan(EncoderTests.rms(writer.samples.map { Float($0) / 32768 }), 0.02, "\(unit): not silent")
        }
    }

    /// A short Arabic text with Bilal to MP3 and Opus files (FASIH_PHONON_CONVERT_OUT names their folder), as the app
    /// converts it, timed. The first, to a WAV file, also measures Bilal, and run alone (--filter
    /// PhononConversionTests/testBilalToFiles) opens the model for the first time: Core ML compiles it for this Mac's
    /// Neural Engine, once, as after an installation.
    func testBilalToFiles() throws {
        guard let out = ProcessInfo.processInfo.environment["FASIH_PHONON_CONVERT_OUT"], !out.isEmpty else {
            throw XCTSkip("FASIH_PHONON_CONVERT_OUT is not set")
        }
        let store = try phononStore(["ar"])
        store.calibrations.removeAll()
        let folder = URL(fileURLWithPath: out)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let text = "بسم الله الرحمن الرحيم. " + Self.arabic
        var lines: [String] = []
        for format in [AudioFileFormat.wav, .mp3, .opus] {
            // a conversion of its own each time, as the app makes it (the model opened again)
            let phonon = ConversionPhononVoices(store: store, reading: PhononReading())
            let factory = EngineRendererFactory(voice: ConversionVoice(voice: "phonon:ar:Bilal"), settings: FasihSettings(), phonon: phonon)
            let url = folder.appendingPathComponent("Bilal." + format.fileExtension)
            let writer = try AudioFileWriters.make(AudioFileSettings(format: format, title: "Bilal"), url: url, sampleRate: factory.sampleRate)
            let start = Date()
            let summary = try AudioConversion(text: text, factory: factory, pauses: .standard).run(into: writer)
            try writer.finish()
            let elapsed = Date().timeIntervalSince(start)
            let size = (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
            lines.append(String(format: "%@: %.1f s of speech in %.1f s (%.1fx real time) on %d workers, %d bytes", url.path,
                                summary.audioSeconds, elapsed, summary.audioSeconds / elapsed, summary.workers, size))
            assertPlausible(summary.audioSeconds, characters: text.count, format.rawValue)
            if format == .mp3 {
                let f = try AVAudioFile(forReading: url)
                XCTAssertEqual(Double(f.length) / f.fileFormat.sampleRate, summary.audioSeconds, accuracy: 0.2)
            }
        }
        print(lines.map { "PHONON-FILE " + $0 }.joined(separator: "\n"))
    }

    /// Bilal on 1, 2 and 3 workers (FASIH_PHONON_BENCHMARK=1): the model speaks for one at a time, so a second worker
    /// gains only the time the other spends preparing its sentences, and a third nothing.
    func testWorkersBenchmark() throws {
        guard ProcessInfo.processInfo.environment["FASIH_PHONON_BENCHMARK"] != nil else { throw XCTSkip("set FASIH_PHONON_BENCHMARK=1") }
        let store = try phononStore(["ar"])
        let text = String(ConversionBenchmark.text.prefix(2500))
        let phonon = ConversionPhononVoices(store: store, reading: PhononReading())
        let factory = EngineRendererFactory(voice: ConversionVoice(voice: "phonon:ar:Bilal"), settings: FasihSettings(), phonon: phonon)
        // the model opened (and compiled for the Neural Engine) and the voice measured before the timings
        _ = try AudioConversion(text: "مرحبا.", factory: factory, workers: 1).run(into: ConversionTests.MemoryWriter())
        var lines: [String] = []
        for workers in [1, 2, 3] {
            let unbounded = AudioConversion(text: text, factory: Unbounded(factory), workers: workers)
            let start = Date()
            let (summary, peak) = try ConversionBenchmark.peak { try unbounded.run(into: ConversionTests.MemoryWriter()) }
            let elapsed = Date().timeIntervalSince(start)
            lines.append(String(format: "%d worker(s): %.1f s of speech in %.1f s, %.1fx real time, peak footprint %.0f MB", workers,
                                summary.audioSeconds, elapsed, summary.audioSeconds / elapsed, peak))
        }
        print(lines.map { "PHONON-WORKERS " + $0 }.joined(separator: "\n"))
    }

    /// A factory's renderers, without its limit on workers (to time more than it allows).
    final class Unbounded: PieceRendererFactory, @unchecked Sendable {
        let base: PieceRendererFactory
        init(_ base: PieceRendererFactory) { self.base = base }
        var sampleRate: Int { base.sampleRate }
        var maximumWorkers: Int { 8 }
        func makeRenderer() throws -> PieceRenderer { try base.makeRenderer() }
    }
}
