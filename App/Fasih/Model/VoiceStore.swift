import FasihEngine
import AVFAudio
import FasihKit
import Foundation
import Observation
import SwiftUI

/// Download voices: Fasih's own voice packs first,
/// then every RHVoice voice published for Alexander Linkov's RHVoice Voice Manager.
@MainActor @Observable
final class VoiceStore {
    static let fasihCatalogURL = URL(string: "https://github.com/riadassoum/Fasih/releases/download/voices/voices.json")!
    static let rhvoiceCatalogURL = URL(string: "https://rhvoice.kvark.crazedns.ru/packages-1.18.json")!

    enum Phase: Equatable {
        case idle
        case downloading(Downloader.Progress)
        case installing
        case failed(String)
    }

    // Fasih voice packs
    private(set) var packs: [VoicePack] = []
    private(set) var installed: [String: VoicePack] = [:]
    private(set) var phases: [String: Phase] = [:]
    private(set) var catalogLoaded = false
    private(set) var catalogError: String?
    // RHVoice catalogue
    private(set) var languages: [CatalogLanguage] = []
    private(set) var installedCatalog: Set<String> = []
    private(set) var rhvoiceError: String?
    private var downloads: [String: Downloader] = [:]
    /// Incremented whenever voices are installed or removed (views and the engine refresh).
    private(set) var revision = 0

    init() {
        refreshInstalled()
        packs = VoiceLibrary.shared.bundledPackList.voices
    }

    func refreshInstalled() {
        installed = Dictionary(VoiceLibrary.shared.installedPacks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        installedCatalog = Set(VoiceLibrary.shared.installedCatalogVoices.map { "\($0.languageID)-\($0.voiceID)" })
    }

    // MARK: - catalogues

    func loadCatalogs() async {
        await loadFasihCatalog()
        await loadRHVoiceCatalog()
    }

    func loadFasihCatalog() async {
        do {
            let (data, resp) = try await URLSession.shared.data(from: Self.fasihCatalogURL)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let list = try JSONDecoder().decode(VoiceLibrary.PackList.self, from: data)
            packs = list.voices
            catalogError = nil
        } catch {
            packs = VoiceLibrary.shared.bundledPackList.voices
            catalogError = String(localized: "The list of voices couldn’t be updated. Check your internet connection. The voices known to this version of Fasih are shown.")
        }
        catalogLoaded = true
    }

    func loadRHVoiceCatalog() async {
        do {
            let (data, _) = try await URLSession.shared.data(from: Self.rhvoiceCatalogURL)
            let cat = try JSONDecoder().decode(CatalogFile.self, from: data)
            languages = cat.languages.sorted { $0.displayName.localizedCompare($1.displayName) == .orderedAscending }
            rhvoiceError = nil
        } catch {
            rhvoiceError = String(localized: "The RHVoice voice catalog couldn’t be loaded. Check your internet connection and try again.")
        }
    }

    // MARK: - states

    enum PackState { case notInstalled, installed, updateAvailable }

    func state(of pack: VoicePack) -> PackState {
        guard let have = installed[pack.id] else { return .notInstalled }
        return Self.newer(pack.version, than: have.version) ? .updateAvailable : .installed
    }

    var updatesAvailable: [VoicePack] { packs.filter { state(of: $0) == .updateAvailable } }

    /// `_newer`: version strings compared number by number.
    static func newer(_ available: String, than installed: String) -> Bool {
        func key(_ v: String) -> [Int] {
            v.replacingOccurrences(of: "-", with: ".").split(separator: ".").map { Int($0) ?? 0 }
        }
        let a = key(available), b = key(installed)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    func sampleURL(for pack: VoicePack) -> URL? {
        let u = FasihPaths.shared.data.appendingPathComponent("samples/\(pack.name).wav")
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    // MARK: - Fasih packs

    func install(_ pack: VoicePack, quality: VoiceQuality) {
        guard phases[pack.id] == nil || phases[pack.id] == .idle || isFailed(pack.id), let url = URL(string: pack.dataUrl) else { return }
        phases[pack.id] = .downloading(Downloader.Progress(total: Int64(pack.size)))
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-\(pack.id)-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let id = pack.id
        let d = Downloader(items: [.init(key: "pack", url: url, md5Base64: pack.dataMd5, expectedSize: pack.size)], folder: work) { [weak self] p in
            Task { @MainActor [weak self] in
                if case .downloading = self?.phases[id] { self?.phases[id] = .downloading(p) }
            }
        }
        downloads[id] = d
        Task {
            defer { try? FileManager.default.removeItem(at: work) }
            do {
                let files = try await d.run()
                phases[id] = .installing
                try await Task.detached(priority: .userInitiated) {
                    try Self.installPack(pack, zip: files["pack"]!, quality: quality)
                }.value
                phases[id] = nil
                downloads[id] = nil
                refreshInstalled()
                revision += 1
                AVSpeechSynthesisProviderVoice.updateSpeechVoices()
                announce(String(localized: "\(pack.displayName) is ready to use."))
            } catch {
                downloads[id] = nil
                if case Downloader.DownloadError.cancelled = error {
                    phases[id] = nil
                } else {
                    phases[id] = .failed(error.localizedDescription)
                    announce(String(localized: "\(pack.displayName) couldn’t be downloaded. \(error.localizedDescription)"))
                }
            }
        }
    }

    private func isFailed(_ id: String) -> Bool { if case .failed = phases[id] { return true } else { return false } }

    /// Unpacks a pack next to the installed ones, writes its voice for the current quality
    /// settings, then puts it in place in one step.
    nonisolated static func installPack(_ pack: VoicePack, zip: URL, quality: VoiceQuality) throws {
        let fm = FileManager.default
        let paths = FasihPaths.shared
        let staging = paths.packs.appendingPathComponent(".\(pack.id).new")
        try? fm.removeItem(at: staging)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        try ZipArchive(url: zip).extract(to: staging)
        guard fm.fileExists(atPath: staging.appendingPathComponent("variants/base.data").path) else {
            throw ZipArchive.ZipError.damaged("variants/base.data")
        }
        // the language its own voice.info names: a new English or French voice is not offered
        // to the system as an Arabic one
        var p = pack
        p.language = VoiceLibrary.languageCode(ofPackAt: staging) ?? pack.assumedLanguage
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(p).write(to: staging.appendingPathComponent("pack.json"))
        let dest = paths.packs.appendingPathComponent(pack.id)
        if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
        try fm.moveItem(at: staging, to: dest)
        paths.unprotect(dest, recursive: true)
        // the voice file RHVoice reads, for the quality settings in use
        try? fm.removeItem(at: paths.builtVoices.appendingPathComponent(pack.name))
        _ = VoiceLibrary.shared.engineFolder(for: p.voice, quality: quality)
    }

    func cancel(_ id: String) {
        downloads[id]?.cancel()
        downloads[id] = nil
        phases[id] = nil
        announce(String(localized: "Download canceled."))
    }

    func remove(_ pack: VoicePack, settings: inout FasihSettings) {
        let paths = FasihPaths.shared
        try? FileManager.default.removeItem(at: paths.packs.appendingPathComponent(pack.id))
        try? FileManager.default.removeItem(at: paths.builtVoices.appendingPathComponent(pack.name))
        if settings.voice == pack.name { settings.voice = "Aseel" }
        if settings.secondaryVoice == pack.name { settings.secondaryVoice = nil }
        refreshInstalled()
        revision += 1
        AVSpeechSynthesisProviderVoice.updateSpeechVoices()
        announce(String(localized: "\(pack.displayName) was deleted."))
    }

    // MARK: - RHVoice catalogue

    func catalogKey(_ lang: CatalogLanguage, _ voice: CatalogVoice) -> String { "\(lang.id)-\(voice.id)" }

    func install(_ voice: CatalogVoice, of lang: CatalogLanguage) {
        let key = catalogKey(lang, voice)
        guard let dataURL = URL(string: voice.dataUrl), let langURL = URL(string: lang.dataUrl) else { return }
        phases[key] = .downloading(Downloader.Progress())
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("rhvoice-\(key)-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let d = Downloader(items: [.init(key: "data", url: dataURL, md5Base64: voice.dataMd5, expectedSize: nil),
                                   .init(key: "langdata", url: langURL, md5Base64: lang.dataMd5, expectedSize: nil)],
                           folder: work) { [weak self] p in
            Task { @MainActor [weak self] in
                if case .downloading = self?.phases[key] { self?.phases[key] = .downloading(p) }
            }
        }
        downloads[key] = d
        Task {
            defer { try? FileManager.default.removeItem(at: work) }
            do {
                let files = try await d.run()
                phases[key] = .installing
                try await Task.detached(priority: .userInitiated) {
                    let paths = FasihPaths.shared
                    let dest = paths.catalogVoices.appendingPathComponent(key)
                    let staging = paths.catalogVoices.appendingPathComponent(".\(key).new")
                    try? FileManager.default.removeItem(at: staging)
                    try ZipArchive(url: files["data"]!).extract(to: staging.appendingPathComponent("data"))
                    try ZipArchive(url: files["langdata"]!).extract(to: staging.appendingPathComponent("langdata"))
                    let info = CatalogVoiceInfo(languageID: lang.id, languageName: lang.name, voiceID: voice.id,
                                                voiceName: voice.name, version: voice.version.string,
                                                languageVersion: lang.version.string)
                    try JSONEncoder().encode(info).write(to: staging.appendingPathComponent("info.json"))
                    if FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.removeItem(at: dest) }
                    try FileManager.default.moveItem(at: staging, to: dest)
                    paths.unprotect(dest, recursive: true)
                }.value
                phases[key] = nil
                downloads[key] = nil
                refreshInstalled()
                revision += 1
                AVSpeechSynthesisProviderVoice.updateSpeechVoices()   // its language becomes one of Fasih's
                announce(String(localized: "\(voice.name) is ready to use. You can now choose it as the secondary voice."))
            } catch {
                downloads[key] = nil
                if case Downloader.DownloadError.cancelled = error {
                    phases[key] = nil
                } else {
                    phases[key] = .failed(error.localizedDescription)
                    announce(String(localized: "\(voice.name) couldn’t be downloaded. \(error.localizedDescription)"))
                }
            }
        }
    }

    func remove(_ voice: CatalogVoice, of lang: CatalogLanguage, settings: inout FasihSettings) {
        try? FileManager.default.removeItem(at: FasihPaths.shared.catalogVoices.appendingPathComponent(catalogKey(lang, voice)))
        if settings.secondaryVoice == voice.name { settings.secondaryVoice = nil }
        refreshInstalled()
        revision += 1
        AVSpeechSynthesisProviderVoice.updateSpeechVoices()
        announce(String(localized: "\(voice.name) was deleted."))
    }

    private func announce(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }
}

// MARK: - RHVoice catalogue format (packages-1.18.json)

struct CatalogFile: Decodable {
    let languages: [CatalogLanguage]
}

struct CatalogVersion: Decodable, Hashable {
    let major: Int
    let minor: Int
    var string: String { "\(major).\(minor)" }
}

struct CatalogLanguage: Decodable, Hashable, Identifiable {
    let id: String
    let name: String
    let lang2code: String?
    let version: CatalogVersion
    let dataUrl: String
    let dataMd5: String?
    let voices: [CatalogVoice]

    /// The language's name in the interface language.
    var displayName: String {
        if let code = lang2code, let n = Locale.current.localizedString(forLanguageCode: code) { return n }
        return name
    }
}

struct CatalogVoice: Decodable, Hashable, Identifiable {
    let id: String
    let name: String
    let ctry2code: String?
    let version: CatalogVersion
    let dataUrl: String
    let dataMd5: String?
}

extension VoicePack {
    var displayName: String { (Locale.preferredLanguages.first ?? "").hasPrefix("ar") ? name_ar : name }
}
