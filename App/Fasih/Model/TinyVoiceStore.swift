import AVFAudio
import FasihKit
import Foundation
import Observation
import SwiftUI

/// Allow transfers to overlap, but load and validate one graph at a time. Keeping
/// simultaneous installs out of inference also bounds peak memory on iPhone.
private actor TinyInstaller {
    func install(_ model: TinyCatalogModel, from file: URL) throws {
        try TinyHost.shared.install(model, from: file)
    }

    func measureAgain() throws { try TinyHost.shared.measureAgain() }
}

@MainActor @Observable
final class TinyVoiceStore {
    private let installer = TinyInstaller()
    private(set) var models: [TinyCatalogModel] = {
        var all = TinyCatalogModel.all
        for voice in TinyHost.shared.voices where !all.contains(where: { $0.key == voice.model.key }) {
            all.append(voice.model)
        }
        return all
    }()
    private(set) var checking = false
    private(set) var measuring = false
    @ObservationIgnored private var lastCheck: ContinuousClock.Instant?

    func discover() async {
        guard !checking, lastCheck.map({ $0.duration(to: .now) >= .seconds(3600) }) ?? true else { return }
        checking = true
        defer { checking = false }
        // Offline, the bundled catalog and previously installed models are still available.
        guard let found = try? await TinyHost.discover(excluding: models), !Task.isCancelled else { return }
        models += found.filter { candidate in !models.contains { $0.key == candidate.key } }
        lastCheck = .now
    }

    func measureAgain() {
        guard !measuring else { return }
        measuring = true
        Task {
            defer { measuring = false }
            do {
                try await installer.measureAgain()
                voices = TinyHost.shared.voices
                revision += 1
                AccessibilityNotification.Announcement(String(localized: "Finished measuring voices.")).post()
            } catch {
                TinyHost.shared.refresh()
                voices = TinyHost.shared.voices
                revision += 1
                AccessibilityNotification.Announcement(String(localized: "Couldn’t measure voices.")).post()
            }
        }
    }
    private(set) var voices = TinyHost.shared.voices
    private(set) var revision = 0
    private(set) var phases: [String: VoiceStore.Phase] = [:]
    @ObservationIgnored private var downloads: [String: Downloader] = [:]
    @ObservationIgnored private var installs: [String: Task<Void, Error>] = [:]
    var main: [TinyVoice] { voices.filter(\.isMain) }
    var other: [TinyVoice] { voices.filter { !$0.isMain } }
    func installed(_ item: TinyCatalogModel) -> Bool { voices.contains { $0.model.key == item.key } }

    private func changed(_ message: String) {
        voices = TinyHost.shared.voices
        revision += 1
        AVSpeechSynthesisProviderVoice.updateSpeechVoices()
        AccessibilityNotification.Announcement(message).post()
    }

    func download(_ item: TinyCatalogModel) {
        guard downloads[item.id] == nil, !installed(item), let url = item.source else { return }
        let host = TinyHost.shared
        if let free = try? host.folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage,
            free < 2 * item.size + 100_000_000
        {
            phases[item.id] = .failed(
                String(
                    localized:
                        "There isn’t enough storage for \(item.displayTitle). It needs about \(Format.bytes(item.size * 2))."
                ))
            return
        }
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-tiny-\(UUID().uuidString)")
        let progress = DownloadProgress(Downloader.Progress(total: item.size))
        let file = Downloader.Item(
            key: item.key, url: url, md5Base64: nil, expectedSize: Int(item.size), sha256Hex: item.sha256)
        let downloader = Downloader(items: [file], folder: work) { update in
            Task { @MainActor in progress.value = update }
        }
        downloads[item.id] = downloader
        phases[item.id] = .downloading(progress)
        Task {
            defer {
                try? FileManager.default.removeItem(at: work)
                if downloads[item.id] === downloader {
                    downloads[item.id] = nil
                    installs[item.id] = nil
                }
            }
            do {
                try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
                let result = try await downloader.run()
                guard downloads[item.id] === downloader else { return }
                guard let file = result[item.key] else { throw CocoaError(.fileReadCorruptFile) }
                phases[item.id] = .installing
                let install = Task(priority: .userInitiated) { try await installer.install(item, from: file) }
                installs[item.id] = install
                try await install.value
                phases[item.id] = nil
                changed(String(localized: "Installed \(item.displayTitle)."))
            } catch {
                guard downloads[item.id] === downloader else { return }
                if error is CancellationError {
                    phases[item.id] = nil
                    AccessibilityNotification.Announcement(String(localized: "Download canceled.")).post()
                    return
                }
                let reason = VoiceStore.reason(error)
                phases[item.id] = .failed(reason)
                AccessibilityNotification.Announcement(
                    String(localized: "\(item.displayTitle) couldn’t be downloaded. \(reason)")
                ).post()
            }
        }
    }
    func cancel(_ item: TinyCatalogModel) {
        if let install = installs[item.id] {
            // The installer acknowledges cancellation before its atomic commit.
            // Keep the row busy until then to prevent two installs of the same model.
            install.cancel()
            return
        }
        guard case .downloading = phases[item.id] else { return }
        downloads.removeValue(forKey: item.id)?.cancel()
        phases[item.id] = nil
        AccessibilityNotification.Announcement(String(localized: "Download canceled.")).post()
    }
    func remove(_ item: TinyCatalogModel, settings: inout FasihSettings) {
        do {
            try TinyHost.shared.remove(item)
            let removed = Set(item.voices.map(item.name))
            if removed.contains(settings.voice) { settings.voice = "Aseel" }
            if let secondary = settings.secondaryVoice, removed.contains(secondary) { settings.secondaryVoice = nil }
            phases[item.id] = nil
            changed(String(localized: "Deleted \(item.displayTitle)."))
        } catch { phases[item.id] = .failed(VoiceStore.reason(error)) }
    }
}

extension TinyCatalogModel {
    var languageName: String { Format.language(code) }
    var dialectName: String? {
        switch dialect {
        case "ars": String(localized: "Saudi Arabic")
        case "arz": String(localized: "Egyptian Arabic")
        case "apc": String(localized: "Levantine Arabic")
        default: nil
        }
    }
    func matchesTiny(_ query: String) -> Bool {
        query.isEmpty
            || SearchText.matches(
                query,
                [
                    title, localizedTitle("ar"), localizedTitle("fr"), languageName, dialectName ?? "", author, "Tiny-voca",
                    "تايني فوكا",
                ] + voices.map(\.id) + voices.compactMap(displayStyle))
    }
}
