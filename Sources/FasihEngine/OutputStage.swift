import Foundation

/// The add-on's audio path between RHVoice and the sound card, sample for sample:
///
/// 1. `SilenceGate` (the driver's `AudioPlayer._gate` / `_tail`): every engine message starts
///    with about 40 ms of silence and ends with about 130 ms. The leading part is dropped
///    (8 ms kept before the first sound), silence inside the message is held back until more
///    speech comes, and at the end only 60 ms of it is kept (15 ms between the parts of one
///    utterance, such as an Arabic part and an English part).
/// 2. `OutputStage` (`loudness.py`): a DC/rumble high-pass (PlanetBlindTech's), +6 dB make-up
///    gain and a look-ahead limiter (2 ms look-ahead, about 60 ms release) that turns the gain
///    down smoothly on the loudest peaks instead of clipping; and, when "Start speaking without
///    leading silence" is on, 2 ms before an utterance's first sound (5 ms for audio files).
public final class SilenceGate {
    static let threshold: Int16 = 50

    private(set) var lead = true
    private var held: [Int16] = []
    /// Whether the current message is the last of its utterance (more tail is kept).
    public var final = true
    public let sampleRate: Int

    public init(sampleRate: Int) { self.sampleRate = sampleRate }

    /// `on_new_message`.
    public func newMessage(final: Bool) {
        lead = true
        held = []
        self.final = final
    }

    /// `_gate`: one chunk as the engine delivered it; returns what may be played now.
    public func process(_ a: [Int16]) -> [Int16] {
        if a.isEmpty { return [] }
        let th = Self.threshold
        let quiet = a.max()! < th && a.min()! > -th
        if lead {
            if quiet { return [] }
            let first = a.firstIndex { $0 >= th || $0 <= -th }!
            let i = max(0, first - sampleRate / 125)  // keep 8 ms before the first sound
            lead = false
            return Array(a[i...])
        }
        if quiet {
            held += a
            return []
        }
        if held.isEmpty { return a }
        let out = held + a
        held = []
        return out
    }

    /// Samples of silence held back until a sound follows.
    public var heldCount: Int { held.count }

    /// `on_index`: silence held back is released with a bookmark, to keep pauses in step.
    public func releaseHeld() -> [Int16] {
        guard !held.isEmpty, !lead else { return [] }
        defer { held = [] }
        return held
    }

    /// Milliseconds of a message's final silence kept when another message follows.
    static let keptBetweenMessages = 15

    /// `_tail`: what is kept of the silence that ended the message.
    public func tail() -> [Int16] {
        let keep = sampleRate * (final ? 60 : Self.keptBetweenMessages) / 1000
        defer { held = [] }
        return Array(held.prefix(keep))
    }
}

/// Port of `loudness.Output` (see `SilenceGate` for the whole chain).
public final class OutputStage {
    static let block = 48                // 2 ms at 24 kHz: look-ahead and gain-update step
    static let ceil = 0.97 * 32767.0     // highest sample value the limiter lets through
    static let release = 1.024           // gain may rise by this factor per block (about 6 dB in 60 ms)
    static let hpPole = 0.9965           // DC-blocking high-pass, same as PlanetBlindTech's filter
    static let trimLevel: Int16 = 200    // about -44 dBFS: below this, an utterance's start is silence
    var trimKeep = 48                    // 2 ms at 24 kHz kept before the first sound

    private let baseGain: Double
    private var makeup: Double
    /// Set when an utterance starts: drop its leading silence (if `trimEnabled`).
    public var trimNext = false
    /// "Start speaking without leading silence".
    public var trimEnabled = true
    private var trimTail: [Int16] = []

    private var x1 = 0.0, y1 = 0.0
    private var held: [Double] = []
    private var heldPeak = 0.0
    private var gain = 1.0
    private var carry: [Double] = []

    public init(gainDB: Double = 6.0) {
        baseGain = pow(10, gainDB / 20)
        makeup = baseGain
    }

    /// At the start of an utterance (the driver's `job()`).
    public func beginUtterance() {
        trimNext = true
        trimTail = []
    }

    /// `reset`: at the start of every engine message.
    public func reset(voiceGain: Double = 1) {
        makeup = baseGain * voiceGain
        x1 = 0; y1 = 0
        held = []
        heldPeak = 0
        gain = 1
        carry = []
    }

    private func trim(_ a: [Int16]) -> [Int16] {
        let lvl = Self.trimLevel
        if let i = a.firstIndex(where: { $0 > lvl || $0 < -lvl }) {
            let keep = Array((trimTail + a[max(0, i - trimKeep)..<i]).suffix(trimKeep))
            trimNext = false
            trimTail = []
            return keep + a[i...]
        }
        trimTail = Array((trimTail + a.suffix(trimKeep)).suffix(trimKeep))
        return []
    }

    private func prep(_ samples: [Int16]) -> [Double] {
        var out = [Double]()
        out.reserveCapacity(samples.count)
        var x1 = self.x1, y1 = self.y1
        let m = makeup, p = Self.hpPole
        for s in samples {
            let x = Double(s)
            let y = x - x1 + p * y1
            x1 = x; y1 = y
            out.append(y * m)
        }
        self.x1 = x1; self.y1 = y1
        return out
    }

    /// Plays the held block, ramping its gain to a value safe for it and the next block.
    private func emitHeld(nextPeak: Double, into dst: inout [Int16]) {
        guard !held.isEmpty else { return }
        let g0 = min(gain, Self.ceil / max(heldPeak, 1e-9))
        let lim = min(1.0, Self.ceil / max(heldPeak, nextPeak, 1e-9))
        let g1 = min(lim, g0 * Self.release, 1.0)
        let step = (g1 - g0) / Double(held.count)
        var g = g0
        for v in held {
            g += step
            let s = Int((v * g).rounded(.towardZero))
            dst.append(Int16(clamping: s))
        }
        gain = g1
    }

    /// `process`.
    public func process(_ input: [Int16]) -> [Int16] {
        var a = input
        if trimNext && trimEnabled { a = trim(a) }
        if a.isEmpty { return [] }
        let buf = carry + prep(a)
        var out = [Int16]()
        out.reserveCapacity(buf.count)
        let nfull = buf.count / Self.block * Self.block
        var i = 0
        while i < nfull {
            let blk = Array(buf[i..<(i + Self.block)])
            let pk = max(blk.max()!, -blk.min()!)
            emitHeld(nextPeak: pk, into: &out)
            held = blk
            heldPeak = pk
            i += Self.block
        }
        carry = Array(buf[nfull...])
        return out
    }

    /// `flush`: end of a message, play what is still held back.
    public func flush() -> [Int16] {
        var out = [Int16]()
        let tail = carry
        carry = []
        let pk = tail.isEmpty ? 0 : max(tail.max()!, -tail.min()!)
        emitHeld(nextPeak: pk, into: &out)
        held = tail
        heldPeak = pk
        emitHeld(nextPeak: 0, into: &out)
        held = []
        heldPeak = 0
        return out
    }
}
