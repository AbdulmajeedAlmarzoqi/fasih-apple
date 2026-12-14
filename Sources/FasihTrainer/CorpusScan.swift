import AVFoundation
import CryptoKit
import FasihKit
import FasihTextSupport
import Foundation

/// Finds the recordings and their texts in whatever the user picked (folders, zips, files), whichever way the corpus
/// is laid out: the original trainer's addon_src/trainer/corpus_scan.py (Riad Assoum, Fasih, GPL-3.0).
///   - a table of file names and texts (metadata.csv "id|text|normalized", Fasih's script "00001|text", "file_name,text"
///     with a header; .csv, .tsv, .txt, .list)
///   - a JSON or JSON Lines file with an audio path and a text per entry
///   - one text file next to each recording (name.wav and name.txt or name.lab)
///   - a plain list of sentences, one per line, with recordings numbered in the same order (1.wav is line 1)
public struct CorpusScan: Sendable {
    public struct Item: Sendable, Equatable {
        public var audio: URL
        public var text: String
    }

    public enum Method: String, Sendable { case none = "", sidecar, table, lines, json }

    public var items: [Item] = []
    /// Recordings found.
    public var audio = 0
    /// Recordings without a text.
    public var unmatchedAudio: [URL] = []
    /// Texts without a recording.
    public var unmatchedText = 0
    public var method: Method = .none
    /// The table or list the texts came from, if any.
    public var transcript: URL?
    /// The matched recordings' total length; estimated when some lengths could not be read exactly.
    public var seconds = 0.0
    public var estimated = false
    public var unknownLength = 0
    /// Share of Arabic words that carry harakat (nil without Arabic).
    public var diacritized: Double?
    public var arabic = false
    public var latin = false
    public var duplicates = 0
    public var noRecordings = false

    /// The original's audio formats, and those Core Audio reads on a Mac (Voice Memos' .m4a, AIFF, CAF).
    public static let audioExtensions = [".wav", ".flac", ".mp3", ".ogg", ".oga", ".opus", ".m4a", ".aif", ".aiff", ".caf", ".aac"]
    static let textExtensions = [".csv", ".tsv", ".txt", ".list", ".lab", ".json", ".jsonl", ".trans"]
    static let sidecarExtensions = [".txt", ".lab", ".normalized.txt", ".original.txt"]
    static let metadataNames: Set<String> = ["metadata.csv", "metadata.tsv", "metadata.txt"]

    static func hasSuffix(_ name: String, _ list: [String]) -> Bool {
        let low = name.lowercased()
        return list.contains { low.hasSuffix($0) }
    }

    // ------------------------------------------------------------ names

    /// key_of: the file name without folders or extension, in lower case; numbers without leading zeros (00012 = 12).
    public static func key(_ name: String) -> String {
        let trimmed = name.pyStrip().trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        var b = String(trimmed.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "/" || $0 == "\\" }).last ?? "")
        for ext in audioExtensions where b.lowercased().hasSuffix(ext) {
            b = String(b.dropLast(ext.count))
            break
        }
        b = b.pyStrip().lowercased()
        let scalars = b.unicodeScalars
        if !scalars.isEmpty, scalars.allSatisfy({ $0.properties.numericType == .decimal }) {
            let digits = String(scalars.map { Character(String(Int($0.properties.numericValue ?? 0))) })
            let stripped = digits.drop { $0 == "0" }
            return stripped.isEmpty ? "0" : String(stripped)
        }
        return b
    }

    /// read_text: UTF-8 (with or without a BOM), UTF-16 with a BOM, else Windows Arabic (cp1256).
    public static func readText(_ data: Data) -> String {
        if let t = String(data: data, encoding: .utf8) { return t.hasPrefix("\u{FEFF}") ? String(t.dropFirst()) : t }
        if data.count >= 2, (data[data.startIndex] == 0xFF && data[data.startIndex + 1] == 0xFE) || (data[data.startIndex] == 0xFE && data[data.startIndex + 1] == 0xFF),
           let t = String(data: data, encoding: .utf16) {
            return t
        }
        let cp1256 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.windowsArabic.rawValue)))
        return String(data: data, encoding: cp1256) ?? String(decoding: data, as: UTF8.self)
    }

    // ------------------------------------------------------------ files

    /// expand: every audio and text file of the picked paths; zips (and zips inside the folders) unpacked, only their
    /// audio and text files, into extractTo.
    static func expand(_ paths: [URL], extractTo: URL, progress: ((Int, Int) -> Void)?, cancelled: (() -> Bool)?) throws -> (audio: [URL], texts: [URL]) {
        var audio: [URL] = [], texts: [URL] = [], zips: [URL] = []
        let fm = FileManager.default
        func add(_ u: URL) {
            let name = u.lastPathComponent
            if hasSuffix(name, audioExtensions) {
                audio.append(u)
            } else if hasSuffix(name, textExtensions), let size = try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 200 * 1024 * 1024 {
                texts.append(u)
            }
        }
        func walk(_ dir: URL) {
            let names = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).sorted()
            var dirs: [URL] = []
            for n in names {
                let u = dir.appendingPathComponent(n)
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: u.path, isDirectory: &isDir) else { continue }
                if isDir.boolValue {
                    if !n.hasPrefix(".") && n != "__MACOSX" { dirs.append(u) }
                } else if n.lowercased().hasSuffix(".zip") {
                    zips.append(u)
                } else {
                    add(u)
                }
            }
            for d in dirs { walk(d) }
        }
        for p in paths {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: p.path, isDirectory: &isDir), isDir.boolValue { walk(p) }
            else if p.lastPathComponent.lowercased().hasSuffix(".zip") { zips.append(p) }
            else { add(p) }
        }
        let unsafeChars = PyRegex(#"[^\w.-]+"#)
        for z in zips {
            // 2.2 (T-03): each zip gets a folder of its own, named after its full path, size and date, and a file is
            // reused only when its size and CRC match (two dataset.zip files with transcripts of the same length gave
            // the first one's)
            let values = try? z.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let mtime = Int((values?.contentModificationDate ?? .distantPast).timeIntervalSince1970)
            let identity = "\(z.standardizedFileURL.path)|\(values?.fileSize ?? 0)|\(mtime)"
            let ident = Insecure.SHA1.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined().prefix(10)
            let dest = extractTo.appendingPathComponent(unsafeChars.sub("_", z.deletingPathExtension().lastPathComponent) + "_" + ident,
                                                        isDirectory: true)
            let archive = try ZipArchive(url: z)
            let entries = archive.entries.filter {
                !$0.isDirectory && !$0.path.contains("__MACOSX") && hasSuffix($0.path, audioExtensions + textExtensions)
            }
            // 2.2: extraction is bounded
            let total = entries.reduce(0) { $0 + $1.size }
            if entries.count > 500_000 || total > 200 << 30 {
                throw ScanError.tooLarge(z.lastPathComponent, entries.count, total >> 30)
            }
            for (i, e) in entries.enumerated() {
                if cancelled?() == true { throw CancellationError() }
                guard let parts = ZipArchive.safeComponents(of: e.path), !parts.isEmpty else { continue }   // a name that would leave the folder
                let out = parts.reduce(dest) { $0.appendingPathComponent($1) }
                let size = (try? out.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
                if size != e.size || (try? ZipArchive.crc(ofFile: out)) != e.crc {
                    try TrainingRoot.makeDirectory(out.deletingLastPathComponent())
                    let part = out.appendingPathExtension("part")
                    try archive.extract(e, to: part)
                    _ = try? fm.removeItem(at: out)
                    try fm.moveItem(at: part, to: out)
                }
                add(out)
                if i % 25 == 0 { progress?(i, entries.count) }
            }
        }
        return (audio, texts)
    }

    public enum ScanError: LocalizedError {
        case tooLarge(String, Int, Int)
        public var errorDescription: String? {
            if case .tooLarge(let name, let files, let gb) = self { return "\(name) is too large to unpack (\(files) files, \(gb) GB)" }
            return nil
        }
    }

    // ------------------------------------------------------------ transcripts

    static func lines(_ text: String) -> [Substring] {
        // str.splitlines' line ends
        text.split(omittingEmptySubsequences: false, whereSeparator: { c in
            c.isNewline || c == "\u{1C}" || c == "\u{1D}" || c == "\u{1E}"
        })
    }

    /// _rows: the delimiter found in at least 80% of the first 200 lines ("|", tab or ","), and the rows.
    static func rows(_ text: String) -> [[String]]? {
        let ls = lines(text).filter { !$0.pyStrip().isEmpty }
        guard !ls.isEmpty else { return nil }
        var best: (Character, Int)?
        let head = ls.prefix(200)
        for d: Character in ["|", "\t", ","] {
            let n = head.filter { $0.contains(d) }.count
            if Double(n) >= 0.8 * Double(min(ls.count, 200)) && (best == nil || n > best!.1) { best = (d, n) }
        }
        guard let d = best?.0 else { return nil }
        if d == "," { return CSV.parse(ls.joined(separator: "\n")) }
        return ls.map { $0.split(separator: d, omittingEmptySubsequences: false).map(String.init) }
    }

    static func lettersShare(_ s: String) -> Double {
        let t = s.pyStrip()
        guard !t.unicodeScalars.isEmpty else { return 0 }
        return Double(t.unicodeScalars.filter(isLetter).count) / Double(t.unicodeScalars.count)
    }

    /// [^\W\d_]: Unicode letters, and the numbers that are not digits (\w is str.isalnum).
    static func isLetter(_ u: Unicode.Scalar) -> Bool {
        switch u.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .letterNumber, .otherNumber: return true
        default: return false
        }
    }
    static func isArabicLetter(_ u: Unicode.Scalar) -> Bool { (0x0621...0x064A).contains(u.value) }
    static func isHaraka(_ u: Unicode.Scalar) -> Bool { (0x064B...0x0652).contains(u.value) }

    /// table_pairs: {key: text} from the table whose id column matches the recordings best, and its number of rows.
    static func tablePairs(_ text: String, _ keys: Set<String>) -> ([String: String], Int) {
        guard let rows = rows(text) else { return ([:], 0) }
        let width = rows.prefix(50).map(\.count).max() ?? 0
        guard width >= 2 else { return ([:], 0) }
        var bestC = 0, bestN = -1
        for c in 0..<width {
            let n = rows.filter { $0.count > c && keys.contains(key($0[c])) }.count
            if n > bestN { bestC = c; bestN = n }
        }
        guard bestN > 0 else { return ([:], rows.count) }
        // the text column: mostly letters and long; of several (LJSpeech: as written, then normalized) the last one;
        // harakat win for Arabic
        var cands: [(har: Bool, c: Int, avg: Double)] = []
        for c in 0..<width where c != bestC {
            let vals = rows.prefix(300).filter { $0.count > c }.map { $0[c] }
            guard !vals.isEmpty else { continue }
            let share = vals.map(lettersShare).reduce(0, +) / Double(vals.count)
            let avg = Double(vals.map { $0.unicodeScalars.count }.reduce(0, +)) / Double(vals.count)
            let ar = vals.map { $0.unicodeScalars.filter(isArabicLetter).count }.reduce(0, +)
            let har = Double(vals.map { $0.unicodeScalars.filter(isHaraka).count }.reduce(0, +)) / Double(max(1, ar))
            if share > 0.4 && avg > 3 { cands.append((har > 0.3, c, avg)) }
        }
        guard let top = cands.map(\.avg).max() else { return ([:], rows.count) }
        let good = cands.filter { $0.avg > 0.6 * top }
        let textC = good.max { ($0.har ? 1 : 0, $0.c) < ($1.har ? 1 : 0, $1.c) }!.c
        var out: [String: String] = [:]
        var real = rows.filter { $0.count > max(bestC, textC) }
        for x in real {
            let k = key(x[bestC]), t = x[textC].pyStrip()
            if keys.contains(k) && !t.isEmpty { out[k] = t }
        }
        if let first = real.first, !keys.contains(key(first[bestC])) { real.removeFirst() }   // a header is not a missing recording
        return (out, real.count)
    }

    static let jsonAudio = ["audio_filepath", "audio", "file_name", "filename", "file", "path", "wav", "audio_path", "id"]
    static let jsonText = ["text", "sentence", "transcript", "transcription", "normalized_text", "normalized", "label"]

    /// Python's truthiness of a parsed JSON value (for `a or b`).
    static func truthy(_ v: Any?) -> Bool {
        switch v {
        case nil, is NSNull: return false
        case let s as String: return !s.isEmpty
        case let a as [Any]: return !a.isEmpty
        case let d as [String: Any]: return !d.isEmpty
        case let n as NSNumber: return n.doubleValue != 0
        default: return true
        }
    }

    /// json_pairs: a JSON list (or {"data": [...]}) or JSON Lines of entries with an audio path and a text.
    static func jsonPairs(_ text: String, _ keys: Set<String>) -> ([String: String], Int) {
        var entries: Any = []
        if let data = try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed]) {
            if let list = data as? [Any] { entries = list }
            else if let dict = data as? [String: Any] {
                entries = truthy(dict["data"]) ? dict["data"]! : truthy(dict["items"]) ? dict["items"]! : Array(dict.values)
            }
        } else {
            var list: [Any] = []
            for l in lines(text) {
                let s = l.pyStrip()
                if s.hasPrefix("{"), let o = try? JSONSerialization.jsonObject(with: Data(s.utf8)) { list.append(o) }
            }
            entries = list
        }
        guard let list = entries as? [Any] else { return ([:], 0) }
        var out: [String: String] = [:]
        for case let e as [String: Any] in list {
            var a = jsonAudio.lazy.compactMap { e[$0] as? String }.first
            if a == nil, let d = e["audio"] as? [String: Any] { a = d["path"] as? String }
            let t = jsonText.lazy.compactMap { k -> String? in
                guard let s = e[k] as? String, !s.pyStrip().isEmpty else { return nil }
                return s
            }.first
            if let a, !a.isEmpty, let t, keys.contains(key(a)) { out[key(a)] = t.pyStrip() }
        }
        return (out, list.count)
    }

    /// lines_pairs: a plain list of sentences for recordings numbered in the same order (from 1, or from 0).
    static func linesPairs(_ text: String, _ keys: Set<String>) -> ([String: String], Int) {
        let ls = lines(text).map { $0.pyStrip() }.filter { !$0.isEmpty }
        let nums = keys.compactMap { k -> Int? in k.allSatisfy(\.isASCII) && k.allSatisfy(\.isNumber) ? Int(k) : nil }.sorted()
        guard !ls.isEmpty, Double(nums.count) >= 0.5 * Double(keys.count) else { return ([:], ls.count) }
        let start = nums.contains(0) ? 0 : 1
        var out: [String: String] = [:]
        for i in nums where i - start >= 0 && i - start < ls.count { out[String(i)] = ls[i - start] }
        return (out, ls.count)
    }

    // ------------------------------------------------------------ lengths

    /// The length of a recording: Core Audio's frame count when it opens the file (exact), else nil.
    static func duration(_ url: URL) -> (Double, Bool)? {
        guard let f = try? AVAudioFile(forReading: url), f.fileFormat.sampleRate > 0 else { return nil }
        return (Double(f.length) / f.fileFormat.sampleRate, true)
    }

    // ------------------------------------------------------------ the scan

    /// scan: progress(stage, done, total) with stage "unzip", "read" or "length".
    public static func scan(_ paths: [URL], extractTo: URL, progress: ((String, Int, Int) -> Void)? = nil,
                            cancelled: (() -> Bool)? = nil) throws -> CorpusScan {
        var s = CorpusScan()
        let (audio, texts) = try expand(paths, extractTo: extractTo, progress: { progress?("unzip", $0, $1) }, cancelled: cancelled)
        s.audio = audio.count
        if audio.isEmpty { s.noRecordings = true; return s }
        var byKey: [String: URL] = [:], order: [String] = []
        for a in audio {
            let k = key(a.path)
            if byKey[k] != nil { s.duplicates += 1 } else { order.append(k) }
            byKey[k] = a
        }
        let keys = Set(byKey.keys)
        var best: (pairs: [String: String], method: Method, file: URL?, rows: Int) = ([:], .none, nil, 0)
        // one text file per recording
        var side: [String: String] = [:]
        for k in order {
            let stem = byKey[k]!.deletingPathExtension().path
            for ext in sidecarExtensions where FileManager.default.fileExists(atPath: stem + ext) {
                if let d = try? Data(contentsOf: URL(fileURLWithPath: stem + ext)) {
                    let t = readText(d).pyStrip()
                    if !t.isEmpty { side[k] = t.pySplit().joined(separator: " ") }
                }
                break
            }
        }
        if !side.isEmpty { best = (side, .sidecar, nil, side.count) }
        let stems = Set(audio.map { $0.deletingPathExtension().path })
        let candidates = texts.filter {
            !stems.contains($0.deletingPathExtension().path) && !hasSuffix($0.lastPathComponent, [".normalized.txt", ".original.txt"])
        }.sorted {
            let a = metadataNames.contains($0.lastPathComponent.lowercased()) ? 0 : 1, b = metadataNames.contains($1.lastPathComponent.lowercased()) ? 0 : 1
            return (a, $0.path.unicodeScalars.count) < (b, $1.path.unicodeScalars.count)
        }
        for (i, t) in candidates.enumerated() {
            if cancelled?() == true { throw CancellationError() }
            progress?("read", i, candidates.count)
            guard let d = try? Data(contentsOf: t) else { continue }
            let content = readText(d)
            var tries: [(Method, [String: String], Int)] = []
            if hasSuffix(t.lastPathComponent, [".json", ".jsonl"]) {
                let (p, r) = jsonPairs(content, keys); tries.append((.json, p, r))
            } else {
                let (p, r) = tablePairs(content, keys); tries.append((.table, p, r))
                // A file read as a table that matches recordings is not also read as a list of sentences: the original
                // does, and with numbered recordings the list can win with whole rows ("00004|text") as the texts
                // when one recording has no row in the table.
                if p.isEmpty { let (p2, r2) = linesPairs(content, keys); tries.append((.lines, p2, r2)) }
            }
            for (how, pairs, rows) in tries where pairs.count > best.pairs.count { best = (pairs, how, t, rows) }
        }
        s.method = best.method
        s.transcript = best.file
        // sorted(pairs, key=lambda k: (len(k), k)): shorter keys first (2 before 10), then by code point
        let sortedKeys = best.pairs.keys.sorted { a, b in
            let la = a.unicodeScalars.count, lb = b.unicodeScalars.count
            return la != lb ? la < lb : a.pyLess(b)
        }
        for k in sortedKeys {
            s.items.append(Item(audio: byKey[k]!, text: best.pairs[k]!.pySplit().joined(separator: " ")))
        }
        s.unmatchedAudio = keys.subtracting(best.pairs.keys).sorted { $0.pyLess($1) }.map { byKey[$0]! }
        s.unmatchedText = best.method == .sidecar ? 0 : max(0, best.rows - best.pairs.count)
        // lengths and the text's script
        var arWords = 0, harWords = 0
        for (i, item) in s.items.enumerated() {
            if i % 200 == 0 { progress?("length", i, s.items.count) }
            if let (d, exact) = duration(item.audio) { s.seconds += d; s.estimated = s.estimated || !exact } else { s.unknownLength += 1 }
            for w in item.text.pySplit() where w.unicodeScalars.contains(where: isArabicLetter) {
                arWords += 1
                if w.unicodeScalars.contains(where: isHaraka) { harWords += 1 }
            }
            if item.text.unicodeScalars.contains(where: { ("A"..."Z").contains($0) || ("a"..."z").contains($0) }) { s.latin = true }
        }
        s.arabic = arWords > 0
        s.diacritized = arWords > 0 ? Double(harWords) / Double(arWords) : nil
        return s
    }
}

/// Python's csv.reader with the default (excel) dialect: commas, double quotes, "" for a quote inside quotes.
enum CSV {
    static func parse(_ text: String) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = ""
        var quoted = false, startOfField = true, inRow = false
        let scalars = Array(text.unicodeScalars)
        var i = 0
        while i < scalars.count {
            let c = scalars[i]
            i += 1
            if quoted {
                if c == "\"" {
                    if i < scalars.count && scalars[i] == "\"" { field.unicodeScalars.append("\""); i += 1 } else { quoted = false }
                } else { field.unicodeScalars.append(c) }
                continue
            }
            switch c {
            case ",":
                row.append(field); field = ""; startOfField = true; inRow = true
            case "\n", "\r":
                if c == "\r" && i < scalars.count && scalars[i] == "\n" { i += 1 }
                row.append(field); rows.append(row); row = []; field = ""; startOfField = true; inRow = false
            case "\"" where startOfField:
                quoted = true; startOfField = false; inRow = true
            default:
                field.unicodeScalars.append(c); startOfField = false; inRow = true
            }
        }
        if inRow || quoted { row.append(field); rows.append(row) }
        return rows
    }
}

extension StringProtocol {
    /// Python's str.strip(): whitespace at both ends.
    func pyStrip() -> String { String(self).trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Python's str.split(): runs of whitespace, none empty.
    func pySplit() -> [String] { String(self).split(whereSeparator: { (c: Character) in c.isWhitespace }).map(String.init) }
}
