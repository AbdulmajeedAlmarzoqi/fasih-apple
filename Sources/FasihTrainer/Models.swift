import CTrainer
import FasihTextSupport
import Foundation

/// A premium voice's statistical guidance: the original trainer's unit/build_models.py (Riad Assoum, Fasih,
/// GPL-3.0). Three context-clustering regression trees learnt on the units themselves (the log length of a
/// half-phone, the log F0 of a voiced one, and its mean join spectrum), with HTS-style questions on the phones and
/// positions in its labels; models.bin for the engine to predict targets with, every unit's quality cost in
/// units.bin (how far it is from what its context predicts), and phonesim.txt (phone substitution costs).
public enum Models {
    static let phoneFields = ["prev_prev_name", "prev_name", "name", "next_name", "next_next_name"]
    /// scikit-learn's splitter state for random_state=0 (RandomState(0).randint(0, 2**31 - 1)).
    static let treeSeed: UInt32 = 209652396

    enum Question { case set(Int, Set<String>), numeric(Int), half, uttType }

    struct Units {
        var count: Int, recordStart: Int, recordSize: Int, joinDim: Int
        var a: [UInt32], b: [UInt32], half: [Int16]
        var spec: [Float]          // count × joinDim, the mean of the two edges
        var lf0l: [Float], lf0r: [Float]
    }

    /// read_units: the FSUV0002 table build_units.py wrote.
    static func readUnits(_ url: URL) throws -> Units {
        let d = try Data(contentsOf: url)
        guard d.prefix(8) == Data("FSUV0002".utf8) else { throw PremiumVoice.Failure.format("units.bin") }
        let h = PremiumVoice.UnitsHeader(d)
        let start = 28 + 4 * h.joinDim + 20 * h.recordings, rec = 16 + h.contextBytes + 4 * (h.joinDim + 1)
        let jd = h.joinDim, o = 16 + h.contextBytes
        var u = Units(count: h.units, recordStart: start, recordSize: rec, joinDim: jd, a: [], b: [], half: [],
                      spec: [Float](repeating: 0, count: h.units * jd), lf0l: [], lf0r: [])
        u.a.reserveCapacity(h.units); u.b.reserveCapacity(h.units); u.half.reserveCapacity(h.units)
        for i in 0..<h.units {
            let r = start + i * rec
            u.a.append(UInt32(PremiumVoice.u32(d, r + 8))); u.b.append(UInt32(PremiumVoice.u32(d, r + 12)))
            u.half.append(Int16(Int8(bitPattern: d[d.startIndex + r + 2])))
            for k in 0..<jd {
                let l = VoicePack.halfToFloat(UInt16(PremiumVoice.u16(d, r + o + 2 * k)))
                let rr = VoicePack.halfToFloat(UInt16(PremiumVoice.u16(d, r + o + 2 * (jd + 1) + 2 * k)))
                u.spec[i * jd + k] = (l + rr) / 2
            }
            u.lf0l.append(VoicePack.halfToFloat(UInt16(PremiumVoice.u16(d, r + o + 2 * jd))))
            u.lf0r.append(VoicePack.halfToFloat(UInt16(PremiumVoice.u16(d, r + o + 2 * (jd + 1) + 2 * jd))))
        }
        return u
    }

    /// The labels of the units, as integer codes per field (values in first-seen order) and numbers.
    struct Labels {
        var fields: Int
        var codes: [Int16]       // count × fields
        var nums: [Int16]        // count × fields, -1 when not a number
        var uttType: [Int16]
        var vocabs: [[String]]
        var sampleRows: [[String]]
    }

    static let integer = PyRegex(#"-?\d+"#)

    static func readLabels(_ url: URL, format: LabelFormat, count: Int) throws -> Labels {
        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false)
        let nf = format.fields.count
        var L = Labels(fields: nf, codes: [Int16](repeating: 0, count: count * nf), nums: [Int16](repeating: -1, count: count * nf),
                       uttType: [Int16](repeating: 0, count: count), vocabs: Array(repeating: [], count: nf), sampleRows: [])
        var index = [[String: Int]](repeating: [:], count: nf)
        // parsed in parallel a chunk at a time, coded in order (the codes follow the first appearance of each value)
        let chunk = 20000
        var k0 = 0
        while k0 < count {
            let k1 = min(count, k0 + chunk)
            let parsed = Locked([(String, [String])?](repeating: nil, count: k1 - k0))
            DispatchQueue.concurrentPerform(iterations: k1 - k0) { j in
                guard k0 + j < lines.count else { return }
                let parts = lines[k0 + j].split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
                let ut = String(parts[0]), lab = parts.count > 1 ? String(parts[1]) : ""
                let g = format.parse(lab) ?? Array(repeating: "x", count: nf)
                parsed.withLock { $0[j] = (ut, g) }
            }
            for (j, p) in parsed.value.enumerated() {
                let k = k0 + j
                guard let (ut, g) = p else { throw PremiumVoice.Failure.format("unit_labels.txt") }
                if k % 97 == 0 { L.sampleRows.append(g) }
                for (i, c) in g.enumerated() {
                    var cd = index[i][c]
                    if cd == nil { cd = L.vocabs[i].count; index[i][c] = cd; L.vocabs[i].append(c) }
                    guard cd! < Int(Int16.max) else { throw PremiumVoice.Failure.format("unit_labels.txt") }
                    L.codes[k * nf + i] = Int16(cd!)
                    if integer.fullmatch(c) != nil, let v = Int(c), v > Int(Int16.min), v < Int(Int16.max) { L.nums[k * nf + i] = Int16(v) }
                }
                L.uttType[k] = ut == "q" ? 1 : ut == "e" ? 2 : 0
            }
            k0 = k1
        }
        return L
    }

    /// The phones of phonemes.xml with their attributes, in document order.
    static func phonemes(_ url: URL) throws -> [(String, [String: String])] {
        final class Reader: NSObject, XMLParserDelegate {
            var phones: [(String, [String: String])] = []
            var depth = 0
            func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                        attributes: [String: String] = [:]) {
                depth += 1
                if depth == 2, let n = attributes["name"] { phones.append((n, attributes.filter { $0.key != "name" })) }
            }
            func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) { depth -= 1 }
        }
        let r = Reader()
        guard let p = XMLParser(contentsOf: url) else { throw CocoaError(.fileReadCorruptFile) }
        p.delegate = r
        guard p.parse() else { throw p.parserError ?? CocoaError(.fileReadCorruptFile) }
        return r.phones
    }

    /// The questions, as build_models.py asks them.
    static func questions(names: [String], phones: [(String, [String: String])], sampleRows: [[String]]) -> [Question] {
        let numericValue = PyRegex(#"-?\d+|x"#)
        var numeric: [Int] = []
        for (i, n) in names.enumerated() where !phoneFields.contains(n) {
            let col = sampleRows.map { $0[i] }
            if col.allSatisfy({ numericValue.fullmatch($0) != nil }) && col.contains(where: { $0 != "x" }) { numeric.append(i) }
        }
        var classes: [String: [String: Set<String>]] = [:]   // attribute -> value -> phones
        for (ph, at) in phones { for (k, v) in at { classes[k, default: [:]][v, default: []].insert(ph) } }
        let sortedClasses = classes.flatMap { k, vs in vs.map { (k, $0.key, $0.value) } }
            .sorted { ($0.0.pyLess($1.0)) || ($0.0 == $1.0 && $0.1.pyLess($1.1)) }
        let sortedPhones = phones.map(\.0).sorted { $0.pyLess($1) }
        var qs: [Question] = []
        for f in phoneFields {
            guard let fi = names.firstIndex(of: f) else { continue }
            for ph in sortedPhones { qs.append(.set(fi, [ph])) }
            qs.append(.set(fi, ["pau"]))
            for (_, _, st) in sortedClasses where st.count > 1 && st.count < phones.count { qs.append(.set(fi, st)) }
        }
        for fi in numeric { qs.append(.numeric(fi)) }
        qs.append(.half); qs.append(.uttType)
        return qs
    }

    /// feats(idx): the answers to every question for the units idx, column by column (as the trees read them).
    static func features(_ idx: [Int], questions qs: [Question], luts: [[Int16]?], labels L: Labels, units U: Units) -> [Int16] {
        let n = idx.count
        var X = [Int16](repeating: 0, count: qs.count * n)
        X.withUnsafeMutableBufferPointer { xp in
            DispatchQueue.concurrentPerform(iterations: qs.count) { j in
                let col = xp.baseAddress! + j * n
                switch qs[j] {
                case .set(let fi, _): let lut = luts[j]!; for (r, u) in idx.enumerated() { col[r] = lut[Int(L.codes[u * L.fields + fi])] }
                case .numeric(let fi): for (r, u) in idx.enumerated() { col[r] = L.nums[u * L.fields + fi] }
                case .half: for (r, u) in idx.enumerated() { col[r] = U.half[u] }
                case .uttType: for (r, u) in idx.enumerated() { col[r] = L.uttType[u] }
                }
            }
        }
        return X
    }

    /// numpy's std along the samples: a single column is summed pairwise, several columns row after row.
    static func std(_ v: [Double], n: Int, k: Int) -> [Double] {
        if k == 1 {
            let mean = Level.pairwiseSum(v[...]) / Double(n)
            return [(Level.pairwiseSum(v.map { ($0 - mean) * ($0 - mean) }[...]) / Double(n)).squareRoot()]
        }
        var mean = [Double](repeating: 0, count: k)
        for r in 0..<n { for c in 0..<k { mean[c] += v[r * k + c] } }
        for c in 0..<k { mean[c] = mean[c] / Double(n) }
        var ss = [Double](repeating: 0, count: k)
        for r in 0..<n { for c in 0..<k { let d = v[r * k + c] - mean[c]; ss[c] += d * d } }
        return (0..<k).map { (ss[$0] / Double(n)).squareRoot() }
    }

    /// numpy's pairwise sum of a short row (np.sum along the last axis).
    static func rowSum(_ p: UnsafePointer<Double>, _ n: Int) -> Double { Level.pairwiseSum(Array(UnsafeBufferPointer(start: p, count: n))[...]) }

    final class Tree {
        let t: OpaquePointer
        let outputs: Int
        init(_ t: OpaquePointer, outputs: Int) { self.t = t; self.outputs = outputs }
        deinit { ctr_tree_free(t) }
        func predict(_ X: [Int16], n: Int) -> [Double] {
            var out = [Double](repeating: 0, count: n * outputs)
            ctr_tree_predict(t, X, Int64(n), &out)
            return out
        }
        var nodes: Int { Int(ctr_tree_node_count(t)) }
        var leaves: Int { Int(ctr_tree_leaf_count(t)) }
    }

    public struct Summary: Sendable {
        public var questions = 0
        public var leaves: [Int] = []
        public var medianCost = 0.0
    }

    /// build_models.py main, in the voice folder build_units.py wrote.
    @discardableResult
    public static func build(voice: URL, language: TrainingLanguage, log note: (String) -> Void = { _ in }) throws -> Summary {
        let U = try readUnits(voice.appendingPathComponent("units.bin"))
        let format = try LabelFormat(layout: voice.appendingPathComponent("layout.txt"))
        let names = format.fields.map(\.name)
        let L = try readLabels(voice.appendingPathComponent("unit_labels.txt"), format: format, count: U.count)
        let phones = try phonemes(TrainingData.languageFolder(language).appendingPathComponent("phonemes.xml"))
        let qs = questions(names: names, phones: phones, sampleRows: L.sampleRows)
        let luts: [[Int16]?] = qs.map { q in
            guard case .set(let fi, let set) = q else { return nil }
            return L.vocabs[fi].map { set.contains($0) ? 1 : 0 }
        }
        let nu = U.count
        note("\(qs.count) questions, \(qs.filter { if case .numeric = $0 { return true }; return false }.count) numeric fields")

        // targets: log length of a half-phone, log F0 of a voiced one, the 13-dimensional join spectrum
        let dur = (0..<nu).map { log(Double(max(U.b[$0] &- U.a[$0], 1))) }
        let voiced = (0..<nu).map { U.lf0l[$0] > 0 && U.lf0r[$0] > 0 }
        let lf0: [Float] = (0..<nu).map { voiced[$0] ? (U.lf0l[$0] + U.lf0r[$0]) / 2 : 0 }
        let jd = U.joinDim
        // the units the trees learn from: np.random.default_rng(1).choice(nu, min(nu, 400000), replace=False)
        var tr = [Int64](repeating: 0, count: min(nu, 400_000))
        guard ctr_numpy_choice(1, Int64(nu), Int64(tr.count), &tr) == 0 else { throw PremiumVoice.Failure.format("units.bin") }
        let specs: [(name: String, k: Int, leaf: Int, mask: (Int) -> Bool, y: (Int, Int) -> Double)] = [
            ("duration", 1, 60, { _ in true }, { u, _ in dur[u] }),
            ("pitch", 1, 60, { voiced[$0] }, { u, _ in Double(lf0[u]) }),
            ("spectrum", jd, 80, { _ in true }, { u, c in Double(U.spec[u * jd + c]) }),
        ]
        // the three trees are independent: they are grown at once
        let results = Locked([(Tree, [Double])?](repeating: nil, count: 3))
        DispatchQueue.concurrentPerform(iterations: 3) { m in
            let s = specs[m]
            let ti = tr.map(Int.init).filter(s.mask)
            let X = features(ti, questions: qs, luts: luts, labels: L, units: U)
            var ys = [Double](repeating: 0, count: ti.count * s.k)
            for (r, u) in ti.enumerated() { for c in 0..<s.k { ys[r * s.k + c] = s.y(u, c) } }
            guard let t = ctr_tree_fit(X, Int64(ti.count), Int64(qs.count), ys, Int32(s.k), Int32(s.leaf), 6000, treeSeed) else { return }
            let tree = Tree(t, outputs: s.k)
            let pred = tree.predict(X, n: ti.count)
            let res = zip(ys, pred).map { $0 - $1 }
            let sd = std(res, n: ti.count, k: s.k).map { $0 + 1e-6 }
            results.withLock { $0[m] = (tree, sd) }
        }
        guard results.value.allSatisfy({ $0 != nil }) else { throw PremiumVoice.Failure.engine("the models could not be learnt") }
        let models = results.value.map { $0! }
        for (s, m) in zip(specs, models) { note("\(s.name): \(m.0.leaves) leaves, residual sd \(m.1.prefix(3).map { String(format: "%.3f", $0) }.joined(separator: " "))") }

        // quality cost of every unit: how far beyond normal variation (z above 1.5) it is from its predictions
        var score = [Float](repeating: 0, count: nu)
        let B = 50000
        for s0 in stride(from: 0, to: nu, by: B) {
            let idx = Array(s0..<min(nu, s0 + B)), n = idx.count
            let X = features(idx, questions: qs, luts: luts, labels: L, units: U)
            let pd = models[0].0.predict(X, n: n), pp = models[1].0.predict(X, n: n), ps = models[2].0.predict(X, n: n)
            let sdD = models[0].1[0], sdP = models[1].1[0], sdS = models[2].1
            var z = [Double](repeating: 0, count: jd)
            for (r, u) in idx.enumerated() {
                let zd = abs(dur[u] - pd[r]) / sdD
                let zp = voiced[u] ? abs(Double(lf0[u]) - pp[r]) / sdP : 0
                for c in 0..<jd { let e = (Double(U.spec[u * jd + c]) - ps[r * jd + c]) / sdS[c]; z[c] = e * e }
                let zs = (z.withUnsafeBufferPointer { rowSum($0.baseAddress!, jd) } / Double(jd)).squareRoot()
                score[u] = Float(max(zd - 1.5, 0) + max(zp - 1.5, 0) + max(zs - 1.5, 0))
            }
        }
        // acoustic vowel check: a vowel unit closer to another vowel (of the same length) than to its own
        let nameField = names.firstIndex(of: "name")!
        let rowsPh = (0..<nu).map { L.vocabs[nameField][Int(L.codes[$0 * L.fields + nameField])] }
        let vowels = phones.filter { $0.1["vc"] == "+" }.map(\.0)
        var stats: [(String, [Double], [Double])] = []
        for p in vowels {
            let m = (0..<nu).filter { rowsPh[$0] == p }
            if m.count < 50 { continue }
            var mean = [Double](repeating: 0, count: jd)
            for u in m { for c in 0..<jd { mean[c] += Double(U.spec[u * jd + c]) } }
            for c in 0..<jd { mean[c] = mean[c] / Double(m.count) }
            var ss = [Double](repeating: 0, count: jd)
            for u in m { for c in 0..<jd { let d = Double(U.spec[u * jd + c]) - mean[c]; ss[c] += d * d } }
            stats.append((p, mean, (0..<jd).map { ss[$0] / Double(m.count) + 1e-3 }))
        }
        func ll(_ u: Int, _ mu: [Double], _ v: [Double]) -> Double {
            var t = [Double](repeating: 0, count: jd)
            for c in 0..<jd { let d = Double(U.spec[u * jd + c]) - mu[c]; t[c] = (d * d) / v[c] + log(v[c]) }
            return -0.5 * t.withUnsafeBufferPointer { rowSum($0.baseAddress!, jd) }
        }
        let attrs = Dictionary(phones.map { ($0.0, $0.1) }, uniquingKeysWith: { a, _ in a })
        var flagged = 0
        for (p, mu, v) in stats {
            let others = stats.filter { $0.0 != p && attrs[$0.0]?["vlng"] == attrs[p]?["vlng"] }
            if others.isEmpty { continue }
            for u in 0..<nu where rowsPh[u] == p {
                let own = ll(u, mu, v)
                let best = others.map { ll(u, $0.1, $0.2) }.max()!
                let margin = own - best
                score[u] += Float(min(max(-margin / 4.0, 0), 3))
                if margin < 0 { flagged += 1 }
            }
        }
        note("vowel check: \(flagged) vowel units sound closer to another vowel")
        // stored as cost × 20 in the unit's spare byte (np.round: half to even, in float32); 255 is reserved for
        // units pruned from the voice, which the engine never chooses (Fasih 2.2's build_models.py: at most 254)
        var units = try Data(contentsOf: voice.appendingPathComponent("units.bin"))
        for k in 0..<nu {
            let q = min(max((score[k] * 20).rounded(.toNearestOrEven), 0), 254)
            units[units.startIndex + U.recordStart + k * U.recordSize + 3] = UInt8(q)
        }
        try units.write(to: voice.appendingPathComponent("units.bin"), options: .atomic)

        // models.bin
        var out = Data("FSUM0001".utf8)
        PremiumVoice.put32(&out, qs.count)
        for q in qs {
            switch q {
            case .set(let fi, let set):
                let s = Data(set.sorted { $0.pyLess($1) }.joined(separator: " ").utf8)
                out.append(0); PremiumVoice.put16(&out, fi); PremiumVoice.put16(&out, s.count); out.append(s)
            case .numeric(let fi): out.append(1); PremiumVoice.put16(&out, fi)
            case .half: out.append(2); PremiumVoice.put16(&out, 0)
            case .uttType: out.append(3); PremiumVoice.put16(&out, 0)
            }
        }
        PremiumVoice.put32(&out, models.count)
        for (tree, sd) in models {
            let n = tree.nodes, k = tree.outputs
            var feature = [Int32](repeating: 0, count: n), left = feature, right = feature
            var threshold = [Double](repeating: 0, count: n), value = [Double](repeating: 0, count: n * k)
            ctr_tree_export(tree.t, &feature, &threshold, &left, &right, &value)
            PremiumVoice.put32(&out, n); PremiumVoice.put32(&out, k)
            for v in sd { PremiumVoice.put32(&out, Int(Float(v).bitPattern)) }
            for v in feature { PremiumVoice.put32(&out, Int(UInt32(bitPattern: v))) }
            for v in threshold { PremiumVoice.put32(&out, Int(Float(v).bitPattern)) }
            for v in left { PremiumVoice.put32(&out, Int(UInt32(bitPattern: v))) }
            for v in right { PremiumVoice.put32(&out, Int(UInt32(bitPattern: v))) }
            for v in value { PremiumVoice.put32(&out, Int(Float(v).bitPattern)) }
        }
        try out.write(to: voice.appendingPathComponent("models.bin"), options: .atomic)
        try phoneSimilarity(phones).write(to: voice.appendingPathComponent("phonesim.txt"), atomically: true, encoding: .utf8)
        let sortedScore = score.sorted()
        return Summary(questions: qs.count, leaves: models.map { $0.0.leaves }, medianCost: Double(sortedScore.isEmpty ? 0 : sortedScore[sortedScore.count / 2]))
    }

    /// phonesim.txt: the cost of hearing one phone where its recording had another (context mismatches).
    static func phoneSimilarity(_ phones: [(String, [String: String])]) -> String {
        let attrs = Dictionary(phones.map { ($0.0, $0.1) }, uniquingKeysWith: { a, _ in a })
        let feats = ["vc", "cplace", "ctype", "cvox", "emph", "vheight", "vfront", "vlng"]
        let sorted = attrs.keys.sorted { $0.pyLess($1) }
        var s = "#vowels " + sorted.filter { attrs[$0]?["vc"] == "+" }.joined(separator: " ") + "\n"
        s += "#stops " + sorted.filter { ["s", "a"].contains(attrs[$0]?["ctype"] ?? "") }.joined(separator: " ") + "\n"
        s += "#closures " + sorted.filter { attrs[$0]?["ctype"] == "s" && attrs[$0]?["cvox"] == "-" }.joined(separator: " ") + "\n"
        for a in sorted + ["pau"] {
            for b in sorted + ["pau"] where a != b {
                var c: Double
                if a == "pau" || b == "pau" {
                    c = 1.5
                } else {
                    let A = attrs[a]!, B = attrs[b]!
                    let keys = feats.filter { A[$0] != nil || B[$0] != nil }
                    let diff = Double(keys.filter { A[$0] != B[$0] }.count) / Double(max(keys.count, 1))
                    c = 0.35 + 0.65 * diff
                    // pharyngealised consonants colour neighbouring vowels strongly; q, though marked emphatic, far less
                    let pa = A["emph"] == "+" && a != "q", pb = B["emph"] == "+" && b != "q"
                    if pa != pb { c += 1.0 } else if (A["emph"] ?? "-") != (B["emph"] ?? "-") { c += 0.3 }
                }
                s += "\(a) \(b) \(String(format: "%.3f", c))\n"
            }
        }
        return s
    }
}
