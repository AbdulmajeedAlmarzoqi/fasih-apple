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
    /// Whether only the items that can be the system voice on this device speak here: in the speech extension on
    /// iPhone and iPad, FastPitch and English Large are left out (`NeuralItem.placement`).
    public let systemVoiceOnly: Bool
    private let vocoderChoice: () -> String?
    private let lock = NSLock()
    private var listed: [NeuralVoiceInfo] = []
    private var listedVocoders: [NeuralItem] = []
    private var listedAt = Date.distantPast
    /// The open voices, by language ("ar", "en").
    private var speakers: [String: NeuralSpeaker] = [:]

    /// How long the list of installed voices is kept before the store is looked at again (upstream: 3 s).
    static let listLifetime: TimeInterval = 3

    /// `vocoder`: the vocoder chosen (`FasihSettings.neuralVocoder`), asked whenever a voice opens.
    public init(store: NeuralStore = NeuralStore(folder: FasihPaths.shared.neuralVoices),
                systemVoiceOnly: Bool = NeuralHost.isSystemVoiceProcess,
                vocoder: @escaping () -> String? = { SettingsStore.shared.current.neuralVocoder }) {
        self.store = store
        self.systemVoiceOnly = systemVoiceOnly
        vocoderChoice = vocoder
    }

    /// Whether this process is the system voice of an iPhone or iPad (its speech extension).
    public static var isSystemVoiceProcess: Bool {
        #if os(iOS)
        return FasihPaths.isExtension
        #else
        return false
        #endif
    }

    /// Whether an item's voices can be the system voice on this device: every one on Mac; on iPhone and iPad, not
    /// FastPitch and English Large, too slow to start on older devices for VoiceOver (they speak in the app).
    public static func isSystemVoice(_ item: NeuralItem) -> Bool {
        #if os(iOS)
        return item.placement == .everywhere
        #else
        return true
        #endif
    }

    /// Whether an item's voices speak in this process: in the speech extension on iPhone and iPad, only those that can
    /// speak anywhere.
    public func canSpeak(_ item: NeuralItem) -> Bool { !systemVoiceOnly || item.placement == .everywhere }

    // MARK: - voices

    /// The neural voices installed that speak in this process, in the catalogue's order: the Arabic ones (main voices),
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
        listed = store.voices().filter { canSpeak($0.model) }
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
                      pieceLimit: Int, shouldStop: () -> Bool, audio: (UnsafeBufferPointer<Int16>) -> Void) throws {
        guard let info = self.voice(voice) else { throw NeuralError.notInstalled(voice) }
        let s = try speaker(for: info)
        let result = try s.speak(text, speaker: info.speaker, rate: rate, pitch: pitch, volume: volume, rateBoost: rateBoost,
                                 outputRate: sampleRate, pieceLimit: pieceLimit, shouldStop: shouldStop, audio: audio)
        if !result.failures.isEmpty {
            // the kind of failure only (a case's values may hold the symbols being read)
            let kind = result.failures.first.map { String($0.prefix { $0 != "(" && $0 != ":" }) } ?? "-"
            Diagnostics.error(.engine, "neural voice \(voice): \(result.failures.count) of \(result.pieces) pieces failed (\(kind))")
        }
    }
}
