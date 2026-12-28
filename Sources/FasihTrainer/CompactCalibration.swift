import Accelerate
import CTrainer
import FasihText
import Foundation

/// A compact voice's calibration against its recordings: the original trainer's calibration (tools/eval_voice.py:
/// how flat the model's spectrum is, as variance ratios, for the variance scaling) and its modulation-spectrum
/// postfilter (tools/ms_estimate.py: Takamichi et al. 2014), both with the engine speaking the voice.
public enum CompactCalibration {
    static let order = 39, alpha = 0.466

    /// The text the engine is given for a recording (eval_voice.py's mark_wasl, which is Arabic's for every language
    /// but French).
    static func spoken(_ text: String, _ language: TrainingLanguage) -> String {
        language == .french ? FrPrep.prepare(text) : ArPrep.scriptWasl(text)
    }

    /// pw.dio + pw.stonemask + pw.cheaptrick: the power spectra, frames rows of 513.
    static func spectra(_ x: [Double]) -> (sp: [Double], frames: Int, bins: Int) {
        let fs: Int32 = 24000, n = Int32(x.count)
        let frames = Int(ctr_world_frames(fs, n, 5.0))
        var t = [Double](repeating: 0, count: frames), f0 = t
        ctr_dio_stonemask(x, n, fs, 5.0, &t, &f0)
        let bins = Int(ctr_cheaptrick_fft_size(fs)) / 2 + 1
        var sp = [Double](repeating: 0, count: frames * bins)
        ctr_cheaptrick(x, n, fs, t, f0, Int32(frames), &sp)
        return (sp, frames, bins)
    }

    /// sptk_lite.sp2mc(sp, 39, 0.466) in float64.
    static func melCepstra(_ sp: [Double], frames: Int, bins: Int) -> [Double] {
        var mc = [Double](repeating: 0, count: frames * (order + 1))
        ctr_sp2mc_f64(sp, Int32(frames), Int32(bins), Int32(order), alpha, &mc)
        return mc
    }

    /// eval_voice.py analyse: the mel-cepstra of the frames within 45 dB of the loudest.
    static func analyse(_ x: [Double]) -> (mc: [Double], frames: Int) {
        let (sp, frames, bins) = spectra(x)
        let e = (0..<frames).map { f in 10 * log10(sp.withUnsafeBufferPointer { Level.pairwiseSum(Array($0[(f * bins)..<((f + 1) * bins)])[...]) } / Double(bins)) }
        let top = e.max() ?? 0
        let mc = melCepstra(sp, frames: frames, bins: bins)
        let D = order + 1
        var kept: [Double] = []
        for f in 0..<frames where e[f] > top - 45 { kept += mc[(f * D)..<((f + 1) * D)] }
        return (kept, kept.count / D)
    }

    /// np.var(axis=0) of rows of D values: the mean, then the squared deviations, each summed row after row.
    static func variance(_ v: [Double], rows n: Int, D: Int) -> [Double] {
        var mean = [Double](repeating: 0, count: D)
        for r in 0..<n { for k in 0..<D { mean[k] += v[r * D + k] } }
        for k in 0..<D { mean[k] = mean[k] / Double(n) }
        var ss = [Double](repeating: 0, count: D)
        for r in 0..<n { for k in 0..<D { let d = v[r * D + k] - mean[k]; ss[k] += d * d } }
        return ss.map { $0 / Double(n) }
    }

    /// A voice folder for the engine: voice.info, voice.params, 24000/bpf.txt and 24000/voice.data.
    static func makeVoice(_ dir: URL, name: String, language: TrainingLanguage, data: URL) throws {
        try? FileManager.default.removeItem(at: dir)
        try TrainingRoot.makeDirectory(dir.appendingPathComponent("24000"))
        try "name=\(name)\nlanguage=\(language.rawValue)\ngender=male\nformat=4\nrevision=1\n"
            .write(to: dir.appendingPathComponent("voice.info"), atomically: true, encoding: .utf8)
        try "beta=0.300\ngain=0.7\n".write(to: dir.appendingPathComponent("voice.params"), atomically: true, encoding: .utf8)
        try FileManager.default.copyItem(at: TrainingData.bandPassFilters, to: dir.appendingPathComponent("24000/bpf.txt"))
        try FileManager.default.copyItem(at: data, to: dir.appendingPathComponent("24000/voice.data"))
    }

    public enum Failure: LocalizedError {
        case engine, nothing, silent
        public var errorDescription: String? {
            switch self {
            case .engine: return "the engine could not speak with the new voice"
            case .nothing: return "no sentence could be compared"
            case .silent: return "The voice produced too little sound to calibrate."
            }
        }
    }

    /// pipeline_py.calib: train2v2 written as a voice, the sentences of calib.txt spoken with it, and per mel-cepstral
    /// coefficient the variance of the spoken against the recorded (vratio.npy in train2v2).
    public static func calibrate(_ root: TrainingRoot, language: TrainingLanguage) throws {
        let dir = root.url.appendingPathComponent("calibration", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try TrainingRoot.makeDirectory(dir)
        let data = dir.appendingPathComponent("voice.data")
        try CompactWriter.write(root, train: "train2v2", language: language, options: CompactWriter.Options(), to: data)
        let name = "Calib"
        let voice = dir.appendingPathComponent(name, isDirectory: true)
        try makeVoice(voice, name: name, language: language, data: data)
        var text: [String: String] = [:]
        for l in try CorpusLine.read(root.textTSV) { text[l.id] = l.text }
        let ids = try String(contentsOf: root.work.appendingPathComponent("calib.txt"), encoding: .utf8).pySplit()
        guard let spoken = Level.speak(ids.map { spoken(text[$0] ?? "", language) }, voice: voice, name: name, language: language,
                                       config: dir.appendingPathComponent("cfg")) else { throw Failure.engine }
        let D = order + 1
        var gvd: [[Double]] = []
        var silent = 0
        for (uid, y) in zip(ids, spoken) {
            guard let y, y.contains(where: { $0 > 1 || $0 < -1 }) else { silent += 1; continue }
            let x = try WAV.read(root.wav(uid)).samples.map(Double.init)
            let (mn, nn) = analyse(x), (ms, nsyn) = analyse(y.map(Double.init))
            let vs = variance(ms, rows: nsyn, D: D), vn = variance(mn, rows: nn, D: D)
            gvd.append((0..<D).map { log(vs[$0] / vn[$0]) })
        }
        guard silent <= gvd.count else { throw Failure.silent }
        guard !gvd.isEmpty else { throw Failure.nothing }
        var mean = [Double](repeating: 0, count: D)
        for g in gvd { for k in 0..<D { mean[k] += g[k] } }
        let ratio = mean.map { exp($0 / Double(gvd.count)) }
        try validate(ratio)
        try Npy.write(float64: ratio, shape: [D], to: root.work.appendingPathComponent("train2v2/vratio.npy"))
    }

    /// eval_voice.py / train.py: a silent calibration must never give a voice the strongest correction.
    /// Check saved ratios too, since a training job can resume after an app update.
    static func validate(_ ratio: [Double]) throws {
        guard ratio.count > 1, ratio.allSatisfy(\.isFinite),
              CompactWriter.median(Array(ratio.dropFirst().prefix(24))) >= 0.05 else { throw Failure.silent }
    }

    // ------------------------------------------------------------ the modulation spectrum

    /// np.hanning(256)
    static let window: [Double] = {
        let M = 256
        return stride(from: 1 - M, to: M, by: 2).map { 0.5 + 0.5 * cos(Double.pi * Double($0) / Double(M - 1)) }
    }()

    /// ms(): the mean log modulation power of each coefficient's trajectory, segments of 256 frames every 128.
    static func modulationSpectrum(_ frames: [Double], rows n: Int, D: Int) -> [Double] {
        let L = 256, hop = 128, K = L / 2 + 1
        var acc = [Double](repeating: 0, count: D * K), count = 0
        guard let setup = vDSP_create_fftsetupD(8, FFTRadix(kFFTRadix2)) else { return acc }
        defer { vDSP_destroy_fftsetupD(setup) }
        var re = [Double](repeating: 0, count: L / 2), im = re, seg = [Double](repeating: 0, count: L)
        var s = 0
        while s + L <= n {
            for d in 0..<D {
                var mean = 0.0
                for t in 0..<L { mean += frames[(s + t) * D + d] }
                mean = mean / Double(L)
                for t in 0..<L { seg[t] = (frames[(s + t) * D + d] - mean) * window[t] }
                seg.withUnsafeBufferPointer { sp in
                    sp.baseAddress!.withMemoryRebound(to: DSPDoubleComplex.self, capacity: L / 2) { cp in
                        re.withUnsafeMutableBufferPointer { rp in
                            im.withUnsafeMutableBufferPointer { ip in
                                var z = DSPDoubleSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                                vDSP_ctozD(cp, 2, &z, 1, vDSP_Length(L / 2))
                                vDSP_fft_zripD(setup, &z, 1, 8, FFTDirection(kFFTDirection_Forward))
                            }
                        }
                    }
                }
                // vDSP's forward real FFT is twice numpy's rfft; DC and Nyquist are packed in the first element
                for k in 0..<K {
                    let (r, i): (Double, Double) = k == 0 ? (re[0] / 2, 0) : k == L / 2 ? (im[0] / 2, 0) : (re[k] / 2, im[k] / 2)
                    let mag = hypot(r, i)
                    acc[d * K + k] += log(mag * mag + 1e-8)
                }
            }
            count += 1
            s += hop
        }
        return acc.map { $0 / Double(max(count, 1)) }
    }

    /// ms_estimate.py: the gains of the voice's modulation-spectrum postfilter (ms_gain.txt), from 80 recordings
    /// spread over the corpus and the same sentences spoken by the voice (voice.data without a postfilter).
    public static func modulationGains(_ root: TrainingRoot, voiceData: URL, name: String, language: TrainingLanguage) throws -> String {
        let D = order + 1, L = 256, K = L / 2 + 1, FR = 200.0
        let rows = try CorpusLine.read(root.textTSV)
        let step = max(1, rows.count / 80)
        let pick = Array(stride(from: 0, to: rows.count, by: step).map { rows[$0] }.prefix(80))
        // the recordings (unscaled samples, as soundfile reads them)
        let parts = Locked([[Double]?](repeating: nil, count: pick.count)), failure = Locked<Error?>(nil)
        DispatchQueue.concurrentPerform(iterations: pick.count) { k in
            do {
                let x = try WAV.read(root.wav(pick[k].id)).samples.map { Double($0) / 32768 }
                let (sp, frames, bins) = spectra(x)
                let mc = melCepstra(sp, frames: frames, bins: bins)
                parts.withLock { $0[k] = mc }
            } catch { failure.withLock { if $0 == nil { $0 = error } } }
        }
        if let e = failure.value { throw e }
        let nat = parts.value.flatMap { $0 ?? [] }
        let dir = root.url.appendingPathComponent("msdata", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let voice = dir.appendingPathComponent(name, isDirectory: true)
        try makeVoice(voice, name: name, language: language, data: voiceData)
        guard let (_, spectrum) = Level.speakCapturing(pick.map { spoken($0.text, language) }, voice: voice, name: name, language: language,
                                                       config: dir.appendingPathComponent("cfg")) else { throw Failure.engine }
        let gen = spectrum.map(Double.init)
        guard !gen.isEmpty, gen.count / D >= (nat.count / D) / 4 else { throw Failure.silent }
        let mn = modulationSpectrum(nat, rows: nat.count / D, D: D), mg = modulationSpectrum(gen, rows: gen.count / D, D: D)
        var g = (0..<(D * K)).map { exp((0.5 * 0.85) * (mn[$0] - mg[$0])) }
        g = g.map { min(max($0, 1 / 2.5), 2.5) }
        for d in 0..<D {
            // a 5-point moving average, the edges repeated
            let row = Array(g[(d * K)..<((d + 1) * K)])
            let padded = [row[0], row[0]] + row + [row[K - 1], row[K - 1]]
            for k in 0..<K {
                var s = 0.0
                for i in 0..<5 { s += padded[k + i] * 0.2 }
                g[d * K + k] = s
            }
        }
        // back to 1 above 50 Hz (by 75 Hz), and at 0 Hz
        for k in 0..<K {
            let f = Double(k) * FR / Double(L)
            let taper = min(max((50 * 1.5 - f) / (50 * 0.5), 0), 1)
            for d in 0..<D { g[d * K + k] = 1 + (g[d * K + k] - 1) * taper }
        }
        for d in 0..<D { g[d * K] = 1.0 }
        // ms_estimate.py (3.1): coefficient 0 is loudness. It always has unity gain, so the
        // 60 dB floor used only to estimate that coefficient cannot affect the result.
        for k in 0..<K { g[k] = 1.0 }
        var out = "\(D) \(K) 200\n"
        for d in 0..<D { out += (0..<K).map { String(format: "%.4f", g[d * K + $0]) }.joined(separator: " ") + "\n" }
        return out
    }
}
