import CNeural
import Foundation

/// One request to a voice, as upstream's neural_host takes it.
public struct NeuralParameters: Equatable, Sendable {
    /// The model's own speed (1 = its natural pace; at most `NeuralSound.maximumPace`).
    public var pace: Float = 1
    public var speaker: Int32 = 0
    /// The pitch (1 = the voice's own), by Sonic, the same for every model (3.0).
    public var pitchMultiplier: Float = 1
    public var pitchOffset: Float = 0
    /// The vocoder's denoiser (`NeuralSound.denoise`).
    public var denoise: Float = 0.025
    /// Linear gain: the speaker's measured gain times the volume (`NeuralSpeaker` computes it).
    public var gain: Float = 1
    /// The speed-up above the model's pace (Sonic): used above 1.01, and at most 8.
    public var tempo: Float = 1
    /// nil: the vocoder's own rate (22050 or 44100); otherwise the sound is resampled (the extension's 24000).
    public var outputRate: Int?
    /// Heard only once all of it is made (`NeuralSound.waitBeforeSpeaking`).
    public var waitsForTheWhole = false
    /// Tests only: the vocoder made this many times slower (upstream's FASIH_NEURAL_SLOW), to check the hold-back.
    public var testSlowdown: Float = 0

    public init() {}

    var c: fn_params {
        fn_params(pace: pace, speaker: speaker, pitch_mul: pitchMultiplier, pitch_add: pitchOffset, denoise: denoise,
                  gain: gain, tempo: tempo, out_rate: Int32(outputRate ?? 0), whole: waitsForTheWhole ? 1 : 0, slow: testSlowdown)
    }
}

/// The neural voices' own settings (Fasih 3.0's "Neural voice settings"): how much of the vocoder's faint noise is taken
/// out, how fast the model itself may speak, and whether it waits before speaking.
public struct NeuralSound: Equatable, Sendable {
    /// 0...100: 0, the default here, keeps the vocoder's faint hiss and buzz, the most natural; high values take it out and
    /// make the voice flatter. 10 is what upstream starts with, and what Fasih always used before the setting (a strength of
    /// 0.025).
    public var noiseReduction: Int
    /// The fastest the model itself speaks, in tenths (15: 1.5x); Sonic makes the rest of the speed. A model that speaks
    /// faster sounds more natural, but slurs sooner.
    public var maximumPaceTenths: Int
    /// "Wait before speaking": a long sentence goes clause by clause (`NeuralArabic.clauses`), each heard only once all of it
    /// is made, so speech never breaks inside one. Off by default here, on upstream: measured on an iPhone 15 Pro Max, the
    /// sound was never late (86 texts in VoiceOver), and speech starts sooner, in about 27 ms.
    public var waitBeforeSpeaking: Bool

    public static let noiseReductions = 0...100
    public static let maximumPaces = 10...20
    public static let defaultNoiseReduction = 0
    public static let defaultMaximumPaceTenths = 15
    /// The vocoder's strength at 100: past it Vocos takes away from the voice itself.
    static let fullStrength = 0.25
    /// Measured upstream on Khaled and Mixer: each 1.0 of strength takes about this much loudness (dB) away.
    static let loudnessTaken = 14.3

    public init(noiseReduction: Int = defaultNoiseReduction, maximumPaceTenths: Int = defaultMaximumPaceTenths,
                waitBeforeSpeaking: Bool = false) {
        self.waitBeforeSpeaking = waitBeforeSpeaking
        self.noiseReduction = min(Self.noiseReductions.upperBound, max(Self.noiseReductions.lowerBound, noiseReduction))
        self.maximumPaceTenths = min(Self.maximumPaces.upperBound, max(Self.maximumPaces.lowerBound, maximumPaceTenths))
    }

    public var maximumPace: Double { Double(maximumPaceTenths) / 10 }

    /// `denoise_strength`: the vocoder's strength, and the gain that keeps the loudness where it was.
    public var denoise: (strength: Double, gain: Double) {
        let d = Self.fullStrength * Double(noiseReduction) / 100
        return (d, pow(10, Self.loudnessTaken * (d - 0.025) / 20))
    }
}

/// Fasih 2.2's mapping of its 0...100 settings to a neural voice (upstream's `Engine.params`). The speed is that of
/// Fasih's other voices at the same rate: 2^((rate - 50) / 50), and Rate boost makes it 2.3x faster again. The model's own
/// pace goes up to 1.5x, or what the user chose (`NeuralSound`; it slurs beyond), the rest is Sonic's, which keeps the pitch
/// and the voice.
public enum NeuralProsody {
    public static let rateBoost = 2.3
    /// A model without measured gains.
    public static let defaultGainDB = -7.0

    /// `paceScale`: the model's speed at pace 1 against Fasih's voices of its language (`NeuralItem.paceScale`).
    public static func parameters(rate: Int, pitch: Int, volume: Int, rateBoost boost: Bool = false, paceScale: Double = 1,
                                  maximumPace: Double = NeuralSound().maximumPace)
        -> (pace: Double, tempo: Double, pitchMultiplier: Double, gain: Double) {
        var speed = pow(2.0, Double(rate - 50) / 50.0)
        if boost { speed *= rateBoost }
        speed *= paceScale
        let pace = min(speed, maximumPace)
        let tempo = speed / pace
        let pitchMul = pow(2.0, Double(pitch - 50) / 120.0)
        return (pace, tempo, pitchMul, volumeGain(volume))
    }

    /// `volume_gain` (Fasih 2.22, PR #11 by a2hsh): Fasih's 0...100 volume as a linear gain, 1 at 50, on the curve
    /// Fasih's RHVoice voices follow, so a neural voice stays level with them at every volume, not only at 50. Measured
    /// upstream through the driver (integrated LUFS against volume 50 on Riad, Aseel, Samar Premium and Jenny): -12.1 dB
    /// at 0, -8.0 at 10, -4.1 at 25, +3.5 at 75, +6.0 at 100, which is 0.25 + 0.015 × volume below 50 and volume / 50
    /// above. (The app gives a neural voice only 50 and above: softer is applied to the finished sound on Apple's scale,
    /// as for every voice.)
    public static func volumeGain(_ volume: Int) -> Double {
        let v = Double(min(100, max(0, volume)))
        return v < 50 ? 0.25 + 0.015 * v : v / 50
    }
}

/// What one request took.
public struct NeuralStats: Equatable, Sendable {
    public var acousticSeconds = 0.0
    public var vocoderSeconds = 0.0
    /// From the call to the first sound given; nil when none was.
    public var firstAudioSeconds: Double?
    public var totalSeconds = 0.0
    public var frames = 0
    public var samples = 0
    /// Ended early: asked to stop.
    public var stopped = false
}

/// An acoustic model and a vocoder, loaded (CNeural's `fn_voice`): token ids in, 16-bit mono sound out, block by
/// block. Opening one takes a millisecond or two with prepared models, whose weights are used where they lie in the
/// mapped files (clean memory the system does not count against the process); unprepared .onnx files also open,
/// their weights copied into memory. Requests are serialized: one at a time per voice (each thread its own voice to
/// run several at once: they share the mapped weights).
public final class NeuralVoice: @unchecked Sendable {
    private let handle: OpaquePointer
    private let lock = NSLock()
    /// The vocoder's sample rate.
    public let sampleRate: Int

    public init(model: URL, vocoder: URL, hop: Int, sampleRate: Int) throws {
        var err = [CChar](repeating: 0, count: 512)
        guard let h = fn_voice_open(model.path, vocoder.path, Int32(hop), Int32(sampleRate), &err, err.count) else {
            throw NeuralError.model(String(cString: err))
        }
        handle = h
        self.sampleRate = sampleRate
    }

    deinit { fn_voice_close(handle) }

    /// Bytes of weights used in place (mapped) and copied into memory.
    public var weights: (mapped: UInt64, copied: UInt64) {
        var m: UInt64 = 0, c: UInt64 = 0
        fn_voice_weights(handle, &m, &c)
        return (m, c)
    }

    /// Runs both models once on a short input, so the first sentence does not wait for their weights to be read from
    /// storage (about 10 ms on a Mac with Mixer and Vocos).
    public func warmUp() throws {
        lock.lock()
        defer { lock.unlock() }
        guard fn_voice_warm(handle) == 0 else { throw NeuralError.model(String(cString: fn_voice_error(handle))) }
    }

    private final class Context {
        let audio: (UnsafeBufferPointer<Int16>) -> Void
        let stop: () -> Bool
        init(audio: @escaping (UnsafeBufferPointer<Int16>) -> Void, stop: @escaping () -> Bool) {
            self.audio = audio
            self.stop = stop
        }
    }

    /// Speaks token ids, giving the sound to `audio` as it is made (on the caller's thread). `shouldStop` is asked
    /// before every block; a stop ends the request with what was already given. Throws when a model fails.
    @discardableResult
    public func speak(ids: [Int64], parameters: NeuralParameters, shouldStop: () -> Bool = { false },
                      audio: (UnsafeBufferPointer<Int16>) -> Void) throws -> NeuralStats {
        guard !ids.isEmpty else { return NeuralStats() }
        lock.lock()
        defer { lock.unlock() }
        var p = parameters.c
        var st = fn_stats()
        let rc: Int32 = withoutActuallyEscaping(audio) { audio in
            withoutActuallyEscaping(shouldStop) { stop in
                let box = Context(audio: audio, stop: stop)
                return withExtendedLifetime(box) {
                    let ctx = Unmanaged.passUnretained(box).toOpaque()
                    return ids.withUnsafeBufferPointer { ip in
                        fn_voice_speak(handle, ip.baseAddress, Int32(ip.count), &p, { ctx, samples, count in
                            let b = Unmanaged<Context>.fromOpaque(ctx!).takeUnretainedValue()
                            b.audio(UnsafeBufferPointer(start: samples, count: Int(count)))
                            return 0
                        }, { ctx in
                            Unmanaged<Context>.fromOpaque(ctx!).takeUnretainedValue().stop() ? 1 : 0
                        }, ctx, &st)
                    }
                }
            }
        }
        if rc < 0 { throw NeuralError.model(String(cString: fn_voice_error(handle))) }
        return NeuralStats(acousticSeconds: st.acoustic_seconds, vocoderSeconds: st.vocoder_seconds,
                           firstAudioSeconds: st.first_audio_seconds >= 0 ? st.first_audio_seconds : nil,
                           totalSeconds: st.total_seconds, frames: Int(st.frames), samples: Int(st.samples), stopped: rc == 1)
    }

    /// The acoustic model alone: a mel spectrogram [80][frames], row by row. For tests and comparisons.
    public func mel(ids: [Int64], parameters: NeuralParameters) throws -> (mel: [Float], frames: Int) {
        lock.lock()
        defer { lock.unlock() }
        var p = parameters.c
        var out: UnsafeMutablePointer<Float>?
        var frames: Int64 = 0
        let rc = ids.withUnsafeBufferPointer { fn_voice_mel(handle, $0.baseAddress, Int32($0.count), &p, &out, &frames) }
        guard rc == 0, let out else { throw NeuralError.model(String(cString: fn_voice_error(handle))) }
        defer { fn_free(out) }
        return (Array(UnsafeBufferPointer(start: out, count: 80 * Int(frames))), Int(frames))
    }

    /// The vocoder alone on a mel [80][frames]: its samples, before gain, trim and limiter.
    public func vocode(mel: [Float], frames: Int, denoise: Float = 0.025) throws -> [Float] {
        lock.lock()
        defer { lock.unlock() }
        var out: UnsafeMutablePointer<Float>?
        var count: Int64 = 0
        let rc = mel.withUnsafeBufferPointer { fn_voice_vocode(handle, $0.baseAddress, Int64(frames), denoise, &out, &count) }
        guard rc == 0, let out else { throw NeuralError.model(String(cString: fn_voice_error(handle))) }
        defer { fn_free(out) }
        return Array(UnsafeBufferPointer(start: out, count: Int(count)))
    }
}

/// A streaming resampler (CNeural's windowed sinc, Kaiser window, about 80 dB): for sound made at another rate.
public final class NeuralResampler {
    private let handle: OpaquePointer
    public let inputRate: Int, outputRate: Int

    public init?(from inputRate: Int, to outputRate: Int) {
        guard let h = fn_resampler_new(Int32(inputRate), Int32(outputRate)) else { return nil }
        handle = h
        self.inputRate = inputRate
        self.outputRate = outputRate
    }

    deinit { fn_resampler_free(handle) }

    public func reset() { fn_resampler_reset(handle) }

    /// Float samples in, float samples out; `flush` at the end of the input gives the last ones.
    public func process(_ input: [Float], flush: Bool = false) -> [Float] {
        let cap = Int(fn_resampler_max_out(handle, Int64(input.count)))
        var out = [Float](repeating: 0, count: max(cap, 1))
        let n = input.withUnsafeBufferPointer { ip in
            out.withUnsafeMutableBufferPointer { op in
                fn_resampler_run(handle, ip.baseAddress, Int64(ip.count), op.baseAddress, Int64(cap), flush ? 1 : 0)
            }
        }
        out.removeLast(out.count - Int(n))
        return out
    }
}
