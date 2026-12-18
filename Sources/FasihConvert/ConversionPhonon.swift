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
/// The Neural Engine is one device, and a model is not reentrant: two workers speaking with one model would only take
/// turns on it, and a second copy of it would cost its memory for nothing. So a model speaks for one worker at a time,
/// the others waiting their turn in the order they asked; meanwhile they prepare their next sentence (Fasih's text
/// pipeline) or speak with Fasih's own voices (`ConversionWorkers`).
///
/// A voice never measured (`PhononHost.calibrate`) is measured before it first speaks in a conversion, so the whole file
/// sounds alike (the app's speech measures it in the background after its first sentences instead), and saved for the
/// app's speech and the speech extension.
public final class ConversionPhononVoices: NeuralVoiceProvider, @unchecked Sendable {
    public let host: PhononHost
    private let lock = NSLock()
    private var turns: [String: Turns] = [:]
    private var measured: Set<String> = []

    /// `computeUnit`: where the models run (the Neural Engine in the app; a model silent on the CPU is moved there by the
    /// host). `reading`: the Phonon settings the conversion reads with (its final vowels and variation).
    public init(store: PhononStore, computeUnit: PhononComputeUnit = .neuralEngine, reading: PhononReading) {
        host = PhononHost(store: store, computeUnit: computeUnit, calibrates: false, maxOpenModels: 2, reading: { reading })
    }

    /// The app's Phonon voices, with the app's Phonon settings.
    public convenience init(settings: FasihSettings) {
        self.init(store: PhononStore(folder: FasihPaths.shared.phononVoices),
                  reading: PhononReading(finalVowels: settings.phononFinalVowels, variation: settings.phononVariation))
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

    /// Opens the voice's model and sets the voice (measured first when it never was), in its model's turn.
    public func start(_ voice: String) throws {
        guard let info = host.voice(voice) else { throw PhononError.notInstalled(voice) }
        _ = try turn(info.model).take(unless: { false }) {
            measureIfNeeded(info)
            try host.start(voice)
        }
    }

    public func speak(_ text: String, voice: String, rate: Int, pitch: Int, volume: Int, rateBoost: Bool, sampleRate: Int,
                      pieceLimit: Int, shouldStop: () -> Bool, audio: (UnsafeBufferPointer<Int16>) -> Void) throws {
        guard let model = PhononVoiceInfo.parse(voice)?.model else { throw PhononError.notInstalled(voice) }
        _ = try turn(model).take(unless: shouldStop) {
            try host.speak(text, voice: voice, rate: rate, pitch: pitch, volume: volume, rateBoost: rateBoost,
                           sampleRate: sampleRate, pieceLimit: pieceLimit, shouldStop: shouldStop, audio: audio)
        }
    }

    // MARK: - turns and calibration

    private func turn(_ model: String) -> Turns {
        lock.lock()
        defer { lock.unlock() }
        if let t = turns[model] { return t }
        let t = Turns()
        turns[model] = t
        return t
    }

    /// Measures a voice that has no calibration, once a conversion (its model's turn held). A voice that cannot be
    /// measured speaks as it is (the neutral calibration), as in the app.
    private func measureIfNeeded(_ info: PhononVoiceInfo) {
        lock.lock()
        let first = measured.insert(info.id).inserted
        lock.unlock()
        guard first, host.store.calibrations.calibration(of: info.id) == nil else { return }
        do {
            let c = try PhononHost.calibrate(info, store: host.store)
            Diagnostics.log(.convert, "Phonon voice \(info.id) measured: gain \(c.gainDB) dB, pace \(c.pace), tone \(c.eq)")
        } catch {
            Diagnostics.error(.convert, "Phonon voice \(info.id) could not be measured: \(Diagnostics.describe(error))")
        }
    }

    /// One model's turns: one caller at a time, in the order they asked; a caller that is stopped while it waits leaves
    /// the line.
    final class Turns: @unchecked Sendable {
        private let cond = NSCondition()
        private var line: [UInt64] = []
        private var issued: UInt64 = 0
        private var busy = false

        /// Runs `body` in this caller's turn, or returns nil without running it when `stop` becomes true first.
        func take<T>(unless stop: () -> Bool, _ body: () throws -> T) rethrows -> T? {
            cond.lock()
            let me = issued
            issued += 1
            line.append(me)
            while busy || line.first != me {
                if stop() {
                    line.removeAll { $0 == me }
                    cond.broadcast()
                    cond.unlock()
                    return nil
                }
                cond.wait(until: Date().addingTimeInterval(0.1))
            }
            line.removeFirst()
            busy = true
            cond.unlock()
            defer {
                cond.lock()
                busy = false
                cond.broadcast()
                cond.unlock()
            }
            return try body()
        }

        /// Callers waiting their turn (tests).
        var waiting: Int {
            cond.lock()
            defer { cond.unlock() }
            return line.count
        }
    }
}
