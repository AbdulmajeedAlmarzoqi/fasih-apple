import CryptoKit
import Foundation

/// Fasih 2.1's voice files (the add-on's Install a voice from a file, and Save): a voice pack, as
/// Fasih's trainer and its voices release make them (`data/`, `variants/` for a compact voice,
/// `fasih-voice.json`), official or not, a voice saved as a ready add-on (`.nvda-addon`, the same
/// folders with a manifest), or a zip of a voice folder (its `voice.info` with its files).
///
/// The add-on's `install_voice_file` and `_package` (globalPlugins/fasihVoices.py) are followed:
/// the voice is the folder of the first `voice.info` at most two folders deep; a premium voice is
/// one with recordings and a unit table; what a voice says about itself (`fasih-voice.json`) is
/// kept with it, and written again when it is saved.
public enum VoicePackFile {
    public enum Problem: Error, Equatable, Sendable {
        /// Not a ZIP archive.
        case notAZip
        /// No `voice.info` in it.
        case noVoice
        /// A voice of a language Fasih does not have (its name as voice.info gives it).
        case unknownLanguage(String)
        /// A voice of neither kind: no unit table and recordings, no model.
        case incomplete
        /// A voice whose name can't be a folder name (empty, "." or "..", or with a path separator).
        case invalidName
    }

    /// Whether `id` is safe as a voice pack's folder name: lower-case Latin letters, digits and dashes, as Fasih's
    /// voices and its trainer name them. A pack id from a file or a catalogue is never used as a path otherwise.
    public static func isSafeID(_ id: String) -> Bool {
        guard let first = id.unicodeScalars.first, id.unicodeScalars.count <= 64 else { return false }
        func allowed(_ c: Unicode.Scalar) -> Bool { ("a"..."z").contains(c) || ("0"..."9").contains(c) }
        return allowed(first) && id.unicodeScalars.allSatisfy { allowed($0) || $0 == "-" }
    }

    /// Whether a voice's name is safe as one folder name (RHVoice's voices are read from folders named after them):
    /// not empty, not "." or "..", no path separator or control character. Arabic names are fine.
    public static func isSafeName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed == name, !name.hasPrefix("."), name.count <= 100 else { return false }
        return !name.unicodeScalars.contains { $0 == "/" || $0 == "\\" || $0 == ":" || CharacterSet.controlCharacters.contains($0) }
    }

    /// The id a voice from a file is installed under: the one it gives, if safe, else one made from its name; a name
    /// with no Latin letters or digits (سالم) gets one made from a digest of the name, the same every time, so
    /// installing the voice again replaces it. Never a bundled voice's id.
    static func packID(given: String?, name: String, bundled: Set<String>) -> String {
        var id = given.map { $0.lowercased() }.flatMap { isSafeID($0) ? $0 : nil } ?? Self.id(from: name)
        if !isSafeID(id) {
            let digest = SHA256.hash(data: Data(name.utf8)).prefix(5).map { String(format: "%02x", $0) }.joined()
            id = "voice-" + digest
        }
        if bundled.contains(id) { id += "-file" }
        return id
    }

    /// What a file holds, read without unpacking it.
    public struct Candidate: Sendable {
        public let file: URL
        /// The voice as it will be installed (its language as a code; no download address).
        public let pack: VoicePack
        /// The language as voice.info names it ("Arabic", "EnglishGB", "ArabicEnglish").
        public let languageName: String
        public let author: String?
        public let source: String?
        public let license: String?
        /// The folder of voice.info in the archive ("data/", "Name/data/", "Name/" or "").
        let base: String
        /// Where variants/, fasih-voice.json and NOTICE.md are ("" or "Name/"), for a pack's layout.
        let root: String
    }

    /// The fields of `voice.info` ("name=Aseel", "language=Arabic").
    public static func voiceInfo(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2 { out[parts[0].lowercased()] = parts[1] }
        }
        return out
    }

    /// An id from a name, as the add-on makes one: lower case, runs of other characters as "-".
    static func id(from name: String) -> String {
        var out = ""
        var dash = false
        for c in name.lowercased().unicodeScalars {
            if ("a"..."z").contains(c) || ("0"..."9").contains(c) {
                out.unicodeScalars.append(c)
                dash = false
            } else if !dash {
                out += "-"
                dash = true
            }
        }
        return out.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    /// The `voice.info` of each voice in an archive, by its entries' paths: a voice pack's own (data/voice.info), one at
    /// the top, or that of every voice folder side by side (Name/data/voice.info, Name/voice.info). At most two folders
    /// deep, as the add-on looks.
    static func voiceInfoPaths(in paths: [String]) -> [String] {
        let infos = paths.filter { ($0 == "voice.info" || $0.hasSuffix("/voice.info")) && $0.filter { $0 == "/" }.count <= 2
            && !$0.hasPrefix("__MACOSX/") }
        if let pack = infos.first(where: { $0 == "data/voice.info" || $0 == "voice.info" }) { return [pack] }
        var folders: Set<String> = []
        return infos.filter { path in
            guard let folder = path.split(separator: "/").first else { return false }
            return folders.insert(String(folder)).inserted
        }
    }

    /// Reads what voice a file holds: the one whose voice.info is at `path`, or the first (the add-on's choice).
    public static func inspect(_ url: URL, voiceInfo path: String? = nil) throws -> Candidate {
        let zip: ZipArchive
        do { zip = try ZipArchive(url: url) } catch { throw Problem.notAZip }
        let names = zip.entries.map(\.path).filter { !$0.hasSuffix("/") }
        guard let infoName = path ?? voiceInfoPaths(in: names).first,
              let infoData = try? zip.contents(ofPath: infoName) else { throw Problem.noVoice }
        let info = voiceInfo(String(decoding: infoData, as: UTF8.self))
        let base = String(infoName.dropLast("voice.info".count))
        let root = base.hasSuffix("data/") ? String(base.dropLast("data/".count)) : base
        var meta: [String: Any] = [:]
        if let d = try? zip.contents(ofPath: root + "fasih-voice.json"),
           let m = try? JSONSerialization.jsonObject(with: d) as? [String: Any] { meta = m }
        func text(_ key: String) -> String? {
            if let s = meta[key] as? String, !s.trimmingCharacters(in: .whitespaces).isEmpty { return s }
            if let n = meta[key] as? NSNumber { return n.stringValue }
            return nil
        }
        let inVoice = Set(names.filter { $0.hasPrefix(base) }.map { String($0.dropFirst(base.count)) })
        let premium = inVoice.contains("audio.opa")
            && (inVoice.contains("units.bin") || inVoice.contains("units.bin.q") || inVoice.contains("units.bin.t"))
        let compact = names.contains(root + "variants/base.data") || inVoice.contains("24000/voice.data")
        guard premium || compact else { throw Problem.incomplete }
        let languageName = info["language"] ?? "Arabic"
        // 2.2: a voice of a language Fasih reads with a language pack (German, Norwegian, Turkish) is installed with it
        guard VoiceLibrary.voiceLanguages.contains(where: { $0.caseInsensitiveCompare(languageName) == .orderedSame }),
              let code = VoiceLibrary.code(forLanguageName: languageName) else { throw Problem.unknownLanguage(languageName) }
        let given = [info["name"], text("name")].compactMap { $0?.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
        let name = given ?? url.deletingPathExtension().lastPathComponent
        guard isSafeName(name) else { throw Problem.invalidName }
        let size = zip.entries.filter { $0.path.hasPrefix(root) }.reduce(0) { $0 + $1.size }
        let bundled = Set(VoiceLibrary.shared.bundledVoices.map(\.id))
        let pack = VoicePack(id: packID(given: text("id"), name: name, bundled: bundled), name: name, name_ar: text("name_ar") ?? name,
                             gender: text("gender") ?? info["gender"] ?? "male", description: text("description") ?? "",
                             version: text("version") ?? "1.0", dataUrl: "", dataMd5: "", size: size, language: code,
                             description_ar: text("description_ar"), quality: premium ? "premium" : "compact",
                             author: text("author"), description_fr: text("description_fr"))
        return Candidate(file: url, pack: pack, languageName: languageName, author: text("author"),
                         source: text("source"), license: text("license"), base: base, root: root)
    }

    /// Unpacks the voice into `folder` in a pack's layout: its files in data/, a compact voice's
    /// model and patches in variants/ (a voice folder's 24000/voice.data becomes its base model),
    /// and what the file says about the voice (fasih-voice.json, NOTICE.md) beside them.
    public static func unpack(_ c: Candidate, into folder: URL) throws {
        let zip = try ZipArchive(url: c.file)
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for e in zip.entries where !e.isDirectory {
            let target: String
            if e.path.hasPrefix(c.root), VoicePackMembers.topFiles.contains(String(e.path.dropFirst(c.root.count))) {
                target = String(e.path.dropFirst(c.root.count))
            } else if e.path.hasPrefix(c.root + "variants/") {
                target = "variants/" + e.path.dropFirst((c.root + "variants/").count)
            } else if e.path.hasPrefix(c.base) && !e.path.dropFirst(c.base.count).hasPrefix("manifest.ini") {
                target = "data/" + e.path.dropFirst(c.base.count)
            } else {
                continue   // a manifest, other folders
            }
            guard let parts = ZipArchive.safeComponents(of: target), !parts.isEmpty else { throw ZipArchive.ZipError.unsafePath(e.path) }
            let file = parts.reduce(folder) { $0.appendingPathComponent($1) }
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try zip.write(e, to: file)
        }
        // a voice folder of a compact voice (RHVoice's layout): its model is the pack's base model
        let base = folder.appendingPathComponent("variants/base.data")
        let model = folder.appendingPathComponent("data/24000/voice.data")
        if !c.pack.isPremium && !fm.fileExists(atPath: base.path) && fm.fileExists(atPath: model.path) {
            try fm.createDirectory(at: base.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: model, to: base)
        }
    }

    public enum ExportFormat: Sendable { case pack, addOn }

    /// Bundled voices use the same pack layout on export. Bdl belongs to RHVoice.
    public static func bundledPack(_ voice: FasihVoice) -> VoicePack? {
        guard voice.bundled, voice.id != "bdl", isSafeID(voice.id), isSafeName(voice.name) else { return nil }
        return VoicePack(id: voice.id, name: voice.name, name_ar: voice.nameArabic, gender: voice.gender,
                         description: voice.description, version: voice.version ?? "1.0", dataUrl: "", dataMd5: "",
                         size: 0, language: voice.language, description_ar: voice.descriptionArabic, quality: "compact",
                         author: voice.id == "aseel" ? "PlanetBlindTech" : "Riad Assoum", description_fr: voice.descriptionFrench)
    }

    private static func safeComponent(_ value: String) -> String {
        var safe = ""
        for c in value.unicodeScalars {
            let allowed = CharacterSet.alphanumerics.contains(c) || c == "." || c == "_" || c == "-"
            if allowed { safe.unicodeScalars.append(c) }
            else if !safe.hasSuffix("-") { safe += "-" }
        }
        return String(safe.trimmingCharacters(in: CharacterSet(charactersIn: "-.")).prefix(100))
    }

    public static func fileName(for pack: VoicePack, format: ExportFormat = .pack) -> String {
        if format == .addOn {
            let version = safeComponent(pack.version)
            return "RHVoice-voice-fasih-\(safeComponent(pack.id))-\(version.isEmpty ? "1.0" : version).nvda-addon"
        }
        let display = pack.isPremium && !pack.name.lowercased().contains("premium") ? pack.name + " Premium" : pack.name
        let name = safeComponent(display)
        return "Fasih-voice-\(name.isEmpty ? safeComponent(pack.id) : name).zip"
    }

    /// Always quote text from a pack as one ConfigObj string. The original text is also kept in fasih-voice.json.
    private static func manifest(_ pack: VoicePack, author: String, language: String) -> Data {
        func quoted(_ value: String) -> String {
            let text = value.components(separatedBy: .controlCharacters.union(.newlines)).joined(separator: " ")
                .replacingOccurrences(of: "\"", with: "”")
            return "\"\(text)\""
        }
        let summary = "Fasih \(pack.name) (\(pack.isPremium ? "premium " : "")\(language) voice)"
        return Data("""
        name = RHVoice-voice-fasih-\(pack.id)
        summary = \(quoted(summary))
        description = \(quoted(pack.description.isEmpty ? summary : pack.description))
        author = \(quoted(author.isEmpty ? pack.name : author))
        version = \(quoted(pack.version.isEmpty ? "1.0" : pack.version))
        minimumNVDAVersion = 2026.1.0
        lastTestedNVDAVersion = 2099.4.0

        """.utf8)
    }

    /// Keep incomplete ZIPs out of the destination even if the user cancels mid-recording.
    public static func save(packFolder: URL, pack: VoicePack, to url: URL,
                            format: ExportFormat = .pack, bundled: Bool = false) throws {
        guard isSafeID(pack.id), isSafeName(pack.name) else { throw Problem.invalidName }
        let fm = FileManager.default
        let part = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).part")
        defer { try? fm.removeItem(at: part) }
        try Task.checkCancellation()
        let zip = try ZipWriter(url: part)
        let data = bundled ? packFolder : packFolder.appendingPathComponent("data")
        let variants = packFolder.appendingPathComponent("variants")
        let base = bundled ? data.appendingPathComponent("24000/voice.data") : variants.appendingPathComponent("base.data")
        let hasVariants = fm.fileExists(atPath: base.path)
        let infoURL = data.appendingPathComponent("voice.info")
        guard let raw = try? String(contentsOf: infoURL, encoding: .utf8) else { throw Problem.noVoice }
        let info = voiceInfo(raw)
        if bundled && !hasVariants { throw Problem.incomplete }
        var names = Set<String>()
        func add(_ file: URL, as rel: String) throws {
            try Task.checkCancellation()
            guard VoicePackMembers.problem(with: rel) == nil, !rel.contains(":"),
                  !VoicePackMembers.codeExtensions.contains(where: rel.lowercased().hasSuffix),
                  !rel.hasSuffix(".tmp"), !rel.hasSuffix(".new"), !rel.hasSuffix(".unpruned"),
                  !rel.hasSuffix(".part"), !rel.contains("/."),
                  file.resolvingSymlinksInPath().path.hasPrefix(packFolder.resolvingSymlinksInPath().path + "/"),
                  try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]).isRegularFile == true,
                  names.insert(rel).inserted else { return }
            try zip.addFile(file, as: rel, compress: file.lastPathComponent != "audio.opa")
        }
        // In the application bundle 24000/voice.data is the unchanged base model, and variants/ is beside 24000/.
        if bundled { try add(base, as: "variants/base.data") }
        for (top, dir) in [("data", data), ("variants", variants)] {
            guard fm.fileExists(atPath: dir.path) else { continue }
            for sub in try fm.subpathsOfDirectory(atPath: dir.path).sorted() {
                if bundled && top == "data" && sub.hasPrefix("variants/") { continue }
                let rel = top + "/" + sub
                if hasVariants && (rel.hasPrefix("data/24000/voice.data") || rel == "variants/quality.txt") { continue }
                if top == "data" && (sub == "units.map" || JoinNetwork.deviceFiles.contains(sub)) { continue }
                try add(dir.appendingPathComponent(sub), as: rel)
            }
        }
        guard names.contains("data/voice.info") else { throw Problem.noVoice }
        guard names.contains("variants/base.data") || names.contains("data/24000/voice.data") ||
              (names.contains("data/audio.opa") && !names.isDisjoint(with: ["data/units.bin", "data/units.bin.q", "data/units.bin.t"]))
        else { throw Problem.incomplete }
        for name in VoicePackMembers.topFiles.sorted() where name != "fasih-voice.json" {
            let file = packFolder.appendingPathComponent(name)
            if fm.fileExists(atPath: file.path) { try add(file, as: name) }
        }
        var meta: [String: Any] = [:]
        if let d = try? Data(contentsOf: packFolder.appendingPathComponent("fasih-voice.json")),
           let m = try? JSONSerialization.jsonObject(with: d) as? [String: Any] { meta = m }
        meta["id"] = pack.id
        meta["name"] = pack.name
        meta["name_ar"] = pack.name_ar
        meta["gender"] = pack.gender
        meta["quality"] = pack.isPremium ? "premium" : "compact"
        meta["version"] = pack.version
        meta["description"] = pack.description
        if let d = pack.description_ar { meta["description_ar"] = d }
        if let d = pack.description_fr { meta["description_fr"] = d }
        let language = info["language"] ?? (meta["language"] as? String) ?? "Arabic"
        meta["language"] = language
        if (meta["author"] as? String ?? "").isEmpty { meta["author"] = pack.author ?? "" }
        for key in ["source", "license"] where meta[key] == nil { meta[key] = "" }
        if format == .addOn {
            try zip.addData(manifest(pack, author: meta["author"] as? String ?? "", language: language), as: "manifest.ini")
        }
        let json = try JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try zip.addData(json, as: "fasih-voice.json")
        try zip.finish()
        try Task.checkCancellation()
        if fm.fileExists(atPath: url.path) { _ = try fm.replaceItemAt(url, withItemAt: part) }
        else { try fm.moveItem(at: part, to: url) }
    }
}
