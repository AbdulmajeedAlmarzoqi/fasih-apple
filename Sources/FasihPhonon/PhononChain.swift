import CPhonon
import Foundation

/// The sound chain of one Phonon voice (CPhonon, the port of upstream's phonon_host.c, the same sample for sample):
/// pitch, speed (Sonic, as Fasih's own voices), silence, tone, level, the hold-back and the early stop, applied to each
/// frame the model makes. Not safe to
/// use from two threads at once.
public final class PhononChain: @unchecked Sendable {
    private let chain: OpaquePointer
    private var clock: ClockBox?

    public init() {
        chain = fp_chain_new()
    }

    deinit {
        fp_chain_free(chain)
    }

    /// Tests only: the time the hold-back reads, in seconds (read once when a request begins, then once a frame, and
    /// once more for the timing log's line when the sound starts).
    public func setClock(_ clock: @escaping () -> Double) {
        let box = ClockBox(clock)
        self.clock = box
        fp_chain_set_clock(chain, { ctx in Unmanaged<ClockBox>.fromOpaque(ctx!).takeUnretainedValue().now() },
                           Unmanaged.passUnretained(box).toOpaque())
    }

    /// Upstream's 'H' (2.23): true (upstream's host until it is told, and a new chain's), a request's sound waits until
    /// this device can keep up with the rest of it, so the speech never breaks; false, its first sound goes as soon as
    /// it is made (FasihSettings' `phononWaitBeforeSpeaking` off, the default, as upstream's `smooth_start`).
    public var hold: Bool {
        get { fp_chain_hold(chain) != 0 }
        set { fp_chain_set_hold(chain, newValue ? 1 : 0) }
    }

    private final class ClockBox {
        let now: () -> Double
        init(_ now: @escaping () -> Double) { self.now = now }
    }

    private final class AudioBox {
        let audio: (UnsafeBufferPointer<Int16>) -> Bool
        init(_ audio: @escaping (UnsafeBufferPointer<Int16>) -> Bool) { self.audio = audio }
    }

    private final class LogBox {
        let log: (String) -> Void
        init(_ log: @escaping (String) -> Void) { self.log = log }
    }

    /// How a request through the chain ended.
    public enum End: Equatable, Sendable {
        /// The model finished, or was stopped at the early stop: the sound is complete.
        case done
        /// Stopped (`shouldStop`, or `audio` returned false): what was held back is dropped.
        case stopped
        /// Nothing left to say once the model normalized the text.
        case nothingToSay
        /// The model made only silence for `silentFrames` frames: stopped there (a model that cannot speak on this
        /// compute unit: Gradium's Italian model on the CPU makes silence up to its frame limit).
        case silent
    }

    /// How many frames of silence alone a request is given before it is taken as a model that cannot speak: 1.6 s, far
    /// more than the half second at most a model is silent before it speaks.
    public static let silentFrames = 20

    /// One request, as upstream's host serves an 'S' message (`ahead`: its 'A' before it, seconds of sound given before and
    /// still to be heard: with `hold`, that much less is held back): `text` is given to `model`, each frame goes through the
    /// chain, and the sound reaches `audio` (16-bit, 24 kHz; return false to stop) in blocks, held back at the start
    /// (`hold`). `shouldStop` is asked before every frame, as the host looks for a stop. `log` hears the timing log's
    /// lines (upstream's FASIH_PROFILE_FILE: when the sound starts and why, what the request took; never the text).
    /// Throws when the parameters are out of range or the model fails; what was held back is then dropped, as upstream
    /// drops it.
    public func run(_ text: String, request: PhononRequest, ahead: Double = 0, shouldStop: () -> Bool = { false },
                    silentFrames: Int = PhononChain.silentFrames, log: ((String) -> Void)? = nil,
                    frames: (_ text: String, _ frame: (UnsafeBufferPointer<Float>) -> Bool) throws -> PhononModel.End,
                    audio: (UnsafeBufferPointer<Int16>) -> Bool) throws -> End {
        let logBox = log.map(LogBox.init)
        if let logBox {
            fp_chain_set_log(chain, { ctx, line in
                guard let ctx, let line else { return }
                Unmanaged<LogBox>.fromOpaque(ctx).takeUnretainedValue().log(String(cString: line))
            }, Unmanaged.passUnretained(logBox).toOpaque())
        }
        defer {
            if logBox != nil { fp_chain_set_log(chain, nil, nil) }
            withExtendedLifetime(logBox) {}
        }
        return try withoutActuallyEscaping(audio) { audio in try withoutActuallyEscaping(shouldStop) { shouldStop in
            let box = AudioBox(audio)
            var p = fp_params(tempo: request.tempo, pitch: request.pitch, gain: request.gain,
                              eq_low_db: request.eq.count > 0 ? request.eq[0] : 0,
                              eq_mid_db: request.eq.count > 1 ? request.eq[1] : 0,
                              eq_high_db: request.eq.count > 2 ? request.eq[2] : 0, max_pause: request.maxPause)
            let ctx = Unmanaged.passUnretained(box).toOpaque()
            fp_chain_set_ahead(chain, ahead > 0.05 ? min(ahead, 30) : 0)       // as upstream's driver sends it
            let began = text.withCString { t in
                fp_chain_begin(chain, &p, t, { ctx, samples, count in
                    guard let ctx, let samples, count > 0 else { return 0 }
                    let b = Unmanaged<AudioBox>.fromOpaque(ctx).takeUnretainedValue()
                    return b.audio(UnsafeBufferPointer(start: samples, count: Int(count))) ? 0 : 1
                }, ctx)
            }
            defer { withExtendedLifetime(box) {} }
            guard began == 0 else {
                fp_chain_abort(chain)
                throw PhononError.parameters
            }
            var stopSeen = false, silent = false
            let end: PhononModel.End
            do {
                end = try frames(text) { frame in
                    if shouldStop() {
                        stopSeen = true
                        return false
                    }
                    guard fp_chain_frame(chain, frame.baseAddress, frame.count) != 0 else { return false }
                    if fp_chain_heard(chain) == 0 && fp_chain_frames(chain) >= Int64(silentFrames) {
                        silent = true
                        return false
                    }
                    return true
                }
            } catch {
                if silent {
                    fp_chain_abort(chain)
                    return .silent
                }
                if fp_chain_ended(chain) == 0 {
                    fp_chain_abort(chain)
                    if stopSeen || fp_chain_failed(chain) != 0 { return .stopped }
                    throw error
                }
                // stopped at the early stop: the model may report it as an error; the sound is complete
                fp_chain_finish(chain)
                return fp_chain_failed(chain) != 0 ? .stopped : .done
            }
            if stopSeen || fp_chain_failed(chain) != 0 {
                fp_chain_abort(chain)
                return .stopped
            }
            if silent {
                fp_chain_abort(chain)
                return .silent
            }
            switch end {
            case .nothingToSay:
                fp_chain_abort(chain)
                return .nothingToSay
            case .stopped where fp_chain_ended(chain) == 0:
                fp_chain_abort(chain)
                return .stopped
            default:
                fp_chain_finish(chain)
                return fp_chain_failed(chain) != 0 ? .stopped : .done
            }
        } }
    }

    /// Letters of a text as the hold-back counts them (upstream's `letters`).
    public static func letters(_ text: String) -> Int { Int(text.withCString { fp_letters($0) }) }
}
