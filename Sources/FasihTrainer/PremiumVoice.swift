import CRHVoice
import CTrainer
import Foundation

/// The finishing stages of a premium voice, as the original trainer runs them (pipeline_py.premium and prune):
/// the recordings as Opus (unit/src/us_encode.cpp), the lossless compaction (unit/compact_voice.py), the weights and
/// voice.info, and the pruning of units the voice never chooses (us_usage.cpp, prune_voice.py, prune_audio.py).
public enum PremiumVoice {
    public enum Failure: LocalizedError {
        case engine(String), format(String)
        public var errorDescription: String? {
            switch self {
            case .engine(let m): return m
            case .format(let f): return "\(f) has an unexpected format"
            }
        }
    }

    /// The original trainer's selection weights (max_cands 150; the shell recipe uses 60).
    public static let weights = "join_f0 12\nmax_cands 150\nling 0.5\ndur 0.6\nf0 0.6\nspec 0.4\njoin 1.5\njoin_base_edge 3\nvocoder 0\n"

    /// fasih-us-encode VOICE 48 celt 0: Opus's CELT mode at 48 kb/s (it keeps the 4–8 kHz band of س ش ص whole).
    /// Audio farther than keepMilliseconds from every unit is encoded as silence: Fasih 2.2's 165 ms (125 left the
    /// start of the decoder's pre-roll silent).
    public static func encode(_ voice: URL, kbps: Int = 48, keepMilliseconds: Int = 165) throws {
        var error = [CChar](repeating: 0, count: 512)
        if ctr_opus_encode_voice(voice.path, Int32(kbps), 1, 0, Int32(keepMilliseconds), &error, UInt(error.count)) != 0 {
            throw Failure.engine(String(cString: error))
        }
    }

    // ------------------------------------------------------------ little-endian access

    static func u16(_ d: Data, _ o: Int) -> Int { Int(d[d.startIndex + o]) | Int(d[d.startIndex + o + 1]) << 8 }
    static func u32(_ d: Data, _ o: Int) -> Int { u16(d, o) | u16(d, o + 2) << 16 }
    static func u64(_ d: Data, _ o: Int) -> Int { u32(d, o) | u32(d, o + 4) << 32 }
    static func put32(_ d: inout Data, _ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { d.append(contentsOf: $0) } }
    static func put64(_ d: inout Data, _ v: Int) { withUnsafeBytes(of: UInt64(v).littleEndian) { d.append(contentsOf: $0) } }
    static func put16(_ d: inout Data, _ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }

    struct UnitsHeader {
        var units: Int, recordings: Int, joinDim: Int, contextBytes: Int, rate: Int
        init(_ d: Data) {
            units = u32(d, 8); recordings = u32(d, 12); joinDim = u32(d, 16); contextBytes = u32(d, 20); rate = u32(d, 24)
        }
    }

    // ------------------------------------------------------------ compact_voice.py

    /// units.bin FSUV0002 → FSUV0003: a unit's right edge is stored once when the next unit of its recording starts
    /// where it ends with the same bytes; audio.opa FSOP0001 → FSOP0002: 16-bit packet sizes for the offset tables.
    public static func compact(_ voice: URL) throws {
        try compactUnits(voice.appendingPathComponent("units.bin"))
        let audio = voice.appendingPathComponent("audio.opa")
        if FileManager.default.fileExists(atPath: audio.path) { try compactAudio(audio) }
    }

    static func compactUnits(_ url: URL) throws {
        let d = try Data(contentsOf: url)
        guard d.prefix(8) == Data("FSUV0002".utf8) else { return }   // already compact
        let h = UnitsHeader(d)
        let p = 28 + 4 * h.joinDim + 20 * h.recordings
        let rec = 16 + h.contextBytes + 4 * (h.joinDim + 1), o = 16 + h.contextBytes, e = 2 * (h.joinDim + 1)
        guard d.count >= p + h.units * rec else { throw Failure.format("units.bin") }
        var shared = [Bool](repeating: false, count: h.units)
        d.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            for i in 0..<max(0, h.units - 1) {
                let r = p + i * rec, n = r + rec
                shared[i] = u32(d, n + 4) == u32(d, r + 4) && u32(d, n + 8) == u32(d, r + 12)
                    && memcmp(raw.baseAddress! + r + o + e, raw.baseAddress! + n + o, e) == 0
            }
        }
        var out = Data("FSUV0003".utf8)
        out.append(d[(d.startIndex + 8)..<(d.startIndex + p)])
        var bits = [UInt8](repeating: 0, count: (h.units + 7) / 8)
        for i in 0..<h.units where shared[i] { bits[i / 8] |= UInt8(1 << (i % 8)) }
        out.append(contentsOf: bits)
        for i in 0..<h.units { let r = d.startIndex + p + i * rec; out.append(d[r..<(r + o + e)]) }
        for i in 0..<h.units where !shared[i] { let r = d.startIndex + p + i * rec + o + e; out.append(d[r..<(r + e)]) }
        try out.write(to: url, options: .atomic)
    }

    static func compactAudio(_ url: URL) throws {
        let d = try Data(contentsOf: url, options: .mappedIfSafe)
        guard d.prefix(8) == Data("FSOP0001".utf8) else { return }
        let nutt = u32(d, 8)
        var out = Data("FSOP0002".utf8)
        out.append(d[(d.startIndex + 8)..<(d.startIndex + 24)])
        var body = Data(), table: [(Int, Int, Int)] = []
        for i in 0..<nutt {
            let off = u64(d, 24 + 16 * i), nf = u32(d, 32 + 16 * i), ns = u32(d, 36 + 16 * i)
            table.append((body.count, nf, ns))
            for f in 0..<nf {
                let size = u32(d, off + 4 * (f + 1)) - u32(d, off + 4 * f)
                guard size < 65536 else { throw Failure.format("audio.opa") }
                put16(&body, size)
            }
            let start = off + 4 * (nf + 1), total = u32(d, off + 4 * nf)
            body.append(d[(d.startIndex + start)..<(d.startIndex + start + total)])
        }
        let base = 24 + 16 * nutt
        for (off, nf, ns) in table { put64(&out, base + off); put32(&out, nf); put32(&out, ns) }
        out.append(body)
        try out.write(to: url, options: .atomic)
    }

    /// weights.txt and voice.info (format 3: a premium voice), as pipeline_py.premium writes them.
    public static func writeVoiceFiles(_ voice: URL, name: String, language: TrainingLanguage, gender: Trainer.Gender) throws {
        let w = voice.appendingPathComponent("weights.txt")
        if !TrainingRoot.ok(w) { try weights.write(to: w, atomically: true, encoding: .utf8) }
        try "name=\(name)\nlanguage=\(language.rawValue)\ngender=\(gender.rawValue)\nformat=3\nrevision=1\n"
            .write(to: voice.appendingPathComponent("voice.info"), atomically: true, encoding: .utf8)
    }

    // ------------------------------------------------------------ pruning

    /// pipeline_py.prune: every recording's sentence spoken by the voice without its own recording; units never
    /// chosen, and not next to a chosen one in their recording, are marked removed (quality 255), and the Opus frames
    /// no kept unit can reach become empty packets. Starts again from the unpruned files when run again.
    @discardableResult
    public static func prune(_ root: TrainingRoot, voice: URL) throws -> (kept: Int, units: Int) {
        let fm = FileManager.default
        for f in ["units.bin", "audio.opa"] {
            let u = voice.appendingPathComponent(f), saved = voice.appendingPathComponent(f + ".unpruned")
            if !fm.fileExists(atPath: saved.path) { try fm.copyItem(at: u, to: saved) }
            try? fm.removeItem(at: u)
            try fm.copyItem(at: saved, to: u)
        }
        let ids = try UnitDatabase.recordings(root)
        var text: [String: String] = [:]
        for l in try CorpusLine.read(root.textTSV) { text[l.id] = l.text }
        var utts: [Int64] = [], files: [String] = [], types: [CChar] = []
        for (i, id) in ids.enumerated() {
            let t = (text[id] ?? "").pyStrip()
            utts.append(Int64(i))
            let lab = root.full.appendingPathComponent(id + ".lab")
            // 2.2: a missing label is an error, not a sentence quietly left out
            guard FileManager.default.fileExists(atPath: lab.path) else {
                throw Failure.engine("no label for \(id): the alignment is incomplete")
            }
            files.append(lab.path)
            types.append(CChar(UInt8(ascii: t.hasSuffix("?") || t.hasSuffix("؟") ? "q" : t.hasSuffix("!") ? "e" : "s")))
        }
        let units = voice.appendingPathComponent("units.bin")
        var d = try Data(contentsOf: units)
        guard d.prefix(8) == Data("FSUV0003".utf8) else { throw Failure.format("units.bin") }
        let h = UnitsHeader(d)
        var uses = [UInt32](repeating: 0, count: h.units)
        var error = [CChar](repeating: 0, count: 512)
        let cFiles = files.map { strdup($0) }
        defer { cFiles.forEach { free($0) } }
        let status = cFiles.map { UnsafePointer($0) }.withUnsafeBufferPointer { fp in
            fasih_units_usage(voice.path, Int32(ids.count), utts, fp.baseAddress, types, &uses, UInt(h.units), &error, UInt(error.count))
        }
        if status != 0 { throw Failure.engine(String(cString: error)) }
        // Fasih 2.2 (pipeline_py.prune, prune_voice.py): an empty report would remove every unit
        guard uses.contains(where: { $0 > 0 }) else { throw Failure.engine("the usage report is empty: nothing would be kept") }
        // prune_voice.py: the units used, and their neighbours in the same recording
        let rec = 16 + h.contextBytes + 2 * (h.joinDim + 1), start = 28 + 4 * h.joinDim + 20 * h.recordings + (h.units + 7) / 8
        let utt = (0..<h.units).map { u32(d, start + $0 * rec + 4) }
        let k0 = uses.map { $0 > 0 }
        var keep = k0
        for i in 0..<max(0, h.units - 1) {
            if k0[i + 1] && utt[i] == utt[i + 1] { keep[i] = true }
            if k0[i] && utt[i + 1] == utt[i] { keep[i + 1] = true }
        }
        for i in 0..<h.units where !keep[i] { d[d.startIndex + start + i * rec + 3] = 255 }
        try d.write(to: units, options: .atomic)
        try pruneAudio(voice, keepMilliseconds: 165)   // prune_audio.py's default, 165 ms since Fasih 2.2
        return (keep.filter { $0 }.count, h.units)
    }

    /// prune_audio.py: Opus frames farther than keepMilliseconds from every kept unit become empty packets; the
    /// packets kept are the same bytes. Fasih 2.2: 165 ms, as the engine reads up to 60 ms around a piece and the
    /// decoder starts 80 ms before that.
    static func pruneAudio(_ voice: URL, keepMilliseconds: Double) throws {
        let u = try Data(contentsOf: voice.appendingPathComponent("units.bin"))
        let h = UnitsHeader(u)
        let rec = 16 + h.contextBytes + 2 * (h.joinDim + 1), start = 28 + 4 * h.joinDim + 20 * h.recordings + (h.units + 7) / 8
        let margin = Int(Double(h.rate) * keepMilliseconds / 1000)
        var byUtt = [[(Int, Int)]](repeating: [], count: h.recordings)
        for i in 0..<h.units {
            let r = start + i * rec
            guard u[u.startIndex + r + 3] != 255 else { continue }
            byUtt[u32(u, r + 4)].append((u32(u, r + 8) - margin, u32(u, r + 12) + margin))
        }
        let url = voice.appendingPathComponent("audio.opa")
        let d = try Data(contentsOf: url, options: .mappedIfSafe)
        guard d.prefix(8) == Data("FSOP0002".utf8), u32(d, 8) == h.recordings else { throw Failure.format("audio.opa") }
        let fr = u32(d, 16), la = u32(d, 20)
        var out = Data("FSOP0002".utf8)
        out.append(d[(d.startIndex + 8)..<(d.startIndex + 24)])
        var body = Data(), table: [(Int, Int, Int)] = []
        for i in 0..<h.recordings {
            let off = u64(d, 24 + 16 * i), nf = u32(d, 32 + 16 * i), ns = u32(d, 36 + 16 * i)
            let sizes = (0..<nf).map { u16(d, off + 2 * $0) }
            var keep = [Bool](repeating: false, count: nf)
            for (lo, hi) in byUtt[i] {
                // frame f decodes stream samples [f*FR, (f+1)*FR): recording samples minus the lookahead
                let f0 = max(0, Int(floor(Double(lo + la) / Double(fr)))), f1 = min(nf, Int(floor(Double(hi + la) / Double(fr))) + 1)
                if f0 < f1 { for f in f0..<f1 { keep[f] = true } }
            }
            table.append((body.count, nf, ns))
            for f in 0..<nf { put16(&body, keep[f] ? sizes[f] : 0) }
            var p = off + 2 * nf
            for f in 0..<nf {
                if keep[f] { body.append(d[(d.startIndex + p)..<(d.startIndex + p + sizes[f])]) }
                p += sizes[f]
            }
        }
        let base = 24 + 16 * h.recordings
        for (off, nf, ns) in table { put64(&out, base + off); put32(&out, nf); put32(&out, ns) }
        out.append(body)
        try out.write(to: url, options: .atomic)
    }
}
