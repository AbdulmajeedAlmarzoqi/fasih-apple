import CryptoKit
import FasihPhonon
import Foundation

/// Installs a Phonon model the app downloaded (its zip, `PhononCatalogModel`) in the store the speech extension reads,
/// as upstream's Phonon window puts a download in its folder, checked at every step:
///
/// 1. `unpack`: the zip's bundle.json must be the one pinned (its SHA-256), and the zip may hold only what it lists
///    (every path inside the bundle's folder, each file of the size listed, at most `maxUnpacked` in all); it is
///    unpacked into a hidden folder of the store (each entry's CRC checked), and every file's SHA-256 checked against
///    bundle.json.
/// 2. `compile`: its Core ML packages compiled for the device there (a load on the CPU writes each `.mlmodelc`), then
///    the packages removed (about 129 MB instead of 240 MB): the folder the extension may see is never half compiled.
/// 3. `putInPlace`: moved into place in one step (an earlier export of the model is replaced only then), its voices'
///    details saved and the model's calibrations removed (a model that changed is measured again).
/// 4. `prepare`: loaded once on the Neural Engine where it now lives, which compiles it for the Neural Engine (seconds
///    on a Mac, once per folder) before its first sentence in the app.
public enum PhononInstaller {
    public enum Failure: Error, Equatable, CustomStringConvertible {
        /// The zip has no bundle.json, or not the one pinned.
        case notTheBundle
        /// A file the bundle does not list, or a path outside its folder.
        case unexpectedFile(String)
        /// A listed file that is missing, or not the size or the SHA-256 listed.
        case damaged(String)
        /// More files, or more bytes, than any Phonon model has.
        case tooLarge

        public var description: String {
            switch self {
            case .notTheBundle: return "the zip's bundle.json is not the one pinned"
            case let .unexpectedFile(p): return "a file the bundle does not list: \(p)"
            case let .damaged(p): return "\(p) is not the file the bundle lists"
            case .tooLarge: return "more than a Phonon model holds"
            }
        }
    }

    /// The most a zip may unpack to, and the most entries it may have (a model unpacks to 127 to 153 MB, in up to 140
    /// entries): a check before anything is written, on top of the pinned list of files.
    public static let maxUnpacked: Int64 = 1 << 30
    public static let maxEntries = 2_000

    /// What a write of the store's small files goes through (the App Group's unprotected write in the app).
    public typealias Writer = (Data, URL) -> Void
    public static let unprotectedWrite: Writer = { data, url in FasihPaths.shared.writeUnprotected(data, to: url) }

    // MARK: - 1. unpack

    /// Checks `zip` against `model` and unpacks it into a new hidden folder of the store, which it returns: every file
    /// bundle.json lists, each checked, and nothing else. The caller removes the folder if it goes no further.
    public static func unpack(_ model: PhononCatalogModel, zip: URL, into store: PhononStore,
                              isCancelled: () -> Bool = { false }) throws -> URL {
        let archive = try ZipArchive(url: zip)
        guard archive.entries.count <= maxEntries else { throw Failure.tooLarge }
        // bundle.json: at the zip's root, or in one folder (the bundle's own, as the release's zips have it)
        let manifests = archive.entries.compactMap { e -> (ZipArchive.Entry, [String])? in
            guard !e.isDirectory, let parts = ZipArchive.safeComponents(of: e.path), parts.last == "bundle.json",
                  parts.count <= 2 else { return nil }
            return (e, parts)
        }.sorted { $0.1.count < $1.1.count }
        guard let (manifestEntry, manifestParts) = manifests.first,
              let manifestData = try archive.contents(ofPath: manifestEntry.path),
              sha256(manifestData) == model.bundleSHA256.lowercased(),
              let manifest = try? JSONDecoder().decode(PhononBundle.Manifest.self, from: manifestData),
              manifest.languages ?? [] == model.languages,
              Set((manifest.voices ?? []).filter { !["default", "default-voice"].contains($0.lowercased()) }) == Set(model.voices)
        else { throw Failure.notTheBundle }
        let root = Array(manifestParts.dropLast())

        // what bundle.json lists, and the folders those files are in
        var listed: [String: PhononBundle.Manifest.File] = [:]
        var total: Int64 = Int64(manifestData.count)
        for f in manifest.files {
            guard let parts = ZipArchive.safeComponents(of: f.path), !parts.isEmpty, f.size >= 0,
                  parts != ["bundle.json"] else { throw Failure.unexpectedFile(f.path) }
            listed[parts.joined(separator: "/")] = f
            total += Int64(f.size)
        }
        guard total <= maxUnpacked else { throw Failure.tooLarge }
        var folders: Set<String> = [""]
        for path in listed.keys {
            var parts = path.split(separator: "/").map(String.init)
            while parts.count > 1 {
                parts.removeLast()
                folders.insert(parts.joined(separator: "/"))
            }
        }

        // every entry: inside the bundle's folder, and one of its files (of the size listed) or folders
        var files: [(ZipArchive.Entry, String)] = []
        for e in archive.entries {
            guard let parts = ZipArchive.safeComponents(of: e.path), parts.starts(with: root) else {
                throw Failure.unexpectedFile(e.path)
            }
            let path = parts.dropFirst(root.count).joined(separator: "/")
            if e.isDirectory {
                guard folders.contains(path) else { throw Failure.unexpectedFile(e.path) }
                continue
            }
            if path == "bundle.json" { continue }
            guard let f = listed[path] else { throw Failure.unexpectedFile(e.path) }
            guard e.size == f.size else { throw Failure.damaged(path) }
            files.append((e, path))
        }
        let present = Set(files.map(\.1))
        if let missing = listed.keys.sorted().first(where: { !present.contains($0) }) { throw Failure.damaged(missing) }
        guard present.count == files.count else { throw Failure.unexpectedFile("a file listed twice") }

        // unpacked beside the installed models (the same volume: put in place in one step), then each file checked
        let fm = FileManager.default
        try fm.createDirectory(at: store.folder, withIntermediateDirectories: true)
        let staging = store.folder.appendingPathComponent(".\(model.key)-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        do {
            for (e, path) in files {
                if isCancelled() { throw CancellationError() }
                let target = path.split(separator: "/").reduce(staging) { $0.appendingPathComponent(String($1)) }
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try autoreleasepool { try archive.extract(e, to: target) }
                guard try sha256(ofFile: target) == listed[path]!.sha256.lowercased() else { throw Failure.damaged(path) }
            }
            try manifestData.write(to: staging.appendingPathComponent("bundle.json"))
            guard PhononBundle.isComplete(staging) else { throw Failure.damaged("bundle.json") }
        } catch {
            try? fm.removeItem(at: staging)
            throw error
        }
        return staging
    }

    // MARK: - 2. compile

    /// Compiles an unpacked bundle's Core ML packages for this device (a load on the CPU, which writes each `.mlmodelc`
    /// beside its package), then removes the packages. Throws `PhononError.unsupported` on an Intel Mac.
    public static func compile(_ folder: URL, language: String) throws {
        _ = try PhononModel(folder: folder, language: language, computeUnit: .cpu, compile: true)
        try removePackages(in: folder)
    }

    /// Removes a compiled bundle's `.mlpackage` folders (the `.mlmodelc` beside each is what loads).
    public static func removePackages(in folder: URL) throws {
        let fm = FileManager.default
        for name in try fm.contentsOfDirectory(atPath: folder.path) where name.hasSuffix(".mlpackage") {
            let compiled = String(name.dropLast(".mlpackage".count)) + ".mlmodelc"
            guard fm.fileExists(atPath: folder.appendingPathComponent(compiled).path) else {
                throw PhononError.needsCompiling(name)
            }
            try fm.removeItem(at: folder.appendingPathComponent(name))
        }
        guard PhononBundle.isCompiled(folder), PhononBundle.isComplete(folder) else {
            throw PhononError.needsCompiling(folder.lastPathComponent)
        }
    }

    // MARK: - 3. in place

    /// Puts an unpacked and compiled bundle in place as `model`'s, replacing the one installed in one step, then saves
    /// its voices' details (Gradium's catalogue) and removes its voices' calibrations.
    public static func putInPlace(_ staging: URL, model: PhononCatalogModel, store: PhononStore,
                                  write: Writer = unprotectedWrite) throws {
        let fm = FileManager.default
        let dest = store.directory(ofModel: model.key)
        if fm.fileExists(atPath: dest.path) {
            _ = try fm.replaceItemAt(dest, withItemAt: staging, backupItemName: nil, options: [.usingNewMetadataOnly])
        } else {
            try fm.moveItem(at: staging, to: dest)
        }
        FasihPaths.shared.unprotect(dest, recursive: true)
        store.saveDetails(model.voiceDetails, write: write)
        store.calibrations.removeAll(where: { PhononVoiceInfo.parse($0)?.model == model.key }, write: write)
    }

    /// The whole install of a downloaded zip: unpacked and checked, compiled, put in place. `compiling` hears when the
    /// compiling starts. `addingVoices`: given the finished folder just before it is put in place, to put back in it the
    /// voices the user added to the model (FasihPhononImport's `PhononVoiceAdder.putBack`), so an update never takes them
    /// away. `compile` stands in for Core ML in tests.
    public static func install(_ model: PhononCatalogModel, zip: URL, into store: PhononStore,
                               write: Writer = unprotectedWrite, isCancelled: () -> Bool = { false },
                               compiling: () -> Void = {}, addingVoices: (URL) -> Void = { _ in },
                               compile: (URL, String) throws -> Void = { try PhononInstaller.compile($0, language: $1) }) throws {
        let staging = try unpack(model, zip: zip, into: store, isCancelled: isCancelled)
        defer { try? FileManager.default.removeItem(at: staging) }
        if isCancelled() { throw CancellationError() }
        compiling()
        try compile(staging, model.languages.first ?? "none")
        if isCancelled() { throw CancellationError() }
        addingVoices(staging)
        try putInPlace(staging, model: model, store: store, write: write)
    }

    // MARK: - 4. the Neural Engine

    /// Loads an installed model once on the Neural Engine (the app's), which compiles it for the Neural Engine where it
    /// now lives: its first sentence in the app then starts at once.
    public static func prepare(_ key: String, store: PhononStore) throws {
        let folder = store.directory(ofModel: key)
        let language = PhononBundle.manifest(at: folder)?.languages?.first ?? "none"
        _ = try PhononModel(folder: folder, language: language, computeUnit: .neuralEngine)
    }

    // MARK: - what is installed

    /// The SHA-256 of an installed model's bundle.json (nil when it is not installed).
    public static func installedBundleSHA256(_ key: String, store: PhononStore) -> String? {
        (try? Data(contentsOf: store.directory(ofModel: key).appendingPathComponent("bundle.json"))).map(sha256)
    }

    /// Whether the installed model is another export than `model` (an earlier one): an update is offered.
    public static func needsUpdate(_ model: PhononCatalogModel, store: PhononStore) -> Bool {
        guard let installed = installedBundleSHA256(model.key, store: store) else { return false }
        return installed != model.bundleSHA256.lowercased()
    }

    /// Removes an installed model: its folder, the voices the user added to it (the app's question says so: nothing of a
    /// voice of theirs stays where they can no longer see it), and its voices' calibrations. The voices' details stay (a
    /// name says the same of a voice whichever model has it). The caller closes the model first (`PhononHost.close()`).
    public static func remove(_ key: String, store: PhononStore, write: Writer = unprotectedWrite) throws {
        let fm = FileManager.default
        let dir = store.directory(ofModel: key)
        if fm.fileExists(atPath: dir.path) { try fm.removeItem(at: dir) }
        let all = store.addedVoices()
        if all.contains(where: { $0.model == key }) { try store.saveAddedVoices(all.filter { $0.model != key }, write: write) }
        let originals = store.addedFolder.appendingPathComponent(key, isDirectory: true)
        if fm.fileExists(atPath: originals.path) { try fm.removeItem(at: originals) }
        store.calibrations.removeAll(where: { PhononVoiceInfo.parse($0)?.model == key }, write: write)
    }

    /// Removes the folders of installs that never finished (".<key>-<uuid>"), left by an install the app was quit
    /// during. Nothing installs while the app starts.
    public static func removeUnfinished(in store: PhononStore) {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: store.folder.path)) ?? [] where name.hasPrefix(".") && name.contains("-") {
            try? fm.removeItem(at: store.folder.appendingPathComponent(name))
        }
    }

    // MARK: - hashes

    static func sha256(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    static func sha256(ofFile url: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        var sha = SHA256()
        while let chunk = try h.read(upToCount: 4 << 20), !chunk.isEmpty { sha.update(data: chunk) }
        return sha.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
