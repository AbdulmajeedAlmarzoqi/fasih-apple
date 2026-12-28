import CRHVoice
import FasihText
import FasihTextSupport
import Foundation
import NaturalLanguage

/// Where the engine's audio goes. Samples are 16-bit mono at `sampleRate`.
public protocol SpeechSink: AnyObject {
    /// Speech, already through the add-on's output stage.
    func write(_ samples: [Int16])
    /// A bookmark (SSML mark) reached at this point of the audio.
    func mark(_ name: String)
    /// A word the engine is about to speak (as it was given to it: diacritized, numbers in
    /// words), and the frame of the sink's audio its sound starts at.
    func word(_ text: String, atFrame frame: Int)
}

public extension SpeechSink {
    func word(_ text: String, atFrame frame: Int) {}
}

/// A flag the engine polls between steps and in the audio callback.
public final class CancelToken: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    public init() {}
    public var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    public func cancel() { lock.lock(); cancelled = true; lock.unlock() }
}

/// A voice the engine has, as RHVoice lists it.
public struct EngineVoice: Hashable, Sendable {
    public let name: String
    /// "ar", "en_US", "fr_FR"... (RHVoice's language and country).
    public let language: String
    public let isFemale: Bool
    public var isArabic: Bool { language.lowercased().hasPrefix("ar") }
}

/// What the user chose in Fasih's settings that the engine needs for one utterance.
public struct SpeakOptions: Sendable {
    /// The secondary voice for non-Arabic text: nil is "Automatic".
    public var secondaryVoice: String?
    /// 50 is the main voice's speed, 0 half of it, 100 twice it.
    public var secondaryRate = 50
    /// File conversion preserves 5 ms before the first sound. Interactive speech needs only 2 ms.
    public var forAudioFile = false
    /// The voice for Arabic text in an utterance spoken by a voice of another language (Bdl chosen
    /// in VoiceOver's rotor for English): the user's Arabic voice. Nil: the first Arabic voice.
    public var arabicVoice: String?
    /// The app's language, for the automatic secondary voice (NVDA's own language in the add-on).
    public var interfaceLanguage: String = Locale.preferredLanguages.first ?? "en"
    public var pipeline = ArabicPipeline.Options()
    /// "Start speaking without leading silence".
    public var trimLeadingSilence = true
    /// Base prosody, as RHVoice synth params (see `SynthParams`).
    public var params = SynthParams()
    /// The longest piece of a sentence given to a voice at once, in characters (Fasih 2.23's `piece_limit`): a longer
    /// sentence is cut at a sentence end, a comma or a space (`Segmentation.sentences`; a neural voice's own pieces too).
    /// 0: every sentence whole, however long.
    public var pieceLimit = Segmentation.defaultPieceLimit
    /// Fasih 2.23: a Phonon voice as the Arabic voice reads with its own diacritics (`skip_diacritizer`): the text
    /// pipeline leaves Fasih's diacritizer out for it.
    public var phononOwnDiacritics = false
    public init() {}
}

/// RHVoice's synth params. The add-on sets the absolute values from NVDA's sliders
/// (value / 50 - 1) and relative rate 2.5 for "rate boost"; for the system's requests the
/// rate, pitch and volume come as factors of normal and go in the relative values, with the
/// rate unclipped so VoiceOver's fast rates work.
public struct SynthParams: Equatable, Sendable {
    public var absoluteRate = 0.0, absolutePitch = 0.0, absoluteVolume = 0.0
    public var relativeRate = 1.0, relativePitch = 1.0, relativeVolume = 1.0
    public var dontClipRate = false
    /// A volume below the voice's own (0...1), applied to the finished audio as Apple's voices
    /// apply theirs (`OutputVolume`): the app's Volume slider below its middle.
    public var outputVolume = 1.0
    /// Whether rate boost is in `relativeRate` (`rateBoostFactor`): a neural voice has a rate boost of its own
    /// (`NeuralProsodyRequest`). RHVoice is given the relative rate alone.
    public var rateBoost = false
    public init() {}

    /// NVDA's sliders (0...100, 50 = the voice's default) and rate boost. Below 50 the volume is
    /// turned down on Apple's scale, to silence at 0 (RHVoice's own volume stops at a quarter);
    /// above it RHVoice makes the voice louder, as in NVDA.
    public static func nvda(rate: Int, pitch: Int, volume: Int, rateBoost: Bool) -> SynthParams {
        var p = SynthParams()
        p.absoluteRate = Double(rate) / 50 - 1
        p.absolutePitch = Double(pitch) / 50 - 1
        if volume < 50 {
            p.outputVolume = Double(max(volume, 0)) / 50
        } else {
            p.absoluteVolume = Double(volume) / 50 - 1
        }
        if rateBoost {
            p.relativeRate = rateBoostFactor
            p.dontClipRate = true
            p.rateBoost = true
        }
        return p
    }

    /// For the system's requests (VoiceOver, Spoken Content, other apps): their own rate,
    /// pitch and volume come with each request; rate boost multiplies that rate, as the
    /// add-on's rate boost multiplies NVDA's.
    public static func system(rateBoost: Bool) -> SynthParams {
        var p = SynthParams()
        if rateBoost {
            p.relativeRate = rateBoostFactor
            p.dontClipRate = true
            p.rateBoost = true
        }
        return p
    }

    /// The add-on's rate boost: every rate times 2.5.
    public static let rateBoostFactor = 2.5

    /// Upstream's set_rate + scale_rate: adjust the slider, then carry the excess as an
    /// unclipped multiplier. This also preserves VoiceOver's own rate and Rate Boost.
    func secondary(at setting: Int) -> Self {
        var p = self
        let rate = absoluteRate + Double(min(100, max(0, setting)) - 50) / 50
        p.absoluteRate = min(1, max(-1, rate))
        if rate != p.absoluteRate {
            p.relativeRate *= exp2(rate - p.absoluteRate)
            p.dontClipRate = true
        }
        return p
    }
}

/// Fasih's speech engine: the add-on's synth driver (`patch_driver.py` over RHVoice's NVDA
/// driver) without NVDA. It owns one RHVoice engine and speaks one utterance at a time.
public final class SpeechEngine: @unchecked Sendable {
    public let sampleRate = 24000
    private var engine: RHVoice_tts_engine?
    private let lock = NSLock()        // one utterance at a time
    public let pipeline: ArabicPipeline
    public private(set) var voices: [EngineVoice] = []
    private var languages: [String: String] = [:]   // voice name -> language
    private var resourcePaths: [String]
    /// Per-voice linear gains before the limiter for installed RHVoice catalogue voices only.
    private let voiceGains: [String: Double]
    private let symbolNames: SymbolNames
    private var lastUsed: [String: ContinuousClock.Instant] = [:]
    private var voicesToKeep = Set<String>()
    private var releasePending = false

    /// Fasih 2.2's neural voices (FasihKit's `NeuralHost`), when it has any: a voice whose id starts with "neural:" and
    /// that it has is spoken by it (`speakNeural`). Every other voice is spoken as before, whether it is set or not.
    public var neuralVoices: NeuralVoiceProvider? {
        get { neuralLock.lock(); defer { neuralLock.unlock() }; return neural }
        set { neuralLock.lock(); neural = newValue; neuralLock.unlock() }
    }
    private var neural: NeuralVoiceProvider?
    private let neuralLock = NSLock()
    /// Fasih 2.23's Phonon voices (FasihKit's `PhononHost`), when it has any: a voice whose id starts with "phonon:" and
    /// that it has is spoken by it, as a neural voice is (upstream treats every downloaded voice alike: `_EXT_PREFIXES`).
    /// An Arabic one is a main voice; any other a secondary voice, which reads Latin text when chosen as the secondary
    /// voice, and a passage marked as a language no voice of Fasih's reads.
    public var phononVoices: NeuralVoiceProvider? {
        get { neuralLock.lock(); defer { neuralLock.unlock() }; return phonon }
        set { neuralLock.lock(); phonon = newValue; neuralLock.unlock() }
    }
    private var phonon: NeuralVoiceProvider?
    private var tiny: TinyVoiceProvider?
    public var tinyVoices: TinyVoiceProvider? {
        get { neuralLock.withLock { tiny } }
        set { neuralLock.withLock { tiny = newValue } }
    }
    /// When each neural voice last could not start (2.21: it is not tried again for a minute), and the voices whose
    /// failure has been reported since they last worked. The engine's lock is held.
    private var neuralFailedAt: [String: Date] = [:]
    private var neuralFailureReported: Set<String> = []
    /// Problems for the log, never with user text in them (FasihKit's host writes them to its diagnostics).
    public var report: ((String) -> Void)?
    /// A downloaded main voice (neural or Phonon) that could not start was read by another (`standIn`), and a downloaded
    /// voice that started again: upstream's missing-voice note (`_note_missing_voice`, cleared by `_clear_missing_note`), for the app to
    /// show. Called on the engine's thread, the engine's lock held: keep it short.
    public var voiceFellBack: ((_ voice: String, _ standIn: String) -> Void)?
    /// A text of the utterance could not be said and was left out, marked by a short tone (3.0: a conversion tries it
    /// again and tells what it left out). Called on the engine's thread, the engine's lock held: keep it short.
    public var textRefused: (() -> Void)?
    public var voiceStarted: ((_ voice: String) -> Void)?
    /// `_prepare_lock` (2.21): one sentence is prepared at a time, also when one of a stopped utterance is still
    /// finishing ahead.
    private let prepareLock = NSLock()
    /// The ids of the neural voices: upstream's "neural:<model>:<speaker>".
    public static let neuralPrefix = "neural:"
    /// The ids of the Phonon voices (2.23): upstream's "phonon:<model>:<voice>".
    public static let phononPrefix = "phonon:"

    /// `dataPath`: a writable folder RHVoice may use (it reads `RHVoice.conf` there, if any);
    /// `resourcePaths`: one folder per language and per voice.
    public init?(dataPath: String, resourcePaths: [String], pipeline: ArabicPipeline,
                 voiceGains: [String: Double] = [:], symbolDirectory: URL? = nil) {
        self.pipeline = pipeline
        self.resourcePaths = resourcePaths
        self.voiceGains = voiceGains
        self.symbolNames = SymbolNames(directory: symbolDirectory)
        guard let e = Self.makeEngine(dataPath: dataPath, resourcePaths: resourcePaths) else { return nil }
        engine = e
        loadVoices()
    }

    deinit {
        if let engine { RHVoice_delete_tts_engine(engine) }
    }

    private static func makeEngine(dataPath: String, resourcePaths: [String]) -> RHVoice_tts_engine? {
        var cPaths: [UnsafeMutablePointer<CChar>?] = resourcePaths.map { strdup($0) } + [nil]
        defer { cPaths.forEach { free($0) } }
        let data = strdup(dataPath), config = strdup(dataPath)
        defer { free(data); free(config) }
        return cPaths.withUnsafeMutableBufferPointer { buf -> RHVoice_tts_engine? in
            buf.baseAddress!.withMemoryRebound(to: UnsafePointer<CChar>?.self, capacity: buf.count) { paths in
                var params = RHVoice_init_params()
                params.data_path = UnsafePointer(data)
                params.config_path = UnsafePointer(config)
                params.resource_paths = paths
                params.callbacks.set_sample_rate = { rate, user in
                    guard let user else { return 1 }
                    Unmanaged<MessageContext>.fromOpaque(user).takeUnretainedValue().sampleRate = Int(rate)
                    return 1
                }
                params.callbacks.play_speech = { samples, count, user in
                    guard let user, let samples else { return 1 }
                    let ctx = Unmanaged<MessageContext>.fromOpaque(user).takeUnretainedValue()
                    return ctx.play(UnsafeBufferPointer(start: samples, count: Int(count))) ? 1 : 0
                }
                params.callbacks.process_mark = { name, user in
                    guard let user, let name else { return 1 }
                    let ctx = Unmanaged<MessageContext>.fromOpaque(user).takeUnretainedValue()
                    return ctx.mark(String(cString: name)) ? 1 : 0
                }
                params.callbacks.word_starts = { position, length, user in
                    guard let user else { return 1 }
                    let ctx = Unmanaged<MessageContext>.fromOpaque(user).takeUnretainedValue()
                    return ctx.word(at: Int(position), length: Int(length)) ? 1 : 0
                }
                params.callbacks.done = { user in
                    guard let user else { return }
                    Unmanaged<MessageContext>.fromOpaque(user).takeUnretainedValue().done()
                }
                return RHVoice_new_tts_engine(&params)
            }
        }
    }

    private func loadVoices() {
        guard let engine else { return }
        let n = Int(RHVoice_get_number_of_voices(engine))
        guard let list = RHVoice_get_voices(engine) else { return }
        var out: [EngineVoice] = []
        for i in 0..<n {
            let v = list[i]
            let name = v.name.map { String(cString: $0) } ?? ""
            var lang = v.language.map { String(cString: $0) } ?? ""
            if let c = v.country.map({ String(cString: $0) }), !c.isEmpty { lang += "_" + c }
            out.append(EngineVoice(name: name, language: lang, isFemale: v.gender == RHVoice_voice_gender_female))
            languages[name] = lang
        }
        voices = out
    }

    public var arabicVoices: [EngineVoice] { voices.filter(\.isArabic) }

    /// The language RHVoice lists a voice with ("ar", "en_US", "ar_EN" for a bilingual voice).
    public func language(of voice: String) -> String? { languages[voice] }

    /// What speaks a downloaded voice that runs outside RHVoice (upstream's `_ext`): the neural voices' provider for an id
    /// starting with "neural:", the Phonon voices' for one starting with "phonon:"; nil for any other voice.
    func externalProvider(_ voice: String) -> NeuralVoiceProvider? {
        if voice.hasPrefix(Self.neuralPrefix) { return neuralVoices }
        if voice.hasPrefix(Self.phononPrefix) { return phononVoices }
        if voice.hasPrefix("tinyvoca:") { return tinyVoices }
        return nil
    }

    /// The language of a downloaded voice that is installed, a neural voice ("ar", "en_US") or a Phonon voice ("ar",
    /// "it"...); nil for any other voice.
    func neuralLanguage(_ voice: String) -> String? {
        externalProvider(voice)?.language(of: voice)
    }

    /// Whether `voice` is a downloaded voice that runs outside RHVoice and is installed: a neural voice (2.2) or a Phonon
    /// voice (2.23).
    public func isNeuralVoice(_ voice: String) -> Bool { neuralLanguage(voice) != nil }

    /// Whether `voice` is a Phonon voice that is installed (2.23).
    public func isPhononVoice(_ voice: String) -> Bool { voice.hasPrefix(Self.phononPrefix) && neuralLanguage(voice) != nil }

    /// A voice's language: RHVoice's, or a neural voice's.
    func voiceLanguage(_ voice: String) -> String? { languages[voice] ?? neuralLanguage(voice) }

    /// Tests only: lists a voice with another language (routing for a bilingual voice without
    /// one installed). Not while the engine speaks.
    func setLanguage(_ language: String?, of voice: String) {
        lock.lock()
        languages[voice] = language
        lock.unlock()
    }

    // MARK: - voices for non-Arabic text (driver: _secondary_profile, _voice_for_language)

    /// `_secondary_profile`: the chosen secondary voice, or automatically a voice in the
    /// interface language, then an English voice (the bundled Bdl first), then the first
    /// non-Arabic voice. "" when there is none at all.
    /// `neural`: false for Fasih's own voice in place of an English neural voice that cannot start (2.21).
    public func secondaryVoice(_ options: SpeakOptions, neural: Bool = true) -> String {
        if let sv = options.secondaryVoice, let v = voices.first(where: { $0.name == sv }), !v.isArabic { return sv }
        // 2.2: an English neural voice chosen as the secondary voice
        if neural, let sv = options.secondaryVoice, let l = neuralLanguage(sv), Self.languageCode(l) != "ar" { return sv }
        var others = voices.filter { !$0.isArabic }.map(\.name)
        others = others.filter { $0 == "Bdl" } + others.filter { $0 != "Bdl" }
        let ui = String(options.interfaceLanguage.lowercased().prefix(2))
        for want in [ui, "en"] where !want.isEmpty && want != "ar" {
            if let p = others.first(where: { (languages[$0] ?? "").lowercased().hasPrefix(want) }) { return p }
        }
        return others.first ?? ""
    }

    /// `_voice_for_language`: an installed non-Arabic voice of this language, else nil;
    /// `preferring` first when it is one (the voice an utterance is spoken by), then the secondary voice. 2.2: a
    /// region is matched first (en-GB finds a British voice before an American one), then the language alone.
    func voiceForLanguage(_ lang: String?, options: SpeakOptions, preferring: String? = nil) -> String? {
        let full = (lang ?? "").lowercased().replacingOccurrences(of: "-", with: "_")
        let code = Self.languageCode(lang)
        if code.isEmpty || code == "ar" { return nil }
        // An English voice selected in the VoiceOver rotor must keep speaking
        // English even when the app has another English secondary voice.
        if let preferring, Self.languageCode(voiceLanguage(preferring)) == code { return preferring }
        var others: [String] = []
        let sec = secondaryVoice(options)
        // 2.2: the neural voice chosen as the secondary voice, for its language, before any other
        if let l = neuralLanguage(sec), Self.languageCode(l) == code { return sec }
        for v in [preferring, sec].compactMap({ $0 }) + voices.filter({ !$0.isArabic }).map(\.name)
        where !v.isEmpty && !others.contains(v) && !isArabicVoice(v) {
            others.append(v)
        }
        if full.contains("_"), let p = others.first(where: { (voiceLanguage($0) ?? "").lowercased() == full }) {
            return p
        }
        if let p = others.first(where: { Self.languageCode(voiceLanguage($0)) == code }) { return p }
        // 2.23: no installed voice of that language: a downloaded one (a Phonon voice of Japanese, Italian...) reads it
        for provider in [neuralVoices, phononVoices, tinyVoices].compactMap({ $0 }) {
            if let v = provider.secondaryVoices().first(where: { Self.languageCode($0.language) == code }) {
                return v.voice
            }
        }
        return nil
    }

    /// `_fallback_arabic_voice` (2.22): the installed Arabic voice that reads when the main voice, a neural voice, cannot
    /// start: Aseel first. "" when there is none.
    func fallbackArabicVoice() -> String {
        let ar = arabicVoices.map(\.name)
        return ar.contains("Aseel") ? "Aseel" : ar.first ?? ""
    }

    /// Whether a neural voice can speak now (upstream's `_neural_say` starting its host first): one that could not start
    /// a moment ago is not tried again for a minute, and a failure is reported at most every ten minutes. The engine's
    /// lock is held.
    func neuralVoiceStarts(_ voice: String, _ provider: NeuralVoiceProvider) -> Bool {
        let now = Date()
        if let failed = neuralFailedAt[voice], now.timeIntervalSince(failed) < 60 { return false }
        do {
            try provider.start(voice)
        } catch {
            if neuralFailedAt[voice].map({ now.timeIntervalSince($0) > 600 }) ?? true {
                report?("\(Self.kind(of: voice)) \(voice) could not start: \(error)")
            }
            neuralFailedAt[voice] = now
            return false
        }
        neuralFailedAt[voice] = nil
        if neuralFailureReported.remove(voice) != nil {   // it works again: a later failure is reported again
            voiceStarted?(voice)
        }
        return true
    }

    /// What a downloaded voice is called in the log.
    static func kind(of voice: String) -> String { voice.hasPrefix("tinyvoca:") ? "Tiny-voca voice" : voice.hasPrefix(phononPrefix) ? "Phonon voice" : "neural voice" }

    /// "en" for "en-US", "en_GB" or "EN"; "" for nil.
    static func languageCode(_ lang: String?) -> String {
        (lang ?? "").lowercased().replacingOccurrences(of: "-", with: "_").split(separator: "_").first.map(String.init) ?? ""
    }

    /// Whether a voice reads Arabic (an Arabic or a bilingual voice). A voice the engine does not
    /// have is taken as Arabic, the add-on's primary voices being Arabic.
    public func isArabicVoice(_ voice: String) -> Bool {
        guard let l = languages[voice] ?? neuralLanguage(voice) else { return true }
        return l.lowercased().hasPrefix("ar")
    }

    static func isArabicLetter(_ c: Unicode.Scalar) -> Bool {
        c.properties.isAlphabetic && ((0x0600...0x06FF).contains(c.value) || (0x0750...0x077F).contains(c.value)
            || (0x08A0...0x08FF).contains(c.value) || (0xFB50...0xFDFF).contains(c.value) || (0xFE70...0xFEFF).contains(c.value))
    }

    func isFrench(_ voice: String) -> Bool { (languages[voice] ?? "").lowercased().hasPrefix("fr") }

    /// The installed voice for the language of a run of Latin text that is not marked with
    /// a language, recognized on the device (NaturalLanguage) among the languages of the
    /// installed voices: a French sentence goes to Elise, an English one to the English
    /// voice, whatever the secondary voice is. Nil when the run is too short to tell, the
    /// recognition is not confident, or there is only one language to choose from.
    func recognizedVoice(_ text: String, options: SpeakOptions) -> String? {
        let candidates = Set(voices.filter { !$0.isArabic }.map { String($0.language.lowercased().prefix(2)) })
        guard candidates.count > 1 else { return nil }
        guard text.unicodeScalars.filter({ $0.properties.isAlphabetic }).count >= 12 else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = candidates.map { NLLanguage(rawValue: $0) }
        recognizer.processString(text)
        guard let (language, confidence) = recognizer.languageHypotheses(withMaximum: 1).first, confidence >= 0.8
        else { return nil }
        return voiceForLanguage(language.rawValue, options: options)
    }

    // MARK: - speaking (driver: speak / job)

    /// Speaks one utterance with `primary` and returns when it is done or cancelled. Each
    /// finished segment (one voice) is spoken at once, while the next one is still being
    /// prepared, and a cancel is noticed between every step.
    ///
    /// `primary` is an Arabic voice, as in the add-on, or a voice of another language (Bdl, Elise,
    /// a catalogue voice) that the system chose for its language: that voice then reads all the
    /// Latin text, numbers and symbols included, as text marked with its language is read, and
    /// Arabic text goes to the user's Arabic voice (`SpeakOptions.arabicVoice`).
    public func speak(_ sequence: SpeechSequence, primary: String, options: SpeakOptions,
                      sink: SpeechSink, cancel: CancelToken) {
        lock.lock()
        defer { lock.unlock() }
        guard engine != nil else { return }
        let player = Player(sampleRate: sampleRate, sink: sink, cancel: cancel)
        player.refused = textRefused
        player.output.trimEnabled = options.trimLeadingSilence
        player.output.trimKeep = options.forAudioFile ? 120 : 48
        player.output.beginUtterance()   // 1.3: no dead air before the first sound
        let secondary = secondaryVoice(options)
        defer { keepVoices([primary, secondary]) }
        var params = options.params
        params.relativeRate *= sequence.rate
        params.relativePitch *= sequence.pitch
        // The volume the system asks for (VoiceOver's, an app's utterance volume) is applied to the
        // finished audio, on Apple's scale (`OutputVolume`); RHVoice keeps its own level, so the
        // silence gate and the limiter work on the voice as it is. Louder than the voice's own
        // still goes through RHVoice and the limiter.
        let requested = sequence.volume * params.outputVolume
        func applyVolume(_ factor: Double) {
            let level = requested * factor
            params.relativeVolume = options.params.relativeVolume * max(1, level)
            player.gain = OutputVolume.gain(forVolume: min(level, 1))
        }
        applyVolume(1)
        if sequence.rate > 1 { params.dontClipRate = true }

        // The last pitch/rate/char-mode commands, re-sent when the voice changes.
        // Volume is applied to each span by the player, including on voice changes.
        var state: [(String, SpeechItem)] = []
        func setState(_ key: String, _ item: SpeechItem) {
            if let i = state.firstIndex(where: { $0.0 == key }) { state[i].1 = item } else { state.append((key, item)) }
        }
        var curVoice: String?
        var curItems: [SpeechItem] = []
        var charMode = false
        // the voice for Arabic text: the primary voice, unless it is a voice of another language
        let primaryIsArabic = isArabicVoice(primary)
        let arabicVoice: String = {
            if primaryIsArabic { return primary }
            if let v = options.arabicVoice,
               voices.contains(where: { $0.name == v && $0.isArabic }) || Self.languageCode(neuralLanguage(v)) == "ar" {
                return v
            }
            return arabicVoices.first?.name ?? primary
        }()
        // the voice for Latin text when no language says otherwise: the secondary voice, or the
        // primary voice itself when it is a voice of another language
        let defaultLatin = primaryIsArabic ? secondary : primary
        var latin = defaultLatin
        // Text marked with a language Fasih has a voice for (what is typed on an English
        // keyboard, a page in French) is read in that language, its numbers too; otherwise
        // the script decides, and the language of a long Latin run is recognized. An utterance
        // for a voice of another language is in that language throughout.
        var foreign = !primaryIsArabic
        /// The voice an explicit language picked, if any (2.2: it wins over a bilingual voice's own English).
        var explicit: String?
        /// The voice for Latin text from a language the system marked (xml:lang).
        func setLanguage(_ l: String?) {
            explicit = voiceForLanguage(l, options: options, preferring: primaryIsArabic ? nil : primary)
            if let v = explicit {
                latin = v
                foreign = true
            } else {
                // an explicit language without a voice of its own, and Arabic: the script decides,
                // and a voice of another language keeps reading the Latin text in its language
                latin = defaultLatin
                foreign = !primaryIsArabic && Self.languageCode(l) != "ar"
            }
        }
        if let l = sequence.language { setLanguage(l) }
        // 2.1: a bilingual voice (language ArabicEnglish, listed as ar_EN) reads English itself, in the same breath
        let tiny = primary.hasPrefix("tinyvoca:") ? tinyVoices : nil
        let ownScript = tiny != nil && ["ur", "fa"].contains(Self.languageCode(neuralLanguage(primary)))
        func ownLanguageVoice() -> String? {
            if let explicit, explicit.hasPrefix("tinyvoca:"), ["ur", "fa"].contains(Self.languageCode(neuralLanguage(explicit))) {
                return explicit
            }
            return ownScript ? primary : nil
        }
        let tinyBilingual = tiny?.bilingual(primary) == true
        let bilingual = isBilingual(primary) || tinyBilingual
        func fit(_ input: String, _ given: String) -> String {
            tiny?.fit(input, given: given, voice: primary, pausal: options.pipeline.pausalEnding && !options.pipeline.fullCase) ?? given
        }
        // 2.1: Khaled holds the l of a lone أَلِف so long that it is heard as «اللف» (`lone_alif_tanween`)
        // 3.1: the premium engine handles a lone alif itself.
        let loneAlifTanween = arabicVoice.lowercased().hasPrefix("khaled") && !arabicVoice.lowercased().contains("premium")
        // 2.23: a Phonon voice reading the Arabic text is given its words as written (`standard_spelling`), and with the
        // setting, only the harakat the writer put (`skip_diacritizer`)
        let phononArabic = arabicVoice.hasPrefix(Self.phononPrefix)
        func pipelineOptions() -> ArabicPipeline.Options {
            var o = options.pipeline
            o.standardSpelling = phononArabic
            o.skipDiacritizer = (phononArabic && options.phononOwnDiacritics) || tiny?.ownDiacritics(primary) == true
            o.loneAlifTanween = loneAlifTanween
            // a long Arabic stretch without punctuation gets a forced breath only with a bilingual voice, whose
            // phrasing was learned on less Arabic and rushed the end of such a stretch (`long_run_breaks`)
            o.longRunBreaks = bilingual
            if foreign { o.mixedPriority = .secondary }   // numbers and symbols in that language
            return o
        }

        func hasText(_ items: [SpeechItem]) -> Bool {
            items.contains { if case .text(let t) = $0 { return !t.pyStrip.isEmpty } else { return false } }
        }
        /// `ends` (3.0): what is said, or a sentence of it, ends with these items (a Phonon voice then says the last
        /// word as a sentence's last).
        func say(_ voice: String, _ items: [SpeechItem], final: Bool, ends: Bool) {
            if cancel.isCancelled { return }
            let voiceParams = voice == primary ? params : params.secondary(at: options.secondaryRate)
            if let language = neuralLanguage(voice), let neural = externalProvider(voice) {
                // 2.2: a neural voice's segment (`_neural_say`); 2.23: a Phonon voice's too
                if neuralVoiceStarts(voice, neural) {
                    speakNeural(voice: voice, items: items, provider: neural, params: params,
                                secondaryRate: voice == primary ? 50 : options.secondaryRate, pieceLimit: options.pieceLimit,
                                ends: ends, player: player)
                    return
                }
                // 2.21: an English neural voice that cannot start (its text reader or model missing or damaged): its text
                // is read by Fasih's own voice for it, rather than left out, with that voice's front end. 2.22: the main
                // voice, a neural voice, cannot start: an installed Arabic voice reads instead of silence (Aseel first)
                let english = Self.languageCode(language) != "ar"
                let standIn = english ? secondaryVoice(options, neural: false) : fallbackArabicVoice()
                guard !standIn.isEmpty, neuralLanguage(standIn) == nil else {
                    player.refusalCue()
                    for case .mark(let name) in items { _ = player.reachMark(name) }
                    return
                }
                if !neuralFailureReported.contains(voice) {
                    neuralFailureReported.insert(voice)
                    report?("\(Self.kind(of: voice)) \(voice) could not start: \(standIn) reads instead")
                    if !english { voiceFellBack?(voice, standIn) }    // the main voice (`_fallback_notice`)
                }
                var items = items
                if english && (languages[standIn] ?? "").lowercased().hasPrefix("en") {
                    let lang = (languages[standIn] ?? "").lowercased()
                    let homographs = lang.contains("gb") ? nil : pipeline.englishHomographs
                    // (a letter spelled for the neural voice is its English name, a word: read as words)
                    items = items.compactMap { item in
                        if case .characterMode = item { return nil }
                        guard case .text(let t) = item else { return item }
                        return .text(Segmentation.en(t, homographs: homographs, dayFirst: lang.contains("gb") || lang.hasPrefix("ar")))
                    }
                }
                say(standIn, items, final: final, ends: ends)
                return
            }
            var items = items
            if isArabicVoice(voice) { items = withoutDigits(items) }
            speakMessage(voice: voice, items: Self.messageItems(items), final: final, params: voiceParams, player: player)
        }
        /// An Arabic voice is never given digits: RHVoice's Arabic language has no number rules
        /// (the pipeline says numbers in words) and a 0 sent it into a search that never ended,
        /// which held the engine and every request after it. Numbers that still reach one (a voice
        /// that cannot read them otherwise) are said in Arabic words; in spelling, as Arabic-Indic
        /// digits, which it names.
        func withoutDigits(_ items: [SpeechItem]) -> [SpeechItem] {
            var spelling = false
            var arabicNumbers = options.pipeline
            arabicNumbers.mixedPriority = .arabic
            arabicNumbers.numbersVoice = .primary
            return items.map { item in
                switch item {
                case .characterMode(let on):
                    spelling = on
                    return item
                case .text(let t) where t.unicodeScalars.contains(where: Self.isASCIIDigit):
                    if spelling { return .text(Self.arabicIndicDigits(t)) }
                    let said = Self.splitNumbers(t).map { piece -> String in
                        guard piece.isNumber else { return piece.text }
                        let words = pipeline.process(piece.text, diacritize: true, options: arabicNumbers, isCancelled: nil)
                        return " " + Self.arabicIndicDigits(words) + " "
                    }
                    return .text(said.joined())
                default:
                    return item
                }
            }
        }

        // The pause the engine makes before the next message (ClausePause): between two
        // sentences, and after a mark that ends a message, which its voice cannot pause after.
        var rateFactor = 1.0          // the last rate change inside the utterance
        var pendingPause = 0.0        // milliseconds, as heard
        func currentRate() -> Double { max(0.25, params.relativeRate * rateFactor) }
        func planPause(after said: [SpeechItem], sentence: Bool) {
            // a pause VoiceOver asked for at the end already separates them
            let last = said.last { item in
                switch item {
                case .text(let t): return !t.pyStrip.isEmpty
                case .pause: return true
                default: return false
                }
            }
            if case .pause? = last {
                pendingPause = 0
                return
            }
            let rate = currentRate()
            var heard = sentence ? ClausePause.sentenceMilliseconds(rate: rate) : 0
            let text = said.compactMap { if case .text(let t) = $0 { return t } else { return nil } }.joined()
            if let kind = ClausePause.trailingKind(of: text) {
                // less what the voice keeps of its own silence between two messages
                heard = max(heard, Double(ClausePause.heardMilliseconds(kind, rate: rate) - SilenceGate.keptBetweenMessages))
            }
            pendingPause = max(pendingPause, heard)
        }
        /// Says what was gathered as a message of its own, with the pause that follows it. `ends`: a sentence, or all
        /// there is to say, ends there.
        func flush(sentence: Bool, ends: Bool) {
            guard let v = curVoice, hasText(curItems) else { return }
            let said = curItems
            say(v, said, final: false, ends: ends)
            curItems = state.map(\.1)
            planPause(after: said, sentence: sentence)
        }
        func emit(_ voice: String, _ item: SpeechItem) {
            if curVoice != voice {
                if curVoice == nil || !hasText(curItems) {
                    curVoice = voice     // nothing to say yet: just relabel
                } else {
                    flush(sentence: false, ends: false)
                    curVoice = voice
                }
            }
            if case .text(let t) = item, !t.pyStrip.isEmpty, !hasText(curItems), pendingPause >= 1 {
                player.silence(milliseconds: pendingPause)
                pendingPause = 0
            }
            curItems.append(item)
        }
        /// `emit_latin`: Latin text for the secondary voice, with its language's front end, or for
        /// a bilingual voice in its own English. `spelling`: in character mode.
        func emitLatin(_ chunk: String, spelling: Bool, forceSecondary: Bool = false, splitNumbers: Bool = true) {
            if splitNumbers && !spelling && options.pipeline.numbersVoice == .primary && primaryIsArabic && !latin.isEmpty {
                let parts = Self.numberInLatin.split(chunk)
                if parts.count > 1 {
                    for (index, part) in parts.enumerated() where !part.pyStrip.isEmpty {
                        if cancel.isCancelled { return }
                        if index % 2 == 0 {
                            emitLatin(part, spelling: false, splitNumbers: false)
                        } else {
                            let words = prepare(part, options: pipelineOptions(), cancel: cancel)
                            emit(arabicVoice, .text(" " + words.pyStrip + " "))
                        }
                    }
                    return
                }
            }
            // the language of an unmarked run, when it is long enough to tell
            let v = foreign || bilingual || forceSecondary ? latin : (recognizedVoice(chunk, options: options) ?? latin)
            // 2.2: an explicit language tag wins over the bilingual voice's own English (a French passage tagged fr reaches
            // Elise); untagged Latin stays with the bilingual voice
            let tagged = explicit != nil && v == explicit
            let bi = bilingual && !tagged && !forceSecondary
            if bi && tinyBilingual {
                let words = spelling ? chunk.unicodeScalars.filter { !$0.pyIsSpace }.map {
                    Segmentation.letterIn(String($0), language: "en")
                }.joined(separator: " ") : Segmentation.enTiny(chunk, french: tiny?.readsFrench(primary) == true)
                emit(primary, .text(words))
                return
            }
            let fr = !v.isEmpty && !bi && isFrench(v)
            if !v.isEmpty && !bi && neuralLanguage(v) != nil {
                // 2.2: an English neural secondary voice: eSpeak NG reads the text as written (numbers, abbreviations);
                // a spelled letter is given its English name. a847f53: Arabic punctuation and dots inside names as
                // Latin text
                let lang = neuralLanguage(v) ?? "en"
                if spelling && !chunk.pyStrip.isEmpty {
                    let words = chunk.unicodeScalars.filter { !$0.pyIsSpace }.map {
                        Segmentation.letterIn(String($0), language: lang)
                    }
                    emit(v, .text(words.joined(separator: " ")))
                } else {
                    emit(v, .text(Segmentation.neuralLatin(chunk, language: lang)))
                }
                return
            }
            if spelling {
                // 2.1: the French language has no letter names (it said « caractère soixante-cinq »):
                // the letter is named here and read as a word
                if fr && !chunk.pyStrip.isEmpty {
                    let one = chunk.pyStrip
                    if one.pyLen == 1, let name = FrPrep.letterName(one) {
                        emit(v, .characterMode(false))
                        emit(v, .text(name))
                        emit(v, .characterMode(true))
                        return
                    }
                }
                if bi && !chunk.pyStrip.isEmpty {
                    // 2.1: spelling a Latin letter with a bilingual voice sent the engine into seconds of work and
                    // said nothing: its language has no Latin letter names. Each letter is named in English and
                    // read as a word, then character mode resumes.
                    emit(arabicVoice, .characterMode(false))
                    emit(arabicVoice, .text(Segmentation.englishLetters(chunk)))
                    emit(arabicVoice, .characterMode(true))
                    return
                }
                emit(bi || v.isEmpty ? arabicVoice : v, .text(chunk))
            } else if bi {
                // its own English lexicon (2.2: with the homograph keys); numbers spelled in English
                emit(arabicVoice, .text(Segmentation.enBilingual(chunk, homographs: pipeline.englishHomographs)))
            } else if v.isEmpty {
                emit(arabicVoice, .text(LatinTransliteration.toArabic(chunk)))
            } else if fr {
                emit(v, .text(Segmentation.fr(chunk)))
            } else if (languages[v] ?? "").lowercased().hasPrefix("en") {
                // homograph keys exist only in the American English lexicon (not British English's); 2.2: slash dates
                // follow the voice's English (an American voice reads 04/12/2026 month first)
                let lang = (languages[v] ?? "").lowercased()
                emit(v, .text(Segmentation.en(chunk, homographs: lang.contains("gb") ? nil : pipeline.englishHomographs,
                                              dayFirst: lang.contains("gb") || lang.hasPrefix("ar"))))
            } else {
                // 2.2: German, Norwegian and Turkish voices read numbers, dates and abbreviations in words (_other_prep)
                emit(v, .text(Segmentation.other(languages[v] ?? "", chunk)))
            }
        }
        func emitRuns(_ text: String) {
            // numbers the pipeline left as digits, for the voice of the Latin text to read: with
            // "Numbers are also read by the secondary voice", and in text in another language
            let numbersToLatin = foreign && (!primaryIsArabic || options.pipeline.numbersVoice != .primary)
            for run in Self.splitByVoice(text) {
                if run.markedNumber && !latin.isEmpty {
                    emitLatin(run.text, spelling: charMode, forceSecondary: true, splitNumbers: false)
                    continue
                }
                // in text marked with another language, digits and symbols with no Arabic
                // letter beside them are that language's too ("25%" typed on an English keyboard)
                let arabic = run.isArabic && (!foreign || run.text.unicodeScalars.contains { Self.isArabicLetter($0) })
                if !arabic {
                    emitLatin(run.text, spelling: charMode)
                } else if numbersToLatin && !charMode && run.text.unicodeScalars.contains(where: Self.isDigit) {
                    // a number between Arabic words ("الساعة 10:45 مساءً") stays with its script
                    // run: it goes to the Latin voice, which reads it (never the Arabic voice: see
                    // `withoutDigits`)
                    for piece in Self.splitNumbers(run.text) {
                        if piece.isNumber { emitLatin(" " + Self.asciiDigits(piece.text) + " ", spelling: false) }
                        else { emit(arabicVoice, .text(piece.text)) }
                    }
                } else {
                    emit(arabicVoice, .text(run.text))
                }
            }
        }

        // 2.2: a list item's number joined to its English item (not «واحد. Open file»), unless Arabic is chosen first
        let pieces = Segmentation.attachLoneNumbers(Self.speakablePieces(sequence.items),
                                                    arabicFirst: options.pipeline.mixedPriority == .arabic || options.pipeline.numbersVoice == .primary,
                                                    text: { if case .text(let t) = $0 { return t } else { return nil } },
                                                    characterMode: { if case .characterMode(let on) = $0 { return on } else { return nil } },
                                                    make: { .text($0) })
        /// Whether nothing more of a sentence comes after the item at `n`: the end of the utterance, or a sentence break.
        func endsAfter(_ n: Int) -> Bool {
            for item in pieces[(n + 1)...] {
                if case .sentenceBreak = item { return true }
                if case .text(let t) = item, !t.pyStrip.isEmpty { return false }
            }
            return true
        }
        for (at, item) in pieces.enumerated() {
            if cancel.isCancelled { return }
            if case .text(let t) = item, !charMode, case .text(let last)? = curItems.last,
               let end = last.unicodeScalars.last, !end.pyIsSpace, let start = t.unicodeScalars.first, !start.pyIsSpace {
                // 2.1: pieces of text sent one after the other (a name, a role, a position) are kept apart:
                // joined with nothing in between, "Fasih.nvda-addon" and "1 of 4249" became "addonone of"
                curItems[curItems.count - 1] = .text(last + " ")
            }
            switch item {
            case .language(let l):
                // an explicit language picks the voice for Latin text when one of that language
                // is installed; otherwise, and for Arabic, the script decides
                setLanguage(l)
                continue
            case .text(let text) where ownLanguageVoice() != nil:
                // emit_own: Urdu and Persian bypass the Arabic diacritizer. Only Latin runs
                // switch to the secondary voice, including in a passage with an explicit tag.
                let reader = ownLanguageVoice() ?? primary
                let savedLatin = latin
                if latin == reader { latin = secondary }
                defer { latin = savedLatin }
                let sentences = Segmentation.sentences(text, limit: options.pieceLimit)
                for (index, piece) in sentences.enumerated() {
                    if cancel.isCancelled { return }
                    if piece.unicodeScalars.contains(where: { $0.pyIsAlpha }) {
                        for run in Segmentation.splitByScript(piece) {
                            if run.isArabic { emit(reader, .text(run.text)) }
                            else { emitLatin(run.text, spelling: charMode, forceSecondary: true, splitNumbers: false) }
                        }
                    } else {
                        emit(reader, .text(piece))
                    }
                    if index + 1 < sentences.count { flush(sentence: false, ends: true) }
                }
                continue
            case .text(let text) where !charMode
                && (text.pyLen > 300 || Segmentation.sentences(text, limit: options.pieceLimit).count > 1):
                // a long text is prepared and spoken sentence by sentence: speech starts after
                // the first one, and a cancel stops the work at the next sentence. 2.21: the next sentence is
                // diacritized while this one is spoken, so the voice goes on to it without waiting for its harakat.
                // 2.23: a sentence longer than the user's limit is cut further (0: none)
                let pieces = Segmentation.sentences(text, limit: options.pieceLimit).filter { !ArabicPipeline.isInvisibleOnly($0) }
                var ahead: PreparedAhead?
                for (n, piece) in pieces.enumerated() {
                    if cancel.isCancelled { return }
                    let o = pipelineOptions()
                    let new = ahead?.result() ?? prepare(piece, options: o, cancel: cancel)
                    ahead = nil
                    if n + 1 < pieces.count && !cancel.isCancelled && (tiny == nil || n > 0) {
                        ahead = PreparedAhead(pieces[n + 1]) { [self] next in self.prepare(next, options: o, cancel: cancel) }
                    }
                    emitRuns(fit(piece, new))
                    if cancel.isCancelled { return }
                    // the full stop that ends it is our pause to make; a sentence with none ends at a line's end, or
                    // where nothing more comes (not at a comma or a space where a long one was cut)
                    let lineEnd = piece.unicodeScalars.reversed().prefix { $0.pyIsSpace }.contains("\n")
                    flush(sentence: false, ends: lineEnd || (n + 1 == pieces.count && endsAfter(at)))
                }
                continue
            case .text(let text) where charMode:
                // spelling: character by character. Arabic letters, digits and symbols are
                // said by name, as words; Latin letters are spelled by the Latin voice.
                var names: [String] = []
                func sayNames() {
                    guard !names.isEmpty else { return }
                    emit(arabicVoice, .characterMode(false))
                    emit(arabicVoice, .text(" " + names.joined(separator: " ") + " "))
                    emit(arabicVoice, .characterMode(true))
                    names = []
                }
                /// Words said by the Latin voice (a bilingual voice: itself) in the middle of spelling.
                func sayWordsInLatin(_ words: String) {
                    sayNames()
                    let voice = bilingual || latin.isEmpty ? arabicVoice : latin
                    emit(voice, .characterMode(false))
                    emitLatin(" " + words + " ", spelling: false)
                    emit(voice, .characterMode(true))
                }
                let letters = Self.spelledCharacters(text)
                for (index, piece) in letters.enumerated() {
                    if cancel.isCancelled { return }
                    if primaryIsArabic && !latin.isEmpty {
                        if let name = symbolNames.name(piece, language: voiceLanguage(latin) ?? "en"),
                           options.pipeline.symbolsVoice == .secondary ||
                              (options.pipeline.symbolsVoice == .auto && Self.secondaryContext(letters, at: index)),
                           !pipeline.hasUserPronunciation(piece) {
                            sayNames()
                            emit(latin, .characterMode(false))
                            emitLatin(" " + name + " ", spelling: false, forceSecondary: true, splitNumbers: false)
                            emit(latin, .characterMode(true))
                            continue
                        }
                        if options.pipeline.effectiveNumbersVoice == .secondary,
                           piece.unicodeScalars.allSatisfy({ Self.isASCIIDigit($0) ||
                               (options.pipeline.numbersVoice == .secondary && Self.isArabicIndicDigit($0)) }) {
                            sayNames()
                            emitLatin(Self.asciiDigits(piece), spelling: true, forceSecondary: true, splitNumbers: false)
                            continue
                        }
                    }
                    // (a bilingual voice names digits and punctuation in Arabic, as the driver does, and Latin
                    // letters in English)
                    let mainSymbol = options.pipeline.symbolsVoice == .primary && Self.symbolName(piece) != nil
                    let mainNumber = options.pipeline.numbersVoice == .primary && piece.unicodeScalars.contains(where: Self.isDigit)
                    if foreign && !latin.isEmpty && !bilingual && !(primaryIsArabic && (mainSymbol || mainNumber)) {
                        // marked with another language (typing on an English keyboard): its voice
                        // spells letters, digits and ASCII punctuation ("comma"); other symbols
                        // are said by their Unicode name
                        if piece.unicodeScalars.allSatisfy(\.isASCII) {
                            sayNames()
                            emitRuns(piece)
                            continue
                        }
                        if let unicodeName = Self.symbolName(piece) {
                            sayWordsInLatin(unicodeName)
                            continue
                        }
                    }
                    let name = pipeline.process(piece, diacritize: false, options: pipelineOptions(), isCancelled: nil)
                    if name != piece && !name.pyStrip.isEmpty {
                        names.append(name.pyStrip)
                    } else if let unicodeName = Self.symbolName(piece) {
                        // a symbol with no Arabic name: RHVoice hangs spelling some of them
                        // (✓ ✗ №), so its Unicode name is read as words ("check mark")
                        sayWordsInLatin(unicodeName)
                    } else {
                        sayNames()
                        emitRuns(piece)
                    }
                }
                sayNames()
                continue
            case .text(let text):
                if options.pipeline.symbolsVoice == .secondary && primaryIsArabic && !latin.isEmpty,
                   text.pyStrip.count == 1,
                   let name = symbolNames.name(text.pyStrip, language: voiceLanguage(latin) ?? "en"),
                   !pipeline.hasUserPronunciation(text.pyStrip) {
                    emitLatin(" " + name + " ", spelling: false, forceSecondary: true, splitNumbers: false)
                    continue
                }
                // 2.2: a stop reaches the diacritizer for short text too, not only for long text
                let new = prepare(text, options: pipelineOptions(), cancel: cancel)
                if cancel.isCancelled { return }
                emitRuns(Self.keepingEdges(of: text, fit(text, new)))
                continue
            case .characterMode(let on):
                charMode = on
                setState("char", item)
            case .pitch:
                setState("pitch", item)
            case .rate(let m):
                rateFactor = m
                setState("rate", item)
            case .volume(let factor):
                // Finish all pending audio at its old gain, including the limiter's
                // look-ahead. A relative gain of zero must also mute RHVoice, whose
                // own SSML volume scale has a nonzero floor.
                flush(sentence: false, ends: endsAfter(at))
                applyVolume(factor)
                continue
            case .sentenceBreak:
                // what was said so far is a sentence of its own; the pause comes before the next
                flush(sentence: true, ends: true)
                continue
            case .mark, .pause:
                break
            }
            if curVoice == nil { curVoice = primary }
            curItems.append(item)
        }
        if cancel.isCancelled { return }
        if let v = curVoice, hasText(curItems) || curItems.contains(where: { !$0.isText }) {
            say(v, curItems, final: true, ends: true)
        }
    }

    /// `_prepare_piece`: a sentence through the text pipeline, one at a time (`prepareLock`).
    func prepare(_ text: String, options: ArabicPipeline.Options, cancel: CancelToken) -> String {
        prepareLock.lock()
        defer { prepareLock.unlock() }
        return pipeline.process(text, diacritize: true, options: options, markNumbers: true, isCancelled: { cancel.isCancelled })
    }

    // MARK: - numbers

    static func isASCIIDigit(_ c: Unicode.Scalar) -> Bool { ("0"..."9").contains(c) }
    static func isArabicIndicDigit(_ c: Unicode.Scalar) -> Bool { (0x0660...0x0669).contains(c.value) || (0x06F0...0x06F9).contains(c.value) }
    static func isDigit(_ c: Unicode.Scalar) -> Bool { isASCIIDigit(c) || isArabicIndicDigit(c) }

    /// The numbers of a text apart from the rest: a run of digits with the separators inside it
    /// (10:45, 3.5, 1,000, 1/2) and a percent sign after it, as the pipeline keeps them
    /// (`ArabicPipeline.numberRun`).
    static func splitNumbers(_ text: String) -> [(isNumber: Bool, text: String)] {
        let sc = Array(text.unicodeScalars)
        var out: [(Bool, String)] = []
        var rest = String.UnicodeScalarView()
        var i = 0
        while i < sc.count {
            guard isDigit(sc[i]) else { rest.append(sc[i]); i += 1; continue }
            var j = i
            while j < sc.count {
                if isDigit(sc[j]) { j += 1; continue }
                if ".,:/".unicodeScalars.contains(sc[j]), j + 1 < sc.count, isDigit(sc[j + 1]) { j += 2; continue }
                break
            }
            if j < sc.count && (sc[j] == "%" || sc[j] == "\u{066A}") { j += 1 }
            if !rest.isEmpty { out.append((false, String(rest))); rest = String.UnicodeScalarView() }
            var number = String.UnicodeScalarView()
            number.append(contentsOf: sc[i..<j])
            out.append((true, String(number)))
            i = j
        }
        if !rest.isEmpty { out.append((false, String(rest))) }
        return out
    }

    /// Arabic-Indic digits as ASCII digits, for a Latin voice.
    static func asciiDigits(_ s: String) -> String {
        String(String.UnicodeScalarView(s.unicodeScalars.map { c in
            if (0x0660...0x0669).contains(c.value) { return Unicode.Scalar(c.value - 0x0660 + 0x30)! }
            if (0x06F0...0x06F9).contains(c.value) { return Unicode.Scalar(c.value - 0x06F0 + 0x30)! }
            return c
        }))
    }

    /// ASCII digits as Arabic-Indic digits, which RHVoice's Arabic language names one by one.
    static func arabicIndicDigits(_ s: String) -> String {
        String(String.UnicodeScalarView(s.unicodeScalars.map { c in
            isASCIIDigit(c) ? Unicode.Scalar(c.value - 0x30 + 0x0660)! : c
        }))
    }

    /// A bilingual voice: its language is ArabicEnglish, which RHVoice lists as ar_EN (the
    /// driver's `langs.get(primary, "").upper().endswith("_EN")`). It reads Arabic and English
    /// itself; English text gets `_en_bilingual` and stays with it. (The add-on also removes
    /// xml:lang from such a voice's SSML; this engine's SSML never has one, so the voice's own
    /// language always reads both scripts.)
    public func isBilingual(_ voice: String) -> Bool {
        (languages[voice] ?? "").uppercased().hasSuffix("_EN")
    }

    /// What the driver's `say` does to a message's items before they become SSML
    /// (`Segmentation.messageTexts`): `_engine_tidy` on each text (a punctuation run standing on
    /// its own made the engine drop the sentence), and a wasl alif at the start of the first text
    /// with something to say spoken as a plain alif (each message starts speech anew, after
    /// another voice or a pause). Spelled text (character mode) is left as it is: there a comma
    /// on its own is what is spelled (VoiceOver's typing echo on an English keyboard), which the
    /// tidying would remove; the driver never sends one, it names punctuation in Arabic.
    static func messageItems(_ items: [SpeechItem]) -> [SpeechItem] {
        var out = items
        var spelling = false
        var first = true
        for k in out.indices {
            switch out[k] {
            case .characterMode(let on):
                spelling = on
            case .text(let t):
                let tidy = Segmentation.engineTidy(t)
                var new = spelling ? t : tidy
                if first && !tidy.pyStrip.isEmpty {
                    new = Segmentation.speakLeadingWasl(new)
                    first = false
                }
                out[k] = .text(new)
            default:
                break
            }
        }
        return out
    }

    /// Invisible characters are never spoken, anywhere: direction marks and isolates,
    /// joiners, the zero-width space, the soft hyphen, the byte order mark and every other
    /// default-ignorable character. Inside text the pipeline removes them; a piece that is
    /// nothing but such characters is dropped here, also when it is the whole utterance
    /// (moving onto one says nothing). VoiceOver before iOS 27 and macOS 27 sends isolates
    /// and marks as pieces of their own around what it says, a spelled letter too
    /// (`<lang>⁨</lang><lang>ب</lang>⁩`), which was spelled "hidden symbol, B, hidden symbol".
    ///
    /// Characters with nothing to say are removed from all text first: private-use
    /// characters (icon fonts, SF Symbols), unassigned code points and U+FFFD.
    static func speakablePieces(_ items: [SpeechItem]) -> [SpeechItem] {
        items.compactMap { item in
            guard case .text(var text) = item else { return item }
            if text.unicodeScalars.contains(where: isUnspeakable) {
                text = String(String.UnicodeScalarView(text.unicodeScalars.filter { !isUnspeakable($0) }))
            }
            if text.isEmpty || ArabicPipeline.isInvisibleOnly(text) { return nil }
            return .text(text)
        }
    }

    /// A private-use character (an icon font's or SF Symbols' glyph), an unassigned code
    /// point, a noncharacter or the replacement character: nothing a voice can say, and
    /// RHVoice hung spelling them.
    static func isUnspeakable(_ c: Unicode.Scalar) -> Bool {
        switch c.properties.generalCategory {
        case .privateUse, .unassigned, .surrogate: return true
        default: return c.value == 0xFFFD || c.properties.isNoncharacterCodePoint
        }
    }

    /// The Unicode name, in lowercase words, of a spelled symbol or punctuation mark (not a
    /// letter, digit or mark), or nil.
    static func symbolName(_ piece: String) -> String? {
        guard let c = piece.unicodeScalars.first else { return nil }
        switch c.properties.generalCategory {
        case .mathSymbol, .currencySymbol, .modifierSymbol, .otherSymbol, .connectorPunctuation, .dashPunctuation,
             .openPunctuation, .closePunctuation, .initialPunctuation, .finalPunctuation, .otherPunctuation:
            guard let name = c.properties.name, !name.isEmpty else { return nil }
            return name.lowercased()
        default:
            return nil
        }
    }

    /// The characters of a spelled piece, each to be named on its own: whitespace and
    /// invisible characters are left out (a piece with nothing else gives nothing to say,
    /// except spaces, which are passed on as they are).
    static func spelledCharacters(_ text: String) -> [String] {
        let visible = text.filter { c in
            !c.isWhitespace && !c.unicodeScalars.allSatisfy(ArabicPipeline.isInvisible)
        }
        if visible.isEmpty { return ArabicPipeline.isInvisibleOnly(text) ? [] : [text] }
        return visible.map(String.init)
    }

    /// The spaces around `original` kept around `new`: a name the pipeline returns for a lone
    /// character has none, and the next piece must not run into it.
    static func keepingEdges(of original: String, _ new: String) -> String {
        var out = new
        if original.first?.isWhitespace == true && out.first?.isWhitespace != true { out = " " + out }
        if original.last?.isWhitespace == true && out.last?.isWhitespace != true { out += " " }
        return out
    }

    /// Sees each message (voice and SSML) before RHVoice speaks it, and each text a neural voice is given (voice and
    /// text). For tests only; nil otherwise.
    nonisolated(unsafe) public static var messageObserver: ((_ voice: String, _ ssml: String) -> Void)?

    /// `_neural_say` (2.2): a neural voice's segment. Its text is gathered up to each index mark and spoken in one call
    /// (the voice makes its pieces and the pauses between them), then the mark is reported; the sound is already
    /// levelled and limited (upstream's `raw`), so it goes to the sink at the utterance's volume only, past the output
    /// stage and the silence gate. Pitch and rate changes inside the text keep the previous span's prosody,
    /// without an extra pause or an artificial sentence end. A voice that cannot speak its text is heard as the short tone of a
    /// refused message, and its marks are still reported. 2.23: the voice cuts its text into pieces of at most
    /// `pieceLimit` characters (the user's; 0: whole sentences). 3.0: `ends`, what is said ends with these items: the
    /// voice is told so with the last of their text, not with what comes before a mark or a pause, which goes on.
    private func speakNeural(voice: String, items: [SpeechItem], provider: NeuralVoiceProvider, params: SynthParams,
                             secondaryRate: Int, pieceLimit: Int, ends: Bool, player: Player) {
        var active = params
        var prosody = NeuralProsodyRequest(active)
        // Apply the secondary offset after mapping the main slider to the voice's range.
        // It can therefore still double the fastest rate when Rate Boost is on.
        let offset = min(100, max(0, secondaryRate)) - 50
        let lastText = items.lastIndex { if case .text(let t) = $0 { return !t.pyStrip.isEmpty } else { return false } } ?? -1
        var text = ""
        func flush(before at: Int) {
            let t = text.pyStrip
            text = ""
            guard !t.isEmpty, !player.cancel.isCancelled else { return }
            Self.messageObserver?(voice, t)
            do {
                try provider.speak(t, voice: voice, rate: max(-50, prosody.rate + offset), pitch: prosody.pitch, volume: prosody.volume,
                                   rateBoost: prosody.rateBoost, sampleRate: sampleRate, pieceLimit: pieceLimit,
                                   ends: ends && at > lastText,
                                   shouldStop: { player.cancel.isCancelled }) { player.playRaw($0) }
            } catch {
                player.refusalCue()
            }
        }
        for (at, item) in items.enumerated() {
            if player.cancel.isCancelled { return }
            switch item {
            case .text(let t):
                // pieces given one after the other (letters spelled one by one, names of symbols) are kept apart
                if let end = text.unicodeScalars.last, !end.pyIsSpace, let start = t.unicodeScalars.first, !start.pyIsSpace {
                    text += " "
                }
                text += t
            case .mark(let name):
                flush(before: at)
                if !player.reachMark(name) { return }
            case .pause(let ms):
                flush(before: at)
                player.silence(milliseconds: Double(ms))
            case .pitch(let factor), .rate(let factor):
                if case .pitch = item { active.relativePitch = params.relativePitch * factor }
                else { active.relativeRate = params.relativeRate * factor }
                let new = NeuralProsodyRequest(active)
                if new != prosody {
                    flush(before: at)
                    prosody = new
                }
            default:
                break
            }
        }
        flush(before: items.count)
    }

    /// `SpeakText.__call__`: one engine message for one voice.
    private func speakMessage(voice: String, items: [SpeechItem], final: Bool, params: SynthParams, player: Player) {
        guard let engine else { return }
        let ssml = Self.ssml(items, rate: params.relativeRate)
        Self.messageObserver?(voice, ssml)
        var p = RHVoice_synth_params()
        let profile = strdup(voice)
        defer { free(profile) }
        p.voice_profile = UnsafePointer(profile)
        p.absolute_rate = params.absoluteRate
        p.absolute_pitch = params.absolutePitch
        p.absolute_volume = params.absoluteVolume
        p.relative_rate = params.relativeRate
        p.relative_pitch = params.relativePitch
        p.relative_volume = params.relativeVolume
        p.punctuation_mode = RHVoice_punctuation_default
        p.capitals_mode = RHVoice_capitals_default
        p.flags = params.dontClipRate ? Int32(RHVoice_synth_flag_dont_clip_rate.rawValue) : 0
        func newMessage(_ text: String) -> (RHVoice_message, MessageContext)? {
            let bytes = Array(text.utf8)
            let ctx = MessageContext(player: player, message: bytes)
            let user = Unmanaged.passUnretained(ctx).toOpaque()
            let msg = bytes.withUnsafeBufferPointer { b in
                b.baseAddress!.withMemoryRebound(to: CChar.self, capacity: b.count) {
                    RHVoice_new_message(engine, $0, UInt32(b.count), RHVoice_message_ssml, &p, user)
                }
            }
            return msg.map { ($0, ctx) }
        }
        var message = newMessage(ssml)
        if message == nil {
            // 2.2: one retry with only letters, digits and plain punctuation; then a short low tone, and the message's
            // marks are still reported, so the reading goes on and the listener knows something was skipped
            let retry = Self.fallbackSSML(ssml)
            if retry != ssml { message = newMessage(retry) }
        }
        guard let (msg, ctx) = message else {
            player.refusalCue()
            for case .mark(let name) in items { _ = player.reachMark(name) }
            return
        }
        lastUsed[voice] = .now
        player.newMessage(final: final, voiceGain: voiceGains[voice] ?? 1)
        _ = RHVoice_speak(msg)
        RHVoice_delete_message(msg)
        withExtendedLifetime(ctx) {}
    }

    /// `_KEEP_IN_FALLBACK`: what stays in the text of a message tried again.
    static let rxNotKeptInFallback = re("[^\\w\\s.,!?\u{060C}\u{061F}\u{0610}-\u{061A}\u{064B}-\u{065F}\u{0670}\u{06D6}-\u{06ED}]")
    static let rxSSMLText = re(">([^<]*)<")

    /// `_fallback_ssml` (2.2): what is tried once when the engine refuses a message: the same SSML with every character
    /// other than letters, digits, harakat, spaces and plain sentence punctuation left out of the text (the marks and
    /// settings stay). As in the add-on, this works on the SSML's text as written, entities included (&amp; is left
    /// as " amp ").
    static func fallbackSSML(_ ssml: String) -> String {
        rxSSMLText.sub(ssml) { m in ">" + rxNotKeptInFallback.sub(" ", m.group(1)!) + "<" }
    }

    /// NVDA's `speechXml.SsmlConverter` for the items of one message: text, prosody as
    /// percentages, `say-as characters`, marks and breaks, balanced.
    /// One engine message. `rate`: the utterance's rate, for the breaks after clause marks
    /// that keep them heard at high rates (`ClausePause.breakMilliseconds`).
    static func ssml(_ items: [SpeechItem], rate baseRate: Double = 1) -> String {
        var pitch = 1.0, rate = 1.0, volume = 1.0
        var chars = false
        var out = #"<speak version="1.0" xmlns="http://www.w3.org/2001/10/synthesis">"#
        for item in items {
            switch item {
            case .text(let t):
                guard !t.isEmpty else { continue }
                var attrs: [String] = []
                if pitch != 1 { attrs.append(#"pitch="\#(Int(pitch * 100))%""#) }
                if rate != 1 { attrs.append(#"rate="\#(Int(rate * 100))%""#) }
                if volume != 1 { attrs.append(#"volume="\#(Int(volume * 100))%""#) }
                var piece = chars ? escape(t) : ClausePause.withBreaks(t, rate: baseRate * rate, escape: escape)
                if chars { piece = #"<say-as interpret-as="characters">"# + piece + "</say-as>" }
                if !attrs.isEmpty { piece = "<prosody " + attrs.joined(separator: " ") + ">" + piece + "</prosody>" }
                out += piece
            case .characterMode(let on): chars = on
            case .pitch(let m): pitch = m
            case .rate(let m): rate = m
            case .volume(let m): volume = m
            case .mark(let name): out += #"<mark name="\#(escape(name))"/>"#
            case .pause(let ms): out += #"<break time="\#(ms)ms"/>"#
            case .language, .sentenceBreak: break
            }
        }
        return out + "</speak>"
    }

    static func escape(_ s: String) -> String {
        var o = ""
        for c in s.unicodeScalars {
            switch c {
            case "&": o += "&amp;"
            case "<": o += "&lt;"
            case ">": o += "&gt;"
            case "\"": o += "&quot;"
            // characters XML 1.0 cannot carry
            case "\u{0}"..."\u{8}", "\u{B}", "\u{C}", "\u{E}"..."\u{1F}", "\u{FFFE}", "\u{FFFF}": o += " "
            default: o.unicodeScalars.append(c)
            }
        }
        return o
    }

    // MARK: - voice lifetime

    /// Called with the engine lock held. Keep the current pair ready. Older voices, including
    /// those used for a tagged passage, can be released between messages after one minute.
    private func keepVoices(_ names: [String]) {
        voicesToKeep = Set(names)
        scheduleReleaseIfNeeded()
    }

    private func scheduleReleaseIfNeeded() {
        guard !releasePending, lastUsed.keys.contains(where: { !voicesToKeep.contains($0) }) else { return }
        releasePending = true
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 30) { [weak self] in
            self?.releaseUnused()
        }
    }

    @discardableResult
    func releaseUnused(now: ContinuousClock.Instant = .now) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        releasePending = false
        var released: [String] = []
        for (voice, used) in lastUsed where !voicesToKeep.contains(voice) && used.duration(to: now) >= .seconds(60) {
            if RHVoice_release_voice(engine, voice) != 0 { released.append(voice) }
            lastUsed.removeValue(forKey: voice)
        }
        scheduleReleaseIfNeeded()
        return released
    }

    // MARK: - warm-up

    /// `_warm`: RHVoice reads a voice's model on its first use (about 0.2 s); a silent
    /// utterance does it ahead, so the first thing said is not delayed.
    public func warm(_ voiceNames: [String]) {
        lock.lock()
        defer { lock.unlock() }
        defer { keepVoices(voiceNames) }
        let sink = NullSink()
        let player = Player(sampleRate: sampleRate, sink: sink, cancel: CancelToken())
        for v in voiceNames where !v.isEmpty {
            if neuralLanguage(v) != nil {
                externalProvider(v)?.warm(v)   // 2.2: its model and vocoder, read now (2.23: a Phonon voice's model)
                continue
            }
            let text = (languages[v] ?? "ar").hasPrefix("ar") ? "\u{0644}\u{0627}" : "a"
            speakMessage(voice: v, items: [.text(text)], final: false, params: SynthParams(), player: player)
        }
    }
}

private final class NullSink: SpeechSink {
    func write(_ samples: [Int16]) {}
    func mark(_ name: String) {}
}

/// The volume of the finished audio, as Apple's own voices set theirs: AVSpeechUtterance's volume
/// (0...1), which the system sends to a voice in its SSML as amplitude in decibels
/// (`<prosody volume="-6.02dB">` for 0.5), is heard on a scale of 24 dB, `24 × (volume − 1)`
/// dB, and 1% or less is silence. Measured on Majed (Arabic) and Samantha (English) alike, from
/// 100% to 2%: 0.9 → −2.4 dB, 0.5 → −12 dB, 0.2 → −19.2 dB, 0.02 → −23.5 dB, 0.01 → silent.
/// A Fasih voice then sounds as loud as Apple's at every volume, which matters when VoiceOver
/// moves between them as the language changes. (Following the SSML amplitude literally, as
/// RHVoice did, halved the volume for "50%", which is heard as hardly softer, and RHVoice
/// stopped at a quarter: below 25% the voice got no softer at all.)
public enum OutputVolume {
    /// Apple's range: what the lowest volume still heard is below full volume.
    public static let rangeDB = 24.0
    /// At or below this the voice is silent (Apple's voices are silent at 1%, heard at 2%).
    public static let silentBelow = 0.015

    /// The factor the samples are multiplied by for a volume of 0...1.
    public static func gain(forVolume v: Double) -> Float {
        guard v.isFinite else { return 1 }
        if v >= 1 { return 1 }
        if v < silentBelow { return 0 }
        return Float(pow(10, rangeDB * (v - 1) / 20))
    }
}

/// The driver's `AudioPlayer` for one utterance: the silence gate, the output stage, and
/// the order in which audio and bookmarks reach the sink.
final class Player {
    /// The utterance's volume (`OutputVolume`), applied to the audio last.
    var gain: Float = 1
    let sink: SpeechSink
    let cancel: CancelToken
    let output = OutputStage(gainDB: 6.0)
    private(set) var gate: SilenceGate
    let outputRate: Int
    private(set) var wroteAudio = false
    /// Frames given to the sink so far.
    private(set) var written = 0
    /// Told of each text left out (`refusalCue`).
    var refused: (() -> Void)?
    private var resampler: Resampler?

    init(sampleRate: Int, sink: SpeechSink, cancel: CancelToken) {
        outputRate = sampleRate
        gate = SilenceGate(sampleRate: sampleRate)
        self.sink = sink
        self.cancel = cancel
    }

    func setEngineRate(_ rate: Int) {
        if gate.sampleRate != rate { gate = SilenceGate(sampleRate: rate) }
        resampler = rate == outputRate ? nil : Resampler(from: rate, to: outputRate)
    }

    /// Sound that needs no output stage (a neural voice's, already levelled and limited), at the sink's rate: given
    /// to the sink at the utterance's volume.
    func playRaw(_ samples: UnsafeBufferPointer<Int16>) {
        guard !cancel.isCancelled, !samples.isEmpty else { return }
        let out = applyingGain(Array(samples))
        sink.write(out)
        written += out.count
        wroteAudio = true
    }

    /// The samples at the utterance's volume.
    private func applyingGain(_ s: [Int16]) -> [Int16] {
        if gain == 1 || s.isEmpty { return s }
        if gain == 0 { return [Int16](repeating: 0, count: s.count) }
        return s.map { Int16(clamping: Int((Float($0) * gain).rounded())) }
    }

    /// `on_new_message`.
    func newMessage(final: Bool, voiceGain: Double = 1) {
        gate.newMessage(final: final)
        output.reset(voiceGain: voiceGain)
    }

    private func doPlay(_ data: [Int16]) {
        guard !cancel.isCancelled else { return }
        var d = data
        if let r = resampler { d = r.process(d) }
        let out = applyingGain(output.process(d))
        if !out.isEmpty {
            sink.write(out)
            written += out.count
            wroteAudio = true
        }
    }

    /// `play`: one buffer from the engine; false stops the engine (cancelled). Fasih 2.22: the sound goes to the sink
    /// as soon as it is made. Each buffer was kept back until the next one came (the add-on's player did so, for an
    /// index mark to go with the sound before it); a premium voice makes its next buffer only once it has chosen the
    /// next stretch of the sentence, so the voice said the first syllables, stopped while a buffer it already had
    /// waited, and went on. A bookmark is placed by the frame it is reached at, so nothing needs keeping back, and the
    /// samples are the same.
    func play(_ samples: [Int16]) -> Bool {
        if cancel.isCancelled { return false }
        let data = gate.process(samples)
        if data.isEmpty { return true }
        doPlay(data)
        return !cancel.isCancelled
    }

    /// `on_index`: the silence held back before the bookmark, then the bookmark.
    func reachMark(_ name: String) -> Bool {
        if cancel.isCancelled { return false }
        let data = gate.releaseHeld()
        if !data.isEmpty { doPlay(data) }
        if !cancel.isCancelled { sink.mark(name) }
        return !cancel.isCancelled
    }

    /// A word the engine has reached: reported with the frame its sound starts at, which is
    /// after the audio given so far and what is still held back (silence kept until a sound
    /// follows). Nothing is released for it, so words never change how a message is played.
    func reachWord(_ text: String) -> Bool {
        if cancel.isCancelled { return false }
        var pending = gate.heldCount
        if let r = resampler { pending = Int(Double(pending) / r.ratio) }
        sink.word(text, atFrame: written + pending)
        return !cancel.isCancelled
    }

    /// A pause the engine makes between two messages (`ClausePause`), once something has been
    /// heard: never before the first sound.
    func silence(milliseconds: Double) {
        guard !cancel.isCancelled, wroteAudio, milliseconds >= 1 else { return }
        let n = Int(Double(outputRate) * milliseconds / 1000)
        sink.write([Int16](repeating: 0, count: n))
        written += n
    }

    /// `_refusal_cue` (2.2): a short low tone (330 Hz, 40 ms, as NVDA's `tones.beep(330, 40)`) where a message the
    /// engine refused was left out.
    func refusalCue() {
        guard !cancel.isCancelled else { return }
        refused?()
        let n = outputRate * 40 / 1000
        let fade = outputRate * 5 / 1000
        var samples = [Int16](repeating: 0, count: n)
        for i in 0..<n {
            let env = Double(min(i, n - 1 - i, fade)) / Double(fade)
            samples[i] = Int16((sin(2 * Double.pi * 330 * Double(i) / Double(outputRate)) * 6000 * min(env, 1)).rounded())
        }
        let out = applyingGain(samples)
        sink.write(out)
        written += out.count
        wroteAudio = true
    }

    /// `on_done`: what is kept of the message's final silence, and the rest of the output stage.
    func done() {
        let tail = gate.tail()
        if !tail.isEmpty { doPlay(tail) }
        if !cancel.isCancelled {
            let rest = applyingGain(output.flush())
            if !rest.isEmpty {
                sink.write(rest)
                written += rest.count
            }
        }
    }
}

/// The callbacks' view of one engine message.
final class MessageContext {
    let player: Player
    /// The message as given to RHVoice (SSML, UTF-8): word positions are byte offsets in it.
    let message: [UInt8]
    var sampleRate = 24000 {
        didSet { player.setEngineRate(sampleRate) }
    }
    init(player: Player, message: [UInt8] = []) {
        self.player = player
        self.message = message
    }
    func play(_ b: UnsafeBufferPointer<Int16>) -> Bool { player.play(Array(b)) }
    func mark(_ name: String) -> Bool { player.reachMark(name) }
    /// A word starts: `position` and `length` are UTF-8 byte offsets into the message.
    func word(at position: Int, length: Int) -> Bool {
        guard position >= 0, length > 0, position + length <= message.count else { return true }
        return player.reachWord(String(decoding: message[position..<position + length], as: UTF8.self))
    }
    func done() { player.done() }
}

/// `_prepare_ahead` (2.21): a sentence prepared on a thread of its own while the one before it is spoken. `result()`
/// waits for it; a stopped utterance leaves it to finish on its own.
final class PreparedAhead: @unchecked Sendable {
    private let done = DispatchSemaphore(value: 0)
    private var value: String?

    init(_ text: String, _ work: @escaping @Sendable (String) -> String) {
        DispatchQueue.global(qos: .userInteractive).async { [self] in
            value = work(text)
            done.signal()
        }
    }

    func result() -> String? {
        done.wait()
        return value
    }
}

/// Linear resampler for voices whose rate is not 24 kHz (some catalogue voices are 16 kHz).
final class Resampler {
    let ratio: Double
    private var pos = 0.0
    private var last: Int16 = 0
    init(from: Int, to: Int) { ratio = Double(from) / Double(to) }
    func process(_ input: [Int16]) -> [Int16] {
        guard !input.isEmpty else { return [] }
        var out: [Int16] = []
        out.reserveCapacity(Int(Double(input.count) / ratio) + 2)
        // positions are relative to `input`, with index -1 being the previous buffer's last sample
        while pos < Double(input.count) - 1 {
            let i = Int(pos.rounded(.down))
            let f = pos - Double(i)
            let a = i < 0 ? Double(last) : Double(input[i])
            let b = Double(input[i + 1])
            out.append(Int16(clamping: Int((a + (b - a) * f).rounded())))
            pos += ratio
        }
        pos -= Double(input.count)
        last = input[input.count - 1]
        return out
    }
}
