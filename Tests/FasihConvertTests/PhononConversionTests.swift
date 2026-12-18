import AVFoundation
import FasihEngine
@testable import FasihConvert
import FasihKit
import FasihPhonon
import Foundation
import XCTest

/// Convert to Audio with Phonon voices (2.23): an Arabic Phonon voice as the voice, a Phonon voice of another language
/// as the voice for other languages, through every worker's engine, each copy of a model speaking for one worker at a
/// time (on a Mac up to three copies, the first on the Neural Engine; on iPhone and iPad one). The copies' turns, the
/// workers and a voice that is not installed are tested without the models; the conversions with Gradium's models are
/// opt-in, as for FasihPhononTests: FASIH_PHONON_BUNDLES, a folder of Core ML bundles (cloned into a temporary store and
/// compiled there; the folder given is never written).
///   FASIH_PHONON_CONVERT_OUT=<folder>: a short Arabic text converted with Bilal to MP3 and Opus there, timed.
///   FASIH_PHONON_BENCHMARK=1: a longer text with Bilal on 1 to 5 workers, with one copy of the model and with three.
final class PhononConversionTests: XCTestCase {
    override class func setUp() { ConversionTests.setUp() }

    override class func tearDown() {
        if let store { try? FileManager.default.removeItem(at: store.folder) }
        store = nil
        compiled = []
        super.tearDown()
    }

    // MARK: - without the models

    /// A copy speaks for one caller at a time, in the order they asked; one stopped while it waits leaves the line.
    func testOneWorkerAtATimeInTurn() {
        let turns = ConversionPhononVoices.Copies(limit: 1) { true }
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
            turns.take(unless: { false }) { _ in
                enter(0)
                first.signal()
                release.wait()
                leave()
            }
        }
        first.wait()
        for k in 1...4 {
            DispatchQueue.global().async(group: group) {
                turns.take(unless: { false }) { _ in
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
            let r: Int? = turns.take(unless: { stop.lock(); defer { stop.unlock() }; return stopped }) { _ in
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

    /// Copies are made when every one is busy, up to their limit and while the memory allows, the first (on the Neural
    /// Engine) taken before the others; a model found silent on the CPU keeps its first copy only.
    func testCopiesOfAModel() {
        for (limit, memory, most) in [(3, true, 3), (3, false, 1), (1, true, 1)] {
            let copies = ConversionPhononVoices.Copies(limit: limit) { memory }
            let lock = NSLock()
            var inside = 0, top = 0, used: Set<Int> = []
            let group = DispatchGroup()
            for _ in 0..<6 {
                DispatchQueue.global().async(group: group) {
                    copies.take(unless: { false }) { copy in
                        lock.lock()
                        inside += 1
                        top = max(top, inside)
                        used.insert(copy)
                        lock.unlock()
                        Thread.sleep(forTimeInterval: 0.05)
                        lock.lock()
                        inside -= 1
                        lock.unlock()
                    }
                }
            }
            XCTAssertEqual(group.wait(timeout: .now() + 10), .success)
            XCTAssertEqual(top, most, "limit \(limit), memory \(memory)")
            XCTAssertEqual(used, Set(0..<most))
            XCTAssertEqual(copies.count, most)
            // one caller alone takes the first copy
            XCTAssertEqual(copies.take(unless: { false }) { $0 }, 0)
        }
        let copies = ConversionPhononVoices.Copies(limit: 3) { true }
        let group = DispatchGroup()
        for _ in 0..<3 {
            DispatchQueue.global().async(group: group) { copies.take(unless: { false }) { _ in Thread.sleep(forTimeInterval: 0.05) } }
        }
        XCTAssertEqual(group.wait(timeout: .now() + 10), .success)
        copies.keepOnlyTheFirst()
        var after: Set<Int> = []
        let lock = NSLock()
        for _ in 0..<3 {
            DispatchQueue.global().async(group: group) {
                copies.take(unless: { false }) { copy in
                    lock.lock()
                    after.insert(copy)
                    lock.unlock()
                    Thread.sleep(forTimeInterval: 0.02)
                }
            }
        }
        XCTAssertEqual(group.wait(timeout: .now() + 10), .success)
        XCTAssertEqual(after, [0], "the first copy only")
    }

    /// With a Phonon voice as the voice, a worker more than the copies of its model: on a Mac up to three copies (two
    /// on the CPU while the memory allows), so four workers; one copy on iPhone and iPad, so two; one copy for Italian,
    /// silent on the CPU. With a Phonon voice for other languages only, as many workers as with Fasih's voices. On iPhone
    /// and iPad, each model's memory is kept free before a second worker.
    func testWorkers() {
        let fasih = ConversionWorkers.recommended(premium: false)
        XCTAssertEqual(ConversionWorkers.recommended(premium: false, phononModels: 1, phononMain: true), min(fasih, 2))
        XCTAssertEqual(ConversionWorkers.recommended(premium: false, phononModels: 2, phononMain: true, phononCopies: 3), min(fasih, 4))
        let store = PhononStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent("fasih-phonon-none-\(UUID().uuidString)"))
        let roomy = ConversionPhononVoices(store: store, reading: PhononReading(), memoryAllows: { _ in true })
        let tight = ConversionPhononVoices(store: store, reading: PhononReading(), memoryAllows: { $0 <= ConversionWorkers.phononCopyMB })
        let none = ConversionPhononVoices(store: store, reading: PhononReading(), memoryAllows: { _ in false })
        #if os(macOS)
        XCTAssertEqual(ConversionPhononVoices.defaultMaxCopies, 3)
        XCTAssertEqual(roomy.plannedCopies(ofModel: "ar"), 3)
        XCTAssertEqual(tight.plannedCopies(ofModel: "ar"), 2)
        XCTAssertEqual(ConversionWorkers.recommended(premium: false, phononModels: 1, phononMain: false), fasih)
        #else
        XCTAssertEqual(ConversionPhononVoices.defaultMaxCopies, 1)
        XCTAssertEqual(roomy.plannedCopies(ofModel: "ar"), 1)
        XCTAssertEqual(tight.plannedCopies(ofModel: "ar"), 1)
        #endif
        XCTAssertEqual(none.plannedCopies(ofModel: "ar"), 1)
        XCTAssertEqual(roomy.plannedCopies(ofModel: "it"), 1, "Italian: the Neural Engine only")
        XCTAssertTrue(ConversionWorkers.memoryAllows(extraMB: 50, available: UInt64(50 + ConversionWorkers.marginMB) << 20))
        XCTAssertFalse(ConversionWorkers.memoryAllows(extraMB: 50, available: UInt64(49 + ConversionWorkers.marginMB) << 20))
        XCTAssertTrue(ConversionWorkers.memoryAllows(extraMB: 50, available: nil), "memory that cannot be told allows")
        XCTAssertNotNil(ConversionWorkers.availableMemory())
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

    /// Bilal reads the Arabic: measured before he first speaks (saved for the app's speech), on a worker more than the
    /// copies of his model (four on a Mac, two on iPhone and iPad), the file as long as the text, and not silent; the
    /// English is read by Fasih's voice for other languages (Automatic).
    func testAnArabicPhononVoice() throws {
        let store = try phononStore(["ar"])
        let phonon = ConversionPhononVoices(store: store, reading: PhononReading())
        XCTAssertNil(store.calibrations.calibration(of: "phonon:ar:Bilal"))
        let factory = EngineRendererFactory(voice: ConversionVoice(voice: "phonon:ar:Bilal"), settings: FasihSettings(), phonon: phonon)
        XCTAssertTrue(factory.phononReadsTheText)
        XCTAssertEqual(factory.phononModels, ["ar"])
        #if os(macOS)
        XCTAssertEqual(factory.phononCopies, 3)
        #else
        XCTAssertEqual(factory.phononCopies, 1)
        #endif
        XCTAssertEqual(factory.maximumWorkers, min(factory.phononCopies + 1, ConversionWorkers.recommended(premium: false)))
        let text = Self.arabic + "\n\nThe last line is in English."
        let writer = ConversionTests.MemoryWriter()
        // each sentence a piece of its own: the workers ask for the model at once
        let conversion = AudioConversion(text: text, factory: factory, workers: 6, pauses: .init(sentence: 300, paragraph: 600))
        XCTAssertLessThanOrEqual(conversion.workerCount, factory.phononCopies + 1, "bounded by the factory")
        let start = Date()
        var summary: AudioConversion.Summary?
        let voices = try spokenVoices { summary = try conversion.run(into: writer) }
        let s = try XCTUnwrap(summary)
        print(String(format: "PHONON-CONVERT Bilal: %.1f s of speech in %.1f s on %d workers", s.audioSeconds,
                     Date().timeIntervalSince(start), s.workers))
        XCTAssertLessThanOrEqual(s.workers, factory.phononCopies + 1)
        XCTAssertLessThanOrEqual(phonon.cpuCopies(ofModel: "ar"), factory.phononCopies - 1)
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

    /// On a Mac, a worker asking for Bilal while his first copy speaks gets a copy on the CPU, which speaks as the first
    /// does: about as long, as loud (one calibration for every copy). On iPhone and iPad it waits for the first.
    func testASecondCopyOnTheCPU() throws {
        let store = try phononStore(["ar"])
        let phonon = ConversionPhononVoices(store: store, reading: PhononReading(variation: 0), memoryAllows: { _ in true })
        let bilal = "phonon:ar:Bilal"
        let text = "ذَهَبَ الوَلَدُ إِلَى المَدْرَسَةِ صَبَاحًا، وَقَرَأَ كِتَابًا جَدِيدًا عَنْ تَارِيخِ المُدُنِ القَدِيمَةِ."
        let lock = NSLock()
        var outs: [[Int16]] = [[], []]
        let speaking = DispatchSemaphore(value: 0), second = DispatchSemaphore(value: 0)
        let group = DispatchGroup()
        for k in 0..<2 {
            DispatchQueue.global().async(group: group) {
                if k == 1 { speaking.wait() }
                var o: [Int16] = []
                do {
                    try phonon.start(bilal)
                    try phonon.speak(text, voice: bilal, rate: 50, pitch: 50, volume: 50, rateBoost: false, sampleRate: 24000,
                                     pieceLimit: 400, shouldStop: { false }) { chunk in
                        if k == 0 && o.isEmpty {
                            // the first copy is held until the second worker speaks (or 5 s: one copy only)
                            speaking.signal()
                            _ = second.wait(timeout: .now() + 5)
                        }
                        if k == 1 && o.isEmpty { second.signal() }
                        o += chunk
                    }
                } catch {
                    XCTFail("\(error)")
                }
                lock.lock()
                outs[k] = o
                lock.unlock()
            }
        }
        XCTAssertEqual(group.wait(timeout: .now() + 60), .success)
        #if os(macOS)
        XCTAssertEqual(phonon.cpuCopies(ofModel: "ar"), 1)
        #else
        XCTAssertEqual(phonon.cpuCopies(ofModel: "ar"), 0)
        #endif
        for o in outs { assertPlausible(Double(o.count) / 24000, characters: text.count, "Bilal") }
        let rms = outs.map { EncoderTests.rms($0.map { Float($0) / 32768 }) }
        print(String(format: "PHONON-COPIES Bilal: Neural Engine %.2f s, %.1f dB; CPU %.2f s, %.1f dB", Double(outs[0].count) / 24000,
                     20 * log10(rms[0]), Double(outs[1].count) / 24000, 20 * log10(rms[1])))
        XCTAssertEqual(20 * log10(rms[0] / rms[1]), 0, accuracy: 3, "as loud")
        XCTAssertEqual(Double(outs[1].count) / Double(outs[0].count), 1, accuracy: 0.3, "about as long")
    }

    /// Gradium's Italian model makes only silence on the CPU: a conversion still hears it, on the Neural Engine (also
    /// where the CPU is the rule), with no copy on the CPU however many workers ask for it.
    func testItalianIsHeard() throws {
        let store = try phononStore(["it"])
        let reading = PhononReading()
        let italian = "Buongiorno a tutti. Oggi parliamo di musica e di libri antichi.\n\nLa sera leggiamo insieme.\n\n"
            + "Domani andiamo al mare con gli amici. Poi torniamo a casa."
        for unit in [PhononComputeUnit.neuralEngine, .cpu] {
            let phonon = ConversionPhononVoices(store: store, computeUnit: unit, reading: reading)
            let giulia = try XCTUnwrap(phonon.voices.first { $0.model == "it" }).id
            let factory = EngineRendererFactory(voice: ConversionVoice(voice: "Aseel", secondaryVoice: giulia), settings: FasihSettings(),
                                                phonon: phonon)
            let writer = ConversionTests.MemoryWriter()
            var summary: AudioConversion.Summary?
            let voices = try spokenVoices {
                summary = try AudioConversion(text: italian, factory: factory, workers: 4, pauses: .init(sentence: 300, paragraph: 600))
                    .run(into: writer)
            }
            let s = try XCTUnwrap(summary)
            print(String(format: "PHONON-CONVERT %@ (%@ rule): %.1f s of speech on %d workers", giulia, unit.rawValue, s.audioSeconds,
                         s.workers))
            XCTAssertEqual(phonon.cpuCopies(ofModel: "it"), 0, "never on the CPU")
            XCTAssertEqual(phonon.plannedCopies(ofModel: "it"), 1)
            XCTAssertTrue(voices.contains(giulia), "\(unit): \(voices)")
            assertPlausible(s.audioSeconds, characters: italian.count, "\(giulia) (\(unit))")
            XCTAssertGreaterThan(EncoderTests.rms(writer.samples.map { Float($0) / 32768 }), 0.02, "\(unit): not silent")
        }
    }

    /// A model found silent on the CPU that was not known to be (Italian, here not marked as such): its copy on the CPU
    /// is let go before a sound is given, the worker speaks on the first copy, and the model has no copy on the CPU from
    /// then on.
    func testAModelFoundSilentOnTheCPU() throws {
        let store = try phononStore(["it"])
        guard ConversionPhononVoices.defaultMaxCopies > 1 else { throw XCTSkip("one copy of a model on iPhone and iPad") }
        let phonon = ConversionPhononVoices(store: store, reading: PhononReading(), neuralEngineOnly: [], memoryAllows: { _ in true })
        let giulia = try XCTUnwrap(phonon.voices.first { $0.model == "it" }).id
        XCTAssertEqual(phonon.plannedCopies(ofModel: "it"), 3)
        let text = "Buongiorno a tutti. Oggi parliamo di musica e di libri antichi."
        let lock = NSLock()
        var outs: [[Int16]] = [[], []]
        let speaking = DispatchSemaphore(value: 0)
        let group = DispatchGroup()
        for k in 0..<2 {
            DispatchQueue.global().async(group: group) {
                if k == 1 { speaking.wait() }
                var o: [Int16] = []
                do {
                    try phonon.start(giulia)
                    try phonon.speak(text, voice: giulia, rate: 50, pitch: 50, volume: 50, rateBoost: false, sampleRate: 24000,
                                     pieceLimit: 400, shouldStop: { false }) { chunk in
                        if k == 0 && o.isEmpty {
                            // the first copy is held a moment: the second worker asks for a copy on the CPU meanwhile
                            speaking.signal()
                            Thread.sleep(forTimeInterval: 1.5)
                        }
                        o += chunk
                    }
                } catch {
                    XCTFail("\(error)")
                }
                lock.lock()
                outs[k] = o
                lock.unlock()
            }
        }
        XCTAssertEqual(group.wait(timeout: .now() + 60), .success)
        XCTAssertEqual(phonon.cpuCopies(ofModel: "it"), 0, "let go")
        XCTAssertEqual(phonon.plannedCopies(ofModel: "it"), 1, "the Neural Engine only from then on")
        for o in outs {
            assertPlausible(Double(o.count) / 24000, characters: text.count, giulia)
            XCTAssertGreaterThan(EncoderTests.rms(o.map { Float($0) / 32768 }), 0.02, "heard")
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

    /// Bilal on 1 to 5 workers (FASIH_PHONON_BENCHMARK=1), with one copy of his model and with up to three (the first on
    /// the Neural Engine, the others on the CPU): a copy speaks for one worker at a time, so a worker more than the copies
    /// gains only the time the others spend preparing their sentences, and more nothing.
    func testWorkersBenchmark() throws {
        guard ProcessInfo.processInfo.environment["FASIH_PHONON_BENCHMARK"] != nil else { throw XCTSkip("set FASIH_PHONON_BENCHMARK=1") }
        let store = try phononStore(["ar"])
        let text = String(ConversionBenchmark.text.prefix(2500))
        var lines: [String] = []
        for copies in [1, ConversionPhononVoices.defaultMaxCopies] {
            let phonon = ConversionPhononVoices(store: store, reading: PhononReading(), maxCopies: copies)
            let factory = EngineRendererFactory(voice: ConversionVoice(voice: "phonon:ar:Bilal"), settings: FasihSettings(), phonon: phonon)
            // the model opened (and compiled for the Neural Engine) and the voice measured before the timings
            _ = try AudioConversion(text: "مرحبا.", factory: factory, workers: 1).run(into: ConversionTests.MemoryWriter())
            for workers in 1...5 {
                let unbounded = AudioConversion(text: text, factory: Unbounded(factory), workers: workers)
                let start = Date()
                let (summary, peak) = try ConversionBenchmark.peak { try unbounded.run(into: ConversionTests.MemoryWriter()) }
                let elapsed = Date().timeIntervalSince(start)
                lines.append(String(format: "up to %d cop%@, %d worker(s)%@: %.1f s of speech in %.1f s, %.1fx real time, %d on the CPU, "
                                    + "peak footprint %.0f MB", copies, copies == 1 ? "y" : "ies", workers,
                                    workers == factory.maximumWorkers ? " (the factory's)" : "", summary.audioSeconds, elapsed,
                                    summary.audioSeconds / elapsed, phonon.cpuCopies(ofModel: "ar"), peak))
            }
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
