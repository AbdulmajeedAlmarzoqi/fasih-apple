import CTrainer
import Foundation

/// The statistics and questions of a compact voice: the original trainer's scripts/train.py stats and
/// scripts/labels.py build_questions (Riad Assoum, Fasih, GPL-3.0). The files are the original's: codes.npy,
/// vocab.json, durs.npy, offsets.json and st_{mgc,bap,lf0}_{state}.npy in the training folder.
public enum CompactStats {
    static let states = 5
    static let bapDim = 7

    public struct Options: Sendable {
        public var mgcDim = 40
        public var mgcFolder = "feat2"
        public var voicedOK: Set<String> = []
        public var lf0Clean = false
        public var lf0Only = false
        public init() {}
    }

    /// The phones forced unvoiced in states 1-3 (train.py VOICELESS), minus voicedOK.
    static func voiceless(_ language: TrainingLanguage, voicedOK: Set<String>) -> Set<String> {
        var v: Set<String>
        switch language {
        case .english: v = ["p", "t", "k", "f", "s", "sh", "th", "hh", "ch"]
        case .french: v = ["p", "t", "k", "f", "s", "sh"]
        case .arabic, .arabicEnglish: v = ["s", "S", "sh", "f", "th", "x", "H", "h", "t", "T", "k", "q", "Q", "p", "ch"]
        // 2.2: German, Norwegian and Turkish phones are written in capitals
        case .german: v = ["P", "T", "K", "F", "S", "SH", "C", "X", "H", "Q", "PF", "TS", "TSH"]
        case .norwegian: v = ["P", "T", "K", "F", "S", "SJ", "RS", "KJ", "H", "RT"]
        case .turkish: v = ["P", "T", "K", "KY", "F", "S", "SH", "H", "TSH"]
        }
        if language == .arabicEnglish { v.formUnion(["p", "t", "k", "f", "s", "sh", "th", "hh", "ch"].map { "e" + $0 }) }
        return v.subtracting(voicedOK)
    }

    // ------------------------------------------------------------ files

    /// The header train.py's stats writes for st_*.npy (a fixed 128 bytes).
    static func statsHeader(rows: Int, cols: Int) -> Data {
        var d = "{'descr': '<f4', 'fortran_order': False, 'shape': (\(rows), \(cols)), }"
        d += String(repeating: " ", count: max(0, 117 - d.utf8.count)) + "\n"
        var out = Data([0x93] + Array("NUMPY".utf8) + [1, 0])
        withUnsafeBytes(of: UInt16(d.utf8.count).littleEndian) { out.append(contentsOf: $0) }
        out.append(contentsOf: Array(d.utf8))
        return out
    }

    /// Python's json.dumps of a string (ensure_ascii as asked).
    static func json(_ s: String, ascii: Bool) -> String {
        var o = "\""
        for u in s.unicodeScalars {
            switch u {
            case "\"": o += "\\\""
            case "\\": o += "\\\\"
            case "\n": o += "\\n"
            case "\r": o += "\\r"
            case "\t": o += "\\t"
            case "\u{8}": o += "\\b"
            case "\u{C}": o += "\\f"
            default:
                if u.value < 0x20 || (ascii && u.value > 0x7E) {
                    if u.value > 0xFFFF {
                        let v = u.value - 0x10000
                        o += String(format: "\\u%04x\\u%04x", 0xD800 + (v >> 10), 0xDC00 + (v & 0x3FF))
                    } else {
                        o += String(format: "\\u%04x", u.value)
                    }
                } else {
                    o.unicodeScalars.append(u)
                }
            }
        }
        return o + "\""
    }

    /// The values of a .npy file of int32 or float32 (any header), with its shape.
    public static func readNpy<T>(_ url: URL, as: T.Type) throws -> (values: [T], shape: [Int]) {
        let d = try Data(contentsOf: url, options: .mappedIfSafe)
        guard d.count > 10, d.prefix(6) == Data([0x93] + Array("NUMPY".utf8)) else { throw PremiumVoice.Failure.format(url.lastPathComponent) }
        let major = d[d.startIndex + 6]
        let hlen = major == 1 ? PremiumVoice.u16(d, 8) : PremiumVoice.u32(d, 8)
        let start = (major == 1 ? 10 : 12) + hlen
        let header = String(decoding: d[(d.startIndex + (major == 1 ? 10 : 12))..<(d.startIndex + start)], as: UTF8.self)
        var shape: [Int] = []
        if let a = header.range(of: "'shape': ("), let b = header[a.upperBound...].firstIndex(of: ")") {
            shape = header[a.upperBound..<b].split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        }
        let count = shape.reduce(1, *)
        let values: [T] = d.withUnsafeBytes { raw in
            Array(UnsafeBufferPointer(start: raw.baseAddress!.advanced(by: start).assumingMemoryBound(to: T.self), count: count))
        }
        return (values, shape)
    }

    // ------------------------------------------------------------ stats

    /// cmd_stats into root/work/<train>: one pass over the corpus, every utterance in parallel, written in order.
    @discardableResult
    public static func run(_ root: TrainingRoot, train: String, language: TrainingLanguage, options: Options,
                           log: (String) -> Void = { _ in }) throws -> Int {
        let tr = root.work.appendingPathComponent(train, isDirectory: true)
        try TrainingRoot.makeDirectory(tr)
        let format = try LabelFormat(labelling: TrainingData.languageFolder(language).appendingPathComponent("labelling.xml"))
        let names = format.fields.map(\.name), nf = names.count
        guard let ni = names.firstIndex(of: "name") else { throw Alignment.Failure.badLabel("labelling.xml") }
        let unvoiced = voiceless(language, voicedOK: options.voicedOK)
        let ids = try root.readIDs()
        let kinds = options.lf0Only ? ["lf0"] : ["mgc", "bap", "lf0"]
        let cols = ["mgc": 1 + 2 * 3 * options.mgcDim, "bap": 1 + 2 * 3 * bapDim, "lf0": 10]
        var handles: [String: FileHandle] = [:]
        for k in kinds { for j in 0..<states {
            let u = tr.appendingPathComponent("st_\(k)_\(j).npy")
            FileManager.default.createFile(atPath: u.path, contents: statsHeader(rows: 100_000_000_000, cols: cols[k]!))
            handles["\(k)_\(j)"] = try FileHandle(forWritingTo: u)
            try handles["\(k)_\(j)"]!.seekToEnd()
        } }
        defer { handles.values.forEach { try? $0.close() } }
        var fvals = [[String: Int32]](repeating: [:], count: nf)
        var rawCodes: [Int32] = [], durs: [Float] = [], offsets: [(String, Int, Int)] = []

        struct Utt { var labels: [[String]]; var dur: [Float]; var rows: [String: [Float]] }
        let batch = max(1, ProcessInfo.processInfo.activeProcessorCount) * 4
        var b0 = 0
        while b0 < ids.count {
            let part = Array(ids[b0..<min(ids.count, b0 + batch)])
            let results = Locked([Result<Utt, Error>?](repeating: nil, count: part.count))
            DispatchQueue.concurrentPerform(iterations: part.count) { k in
                let uid = part[k]
                let full = root.full.appendingPathComponent(uid + ".lab"), al = root.align.appendingPathComponent(uid + ".npy")
                guard FileManager.default.fileExists(atPath: full.path), FileManager.default.fileExists(atPath: al.path) else { return }
                let r = Result<Utt, Error> {
                    let labs = try LabelFormat.readLab(full)
                    let (segs, shape) = try readNpy(al, as: Int32.self)
                    let nseg = shape.first ?? 0
                    let nunits = Int((0..<nseg).map { segs[4 * $0] }.max() ?? -1) + 1
                    guard nunits == labs.count else { throw PremiumVoice.Failure.format("unit mismatch \(uid) \(nunits) \(labs.count)") }
                    let parsed = try labs.map { l -> [String] in
                        guard let g = format.parse(l.label) else { throw Alignment.Failure.badLabel(l.label) }
                        return g
                    }
                    let bap = try UnitDatabase.floats(Features.bapURL(root, uid))
                    let mgc = options.lf0Only ? [] : try UnitDatabase.floats(root.work.appendingPathComponent("\(options.mgcFolder)/mgc/\(uid).mgc"))
                    let lf0 = try UnitDatabase.floats(Features.lf0URL(root, uid))
                    let vl = parsed.map { unvoiced.contains($0[ni]) ? UInt8(1) : 0 }
                    var dur = [Float](repeating: 0, count: nunits * states)
                    var mrows = options.lf0Only ? [] : [Float](repeating: 0, count: nunits * states * cols["mgc"]!)
                    var brows = options.lf0Only ? [] : [Float](repeating: 0, count: nunits * states * cols["bap"]!)
                    var lrows = [Float](repeating: 0, count: nunits * states * 10)
                    mrows.withUnsafeMutableBufferPointer { mp in
                        brows.withUnsafeMutableBufferPointer { bp in
                            _ = ctr_hts_stats_utterance(mgc, Int32(mgc.count / max(1, options.mgcDim)), Int32(options.mgcDim), options.lf0Only ? 1 : 0,
                                                        bap, Int32(bap.count / bapDim), lf0, Int32(lf0.count), segs, Int32(nseg), Int32(nunits),
                                                        vl, options.lf0Clean ? 1 : 0, &dur, options.lf0Only ? nil : mp.baseAddress,
                                                        options.lf0Only ? nil : bp.baseAddress, &lrows)
                        }
                    }
                    var rows = ["lf0": lrows]
                    if !options.lf0Only { rows["mgc"] = mrows; rows["bap"] = brows }
                    return Utt(labels: parsed, dur: dur, rows: rows)
                }
                results.withLock { $0[k] = r }
            }
            for (k, r) in results.value.enumerated() {
                guard let r else { continue }
                let u: Utt
                do { u = try r.get() } catch { log("\(error.localizedDescription)"); continue }
                offsets.append((part[k], durs.count / states, u.labels.count))
                for g in u.labels {
                    for (f, v) in g.enumerated() {
                        let c = fvals[f][v] ?? { let c = Int32(fvals[f].count); fvals[f][v] = c; return c }()
                        rawCodes.append(c)
                    }
                }
                durs += u.dur
                // st_{k}_{j}: the rows of state j of every unit, one after another
                for kind in kinds {
                    let rows = u.rows[kind]!, c = cols[kind]!
                    for j in 0..<states {
                        var block = [Float]()
                        block.reserveCapacity(u.labels.count * c)
                        for unit in 0..<u.labels.count { block += rows[((unit * states) + j) * c..<((unit * states) + j + 1) * c] }
                        try block.withUnsafeBytes { try handles["\(kind)_\(j)"]!.write(contentsOf: $0) }
                    }
                }
            }
            b0 += batch
        }
        let n = durs.count / states
        for kind in kinds { for j in 0..<states {
            let h = handles["\(kind)_\(j)"]!
            try h.seek(toOffset: 0)
            try h.write(contentsOf: statsHeader(rows: n, cols: cols[kind]!))
        } }
        // codes: each field's values sorted as Python sorts them
        var vocab: [[String]] = []
        var codes = [Int32](repeating: 0, count: n * nf)
        for f in 0..<nf {
            let vals = fvals[f].keys.sorted { $0.pyLess($1) }
            vocab.append(vals)
            var perm = [Int32](repeating: 0, count: vals.count)
            for (c, v) in vals.enumerated() { perm[Int(fvals[f][v]!)] = Int32(c) }
            for r in 0..<n { codes[r * nf + f] = perm[Int(rawCodes[r * nf + f])] }
        }
        try Npy.write(int32: codes, shape: [n, nf], to: tr.appendingPathComponent("codes.npy"))
        try ("{" + offsets.map { "\(json($0.0, ascii: true)): [\($0.1), \($0.2)]" }.joined(separator: ", ") + "}")
            .write(to: tr.appendingPathComponent("offsets.json"), atomically: true, encoding: .utf8)
        try Npy.write(float32: durs, shape: [n, states], to: tr.appendingPathComponent("durs.npy"))
        // a Python dict: a repeated field name ("none") keeps its first place and its last values
        var keys: [String] = [], last: [String: [String]] = [:]
        for (name, vals) in zip(names, vocab) { if last[name] == nil { keys.append(name) }; last[name] = vals }
        try ("{" + keys.map { "\(json($0, ascii: false)): [" + last[$0]!.map { json($0, ascii: false) }.joined(separator: ", ") + "]" }
            .joined(separator: ", ") + "}").write(to: tr.appendingPathComponent("vocab.json"), atomically: true, encoding: .utf8)
        log("stats: \(n) phones")
        return n
    }

    // ------------------------------------------------------------ questions

    public struct Question: Sendable, Equatable {
        public var name: String
        public var field: String
        public var values: [String]
        public var patterns: [String]
    }

    static let phoneFields = ["prev_prev_name", "prev_name", "name", "next_name", "next_next_name"]

    /// labels.py build_questions: per field (labelling order) one question per value; for the phone fields also the
    /// phonetic classes and five combinations; for the others "≤ t" for numbers up to 20. Empty, complete and repeated
    /// sets are left out.
    static func questions(fields: [LabelFormat.Field], vocab: [String: [String]], phones: [(String, [String: String])]) -> [Question] {
        var qs: [Question] = []
        var seen = Set<String>()
        let pos = Dictionary(fields.enumerated().map { ($1.name, $0) }, uniquingKeysWith: { a, _ in a })
        func pats(_ fi: Int, _ vals: [String]) -> [String] {
            let f = fields[fi]
            return vals.map { fi == 0 ? "\($0)\(f.right)*" : fi == fields.count - 1 ? "*\(f.left)\($0)" : "*\(f.left)\($0)\(f.right)*" }
        }
        func add(_ name: String, _ field: String, _ vals: [String]) {
            let all = vocab[field] ?? []
            let vals = Set(vals).intersection(all).sorted { $0.pyLess($1) }
            if vals.isEmpty || vals.count == all.count { return }
            let key = field + "\u{1}" + vals.joined(separator: "\u{1}")
            if seen.contains(key) { return }
            seen.insert(key)
            qs.append(Question(name: name, field: field, values: vals, patterns: pats(pos[field]!, vals)))
        }
        // (attribute, value) -> phones, sorted by attribute then value
        var classes: [String: [String]] = [:]
        var classKeys: [(String, String)] = []
        for (ph, at) in phones {
            for (k, v) in at {
                let key = k + "\u{1}" + v
                if classes[key] == nil { classKeys.append((k, v)) }
                classes[key, default: []].append(ph)
            }
        }
        classKeys.sort { $0.0.pyLess($1.0) || ($0.0 == $1.0 && $0.1.pyLess($1.1)) }
        let attrs = Dictionary(phones.map { ($0.0, $0.1) }, uniquingKeysWith: { a, _ in a })
        for f in fields where f.name != "none" {
            guard let vals = vocab[f.name] else { continue }
            if phoneFields.contains(f.name) {
                for v in vals { add("\(f.name)==\(v)", f.name, [v]) }
                for (k, v) in classKeys { add("\(f.name)_\(k)==\(v)", f.name, classes[k + "\u{1}" + v]!) }
                for (k1, v1, k2, v2) in [("vc", "+", "vlng", "l"), ("vc", "-", "emph", "+"), ("cvox", "+", "ctype", "f"),
                                         ("cvox", "-", "ctype", "s"), ("cplace", "phar", "cvox", "+")] {
                    let phs = phones.map(\.0).filter { attrs[$0]?[k1] == v1 && attrs[$0]?[k2] == v2 }
                    add("\(f.name)_\(k1)==\(v1)&&\(k2)==\(v2)", f.name, phs)
                }
            } else {
                for v in vals { add("\(f.name)==\(v)", f.name, [v]) }
                // str.isdigit: decimal digits only (no sign)
                let nums = vals.filter { !$0.isEmpty && $0.unicodeScalars.allSatisfy { ("0"..."9").contains($0) } }.compactMap { Int($0) }.sorted()
                if nums.count > 2 {
                    for t in nums.dropLast() {
                        if t > 20 { break }
                        add("\(f.name)<=\(t)", f.name, nums.filter { $0 <= t }.map(String.init))
                    }
                }
            }
        }
        return qs
    }
}
