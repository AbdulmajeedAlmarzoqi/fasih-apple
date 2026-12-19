import FasihKit
import FasihPhonon
import Foundation

/// Adds the user's voice files to the installed Phonon models (the app only), and keeps them there: the file as given
/// stays in the store's `.added` folder, the voice made from it for the model goes into the model's `voices/`
/// (PhononAddedVoices.swift). An update puts another folder in the model's place, so the voices are put back in it, made
/// again for that export, before it is (`putBack`), and once more afterwards for one added meanwhile (`reconcile`).
public enum PhononVoiceAdder {
    public enum Failure: Error, Equatable {
        /// The model is not installed and compiled.
        case notInstalled
        /// The model installed is an earlier export than the app's projection belongs to: it is updated first.
        case needsUpdate
        /// One of the model's own voices has the name.
        case nameTaken
        /// The language is not one the model reads.
        case language
    }

    /// What a name is in a model.
    public enum NameUse: Equatable, Sendable {
        case free
        /// One of the model's own voices has it, in English or Arabic: it cannot be given.
        case taken
        /// A voice the user added has it: adding replaces that one.
        case added(PhononAddedVoice)
    }

    /// A model's projection, by its key: the app's (`PhononProjection.of`), or a test's.
    public typealias Projections = (String) -> PhononProjection?

    private static let lock = NSLock()

    // MARK: - names

    public static func use(of name: String, in model: PhononInstalledModel) -> NameUse {
        if let a = model.added.first(where: { PhononVoiceName.same($0.name, name) }) { return .added(a) }
        let plain = plainArabic(name)
        let taken = model.voices.contains { v in
            PhononVoiceName.same(v, name) || PhononStore.knownVoices[v].map { plainArabic($0.arabic) == plain } ?? false
        }
        return taken ? .taken : .free
    }

    /// Without the harakat: عمار is عمّار. (Foundation's folding of diacritics keeps them.)
    private static func plainArabic(_ s: String) -> String {
        String(String.UnicodeScalarView(s.decomposedStringWithCanonicalMapping.unicodeScalars.filter {
            $0.properties.generalCategory != .nonspacingMark
        }))
    }

    /// The name itself, or with the first number that makes it free: "Bilal 2".
    public static func freeName(_ name: String, in model: PhononInstalledModel) -> String {
        guard use(of: name, in: model) != .free else { return name }
        let base = String(name.prefix(PhononVoiceName.maxLength - 4))
        return (2...).lazy.map { PhononVoiceName.clean("\(base) \($0)") }.first { use(of: $0, in: model) == .free }!
    }

    // MARK: - adding and deleting

    /// Whether a model is the export the app's projection belongs to.
    public static func isCurrent(_ key: String, store: PhononStore,
                                 projections: Projections = PhononProjection.of) -> Bool {
        guard let p = projections(key) else { return false }
        return PhononInstaller.installedBundleSHA256(key, store: store) == p.bundleSHA256
    }

    /// Adds a voice to an installed model under `name` (cleaned), replacing the one the user had added under it. Its
    /// calibration goes: it is another voice to measure. An open copy of the model is closed at its next use
    /// (`PhononStore.installStamp`).
    @discardableResult
    public static func add(_ file: PhononVoiceFile, name: String, language: String, toModel key: String, store: PhononStore,
                           projections: Projections = PhononProjection.of, date: Date = Date(),
                           write: PhononInstaller.Writer = PhononInstaller.unprotectedWrite) throws -> PhononAddedVoice {
        let name = PhononVoiceName.clean(name)
        guard let p = projections(key),
              let model = store.installedModels().first(where: { $0.key == key && $0.isCompiled }) else { throw Failure.notInstalled }
        guard isCurrent(key, store: store, projections: projections) else { throw Failure.needsUpdate }
        guard model.languages.contains(language) else { throw Failure.language }
        let voice = try file.converted(for: p)
        lock.lock()
        defer { lock.unlock() }
        let replaced: PhononAddedVoice?
        switch use(of: name, in: model) {
        case .taken: throw Failure.nameTaken
        case .added(let old): replaced = old
        case .free: replaced = nil
        }
        let added = PhononAddedVoice(model: key, name: name, language: language, added: date)
        // both files are written before anything is replaced: with no room for them, the voice there stays as it was
        let voicePart = try part(voice, in: store), filePart = try part(file.data, in: store)
        defer { for p in [voicePart, filePart] { try? FileManager.default.removeItem(at: p) } }
        // the one replaced may be spelled otherwise ("sami"): its files go first, as they may be the same to the file system
        if let replaced, replaced.name != name { removeFiles(of: replaced, store: store) }
        try move(filePart, to: store.originalFile(of: added))
        try move(voicePart, to: store.voiceFile(model: key, name: name))
        try store.saveAddedVoices(store.addedVoices().filter { $0.id != replaced?.id && $0.id != added.id } + [added], write: write)
        // the writer does not say when it could not write: a voice that is not in the list was not added
        guard store.addedVoices().contains(added) else {
            if replaced?.name != name { removeFiles(of: added, store: store) }
            throw CocoaError(.fileWriteUnknown)
        }
        store.calibrations.removeAll(where: { $0 == added.id || $0 == replaced?.id }, write: write)
        return added
    }

    /// Deletes a voice the user added: from the list first, then its files and its calibration. Nothing for another voice.
    public static func remove(_ id: String, store: PhononStore, write: PhononInstaller.Writer = PhononInstaller.unprotectedWrite) throws {
        lock.lock()
        defer { lock.unlock() }
        let all = store.addedVoices()
        guard let voice = all.first(where: { $0.id == id }) else { return }
        try store.saveAddedVoices(all.filter { $0.id != id }, write: write)
        removeFiles(of: voice, store: store)
        store.calibrations.removeAll(where: { $0 == id }, write: write)
    }

    private static func removeFiles(of voice: PhononAddedVoice, store: PhononStore) {
        try? FileManager.default.removeItem(at: store.voiceFile(model: voice.model, name: voice.name))
        try? FileManager.default.removeItem(at: store.originalFile(of: voice))
    }

    /// Writes a voice into a model's folder in one step: written beside the models, then moved over (the core lists every
    /// file of `voices/`, and must never see half of one).
    private static func put(_ voice: Data, as name: String, in folder: URL, store: PhononStore) throws {
        let p = try part(voice, in: store)
        defer { try? FileManager.default.removeItem(at: p) }
        try move(p, to: PhononStore.voiceFile(in: folder, name: name))
    }

    /// A file on its way, hidden in the store (one left behind goes with the unfinished installs at the next launch).
    private static func part(_ data: Data, in store: PhononStore) throws -> URL {
        let url = store.folder.appendingPathComponent(".voice-\(UUID().uuidString)")
        do { try data.write(to: url) } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        FasihPaths.shared.unprotect(url)
        return url
    }

    private static func move(_ part: URL, to dest: URL) throws {
        try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard rename(part.path, dest.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    // MARK: - through updates

    /// Puts the voices the user added to a model in a new copy of it, made again from their files: into `folder` before it
    /// takes the model's place (`PhononInstaller.install(addingVoices:)`). One that cannot be made is left out of the
    /// model, its file kept, and said in the log.
    public static func putBack(in folder: URL, model key: String, store: PhononStore,
                               projections: Projections = PhononProjection.of) {
        guard let p = projections(key), let manifest = PhononBundle.manifest(at: folder) else { return }
        for v in store.addedVoices(ofModel: key) where !(manifest.voices ?? []).contains(where: { PhononVoiceName.same($0, v.name) }) {
            do {
                try put(try PhononVoiceFile(contentsOf: store.originalFile(of: v)).converted(for: p), as: v.name, in: folder, store: store)
            } catch {
                Diagnostics.error(.voices, "phonon \(key): a voice added by the user could not be put back: \(Diagnostics.describe(error))")
            }
        }
    }

    /// Brings the installed models and the user's voices together, after an install and as the app starts: a voice whose
    /// model came without it (added while the model was updating, or an install ended early) is made again; a voice whose
    /// name a newer export now gives one of its own gets another name; a voice file that is neither the model's nor the
    /// user's (deleted while the model was updating) is removed. Returns whether anything changed.
    @discardableResult
    public static func reconcile(_ store: PhononStore, projections: Projections = PhononProjection.of,
                                 write: PhononInstaller.Writer = PhononInstaller.unprotectedWrite) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let fm = FileManager.default
        var changed = false
        var list = store.addedVoices()
        for model in store.installedModels() {
            guard let manifest = PhononBundle.manifest(at: model.folder), let p = projections(model.key),
                  isCurrent(model.key, store: store, projections: projections) else { continue }
            for (i, v) in list.enumerated() where v.model == model.key && !model.added.contains(v) {
                let name = freeName(v.name, in: model)
                let renamed = PhononAddedVoice(model: v.model, name: name, language: v.language, added: v.added)
                do {
                    let file = try PhononVoiceFile(contentsOf: store.originalFile(of: v))
                    if name != v.name { try fm.moveItem(at: store.originalFile(of: v), to: store.originalFile(of: renamed)) }
                    try put(try file.converted(for: p), as: name, in: model.folder, store: store)
                    list[i] = renamed
                    changed = true
                } catch {
                    Diagnostics.error(.voices, "phonon \(model.key): a voice added by the user could not be put back: "
                        + Diagnostics.describe(error))
                }
            }
            let listed = manifest.files.map(\.path).filter { $0.hasPrefix("voices/") }.map { String($0.dropFirst("voices/".count)) }
            let known = listed + list.filter { $0.model == model.key }.map { $0.name + ".safetensors" }
            let voices = model.folder.appendingPathComponent("voices")
            for name in (try? fm.contentsOfDirectory(atPath: voices.path)) ?? []
            where name.hasSuffix(".safetensors") && !known.contains(where: { PhononVoiceName.same($0, name) }) {
                try? fm.removeItem(at: voices.appendingPathComponent(name))
                changed = true
            }
        }
        if changed { try? store.saveAddedVoices(list, write: write) }
        return changed
    }
}
