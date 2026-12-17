import Foundation

/// Fasih 2.2's language packs: the reading rules of a language Fasih has no built-in data for (German, Norwegian,
/// Turkish), published with the voices (voices.json, `"kind": "language"`) and installed with a voice of that language,
/// a voice trained on this Mac or brought from another device included.
///
/// Each installed pack is a folder of the App Group, read by the app and the speech extension:
/// `Languages/<Name>/data/` (the language as the engine reads it: language.info, its FSTs, compound.txt...),
/// `NOTICE.md` (where its pronunciations come from), and `pack.json` (its entry in the voice list, for its version).
/// A pack is checked as a voice is (the download's SHA-256, its members, each member's CRC), and must hold the language
/// its entry names, as a data-only language; its FSTs are converted to the layout the engine maps (`FSTMap`).
///
/// The engine is given a pack only while a voice of its language is installed (`VoiceLibrary.resourcePaths`). A pack is
/// kept when the last voice of its language is deleted: it is small, it costs nothing while no voice uses it, a voice
/// of that language that comes back (the voice store, a file, iCloud) needs no download, and the Mac's trainer reads it.
public enum LanguagePacks {
    /// The languages Fasih reads with a language pack, by RHVoice's name, with their codes (Norwegian is Bokmål).
    public static let codes: [String: String] = ["German": "de", "Norwegian": "nb", "Turkish": "tr"]
    /// Their names, in a fixed order.
    public static let names = ["German", "Norwegian", "Turkish"]

    public enum Failure: LocalizedError, Equatable {
        /// The voice list's entry is not one of the languages this version reads with a pack.
        case unknownLanguage(String)
        /// The pack does not hold the language its entry names (data/language.info), as a data-only language.
        case notTheLanguage(String)

        public var errorDescription: String? {
            switch self {
            case .unknownLanguage(let n): return "\(n) is not a language Fasih reads with a language pack."
            case .notTheLanguage(let n): return "The file is not Fasih’s \(n) language."
            }
        }
    }

    /// The pack language (RHVoice's name) of a voice language given by name ("German", "norwegian") or code ("de",
    /// "nb", and Norwegian's "no" and "nn"), or nil for a language that needs no pack.
    public static func language(for nameOrCode: String) -> String? {
        let lower = nameOrCode.lowercased()
        if let n = names.first(where: { $0.lowercased() == lower }) { return n }
        let code = ["no": "nb", "nn": "nb"][lower] ?? lower
        return codes.first { $0.value == code }?.key
    }

    /// The pack language of a voice list entry (`language` "German" or an installed pack's code "de").
    public static func language(of pack: VoicePack) -> String? {
        pack.language.flatMap(language(for:))
    }

    static var folder: URL { FasihPaths.shared.languagePacks }

    static func folder(for language: String) -> URL { folder.appendingPathComponent(language, isDirectory: true) }

    /// The folder the engine and the trainer read an installed pack's language from, or nil when it is not installed.
    public static func dataFolder(for language: String) -> URL? {
        guard let name = self.language(for: language) else { return nil }
        let data = folder(for: name).appendingPathComponent("data", isDirectory: true)
        return FileManager.default.fileExists(atPath: data.appendingPathComponent("language.info").path) ? data : nil
    }

    /// The installed packs' entries (pack.json), in `names` order.
    public static var installed: [VoicePack] {
        names.compactMap { n in
            guard dataFolder(for: n) != nil,
                  let d = try? Data(contentsOf: folder(for: n).appendingPathComponent("pack.json")) else { return nil }
            return try? JSONDecoder().decode(VoicePack.self, from: d)
        }
    }

    /// The languages of the installed packs.
    public static var installedLanguages: [String] { names.filter { dataFolder(for: $0) != nil } }

    public static func isInstalled(_ language: String) -> Bool { dataFolder(for: language) != nil }

    /// The installed version of a language's pack, or nil.
    public static func installedVersion(of language: String) -> String? {
        guard let name = self.language(for: language) else { return nil }
        return installed.first { self.language(of: $0) == name }?.version
    }

    /// The fields of a language's `language.info` ("name=German", "data_only=true").
    static func languageInfo(_ data: URL) -> [String: String] {
        (try? String(contentsOf: data.appendingPathComponent("language.info"), encoding: .utf8)).map(VoicePackFile.voiceInfo) ?? [:]
    }

    /// Installs a downloaded pack (its download already checked against the list's SHA-256): its members are checked
    /// before anything is unpacked, each member against its CRC as it is unpacked, the language it holds against its
    /// entry; its FSTs are converted to the mapped layout; then it replaces the installed one in one step.
    public static func install(_ pack: VoicePack, zip: URL) throws {
        guard let name = language(of: pack) ?? language(for: pack.name) else {
            throw Failure.unknownLanguage(pack.language ?? pack.name)
        }
        let archive = try ZipArchive(url: zip)
        try VoicePackMembers.checkLanguage(archive.entries.map(\.path))
        let fm = FileManager.default
        let paths = FasihPaths.shared
        let staging = folder.appendingPathComponent(".\(name).new", isDirectory: true)
        try? fm.removeItem(at: staging)
        defer { try? fm.removeItem(at: staging) }
        try archive.extract(to: staging)
        let data = staging.appendingPathComponent("data", isDirectory: true)
        let info = languageInfo(data)
        guard info["name"] == name, info["data_only"]?.lowercased() == "true" else { throw Failure.notTheLanguage(name) }
        if let e = fm.enumerator(at: data, includingPropertiesForKeys: nil) {
            for case let f as URL in e where f.pathExtension == "fst" { try FSTMap.convertFile(at: f) }
        }
        var entry = pack
        entry.language = name
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(entry).write(to: staging.appendingPathComponent("pack.json"))
        let dest = folder(for: name)
        // in one step: the installed language stays until the new one is complete
        if fm.fileExists(atPath: dest.path) {
            _ = try fm.replaceItemAt(dest, withItemAt: staging, backupItemName: nil, options: [.usingNewMetadataOnly])
        } else {
            try fm.moveItem(at: staging, to: dest)
        }
        paths.unprotect(dest, recursive: true)
    }

    /// Deletes an installed pack.
    public static func remove(_ language: String) {
        guard let name = self.language(for: language) else { return }
        try? FileManager.default.removeItem(at: folder(for: name))
    }

    /// Removes the folders of installs that never finished (".<Name>.new").
    public static func removeUnfinishedInstalls() {
        let fm = FileManager.default
        for n in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where n.hasPrefix(".") && n.hasSuffix(".new") {
            try? fm.removeItem(at: folder.appendingPathComponent(n))
        }
    }
}
