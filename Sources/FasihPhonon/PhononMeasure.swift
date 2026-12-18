import Accelerate
import Foundation

/// Upstream's measures of a voice (phonon.py, Fasih 2.23), which match each Phonon voice to Fasih's own: loudness
/// (ITU-R BS.1770-4), the time spent speaking, and the share of the sound in three bands. The same filters and gates
/// as upstream's pure Python, computed with Accelerate in double precision.
public enum PhononMeasure {
    public static let rate = Double(PhononModel.sampleRate)

    /// `_biquad`: RBJ coefficients (b0, b1, b2, a1, a2), normalized by a0.
    enum Kind { case lowPass, highPass, bandPass, highShelf }

    static func biquad(_ kind: Kind, _ fc: Double, q: Double = 0.707, db: Double = 0, rate: Double = rate) -> [Double] {
        let w = 2 * Double.pi * fc / rate
        let cw = cos(w), sw = sin(w)
        let al = sw / (2 * q)
        let A = pow(10, db / 40)
        var b: [Double], a: [Double]
        switch kind {
        case .lowPass:
            b = [(1 - cw) / 2, 1 - cw, (1 - cw) / 2]
            a = [1 + al, -2 * cw, 1 - al]
        case .highPass:
            b = [(1 + cw) / 2, -(1 + cw), (1 + cw) / 2]
            a = [1 + al, -2 * cw, 1 - al]
        case .bandPass:
            b = [al, 0, -al]
            a = [1 + al, -2 * cw, 1 - al]
        case .highShelf:                                  // K-weighting's first stage
            let sA = 2 * A.squareRoot() * al
            b = [A * ((A + 1) + (A - 1) * cw + sA), -2 * A * ((A - 1) + (A + 1) * cw), A * ((A + 1) + (A - 1) * cw - sA)]
            a = [(A + 1) - (A - 1) * cw + sA, 2 * ((A - 1) - (A + 1) * cw), (A + 1) - (A - 1) * cw - sA]
        }
        return [b[0] / a[0], b[1] / a[0], b[2] / a[0], a[1] / a[0], a[2] / a[0]]
    }

    /// `_filt`: one biquad section over x, from rest.
    static func filter(_ x: [Double], _ coefficients: [Double]) -> [Double] {
        guard !x.isEmpty, let setup = vDSP_biquad_CreateSetupD(coefficients, 1) else { return x }
        defer { vDSP_biquad_DestroySetupD(setup) }
        var delay = [Double](repeating: 0, count: 4)
        var y = [Double](repeating: 0, count: x.count)
        vDSP_biquadD(setup, &delay, x, 1, &y, 1, vDSP_Length(x.count))
        return y
    }

    static func energy(_ x: ArraySlice<Double>) -> Double {
        x.withUnsafeBufferPointer { b in
            var s = 0.0
            if let p = b.baseAddress, b.count > 0 { vDSP_svesqD(p, 1, &s, vDSP_Length(b.count)) }
            return s
        }
    }

    /// `lufs`: integrated loudness of samples (1.0 = full scale), gated as BS.1770-4 says; -70 for silence.
    public static func lufs(_ samples: [Float], rate: Double = rate) -> Double {
        let x = samples.map(Double.init)
        let k = filter(filter(x, biquad(.highShelf, 1500, q: 0.707, db: 4, rate: rate)), biquad(.highPass, 38, q: 0.5, rate: rate))
        let blk = Int(0.4 * rate), hop = Int(0.1 * rate)
        var ms: [Double] = []
        var s = 0
        while s <= max(0, k.count - blk) {
            ms.append(energy(k[s..<min(k.count, s + blk)]) / Double(blk))
            s += hop
        }
        let loud = ms.filter { $0 > 0 && -0.691 + 10 * log10($0) > -70 }
        guard !loud.isEmpty else { return -70 }
        let rel = -0.691 + 10 * log10(loud.reduce(0, +) / Double(loud.count)) - 10
        let gated = loud.filter { -0.691 + 10 * log10($0) > rel }
        return -0.691 + 10 * log10(gated.reduce(0, +) / Double(gated.count))
    }

    /// `speaking_seconds`: seconds that are speech, in 10 ms blocks above about -44 dBFS (0.006), with gaps under 60 ms
    /// between them counted as speech.
    public static func speakingSeconds(_ samples: [Float], rate: Double = rate, threshold: Double = 0.006) -> Double {
        let x = samples.map(Double.init)
        let blk = Int(rate) / 100
        var total = 0, gap = 0
        var started = false
        var s = 0
        while s + blk <= x.count {
            let on = (energy(x[s..<s + blk]) / Double(blk)).squareRoot() > threshold
            if on {
                if started { total += gap < 6 ? gap : 0 }
                total += 1
                gap = 0
                started = true
            } else if started {
                gap += 1
            }
            s += blk
        }
        return Double(total) / 100
    }

    /// `bands`: the share of the sound below 250 Hz, around 2.5 kHz and above 6 kHz, in dB of the whole.
    public static func bands(_ samples: [Float], rate: Double = rate) -> [Double] {
        let x = samples.map(Double.init)
        var whole = energy(x[...])
        if whole == 0 { whole = 1e-12 }
        return [biquad(.lowPass, 250, q: 0.707, rate: rate), biquad(.bandPass, 2500, q: 0.9, rate: rate),
                biquad(.highPass, 6000, q: 0.707, rate: rate)].map { c in
            var e = energy(filter(x, c)[...])
            if e == 0 { e = 1e-12 }
            return 10 * log10(e / whole)
        }
    }

    /// All three, as upstream's reference tool reports them.
    public static func measure(_ samples: [Float]) -> (lufs: Double, speakingSeconds: Double, bands: [Double]) {
        (lufs(samples), speakingSeconds(samples), bands(samples))
    }

    /// 16-bit samples as floats (v / 32768).
    public static func floats(_ pcm: [Int16]) -> [Float] { pcm.map { Float($0) / 32768 } }
}
