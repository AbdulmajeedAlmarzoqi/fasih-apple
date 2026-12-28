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
    /// when the piece is done, or soon after `cancel` is set. Throws when the voice could not say all of it (3.0: the
    /// piece is then tried again, and what cannot be said is left out and told).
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

    /// How much faster than the voice's own rate it speaks (3.0): the pauses chosen are shortened as much.
    public var speed: Double { PhononProsody.speed(rate: rate, rateBoost: rateBoost) }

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
    /// The voice could not say a text (3.0).
    case notSaid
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
    /// Whether the voice is a Phonon voice: it then reads nearly all the text, each copy of its model speaking for one
    /// worker at a time.
    public let phononReadsTheText: Bool
    private let tiny: TinyHost
    /// The copies of the voice's model the conversion may open (`ConversionPhononVoices`): 1 for any other voice.
    public let phononCopies: Int
    private let options: SpeakOptions
    private let resourcePaths: [String]
    private let pipeline: ArabicPipeline
    /// The neural vocoder chosen (2.2), for an English neural voice chosen as the secondary voice.
    private let neuralVocoder: String?
    private let neuralSound: NeuralSound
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
        o.forAudioFile = true
        o.params = .nvda(rate: voice.rate, pitch: voice.pitch, volume: voice.volume, rateBoost: voice.rateBoost)
        options = o
        isPremium = premium ?? VoiceLibrary.shared.allVoices.first { $0.name == voice.voice }?.isPremium ?? false
        resourcePaths = VoiceLibrary.shared.resourcePaths(quality: settings.engineQuality) + additionalVoices
        neuralVocoder = settings.neuralVocoder
        neuralSound = settings.forFile.neuralSound
        let phonon = phonon ?? ConversionPhononVoices(settings: settings)
        self.phonon = phonon
        let reading = settings.tinyReading
        tiny = TinyHost(background: true, reading: { reading })
        phononModels = phonon.models(voice: voice.voice, secondaryVoice: voice.secondaryVoice)
        phononReadsTheText = phonon.isMainVoice(voice.voice)
        phononCopies = phononReadsTheText ? phononModels.first.map { phonon.plannedCopies(ofModel: $0) } ?? 1 : 1
        pipeline = SynthesisHost.shared.textPipeline()
        let dict = PronunciationDictionary.shared
        pipeline.setUserDictionary(dict.entries.map { ($0.original, $0.replacement) }, stamp: dict.stamp)
    }

    public var maximumWorkers: Int {
        ConversionWorkers.recommended(premium: isPremium, phononModels: phononModels.count, phononMain: phononReadsTheText,
                                      phononCopies: phononCopies)
    }

    public func makeRenderer() throws -> PieceRenderer {
        let vocoder = neuralVocoder, sound = neuralSound
        return try makeRenderer(neural: NeuralHost(vocoder: { vocoder }, sound: { sound }, skipsFailedPieces: false))
    }

    func makeRenderer(neural: NeuralHost) throws -> PieceRenderer {
        guard let engine = SpeechEngine(dataPath: FasihPaths.shared.engineData.path, resourcePaths: resourcePaths, pipeline: pipeline,
                                        voiceGains: VoiceLibrary.shared.rhVoiceGains,
                                        symbolDirectory: FasihPaths.shared.data.appendingPathComponent("symbols"))
        else { throw ConversionError.voiceUnavailable }
        engine.neuralVoices = neural
        // 2.23: the Phonon voices, one provider for every worker (each copy of a model speaks for one worker at a time)
        engine.phononVoices = phonon
        engine.tinyVoices = tiny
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
        if !engine.voices.contains(where: { $0.name == primary }) && !phononReadsTheText
            && !neural.isArabicVoice(primary) && tiny.language(of: primary) == nil {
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

/// One engine: a piece is one utterance, through Fasih's driver logic and output stage, as the app speaks it. What the
/// engine refuses, which speech marks with a short tone, makes the piece fail (3.0).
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
        var refused = false
        engine.textRefused = { refused = true }
        defer { engine.textRefused = nil }
        withoutActuallyEscaping(output) { output in
            engine.speak(SpeechSequence(text: text), primary: primary, options: options, sink: Sink(output), cancel: cancel)
        }
        if refused { throw ConversionError.notSaid }
    }

    private final class Sink: SpeechSink {
        let output: (UnsafeBufferPointer<Int16>) -> Void
        init(_ output: @escaping (UnsafeBufferPointer<Int16>) -> Void) { self.output = output }
        func write(_ samples: [Int16]) { samples.withUnsafeBufferPointer(output) }
        func mark(_ name: String) {}
    }
}

extension FasihSettings {
    /// The settings as a conversion reads with them: without waiting before speaking, as a file never runs out of sound, so
    /// a long sentence is read as one, not clause by clause.
    var forFile: FasihSettings {
        var s = self
        s.neuralWaitBeforeSpeaking = false
        s.phononWaitBeforeSpeaking = false
        return s
    }
}

/// How many voices speak at once.
public enum ConversionWorkers {
    /// Mac: one for every core of the processor, as many as half the free memory allows (3.0.1, as upstream since 3.0; six at
    /// most before): they give way to everything else then (`priority`), so no core is kept free. iPhone and iPad: two where
    /// the memory the app may still use allows it, else one (`iOSWorkers`).
    ///
    /// 2.23: each copy of a Phonon model speaks for one worker at a time (`ConversionPhononVoices`: on a Mac up to three
    /// copies of a model, the first on the Neural Engine, as the free memory allows; on iPhone and iPad one). With a
    /// Phonon voice as the voice, it reads nearly all the text: a worker more than its copies (`phononCopies`) keeps them
    /// busy (one prepares its next sentence, or speaks Latin text with Fasih's voice, while the others speak), and more
    /// would only wait their turn. With a Phonon voice for other languages only, Fasih's voice reads the Arabic on every
    /// worker as before. `phononModels`: the Phonon models the conversion opens, whose memory (`phononModelMB` each)
    /// iPhone and iPad keep free before a second worker.
    public static func recommended(premium: Bool, phononModels: Int = 0, phononMain: Bool = false, phononCopies: Int = 1) -> Int {
        #if os(macOS)
        let n = macWorkers(premium: premium, cores: ProcessInfo.processInfo.activeProcessorCount, available: availableMemory())
        #else
        let n = iOSWorkers(premium: premium, cores: ProcessInfo.processInfo.activeProcessorCount,
                           available: availableMemory() ?? 0, phononModels: phononModels)
        #endif
        return phononMain ? min(n, max(1, phononCopies) + 1) : n
    }

    static func macWorkers(premium: Bool, cores: Int, available: UInt64?) -> Int {
        guard let available else { return max(1, cores) }
        let each = UInt64(premium ? premiumWorkerMB : compactWorkerMB) << 20
        return max(1, min(cores, Int(available / 2 / each)))
    }

    /// The workers' priority: below what the user does meanwhile when there are as many as the Mac has cores, so VoiceOver,
    /// this app and the others are served first. Measured on an 18-core Mac, 20 minutes of speech against six workers at
    /// the user's priority: 2.6 s instead of 3.3 with a compact voice, 1.3 s instead of 2.2 with a premium one, 3.3 s instead
    /// of 3.9 with a neural one, and a sentence spoken meanwhile starts as soon as before. Fewer workers keep the user's
    /// priority: a Phonon voice's few (a fifth slower below it), a short text's, and an iPhone's or iPad's, which would be
    /// kept to its slower cores.
    static func priority(workers: Int, cores: Int = ProcessInfo.processInfo.activeProcessorCount) -> QualityOfService {
        #if os(macOS)
        return workers >= cores ? .utility : .userInitiated
        #else
        return .userInitiated
        #endif
    }

    /// Two engines need two performance cores' worth of work to gain from (every device iOS 18 runs on has them), and
    /// the memory for both with room to spare; one otherwise. A conversion takes about `workerMB` more per engine
    /// at its peak (see `ConversionBenchmark`, measured on a Mac: a compact voice's engine holds its own copy of the
    /// voice, about 21 MB, beyond its working buffers; a premium voice's unit table and recordings are mapped from the
    /// file and shared by every engine, about 5 MB each), each Phonon model it opens `phononModelMB` (2.23), and the
    /// rest of the app must keep `marginMB`.
    public static func iOSWorkers(premium: Bool, cores: Int, available: UInt64, phononModels: Int = 0) -> Int {
        let need = 2 * (premium ? premiumWorkerMB : compactWorkerMB) + phononModels * phononModelMB
        return cores >= 4 && memoryAllows(extraMB: need, available: available) ? 2 : 1
    }

    /// Whether the memory free allows `extraMB` more with `marginMB` kept for the rest of the app: the check of a second
    /// worker on iPhone and iPad, and of a copy more of a Phonon model on a Mac (2.23). Memory that cannot be told allows.
    public static func memoryAllows(extraMB: Int, available: UInt64? = availableMemory()) -> Bool {
        guard let available else { return true }
        return available >= UInt64(max(0, extraMB) + marginMB) << 20
    }

    /// The memory free for the app: on iPhone and iPad what it may still use (`os_proc_available_memory`); on a Mac the
    /// pages free, inactive, speculative and purgeable (upstream: the memory available to programs). Nil when it cannot
    /// be told.
    public static func availableMemory() -> UInt64? {
        #if os(macOS)
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(machHost, HOST_VM_INFO64, $0, &count) }
        }
        guard kr == KERN_SUCCESS else { return nil }
        let pages = UInt64(stats.free_count) + UInt64(stats.inactive_count) + UInt64(stats.speculative_count)
            + UInt64(stats.purgeable_count)
        return pages * UInt64(getpagesize())
        #else
        return UInt64(os_proc_available_memory())
        #endif
    }

    #if os(macOS)
    private static let machHost = mach_host_self()
    #endif

    public static let compactWorkerMB = 60
    public static let premiumWorkerMB = 40
    public static let marginMB = 300
    /// A Phonon model open on the Neural Engine, at its peak (about 100 to 130 MB; upstream counts 150 MB a voice
    /// converting text, with room to spare).
    public static let phononModelMB = 150
    /// A copy more of a Phonon model on the CPU, on a Mac (measured: 35 to 50 MB).
    public static let phononCopyMB = 50
}
