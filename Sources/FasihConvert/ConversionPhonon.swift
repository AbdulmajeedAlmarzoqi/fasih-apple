import FasihEngine
import FasihKit
import FasihPhonon
import Foundation

/// The Phonon voices (Fasih 2.23) of one conversion: every worker's engine speaks them through this provider
/// (`SpeechEngine.phononVoices`), as the app's speech does through `PhononHost.shared`. An Arabic Phonon voice is the
/// main voice, one of another language the voice for other languages; both go through the engine exactly as in speech
/// (the pipeline's standard spelling and own diacritics, pieces of at most the user's limit, rate, pitch, volume and
/// rate boost, the voice's calibration), and a voice that cannot start is replaced as the engine replaces it (Aseel for
/// the main voice, Fasih's voice for other languages for a secondary one).
///
/// It has a `PhononHost` of its own, on the Neural Engine, so a conversion never closes or changes the models the app's
/// speech has open, and its models are let go with the conversion: one per role (the main voice's, the secondary
/// voice's), about 100 to 130 MB each.
///
/// A model is not reentrant: one copy speaks for one worker at a time, the others waiting their turn in the order they
/// asked (meanwhile they prepare their next sentence, or speak with Fasih's own voices). The Neural Engine is one device:
/// a second copy there gains little (measured on an M5 Pro: 56x real time with one copy, 74x with two, 77x with four).
/// So on a Mac, as upstream gives each voice converting text a model of its own as far as the cores and the free memory
/// allow, a model has up to `maxCopies` copies when workers wait for it: the first on the Neural Engine, the others on
/// the CPU (one copy on the Neural Engine and two on the CPU: 95x), each about 50 MB more, made only while the free
/// memory allows it (`ConversionWorkers.memoryAllows`). On iPhone and iPad, one copy. A model that is silent on the CPU
/// (Gradium's Italian, `PhononHost.neuralEngineModels`, or any found silent there) has no copy on the CPU.
///
/// A voice never measured (`PhononHost.calibrate`) is measured once, before it first speaks in a conversion, so the
/// whole file sounds alike (the app's speech measures it in the background after its first sentences instead), and saved
/// for the app's speech and the speech extension; every copy speaks with that calibration.
public final class ConversionPhononVoices: NeuralVoiceProvider, @unchecked Sendable {
    public let host: PhononHost
    /// The most copies of one model: 3 on a Mac (the first on the Neural Engine, the others on the CPU), 1 on iPhone and
    /// iPad.
    public let maxCopies: Int
    private let reading: PhononReading
    /// Whether the free memory allows a copy more of a model (its MB given).
    private let memoryAllows: (Int) -> Bool
    private let lock = NSLock()
    /// Models that speak on the Neural Engine only: no copies on the CPU.
    private var neuralEngineOnly: Set<String>
    private var pools: [String: Copies] = [:]
    /// The copies on the CPU, by model and by number (1...).
    private var cpuCopies: [String: [Int: PhononSpeaker]] = [:]
    private let measuring = NSLock()
    private var measured: Set<String> = []

    #if os(macOS)
    public static let defaultMaxCopies = 3
    #else
    public static let defaultMaxCopies = 1
    #endif

    /// `computeUnit`: where the first copy of each model runs (the Neural Engine in the app; a model silent on the CPU is
    /// moved there by the host). `reading`: the Phonon settings the conversion reads with (its final vowels and
    /// variation). `maxCopies`, `neuralEngineOnly` and `memoryAllows`: the copies a model may have (tests).
    public init(store: PhononStore, computeUnit: PhononComputeUnit = .neuralEngine, reading: PhononReading,
                maxCopies: Int = ConversionPhononVoices.defaultMaxCopies,
                neuralEngineOnly: Set<String> = PhononHost.neuralEngineModels,
                memoryAllows: @escaping (Int) -> Bool = { ConversionWorkers.memoryAllows(extraMB: $0) }) {
        host = PhononHost(store: store, computeUnit: computeUnit, calibrates: false, maxOpenModels: 2, logsTiming: false,
                          shortTextBytes: 0, skipsFailedPieces: false, reading: { reading })
        self.reading = reading
        self.maxCopies = max(1, maxCopies)
        self.neuralEngineOnly = neuralEngineOnly
        self.memoryAllows = memoryAllows
    }

    /// The app's Phonon voices, with the app's Phonon settings.
    public convenience init(settings: FasihSettings) {
        var reading = PhononReading(settings: settings)
        reading.firstClauseApart = false        // no one waits for a file's first sound
        self.init(store: PhononStore(folder: FasihPaths.shared.phononVoices), reading: reading)
    }

    /// The voices that can speak in a conversion (installed and compiled; none on an Intel Mac). Arabic ones are main
    /// voices, the others secondary voices.
    public var voices: [PhononVoiceInfo] { host.voices }

    /// The models a conversion with this main voice and secondary voice would open, the main voice's first.
    public func models(voice: String, secondaryVoice: String?) -> [String] {
        var out: [String] = []
        for v in [voice, secondaryVoice ?? ""] {
            if let info = host.voice(v), !out.contains(info.model) { out.append(info.model) }
        }
        return out
    }

    /// Whether `voice` is an Arabic Phonon voice that can speak: a main voice.
    public func isMainVoice(_ voice: String) -> Bool { host.voice(voice)?.isArabic ?? false }

    /// How many copies of a model a conversion may open now: `maxCopies` as far as the free memory allows (1 for a
    /// model that speaks on the Neural Engine only).
    public func plannedCopies(ofModel model: String) -> Int {
        lock.lock()
        let only = neuralEngineOnly.contains(model)
        lock.unlock()
        if only { return 1 }
        var n = 1
        while n < maxCopies && memoryAllows(n * ConversionWorkers.phononCopyMB) { n += 1 }
        return n
    }

    /// The copies of a model open on the CPU (tests and the benchmark).
    public func cpuCopies(ofModel model: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return cpuCopies[model]?.count ?? 0
    }

    // MARK: - NeuralVoiceProvider

    public func language(of voice: String) -> String? { host.language(of: voice) }

    public func secondaryVoices() -> [(voice: String, language: String)] { host.secondaryVoices() }

    public func warm(_ voice: String) {
        do {
            try start(voice)
        } catch {
            Diagnostics.error(.convert, "Phonon voice \(voice) could not start: \(Diagnostics.describe(error))")
        }
    }

    /// Opens a copy of the voice's model and sets the voice (measured first when it never was).
    public func start(_ voice: String) throws {
        guard let info = host.voice(voice) else { throw PhononError.notInstalled(voice) }
        measureIfNeeded(info)
        let temperature = PhononProsody.temperature(variation: reading.variation)
        _ = try withCopy(info, unless: { false }) { copy in
            if let copy {
                try copy.prepare(voice: info.name, language: info.language, temperature: temperature)
            } else {
                try host.start(voice)
            }
        }
    }

    public func speak(_ text: String, voice: String, rate: Int, pitch: Int, volume: Int, rateBoost: Bool, sampleRate: Int,
                      pieceLimit: Int, ends: Bool = true, shouldStop: () -> Bool, audio: (UnsafeBufferPointer<Int16>) -> Void) throws {
        guard let info = host.voice(voice) else { throw PhononError.notInstalled(voice) }
        _ = try withCopy(info, unless: shouldStop) { copy in
            guard let copy else {
                return try host.speak(text, voice: voice, rate: rate, pitch: pitch, volume: volume, rateBoost: rateBoost,
                                      sampleRate: sampleRate, pieceLimit: pieceLimit, ends: ends, shouldStop: shouldStop,
                                      audio: audio)
            }
            // as the host speaks with its own copy
            guard sampleRate == PhononModel.sampleRate else { throw PhononError.parameters }
            let result = try copy.speak(text, voice: info.name, language: info.language, rate: rate, pitch: pitch,
                                        volume: volume, rateBoost: rateBoost, reading: reading,
                                        calibration: host.calibration(of: info), pieceLimit: pieceLimit, ends: ends,
                                        shouldStop: shouldStop, audio: audio)
            if !result.failures.isEmpty {
                // the kind of failure only, never the text
                Diagnostics.error(.convert, "Phonon voice \(voice): \(result.failures.count) of \(result.pieces) pieces "
                    + "failed (\(result.failures.first ?? "-"))")
                throw ConversionError.notSaid
            }
        }
    }

    // MARK: - copies

    private func pool(_ model: String) -> Copies {
        lock.lock()
        defer { lock.unlock() }
        if let p = pools[model] { return p }
        let limit = neuralEngineOnly.contains(model) ? 1 : maxCopies
        let allows = memoryAllows
        let p = Copies(limit: limit) { allows(ConversionWorkers.phononCopyMB) }
        pools[model] = p
        return p
    }

    private enum Outcome<T> {
        case done(T)
        /// A copy on the CPU could not load, or was silent before a sound was given: the first copy speaks instead.
        case useTheFirstCopy
    }

    /// Runs `body` with a copy of the voice's model, in its turn: nil for the first (the host's), else a copy on the CPU
    /// (made when first used). A copy on the CPU that does not load or is silent is let go before anything is heard, and
    /// the model speaks on its first copy only from then on. Returns nil when `stop` came first.
    private func withCopy<T>(_ info: PhononVoiceInfo, unless stop: () -> Bool,
                             _ body: (PhononSpeaker?) throws -> T) throws -> T? {
        let pool = pool(info.model)
        while true {
            let outcome: Outcome<T>? = try pool.take(unless: stop) { index in
                guard index > 0 else { return .done(try body(nil)) }
                let copy: PhononSpeaker
                do {
                    copy = try cpuCopy(info, index)
                } catch {
                    onlyTheFirstCopy(info.model, pool, "could not open a copy on the CPU (\(Diagnostics.describe(error)))")
                    return .useTheFirstCopy
                }
                do {
                    return .done(try body(copy))
                } catch PhononError.silent {
                    onlyTheFirstCopy(info.model, pool, "made no sound on the CPU")
                    return .useTheFirstCopy
                }
            }
            switch outcome {
            case nil: return nil
            case .done(let value)?: return value
            case .useTheFirstCopy?: continue
            }
        }
    }

    private func cpuCopy(_ info: PhononVoiceInfo, _ index: Int) throws -> PhononSpeaker {
        lock.lock()
        let made = cpuCopies[info.model]?[index]
        lock.unlock()
        if let made { return made }
        // only the worker holding this copy's turn makes it
        let copy = try PhononSpeaker(folder: host.store.directory(ofModel: info.model), language: info.language,
                                     computeUnit: .cpu, compile: false)
        lock.lock()
        cpuCopies[info.model, default: [:]][index] = copy
        lock.unlock()
        return copy
    }

    private func onlyTheFirstCopy(_ model: String, _ pool: Copies, _ why: String) {
        lock.lock()
        neuralEngineOnly.insert(model)
        cpuCopies[model] = nil
        lock.unlock()
        pool.keepOnlyTheFirst()
        Diagnostics.error(.convert, "Phonon model \(model) \(why): one copy, on the Neural Engine")
    }

    /// Measures a voice that has no calibration, once a conversion, before any copy speaks with it. A voice that cannot
    /// be measured speaks as it is (the neutral calibration), as in the app.
    private func measureIfNeeded(_ info: PhononVoiceInfo) {
        measuring.lock()
        defer { measuring.unlock() }
        guard measured.insert(info.id).inserted, host.store.calibrations.calibration(of: info.id) == nil else { return }
        do {
            let c = try PhononHost.calibrate(info, store: host.store)
            Diagnostics.log(.convert, "Phonon voice \(info.id) measured: gain \(c.gainDB) dB, pace \(c.pace), tone \(c.eq)")
        } catch {
            Diagnostics.error(.convert, "Phonon voice \(info.id) could not be measured: \(Diagnostics.describe(error))")
        }
    }

    /// The copies of one model and their turns: each copy speaks for one caller at a time; callers take the first copy
    /// free (the first, on the Neural Engine, before the others), in the order they asked. When none is free, one more is
    /// made, up to `limit`, while `mayAdd` allows it; otherwise the caller waits. A caller stopped while it waits leaves
    /// the line.
    final class Copies: @unchecked Sendable {
        private let cond = NSCondition()
        private var line: [UInt64] = []
        private var issued: UInt64 = 0
        private var idle: Set<Int> = [0]
        private var made = 1
        private var limit: Int
        private let mayAdd: () -> Bool

        init(limit: Int, mayAdd: @escaping () -> Bool) {
            self.limit = max(1, limit)
            self.mayAdd = mayAdd
        }

        /// Runs `body` with a copy (0: the first) in this caller's turn, or returns nil without running it when `stop`
        /// becomes true first.
        func take<T>(unless stop: () -> Bool, _ body: (Int) throws -> T) rethrows -> T? {
            cond.lock()
            let me = issued
            issued += 1
            line.append(me)
            var copy: Int?
            while true {
                if line.first == me {
                    if let free = idle.min() {
                        idle.remove(free)
                        copy = free
                    } else if made < limit && mayAdd() {
                        copy = made
                        made += 1
                    }
                }
                if copy != nil { break }
                if stop() {
                    line.removeAll { $0 == me }
                    cond.broadcast()
                    cond.unlock()
                    return nil
                }
                cond.wait(until: Date().addingTimeInterval(0.1))
            }
            line.removeFirst()
            cond.broadcast()            // the next in line may take another copy
            cond.unlock()
            let held = copy!
            defer {
                cond.lock()
                if held < limit { idle.insert(held) }
                cond.broadcast()
                cond.unlock()
            }
            return try body(held)
        }

        /// The first copy only, from now on: the others are let go as they come back.
        func keepOnlyTheFirst() {
            cond.lock()
            limit = 1
            idle = idle.filter { $0 == 0 }
            cond.broadcast()
            cond.unlock()
        }

        /// Callers waiting their turn (tests).
        var waiting: Int {
            cond.lock()
            defer { cond.unlock() }
            return line.count
        }

        /// Copies made so far (tests).
        var count: Int {
            cond.lock()
            defer { cond.unlock() }
            return made
        }
    }
}
