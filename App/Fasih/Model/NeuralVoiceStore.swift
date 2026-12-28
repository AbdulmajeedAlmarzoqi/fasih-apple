import AVFAudio
import FasihKit
import FasihNeural
import Foundation
import Observation
import SwiftUI

/// The neural voices' downloads (Fasih 2.2's Neural voices dialog): the catalogue's models and vocoders, each
/// downloaded from where its author publishes it, checked against its pinned SHA-256, prepared and installed in the App
/// Group (`NeuralStore`), where the speech extension reads them.
///
/// They are optional, not part of Fasih, and can be downloaded again at any time: they are not kept in iCloud
/// (`VoiceSyncModel` syncs voice packs and RHVoice's voices, which live in other folders), nor backed up.
@MainActor @Observable
final class NeuralVoiceStore {
    @ObservationIgnored let host = NeuralHost.shared
    var store: NeuralStore { host.store }

    /// The items installed, by id.
    private(set) var installed: Set<String> = []
    /// Every neural voice installed, the Arabic ones then the English ones (in the app, all of them speak).
    private(set) var voices: [NeuralVoiceInfo] = []
    private(set) var phases: [String: VoiceStore.Phase] = [:]
    /// Incremented whenever items are installed or deleted (the engines and the system voices follow).
    private(set) var revision = 0
    /// A model whose download brings a vocoder with it, waiting for the user to agree (as upstream asks first).
    var pendingDownload: NeuralItem?
    /// An item the user asked to delete, waiting for the confirmation.
    var pendingDelete: NeuralItem?
    @ObservationIgnored private var downloads: [String: Downloader] = [:]

    init() {
        Self.removeUnfinishedInstalls()
        refresh()
    }

    /// An install the app was quit or stopped during leaves its staging folder (".<id>-<uuid>"); the downloads of that
    /// time are removed with the other voices' (`VoiceStore`).
    private static func removeUnfinishedInstalls() {
        let folder = FasihPaths.shared.neuralVoices
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix(".") {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    /// Reads what is installed again.
    func refresh() {
        host.refresh()
        installed = Set(store.installedItems.map(\.id))
        voices = host.voices
    }

    var arabicVoices: [NeuralVoiceInfo] { voices.filter { $0.language == "ar" } }
    var englishVoices: [NeuralVoiceInfo] { voices.filter { $0.language != "ar" } }
    var installedVocoders: [NeuralItem] { NeuralCatalog.vocoders.filter { installed.contains($0.id) } }

    func isInstalled(_ item: NeuralItem) -> Bool { installed.contains(item.id) }
    func phase(_ item: NeuralItem) -> VoiceStore.Phase { phases[item.id] ?? .idle }

    func isBusy(_ item: NeuralItem) -> Bool {
        switch phases[item.id] {
        case .queued, .downloading, .installing: true
        default: false
        }
    }

    // MARK: - downloading

    /// The vocoder a model's download brings with it: Vocos 22 kHz, when no vocoder is installed or on its way (a model
    /// alone has no voice to offer), as upstream adds it.
    func vocoderNeeded(for item: NeuralItem) -> NeuralItem? {
        guard item.kind == .model, NeuralCatalog.vocoders.allSatisfy({ !isInstalled($0) && !isBusy($0) }) else { return nil }
        return NeuralCatalog.item("vocos22")
    }

    /// Download, as a row's button asks for it: when a vocoder must come too, the user is told first.
    func requestDownload(_ item: NeuralItem) {
        if vocoderNeeded(for: item) != nil { pendingDownload = item } else { download(item) }
    }

    /// Downloads an item, and the vocoder it needs (`vocoderNeeded`), side by side.
    func download(_ item: NeuralItem) {
        if let vocoder = vocoderNeeded(for: item) { start(vocoder) }
        start(item)
    }

    private func start(_ item: NeuralItem) {
        guard !isBusy(item), !isInstalled(item) else { return }
        guard Self.hasRoom(for: item) else {
            let message = String(localized: "There isn’t enough storage for \(item.title). It needs about \(Format.bytes(item.size * 2)).")
            phases[item.id] = .failed(message)
            announce(message)
            return
        }
        let progress = DownloadProgress(Downloader.Progress(total: item.size))
        phases[item.id] = .downloading(progress)
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-neural-\(item.id)-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        // each file pinned: its address, size and SHA-256 (checked by the download, and again by the install)
        let files = item.downloads.enumerated().map { k, f in
            Downloader.Item(key: "\(k)", url: f.url, md5Base64: nil, expectedSize: Int(f.size), sha256Hex: f.sha256)
        }
        let d = Downloader(items: files, folder: work) { p in
            Task { @MainActor in progress.value = p }
        }
        downloads[item.id] = d
        let store = store
        Task {
            defer { try? FileManager.default.removeItem(at: work) }
            do {
                let got = try await d.run()
                guard downloads[item.id] === d else { return }
                phases[item.id] = .installing
                let urls = item.downloads.indices.compactMap { got["\($0)"] }
                // checked, prepared (its weights aligned for mapping) and put in place, off the main thread
                try await Task.detached(priority: .userInitiated) { try NeuralInstaller.install(item, from: urls, into: store) }.value
                phases[item.id] = nil
                downloads[item.id] = nil
                changed()
                Diagnostics.log(.downloads, "\(item.id): installed, \(item.size / 1_000_000) MB")
                announce(String(localized: "\(item.title) is ready."))
            } catch {
                guard downloads[item.id] === d else { return }
                downloads[item.id] = nil
                if case Downloader.DownloadError.cancelled = error {
                    phases[item.id] = nil
                    Diagnostics.log(.downloads, "\(item.id): cancelled")
                } else {
                    Diagnostics.log(.downloads, "\(item.id): failed, \(Diagnostics.failureCategory(error))")
                    let reason = Self.reason(error)
                    phases[item.id] = .failed(reason)
                    announce(String(localized: "\(item.title) couldn’t be downloaded. \(reason)"))
                }
            }
        }
    }

    func cancel(_ item: NeuralItem) {
        guard case .downloading = phases[item.id] else { return }
        downloads[item.id]?.cancel()
        downloads[item.id] = nil
        phases[item.id] = nil
        announce(String(localized: "Download canceled."))
    }

    /// Why a download or an install failed: a file that is not the one pinned (or a model the runner refused) is a
    /// damaged download; anything else as for the other voices.
    nonisolated static func reason(_ error: Error) -> String {
        if error is NeuralError { return String(localized: "The file is damaged. Try downloading it again.") }
        return VoiceStore.reason(error)
    }

    /// Room for the download and its prepared copy, with a margin.
    nonisolated static func hasRoom(for item: NeuralItem) -> Bool {
        let folder = FasihPaths.shared.neuralVoices
        guard let free = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
                .volumeAvailableCapacityForImportantUsage else { return true }
        return free > item.size * 2 + 100_000_000
    }

    // MARK: - deleting

    /// Deletes an item. The app's voice and secondary voice, if they were among its voices, go back to Fasih's (the
    /// speech extension's open voice keeps its mapped files until it closes).
    func remove(_ item: NeuralItem, settings: inout FasihSettings) {
        do {
            try store.remove(item)
        } catch {
            Diagnostics.error(.voices, "\(item.id) could not be deleted: \(Diagnostics.describe(error))")
        }
        changed()
        if settings.voice.hasPrefix(NeuralVoiceInfo.prefix) && !host.isArabicVoice(settings.voice) { settings.voice = "Aseel" }
        if let sv = settings.secondaryVoice, sv.hasPrefix(NeuralVoiceInfo.prefix), host.voice(sv) == nil {
            settings.secondaryVoice = nil
        }
        announce(String(localized: "Deleted \(item.title)."))
    }

    private func changed() {
        refresh()
        revision += 1
        // the system's list of voices: the speech extension offers the neural voices installed
        AVSpeechSynthesisProviderVoice.updateSpeechVoices()
    }

    private func announce(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }
}
