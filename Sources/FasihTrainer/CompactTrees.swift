import CTrainer
import Foundation

/// MDL decision-tree clustering of a compact voice: the original trainer's scripts/train.py trees (Riad Assoum,
/// Fasih, GPL-3.0). One tree for the durations and one per state of each stream (spectrum, pitch, aperiodicity),
/// grown at once. Each tree is kept as tree_{kind}_{state}.json and leafof_{kind}_{state}.npy in the training folder.
public enum CompactTrees {
    public struct Tree: Codable, Sendable {
        /// Per node: the question (-1 for a leaf), the yes and no children.
        public var question: [Int32], yes: [Int32], no: [Int32]
        /// The leaves' pdfs in node order, pdfSize floats each.
        public var pdfSize: Int
        public var pdfs: [Float]

        public var leafCount: Int { question.filter { $0 < 0 }.count }
        public func pdf(_ leaf: Int) -> ArraySlice<Float> { pdfs[(leaf * pdfSize)..<((leaf + 1) * pdfSize)] }
    }

    public struct Options: Sendable {
        public var mdl = 1.0
        public var onlyStreams: Set<String>?
        public var minOccMgc = 10.0
        public var minOccLf0 = 10.0
        public var durationFinalCap = 0.0
        public var durationFinalCount = 2
        public var durationSplitPause = false
        public init() {}
    }

    static func treeURL(_ tr: URL, _ kind: String, _ j: Int?) -> URL { tr.appendingPathComponent("tree_\(kind)_\(j.map(String.init) ?? "None").json") }
    static func leafURL(_ tr: URL, _ kind: String, _ j: Int?) -> URL { tr.appendingPathComponent("leafof_\(kind)_\(j.map(String.init) ?? "None").npy") }

    public static func load(_ tr: URL, _ kind: String, _ j: Int?) throws -> Tree {
        try JSONDecoder().decode(Tree.self, from: Data(contentsOf: treeURL(tr, kind, j)))
    }

    /// The training folder's vocabulary (vocab.json), field by field.
    static func vocab(_ tr: URL) throws -> [String: [String]] {
        guard let v = try JSONSerialization.jsonObject(with: Data(contentsOf: tr.appendingPathComponent("vocab.json"))) as? [String: [String]] else {
            throw PremiumVoice.Failure.format("vocab.json")
        }
        return v
    }

    /// questions.json as the original writes it (json.dump, ensure_ascii).
    static func questionsJSON(_ qs: [CompactStats.Question]) -> String {
        let j = { CompactStats.json($0, ascii: true) }
        return "[" + qs.map { q in
            "{\"name\": \(j(q.name)), \"field\": \(j(q.field)), \"values\": [" + q.values.map(j).joined(separator: ", ")
                + "], \"patterns\": [" + q.patterns.map(j).joined(separator: ", ") + "]}"
        }.joined(separator: ", ") + "]"
    }

    /// The questions grouped per field, in the order of each field's first question (question_matrices).
    struct Fields {
        var column: [Int32] = [], count: [Int32] = [], values: [Int32] = []
        var membership: [Double] = [], ids: [Int32] = []
    }

    static func fields(_ qs: [CompactStats.Question], names: [String], vocab: [String: [String]]) -> Fields {
        var order: [String] = [], per: [String: [Int]] = [:]
        for (i, q) in qs.enumerated() {
            if per[q.field] == nil { order.append(q.field) }
            per[q.field, default: []].append(i)
        }
        var F = Fields()
        for f in order {
            let vals = vocab[f] ?? [], idx = Dictionary(vals.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
            let qids = per[f]!
            F.column.append(Int32(names.firstIndex(of: f)!)); F.count.append(Int32(qids.count)); F.values.append(Int32(vals.count))
            for qi in qids {
                var row = [Double](repeating: 0, count: vals.count)
                for v in qs[qi].values { if let c = idx[v] { row[c] = 1 } }
                F.membership += row
                F.ids.append(Int32(qi))
            }
        }
        return F
    }

    final class Grown {
        let t: OpaquePointer
        init(_ t: OpaquePointer) { self.t = t }
        deinit { ctr_mdl_free(t) }
        func export(rows: Int) -> (Tree, [Int32]) {
            let n = Int(ctr_mdl_node_count(t)), size = Int(ctr_mdl_pdf_size(t))
            var q = [Int32](repeating: 0, count: n), y = q, no = q
            let leaves = (0..<n).count   // upper bound for the pdfs
            var pdfs = [Float](repeating: 0, count: leaves * size)
            var leafOf = [Int32](repeating: 0, count: rows)
            ctr_mdl_export(t, &q, &y, &no, &pdfs, &leafOf)
            let count = q.filter { $0 < 0 }.count
            return (Tree(question: q, yes: y, no: no, pdfSize: size, pdfs: Array(pdfs.prefix(count * size))), leafOf)
        }
    }

    static func grow(_ S32: [Float]?, _ S64: [Double]?, rows n: Int, K: Int, lf0: Bool, codes: [Int32], nf: Int, F: Fields,
                     mdl: Double, minOcc: Double, pdfGvar: [Double]? = nil) -> Grown? {
        let t: OpaquePointer?
        if let S64 {
            t = ctr_mdl_grow(nil, S64, Int64(n), Int32(K), lf0 ? 1 : 0, codes, Int32(nf), Int32(F.column.count), F.column, F.count,
                             F.values, F.membership, F.ids, mdl, minOcc, pdfGvar)
        } else {
            t = ctr_mdl_grow(S32, nil, Int64(n), Int32(K), lf0 ? 1 : 0, codes, Int32(nf), Int32(F.column.count), F.column, F.count,
                             F.values, F.membership, F.ids, mdl, minOcc, pdfGvar)
        }
        return t.map(Grown.init)
    }

    /// cmd_trees in root/work/<train>. A tree whose file is there is kept.
    public static func run(_ root: TrainingRoot, train: String, language: TrainingLanguage, options: Options,
                           log: @escaping @Sendable (String) -> Void = { _ in }) throws {
        let tr = root.work.appendingPathComponent(train, isDirectory: true)
        let (codes, shape) = try CompactStats.readNpy(tr.appendingPathComponent("codes.npy"), as: Int32.self)
        let n = shape[0], nf = shape[1]
        let vocab = try vocab(tr)
        let format = try LabelFormat(labelling: TrainingData.languageFolder(language).appendingPathComponent("labelling.xml"))
        let names = format.fields.map(\.name)
        let phones = try Models.phonemes(TrainingData.languageFolder(language).appendingPathComponent("phonemes.xml"))
        let qs = CompactStats.questions(fields: format.fields, vocab: vocab, phones: phones)
        try questionsJSON(qs).write(to: tr.appendingPathComponent("questions.json"), atomically: true, encoding: .utf8)
        let F = fields(qs, names: names, vocab: vocab)
        log("\(qs.count) questions")
        var jobs: [(String, Int?)] = [("dur", nil)]
        for k in ["mgc", "lf0", "bap"] { for j in 0..<CompactStats.states { jobs.append((k, j)) } }
        if let only = options.onlyStreams { jobs = jobs.filter { only.contains($0.0) } }
        jobs = jobs.filter { !FileManager.default.fileExists(atPath: treeURL(tr, $0.0, $0.1).path) }
        let nameCol = names.firstIndex(of: "name")!
        let failure = Locked<Error?>(nil)
        DispatchQueue.concurrentPerform(iterations: jobs.count) { k in
            let (kind, j) = jobs[k]
            do {
                let start = Date()
                var tree: Tree, leafOf: [Int32]
                if kind == "dur" {
                    (tree, leafOf) = try durationTree(tr, codes: codes, rows: n, nf: nf, vocab: vocab, nameCol: nameCol, qs: qs, F: F, options: options)
                } else {
                    let (S, sh) = try CompactStats.readNpy(tr.appendingPathComponent("st_\(kind)_\(j!).npy"), as: Float.self)
                    let minOcc = kind == "mgc" ? options.minOccMgc : kind == "lf0" ? options.minOccLf0 : 10.0
                    guard let g = grow(S, nil, rows: sh[0], K: sh[1], lf0: kind == "lf0", codes: codes, nf: nf, F: F, mdl: options.mdl, minOcc: minOcc) else {
                        throw PremiumVoice.Failure.engine("tree \(kind) \(j!)")
                    }
                    (tree, leafOf) = g.export(rows: n)
                }
                try Npy.write(int32: leafOf, shape: [n], to: leafURL(tr, kind, j))
                try JSONEncoder().encode(tree).write(to: treeURL(tr, kind, j), options: .atomic)
                log("tree \(kind) \(j.map(String.init) ?? "None"): \(tree.leafCount) leaves, \(String(format: "%.1f", Date().timeIntervalSince(start))) s")
            } catch {
                failure.withLock { if $0 == nil { $0 = error } }
            }
        }
        if let e = failure.value { throw e }
    }

    /// The duration tree: [1, d, d²] per phone (5 states), with the original's options: the last phones of each
    /// utterance limited to a multiple of their usual length, and pauses and speech sounds in separate subtrees.
    static func durationTree(_ tr: URL, codes: [Int32], rows n: Int, nf: Int, vocab: [String: [String]], nameCol: Int,
                             qs: [CompactStats.Question], F: Fields, options: Options) throws -> (Tree, [Int32]) {
        let ns = CompactStats.states
        var d = try CompactStats.readNpy(tr.appendingPathComponent("durs.npy"), as: Float.self).values.map(Double.init)
        let names = vocab["name"] ?? []
        let rowName = (0..<n).map { names[Int(codes[$0 * nf + nameCol])] }
        if options.durationFinalCap > 0 {
            // the last spoken phones of each utterance limited to cap × that phone's median length elsewhere
            var final = [Bool](repeating: false, count: n)
            for (o, c) in try offsets(tr) {
                let spoken = (o..<(o + c)).filter { !["pau", "sil", "x"].contains(rowName[$0]) }
                for k in spoken.suffix(options.durationFinalCount) { final[k] = true }
            }
            let tot = (0..<n).map { r in (0..<ns).reduce(0.0) { $0 + d[r * ns + $1] } }
            func median(_ v: [Double]) -> Double {
                let s = v.sorted(), c = s.count
                return c % 2 == 1 ? s[c / 2] : (s[c / 2 - 1] + s[c / 2]) / 2
            }
            let notFinal = (0..<n).filter { !final[$0] }.map { tot[$0] }
            var med: [String: Double] = [:]
            for ph in Set(rowName) {
                let m = (0..<n).filter { rowName[$0] == ph && !final[$0] }.map { tot[$0] }
                med[ph] = m.count >= 5 ? median(m) : median(notFinal)
            }
            for r in 0..<n {
                let lim = options.durationFinalCap * med[rowName[r]]!
                if final[r] && tot[r] > lim { for j in 0..<ns { d[r * ns + j] *= lim / tot[r] } }
            }
        }
        // S = [1, d, d²]
        let K = 1 + 2 * ns
        var S = [Double](repeating: 0, count: n * K)
        for r in 0..<n {
            S[r * K] = 1
            for j in 0..<ns { let v = d[r * ns + j]; S[r * K + 1 + j] = v; S[r * K + 1 + ns + j] = v * v }
        }
        let pauQ = qs.indices.first { qs[$0].field == "name" && qs[$0].values == ["pau"] }
        guard options.durationSplitPause, let pq = pauQ else {
            guard let g = grow(nil, S, rows: n, K: K, lf0: false, codes: codes, nf: nf, F: F, mdl: options.mdl, minOcc: 5) else {
                throw PremiumVoice.Failure.engine("tree dur")
            }
            return g.export(rows: n)
        }
        // pauses and speech sounds: each side grown on all rows with the other side's statistics zeroed; the pdfs keep
        // the variance floor of the whole statistics (Stream("dur", S) in the original)
        let isPause = (0..<n).map { rowName[$0] == "pau" }
        var tot = [Double](repeating: 0, count: K)
        for r in 0..<n { for k in 0..<K { tot[k] += S[r * K + k] } }
        let gvar = (0..<ns).map { k -> Double in let m = tot[1 + k] / tot[0]; return tot[1 + ns + k] / tot[0] - m * m }
        var q: [Int32] = [Int32(pq)], yes: [Int32] = [0], no: [Int32] = [0], pdfs: [Float] = []
        var leafOf = [Int32](repeating: 0, count: n)
        var size = 2 * ns, leavesBefore = 0
        for side in [true, false] {
            var S2 = S
            for r in 0..<n where isPause[r] != side { for k in 0..<K { S2[r * K + k] = 0 } }
            guard let g = grow(nil, S2, rows: n, K: K, lf0: false, codes: codes, nf: nf, F: F, mdl: options.mdl, minOcc: 5, pdfGvar: gvar) else {
                throw PremiumVoice.Failure.engine("tree dur")
            }
            let (sub, subLeaf) = g.export(rows: n)
            let base = Int32(q.count)
            if side { yes[0] = base } else { no[0] = base }
            for i in sub.question.indices {
                q.append(sub.question[i])
                yes.append(sub.question[i] < 0 ? -1 : sub.yes[i] + base)
                no.append(sub.question[i] < 0 ? -1 : sub.no[i] + base)
            }
            for r in 0..<n where isPause[r] == side { leafOf[r] = Int32(leavesBefore) + subLeaf[r] }
            leavesBefore += sub.leafCount
            pdfs += sub.pdfs
            size = sub.pdfSize
        }
        return (Tree(question: q, yes: yes, no: no, pdfSize: size, pdfs: pdfs), leafOf)
    }

    /// offsets.json: each utterance's first row and number of phones, in order.
    static func offsets(_ tr: URL) throws -> [(Int, Int)] {
        let text = try String(contentsOf: tr.appendingPathComponent("offsets.json"), encoding: .utf8)
        // {"id": [o, n], ...} in file order
        var out: [(Int, Int)] = []
        let scanner = Scanner(string: text)
        while scanner.scanUpToString("[") != nil, scanner.scanString("[") != nil {
            guard let o = scanner.scanInt(), scanner.scanString(",") != nil, let c = scanner.scanInt() else { break }
            out.append((o, c))
        }
        return out
    }
}
