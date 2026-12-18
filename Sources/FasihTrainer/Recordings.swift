import AVFoundation
import FasihKit
import FasihText
import Foundation

/// The trainer's first stage: the recordings as Fasih's training reads them (the original's job.py prepare and
/// _convert, then pipeline_py.corpus): channels averaged, silence trimmed to 0.25 s at each end, 24 kHz, peaks at
/// most 0.99, 16-bit; corpus/wav/ID.wav and corpus/text.tsv. Recordings under 0.3 s or over 40 s are left out.
public enum Recordings {
    public static let rate = 24000

    public struct Row: Sendable, Equatable {
        public var id: String
        public var audio: URL
        public var text: String
        public init(id: String, audio: URL, text: String) { self.id = id; self.audio = audio; self.text = text }
    }

    public struct Summary: Sendable {
        public var recordings = 0
        public var seconds = 0.0
        public var skipped: [(file: URL, reason: String)] = []
    }

    public enum Failure: LocalizedError {
        case unreadable(String), tooLong(Double), noneReadable
        public var errorDescription: String? {
            switch self {
            case .unreadable(let why): return why
            case .tooLong(let s): return String(format: "too short or too long (%.1f s)", s)
            case .noneReadable: return "none of the recordings could be read"
            }
        }
    }

    /// The rows of a training from the scan, numbered u00001… in its order, the texts on one line (the original's
    /// trainer start). Arabic texts with harakat on fewer than half their letters are diacritized (Rawi + Barq) when
    /// diacritize is on, as the trainer offers when most of the corpus has none.
    public static func rows(_ scan: CorpusScan, language: TrainingLanguage, diacritize: Bool,
                            cancelled: (() -> Bool)? = nil) throws -> [Row] {
        var backend: DiacritizerBackend?
        if diacritize && (language == .arabic || language == .arabicEnglish) {
            backend = ArabicPipeline(textResources: FasihPaths.shared.text, models: FasihPaths.shared.models).backend(.rawiBarq)
        }
        var out: [Row] = []
        for (i, item) in scan.items.enumerated() {
            if cancelled?() == true { throw CancellationError() }
            var text = item.text
            if let backend {
                let ar = text.unicodeScalars.filter(CorpusScan.isArabicLetter).count
                let har = text.unicodeScalars.filter(CorpusScan.isHaraka).count
                if ar > 0 && Double(har) < 0.5 * Double(ar) {
                    let d = Tashkeel.diacritizeStrict(text, backend: backend, isCancelled: cancelled)
                    if !d.pyStrip().isEmpty { text = d }
                }
            }
            out.append(Row(id: String(format: "u%05d", i + 1), audio: item.audio,
                           text: text.replacingOccurrences(of: "\t", with: " ").pySplit().joined(separator: " ")))
        }
        return out
    }

    /// Reads a recording as soundfile does (float32, the channels averaged).
    static func read(_ url: URL) throws -> (samples: [Float], rate: Double) {
        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false) }
        catch { throw Failure.unreadable("cannot be read (\(url.pathExtension.lowercased()) file)") }
        let rate = file.processingFormat.sampleRate, channels = Int(file.processingFormat.channelCount)
        // a recording of more than ten minutes cannot be 40 s once its silences are trimmed
        if Double(file.length) / rate > 600 { throw Failure.tooLong(Double(file.length) / rate) }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else {
            throw Failure.unreadable("cannot be read")
        }
        try file.read(into: buffer)
        let n = Int(buffer.frameLength)
        guard let data = buffer.floatChannelData, channels > 0 else { throw Failure.unreadable("cannot be read") }
        if channels == 1 { return (Array(UnsafeBufferPointer(start: data[0], count: n)), rate) }
        // x.mean(1): the channels added one after another, then divided, in float32
        var x = [Float](repeating: 0, count: n)
        let c = Float(channels)
        for i in 0..<n {
            var s: Float = 0
            for ch in 0..<channels { s += data[ch][i] }
            x[i] = s / c
        }
        return (x, rate)
    }

    /// The best sample-rate conversion Core Audio has (the original uses soxr's very high quality).
    static func resample(_ x: [Float], from rate: Double) throws -> [Float] {
        guard let inFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
              let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(Self.rate), channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: inFormat, to: outFormat),
              let input = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: AVAudioFrameCount(x.count)) else {
            throw Failure.unreadable("cannot be converted to 24 kHz")
        }
        converter.sampleRateConverterAlgorithm = AVSampleRateConverterAlgorithm_Mastering
        converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        input.frameLength = AVAudioFrameCount(x.count)
        x.withUnsafeBufferPointer { input.floatChannelData![0].update(from: $0.baseAddress!, count: x.count) }
        let expected = Int((Double(x.count) * Double(Self.rate) / rate).rounded(.up))
        var out = [Float]()
        out.reserveCapacity(expected)
        var given = false
        while true {
            guard let chunk = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: 65536) else { break }
            var error: NSError?
            let status = converter.convert(to: chunk, error: &error) { _, status in
                if given { status.pointee = .endOfStream; return nil }
                given = true
                status.pointee = .haveData
                return input
            }
            if let error { throw error }
            out.append(contentsOf: UnsafeBufferPointer(start: chunk.floatChannelData![0], count: Int(chunk.frameLength)))
            if status == .endOfStream || status == .error || chunk.frameLength == 0 { break }
        }
        return out
    }

    /// _convert: the recording at 24 kHz as 16-bit samples.
    public static func prepare(_ url: URL) throws -> [Int16] {
        var (x, rate) = try read(url)
        guard !x.isEmpty else { throw Failure.unreadable("empty") }
        // quiet silence at both ends is fine; long silences make the alignment slower and worse: trim to 0.25 s
        var peak: Float = 0
        for v in x { peak = max(peak, abs(v)) }
        let thr = Float(max(1e-4, Double(peak) * 0.02))   // numpy compares in float32
        if let first = x.firstIndex(where: { abs($0) > thr }), let last = x.lastIndex(where: { abs($0) > thr }) {
            let pad = Int(0.25 * rate)
            x = Array(x[max(0, first - pad)..<min(x.count, last + pad)])
        }
        if Int(rate) != Self.rate || rate != rate.rounded() { x = try resample(x, from: rate) }
        var p: Float = 0
        for v in x { p = max(p, abs(v)) }
        let peakD = p > 0 ? Double(p) : 1.0
        if peakD > 0.99 {
            let g = Float(0.99 / peakD)
            for i in x.indices { x[i] *= g }
        }
        // libsndfile's float to 16-bit: times 32768, rounded to nearest even, clipped
        return x.map { v -> Int16 in
            let s = v * 32768
            if s >= 32767 { return 32767 }
            if s <= -32768 { return -32768 }
            return Int16(lrintf(s))
        }
    }

    /// The source's size and modification time ("size seconds"), "" when it cannot be read.
    static func stamp(_ url: URL) -> String {
        var st = stat()
        guard stat(url.path, &st) == 0 else { return "" }
        return "\(st.st_size) \(st.st_mtimespec.tv_sec)"
    }

    /// 2.23 (_convert): a recording prepared before is used again only if its source is the same file (size and time),
    /// so one edited or replaced since is prepared again. ID.wav.src keeps the stamp; a recording prepared by an earlier
    /// version, which kept none, is used again.
    static func sameSource(_ out: URL, _ stamp: String) -> Bool {
        guard let kept = try? String(contentsOf: out.appendingPathExtension("src"), encoding: .utf8) else { return true }
        return kept.pyStrip == stamp
    }

    /// The stage: every row prepared in parallel (rows already done are kept, so a stopped run goes on), then
    /// corpus/text.tsv with the recordings kept, in row order. progress(done, total).
    public static func run(_ rows: [Row], into root: TrainingRoot, progress: @escaping @Sendable (Int, Int) -> Void = { _, _ in },
                           cancelled: @escaping @Sendable () -> Bool = { false }) throws -> Summary {
        if TrainingRoot.ok(root.textTSV) {
            let lines = try CorpusLine.read(root.textTSV)
            return Summary(recordings: lines.count, seconds: lines.map(\.seconds).reduce(0, +), skipped: [])
        }
        try TrainingRoot.makeDirectory(root.wavs)
        let results = Locked([Result<Int, Error>?](repeating: nil, count: rows.count)), done = Locked(0)
        DispatchQueue.concurrentPerform(iterations: rows.count) { k in
            if cancelled() { return }
            let row = rows[k], out = root.wav(row.id), stamp = stamp(row.audio)
            let r: Result<Int, Error>
            if let a = try? WAV.read(out), a.rate == rate, sameSource(out, stamp) {
                r = .success(a.samples.count)
            } else {
                r = Result {
                    let x = try autoreleasepool { try prepare(row.audio) }
                    let seconds = Double(x.count) / Double(rate)
                    if seconds < 0.3 || seconds > 40 { throw Failure.tooLong(seconds) }
                    try WAV.write(x, rate: rate, to: out)
                    if !stamp.isEmpty { try? stamp.write(to: out.appendingPathExtension("src"), atomically: true, encoding: .utf8) }
                    return x.count
                }
            }
            results.withLock { $0[k] = r }
            let n = done.withLock { $0 += 1; return $0 }
            progress(n, rows.count)
        }
        if cancelled() { throw CancellationError() }
        var summary = Summary(), lines: [CorpusLine] = []
        for (row, r) in zip(rows, results.value) {
            switch r {
            case .success(let n)?:
                let seconds = Double(n) / Double(rate)
                lines.append(CorpusLine(id: row.id, seconds: seconds, text: row.text.pyStrip()))
                summary.seconds += seconds
            case .failure(let e)?:
                summary.skipped.append((row.audio, (e as? LocalizedError)?.errorDescription ?? e.localizedDescription))
                try? FileManager.default.removeItem(at: root.wav(row.id))
                try? FileManager.default.removeItem(at: root.wav(row.id).appendingPathExtension("src"))
            case nil:
                summary.skipped.append((row.audio, "not prepared"))
            }
        }
        summary.recordings = lines.count
        if lines.isEmpty { throw Failure.noneReadable }
        try CorpusLine.write(lines, to: root.textTSV)
        return summary
    }
}
