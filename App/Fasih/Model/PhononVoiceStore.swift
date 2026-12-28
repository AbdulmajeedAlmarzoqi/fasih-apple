import AVFAudio
import FasihKit
import FasihPhonon
import FasihPhononImport
import Foundation
import Observation
import SwiftUI

/// Fasih 2.23's Phonon voices in the app (upstream's Phonon voices window): Gradium's models of the pinned catalogue
/// (`PhononCatalog`), each downloaded from this project's `phonon-voices` release and checked against its SHA-256,
/// installed in the App Group (`PhononInstaller`), where the speech extension reads them, prepared for this device
/// (Core ML, the Neural Engine), and their voices measured in the background (matched to Fasih's own voices) so the
/// first sentence of each is already matched. An installed model that is another export than the catalogue's is
/// offered as an update.
///
/// They are optional, not part of Fasih, and can be downloaded again at any time: not kept in iCloud, nor backed up. The
/// voices the user adds to them from files (upstream 3.0's "Add voice file", `PhononVoiceAdder`) stay on this device.
/// On an Intel Mac there is nothing to offer (Gradium's core is built for Apple silicon only).
@MainActor @Observable
final class PhononVoiceStore {
    @ObservationIgnored let host = PhononHost.shared
    var store: PhononStore { host.store }

    /// Whether this device runs Phonon voices (Apple silicon).
    let isSupported = PhononModel.isSupported
    /// The models installed (complete, compiled or not), by key.
    private(set) var installed: [String: PhononInstalledModel] = [:]
    /// Installed models that are another export than the catalogue's: an update is offered.
    private(set) var updates: Set<String> = []
    /// The Phonon voices that speak, the Arabic ones first.
    private(set) var voices: [PhononVoiceInfo] = []
    private(set) var phases: [String: VoiceStore.Phase] = [:]
    /// Incremented whenever models are installed or deleted (the engines and the system voices follow).
    private(set) var revision = 0
    /// Voices being measured in the background, after an install or "Measure Voices Again".
    private(set) var isMeasuring = false
    /// A model the user asked to delete, waiting for the confirmation.
    var pendingDelete: PhononCatalogModel?
    @ObservationIgnored private var downloads: [String: Downloader] = [:]
    @ObservationIgnored private var measuring: Task<Void, Never>?

    /// Where the models are downloaded from: the release, or in a development build a folder with the same zips
    /// (`-FasihPhononVoicesURL file:///…/export/` or an http(s) address), to test installs without publishing.
    static var releaseURL: URL {
        #if DEBUG
        if let s = UserDefaults.standard.string(forKey: "FasihPhononVoicesURL"), let url = URL(string: s) { return url }
        #endif
        return PhononCatalog.releaseURL
    }

    init() {
        guard isSupported else { return }
        PhononInstaller.removeUnfinished(in: host.store)
        refresh()
        // an install the app was quit during may have left a model without the user's voices
        if !store.addedVoices().isEmpty { Task { await reconcile() } }
        // voices left unmeasured (the app was quit while it measured them) are measured once the app has settled
        let calibrations = store.calibrations
        if voices.contains(where: { calibrations.calibration(of: $0.id) == nil }) {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(10))
                self?.measure()
            }
        }
    }

    /// Reads what is installed again.
    func refresh() {
        guard isSupported else { return }
        host.refresh()
        let models = store.installedModels()
        installed = Dictionary(models.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        updates = Set(PhononCatalog.models.filter { installed[$0.key] != nil && PhononInstaller.needsUpdate($0, store: store) }
            .map(\.key))
        voices = host.voices
    }

    var arabicVoices: [PhononVoiceInfo] { voices.filter(\.isArabic) }
    var otherVoices: [PhononVoiceInfo] { voices.filter { !$0.isArabic } }
    var hasInstalledModels: Bool { !installed.isEmpty }

    func isInstalled(_ model: PhononCatalogModel) -> Bool { installed[model.key] != nil }
    func hasUpdate(_ model: PhononCatalogModel) -> Bool { updates.contains(model.key) }
    func phase(_ model: PhononCatalogModel) -> VoiceStore.Phase { phases[model.key] ?? .idle }

    func isBusy(_ model: PhononCatalogModel) -> Bool {
        switch phases[model.key] {
        case .queued, .downloading, .installing, .preparing: true
        default: false
        }
    }

    /// The installed voices of a model.
    func voices(of model: PhononCatalogModel) -> [PhononVoiceInfo] { voices.filter { $0.model == model.key } }

    // MARK: - downloading

    /// Downloads a model (or its newer export, replacing the one installed once it is ready), installs and prepares it.
    func download(_ model: PhononCatalogModel) {
        guard isSupported, !isBusy(model) else { return }
        guard Self.hasRoom(for: model) else {
            let message = String(localized: "There isn’t enough storage for \(model.languagesTitle). It needs about \(Format.bytes(Self.needed(for: model))).")
            phases[model.key] = .failed(message)
            announce(message)
            return
        }
        let key = model.key
        let progress = DownloadProgress(Downloader.Progress(total: model.size))
        phases[key] = .downloading(progress)
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-phonon-\(key)-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        // pinned: its address, size and SHA-256, checked by the download; then every file by the install
        let item = Downloader.Item(key: "bundle", url: model.url(in: Self.releaseURL), md5Base64: nil,
                                   expectedSize: Int(model.size), sha256Hex: model.sha256)
        let d = Downloader(items: [item], folder: work) { p in
            Task { @MainActor in progress.value = p }
        }
        downloads[key] = d
        let store = store, host = host
        let updating = isInstalled(model)
        Task {
            defer { try? FileManager.default.removeItem(at: work) }
            do {
                let got = try await d.run()
                guard downloads[key] === d else { return }
                phases[key] = .installing
                guard let zip = got["bundle"] else { throw Downloader.DownloadError.damaged }
                // checked, unpacked, compiled for this device and put in place, off the main thread; an update replaces
                // the model in one step, its open copy closed first
                if updating { host.close() }
                let preparing: @Sendable () -> Void = {
                    Task { @MainActor in
                        if self.downloads[key] === d { self.phases[key] = .preparing }
                    }
                }
                try await Task.detached(priority: .userInitiated) {
                    // the voices the user added are in the new copy before it takes the old one's place
                    try PhononInstaller.install(model, zip: zip, into: store, compiling: preparing, addingVoices: {
                        PhononVoiceAdder.putBack(in: $0, model: key, store: store)
                    })
                }.value
                // one added or deleted while the model was updating
                await Task.detached(priority: .userInitiated) { _ = PhononVoiceAdder.reconcile(store) }.value
                phases[key] = .preparing
                // compiled for the Neural Engine where it now lives (seconds on a Mac, the first time only)
                let started = Date()
                do {
                    try await Task.detached(priority: .userInitiated) { try PhononInstaller.prepare(key, store: store) }.value
                    Diagnostics.log(.downloads, "phonon \(key): prepared for the Neural Engine in "
                        + "\(Int(Date().timeIntervalSince(started) * 1000)) ms")
                } catch {
                    // it still speaks: the app's model opens there again when a voice speaks
                    Diagnostics.error(.downloads, "phonon \(key): not prepared for the Neural Engine: \(Diagnostics.describe(error))")
                }
                downloads[key] = nil
                phases[key] = nil
                changed()
                Diagnostics.log(.downloads, "phonon \(key) \(model.built): installed, \(model.size / 1_000_000) MB")
                announce(String(localized: "Phonon voices are ready: \(model.languagesTitle)."))
                measure()
            } catch {
                guard downloads[key] === d else { return }
                downloads[key] = nil
                if case Downloader.DownloadError.cancelled = error {
                    phases[key] = nil
                    Diagnostics.log(.downloads, "phonon \(key): cancelled")
                } else {
                    Diagnostics.log(.downloads, "phonon \(key): failed, \(Diagnostics.failureCategory(error)) "
                        + "(\(Diagnostics.describe(error)))")
                    let reason = Self.reason(error)
                    phases[key] = .failed(reason)
                    announce(String(localized: "Phonon voices couldn’t be downloaded: \(model.languagesTitle). \(reason)"))
                }
                refresh()
            }
        }
    }

    func cancel(_ model: PhononCatalogModel) {
        guard case .downloading = phases[model.key] else { return }
        downloads[model.key]?.cancel()
        downloads[model.key] = nil
        phases[model.key] = nil
        announce(String(localized: "Download canceled."))
    }

    /// Why a download or an install failed: a file that is not the one pinned is a damaged download; anything else as
    /// for the other voices.
    nonisolated static func reason(_ error: Error) -> String {
        if error is PhononInstaller.Failure || error is PhononError {
            return String(localized: "The file is damaged. Try downloading it again.")
        }
        return VoiceStore.reason(error)
    }

    /// What a download needs on the device at most: the zip, its files unpacked, and their compiled copies.
    nonisolated static func needed(for model: PhononCatalogModel) -> Int64 {
        model.size + model.unpackedSize + model.installedSize
    }

    nonisolated static func hasRoom(for model: PhononCatalogModel) -> Bool {
        let folder = FasihPaths.shared.phononVoices
        guard let free = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
                .volumeAvailableCapacityForImportantUsage else { return true }
        return free > needed(for: model) + 100_000_000
    }

    // MARK: - deleting

    /// Deletes a model, and the voices the user added to it (the question said so). The app's voice and secondary voice, if
    /// they were among its voices, go back to Fasih's (the speech extension's open model keeps its files until it closes).
    func remove(_ model: PhononCatalogModel, settings: inout FasihSettings) {
        measuring?.cancel()
        host.close()
        do {
            try PhononInstaller.remove(model.key, store: store)
        } catch {
            Diagnostics.error(.voices, "phonon \(model.key) could not be deleted: \(Diagnostics.describe(error))")
        }
        changed()
        if PhononVoiceInfo.parse(settings.voice)?.model == model.key { settings.voice = "Aseel" }
        if let sv = settings.secondaryVoice, PhononVoiceInfo.parse(sv)?.model == model.key { settings.secondaryVoice = nil }
        Diagnostics.log(.voices, "phonon \(model.key): deleted")
        announce(String(localized: "Phonon voices deleted: \(model.languagesTitle)."))
        // the other models' voices not measured yet are measured on
        measure()
    }

    // MARK: - the user's own voices

    /// The models a voice file can be added to, or why there is none.
    enum VoiceFileTarget: Equatable {
        case models([PhononInstalledModel])
        /// No Phonon voices on this device, or on an Intel Mac, none possible.
        case none, unsupported
        /// Only earlier exports, which the app updates before it adds to them.
        case outdated
        /// None of the installed models can speak with this voice.
        case otherModel
    }

    /// Where `file` can go (nil: any file, before one is chosen). A file of Gradium's works with every Phonon model, so
    /// the models are those installed; one already made for a single model fits that one.
    func targets(for file: PhononVoiceFile? = nil) -> VoiceFileTarget {
        guard isSupported else { return .unsupported }
        let ready = store.installedModels().filter(\.isCompiled)
        guard !ready.isEmpty else { return .none }
        let fitting = ready.filter { m in PhononProjection.of(m.key).map { file?.fits($0) ?? true } ?? false }
        guard !fitting.isEmpty else { return .otherModel }
        let current = fitting.filter { PhononVoiceAdder.isCurrent($0.key, store: store) }
        return current.isEmpty ? .outdated : .models(current)
    }

    /// Where a voice goes: the installed models that can speak with it, or the one to download or update first.
    enum VoicePlace: Equatable {
        case models([PhononInstalledModel])
        case after(PhononCatalogModel)
    }

    enum PlaceProblem: Error { case unsupported, otherModel }

    /// Where `file` goes. With no model on this device that can speak with it, the Arabic one is to be downloaded (Fasih's
    /// own language; the file works with any), or the one it was made for; with only an earlier export, its update.
    func place(for file: PhononVoiceFile) -> Result<VoicePlace, PlaceProblem> {
        switch targets(for: file) {
        case .models(let models): return .success(.models(models))
        case .unsupported: return .failure(.unsupported)
        case .outdated, .none, .otherModel:
            let fitting = PhononCatalog.models.filter { m in PhononProjection.of(m.key).map(file.fits) ?? false }
            guard let model = fitting.first(where: { isInstalled($0) }) ?? fitting.first(where: \.isArabic) ?? fitting.first else {
                return .failure(.otherModel)
            }
            return .success(.after(model))
        }
    }

    /// Downloads a model, or its update, and waits until its voices can be added to; returns why it could not, if not.
    func downloadAndWait(_ model: PhononCatalogModel) async -> String? {
        let startsHere = !isBusy(model)
        if startsHere { download(model) }
        let started = downloads[model.key]
        while isBusy(model) {
            do { try await Task.sleep(for: .milliseconds(200)) } catch {
                if startsHere && downloads[model.key] === started { cancel(model) }
                return nil
            }
        }
        if case .failed(let reason) = phase(model) { return reason }
        return nil
    }

    /// Adds the user's voice to a model, replacing the one of the same name they had added, and measures it in the
    /// background. An open copy of the model is closed and read again, here and in the speech extension.
    @discardableResult
    func add(_ file: PhononVoiceFile, name: String, language: String, toModel key: String) async throws -> PhononAddedVoice {
        measuring?.cancel()
        let store = store
        let voice = try await Task.detached(priority: .userInitiated) {
            try PhononVoiceAdder.add(file, name: name, language: language, toModel: key, store: store)
        }.value
        changed()
        Diagnostics.log(.voices, "phonon \(key): a voice of the user's added (\(language), \(file.frames) frames)")
        announce(String(localized: "“\(voice.name)” was added."))
        measure()
        return voice
    }

    /// Deletes a voice the user added. The app's voice and secondary voice, if it was one of them, go back to Fasih's.
    func remove(_ voice: PhononVoiceInfo, settings: inout FasihSettings, announcing: Bool = true) {
        guard voice.isAdded else { return }
        measuring?.cancel()
        do {
            try PhononVoiceAdder.remove(voice.id, store: store)
        } catch {
            Diagnostics.error(.voices, "phonon \(voice.model): a voice of the user's could not be deleted: \(Diagnostics.describe(error))")
        }
        changed()
        if settings.voice == voice.id { settings.voice = "Aseel" }
        if settings.secondaryVoice == voice.id { settings.secondaryVoice = nil }
        Diagnostics.log(.voices, "phonon \(voice.model): a voice of the user's deleted")
        if announcing { announce(String(localized: "\(voice.displayName) was deleted.")) }
        measure()
    }

    /// The voices the user added to a model, by name.
    func addedVoices(of model: PhononCatalogModel) -> [PhononAddedVoice] { installed[model.key]?.added ?? [] }

    /// The user's voices and the installed models brought together (`PhononVoiceAdder.reconcile`).
    private func reconcile() async {
        let store = store
        if await Task.detached(priority: .utility, operation: { PhononVoiceAdder.reconcile(store) }).value { changed() }
    }

    // MARK: - measuring

    /// "Measure Voices Again": every voice's calibration removed, and each measured again in the background.
    func measureAgain() {
        measuring?.cancel()
        store.calibrations.removeAll(write: PhononInstaller.unprotectedWrite)
        Diagnostics.log(.voices, "phonon: voices to be measured again")
        measure()
    }

    /// Measures, in the background and one after another, the installed voices that have no calibration yet (the
    /// measuring that was going on stops, and this one goes on from where it was).
    private func measure() {
        let list = voices
        guard !list.isEmpty else { return }
        let previous = measuring
        previous?.cancel()
        let host = host
        isMeasuring = true
        let task = Task.detached(priority: .utility) {
            await previous?.value
            let started = Date()
            let n = host.calibrate(list, isCancelled: { Task.isCancelled })
            if n > 0 {
                Diagnostics.log(.voices, "phonon: \(n) voices measured in \(Int(Date().timeIntervalSince(started))) s")
            }
        }
        measuring = task
        Task { [weak self] in
            await task.value
            guard let self, self.measuring == task else { return }
            self.measuring = nil
            self.isMeasuring = false
        }
    }

    private func changed() {
        refresh()
        revision += 1
        // the system's list of voices: the speech extension offers the Phonon voices installed
        AVSpeechSynthesisProviderVoice.updateSpeechVoices()
    }

    private func announce(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }
}
