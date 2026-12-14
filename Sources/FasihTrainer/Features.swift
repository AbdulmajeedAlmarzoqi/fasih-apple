import CTrainer
import Foundation

/// The acoustic features of the original trainer (scripts/feats.py and feats2.py): 24 kHz, 5 ms frames.
/// Each recording is analysed whole: WORLD reseeds its noise per call, so splitting a recording would change it.
public enum Features {
    public static let rate = 24000
    public static let framePeriod = 5.0
    public static let alpha = 0.466
    /// feats.py: 30th-order mel-cepstra (31 values a frame).
    public static let order = 30
    /// feats2.py: 39th-order mel-cepstra (40 values a frame) for compact voices' spectrum.
    public static let order40 = 39

    public struct Analysis: Sendable {
        public var frames: Int
        public var mgc: [Float]   // frames × 31
        public var lf0: [Float]   // frames; -1e10 when unvoiced
        public var bap: [Float]?  // frames × 7, nil without aperiodicity (premium voices)
    }

    /// soundfile's float samples times 32768, as feats.py analyses them: the 16-bit values themselves.
    static func signal(_ samples: [Int16]) -> [Double] { samples.map { Double($0) } }

    /// feats.py analyze(): Harvest F0 within [f0Floor, f0Ceil], CheapTrick → 31 mel-cepstra, D4C → 7 band
    /// aperiodicities. Premium voices leave D4C out (the original trainer patches it out), so bap is nil.
    public static func analyze(_ samples: [Int16], f0Floor: Double, f0Ceil: Double, aperiodicity: Bool) -> Analysis {
        let x = signal(samples), n = Int32(x.count), fs = Int32(rate)
        let frames = Int(ctr_world_frames(fs, n, framePeriod))
        var t = [Double](repeating: 0, count: frames), f0 = t
        ctr_harvest(x, n, fs, f0Floor, f0Ceil, framePeriod, &t, &f0)
        let bins = Int(ctr_cheaptrick_fft_size(fs)) / 2 + 1
        var buffer = [Double](repeating: 0, count: frames * bins)
        ctr_cheaptrick(x, n, fs, t, f0, Int32(frames), &buffer)
        var mgc = [Float](repeating: 0, count: frames * (order + 1))
        ctr_sp2mc(buffer, Int32(frames), Int32(bins), Int32(order), alpha, &mgc)
        var lf0 = [Float](repeating: 0, count: frames)
        ctr_log_f0(f0, Int32(frames), &lf0)
        var bap: [Float]?
        if aperiodicity {
            ctr_d4c(x, n, fs, t, f0, Int32(frames), &buffer)
            var b = [Float](repeating: 0, count: frames * 7)
            ctr_band_aperiodicity(buffer, Int32(frames), Int32(bins), fs, &b)
            bap = b
        }
        return Analysis(frames: frames, mgc: mgc, lf0: lf0, bap: bap)
    }

    /// feats2.py: CheapTrick again with the F0 read back from the stored float32 log F0, 40 mel-cepstra a frame.
    public static func spectrum40(_ samples: [Int16], lf0: [Float]) -> [Float] {
        let x = signal(samples), n = Int32(x.count), fs = Int32(rate), frames = lf0.count
        let f0 = lf0.map { $0 > -1e9 ? exp(Double($0)) : 0 }
        let t = (0..<frames).map { Double($0) * framePeriod / 1000.0 }
        let bins = Int(ctr_cheaptrick_fft_size(fs)) / 2 + 1
        var sp = [Double](repeating: 0, count: frames * bins)
        ctr_cheaptrick(x, n, fs, t, f0, Int32(frames), &sp)
        var mgc = [Float](repeating: 0, count: frames * (order40 + 1))
        ctr_sp2mc(sp, Int32(frames), Int32(bins), Int32(order40), alpha, &mgc)
        return mgc
    }
}

extension Features {
    static func mgcURL(_ root: TrainingRoot, _ id: String) -> URL { root.feat.appendingPathComponent("mgc/\(id).mgc") }
    static func lf0URL(_ root: TrainingRoot, _ id: String) -> URL { root.feat.appendingPathComponent("lf0/\(id).lf0") }
    static func bapURL(_ root: TrainingRoot, _ id: String) -> URL { root.feat.appendingPathComponent("bap/\(id).bap") }
    static func mgc40URL(_ root: TrainingRoot, _ id: String) -> URL { root.feat2.appendingPathComponent("mgc/\(id).mgc") }
    static func vuvURL(_ root: TrainingRoot, _ id: String) -> URL { root.feat2.appendingPathComponent("vuv/\(id).vuv") }

    static func write(_ values: [Float], to url: URL) throws {
        try values.withUnsafeBytes { Data($0) }.write(to: url, options: .atomic)
    }

    /// The premium voices' stand-in aperiodicity (the original patches D4C to 0.5 everywhere): -6.02 dB in each band.
    static func constantBandAperiodicity(frames: Int) -> [Float] {
        let bins = Int(ctr_cheaptrick_fft_size(Int32(rate))) / 2 + 1
        let ap = [Double](repeating: 0.5, count: bins)
        var one = [Float](repeating: 0, count: 7)
        ctr_band_aperiodicity(ap, 1, Int32(bins), Int32(rate), &one)
        return Array((0..<frames).map { _ in one }.joined())
    }

    /// feats.py (and, for compact voices, feats2.py) over every recording of ids.txt, in parallel. A recording is
    /// done when its bap file (feat2: vuv file) is there, written last as in the original, so a stopped run goes on.
    /// progress(done, total) is called as recordings finish.
    public static func run(_ root: TrainingRoot, f0Floor: Double, f0Ceil: Double, aperiodicity: Bool, spectrum40: Bool,
                           progress: @escaping @Sendable (Int, Int) -> Void = { _, _ in },
                           cancelled: @escaping @Sendable () -> Bool = { false }) throws {
        let ids = try root.readIDs()
        for d in ["mgc", "lf0", "bap"] { try TrainingRoot.makeDirectory(root.feat.appendingPathComponent(d)) }
        if spectrum40 { for d in ["mgc", "vuv"] { try TrainingRoot.makeDirectory(root.feat2.appendingPathComponent(d)) } }
        let fm = FileManager.default
        let todo = ids.filter { !fm.fileExists(atPath: bapURL(root, $0).path) || (spectrum40 && !fm.fileExists(atPath: vuvURL(root, $0).path)) }
        let failure = Locked<Error?>(nil), done = Locked(ids.count - todo.count)
        DispatchQueue.concurrentPerform(iterations: todo.count) { k in
            if cancelled() { return }
            let id = todo[k]
            do {
                let x = try WAV.read(root.wav(id)).samples
                var lf0: [Float]
                if fm.fileExists(atPath: bapURL(root, id).path) {
                    lf0 = try Data(contentsOf: lf0URL(root, id)).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
                } else {
                    let a = analyze(x, f0Floor: f0Floor, f0Ceil: f0Ceil, aperiodicity: aperiodicity)
                    try write(a.mgc, to: mgcURL(root, id))
                    try write(a.lf0, to: lf0URL(root, id))
                    try write(a.bap ?? constantBandAperiodicity(frames: a.frames), to: bapURL(root, id))
                    lf0 = a.lf0
                }
                if spectrum40 {
                    try write(Features.spectrum40(x, lf0: lf0), to: mgc40URL(root, id))
                    try Data([1]).write(to: vuvURL(root, id), options: .atomic)
                }
                let n = done.withLock { $0 += 1; return $0 }
                progress(n, ids.count)
            } catch {
                failure.withLock { if $0 == nil { $0 = error } }
            }
        }
        if let e = failure.value { throw e }
        if cancelled() { throw CancellationError() }
    }
}

/// A value shared between threads behind a lock.
final class Locked<T>: @unchecked Sendable {
    private var v: T
    private let lock = NSLock()
    init(_ v: T) { self.v = v }
    var value: T { lock.lock(); defer { lock.unlock() }; return v }
    @discardableResult func withLock<R>(_ f: (inout T) throws -> R) rethrows -> R { lock.lock(); defer { lock.unlock() }; return try f(&v) }
}
