import FasihEngine
import FasihPhonon
import Foundation

/// Fasih 2.23's Phonon voices as one process speaks them (the app, or the speech extension): the engine's provider for
/// voices whose id starts with "phonon:", as upstream's `Engine` (phonon.py) is the driver's. The installed voices are
/// looked at again every few seconds, so an installation or a removal in the app reaches the speech extension; they are
/// read again only when what is installed changed (`PhononStore.installStamp`), not before a sentence after a pause, and
/// a model whose files changed is closed.
///
/// One model in memory per role, as upstream keeps them: the Arabic voice's (a main voice) and the secondary voice's (a
/// voice of another language, which reads Latin text, or a passage marked as its language); in the speech extension on
/// iPhone and iPad, one at a time (`maxOpenModels`). A model opens when its voice
/// first speaks (or when the engine's preload warms it) and closes when the voices change (`keep(only:)`), when its
/// files are removed, or when memory runs short (`close()`).
///
/// It runs on the CPU in the speech extension (a model loads in under a second there and compiles nothing) and on the
/// Neural Engine in the app; it never writes a bundle: a model that is not compiled yet is not offered. Each voice is
/// matched to Fasih's own voices by its calibration (`PhononCalibrator`): the app measures a voice the first time it
/// speaks there, in the background (upstream does the same), and saves it for the extension, which only reads it.
public final class PhononHost: NeuralVoiceProvider, @unchecked Sendable {
    /// This process's Phonon voices.
    public static let shared = PhononHost()

    public let store: PhononStore
    public let computeUnit: PhononComputeUnit
    /// Whether this process measures voices that have no calibration yet (the app; never the speech extension, which
    /// cannot write the App Group).
    public let calibrates: Bool
    /// How many models may be open at once: one per role (2), as upstream; 1 in the speech extension on iPhone and iPad,
    /// whose memory a second model (about 120 MB each on the CPU) would take past what the system allows it.
    public let maxOpenModels: Int
    /// Whether each piece's lines of upstream's timing log (when its sound starts and why, what it took; numbers only,
    /// never the text) go to the detailed diagnostics while they are on: the speech's host, not a conversion's, whose
    /// thousands of pieces would push everything else out of the diagnostics file.
    public let logsTiming: Bool
    /// The sound of short texts each open model keeps to be said again at once (3.0, `PhononSpeaker.shortTextBytes`): the
    /// speech's host, not a conversion's, which never says a text twice for someone listening.
    public let shortTextBytes: Int
    /// Whether a text goes on after a piece the voice could not read (speech); a conversion's host throws, so the piece is
    /// tried again and told (3.0).
    public let skipsFailedPieces: Bool
    private let reading: () -> PhononReading
    private let lock = NSLock()
    private var listed: [PhononVoiceInfo] = []
    private var listedAt = Date.distantPast
    /// The store's `installStamp()` when the voices were listed: listed again only when it changed.
    private var listedStamp: [String]?
    /// `listLifetime` (tests: 0, the store looked at every time).
    var listLifetime = PhononHost.listLifetime
    /// The open models by role: the main (Arabic) voice's and the secondary voice's.
    private var speakers: [Role: (model: String, speaker: PhononSpeaker)] = [:]
    /// The voices being measured, or that could not be, each with its file (`calibrationKey`).
    private var calibrating: Set<String> = []
    /// Models found to make only silence on the CPU in this process: opened on the Neural Engine from then on.
    private var silentOnCPU: Set<String> = []

    enum Role: Hashable { case main, secondary }

    /// How long the list of installed voices is kept before the store is looked at again (upstream: 3 s); it is then
    /// listed again only when what is installed changed (`PhononStore.installStamp`).
    static let listLifetime: TimeInterval = 3

    /// `reading`: the settings a voice reads with (`FasihSettings`' Phonon settings), asked at every text.
    public init(store: PhononStore = PhononStore(folder: FasihPaths.shared.phononVoices),
                computeUnit: PhononComputeUnit = PhononHost.defaultComputeUnit,
                calibrates: Bool = !FasihPaths.isExtension,
                maxOpenModels: Int = NeuralHost.isSystemVoiceProcess ? 1 : 2, logsTiming: Bool = true,
                shortTextBytes: Int = PhononHost.defaultShortTextBytes, skipsFailedPieces: Bool = true,
                reading: @escaping () -> PhononReading = PhononHost.settingsReading) {
        self.store = store
        self.computeUnit = computeUnit
        self.calibrates = calibrates
        self.maxOpenModels = max(1, maxOpenModels)
        self.logsTiming = logsTiming
        self.shortTextBytes = shortTextBytes
        self.skipsFailedPieces = skipsFailedPieces
        self.reading = reading
    }

    /// The CPU in the speech extension, the Neural Engine in the app.
    public static var defaultComputeUnit: PhononComputeUnit { FasihPaths.isExtension ? .cpu : .neuralEngine }

    /// 16 MB on a Mac, as upstream (nearly six minutes of sound); half of it on iPhone and iPad, where the speech extension
    /// is allowed little memory.
    #if os(macOS)
    public static let defaultShortTextBytes = 16 << 20
    #else
    public static let defaultShortTextBytes = 8 << 20
    #endif

    /// The Phonon settings of `SettingsStore.shared`.
    public static func settingsReading() -> PhononReading {
        PhononReading(settings: SettingsStore.shared.current)
    }

    // MARK: - voices

    /// The Phonon voices that can speak (installed and compiled), the Arabic ones first. None on an Intel Mac.
    public var voices: [PhononVoiceInfo] {
        lock.lock()
        defer { lock.unlock() }
        if Date().timeIntervalSince(listedAt) > listLifetime { relistIfChanged() }
        return listed
    }

    /// The Arabic ones: Fasih voices (main voices).
    public var arabicVoices: [PhononVoiceInfo] { voices.filter(\.isArabic) }
    /// The others: secondary voices.
    public var otherVoices: [PhononVoiceInfo] { voices.filter { !$0.isArabic } }

    public func voice(_ id: String) -> PhononVoiceInfo? {
        guard id.hasPrefix(PhononVoiceInfo.prefix) else { return nil }
        return voices.first { $0.id == id }
    }

    /// Looks at the installed voices again now (after an installation or a removal).
    public func refresh() {
        lock.lock()
        relist()
        lock.unlock()
    }

    /// How many times the installed voices were listed (diagnostics and tests).
    public var listings: Int {
        lock.lock()
        defer { lock.unlock() }
        return listCount
    }
    private var listCount = 0

    /// Lock held. 2.23: the store's files are read again only when what is installed changed, not before every
    /// sentence after a pause (as upstream's install state, cached since 2.23).
    private func relistIfChanged() {
        let stamp = store.installStamp()
        if stamp == listedStamp {
            listedAt = Date()
            return
        }
        relist(stamp: stamp)
    }

    /// Lock held.
    private func relist(stamp: [String]? = nil) {
        // the stamp first: a change made while the store is read is seen at the next look
        let before = listedStamp
        listedStamp = stamp ?? store.installStamp()
        listed = PhononModel.isSupported ? store.voices() : []
        listedAt = Date()
        listCount += 1
        // a model whose files were removed, or changed (an update put another in place), is closed
        let models = Set(listed.map(\.model))
        let was = Self.modelMarks(before), now = Self.modelMarks(listedStamp)
        for (role, s) in speakers where !models.contains(s.model) || (before != nil && was[s.model] != now[s.model]) {
            speakers[role] = nil
        }
    }

    /// Each model's part of an install stamp, by key.
    private static func modelMarks(_ stamp: [String]?) -> [String: String] {
        var out: [String: String] = [:]
        for line in stamp ?? [] {
            guard let space = line.firstIndex(of: " ") else { continue }
            out[String(line[..<space])] = String(line[space...])
        }
        return out
    }

    // MARK: - open models

    static func role(_ info: PhononVoiceInfo) -> Role { info.isArabic ? .main : .secondary }

    /// Models that make only silence on the CPU (Gradium's Italian model of December 2026, all its voices, any text),
    /// which speak on the Neural Engine: opened there even where the CPU is the rule (the speech extension). Any other
    /// model found silent is moved there too, once (`silentOnCPU`).
    public static let neuralEngineModels: Set<String> = ["it"]

    /// Where a model runs in a process whose rule is `unit`.
    public static func computeUnit(forModel model: String, rule unit: PhononComputeUnit) -> PhononComputeUnit {
        unit == .cpu && neuralEngineModels.contains(model) ? .neuralEngine : unit
    }

    /// Lock held.
    private func unit(forModel model: String) -> PhononComputeUnit {
        silentOnCPU.contains(model) ? .neuralEngine : Self.computeUnit(forModel: model, rule: computeUnit)
    }

    /// The open model of a voice's role, opened when it is not (the other model of that role closed first). The model
    /// loads outside the lock (up to seconds on the Neural Engine the first time), so the voice list stays answerable.
    func speaker(for info: PhononVoiceInfo) throws -> PhononSpeaker {
        let role = Self.role(info)
        lock.lock()
        let unit = unit(forModel: info.model)
        if let s = speakers[role], s.model == info.model, s.speaker.model.computeUnit == unit {
            lock.unlock()
            return s.speaker
        }
        speakers[role] = nil        // closed before the other loads: one model per role in memory
        if maxOpenModels < 2 { speakers = [:] }
        lock.unlock()
        let s = try PhononSpeaker(folder: store.directory(ofModel: info.model), language: info.language,
                                  computeUnit: unit, compile: false)
        s.shortTextBytes = shortTextBytes
        lock.lock()
        defer { lock.unlock() }
        if let other = speakers[role], other.model == info.model, other.speaker.model.computeUnit == unit {
            return other.speaker    // opened meanwhile by another caller
        }
        if maxOpenModels < 2 { speakers = [:] }
        speakers[role] = (info.model, s)
        return s
    }

    /// Runs `body` with the voice's model; a model that makes only silence on the CPU is opened again on the Neural
    /// Engine and `body` run once more (nothing was heard: `PhononError.silent` is thrown only then). Silent there too,
    /// the error goes to the engine, which has another voice read (upstream's fallback).
    private func withSpeaker<T>(_ info: PhononVoiceInfo, _ body: (PhononSpeaker) throws -> T) throws -> T {
        let s = try speaker(for: info)
        do {
            return try body(s)
        } catch PhononError.silent where s.model.computeUnit == .cpu {
            lock.lock()
            silentOnCPU.insert(info.model)
            lock.unlock()
            Diagnostics.error(.engine, "Phonon model \(info.model) made no sound on the CPU: opened on the Neural Engine")
            return try body(try speaker(for: info))
        }
    }

    /// Keeps open only the models of these voices (those about to speak) and closes the others: the voice changed.
    public func keep(only ids: [String]) {
        let models = Set(ids.compactMap { PhononVoiceInfo.parse($0)?.model })
        lock.lock()
        defer { lock.unlock() }
        for (role, s) in speakers where !models.contains(s.model) { speakers[role] = nil }
    }

    /// Closes every model (memory pressure); the next request opens what it needs again.
    public func close() {
        lock.lock()
        speakers = [:]
        lock.unlock()
    }

    /// The models open now ("ar", "it"), for diagnostics and tests.
    public var openModels: [String] {
        lock.lock()
        defer { lock.unlock() }
        return speakers.values.map(\.model).sorted()
    }

    // MARK: - calibration

    /// A voice's calibration; until it is measured, the neutral one (and in the app, it is measured in the background).
    public func calibration(of info: PhononVoiceInfo) -> PhononCalibration {
        if let c = store.calibrations.calibration(of: info.id) { return c }
        if calibrates { calibrateLater(info) }
        return .neutral
    }

    /// A voice and the file it speaks with: a voice the user replaced is another to measure.
    private func calibrationKey(_ info: PhononVoiceInfo) -> String { info.id + " " + (store.voiceMark(info) ?? "-") }

    /// Saves a voice's calibration, unless the voice was replaced or deleted while it was measured (`mark`: its file then).
    private static func save(_ c: PhononCalibration, for info: PhononVoiceInfo, mark: String?, in store: PhononStore) {
        guard store.voiceMark(info) == mark else { return }
        store.calibrations.save(c, for: info.id) { data, url in FasihPaths.shared.writeUnprotected(data, to: url) }
    }

    private func calibrateLater(_ info: PhononVoiceInfo) {
        let key = calibrationKey(info)
        lock.lock()
        let started = calibrating.insert(key).inserted
        lock.unlock()
        guard started else { return }
        let store = self.store
        DispatchQueue.global(qos: .utility).async { [weak self] in
            do {
                let c = try Self.calibrate(info, store: store)
                Diagnostics.log(.engine, "Phonon voice \(info.id) measured: gain \(c.gainDB) dB, pace \(c.pace), tone \(c.eq)")
                self?.measured(key)
            } catch {
                // not tried again in this process: a voice that cannot be measured keeps the neutral calibration
                Diagnostics.error(.engine, "Phonon voice \(info.id) could not be measured: \(Diagnostics.describe(error))")
            }
        }
    }

    /// A voice measured: measured again when its calibration is removed ("Measure Voices Again", a new export).
    private func measured(_ key: String) {
        lock.lock()
        calibrating.remove(key)
        lock.unlock()
    }

    /// Measures, one after another, the voices of `voices` that have no calibration yet and are not being measured,
    /// each model opened once on the CPU for all its voices (the app, after installing a model or "Measure Voices
    /// Again"), so that no voice is measured as it first speaks, and the speech extension has every calibration.
    /// Stops between two voices once `isCancelled`. Returns how many were measured.
    @discardableResult
    public func calibrate(_ voices: [PhononVoiceInfo], isCancelled: () -> Bool = { false }) -> Int {
        var done = 0
        var models: [String] = []
        for v in voices where !models.contains(v.model) { models.append(v.model) }
        for model in models {
            var speaker: PhononSpeaker?
            for info in voices where info.model == model {
                if isCancelled() { return done }
                guard store.calibrations.calibration(of: info.id) == nil else { continue }
                let key = calibrationKey(info), mark = store.voiceMark(info)
                lock.lock()
                let started = calibrating.insert(key).inserted
                lock.unlock()
                guard started else { continue }
                do {
                    if speaker == nil {
                        speaker = try PhononSpeaker(folder: store.directory(ofModel: model), language: info.language,
                                                    computeUnit: Self.computeUnit(forModel: model, rule: .cpu), compile: false)
                    }
                    let c = try PhononCalibrator.calibrate(speaker: speaker!, voice: info.name, language: info.language,
                                                           gender: info.gender)
                    Self.save(c, for: info, mark: mark, in: store)
                    measured(key)
                    done += 1
                } catch {
                    Diagnostics.error(.engine, "Phonon voice \(info.id) could not be measured: \(Diagnostics.describe(error))")
                    if speaker == nil { break }     // the model does not open: none of its voices can be measured
                }
            }
        }
        return done
    }

    /// Measures a voice and saves its calibration (the app: it writes the App Group), with a model of its own on the CPU,
    /// as upstream measures with a host of its own. Returns what was saved.
    @discardableResult
    public static func calibrate(_ info: PhononVoiceInfo, store: PhononStore) throws -> PhononCalibration {
        let mark = store.voiceMark(info)
        let speaker = try PhononSpeaker(folder: store.directory(ofModel: info.model), language: info.language,
                                        computeUnit: computeUnit(forModel: info.model, rule: .cpu), compile: false)
        let c = try PhononCalibrator.calibrate(speaker: speaker, voice: info.name, language: info.language, gender: info.gender)
        save(c, for: info, mark: mark, in: store)
        return c
    }

    // MARK: - NeuralVoiceProvider

    public func language(of voice: String) -> String? { self.voice(voice)?.language }

    /// Opens the voice's model and sets the voice (its first sentence then starts as fast as the rest).
    public func warm(_ voice: String) {
        do {
            try start(voice)
        } catch {
            Diagnostics.error(.engine, "Phonon voice \(voice) could not start: \(Diagnostics.describe(error))")
        }
    }

    /// Opens the voice's model and sets the voice, its language and its variation (`Host.prepare`: a new voice says a
    /// word first, unheard, which also shows that the model speaks), or throws: not installed or compiled, an Intel Mac,
    /// a model that does not load, or one that makes no sound.
    public func start(_ voice: String) throws {
        guard PhononModel.isSupported else { throw PhononError.unsupported }
        guard let info = self.voice(voice) else { throw PhononError.notInstalled(voice) }
        let temperature = PhononProsody.temperature(variation: reading().variation)
        try withSpeaker(info) { s in
            try s.prepare(voice: info.name, language: info.language, temperature: temperature)
        }
    }

    public func speak(_ text: String, voice: String, rate: Int, pitch: Int, volume: Int, rateBoost: Bool, sampleRate: Int,
                      pieceLimit: Int, ends: Bool = true, ahead: () -> Double = { 0 }, shouldStop: () -> Bool, audio: (UnsafeBufferPointer<Int16>) -> Void) throws {
        guard let info = self.voice(voice) else { throw PhononError.notInstalled(voice) }
        let calibration = self.calibration(of: info)
        // Phonon speaks at 24 kHz, the engine's rate (`SpeechEngine.sampleRate`)
        guard sampleRate == PhononModel.sampleRate else { throw PhononError.parameters }
        let reading = self.reading()
        // 2.23: upstream's timing log ("phonon: sound starts 212 ms into the sentence, ..."), in the detailed diagnostics
        // (whether they are on, read once a text)
        let log: ((String) -> Void)? = logsTiming && Diagnostics.isOn ? { Diagnostics.log(if: true, .engine, $0) } : nil
        let result = try withSpeaker(info) { s in
            try s.speak(text, voice: info.name, language: info.language, rate: rate, pitch: pitch, volume: volume,
                        rateBoost: rateBoost, reading: reading, calibration: calibration, pieceLimit: pieceLimit, ends: ends,
                        ahead: ahead, shouldStop: shouldStop, log: log, audio: audio)
        }
        if !result.failures.isEmpty {
            // the kind of failure only, never the text
            Diagnostics.error(.engine, "Phonon voice \(voice): \(result.failures.count) of \(result.pieces) pieces failed "
                + "(\(result.failures.first ?? "-"))")
            if !skipsFailedPieces { throw PhononError.speak("\(result.failures.count) pieces") }
        }
    }

    public func secondaryVoices() -> [(voice: String, language: String)] {
        otherVoices.map { ($0.id, $0.language) }
    }
}

extension PhononReading {
    /// The Phonon settings of `settings`: the final vowel, the variation and whether to wait before speaking.
    public init(settings: FasihSettings) {
        self.init(finalVowels: settings.phononFinalVowels, variation: settings.phononVariation,
                  waitBeforeSpeaking: settings.phononWaitBeforeSpeaking)
    }
}
