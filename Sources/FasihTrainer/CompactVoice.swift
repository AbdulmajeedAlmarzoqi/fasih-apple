import CTrainer
import Foundation

/// A compact (HTS) voice's training, as the original trainer runs it (pipeline_py.compact, after the shared stages):
/// statistics and trees, realignment with the tied spectrum models, statistics and trees again, larger spectrum trees,
/// calibration, the duration tree with pauses apart, cleaned pitch statistics and their trees.
public enum CompactVoice {
    // ------------------------------------------------------------ realign

    /// cmd_realign: every utterance re-segmented into its phones' states with train's tied spectrum models (in
    /// parallel); work/align/ID.npy rewritten.
    @discardableResult
    public static func realign(_ root: TrainingRoot, train: String, mgcDim: Int = 40, mgcFolder: String = "feat2") throws -> Int {
        let tr = root.work.appendingPathComponent(train, isDirectory: true)
        let ns = CompactStats.states, dd = 3 * mgcDim
        var trees: [CompactTrees.Tree] = [], leafOf: [[Int32]] = []
        for j in 0..<ns {
            trees.append(try CompactTrees.load(tr, "mgc", j))
            leafOf.append(try CompactStats.readNpy(CompactTrees.leafURL(tr, "mgc", j), as: Int32.self).values)
        }
        let text = try String(contentsOf: tr.appendingPathComponent("offsets.json"), encoding: .utf8)
        let ids = offsetIDs(text)
        let spans = try CompactTrees.offsets(tr)
        let done = Locked(0), failure = Locked<Error?>(nil)
        DispatchQueue.concurrentPerform(iterations: min(ids.count, spans.count)) { k in
            do {
                let uid = ids[k], (o, n) = spans[k]
                let mgc = try UnitDatabase.floats(root.work.appendingPathComponent("\(mgcFolder)/mgc/\(uid).mgc"))
                let T = mgc.count / mgcDim, S = n * ns
                var pdfs = [Float](repeating: 0, count: S * 2 * dd)
                for u in 0..<n {
                    for j in 0..<ns {
                        let p = trees[j].pdf(Int(leafOf[j][o + u]))
                        for (i, v) in p.prefix(2 * dd).enumerated() { pdfs[(u * ns + j) * 2 * dd + i] = v }
                    }
                }
                var path = [Int32](repeating: 0, count: T)
                let score = ctr_hts_realign_utterance(mgc, Int32(T), Int32(mgcDim), pdfs, Int32(S), &path)
                if score < -1e29 { return }
                var segs: [Int32] = [], st = 0
                for t in 1...T where t == T || path[t] != path[st] {
                    segs += [path[st] / Int32(ns), path[st] % Int32(ns), Int32(st), Int32(t)]
                    st = t
                }
                try Npy.write(int32: segs, shape: [segs.count / 4, 4], to: root.align.appendingPathComponent(uid + ".npy"))
                done.withLock { $0 += 1 }
            } catch { failure.withLock { if $0 == nil { $0 = error } } }
        }
        if let e = failure.value { throw e }
        return done.value
    }

    /// The utterance ids of offsets.json, in file order.
    static func offsetIDs(_ text: String) -> [String] {
        var out: [String] = []
        let scanner = Scanner(string: text)
        scanner.charactersToBeSkipped = nil
        while scanner.scanUpToString("\"") != nil || !scanner.isAtEnd {
            guard scanner.scanString("\"") != nil, let id = scanner.scanUpToString("\""), scanner.scanString("\"") != nil else { break }
            out.append(id)
            _ = scanner.scanUpToString("]")
            _ = scanner.scanString("]")
        }
        return out
    }

    // ------------------------------------------------------------ folders

    /// new_voice.sh's link(): every file of one training folder into another, except names matching skip
    /// (hard links; a copy where the disk cannot link).
    static func linkAll(_ src: URL, _ dst: URL, skip: (String) -> Bool) throws {
        let fm = FileManager.default
        try TrainingRoot.makeDirectory(dst)
        for f in try fm.contentsOfDirectory(atPath: src.path).sorted() where !skip(f) {
            let a = src.appendingPathComponent(f), b = dst.appendingPathComponent(f)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: a.path, isDirectory: &isDir), !isDir.boolValue else { continue }
            try? fm.removeItem(at: b)
            do { try fm.linkItem(at: a, to: b) } catch { try fm.copyItem(at: a, to: b) }
        }
    }

    // ------------------------------------------------------------ the voice

    /// mkpatch.py: the bytes of other that differ from base (files of the same size), in runs that start anew after
    /// a gap of more than 4 bytes: "FPAT", u32 count, then per run u64 offset, u32 length and the bytes.
    public static func patch(base: Data, other: Data) throws -> Data {
        guard base.count == other.count else { throw PremiumVoice.Failure.format("variants must have the same size") }
        var runs: [(Int, Int)] = []
        base.withUnsafeBytes { a in
            other.withUnsafeBytes { b in
                var i = 0
                while i < a.count {
                    if a[i] == b[i] { i += 1; continue }
                    var e = i, last = i
                    while e < a.count {
                        if a[e] != b[e] { last = e }
                        else if e - last > 4 { break }
                        e += 1
                    }
                    runs.append((i, last + 1))
                    i = last + 1
                }
            }
        }
        var out = Data("FPAT".utf8)
        PremiumVoice.put32(&out, runs.count)
        for (s, e) in runs {
            PremiumVoice.put64(&out, s); PremiumVoice.put32(&out, e - s)
            out.append(other[(other.startIndex + s)..<(other.startIndex + e)])
        }
        return out
    }

    /// write_compact's voice files and variants: variants/base.data, the patches for less noise in voiced sounds
    /// (b6, b12, b20) and for repairs (voiceless consonants, the hamza, softer unvoiced sounds), gain.txt.
    public static func writeVoice(_ root: TrainingRoot, name: String, language: TrainingLanguage, gender: Trainer.Gender,
                                  voice: URL) throws {
        let variants = voice.appendingPathComponent("variants", isDirectory: true)
        try TrainingRoot.makeDirectory(voice.appendingPathComponent("24000"))
        try TrainingRoot.makeDirectory(variants)
        let bpf = voice.appendingPathComponent("24000/bpf.txt")
        try? FileManager.default.removeItem(at: bpf)
        try FileManager.default.copyItem(at: TrainingData.bandPassFilters, to: bpf)
        try "name=\(name)\nlanguage=\(language.rawValue)\ngender=\(gender.rawValue)\nformat=4\nrevision=1\n"
            .write(to: voice.appendingPathComponent("voice.info"), atomically: true, encoding: .utf8)
        try "beta=0.300\ngain=0.7\n".write(to: voice.appendingPathComponent("voice.params"), atomically: true, encoding: .utf8)
        try "0.7\n".write(to: variants.appendingPathComponent("gain.txt"), atomically: true, encoding: .utf8)
        var o = CompactWriter.Options()
        o.silentPauses = true
        o.allah = language == .arabic
        o.durationPercentile = 97
        let vratio = root.work.appendingPathComponent("train2v2/vratio.npy")
        if TrainingRoot.ok(vratio) {
            o.varianceRatio = try CompactStats.readNpy(vratio, as: Double.self).values
            o.varianceWeight = 0.7
        }
        let tmp = root.url.appendingPathComponent("variants_tmp", isDirectory: true)
        try TrainingRoot.makeDirectory(tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let base = variants.appendingPathComponent("base.data")
        try CompactWriter.write(root, train: "train2v5", language: language, options: o, to: base)
        let baseData = try Data(contentsOf: base)
        for b in [6, 12, 20] {
            var ob = o
            ob.bapOffset = -Double(b)
            let u = tmp.appendingPathComponent("b\(b).data")
            try CompactWriter.write(root, train: "train2v5", language: language, options: ob, to: u)
            try patch(base: baseData, other: Data(contentsOf: u)).write(to: variants.appendingPathComponent("b\(b).patch"), options: .atomic)
        }
        var orep = o
        orep.fixVoiceless = true; orep.phoneC0 = [("Q", 1...3, -3)]; orep.softUnvoiced = true
        let u = tmp.appendingPathComponent("repair.data")
        try CompactWriter.write(root, train: "train2v5", language: language, options: orep, to: u)
        try patch(base: baseData, other: Data(contentsOf: u)).write(to: variants.appendingPathComponent("repair.patch"), options: .atomic)
    }

    // ------------------------------------------------------------ the training

    /// pipeline_py.compact's training up to the final trees (train2v5); calibration through calibrate.
    public static func train(_ root: TrainingRoot, language: TrainingLanguage,
                             calibrate: (TrainingRoot) throws -> Void,
                             log: @escaping @Sendable (String) -> Void = { _ in },
                             progress: @escaping @Sendable (String, Int, Int) -> Void = { _, _, _ in },
                             cancelled: @escaping @Sendable () -> Bool = { false }) throws {
        let w = root.work
        func ok(_ path: String) -> Bool { TrainingRoot.ok(w.appendingPathComponent(path)) }
        func check() throws { if cancelled() { throw CancellationError() } }
        var stats = CompactStats.Options()
        var trees = CompactTrees.Options()
        trees.minOccMgc = 200
        if !ok("train2v2/tree_mgc_4.json") {
            if !ok("train1/codes.npy") {
                progress("stats 1", 0, 1)
                try CompactStats.run(root, train: "train1", language: language, options: stats, log: log)
            }
            try check()
            progress("trees 1", 0, 1)
            try CompactTrees.run(root, train: "train1", language: language, options: trees, log: log)
            try check()
            if !ok("train2/codes.npy") {
                progress("context realign", 0, 1)
                log("realigned \(try realign(root, train: "train1"))")
                progress("stats 2", 0, 1)
                try CompactStats.run(root, train: "train2", language: language, options: stats, log: log)
            }
            try check()
            progress("trees 2", 0, 1)
            try CompactTrees.run(root, train: "train2", language: language, options: trees, log: log)
            try check()
            // final_trees.sh: the same statistics, larger spectrum trees
            try linkAll(w.appendingPathComponent("train2"), w.appendingPathComponent("train2v2")) {
                $0.hasPrefix("tree_mgc") || $0.hasPrefix("leafof_mgc") || $0 == "gv.npz"
            }
            var v2 = CompactTrees.Options()
            v2.mdl = 0.5; v2.onlyStreams = ["mgc"]; v2.minOccMgc = 50
            progress("spectrum trees", 0, 1)
            try CompactTrees.run(root, train: "train2v2", language: language, options: v2, log: log)
        }
        try check()
        // calib.txt: every 60th utterance from the 20th
        if !ok("calib.txt") {
            let ids = try root.readIDs()
            let lines = ids.enumerated().filter { ($0.offset + 1) % 60 == 20 }.map { $0.element + "\n" }.joined()
            try lines.write(to: w.appendingPathComponent("calib.txt"), atomically: true, encoding: .utf8)
        }
        if !ok("train2v2/vratio.npy") {
            progress("calibration", 0, 1)
            try calibrate(root)
        }
        try check()
        // new_voice.sh: the duration tree with a cap on final lengthening and pauses apart
        if !FileManager.default.fileExists(atPath: CompactTrees.treeURL(w.appendingPathComponent("train2v3"), "dur", nil).path) {
            try linkAll(w.appendingPathComponent("train2v2"), w.appendingPathComponent("train2v3")) {
                $0.hasPrefix("tree_dur") || $0.hasPrefix("leafof_dur")
            }
            var v3 = CompactTrees.Options()
            v3.onlyStreams = ["dur"]; v3.durationFinalCap = 1.5; v3.durationSplitPause = true
            progress("duration", 0, 1)
            try CompactTrees.run(root, train: "train2v3", language: language, options: v3, log: log)
        }
        try check()
        // pitch statistics with h and the hamza left to the tracker, the contour cleaned
        if !ok("train2v4_lf0st/st_lf0_4.npy") {
            stats.voicedOK = ["h", "Q"]; stats.lf0Clean = true; stats.lf0Only = true
            progress("pitch statistics", 0, 1)
            try CompactStats.run(root, train: "train2v4_lf0st", language: language, options: stats, log: log)
        }
        try check()
        if !FileManager.default.fileExists(atPath: CompactTrees.treeURL(w.appendingPathComponent("train2v5"), "lf0", 4).path) {
            let v5 = w.appendingPathComponent("train2v5")
            try linkAll(w.appendingPathComponent("train2v3"), v5) {
                $0.hasPrefix("tree_lf0") || $0.hasPrefix("leafof_lf0") || $0.hasPrefix("st_lf0")
            }
            try linkAll(w.appendingPathComponent("train2v4_lf0st"), v5) { !$0.hasPrefix("st_lf0_") }
            var t5 = CompactTrees.Options()
            t5.onlyStreams = ["lf0"]; t5.minOccLf0 = 200
            progress("pitch trees", 0, 1)
            try CompactTrees.run(root, train: "train2v5", language: language, options: t5, log: log)
        }
    }
}
