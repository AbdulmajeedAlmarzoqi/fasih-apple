import FasihEngine
import FasihNeural
import Foundation

/// Fasih 2.2's neural voices as one process speaks them (the app, or the speech extension): the engine's
/// `NeuralVoiceProvider`, as upstream's `Engine` (neural.py) is the driver's. The installed voices are looked at again
/// every few seconds, so a download or a deletion in the app reaches the speech extension; the vocoder is the one
/// chosen in the settings (Vocos 22 kHz unless 44 kHz is chosen and installed); one model of each language is open at a
/// time (an Arabic voice, and the English one that reads its Latin text), as upstream keeps one in memory.
///
/// A voice's weights are mapped from its prepared files: clean memory, which the system does not count against the
/// speech extension. A voice opens when it first speaks (or when the engine's preload warms it), and closes when the
/// voice changes (`keep(only:)`), when its files are deleted, or when memory runs short (`close()`).
public final class NeuralHost: NeuralVoiceProvider, @unchecked Sendable {
    /// This process's neural voices.
    public static let shared = NeuralHost()

    public let store: NeuralStore
    private let vocoderChoice: () -> String?
    private let sound: () -> NeuralSound
    /// Whether a text goes on after a piece the voice could not read (speech); a conversion's host throws, so the piece is
    /// tried again and told (3.0).
    public let skipsFailedPieces: Bool
    private let lock = NSLock()
    private var listed: [NeuralVoiceInfo] = []
    private var listedVocoders: [NeuralItem] = []
    private var listedAt = Date.distantPast
    /// The open voices, by language ("ar", "en").
    private var speakers: [String: NeuralSpeaker] = [:]

    /// How long the list of installed voices is kept before the store is looked at again (upstream: 3 s).
    static let listLifetime: TimeInterval = 3

    /// `vocoder`: the vocoder chosen (`FasihSettings.neuralVocoder`), asked whenever a voice opens; `sound`: the neural
    /// voices' own settings (`FasihSettings.neuralSound`), asked for every text.
    public init(store: NeuralStore = NeuralStore(folder: FasihPaths.shared.neuralVoices),
                vocoder: @escaping () -> String? = { SettingsStore.shared.current.neuralVocoder },
                sound: @escaping () -> NeuralSound = { SettingsStore.shared.current.neuralSound }, skipsFailedPieces: Bool = true) {
        self.store = store
        self.skipsFailedPieces = skipsFailedPieces
        vocoderChoice = vocoder
        self.sound = sound
    }

    /// Whether this process is the system voice of an iPhone or iPad (its speech extension).
    public static var isSystemVoiceProcess: Bool {
        #if os(iOS)
        return FasihPaths.isExtension
        #else
        return false
        #endif
    }

    // MARK: - voices

    /// The neural voices installed, in the catalogue's order: the Arabic ones (main voices),
    /// then the English ones (secondary voices). None until a model and a vocoder are installed.
    public var voices: [NeuralVoiceInfo] {
        lock.lock()
        defer { lock.unlock() }
        if Date().timeIntervalSince(listedAt) > Self.listLifetime { relist() }
        return listed
    }

    public var arabicVoices: [NeuralVoiceInfo] { voices.filter { $0.language == "ar" } }
    public var englishVoices: [NeuralVoiceInfo] { voices.filter { $0.language != "ar" } }

    public func voice(_ id: String) -> NeuralVoiceInfo? {
        guard id.hasPrefix(NeuralVoiceInfo.prefix) else { return nil }
        return voices.first { $0.id == id }
    }

    /// Whether `id` is an Arabic neural voice that is installed: one Fasih can speak with as its voice.
    public func isArabicVoice(_ id: String) -> Bool { voice(id)?.language == "ar" }

    /// Looks at the installed voices again now (after a download or a deletion).
    public func refresh() {
        lock.lock()
        relist()
        lock.unlock()
    }

    /// Lock held.
    private func relist() {
        listed = store.voices()
        listedVocoders = store.installedItems.filter { $0.kind == .vocoder }.sorted { $0.order < $1.order }
        listedAt = Date()
        // the voices whose files were deleted are closed (their mapped files let go)
        let models = Set(listed.map(\.model.id)), vocoders = Set(listedVocoders.map(\.id))
        for (language, s) in speakers where !models.contains(s.model.id) || !vocoders.contains(s.vocoder.id) {
            speakers[language] = nil
        }
    }

    /// The vocoder the voices speak with: the one chosen if installed, else the first installed (Vocos 22 kHz before
    /// 44 kHz), as `NeuralStore.vocoder(preferring:)`. Lock held.
    private func vocoder() -> NeuralItem? {
        if Date().timeIntervalSince(listedAt) > Self.listLifetime { relist() }
        let wanted = vocoderChoice()
        return listedVocoders.first { $0.id == wanted } ?? listedVocoders.first
    }

    // MARK: - open voices

    /// The open model of a voice's language, with the vocoder chosen: opened when it is not (the other model of that
    /// language closed first: one in memory per language).
    func speaker(for info: NeuralVoiceInfo) throws -> NeuralSpeaker {
        lock.lock()
        defer { lock.unlock() }
        guard let vocoder = vocoder() else { throw NeuralError.noVocoder }
        if let s = speakers[info.language], s.model.id == info.model.id, s.vocoder.id == vocoder.id { return s }
        speakers[info.language] = nil
        let s = try NeuralSpeaker(store: store, model: info.model, vocoder: vocoder)
        speakers[info.language] = s
        return s
    }

    /// Keeps open only the models of these voices (those about to speak) and closes the others: the voice changed.
    public func keep(only ids: [String]) {
        let models = Set(ids.compactMap { NeuralVoiceInfo.parse($0)?.model })
        lock.lock()
        defer { lock.unlock() }
        for (language, s) in speakers where !models.contains(s.model.id) { speakers[language] = nil }
    }

    /// Closes every voice (critical memory pressure); the next request opens what it needs again.
    public func close() {
        lock.lock()
        speakers = [:]
        lock.unlock()
    }

    /// The models open now, with their vocoder ("mixer128+vocos22"), for diagnostics and tests.
    public var openVoices: [String] {
        lock.lock()
        defer { lock.unlock() }
        return speakers.values.map { "\($0.model.id)+\($0.vocoder.id)" }.sorted()
    }

    // MARK: - NeuralVoiceProvider

    public func language(of voice: String) -> String? {
        guard let v = self.voice(voice) else { return nil }
        // the English models were trained on American speech (LJ Speech) and read with eSpeak NG's en-us
        return v.language == "en" ? "en_US" : v.language
    }

    public func warm(_ voice: String) {
        guard let info = self.voice(voice) else { return }
        do {
            try speaker(for: info).voice.warmUp()
        } catch {
            Diagnostics.error(.engine, "neural voice \(voice) could not start: \(Diagnostics.describe(error))")
        }
    }

    /// Opens the voice (its model and vocoder, and an English model's text reader), or throws.
    public func start(_ voice: String) throws {
        guard let info = self.voice(voice) else { throw NeuralError.notInstalled(voice) }
        try speaker(for: info).checkReady()
    }

    public func speak(_ text: String, voice: String, rate: Int, pitch: Int, volume: Int, rateBoost: Bool, sampleRate: Int,
                      pieceLimit: Int, ends: Bool = true, ahead: () -> Double = { 0 }, shouldStop: () -> Bool, audio: (UnsafeBufferPointer<Int16>) -> Void) throws {
        guard let info = self.voice(voice) else { throw NeuralError.notInstalled(voice) }
        let s = try speaker(for: info)
        let result = try s.speak(text, speaker: info.speaker, rate: rate, pitch: pitch, volume: volume, rateBoost: rateBoost,
                                 outputRate: sampleRate, sound: sound(), pieceLimit: pieceLimit, shouldStop: shouldStop, audio: audio)
        if !result.failures.isEmpty {
            // the kind of failure only (a case's values may hold the symbols being read)
            let kind = result.failures.first.map { String($0.prefix { $0 != "(" && $0 != ":" }) } ?? "-"
            Diagnostics.error(.engine, "neural voice \(voice): \(result.failures.count) of \(result.pieces) pieces failed (\(kind))")
            if !skipsFailedPieces { throw NeuralError.model("\(result.failures.count) pieces failed") }
        }
    }
}
