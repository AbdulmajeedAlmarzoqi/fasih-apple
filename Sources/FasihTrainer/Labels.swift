import CRHVoice
import Foundation

/// Full-context labels by the engine's own labeller (the original's pipeline_py.labels and scripts/full_labels.py).
public enum Labels {
    public enum Failure: LocalizedError {
        case labeller(String)
        case noneToBlame
        case unreadable(Int)

        public var errorDescription: String? {
            switch self {
            case .labeller(let m): return "the labeller failed: \(m)"
            case .noneToBlame: return "the labeller failed, but no single sentence could be blamed"
            case .unreadable(let n): return "\(n) sentences cannot be read in this language: is the language right?"
            }
        }
    }

    /// make_root's stand-in voice (voice.info and the band-pass filters) and the empty label configuration.
    static func prepare(_ root: TrainingRoot, _ language: TrainingLanguage) throws {
        let fm = FileManager.default
        try TrainingRoot.makeDirectory(root.labelConfig)
        let rate = root.standInVoice.appendingPathComponent("24000", isDirectory: true)
        if !fm.fileExists(atPath: root.standInVoice.appendingPathComponent("voice.info").path) {
            try TrainingRoot.makeDirectory(rate)
            try "name=Ref\nlanguage=\(language.rawValue)\ngender=male\nformat=4\nrevision=1\n"
                .write(to: root.standInVoice.appendingPathComponent("voice.info"), atomically: true, encoding: .utf8)
            try? fm.removeItem(at: rate.appendingPathComponent("bpf.txt"))
            try fm.copyItem(at: TrainingData.bandPassFilters, to: rate.appendingPathComponent("bpf.txt"))
        }
    }

    /// The labeller on one SSML file: lab files without times (prefix) or with the aligned times of mono.
    static func run(_ root: TrainingRoot, _ language: TrainingLanguage, ssml: URL, out: URL, prefix: String? = nil, mono: URL? = nil) throws -> Int {
        var error = [CChar](repeating: 0, count: 1024)
        let n = fasih_labels_write(TrainingData.languageFolder(language).path, root.standInVoice.path, root.labelConfig.path,
                                   ssml.path, out.path, prefix, mono?.path, &error, UInt(error.count))
        if n < 0 { throw Failure.labeller(String(cString: error)) }
        return Int(n)
    }

    /// pipeline_py.labels: input.ssml, ids.txt and lab0/u_N.lab for corpus/text.tsv. A sentence the language cannot
    /// read at all stops the labeller for every sentence: those sentences are found, left out (log) and the rest
    /// labelled again; more than max(20, 5%) of them means the language is wrong.
    public static func make(_ root: TrainingRoot, _ language: TrainingLanguage, log: (String) -> Void = { _ in }) throws {
        if TrainingRoot.ok(root.ids), let ids = try? root.readIDs(), TrainingRoot.count(root.lab0, ".lab") >= ids.count { return }
        try prepare(root, language)
        try TrainingRoot.makeDirectory(root.work)
        var rows = try CorpusLine.read(root.textTSV)
        for attempt in 0..<2 {
            let sentences = rows.map { TrainingText.sentence($0.text, language) }
            try TrainingText.ssml(sentences, language).write(to: root.inputSSML, atomically: true, encoding: .utf8)
            try (rows.map(\.id).joined(separator: "\n") + "\n").write(to: root.ids, atomically: true, encoding: .utf8)
            try? FileManager.default.removeItem(at: root.lab0)
            try TrainingRoot.makeDirectory(root.lab0)
            do {
                _ = try run(root, language, ssml: root.inputSSML, out: root.lab0, prefix: "u")
                return
            } catch {
                if attempt == 1 { throw error }
            }
            let bad = try unreadable(root, language, sentences: sentences, ids: rows.map(\.id), log: log)
            if bad.isEmpty { throw Failure.noneToBlame }
            if bad.count > max(20, rows.count / 20) { throw Failure.unreadable(bad.count) }
            for r in rows where bad.contains(r.id) { log("left out, unreadable text: \(r.id)\t\(String(format: "%.3f", r.seconds))\t\(r.text)") }
            rows.removeAll { bad.contains($0.id) }
            try CorpusLine.write(rows, to: root.textTSV)
        }
    }

    /// _unreadable: label the sentences 500 at a time, halving the pieces that fail down to single sentences.
    static func unreadable(_ root: TrainingRoot, _ language: TrainingLanguage, sentences: [String], ids: [String],
                           log: (String) -> Void) throws -> Set<String> {
        log("finding the sentences the language cannot read")
        let test = root.work.appendingPathComponent("labtest", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: test) }
        func fails(_ lo: Int, _ hi: Int) -> Bool {
            try? FileManager.default.removeItem(at: test)
            let out = test.appendingPathComponent("out", isDirectory: true)
            guard (try? TrainingRoot.makeDirectory(out)) != nil else { return true }
            let ssml = test.appendingPathComponent("t.ssml")
            guard (try? TrainingText.ssml(Array(sentences[lo..<hi]), language).write(to: ssml, atomically: true, encoding: .utf8)) != nil else { return true }
            return (try? run(root, language, ssml: ssml, out: out, prefix: "u")) == nil
        }
        var bad: [String] = [], stack: [(Int, Int)] = []
        for lo in stride(from: 0, to: sentences.count, by: 500) where fails(lo, min(sentences.count, lo + 500)) {
            stack.append((lo, min(sentences.count, lo + 500)))
        }
        while let (lo, hi) = stack.popLast() {
            if hi - lo == 1 { bad.append(ids[lo]); continue }
            let mid = (lo + hi) / 2
            for (a, b) in [(lo, mid), (mid, hi)] where fails(a, b) { stack.append((a, b)) }
        }
        log("\(bad.count) sentence(s) cannot be read and are left out")
        return Set(bad)
    }

    /// full_labels.py: work/full/ID.lab, the full-context labels with the aligned times and pauses of work/mono.
    /// The sentences go in the order the labeller lists the mono files (by file name, byte by byte); the original
    /// sorts the ids instead, which is the same order unless an id has a character sorting before ".".
    public static func makeAligned(_ root: TrainingRoot, _ language: TrainingLanguage) throws {
        let names = try FileManager.default.contentsOfDirectory(atPath: root.mono.path).filter { $0.hasSuffix(".lab") }
            .sorted { $0.byteLess($1) }
        let text = Dictionary(try CorpusLine.read(root.textTSV).map { ($0.id, $0.text) }, uniquingKeysWith: { a, _ in a })
        let sentences = names.map { TrainingText.alignedSentence(text[String($0.dropLast(4))] ?? "", language) }
        // 2.2 (T-01): mono.ssml marks the alignment as done (the next run skips it), so it is written under another name
        // and renamed only once the labeller has made every label
        let part = root.monoSSML.appendingPathExtension("part")
        try TrainingText.ssml(sentences, language).write(to: part, atomically: true, encoding: .utf8)
        try TrainingRoot.makeDirectory(root.full)
        _ = try run(root, language, ssml: part, out: root.full, mono: root.mono)
        let made = (try FileManager.default.contentsOfDirectory(atPath: root.full.path)).filter { $0.hasSuffix(".lab") }.count
        guard made >= names.count else {
            throw LabelError.incomplete("the labeller failed (\(made) of \(names.count) labels)")
        }
        _ = try? FileManager.default.removeItem(at: root.monoSSML)
        try FileManager.default.moveItem(at: part, to: root.monoSSML)
    }

    public enum LabelError: LocalizedError {
        case incomplete(String)
        public var errorDescription: String? { if case .incomplete(let m) = self { return m }; return nil }
    }
}
