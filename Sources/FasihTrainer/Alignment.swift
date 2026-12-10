import CTrainer
import Foundation

/// The forced alignment of the original's scripts/align.py, as pipeline_py.align runs it: a flat start, four
/// Viterbi passes, two more with optional pauses between words, and a final pass that writes work/align/ID.npy,
/// ID.phones and work/mono/ID.lab. Utterances are aligned in parallel and added to the totals in corpus order.
public enum Alignment {
    public enum Failure: LocalizedError {
        case badLabel(String)
        case nothingAligned
        public var errorDescription: String? {
            switch self {
            case .badLabel(let l): return "cannot parse label: \(l)"
            case .nothingAligned: return "no recording could be aligned"
            }
        }
    }

    struct Utterance {
        var index: Int          // 1-based: lab0/u_INDEX.lab
        var id: String
        var phones: [Int32]
        var wordEnd: [UInt8]
    }

    static let pause = "pau"

    /// The phones and word ends of every labelled utterance with features (align.py load_phones, `ready`).
    static func utterances(_ root: TrainingRoot, _ language: TrainingLanguage, phoneIDs: inout [String: Int32]) throws -> [Utterance] {
        let format = try LabelFormat(labelling: TrainingData.languageFolder(language).appendingPathComponent("labelling.xml"))
        guard let ni = format.index(of: "name"), let bi = format.index(of: "pos_in_word_bw") else { throw Failure.badLabel("labelling.xml") }
        var out: [Utterance] = []
        for (k, id) in try root.readIDs().enumerated() where FileManager.default.fileExists(atPath: Features.mgcURL(root, id).path) {
            var phones: [Int32] = [], ends: [UInt8] = []
            for (_, _, label) in try LabelFormat.readLab(root.lab0.appendingPathComponent("u_\(k + 1).lab")) {
                guard let g = format.parse(label) else { throw Failure.badLabel(label) }
                let name = g[ni]
                let pid = phoneIDs[name] ?? { let n = Int32(phoneIDs.count); phoneIDs[name] = n; return n }()
                phones.append(pid)
                ends.append(g[bi] == "1" ? 1 : 0)
            }
            out.append(Utterance(index: k + 1, id: id, phones: phones, wordEnd: ends))
        }
        return out
    }

    static func observations(_ root: TrainingRoot, _ id: String) -> (obs: [Float], frames: Int)? {
        guard let d = try? Data(contentsOf: Features.mgcURL(root, id)) else { return nil }
        let mgc: [Float] = d.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        let frames = mgc.count / (Features.order + 1)
        var obs = [Float](repeating: 0, count: frames * Int(CTR_ALIGN_DIM))
        ctr_align_observations(mgc, Int32(frames), &obs)
        return (obs, frames)
    }

    /// One pass over the utterances: each aligned on its own (in parallel), then added in order.
    static func pass(_ root: TrainingRoot, _ utts: [Utterance], workers: Int,
                     _ job: (Utterance, [Float], Int) -> OpaquePointer?, _ visit: (Utterance, OpaquePointer) throws -> Void) throws -> OpaquePointer {
        let totals = ctr_align_totals_new()!
        let batch = max(1, workers) * 4
        var start = 0
        while start < utts.count {
            let part = Array(utts[start..<min(utts.count, start + batch)])
            let results = UnsafeMutablePointer<OpaquePointer?>.allocate(capacity: part.count)
            results.initialize(repeating: nil, count: part.count)
            DispatchQueue.concurrentPerform(iterations: part.count) { k in
                guard let (obs, frames) = observations(root, part[k].id) else { return }
                results[k] = job(part[k], obs, frames)
            }
            defer { results.deallocate() }
            for k in 0..<part.count {
                guard let u = results[k] else { continue }
                ctr_align_merge(totals, u)
                try visit(part[k], u)
                ctr_align_utt_free(u)
            }
            start += batch
        }
        return totals
    }

    /// pipeline_py.align: everything up to work/mono/ID.lab (then Labels.makeAligned for work/full).
    public static func run(_ root: TrainingRoot, _ language: TrainingLanguage, workers: Int = ProcessInfo.processInfo.activeProcessorCount,
                           log: (String) -> Void = { _ in }) throws {
        var ids: [String: Int32] = [:]
        let utts = try utterances(root, language, phoneIDs: &ids)
        guard !utts.isEmpty else { throw Failure.nothingAligned }
        let pau = ids[pause] ?? -1
        let phoneCount = Int32(ids.count)
        var names = [String](repeating: "", count: ids.count)
        for (n, i) in ids { names[Int(i)] = n }
        log("\(utts.count) utterances with features")

        var totals = try pass(root, utts, workers: workers, { u, obs, frames in
            ctr_align_init_utterance(obs, Int32(frames), u.phones, Int32(u.phones.count))
        }, { _, _ in })
        var models = ctr_align_models_new(totals, phoneCount)!
        ctr_align_totals_free(totals)
        for pauses in [false, false, false, false, true, true] {
            var scores: [Double] = []
            totals = try pass(root, utts, workers: workers, { u, obs, frames in
                ctr_align_iterate_utterance(models, obs, Int32(frames), u.phones, u.wordEnd, Int32(u.phones.count), pau, pauses ? 1 : 0, 0)
            }, { _, u in scores.append(ctr_align_score(u)) })
            ctr_align_models_free(models)
            models = ctr_align_models_new(totals, phoneCount)!
            ctr_align_totals_free(totals)
            log("iter\(pauses ? " (pauses)" : "") ok=\(scores.count) avg_ll/frame=\(String(format: "%.3f", scores.reduce(0, +) / Double(max(1, scores.count))))")
        }
        defer { ctr_align_models_free(models) }

        try TrainingRoot.makeDirectory(root.align)
        try TrainingRoot.makeDirectory(root.mono)
        var aligned = 0
        totals = try pass(root, utts, workers: workers, { u, obs, frames in
            ctr_align_iterate_utterance(models, obs, Int32(frames), u.phones, u.wordEnd, Int32(u.phones.count), pau, 1, 1)
        }, { utt, u in
            let n = Int(ctr_align_segments(u, nil))
            guard n > 0 else { return }
            var seg = [Int32](repeating: 0, count: n * 5)
            ctr_align_segments(u, &seg)
            try write(root, utt.id, segments: seg, names: names)
            aligned += 1
        })
        ctr_align_totals_free(totals)
        log("final ok=\(aligned)")
        if aligned == 0 { throw Failure.nothingAligned }
    }

    /// align/ID.npy (int32 rows: unit, state, start, end), align/ID.phones and mono/ID.lab (HTK times, 5 ms frames).
    static func write(_ root: TrainingRoot, _ id: String, segments seg: [Int32], names: [String]) throws {
        let n = seg.count / 5
        var rows: [Int32] = []
        rows.reserveCapacity(n * 4)
        var units: [(phone: Int32, start: Int32, end: Int32)] = []
        for k in 0..<n {
            let p = seg[5 * k], ui = Int(seg[5 * k + 1]), j = seg[5 * k + 2], s = seg[5 * k + 3], e = seg[5 * k + 4]
            rows += [Int32(ui), j, s, e]
            if ui < units.count { units[ui].end = e } else { units.append((p, s, e)) }
        }
        try Npy.write(int32: rows, shape: [n, 4], to: root.align.appendingPathComponent(id + ".npy"))
        try (units.map { names[Int($0.phone)] }.joined(separator: " ") + "\n")
            .write(to: root.align.appendingPathComponent(id + ".phones"), atomically: true, encoding: .utf8)
        try units.map { "\(Int($0.start) * 50000) \(Int($0.end) * 50000) \(names[Int($0.phone)])\n" }.joined()
            .write(to: root.mono.appendingPathComponent(id + ".lab"), atomically: true, encoding: .utf8)
    }
}

/// numpy's .npy files (format 1.0, little-endian, C order), byte for byte as np.save writes them.
public enum Npy {
    public static func header(descr: String, shape: [Int]) -> Data {
        let dims = shape.count == 1 ? "(\(shape[0]),)" : "(" + shape.map(String.init).joined(separator: ", ") + ")"
        var h = "{'descr': '\(descr)', 'fortran_order': False, 'shape': \(dims), }"
        // numpy's spare room for growing the first axis in place (GROWTH_AXIS_MAX_DIGITS = 21), then padding so that
        // the data starts on a multiple of 64 bytes (a whole 64 more when it already would)
        if let first = shape.first { h += String(repeating: " ", count: max(0, 21 - String(first).count)) }
        let hlen = h.utf8.count + 1
        h += String(repeating: " ", count: 64 - (10 + hlen) % 64) + "\n"
        var d = Data([0x93] + Array("NUMPY".utf8) + [1, 0])
        withUnsafeBytes(of: UInt16(h.utf8.count).littleEndian) { d.append(contentsOf: $0) }
        d.append(contentsOf: Array(h.utf8))
        return d
    }

    public static func write(int32 values: [Int32], shape: [Int], to url: URL) throws {
        var d = header(descr: "<i4", shape: shape)
        values.withUnsafeBytes { d.append(contentsOf: $0) }
        try d.write(to: url, options: .atomic)
    }

    public static func write(float64 values: [Double], shape: [Int], to url: URL) throws {
        var d = header(descr: "<f8", shape: shape)
        values.withUnsafeBytes { d.append(contentsOf: $0) }
        try d.write(to: url, options: .atomic)
    }

    public static func write(float32 values: [Float], shape: [Int], to url: URL) throws {
        var d = header(descr: "<f4", shape: shape)
        values.withUnsafeBytes { d.append(contentsOf: $0) }
        try d.write(to: url, options: .atomic)
    }
}
