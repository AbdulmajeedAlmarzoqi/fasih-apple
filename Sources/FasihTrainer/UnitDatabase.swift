import CTrainer
import Foundation

/// A premium voice's unit database: the original trainer's unit/build_units.py (Riad Assoum, Fasih, GPL-3.0).
/// Each phone is cut at its middle into two half-phone units; each unit keeps its phone's context (as the engine
/// reads it from RHVoice's labels when speaking) and the spectrum and pitch at both its edges, for the join cost.
/// Writes units.bin (FSUV0002), audio.pcm, unit_labels.txt, layout.txt, phones.txt and context.txt; marks.bin
/// (the pitch marks) separately.
public enum UnitDatabase {
    static let rate = 24000
    static let frame = 120          // 5 ms at 24 kHz
    static let mgcDim = 31
    static let joinDim = 13         // mgc 0...12 (0 is the energy)

    /// The context stored per unit: label field and clip (nil: categorical).
    static let context: [(String, Int?)] = [
        ("prev_prev_name", nil), ("prev_name", nil), ("next_name", nil), ("next_next_name", nil),
        ("syl_stress", nil), ("pos_in_syl_fw", 3), ("pos_in_syl_bw", 3),
        ("syl_pos_in_word_fw", 3), ("syl_pos_in_word_bw", 3),
        ("syl_pos_in_phrase_fw", 4), ("syl_pos_in_phrase_bw", 4),
        ("word_pos_in_phrase_bw", 3), ("phrase_pos_in_utt_fw", 3), ("phrase_pos_in_utt_bw", 3),
        ("pos_in_word_fw", 3), ("pos_in_word_bw", 3), ("next_syl_stress", nil), ("prev_syl_stress", nil),
    ]

    /// utt_type: a question (q), an exclamation (e) or a statement (s), from the end of the recording's text.
    static func utteranceType(_ text: String) -> String {
        let strip: Set<Unicode.Scalar> = ["\u{200F}", " ", "\"", "'", "»", ")"]
        var t = text.pyStrip().unicodeScalars
        while let last = t.last, strip.contains(last) { t.removeLast() }
        let s = String(t)
        if s.hasSuffix("?") || s.hasSuffix("؟") { return "q" }
        if s.hasSuffix("!") { return "e" }
        return "s"
    }

    /// The recordings in units.bin order: the aligned ones, sorted as Python sorts their names.
    static func recordings(_ root: TrainingRoot) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: root.mono.path).filter { $0.hasSuffix(".lab") }
            .map { String($0.dropLast(4)) }.sorted { $0.pyLess($1) }
    }

    static func floats(_ url: URL) throws -> [Float] {
        try Data(contentsOf: url).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }

    /// np.median of float32 values, in float32 (the middle two averaged).
    static func median(_ v: [Float]) -> Float {
        let s = v.sorted(), n = s.count
        return n % 2 == 1 ? s[n / 2] : (s[n / 2 - 1] + s[n / 2]) / 2
    }

    struct Unit {
        var phone: UInt16, half: UInt8, utt: UInt32, a: UInt32, b: UInt32
        var ctx: [UInt8]
        var ma: [Float], la: Float, mb: [Float], lb: Float
    }

    final class Writer {
        var data = Data()
        func u8(_ v: UInt8) { data.append(v) }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        func u64(_ v: UInt64) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        func f32(_ v: Float) { u32(v.bitPattern) }
        func halves(_ v: [Float]) {
            var h = [UInt16](repeating: 0, count: v.count)
            ctr_float_to_half(v, v.count, &h)
            for x in h { u16(x) }
        }
    }

    /// build_units.py main: the unit database of the recordings aligned in root, into voice (a folder).
    public static func build(_ root: TrainingRoot, language: TrainingLanguage, voice: URL) throws -> (units: Int, recordings: Int) {
        try TrainingRoot.makeDirectory(voice)
        let format = try LabelFormat(labelling: TrainingData.languageFolder(language).appendingPathComponent("labelling.xml"))
        let names = format.fields.map(\.name)
        try format.fields.map { "\($0.name)\t\($0.left)\t\($0.right)\n" }.joined()
            .write(to: voice.appendingPathComponent("layout.txt"), atomically: true, encoding: .utf8)
        guard let ni = names.firstIndex(of: "name") else { throw Alignment.Failure.badLabel("labelling.xml") }
        // a language whose labels lack some of these fields does without them
        let ctx = context.filter { names.contains($0.0) }
        let ci = ctx.map { names.firstIndex(of: $0.0)! }
        var texts: [String: String] = [:]
        for l in try CorpusLine.read(root.textTSV) { texts[l.id] = l.text }

        var phones: [String: Int] = ["pau": 0], phoneOrder = ["pau"]
        var vocab = [[String: Int]](repeating: [:], count: ctx.count), vocabOrder = [[String]](repeating: [], count: ctx.count)
        var units: [Unit] = [], unitLabels = ""
        var utts: [(base: UInt64, n: UInt32, rate: Float, f0: Float)] = []
        FileManager.default.createFile(atPath: voice.appendingPathComponent("audio.pcm").path, contents: nil)
        let audio = try FileHandle(forWritingTo: voice.appendingPathComponent("audio.pcm"))
        defer { try? audio.close() }
        var pos: UInt64 = 0
        for id in try recordings(root) {
            let full = root.full.appendingPathComponent(id + ".lab"), mgcURL = Features.mgcURL(root, id)
            guard FileManager.default.fileExists(atPath: full.path), FileManager.default.fileExists(atPath: mgcURL.path) else { continue }
            let labs = try LabelFormat.readLab(full)
            let x = try WAV.read(root.wav(id)).samples
            let mgc = try floats(mgcURL), lf0 = try floats(Features.lf0URL(root, id))
            let T = min(mgc.count / mgcDim, lf0.count)
            let ut = utteranceType(texts[id] ?? "")
            func jfeat(_ sample: Int) -> ([Float], Float) {
                let fr = Int(max(0, min(Double(T - 1), (Double(sample) / Double(frame)).rounded(.toNearestOrEven))))
                let a = max(fr - 1, 0), b = min(fr + 2, T)
                var m = [Float](repeating: 0, count: joinDim)
                for r in a..<b { for k in 0..<joinDim { m[k] += mgc[r * mgcDim + k] } }
                let count = Float(b - a)
                for k in 0..<joinDim { m[k] = m[k] / count }
                let v = lf0[a..<b].filter { $0 > -1e9 }
                return (m, v.count >= 2 ? median(Array(v)) : -1.0)
            }
            let base = pos
            try x.withUnsafeBytes { try audio.write(contentsOf: $0) }
            let parsed = labs.map { format.parse($0.label) }
            var nph = 0, sp = 0.0
            for (lab, g) in zip(labs, parsed) where g != nil && g![ni] != "pau" {
                nph += 1
                sp += Double((lab.end ?? 0) - (lab.start ?? 0)) * 1e-7
            }
            let voiced = lf0.filter { $0 > -1e9 }
            utts.append((base, UInt32(x.count), Float(Double(nph) / max(sp, 0.1)), voiced.isEmpty ? 0 : median(voiced)))
            pos += UInt64(x.count)
            let uttIndex = UInt32(utts.count - 1)
            for (lab, g) in zip(labs, parsed) {
                guard let g else { continue }
                let ph = g[ni]
                if ph == "pau" { continue }
                let s = Int((Double(lab.start ?? 0) * 1e-7 * Double(rate)).rounded(.toNearestOrEven))
                let e = Int((Double(lab.end ?? 0) * 1e-7 * Double(rate)).rounded(.toNearestOrEven))
                if e - s < 2 * frame / 2 { continue }
                if phones[ph] == nil { phones[ph] = phones.count; phoneOrder.append(ph) }
                var c: [UInt8] = []
                for (k, (_, clip)) in ctx.enumerated() {
                    let v = g[ci[k]]
                    if let clip {
                        c.append(UInt8(truncatingIfNeeded: Int(v).map { min($0, clip) } ?? 0))
                    } else {
                        if vocab[k][v] == nil { vocab[k][v] = vocab[k].count; vocabOrder[k].append(v) }
                        c.append(UInt8(truncatingIfNeeded: vocab[k][v]!))
                    }
                }
                c.append(ut == "q" ? 1 : ut == "e" ? 2 : 0)
                let mid = (s + e) / 2
                unitLabels += "\(ut) \(lab.label)\n\(ut) \(lab.label)\n"
                for (half, (a, b)) in [(s, mid), (mid, e)].enumerated() {
                    let (ma, la) = jfeat(a), (mb, lb) = jfeat(b)
                    units.append(Unit(phone: UInt16(phones[ph]!), half: UInt8(half), utt: uttIndex, a: UInt32(a), b: UInt32(b),
                                      ctx: c, ma: ma, la: la, mb: mb, lb: lb))
                }
            }
        }
        // the join spectrum normalised per dimension (its std over the units' left edges), so all weigh alike
        var sd = [Float](repeating: 0, count: joinDim)
        if !units.isEmpty {
            var mean = [Float](repeating: 0, count: joinDim)
            for u in units { for k in 0..<joinDim { mean[k] += u.ma[k] } }
            let n = Float(units.count)
            for k in 0..<joinDim { mean[k] = mean[k] / n }
            var ss = [Float](repeating: 0, count: joinDim)
            for u in units { for k in 0..<joinDim { let d = u.ma[k] - mean[k]; ss[k] += d * d } }
            for k in 0..<joinDim { sd[k] = (ss[k] / n).squareRoot() + 1e-6 }
        }
        let w = Writer()
        w.data.append(contentsOf: Array("FSUV0002".utf8))
        for v in [UInt32(units.count), UInt32(utts.count), UInt32(joinDim), UInt32(ctx.count + 1), UInt32(rate)] { w.u32(v) }
        for v in sd { w.f32(v) }
        for u in utts { w.u64(u.base); w.u32(u.n); w.f32(u.rate); w.f32(u.f0) }
        for u in units {
            w.u16(u.phone); w.u8(u.half); w.u8(0); w.u32(u.utt); w.u32(u.a); w.u32(u.b)
            w.data.append(contentsOf: u.ctx)
            w.halves((0..<joinDim).map { u.ma[$0] / sd[$0] } + [u.la])
            w.halves((0..<joinDim).map { u.mb[$0] / sd[$0] } + [u.lb])
        }
        try w.data.write(to: voice.appendingPathComponent("units.bin"), options: .atomic)
        try unitLabels.write(to: voice.appendingPathComponent("unit_labels.txt"), atomically: true, encoding: .utf8)
        try phoneOrder.map { $0 + "\n" }.joined().write(to: voice.appendingPathComponent("phones.txt"), atomically: true, encoding: .utf8)
        var contextText = ""
        for (k, (n, clip)) in ctx.enumerated() {
            contextText += "\(n)\t\(clip.map(String.init) ?? "")\t\(clip == nil ? vocabOrder[k].joined(separator: " ") : "")\n"
        }
        contextText += "utt_type\t\ts q e\n"
        try contextText.write(to: voice.appendingPathComponent("context.txt"), atomically: true, encoding: .utf8)
        return (units.count, utts.count)
    }

    /// build_marks: marks.bin (FSPM0002), per recording in units.bin's order the pitch marks as a u32 count, the
    /// first value and u16 differences. Recordings are marked in parallel.
    public static func buildMarks(_ root: TrainingRoot, voice: URL) throws -> Int {
        let ids = try recordings(root)
        let results = Locked([[Int64]?](repeating: nil, count: ids.count)), failure = Locked<Error?>(nil)
        DispatchQueue.concurrentPerform(iterations: ids.count) { k in
            do {
                let x = try WAV.read(root.wav(ids[k])).samples
                let lf0 = try floats(Features.lf0URL(root, ids[k]))
                var out = [Int64](repeating: 0, count: max(1, x.count))
                let n = Int(ctr_pitch_marks(x, Int32(x.count), lf0, Int32(lf0.count), &out))
                results.withLock { $0[k] = Array(out.prefix(n)) }
            } catch { failure.withLock { if $0 == nil { $0 = error } } }
        }
        if let e = failure.value { throw e }
        let w = Writer()
        w.data.append(contentsOf: Array("FSPM0002".utf8))
        w.u32(UInt32(ids.count))
        var total = 0
        for m in results.value {
            let m = m ?? []
            total += m.count
            w.u32(UInt32(m.count))
            guard let first = m.first else { continue }
            w.u32(UInt32(first))
            for i in 1..<max(1, m.count) where i < m.count {
                let d = m[i] - m[i - 1]
                guard d > 0 && d < 65536 else { throw Failure.markGap }
                w.u16(UInt16(d))
            }
        }
        try w.data.write(to: voice.appendingPathComponent("marks.bin"), options: .atomic)
        return total
    }

    public enum Failure: LocalizedError {
        case markGap
        public var errorDescription: String? { "mark gap too large" }
    }
}
