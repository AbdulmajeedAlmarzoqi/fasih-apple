import FasihEngine
import FasihText
import Foundation

/// The engine as one process uses it (the speech extension, or the app for its own speech).
/// It is created on first use and created again when voices or quality settings change;
/// requests are spoken one at a time on a dedicated high-priority queue.
public final class SynthesisHost: @unchecked Sendable {
    public static let shared = SynthesisHost()

    private let queue = DispatchQueue(label: "com.abdulmajeedalmarzoqi.fasih.speech", qos: .userInteractive)
    private let stateLock = NSLock()
    /// Building a pipeline or loading a voice must never delay a stop or the next swipe.
    private let requestLock = NSLock()
    /// The app's list refresh, preload and first utterance can all arrive together.
    /// Serialize only the engine cache, separately from the pipeline and cancellation.
    private let engineLock = NSLock()
    private var engine: SpeechEngine?
    private var generation = ""
    private var pipeline: ArabicPipeline?
    private var current: CancelToken?
    /// What the last preload loaded (the voice and the engine's generation): the extension's
    /// audio units, several at once, each asked for it.
    private var preloaded: String?
    /// A downloaded main voice (neural or Phonon) that could not start in this process, and the voice that read instead
    /// (upstream's missing-voice note): set when it falls back, cleared when it starts again.
    public private(set) var fallback: (voice: String, standIn: String)? {
        get { stateLock.lock(); defer { stateLock.unlock() }; return _fallback }
        set { stateLock.lock(); _fallback = newValue; stateLock.unlock() }
    }
    private var _fallback: (voice: String, standIn: String)?

    private init() {}

    /// The text pipeline (dictionaries, Rawi, Barq), loaded once per process.
    public func textPipeline() -> ArabicPipeline {
        stateLock.lock()
        defer { stateLock.unlock() }
        if let pipeline { return pipeline }
        let p = ArabicPipeline(textResources: FasihPaths.shared.text, models: FasihPaths.shared.models)
        let dict = PronunciationDictionary.shared
        p.setUserDictionary(dict.entries.map { ($0.original, $0.replacement) }, stamp: dict.stamp)
        pipeline = p
        return p
    }

    /// The engine for the current voices and settings (created again if they changed), with
    /// the quality settings the voices are written for (`engineQuality`): a change of Clarity
    /// or Breathiness reaches VoiceOver once the app has written the voices for it.
    public func currentEngine(settings: FasihSettings) -> SpeechEngine? {
        engineLock.lock()
        defer { engineLock.unlock() }
        let library = VoiceLibrary.shared
        let quality = settings.engineQuality
        let gen = library.generation(quality: quality)
        if let engine, gen == generation { return engine }
        let pipeline = textPipeline()
        let paths = library.resourcePaths(quality: quality)
        let started = Date()
        let e = SpeechEngine(dataPath: FasihPaths.shared.engineData.path, resourcePaths: paths, pipeline: pipeline,
                             voiceGains: library.rhVoiceGains, symbolDirectory: FasihPaths.shared.data.appendingPathComponent("symbols"))
        // 2.2: the neural voices, spoken where their ids are chosen; 2.23: the Phonon voices
        e?.neuralVoices = NeuralHost.shared
        e?.phononVoices = PhononHost.shared
        e?.tinyVoices = TinyHost.shared
        e?.voiceFellBack = { [weak self] voice, standIn in self?.fallback = (voice, standIn) }
        e?.voiceStarted = { [weak self] voice in
            if self?.fallback?.voice == voice { self?.fallback = nil }
        }
        Diagnostics.always(.engine, "engine created in \(Int(Date().timeIntervalSince(started) * 1000)) ms with \(e?.voices.count ?? 0) voices, "
            + "footprint \(ProcessMemory.footprintMB) MB")
        // 2.21, 2.22: a neural voice that cannot start, read by another voice
        e?.report = { Diagnostics.error(.speech, $0) }
        engine = e
        generation = gen
        return e
    }

    /// Loads everything the first utterance needs, off the caller's thread: the text
    /// pipeline (Rawi or Barq warmed with a word), the engine, and the voices about to speak.
    public func preload(voice: String? = nil) {
        queue.async {
            let settings = SettingsStore.shared.current
            let key = (voice ?? settings.voice) + "|" + (settings.secondaryVoice ?? "") + "|"
                + VoiceLibrary.shared.generation(quality: settings.engineQuality)
                + "|" + settings.pipelineOptions.diacritizer.rawValue + "|" + (settings.neuralVocoder ?? "")
            if self.preloaded == key { return }
            let pipeline = self.textPipeline()
            Diagnostics.always(.engine, "preload: text pipeline, footprint \(ProcessMemory.footprintMB) MB")
            var options = settings.pipelineOptions
            // 2.23: a Phonon voice that reads with its own diacritics needs no diacritizer
            options.skipDiacritizer = settings.phononOwnDiacritics && (voice ?? settings.voice).hasPrefix(SpeechEngine.phononPrefix)
            if TinyHost.shared.ownDiacritics(voice ?? settings.voice) { options.skipDiacritizer = true }
            pipeline.preload(options: options)
            Diagnostics.always(.engine, "preload: \(settings.pipelineOptions.diacritizer.rawValue) warmed, footprint \(ProcessMemory.footprintMB) MB")
            Self.reportNotices(pipeline)
            guard let engine = self.currentEngine(settings: settings) else { return }
            let primary = voice.map { Self.resolve($0, in: engine) } ?? Self.resolveMain(settings.voice, in: engine)
            let secondary = engine.secondaryVoice(settings.speakOptions(forSystem: true))
            // the voice about to speak and the secondary voice; the app's Arabic voice only when the
            // voice about to speak is one of another language (it reads the Arabic then). Warming it
            // beside an Arabic voice loaded a second voice for nothing: two premium voices (VoiceOver's
            // and the app's) took the extension past its memory limit
            let arabic = engine.isArabicVoice(primary) ? "" : Self.resolveMain(settings.voice, in: engine)
            var names: [String] = []
            for v in [primary, arabic, secondary] where !v.isEmpty && !names.contains(v) { names.append(v) }
            // a neural voice opens only for the voices about to speak (the one used before is closed); a Phonon model too
            NeuralHost.shared.keep(only: names)
            PhononHost.shared.keep(only: names)
            engine.warm(names)
            self.preloaded = key   // only once everything loaded: a preload that failed is tried again
            Diagnostics.always(.engine, "preload: \(names.map { Diagnostics.voice($0) }.joined(separator: ", ")) warmed, "
                + "footprint \(ProcessMemory.footprintMB) MB")
        }
    }

    /// Speaks a request; `sink` receives the audio on the speech queue, then `completion`
    /// runs (also when cancelled). Starting a request cancels the one before it.
    @discardableResult
    public func speak(_ sequence: SpeechSequence, voice: String?, secondaryVoice: String? = nil, forSystem: Bool, sink: SpeechSink,
                      completion: @escaping @Sendable (Bool) -> Void) -> CancelToken {
        let token = (sink as? AudioQueue)?.cancellation ?? CancelToken()
        requestLock.withLock {
            // SSML can finish parsing after this request has already been cancelled.
            // Do not supersede the newer request when the older one arrives late.
            if !token.isCancelled {
                current?.cancel()
                current = token
            }
        }
        let asked = DispatchTime.now().uptimeNanoseconds
        let label = (sink as? AudioQueue).map { "request #\($0.id)" } ?? "app speech"
        queue.async {
            let started = DispatchTime.now().uptimeNanoseconds
            guard !token.isCancelled else { completion(false); return }
            let diagnostics = Diagnostics.isOn
            let settings = SettingsStore.shared.current
            guard let engine = self.currentEngine(settings: settings) else {
                Diagnostics.error(.engine, "\(label): the engine could not be created (\(ProcessMemory.summary))")
                completion(false)
                return
            }
            // the user's dictionary, rebuilt when the app changed it
            let dict = PronunciationDictionary.shared
            self.textPipeline().setUserDictionary(dict.entries.map { ($0.original, $0.replacement) }, stamp: dict.stamp)
            let primary = voice.map { Self.resolve($0, in: engine) } ?? Self.resolveMain(settings.voice, in: engine)
            var options = settings.speakOptions(forSystem: forSystem)
            if let secondaryVoice { options.secondaryVoice = secondaryVoice }
            // Arabic text in an utterance for a voice of another language goes to the user's voice
            options.arabicVoice = Self.resolveMain(settings.voice, in: engine)
            // 2.2: the neural voices this request may speak with stay open; one the voice changed from is closed. 2.23: the
            // Phonon models too, one per role (a secondary voice chosen for a language marked in the text opens when used)
            let speaking = [primary, options.arabicVoice ?? "", engine.secondaryVoice(options)]
            NeuralHost.shared.keep(only: speaking)
            PhononHost.shared.keep(only: speaking)
            let ready = DispatchTime.now().uptimeNanoseconds
            engine.speak(sequence, primary: primary, options: options, sink: sink, cancel: token)
            Self.reportNotices(engine.pipeline)
            if diagnostics {
                let done = DispatchTime.now().uptimeNanoseconds
                Diagnostics.log(if: true, .speech, "\(label): engine \(token.isCancelled ? "cancelled" : "done") with \(Diagnostics.voice(primary)) "
                    + "(Arabic \(Diagnostics.voice(options.arabicVoice)), secondary \(options.secondaryVoice.map { Diagnostics.voice($0) } ?? "automatic")): "
                    + "\((started - asked) / 1_000_000) ms in the queue, \((ready - started) / 1_000_000) ms to get ready, "
                    + "\((done - ready) / 1_000_000) ms to speak; \(ProcessMemory.summary)"
                    // the extension's requests are described when they arrive; the app's own here
                    + (sink is AudioQueue ? "" : "; \(Diagnostics.shape(of: sequence))"))
            }
            completion(!token.isCancelled)
        }
        return token
    }

    /// Under critical memory pressure: lets the engine (its voices and their models) go once the request being
    /// spoken ends, so the system need not end the extension; the next request loads it again, which a premium
    /// voice's mapped unit table makes quick. ("Responding to low-memory warnings": release what can be recreated.)
    public func releaseEngine(reason: String) {
        queue.async {
            self.engineLock.lock()
            let had = self.engine != nil
            self.engine = nil
            self.generation = ""
            self.engineLock.unlock()
            self.preloaded = nil
            NeuralHost.shared.close()
            PhononHost.shared.close()
            TinyHost.shared.close()
            if had { Diagnostics.always(.engine, "engine released (\(reason)): \(ProcessMemory.summary)") }
        }
    }

    /// Stops what is being spoken.
    public func cancel() {
        requestLock.withLock { current?.cancel() }
    }

    /// A voice the engine has: the one asked for (an Arabic voice, or one of another language
    /// the system chose for its language, or a neural or Phonon voice that is installed), else Aseel, Riad, Jamal, else the
    /// first Arabic voice (the add-on's fallback when a voice is not installed).
    static func resolve(_ name: String, in engine: SpeechEngine) -> String {
        if engine.voices.contains(where: { $0.name == name }) || engine.isNeuralVoice(name) { return name }
        let ar = engine.arabicVoices.map(\.name)
        return ["Aseel", "Riad", "Jamal"].first(where: ar.contains) ?? ar.first ?? name
    }

    /// The user's own voice (`FasihSettings.voice`), which reads Arabic: an Arabic voice the engine has, an Arabic neural
    /// voice included, else as `resolve` falls back. 2.21: a voice of another language saved as Fasih's voice (an English
    /// or French voice, an English neural voice) never reads Arabic.
    static func resolveMain(_ name: String, in engine: SpeechEngine) -> String {
        if engine.voices.contains(where: { $0.name == name && $0.isArabic })
            || (engine.isNeuralVoice(name) && engine.isArabicVoice(name))
            || ["fa","ur"].contains(engine.tinyVoices?.language(of: name) ?? "") {
            return name
        }
        let ar = engine.arabicVoices.map(\.name)
        return ["Aseel", "Riad", "Jamal"].first(where: ar.contains) ?? ar.first ?? name
    }

    /// A change of diacritizer the user did not choose (2.22: Rawi not answering, Barq not loading), in the log once.
    static func reportNotices(_ pipeline: ArabicPipeline) {
        while let notice = pipeline.takeNotice() { Diagnostics.error(.speech, notice.logLine) }
    }
}
