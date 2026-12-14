import FasihKit
import Foundation

/// A training folder laid out as the original trainer's (pipeline_py.make_root): corpus/ (24 kHz recordings and
/// text.tsv), work/ (labels, features, alignment), labelcfg/ and the labeller's stand-in voice.
public struct TrainingRoot: Sendable {
    public let url: URL
    public init(_ url: URL) { self.url = url }

    public var corpus: URL { url.appendingPathComponent("corpus", isDirectory: true) }
    public var wavs: URL { corpus.appendingPathComponent("wav", isDirectory: true) }
    public var textTSV: URL { corpus.appendingPathComponent("text.tsv") }
    public var work: URL { url.appendingPathComponent("work", isDirectory: true) }
    public var ids: URL { work.appendingPathComponent("ids.txt") }
    public var inputSSML: URL { work.appendingPathComponent("input.ssml") }
    public var lab0: URL { work.appendingPathComponent("lab0", isDirectory: true) }
    public var feat: URL { work.appendingPathComponent("feat", isDirectory: true) }
    public var feat2: URL { work.appendingPathComponent("feat2", isDirectory: true) }
    public var align: URL { work.appendingPathComponent("align", isDirectory: true) }
    public var mono: URL { work.appendingPathComponent("mono", isDirectory: true) }
    public var monoSSML: URL { work.appendingPathComponent("mono.ssml") }
    public var full: URL { work.appendingPathComponent("full", isDirectory: true) }
    public var labelConfig: URL { url.appendingPathComponent("labelcfg", isDirectory: true) }
    public var standInVoice: URL { url.appendingPathComponent("data/voices/ref", isDirectory: true) }

    public func wav(_ id: String) -> URL { wavs.appendingPathComponent(id + ".wav") }

    /// The ids of the labelled sentences, in ids.txt order (lab0/u_N.lab is the N-th, from 1).
    public func readIDs() throws -> [String] {
        try String(contentsOf: ids, encoding: .utf8).split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    /// pipeline_py.ok: the file is there and not empty.
    static func ok(_ url: URL) -> Bool {
        ((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) > 0
    }

    static func count(_ dir: URL, _ ext: String) -> Int {
        ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(ext) }.count
    }

    public static func makeDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
}

/// One line of corpus/text.tsv: id, seconds, text.
public struct CorpusLine: Equatable, Sendable {
    public var id: String
    public var seconds: Double
    public var text: String

    public static func read(_ url: URL) throws -> [CorpusLine] {
        try String(contentsOf: url, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: true).compactMap { line in
            let p = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard p.count == 3 else { return nil }
            return CorpusLine(id: String(p[0]), seconds: Double(p[1]) ?? 0, text: String(p[2]))
        }
    }

    public static func write(_ lines: [CorpusLine], to url: URL) throws {
        let s = lines.map { "\($0.id)\t\(String(format: "%.3f", $0.seconds))\t\($0.text)\n" }.joined()
        try s.write(to: url, atomically: true, encoding: .utf8)
    }
}

/// Where the trainer finds the app's language data.
public enum TrainingData {
    /// The language's folder: the app's own, or (2.2: German, Norwegian, Turkish) its installed language pack's.
    public static func languageFolder(_ language: TrainingLanguage) -> URL {
        if language.needsLanguagePack {
            return LanguagePacks.dataFolder(for: language.rawValue)
                ?? FasihPaths.shared.languagePacks.appendingPathComponent("\(language.rawValue)/data", isDirectory: true)
        }
        return FasihPaths.shared.data.appendingPathComponent("languages/\(language.rawValue)", isDirectory: true)
    }

    /// A language whose pack is not installed (2.2): it is installed with a voice of that language, or from the trainer.
    public struct LanguageMissing: LocalizedError {
        public let language: TrainingLanguage
        public var errorDescription: String? {
            "the \(language.rawValue) language is not installed: download it when you choose the language, or with a voice in it"
        }
    }

    /// Throws when the language comes from a language pack that is not installed (the original's job.py lang_dir).
    public static func checkLanguage(_ language: TrainingLanguage) throws {
        if language.needsLanguagePack && !LanguagePacks.isInstalled(language.rawValue) { throw LanguageMissing(language: language) }
    }

    /// The engine's band-pass filters (Fasih's engine/bpf.txt), as the compact voices carry them.
    public static var bandPassFilters: URL {
        FasihPaths.shared.data.appendingPathComponent("voices/Aseel/24000/bpf.txt")
    }
}

extension String {
    /// Python's order of strings: by code point (Swift's < compares extended grapheme clusters).
    func pyLess(_ other: String) -> Bool { unicodeScalars.lexicographicallyPrecedes(other.unicodeScalars) { $0.value < $1.value } }
    /// C++ std::string's order: by UTF-8 byte.
    func byteLess(_ other: String) -> Bool { utf8.lexicographicallyPrecedes(other.utf8) }
}
