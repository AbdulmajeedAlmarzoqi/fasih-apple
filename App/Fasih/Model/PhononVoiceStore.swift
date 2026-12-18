import AVFAudio
import FasihKit
import FasihPhonon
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
/// They are optional, not part of Fasih, and can be downloaded again at any time: not kept in iCloud, nor backed up.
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
            let message = String(localized: "There isn’t enough storage for \(model.title). It needs about \(Format.bytes(Self.needed(for: model))).")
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
                downloads[key] = nil
                phases[key] = .installing
                guard let zip = got["bundle"] else { throw Downloader.DownloadError.damaged }
                // checked, unpacked, compiled for this device and put in place, off the main thread; an update replaces
                // the model in one step, its open copy closed first
                if updating { host.close() }
                let preparing: @Sendable () -> Void = { Task { @MainActor in self.phases[key] = .preparing } }
                try await Task.detached(priority: .userInitiated) {
                    try PhononInstaller.install(model, zip: zip, into: store, compiling: preparing)
                }.value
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
                phases[key] = nil
                changed()
                Diagnostics.log(.downloads, "phonon \(key) \(model.built): installed, \(model.size / 1_000_000) MB")
                announce(String(localized: "Phonon voices are ready: \(model.title)."))
                measure()
            } catch {
                downloads[key] = nil
                if case Downloader.DownloadError.cancelled = error {
                    phases[key] = nil
                    Diagnostics.log(.downloads, "phonon \(key): cancelled")
                } else {
                    Diagnostics.log(.downloads, "phonon \(key): failed, \(Diagnostics.failureCategory(error)) "
                        + "(\(Diagnostics.describe(error)))")
                    let reason = Self.reason(error)
                    phases[key] = .failed(reason)
                    announce(String(localized: "Phonon voices couldn’t be downloaded: \(model.title). \(reason)"))
                }
                refresh()
            }
        }
    }

    func cancel(_ model: PhononCatalogModel) {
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

    /// Deletes a model. The app's voice and secondary voice, if they were among its voices, go back to Fasih's (the
    /// speech extension's open model keeps its files until it closes).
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
        announce(String(localized: "Phonon voices deleted: \(model.title)."))
        // the other models' voices not measured yet are measured on
        measure()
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
