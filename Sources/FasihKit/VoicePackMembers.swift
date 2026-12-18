import Foundation

/// What a Fasih voice pack may contain (Fasih 2.2's `pack_members.py`, the one list its packer, trainer and installer
/// read): a pack whose files are not all a voice's is refused before anything is unpacked.
public enum VoicePackMembers {
    /// A premium voice's own files (its folder is data/; avoid.txt: the author's excluded stretches, read by the engine).
    public static let premiumFiles = ["voice.info", "voice.params", "units.bin", "audio.opa", "mel.bin", "marks.bin",
                                      "models.bin", "phonesim.txt", "layout.txt", "phones.txt", "context.txt",
                                      "weights.txt", "eq.txt", "avoid.txt"]
    /// The files beside data/ in any pack.
    public static let topFiles: Set<String> = ["NOTICE.md", "README.md", "LICENSE", "LICENSE.txt", "fasih-voice.json"]
    /// The folders a pack keeps its voice in (a compact voice keeps RHVoice's own layout under them).
    public static let trees = ["data/", "variants/"]
    /// More files than any voice has.
    public static let maxMembers = 5000

    /// Why a member may not be unpacked, or nil when it may.
    public static func problem(with name: String) -> String? {
        if name.isEmpty || name.contains("\\") || name.hasPrefix("/") || (name.count > 1 && Array(name)[1] == ":") {
            return "not a relative path"
        }
        if ("/" + name + "/").contains("/../") || name == ".." { return "leaves the voice folder" }
        if name.hasSuffix("/") { return nil }   // a folder entry
        if topFiles.contains(name) || trees.contains(where: { name.hasPrefix($0) }) { return nil }
        return "not a voice file"
    }

    /// Throws for the first member that may not be unpacked, or when there are too many.
    public static func check(_ names: [String]) throws {
        if names.count > maxMembers { throw ZipArchive.ZipError.damaged("too many files (\(names.count))") }
        for n in names {
            if let why = problem(with: n) { throw ZipArchive.ZipError.unsafePath("\(n): \(why)") }
        }
    }

    /// Why a member of a language pack (Fasih 2.2: German, Norwegian, Turkish) may not be unpacked, or nil: a language
    /// pack holds the language as the engine reads it in data/, and NOTICE.md, nothing else.
    public static func languageProblem(with name: String) -> String? {
        if let why = problem(with: name) { return why }
        if name == "NOTICE.md" || name.hasPrefix("data/") { return nil }
        return "not a language file"
    }

    /// Throws for the first member of a language pack that may not be unpacked, or when there are too many.
    public static func checkLanguage(_ names: [String]) throws {
        if names.count > maxMembers { throw ZipArchive.ZipError.damaged("too many files (\(names.count))") }
        for n in names {
            if let why = languageProblem(with: n) { throw ZipArchive.ZipError.unsafePath("\(n): \(why)") }
        }
    }

    /// MAX_UNPACKED: more than any RHVoice voice or language unpacks to.
    public static let maxUnpacked: Int64 = 3 << 30
    /// `_CODE_EXT`: files that are code, never a voice's or a language's data.
    public static let codeExtensions = [".py", ".pyc", ".pyo", ".pyw", ".pyd", ".dll", ".exe", ".so", ".dylib", ".bat",
                                        ".cmd", ".ps1", ".vbs", ".js", ".lnk", ".manifest"]

    /// `_check_data_zip` (2.23): a voice or language of RHVoice's catalogue, which another server publishes, holds data
    /// only. A member that would land outside its folder, or that is code, is refused, and so is a zip that unpacks to
    /// more than 3 GB; nothing is unpacked then.
    public static func checkData(_ entries: [ZipArchive.Entry]) throws {
        var total: Int64 = 0
        for e in entries {
            let name = e.path.replacingOccurrences(of: "\\", with: "/")
            let parts = name.split(separator: "/", omittingEmptySubsequences: true)
            if name.hasPrefix("/") || name.contains(":") || parts.contains("..") {
                throw ZipArchive.ZipError.unsafePath("\(e.path): not a relative path")
            }
            let lower = name.lowercased()
            if !name.hasSuffix("/") && codeExtensions.contains(where: { lower.hasSuffix($0) }) {
                throw ZipArchive.ZipError.unsafePath("\(e.path): not data")
            }
            // a stored entry is written as long as its stored bytes
            total += Int64(max(e.size, e.compressedSize))
            if total > maxUnpacked { throw ZipArchive.ZipError.damaged("more than 3 GB unpacked") }
        }
    }
}
