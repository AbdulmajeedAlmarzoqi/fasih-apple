import FasihEngine
import FasihKit
import FasihNeural
import FasihPhonon
import FasihText
import Foundation
#if os(iOS)
import os
#endif

/// One voice engine speaking pieces of text into samples. A conversion gives each of its workers a renderer of its
/// own, which only that worker's thread uses.
public protocol PieceRenderer: AnyObject {
    /// Speaks `text` and gives its sound to `output` as it is made: 16-bit mono at its factory's `sampleRate`. Returns
    /// when the piece is done, or soon after `cancel` is set.
    func render(_ text: String, cancel: CancelToken, output: (UnsafeBufferPointer<Int16>) -> Void) throws
}

/// The voice a conversion speaks with, which makes a renderer for each worker. Fasih's RHVoice voices, compact and
/// premium, and the Phonon voices (2.23) are spoken by `EngineRendererFactory`; another kind of voice (the neural voices)
/// plugs in with a factory of its own, and the conversion, the pieces, the files and the screens stay as they are.
public protocol PieceRendererFactory: Sendable {
    /// The rate of every renderer's samples (a renderer whose voices differ converts them itself).
    var sampleRate: Int { get }
    /// How many renderers this device can run at once for this voice: the conversion uses at most that many.
    var maximumWorkers: Int { get }
    /// A new renderer, called on the worker's own thread; renderers are made side by side.
    func makeRenderer() throws -> PieceRenderer
}

/// The voice settings of a conversion, chosen in its window (Fasih 2.2's `convert_voice`, `convert_secondary`,
/// `convert_rate`...): the Fasih voice, the voice for other languages, rate, pitch, volume (0...100, 50 is the voice's
/// own) and rate boost.
public struct ConversionVoice: Codable, Equatable, Sendable {
    public var voice: String
    /// The voice for text in other languages; nil is Automatic.
    public var secondaryVoice: String?
    public var rate: Int
    public var pitch: Int
    public var volume: Int
    public var rateBoost: Bool

    public init(voice: String, secondaryVoice: String? = nil, rate: Int = 50, pitch: Int = 50, volume: Int = 50,
                rateBoost: Bool = false) {
        self.voice = voice
        self.secondaryVoice = secondaryVoice
        self.rate = rate
        self.pitch = pitch
        self.volume = volume
        self.rateBoost = rateBoost
    }

    /// The voice settings of the app's own speech.
    public init(settings: FasihSettings) {
        self.init(voice: settings.voice, secondaryVoice: settings.secondaryVoice, rate: settings.rate, pitch: settings.pitch,
                  volume: settings.volume, rateBoost: settings.rateBoost)
    }
}

public enum ConversionError: Error, Equatable {
    /// No engine could be started (the voice files could not be read, or memory ran out).
    case voiceUnavailable
    /// The voice stopped producing sound in the middle of a piece (`stall` in Fasih 2.2).
    case voiceStopped(piece: Int)
    /// The text has nothing to read.
    case noText
    /// The text was read, but nothing was heard (only symbols that are not read).
    case noSpeech
    case cancelled
}

/// Fasih's own voices (RHVoice: compact and premium) and the Phonon voices (2.23), each renderer an engine of its own
/// with the app's text pipeline (shared: its models are read-only and its caches locked) and the user's pronunciation
/// dictionary. The Phonon voices are the conversion's own (`ConversionPhononVoices`), shared by every engine: an Arabic
/// one as the voice, another as the voice for other languages, spoken by the engine as in the app's speech.
public final class EngineRendererFactory: PieceRendererFactory, @unchecked Sendable {
    public let sampleRate = 24000
    public let voice: ConversionVoice
    public let isPremium: Bool
    /// The conversion's Phonon voices, which every worker's engine speaks through.
    public let phonon: ConversionPhononVoices
    /// The Phonon models the conversion speaks with: the voice's and the secondary voice's, when they are Phonon voices.
    public let phononModels: [String]
    /// Whether the voice is a Phonon voice: it then reads nearly all the text, its model speaking for one worker at a time.
    public let phononReadsTheText: Bool
    private let options: SpeakOptions
    private let resourcePaths: [String]
    private let pipeline: ArabicPipeline
    /// The neural vocoder chosen (2.2), for an English neural voice chosen as the secondary voice.
    private let neuralVocoder: String?
    private let fallbackLock = NSLock()
    private var fellBack: (voice: String, standIn: String)?

    /// The voice chosen when it could not start in this conversion (a Phonon voice whose model does not load), and the
    /// voice that read instead (the engine's fallback, Aseel first): for the app to say. Nil when it spoke.
    public var fallback: (voice: String, standIn: String)? {
        fallbackLock.lock()
        defer { fallbackLock.unlock() }
        return fellBack
    }

    /// `settings`: the app's settings, for what the window does not choose (the diacritizer, reading options, voice
    /// quality, the piece limit, the Phonon settings). Reads the voice library: call it off the main thread.
    /// `additionalVoices`: voice folders outside the library (tests and measurements), and whether the voice is premium
    /// when the library does not have it. `phonon`: the Phonon voices to speak with (tests); nil: the app's, on the
    /// Neural Engine, with `settings`' Phonon settings.
    public init(voice: ConversionVoice, settings: FasihSettings, additionalVoices: [String] = [], premium: Bool? = nil,
                phonon: ConversionPhononVoices? = nil) {
        self.voice = voice
        var o = settings.speakOptions(forSystem: false)
        o.secondaryVoice = voice.secondaryVoice
        o.params = .nvda(rate: voice.rate, pitch: voice.pitch, volume: voice.volume, rateBoost: voice.rateBoost)
        options = o
        isPremium = premium ?? VoiceLibrary.shared.allVoices.first { $0.name == voice.voice }?.isPremium ?? false
        resourcePaths = VoiceLibrary.shared.resourcePaths(quality: settings.engineQuality) + additionalVoices
        neuralVocoder = settings.neuralVocoder
        let phonon = phonon ?? ConversionPhononVoices(settings: settings)
        self.phonon = phonon
        phononModels = phonon.models(voice: voice.voice, secondaryVoice: voice.secondaryVoice)
        phononReadsTheText = phonon.isMainVoice(voice.voice)
        pipeline = SynthesisHost.shared.textPipeline()
        let dict = PronunciationDictionary.shared
        pipeline.setUserDictionary(dict.entries.map { ($0.original, $0.replacement) }, stamp: dict.stamp)
    }

    public var maximumWorkers: Int {
        ConversionWorkers.recommended(premium: isPremium, phononModels: phononModels.count, phononMain: phononReadsTheText)
    }

    public func makeRenderer() throws -> PieceRenderer {
        guard let engine = SpeechEngine(dataPath: FasihPaths.shared.engineData.path, resourcePaths: resourcePaths, pipeline: pipeline)
        else { throw ConversionError.voiceUnavailable }
        // 2.2: an English neural voice chosen as the secondary voice reads the Latin text, as in the app's own speech;
        // each worker has its own (they share the mapped weights)
        let vocoder = neuralVocoder
        engine.neuralVoices = NeuralHost(systemVoiceOnly: false, vocoder: { vocoder })
        // 2.23: the Phonon voices, one provider for every worker (a model speaks for one worker at a time)
        engine.phononVoices = phonon
        // a downloaded voice that cannot start is read by another, said in the log (never the text) and to the app
        engine.report = { Diagnostics.error(.convert, $0) }
        engine.voiceFellBack = { [weak self] voice, standIn in
            guard let self else { return }
            fallbackLock.lock()
            if fellBack == nil { fellBack = (voice, standIn) }
            fallbackLock.unlock()
        }
        // the voice chosen (one of Fasih's, or a Phonon voice), or the add-on's fallback when it is no longer installed
        var primary = voice.voice
        if !engine.voices.contains(where: { $0.name == primary }) && !phononReadsTheText {
            let arabic = engine.arabicVoices.map(\.name)
            guard let fallback = ["Aseel", "Riad", "Jamal"].first(where: arabic.contains) ?? arabic.first else {
                throw ConversionError.voiceUnavailable
            }
            primary = fallback
        }
        var o = options
        o.arabicVoice = primary
        return EngineRenderer(engine: engine, primary: primary, options: o)
    }
}

/// One engine: a piece is one utterance, through Fasih's driver logic and output stage, as the app speaks it.
final class EngineRenderer: PieceRenderer {
    let engine: SpeechEngine
    let primary: String
    let options: SpeakOptions

    init(engine: SpeechEngine, primary: String, options: SpeakOptions) {
        self.engine = engine
        self.primary = primary
        self.options = options
    }

    func render(_ text: String, cancel: CancelToken, output: (UnsafeBufferPointer<Int16>) -> Void) throws {
        withoutActuallyEscaping(output) { output in
            engine.speak(SpeechSequence(text: text), primary: primary, options: options, sink: Sink(output), cancel: cancel)
        }
    }

    private final class Sink: SpeechSink {
        let output: (UnsafeBufferPointer<Int16>) -> Void
        init(_ output: @escaping (UnsafeBufferPointer<Int16>) -> Void) { self.output = output }
        func write(_ samples: [Int16]) { samples.withUnsafeBufferPointer(output) }
        func mark(_ name: String) {}
    }
}

/// How many voices speak at once.
public enum ConversionWorkers {
    /// Mac: the processor's cores less one (left for the app and VoiceOver), at most 6, as Fasih 2.2 does. iPhone and
    /// iPad: two where the memory the app may still use allows it, else one (`iOSWorkers`).
    ///
    /// 2.23: a Phonon model speaks for one worker at a time (`ConversionPhononVoices`: the Neural Engine is one device).
    /// With a Phonon voice as the voice, it reads nearly all the text: two workers keep it busy (one speaks while the
    /// other prepares its next sentence or speaks Latin text with Fasih's voice), and more would only wait their turn.
    /// With a Phonon voice for other languages only, Fasih's voice reads the Arabic on every worker as before.
    /// `phononModels`: the Phonon models the conversion opens, whose memory (`phononModelMB` each) iPhone and iPad keep
    /// free before a second worker.
    public static func recommended(premium: Bool, phononModels: Int = 0, phononMain: Bool = false) -> Int {
        #if os(macOS)
        let n = max(1, min(6, ProcessInfo.processInfo.activeProcessorCount - 1))
        #else
        let n = iOSWorkers(premium: premium, cores: ProcessInfo.processInfo.activeProcessorCount,
                           available: UInt64(os_proc_available_memory()), phononModels: phononModels)
        #endif
        return phononMain ? min(n, phononMainWorkers) : n
    }

    /// Two engines need two performance cores' worth of work to gain from (every device iOS 18 runs on has them), and
    /// the memory for both with room to spare; one otherwise. A conversion takes about `workerMB` more per engine
    /// at its peak (see `ConversionBenchmark`, measured on a Mac: a compact voice's engine holds its own copy of the
    /// voice, about 21 MB, beyond its working buffers; a premium voice's unit table and recordings are mapped from the
    /// file and shared by every engine, about 5 MB each), each Phonon model it opens `phononModelMB` (2.23), and the
    /// rest of the app must keep `marginMB`.
    public static func iOSWorkers(premium: Bool, cores: Int, available: UInt64, phononModels: Int = 0) -> Int {
        let mb: UInt64 = 1 << 20
        let need = UInt64(2 * (premium ? premiumWorkerMB : compactWorkerMB) + phononModels * phononModelMB + marginMB) * mb
        return cores >= 4 && available >= need ? 2 : 1
    }

    public static let compactWorkerMB = 60
    public static let premiumWorkerMB = 40
    public static let marginMB = 300
    /// A Phonon model open on the Neural Engine, at its peak (about 100 to 130 MB; upstream counts 150 MB a voice
    /// converting text, with room to spare).
    public static let phononModelMB = 150
    /// Workers with a Phonon voice as the voice.
    public static let phononMainWorkers = 2
}
