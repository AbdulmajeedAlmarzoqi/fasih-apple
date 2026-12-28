import Foundation

/// voice.data (htsvoice 1.0) of a compact voice: the original trainer's scripts/train.py write (Riad Assoum, Fasih,
/// GPL-3.0), with the options its trainer writes the voice and its variants with.
public enum CompactWriter {
    public struct Options: Sendable {
        /// RHV_ALLAH: the heavy lam of the name of God, with its own models (Arabic).
        public var allah = false
        /// RHV_DUR_PCT: a duration model longer than a sound's pct-th percentile (and twice its median) is shortened.
        public var durationPercentile = 0.0
        /// RHV_VSCALE (the calibration's variance ratios) and RHV_VSCALE_W.
        public var varianceRatio: [Double]?
        public var varianceWeight = 1.0
        /// RHV_BAP_OFFSET_DB: less noise in voiced sounds.
        public var bapOffset = 0.0
        /// RHV_FIX_VOICELESS, RHV_PHONE_C0 ("phone:states:offset"), RHV_PAU_SILENT, RHV_SOFT_UNVOICED.
        public var fixVoiceless = false
        public var phoneC0: [(String, ClosedRange<Int>, Double)] = []
        public var silentPauses = false
        public var softUnvoiced = false
        public init() {}
    }

    static let ns = CompactStats.states

    /// np.percentile(v, pct) with numpy's default (linear) method.
    static func percentile(_ v: [Double], _ pct: Double) -> Double {
        let s = v.sorted(), n = Double(s.count), q = pct / 100
        let virt = ((n * q) + (1 + q * (1 - 1 - 1))) - 1
        let prev = floor(virt), gamma = virt - prev
        let lo = Int(max(0, min(prev, n - 1))), hi = Int(max(0, min(prev + 1, n - 1)))
        let a = s[lo], b = s[hi], diff = b - a
        return gamma >= 0.5 ? b - diff * (1 - gamma) : a + diff * gamma
    }

    static func median(_ v: [Double]) -> Double {
        let s = v.sorted(), c = s.count
        return c % 2 == 1 ? s[c / 2] : (s[c / 2 - 1] + s[c / 2]) / 2
    }

    /// np.unique(values, return_counts=True), then the value of the first largest count.
    static func mostCommon(_ values: [String]) -> (String, Int)? {
        var counts: [String: Int] = [:]
        for v in values { counts[v, default: 0] += 1 }
        return counts.keys.sorted { $0.pyLess($1) }.map { ($0, counts[$0]!) }.reduce(nil) { best, x in
            best == nil || x.1 > best!.1 ? x : best
        }
    }

    /// The rows of a stream's st file (float32) and its column count.
    static func stats(_ tr: URL, _ kind: String, _ j: Int) throws -> ([Float], Int) {
        let (v, shape) = try CompactStats.readNpy(tr.appendingPathComponent("st_\(kind)_\(j).npy"), as: Float.self)
        return (v, shape[1])
    }

    /// tree_text: the tree in HTS text ("no" before "yes"), and its leaves' pdfs in order.
    static func treeText(_ t: CompactTrees.Tree, leafName: String, state: Int) -> String {
        var leafID: [Int: Int] = [:], k = 0
        for i in t.question.indices where t.question[i] < 0 { k += 1; leafID[i] = k }
        let inner = t.question.indices.filter { t.question[$0] >= 0 }
        var num: [Int: Int] = [:]
        for (r, i) in inner.enumerated() { num[i] = -r }
        func ref(_ i: Int) -> String { leafID[i].map { "\"\(leafName)_s\(state)_\($0)\"" } ?? String(num[i]!) }
        var lines = ["{*}[\(state)]"]
        if inner.isEmpty {
            lines.append("\"\(leafName)_s\(state)_1\"")
        } else {
            lines.append("{")
            for i in inner { lines.append("  \(num[i]!) Q\(t.question[i]) \(ref(Int(t.no[i]))) \(ref(Int(t.yes[i])))") }
            lines.append("}")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// A tree's leaf pdfs, editable, in leaf order.
    struct Leaves {
        var pdfs: [[Float]]
        init(_ t: CompactTrees.Tree) { pdfs = (0..<t.leafCount).map { Array(t.pdf($0)) } }
        var flat: [Float] { Array(pdfs.joined()) }
    }

    /// cmd_write: voice.data from the training folder train.
    public static func write(_ root: TrainingRoot, train: String, language: TrainingLanguage, mgcDim: Int = 40,
                             options: Options, to out: URL) throws {
        let tr = root.work.appendingPathComponent(train, isDirectory: true)
        let D = mgcDim, DB = CompactStats.bapDim
        let format = try LabelFormat(labelling: TrainingData.languageFolder(language).appendingPathComponent("labelling.xml"))
        let flds = format.fields.map(\.name)
        let vocab = try CompactTrees.vocab(tr)
        let phones = try Models.phonemes(TrainingData.languageFolder(language).appendingPathComponent("phonemes.xml"))
        var qs = CompactStats.questions(fields: format.fields, vocab: vocab, phones: phones).map { (name: $0.name, patterns: $0.patterns) }
        var trees: [String: [CompactTrees.Tree]] = [:]
        for kind in ["mgc", "lf0", "bap"] { trees[kind] = try (0..<ns).map { try CompactTrees.load(tr, kind, $0) } }
        let dur = try CompactTrees.load(tr, "dur", nil)
        let (codes, cshape) = try CompactStats.readNpy(tr.appendingPathComponent("codes.npy"), as: Int32.self)
        let n = cshape[0], nf = cshape[1]
        func column(_ f: String) -> [String] {
            let c = flds.firstIndex(of: f)!, vals = vocab[f]!
            return (0..<n).map { vals[Int(codes[$0 * nf + c])] }
        }
        let names = column("name")
        func leafOf(_ kind: String, _ j: Int?) throws -> [Int32] { try CompactStats.readNpy(CompactTrees.leafURL(tr, kind, j), as: Int32.self).values }

        if options.allah { try allahLam(tr, &trees, &qs, codes: codes, n: n, nf: nf, flds: flds, vocab: vocab, D: D) }
        var durLeaves = Leaves(dur)
        if options.durationPercentile > 0 {
            // a duration model longer than its sound lasts in pct% of the recordings (and twice its median) is shortened
            let d = try CompactStats.readNpy(tr.appendingPathComponent("durs.npy"), as: Float.self).values
            let tot = (0..<n).map { r in (0..<ns).reduce(0.0) { $0 + Double(d[r * ns + $1]) } }
            let nexts = column("next_name")
            let keys = (0..<n).map { names[$0] + (["pau", "sil", "x"].contains(nexts[$0]) ? "|end" : "") }
            var byKey: [String: [Double]] = [:]
            for r in 0..<n { byKey[keys[r], default: []].append(tot[r]) }
            var lim: [String: Double] = [:]
            for (k, v) in byKey where v.count >= 20 { lim[k] = min(percentile(v, options.durationPercentile), 2.0 * median(v)) }
            let lo = try leafOf("dur", nil)
            var members = [[String]](repeating: [], count: durLeaves.pdfs.count)
            for r in 0..<n { members[Int(lo[r])].append(keys[r]) }
            for li in durLeaves.pdfs.indices {
                guard let (k, _) = mostCommon(members[li]) else { continue }
                if ["pau", "sil", "x"].contains(String(k.split(separator: "|")[0])) || lim[k] == nil { continue }
                var p = durLeaves.pdfs[li].map(Double.init)
                let total = p.prefix(ns).reduce(0, +)
                if total > lim[k]! { for i in 0..<ns { p[i] *= lim[k]! / total } }
                durLeaves.pdfs[li] = p.map { Float($0) }
            }
        }
        var used = Set<Int32>()
        for t in [dur] + trees.values.flatMap({ $0 }) { for q in t.question where q >= 0 { used.insert(q) } }
        let qtxt = used.sorted().map { qi in
            "QS Q\(qi) { " + qs[Int(qi)].patterns.map { "\"\($0)\"" }.joined(separator: ",") + " }"
        }.joined(separator: "\n") + "\n"

        var blocks: [(String, Data)] = []
        var dpdf = Data()
        PremiumVoice.put32(&dpdf, durLeaves.pdfs.count)
        durLeaves.flat.withUnsafeBytes { dpdf.append(contentsOf: $0) }
        blocks.append(("DURATION_PDF", dpdf))
        blocks.append(("DURATION_TREE", Data((qtxt + treeText(dur, leafName: "dur", state: 2)).utf8)))
        for k in ["MCP", "LF0", "BAP"] {
            for w in ["1 1.0\n", "3 -0.5 0.0 0.5\n", "3 1.0 -2.0 1.0\n"] { blocks.append(("STREAM_WIN[\(k)]", Data(w.utf8))) }
        }
        var leaves: [String: [Leaves]] = [:]
        for kind in ["mgc", "lf0", "bap"] { leaves[kind] = trees[kind]!.map(Leaves.init) }

        if let ratio = options.varianceRatio {
            try CompactCalibration.validate(ratio)
            // variance scaling: every spectrum mean moved away from the voice's average spectrum
            var alpha = [Double](repeating: 1, count: D)
            let k = min(ratio.count, D)
            for i in 0..<k { alpha[i] = pow(min(max(ratio[i], 0.2), 1.0), -0.5 * options.varianceWeight) }
            for i in k..<D { alpha[i] = alpha[k - 1] }
            alpha[0] = 1.0
            var tot = [Double](repeating: 0, count: 1 + 2 * 3 * D)
            for j in 0..<ns {
                let (S, K) = try stats(tr, "mgc", j)
                var t = [Double](repeating: 0, count: K)
                for r in 0..<(S.count / K) { for c in 0..<K { t[c] += Double(S[r * K + c]) } }
                for c in 0..<K { tot[c] = tot[c] + t[c] }
            }
            let gmean = (0..<D).map { tot[1 + $0] / tot[0] }
            let a3 = alpha + alpha + alpha, dd = 3 * D
            for j in 0..<ns {
                for li in leaves["mgc"]![j].pdfs.indices {
                    var p = leaves["mgc"]![j].pdfs[li].map(Double.init)
                    for i in 0..<D { p[i] = gmean[i] + alpha[i] * (p[i] - gmean[i]) }
                    for i in D..<dd { p[i] *= a3[i] }
                    for i in dd..<p.count { let a = a3[i - dd]; p[i] *= a * a }
                    leaves["mgc"]![j].pdfs[li] = p.map { Float($0) }
                }
            }
        }
        if options.bapOffset != 0 {
            let off = Float(options.bapOffset)
            for j in 0..<ns { for li in leaves["bap"]![j].pdfs.indices { for i in 1..<DB { leaves["bap"]![j].pdfs[li][i] = min(leaves["bap"]![j].pdfs[li][i] + off, 0) } } }
        }
        if options.fixVoiceless {
            try fixVoiceless(tr, &leaves, names: names, D: D)
        }
        for (ph, states, off) in options.phoneC0 {
            for j in states {
                let lo = try leafOf("mgc", j)
                var members = [[String]](repeating: [], count: leaves["mgc"]![j].pdfs.count)
                for r in 0..<n { members[Int(lo[r])].append(names[r]) }
                for li in members.indices where !members[li].isEmpty && share(members[li], ph) >= 0.6 {
                    var p = leaves["mgc"]![j].pdfs[li].map(Double.init); p[0] += off
                    leaves["mgc"]![j].pdfs[li] = p.map { Float($0) }
                }
            }
        }
        if options.silentPauses {
            // a pause is silent: a quiet spectrum, unvoiced
            for j in 0..<ns {
                for kind in ["mgc", "lf0"] {
                    let lo = try leafOf(kind, j)
                    var members = [[String]](repeating: [], count: leaves[kind]![j].pdfs.count)
                    for r in 0..<n { members[Int(lo[r])].append(names[r]) }
                    for li in members.indices where !members[li].isEmpty && share(members[li], "pau") >= 0.6 {
                        var p = leaves[kind]![j].pdfs[li].map(Double.init)
                        if kind == "mgc" && p[0] > -2.0 { p[0] = -2.0; for i in 1..<D { p[i] *= 0.5 } }
                        if kind == "lf0" && p[6] > 0.0 { p[6] = 0.0 }
                        leaves[kind]![j].pdfs[li] = p.map { Float($0) }
                    }
                }
            }
        }
        for (k, kind) in [("MCP", "mgc"), ("LF0", "lf0"), ("BAP", "bap")] {
            var ttx = qtxt, counts = Data(), all = Data()
            for j in 0..<ns {
                ttx += treeText(trees[kind]![j], leafName: kind, state: j + 2)
                PremiumVoice.put32(&counts, leaves[kind]![j].pdfs.count)
                leaves[kind]![j].flat.withUnsafeBytes { all.append(contentsOf: $0) }
            }
            blocks.append(("STREAM_PDF[\(k)]", counts + all))
            blocks.append(("STREAM_TREE[\(k)]", Data(ttx.utf8)))
        }
        // [POSITION]: inclusive byte ranges in [DATA]
        var pos = 0, offs: [String: [(Int, Int)]] = [:]
        for (key, b) in blocks { offs[key, default: []].append((pos, pos + b.count - 1)); pos += b.count }
        let order = ["DURATION_PDF", "DURATION_TREE", "STREAM_WIN[MCP]", "STREAM_WIN[LF0]", "STREAM_WIN[BAP]", "STREAM_PDF[MCP]",
                     "STREAM_PDF[LF0]", "STREAM_PDF[BAP]", "STREAM_TREE[MCP]", "STREAM_TREE[LF0]", "STREAM_TREE[BAP]"]
        let pl = order.map { key in "\(key):" + offs[key]!.map { "\($0.0)-\($0.1)" }.joined(separator: ",") }
        let header = """
        [GLOBAL]
        HTS_VOICE_VERSION:1.0
        SAMPLING_FREQUENCY:24000
        FRAME_PERIOD:120
        NUM_STATES:\(ns)
        NUM_STREAMS:3
        STREAM_TYPE:MCP,LF0,BAP
        FULLCONTEXT_FORMAT:HTS_TTS_ARA\(options.softUnvoiced ? "_WORLD1" : "_WORLD0")
        FULLCONTEXT_VERSION:1.0
        GV_OFF_CONTEXT:"*-pau+*"
        COMMENT:Arabic voice trained on ClArTTS for RHVoice
        [STREAM]
        VECTOR_LENGTH[MCP]:\(D)
        VECTOR_LENGTH[LF0]:1
        VECTOR_LENGTH[BAP]:\(DB)
        IS_MSD[MCP]:0
        IS_MSD[LF0]:1
        IS_MSD[BAP]:0
        NUM_WINDOWS[MCP]:3
        NUM_WINDOWS[LF0]:3
        NUM_WINDOWS[BAP]:3
        USE_GV[MCP]:0
        USE_GV[LF0]:0
        USE_GV[BAP]:0
        OPTION[MCP]:ALPHA=0.466
        OPTION[LF0]:
        OPTION[BAP]:
        [POSITION]

        """ + pl.joined(separator: "\n") + "\n[DATA]\n"
        var data = Data(header.utf8)
        for (_, b) in blocks { data.append(b) }
        try data.write(to: out, options: .atomic)
    }

    /// (mem == ph).mean()
    static func share(_ mem: [String], _ ph: String) -> Double { Double(mem.filter { $0 == ph }.count) / Double(mem.count) }

    /// _allah_lam: two questions at the top of every spectrum tree for the lam of the name of God after a or u, with
    /// their own models (from the voice's own examples, or its ordinary lam darkened by its own velarization).
    static func allahLam(_ tr: URL, _ trees: inout [String: [CompactTrees.Tree]], _ qs: inout [(name: String, patterns: [String])],
                         codes: [Int32], n: Int, nf: Int, flds: [String], vocab: [String: [String]], D: Int) throws {
        func column(_ f: String) -> [String] {
            let c = flds.firstIndex(of: f)!, vals = vocab[f]!
            return (0..<n).map { vals[Int(codes[$0 * nf + c])] }
        }
        let pp = column("prev_prev_name"), pv = column("prev_name"), c = column("name"), nx = column("next_name"), nn = column("next_next_name")
        let V = ["a", "aa", "u", "uu"]
        let masks: [([Bool], [String])] = [
            ((0..<n).map { c[$0] == "l" && nx[$0] == "l" && nn[$0] == "aa" && V.contains(pv[$0]) }, V.map { "*^\($0)-l+l=aa@*" }),
            ((0..<n).map { c[$0] == "l" && pv[$0] == "l" && nx[$0] == "aa" && nn[$0] == "h" && (V + ["pau"]).contains(pp[$0]) },
             (V + ["pau"]).map { "\($0)^l-l+aa=h@*" }),
        ]
        let emph = (0..<n).filter { c[$0] == "a" && ["S", "D", "T", "Z"].contains(pv[$0]) }
        let plain = (0..<n).filter { c[$0] == "a" && ["s", "d", "t", "dh"].contains(pv[$0]) }
        var vel = [Double](repeating: 0, count: D)
        func rowSum(_ S: [Float], _ K: Int, _ rows: [Int]) -> [Double] {
            var t = [Double](repeating: 0, count: K)
            for r in rows { for k in 0..<K { t[k] += Double(S[r * K + k]) } }
            return t
        }
        if emph.count >= 20 && plain.count >= 20 {
            for j in [1, 2, 3] {
                let (S, K) = try stats(tr, "mgc", j)
                let me = rowSum(S, K, emph), mp = rowSum(S, K, plain)
                for k in 0..<D { vel[k] = vel[k] + (me[1 + k] / max(me[0], 1) - mp[1 + k] / max(mp[0], 1)) / 3 }
            }
        }
        vel[0] = 0.0
        var qids: [Int32] = []
        for (_, pats) in masks { qs.append((name: "allah_lam", patterns: pats)); qids.append(Int32(qs.count - 1)) }
        for j in 0..<ns {
            let t = trees["mgc"]![j]
            let lo = try CompactStats.readNpy(CompactTrees.leafURL(tr, "mgc", j), as: Int32.self).values
            let (S, K) = try stats(tr, "mgc", j)
            func mostCommonLeaf(_ rows: [Int]) -> Int {
                var counts = [Int](repeating: 0, count: t.leafCount)
                for r in rows { counts[Int(lo[r])] += 1 }
                return counts.indices.max { counts[$0] < counts[$1] || (counts[$0] == counts[$1] && $0 > $1) }!
            }
            var newPdfs: [Float] = []
            for (m, _) in masks {
                let idx = (0..<n).filter { m[$0] }
                let base = idx.isEmpty ? mostCommonLeaf((0..<n).filter { c[$0] == "l" }) : mostCommonLeaf(idx)
                var pdf = t.pdf(base).map(Double.init)
                if idx.count >= 60 {
                    let tot = rowSum(S, K, idx)
                    if tot[0] > 0 { for k in 0..<D { pdf[k] = tot[1 + k] / tot[0] } }
                } else {
                    for k in 1..<D { pdf[k] += vel[k] * ([1, 2, 3].contains(j) ? 1.0 : 0.5) }
                }
                newPdfs += pdf.map { Float($0) }
            }
            // the two questions first; the old tree shifted by two; the two new leaves last
            let count = Int32(t.question.count), L0 = 2 + count
            var q: [Int32] = [qids[0], qids[1]], y: [Int32] = [L0, L0 + 1], no: [Int32] = [1, 2]
            for i in t.question.indices {
                q.append(t.question[i])
                y.append(t.question[i] < 0 ? -1 : t.yes[i] + 2)
                no.append(t.question[i] < 0 ? -1 : t.no[i] + 2)
            }
            q += [-1, -1]; y += [-1, -1]; no += [-1, -1]
            trees["mgc"]![j] = CompactTrees.Tree(question: q, yes: y, no: no, pdfSize: t.pdfSize, pdfs: t.pdfs + newPdfs)
        }
    }

    /// RHV_FIX_VOICELESS: a voiceless consonant's spectrum model built mostly from periodic frames is replaced by that
    /// consonant's average spectrum over its noisy frames.
    static func fixVoiceless(_ tr: URL, _ leaves: inout [String: [Leaves]], names: [String], D: Int) throws {
        let VL = ["s", "S", "sh", "f", "th", "x", "H", "t", "T", "k", "q"]
        var SB: [[Float]] = [], KB = 0, SM: [[Float]] = [], KM = 0
        for j in 0..<ns {
            let (b, kb) = try stats(tr, "bap", j); SB.append(b); KB = kb
            let (m, km) = try stats(tr, "mgc", j); SM.append(m); KM = km
        }
        let n = names.count
        // per = SB[:, 1] / max(SB[:, 0], 1e-8) and occ = SB[:, 0], in float32
        let per = (0..<ns).map { j in (0..<n).map { SB[j][$0 * KB + 1] / max(SB[j][$0 * KB], Float(1e-8)) } }
        let occ = (0..<ns).map { j in (0..<n).map { SB[j][$0 * KB] } }
        var clean: [String: [Double]] = [:]
        for ph in VL {
            var tot = [Double](repeating: 0, count: D)
            var count: Float = 0
            for j in 0..<ns {
                let m = (0..<n).filter { names[$0] == ph && per[j][$0] > -10 && occ[j][$0] > 0 }
                if m.isEmpty { continue }
                var s = [Float](repeating: 0, count: D)
                for r in m { for k in 0..<D { s[k] += SM[j][r * KM + 1 + k] } }
                for k in 0..<D { tot[k] = tot[k] + Double(s[k]) }
                count = count + pairwise(m.map { occ[j][$0] })
            }
            if count > 50 { clean[ph] = tot.map { $0 / Double(count) } }
        }
        for j in 0..<ns {
            let lo = try CompactStats.readNpy(CompactTrees.leafURL(tr, "mgc", j), as: Int32.self).values
            var members = [[Int]](repeating: [], count: leaves["mgc"]![j].pdfs.count)
            for r in 0..<n { members[Int(lo[r])].append(r) }
            for li in members.indices where !members[li].isEmpty {
                let idx = members[li]
                guard let (ph, cnt) = mostCommon(idx.map { names[$0] }), let c = clean[ph], Double(cnt) >= 0.6 * Double(idx.count) else { continue }
                let w = idx.map { occ[j][$0] }
                let wsum = pairwise(w)
                let periodic = pairwise(idx.map { per[j][$0] < -20 ? occ[j][$0] : 0 })
                if wsum <= 0 || periodic < 0.5 * wsum { continue }
                var p = leaves["mgc"]![j].pdfs[li].map(Double.init)
                for k in 0..<D { p[k] = c[k] }
                p[0] += 0.0 / 8.686
                for k in D..<(3 * D) { p[k] = 0.0 }
                leaves["mgc"]![j].pdfs[li] = p.map { Float($0) }
            }
        }
    }

    /// numpy's pairwise sum of float32 values (in float32).
    static func pairwise(_ a: [Float]) -> Float {
        func go(_ s: ArraySlice<Float>) -> Float {
            let n = s.count, b = s.startIndex
            if n < 8 { var r: Float = 0; for v in s { r += v }; return r }
            if n <= 128 {
                var r = (0..<8).map { s[b + $0] }
                var i = 8
                while i < n - n % 8 { for j in 0..<8 { r[j] += s[b + i + j] }; i += 8 }
                var res = ((r[0] + r[1]) + (r[2] + r[3])) + ((r[4] + r[5]) + (r[6] + r[7]))
                while i < n { res += s[b + i]; i += 1 }
                return res
            }
            var n2 = n / 2
            n2 -= n2 % 8
            return go(s[b..<(b + n2)]) + go(s[(b + n2)...])
        }
        return go(a[...])
    }
}
