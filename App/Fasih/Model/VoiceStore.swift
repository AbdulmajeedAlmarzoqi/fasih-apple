import FasihEngine
import AVFAudio
import FasihKit
import Foundation
import Observation
import SwiftUI

/// Download voices: Fasih's own voice packs first,
/// then every RHVoice voice published for Alexander Linkov's RHVoice Voice Manager.
/// A voice offered for Fasih to speak with in the app: its name in the settings (a Phonon voice's id) and for the user.
struct OfferedVoice: Equatable {
    let name: String
    let displayName: String
}

extension OfferedVoice {
    init(_ voice: FasihVoice) { self.init(name: voice.name, displayName: voice.displayName) }
}

@MainActor @Observable
final class VoiceStore {
    static var fasihCatalogURL: URL {
        #if DEBUG
        // development builds only: another list of voices, to test downloads against a local server
        if let s = UserDefaults.standard.string(forKey: "FasihVoiceCatalogURL"), let url = URL(string: s) { return url }
        #endif
        return URL(string: "https://github.com/riadassoum/Fasih/releases/download/voices/voices.json")!
    }
    static let rhvoiceCatalogURL = URL(string: "https://rhvoice.kvark.crazedns.ru/packages-1.18.json")!

    enum Phase: Equatable {
        case idle
        /// Waiting its turn: several voices chosen together download one after the other.
        case queued
        case downloading(DownloadProgress)
        case installing
        /// Compiled for this device after it is installed (2.23: a Phonon model, for its Core ML and Neural Engine).
        case preparing
        case failed(String)
    }

    // Fasih voice packs
    private(set) var packs: [VoicePack] = []
    /// The language packs of Fasih's list (German, Norwegian, Turkish): installed with a voice in their language, never
    /// listed as voices.
    private(set) var languagePacks: [VoicePack] = []
    private(set) var installed: [String: VoicePack] = [:]
    /// Every Fasih voice the user has: the ones that came with the app, then the downloaded ones.
    private(set) var voices: [FasihVoice] = []
    private(set) var phases: [String: Phase] = [:]
    private(set) var catalogLoaded = false
    private(set) var statistics = VoiceCatalogStatistics()
    private var updatingStatistics = false
    private var lastStatisticsCheck: Date?
    private(set) var catalogError: String?
    // RHVoice catalogue
    private(set) var languages: [CatalogLanguage] = []
    private(set) var installedCatalog: Set<String> = []
    /// The RHVoice voices the user has downloaded, by language, then name.
    private(set) var catalogVoices: [CatalogVoiceInfo] = []
    /// RHVoice voices left out of the engine while a Fasih voice of a language of the same name is installed (2.2:
    /// RHVoice's Turkish and Fasih's; `VoiceLibrary.isShadowed`), by key.
    private(set) var shadowedCatalog: Set<String> = []
    private(set) var rhvoiceError: String?
    private var downloads: [String: Downloader] = [:]
    /// Incremented whenever voices are installed or removed (views and the engine refresh).
    private(set) var revision = 0
    /// Voices chosen together, downloaded one after the other (the add-on's Install for checked voices).
    private var queue: [(pack: VoicePack, quality: VoiceQuality)] = []
    private var queueRunning = false
    /// Voices being written or downloaded to be saved (Save).
    private(set) var saving = 0
    /// An Arabic voice the user has just downloaded from the store (Fasih 2.2), or installed or added from a file, offered
    /// for Fasih to speak with in the app; not an update, nor a voice installed from another device.
    var offeredVoice: OfferedVoice?
    /// The language packs being downloaded on their own (2.2: for the trainer, a voice from a file, an update), by
    /// language, with their progress; a voice from the store downloads its language with it.
    private(set) var languageProgress: [String: DownloadProgress] = [:]
    private var languageTasks: [String: Task<Void, Error>] = [:]
    private var languageDownloads: [String: Downloader] = [:]
    /// Fasih 2.2's neural voices: their models and vocoders, downloaded from the store.
    let neural = NeuralVoiceStore()
    /// Fasih 2.23's Phonon voices: Gradium's models, downloaded from the store.
    let phonon = PhononVoiceStore()
    let tiny = TinyVoiceStore()

    init() {
        Self.removeUnfinishedInstalls()
        refreshInstalled()
        setCatalog(VoiceLibrary.shared.bundledPackList.voices)
    }

    /// Fasih's voice list, split into its voices and its language packs; entries of a kind this version does not
    /// know (a newer list), and entries whose id or name could steer where they are installed (2.22), are left out.
    private func setCatalog(_ entries: [VoicePack]) {
        var seen = Set<String>()
        let entries = entries.filter {
            $0.hasSafeFolderNames && DownloadSafety.validSize($0.size) && ($0.isVoice || $0.isLanguagePack)
                && seen.insert($0.id).inserted
        }
        packs = entries.filter(\.isVoice)
        languagePacks = entries.filter(\.isLanguagePack)
    }

    /// Removes the folders of installs that never finished (".<id>.new"), left by an
    /// install the app was quit or stopped during, and the partial downloads of that time.
    /// Nothing downloads or installs while the app starts.
    private static func removeUnfinishedInstalls() {
        let fm = FileManager.default
        LanguagePacks.removeUnfinishedInstalls()
        for folder in [FasihPaths.shared.packs, FasihPaths.shared.catalogVoices] {
            for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
            where name.hasPrefix(".") && name.hasSuffix(".new") {
                try? fm.removeItem(at: folder.appendingPathComponent(name))
            }
        }
        // 2.23: samples are kept in the app's own caches, no longer beside the user's voices
        VoiceSamples.removeOldCache(in: FasihPaths.shared.caches)
        let tmp = fm.temporaryDirectory
        for name in (try? fm.contentsOfDirectory(atPath: tmp.path)) ?? []
        where name.hasPrefix("CFNetworkDownload_") || name.hasPrefix("fasih-") || name.hasPrefix("rhvoice-") {
            try? fm.removeItem(at: tmp.appendingPathComponent(name))
        }
    }

    /// Reads what is installed again. The lists are kept here, so the views follow them without
    /// reading the disk, and without being rebuilt (which would lose VoiceOver's place).
    func refreshInstalled() {
        let library = VoiceLibrary.shared
        let packs = library.installedPacks
        installed = Dictionary(packs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        voices = library.bundledVoices + packs.map(\.voice).sorted {
            $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
        }
        let catalog = library.installedCatalogVoices
        installedCatalog = Set(catalog.map(\.key))
        shadowedCatalog = installedCatalog.subtracting(library.availableCatalogVoices.map(\.key))
        catalogVoices = catalog.sorted {
            switch $0.languageDisplayName.localizedStandardCompare($1.languageDisplayName) {
            case .orderedAscending: true
            case .orderedDescending: false
            case .orderedSame: $0.voiceName.localizedStandardCompare($1.voiceName) == .orderedAscending
            }
        }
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
            setCatalog(list.voices)
            catalogError = nil
        } catch {
            setCatalog(VoiceLibrary.shared.bundledPackList.voices)
            catalogError = String(localized: "The list of voices couldn’t be updated. Check your internet connection. The voices known to this version of Fasih are shown.")
        }
        catalogLoaded = true
    }

    /// Only the store asks for download counts. A missing or rate-limited feed never blocks a download.
    func loadStatistics(refresh: Bool = false) async {
        guard !updatingStatistics,
              refresh || lastStatisticsCheck.map({ Date().timeIntervalSince($0) >= 3600 }) ?? true,
              Self.fasihCatalogURL.host == "github.com" else { return }
        updatingStatistics = true
        defer { updatingStatistics = false }
        let url = URL(string: "https://api.github.com/repos/riadassoum/Fasih/releases/tags/voices")!
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Fasih", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return }
            let values = try VoiceCatalogStatistics(release: data)
            if !values.isEmpty {
                statistics = values
                lastStatisticsCheck = Date()
            }
        } catch {
            // Keep the last successful values while offline.
        }
    }

    func packDetails(_ pack: VoicePack) -> [String] {
        var details = [Format.gender(pack.gender), Format.voiceKind(premium: pack.isPremium),
                       Format.bytes(Int64(pack.size)), String(localized: "Version \(pack.version)")]
        if let stats = statistics[pack] {
            details.append(String(localized: "\(stats.downloads) Downloads"))
        }
        switch state(of: pack) {
        case .notInstalled: break
        case .installed: details.append(String(localized: "Installed"))
        case .updateAvailable: details.append(String(localized: "Update Available"))
        }
        return details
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

    /// The voices of the voice store: Fasih's published voices that are not on this device. A
    /// voice being downloaded stays until it is installed, then it is among the user's voices.
    var availablePacks: [VoicePack] { packs.filter { installed[$0.id] == nil } }

    /// The newer version of a downloaded voice, when the voice list has one.
    func update(forVoice id: String) -> VoicePack? {
        packs.first { $0.id == id && state(of: $0) == .updateAvailable }
    }

    /// A download or install of this voice (or its update) is under way.
    func isBusy(_ id: String) -> Bool {
        switch phases[id] {
        case .queued, .downloading, .installing, .preparing: true
        default: false
        }
    }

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

    /// A voice published after this version of the app plays its sample from the internet
    /// (`sampleUrl`, https only), as the add-on's download window does: downloaded once, checked
    /// to be a WAV file of at most 8 MB, and kept in the app's own caches (`VoiceSamples`).
    nonisolated static func onlineSample(for pack: VoicePack) async throws -> URL {
        guard let s = pack.sampleUrl, s.hasPrefix("https://"), let url = URL(string: s) else { throw URLError(.badURL) }
        return try await VoiceSamples.fetch(url)
    }

    // MARK: - Fasih packs

    func install(_ pack: VoicePack, quality: VoiceQuality, offerUse: Bool = false) {
        guard state(of: pack) != .installed, canStart(pack.id) else { return }
        let new = installed[pack.id] == nil
        Task { await performInstall(pack, quality: quality, offerUse: offerUse && new) }
    }

    /// Downloads voices one after the other, each waiting its turn (`.queued`): the add-on's Install
    /// acting on all the checked voices.
    func installAll(_ packs: [VoicePack], quality: VoiceQuality) {
        let list = packs.filter { state(of: $0) != .installed && canStart($0.id) }
        guard !list.isEmpty else { return }
        for p in list {
            phases[p.id] = .queued
            queue.append((p, quality))
        }
        if list.count > 1 { announce(String(localized: "\(list.count) voices will download one after the other.")) }
        guard !queueRunning else { return }
        queueRunning = true
        Task {
            while !queue.isEmpty {
                let (p, q) = queue.removeFirst()
                guard phases[p.id] == .queued else { continue }   // canceled while it waited
                phases[p.id] = nil
                await performInstall(p, quality: q)
            }
            queueRunning = false
        }
    }

    private func canStart(_ id: String) -> Bool { phases[id] == nil || phases[id] == .idle || isFailed(id) }

    private func performInstall(_ pack: VoicePack, quality: VoiceQuality, offerUse: Bool = false) async {
        // A second tap, queue or iCloud request may have claimed this ID before our task ran.
        guard canStart(pack.id), state(of: pack) != .installed, let url = URL(string: pack.dataUrl) else { return }
        // 2.2: a voice in German, Norwegian or Turkish comes with its language, downloaded with it (first), unless the
        // language is installed and up to date
        let language: VoicePack?
        do { language = try languagePackToDownload(for: pack.language) } catch {
            phases[pack.id] = .failed(Self.reason(error))
            announce(String(localized: "\(pack.displayName) couldn’t be downloaded. \(Self.reason(error))"))
            return
        }
        guard Self.hasRoom(for: pack, plus: language?.size ?? 0) else {
            let message = String(localized: "There isn’t enough storage for \(pack.displayName). It needs about \(Format.bytes(Int64(pack.size) * 2)).")
            phases[pack.id] = .failed(message)
            announce(message)
            return
        }
        let progress = DownloadProgress(Downloader.Progress(total: Int64(pack.size + (language?.size ?? 0))))
        phases[pack.id] = .downloading(progress)
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-\(pack.id)-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let id = pack.id
        var items: [Downloader.Item] = []
        if let language, let languageURL = URL(string: language.dataUrl) {
            items.append(.init(key: "language", url: languageURL, md5Base64: language.dataMd5, expectedSize: language.size,
                               sha256Hex: language.dataSha256))
        }
        items.append(.init(key: "pack", url: url, md5Base64: pack.dataMd5, expectedSize: pack.size, sha256Hex: pack.dataSha256))
        let d = Downloader(items: items, folder: work) { p in
            Task { @MainActor in progress.value = p }
        }
        downloads[id] = d
        defer { try? FileManager.default.removeItem(at: work) }
        do {
            let files = try await d.run()
            guard downloads[id] === d else { return }
            phases[id] = .installing
            try await Task.detached(priority: .userInitiated) {
                if let language, let zip = files["language"] { try LanguagePacks.install(language, zip: zip) }
                try Self.installPack(pack, zip: files["pack"]!, quality: quality)
            }.value
            phases[id] = nil
            downloads[id] = nil
            refreshInstalled()
            // a voice whose own voice.info names a language the list did not say: its language now
            await installMissingLanguage(forVoice: id)
            revision += 1
            AVSpeechSynthesisProviderVoice.updateSpeechVoices()
            Diagnostics.log(.downloads, "\(Diagnostics.voice(pack: pack)) \(pack.version): installed, \(pack.size / 1_000_000) MB"
                + (language.map { " with language \($0.id)" } ?? ""))
            announce(String(localized: "\(pack.displayName) is ready to use."))
            if offerUse, let v = installed[id]?.voice, v.isArabic { offeredVoice = OfferedVoice(v) }
        } catch {
            guard downloads[id] === d else { return }
            downloads[id] = nil
            if case Downloader.DownloadError.cancelled = error {
                phases[id] = nil
                Diagnostics.log(.downloads, "\(Diagnostics.voice(pack: pack)): cancelled")
            } else {
                Diagnostics.log(.downloads, "\(Diagnostics.voice(pack: pack)): failed, \(Diagnostics.failureCategory(error))")
                phases[id] = .failed(Self.reason(error))
                announce(String(localized: "\(pack.displayName) couldn’t be downloaded. \(Self.reason(error))"))
            }
        }
    }

    // MARK: - language packs (Fasih 2.2: German, Norwegian, Turkish)

    /// The language's name in the interface's language ("German", "Norwegian Bokmål"), from its RHVoice name.
    nonisolated static func languageDisplayName(_ language: String) -> String {
        LanguagePacks.codes[language].flatMap { Locale.current.localizedString(forLanguageCode: $0) } ?? language
    }

    /// A language pack is not in the voice list, so it can't be downloaded.
    enum LanguagePackError: LocalizedError {
        case unavailable(String)
        var errorDescription: String? {
            switch self {
            case .unavailable(let language):
                String(localized: "The \(VoiceStore.languageDisplayName(language)) language isn’t available. Check your internet connection and try again.")
            }
        }
    }

    /// The voice list's entry of a language's pack.
    func languagePackEntry(for language: String) -> VoicePack? {
        languagePacks.first { LanguagePacks.language(of: $0) == language }
    }

    /// The language pack to download with a voice of this language (a name or a code): none for a language that
    /// needs no pack or whose pack is installed and up to date; throws when it is needed and the list does not have it.
    func languagePackToDownload(for voiceLanguage: String?) throws -> VoicePack? {
        guard let voiceLanguage, let language = LanguagePacks.language(for: voiceLanguage) else { return nil }
        let entry = languagePackEntry(for: language)
        guard let have = LanguagePacks.installedVersion(of: language) else {
            guard let entry else { throw LanguagePackError.unavailable(language) }
            return entry
        }
        if let entry, Self.newer(entry.version, than: have) { return entry }
        return nil
    }

    /// Why an RHVoice voice is silent (2.2): a Fasih voice of a language with the same name is installed, and the
    /// engine can have only one of the two (RHVoice's Turkish and Fasih's).
    func unavailableNote(_ voice: CatalogVoiceInfo) -> String? {
        guard shadowedCatalog.contains(voice.key) else { return nil }
        return String(localized: "Unavailable while a Fasih \(voice.languageDisplayName) voice is installed")
    }

    /// Downloads and installs a language's pack on its own: for the trainer, a voice from a file or another device,
    /// or an update. One download per language at a time; a second call waits for it.
    func installLanguage(_ language: String) async throws {
        if let running = languageTasks[language] { return try await running.value }
        guard let entry = languagePackEntry(for: language), let url = URL(string: entry.dataUrl) else {
            throw LanguagePackError.unavailable(language)
        }
        let progress = DownloadProgress(Downloader.Progress(total: Int64(entry.size)))
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-language-\(entry.id)-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let d = Downloader(items: [.init(key: "language", url: url, md5Base64: entry.dataMd5, expectedSize: entry.size,
                                         sha256Hex: entry.dataSha256)], folder: work) { p in
            Task { @MainActor in progress.value = p }
        }
        let task = Task {
            defer { try? FileManager.default.removeItem(at: work) }
            let files = try await d.run()
            try await Task.detached(priority: .userInitiated) { try LanguagePacks.install(entry, zip: files["language"]!) }.value
        }
        languageProgress[language] = progress
        languageTasks[language] = task
        languageDownloads[language] = d
        defer {
            languageProgress[language] = nil
            languageTasks[language] = nil
            languageDownloads[language] = nil
        }
        try await task.value
        // the voices of that language speak now
        refreshInstalled()
        revision += 1
        AVSpeechSynthesisProviderVoice.updateSpeechVoices()
    }

    /// Stops a language's download.
    func cancelLanguage(_ language: String) { languageDownloads[language]?.cancel() }

    /// A voice installed without its language (a list that did not say the voice's language): the language is
    /// installed now, so the voice speaks.
    private func installMissingLanguage(forVoice id: String) async {
        guard let p = installed[id], let language = LanguagePacks.language(of: p), !LanguagePacks.isInstalled(language) else { return }
        do { try await installLanguage(language) } catch {
            Diagnostics.error(.downloads, "language \(language): \(Diagnostics.failureCategory(error))")
        }
    }

    /// The installed language packs the voice list has a newer version of, updated at once (the update check): they
    /// are small, offer no choice, and keep the voices of their languages reading as the list intends.
    func updateLanguagePacks() async {
        for entry in languagePacks {
            guard let language = LanguagePacks.language(of: entry), let have = LanguagePacks.installedVersion(of: language),
                  Self.newer(entry.version, than: have) else { continue }
            do { try await installLanguage(language) } catch {
                Diagnostics.error(.downloads, "language \(language): \(Diagnostics.failureCategory(error))")
            }
        }
    }

    /// Why a download or an install failed, in one plain sentence (Fasih 2.2): no internet, no room, a damaged file,
    /// files that are not a voice's, or a server that did not answer.
    nonisolated static func reason(_ error: Error) -> String {
        if let e = error as? Downloader.DownloadError { return e.errorDescription ?? error.localizedDescription }
        if let e = error as? ZipArchive.ZipError {
            if case .unsafePath = e { return String(localized: "The file contains items that aren’t part of a voice.") }
            return String(localized: "The file is damaged. Try downloading it again.")
        }
        // 2.2: a language pack that is not the language it should be, or whose dictionaries can't be read; a voice's
        // unit table or model that can't be read (their own messages are for the log, in English)
        if error is LanguagePacks.Failure || error is FSTMap.Failure || error is UnitTable.UnitTableError
            || error is VoiceWriter.WriteError {
            return String(localized: "The file is damaged. Try downloading it again.")
        }
        if let e = error as? URLError {
            switch e.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
                return String(localized: "No internet connection.")
            case .timedOut, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .badServerResponse:
                return String(localized: "The server didn’t respond. Try again later.")
            default:
                return String(localized: "The download didn’t finish. Try again later.")
            }
        }
        if error is ZipWriter.WriteError { return String(localized: "This voice is too large to save as a file.") }
        if let problem = error as? VoicePackFile.Problem { return problem.message }
        let ns = error as NSError
        if (ns.domain == NSCocoaErrorDomain && ns.code == NSFileWriteOutOfSpaceError)
            || (ns.domain == NSPOSIXErrorDomain && ns.code == Int(ENOSPC)) {
            return String(localized: "There isn’t enough storage.")
        }
        return error.localizedDescription
    }

    private func isFailed(_ id: String) -> Bool { if case .failed = phases[id] { return true } else { return false } }

    /// Unpacks a pack next to the installed ones, writes its voice for the current quality
    /// settings (a premium voice: rebuilds its unit table), then puts it in place in one step.
    nonisolated static func installPack(_ pack: VoicePack, zip: URL, quality: VoiceQuality) throws {
        let archive = try ZipArchive(url: zip)
        // a pack with files that are not a voice's is refused before anything is unpacked (Fasih 2.2)
        try VoicePackMembers.check(archive.entries.map(\.path))
        try installUnpacked(pack, quality: quality) { try archive.extract(to: $0) }
    }

    /// Moves a finished folder into place, replacing what is there in one step: the old voice stays until the new one
    /// is complete, and is never lost if the move fails.
    nonisolated static func putInPlace(_ staging: URL, at dest: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: dest.path) {
            _ = try fm.replaceItemAt(dest, withItemAt: staging, backupItemName: nil, options: [.usingNewMetadataOnly])
        } else {
            try fm.moveItem(at: staging, to: dest)
        }
    }

    /// Installs a pack that `unpack` writes into a staging folder in a pack's layout (data/,
    /// variants/): a download, or a voice read from a file.
    nonisolated static func installUnpacked(_ pack: VoicePack, quality: VoiceQuality, unpack: (URL) throws -> Void) throws {
        // its id and name become folder names: never one outside the voices' folders, nor the folder itself
        guard VoicePackFile.isSafeID(pack.id), VoicePackFile.isSafeName(pack.name) else { throw VoicePackFile.Problem.invalidName }
        let fm = FileManager.default
        let paths = FasihPaths.shared
        let staging = paths.packs.appendingPathComponent(".\(pack.id).new")
        try? fm.removeItem(at: staging)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }
        try unpack(staging)
        if pack.isPremium {
            // recordings and a unit table instead of a model; the table comes packed, as the add-on
            // receives it, and is rebuilt before the engine ever sees the voice
            let data = staging.appendingPathComponent("data")
            for f in ["voice.info", "audio.opa"] where !fm.fileExists(atPath: data.appendingPathComponent(f).path) {
                throw ZipArchive.ZipError.damaged("data/" + f)
            }
            try UnitTable.rebuild(in: data)
            guard fm.fileExists(atPath: data.appendingPathComponent("units.bin").path) else {
                throw ZipArchive.ZipError.damaged("data/units.bin")
            }
            // the table the speech extension maps instead of building in memory; without it the voice still
            // speaks, built in memory as before
            do { try UnitTable.writeMap(in: data) } catch {
                Diagnostics.error(.voices, "units.map for \(Diagnostics.voice(pack: pack)): \(Diagnostics.describe(error))")
            }
        } else if !fm.fileExists(atPath: staging.appendingPathComponent("variants/base.data").path) {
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
        try putInPlace(staging, at: dest)
        paths.unprotect(dest, recursive: true)
        // the voice file RHVoice reads, for the quality settings in use (a compact voice)
        try? fm.removeItem(at: paths.builtVoices.appendingPathComponent(pack.name))
        if !pack.isPremium { _ = VoiceLibrary.shared.engineFolder(for: p.voice, quality: quality) }
    }

    /// Whether the device has room for a pack: its download, what it unpacks to, and, for a
    /// premium voice, its rebuilt unit table, with a margin.
    nonisolated static func hasRoom(for pack: VoicePack, plus language: Int = 0) -> Bool {
        guard DownloadSafety.validSize(pack.size), DownloadSafety.validSize(language) else { return false }
        let folder = FasihPaths.shared.packs
        guard let free = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
                .volumeAvailableCapacityForImportantUsage else { return true }
        // a language pack unpacks to about two and a half times its download
        return free > Int64(pack.size) * 3 + Int64(language) * 4 + 50_000_000
    }

    func cancel(_ id: String) {
        switch phases[id] {
        case .queued, .downloading: break
        default: return
        }
        queue.removeAll { $0.pack.id == id }
        downloads[id]?.cancel()
        downloads[id] = nil
        phases[id] = nil
        announce(String(localized: "Download canceled."))
    }

    /// Deletes several voices, asked once (the add-on's Remove acting on all the checked voices).
    func removeAll(_ voices: [RemovableVoice], settings: inout FasihSettings) {
        for v in voices {
            switch v {
            case .pack(let p): remove(p, settings: &settings, announcing: false)
            case .catalog(let c): remove(c, settings: &settings, announcing: false)
            case .phonon(let v): phonon.remove(v, settings: &settings, announcing: false)
            }
        }
        if voices.count == 1 {
            announce(String(localized: "\(voices[0].name) was deleted."))
        } else if !voices.isEmpty {
            announce(String(localized: "\(voices.count) voices were deleted."))
        }
    }

    func remove(_ pack: VoicePack, settings: inout FasihSettings, announcing: Bool = true) {
        let paths = FasihPaths.shared
        if VoicePackFile.isSafeID(pack.id) {
            try? FileManager.default.removeItem(at: paths.packs.appendingPathComponent(pack.id))
        }
        if VoicePackFile.isSafeName(pack.name) {
            try? FileManager.default.removeItem(at: paths.builtVoices.appendingPathComponent(pack.name))
        }
        if settings.voice == pack.name { settings.voice = "Aseel" }
        if settings.secondaryVoice == pack.name { settings.secondaryVoice = nil }
        refreshInstalled()
        revision += 1
        AVSpeechSynthesisProviderVoice.updateSpeechVoices()
        if announcing { announce(String(localized: "\(pack.displayName) was deleted.")) }
    }

    // MARK: - RHVoice catalogue

    func catalogKey(_ lang: CatalogLanguage, _ voice: CatalogVoice) -> String { "\(lang.id)-\(voice.id)" }

    /// A language's voices that are not downloaded (a downloaded one is among the user's voices).
    func available(in lang: CatalogLanguage) -> [CatalogVoice] {
        lang.voices.filter { !installedCatalog.contains(catalogKey(lang, $0)) && isSafeCatalogKey(lang, $0) }
    }

    /// Whether a catalogue voice's key, which names its folder, is safe as one (the catalogue is another server's).
    func isSafeCatalogKey(_ lang: CatalogLanguage, _ voice: CatalogVoice) -> Bool {
        VoicePackFile.isSafeName(lang.id) && VoicePackFile.isSafeName(voice.id)
    }

    func install(_ voice: CatalogVoice, of lang: CatalogLanguage) {
        let key = catalogKey(lang, voice)
        guard canStart(key), !installedCatalog.contains(key), isSafeCatalogKey(lang, voice),
              let dataURL = URL(string: voice.dataUrl), let langURL = URL(string: lang.dataUrl) else { return }
        let progress = DownloadProgress(Downloader.Progress())
        phases[key] = .downloading(progress)
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("rhvoice-\(key)-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let d = Downloader(items: [.init(key: "data", url: dataURL, md5Base64: voice.dataMd5, expectedSize: nil),
                                   .init(key: "langdata", url: langURL, md5Base64: lang.dataMd5, expectedSize: nil)],
                           folder: work) { p in
            Task { @MainActor in progress.value = p }
        }
        downloads[key] = d
        Task {
            defer { try? FileManager.default.removeItem(at: work) }
            do {
                let files = try await d.run()
                guard downloads[key] === d else { return }
                phases[key] = .installing
                try await Task.detached(priority: .userInitiated) {
                    let paths = FasihPaths.shared
                    let dest = paths.catalogVoices.appendingPathComponent(key)
                    let staging = paths.catalogVoices.appendingPathComponent(".\(key).new")
                    try? FileManager.default.removeItem(at: staging)
                    defer { try? FileManager.default.removeItem(at: staging) }
                    let data = try ZipArchive(url: files["data"]!), langdata = try ZipArchive(url: files["langdata"]!)
                    // 2.23: the catalogue is another server's: its zips may hold voice and language data only
                    try VoicePackMembers.checkData(data.entries)
                    try VoicePackMembers.checkData(langdata.entries)
                    try data.extract(to: staging.appendingPathComponent("data"))
                    try langdata.extract(to: staging.appendingPathComponent("langdata"))
                    let info = CatalogVoiceInfo(languageID: lang.id, languageName: lang.name, voiceID: voice.id,
                                                voiceName: voice.name, version: voice.version.string,
                                                languageVersion: lang.version.string)
                    try JSONEncoder().encode(info).write(to: staging.appendingPathComponent("info.json"))
                    try VoiceStore.putInPlace(staging, at: dest)
                    paths.unprotect(dest, recursive: true)
                }.value
                phases[key] = nil
                downloads[key] = nil
                refreshInstalled()
                revision += 1
                // a catalogue voice is also a system voice of its language (VoiceOver's rotor)
                AVSpeechSynthesisProviderVoice.updateSpeechVoices()
                Diagnostics.log(.downloads, "catalog \(key) \(voice.version.string): installed")
                announce(String(localized: "\(voice.name) is ready to use. You can now choose it as the secondary voice."))
            } catch {
                guard downloads[key] === d else { return }
                downloads[key] = nil
                if case Downloader.DownloadError.cancelled = error {
                    phases[key] = nil
                    Diagnostics.log(.downloads, "catalog \(key): cancelled")
                } else {
                    Diagnostics.log(.downloads, "catalog \(key): failed, \(Diagnostics.failureCategory(error))")
                    phases[key] = .failed(Self.reason(error))
                    announce(String(localized: "\(voice.name) couldn’t be downloaded. \(Self.reason(error))"))
                }
            }
        }
    }

    func remove(_ voice: CatalogVoiceInfo, settings: inout FasihSettings, announcing: Bool = true) {
        if VoicePackFile.isSafeName(voice.key) {
            try? FileManager.default.removeItem(at: FasihPaths.shared.catalogVoices.appendingPathComponent(voice.key))
        }
        if settings.secondaryVoice == voice.voiceName { settings.secondaryVoice = nil }
        refreshInstalled()
        revision += 1
        AVSpeechSynthesisProviderVoice.updateSpeechVoices()
        if announcing { announce(String(localized: "\(voice.voiceName) was deleted.")) }
    }

    // MARK: - voice files (Fasih 2.1: Install a voice from a file, Save)

    /// Why a voice from a file cannot be installed beside the others: another voice has its name
    /// (the engine knows voices by name). The same voice (its id) is replaced instead.
    func nameConflict(for pack: VoicePack) -> Bool {
        let lower = pack.name.lowercased()
        return VoiceLibrary.shared.bundledVoices.contains { $0.name.lowercased() == lower }
            || installed.values.contains { $0.id != pack.id && $0.name.lowercased() == lower }
    }

    /// Installs a voice read from a file, replacing an installed voice with its id.
    func install(file c: VoicePackFile.Candidate, quality: VoiceQuality) async throws {
        let id = c.pack.id
        guard canStart(id) else { throw CocoaError(.fileWriteFileExists) }
        phases[id] = .installing
        do {
            // 2.2: a voice in German, Norwegian or Turkish needs its language: downloaded first when it is not installed
            if let language = LanguagePacks.language(for: c.languageName), !LanguagePacks.isInstalled(language) {
                try await installLanguage(language)
            }
            try await Task.detached(priority: .userInitiated) {
                try Self.installUnpacked(c.pack, quality: quality) { try VoicePackFile.unpack(c, into: $0) }
            }.value
        } catch {
            phases[id] = nil
            Diagnostics.log(.voices, "\(Diagnostics.voice(pack: c.pack)) from a file: failed, \(Diagnostics.failureCategory(error))")
            throw error
        }
        Diagnostics.log(.voices, "\(Diagnostics.voice(pack: c.pack)) installed from a file")
        phases[id] = nil
        refreshInstalled()
        revision += 1
        AVSpeechSynthesisProviderVoice.updateSpeechVoices()
        announce(String(localized: "\(c.pack.displayName) is ready to use."))
    }

    /// Only the app's own bundled voices and the user's Fasih packs can be exported.
    func exportable(_ voice: FasihVoice) -> VoicePack? {
        installed[voice.id] ?? VoicePackFile.bundledPack(voice)
    }

    func isLocal(_ pack: VoicePack) -> Bool {
        installed[pack.id] != nil || voices.contains { $0.bundled && $0.id == pack.id && $0.id != "bdl" }
    }

    /// Save a copy of a local voice, or download the original ZIP for a voice still in the store.
    func prepareSave(_ list: [VoicePack], format: VoicePackFile.ExportFormat) async throws -> [URL] {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-save-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        saving += 1
        defer { saving -= 1 }
        var out: [URL] = []
        do {
            for pack in list {
                try Task.checkCancellation()
                let bundled = voices.first { $0.bundled && $0.id == pack.id }.flatMap(VoicePackFile.bundledPack)
                let local = installed[pack.id] ?? bundled
                let name = VoicePackFile.fileName(for: local ?? pack, format: format)
                var file = folder.appendingPathComponent(name)
                if FileManager.default.fileExists(atPath: file.path) {
                    file = folder.appendingPathComponent(pack.id + "-" + name)
                }
                if let have = local {
                    let source = bundled == nil ? FasihPaths.shared.packs.appendingPathComponent(have.id)
                        : FasihPaths.shared.data.appendingPathComponent("voices").appendingPathComponent(have.name)
                    let write = Task.detached(priority: .userInitiated) { [file] in
                        try VoicePackFile.save(packFolder: source, pack: have, to: file, format: format, bundled: bundled != nil)
                    }
                    try await withTaskCancellationHandler {
                        try await write.value
                    } onCancel: {
                        write.cancel()
                    }
                } else {
                    guard format == .pack, !pack.dataUrl.isEmpty else { throw VoicePackFile.Problem.noVoice }
                    try await download(pack, to: file)
                }
                out.append(file)
            }
            try Task.checkCancellation()
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        return out
    }

    /// Downloads a voice's pack as it is published (a voice pack already), its progress on its row.
    private func download(_ pack: VoicePack, to file: URL) async throws {
        guard let url = URL(string: pack.dataUrl) else { throw ZipArchive.ZipError.damaged(pack.name) }
        let id = pack.id
        guard canStart(id) else { throw CocoaError(.fileWriteFileExists) }
        let progress = DownloadProgress(Downloader.Progress(total: Int64(pack.size)))
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-\(id)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let d = Downloader(items: [.init(key: "pack", url: url, md5Base64: pack.dataMd5, expectedSize: pack.size,
                                         sha256Hex: pack.dataSha256)], folder: work) { p in
            Task { @MainActor in progress.value = p }
        }
        phases[id] = .downloading(progress)
        downloads[id] = d
        defer {
            if downloads[id] === d { downloads[id] = nil; phases[id] = nil }
        }
        let files = try await d.run()
        guard downloads[id] === d else { throw Downloader.DownloadError.cancelled }
        try FileManager.default.moveItem(at: files["pack"]!, to: file)
    }

    /// Removes what Save prepared and the user did not keep.
    nonisolated static func discardSaved(_ files: [URL]) {
        for folder in Set(files.map { $0.deletingLastPathComponent() }) where folder.lastPathComponent.hasPrefix("fasih-save-") {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    private func announce(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }
}

/// How far a download is. Only what shows it (the voice's row) follows its changes, a few times
/// a second; the other rows and lists aren't drawn again.
@MainActor @Observable
final class DownloadProgress: Equatable {
    var value: Downloader.Progress
    init(_ value: Downloader.Progress) { self.value = value }
    nonisolated static func == (a: DownloadProgress, b: DownloadProgress) -> Bool { a === b }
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
    var displayName: String { (Locale.preferredLanguages.first ?? "").hasPrefix("ar") ? arabicName : name }
}

extension CatalogVoiceInfo {
    /// The language's name in the interface language.
    var languageDisplayName: String {
        languageCode.flatMap { Locale.current.localizedString(forLanguageCode: $0) } ?? languageName
    }
}
