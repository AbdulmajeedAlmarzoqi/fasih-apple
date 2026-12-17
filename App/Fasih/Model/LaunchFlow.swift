import FasihKit
import Foundation
import Observation

/// The sheets Fasih shows when it opens, one at a time: the welcome on the very first launch, What's New after an
/// update, then Help Improve Fasih once (`LaunchSheet.plan`). Each is shown once: the version that showed its welcome
/// or What's New, and the answer to Help Improve Fasih, are kept in the app's preferences.
///
/// An earlier install is told from what earlier versions left (settings, voices, preferences), read before this launch
/// writes anything, so people updating from a version without these sheets see What's New, not the welcome.
@MainActor @Observable
final class LaunchFlow {
    static let versionKey = "launchSheetsVersion"
    static let helpImproveKey = "helpImproveAnswered"

    /// The sheet on screen.
    var sheet: LaunchSheet?
    /// The sheet shown last, remembered as seen once it is gone.
    private var shown: LaunchSheet?
    /// The window the sheets are shown in: the first one open (on Mac and iPad, a launch may open several).
    private(set) var host: UUID?
    /// The sheets still to show this launch.
    private(set) var pending: [LaunchSheet]
    /// No sheet is left to show (the automatic voice update check waits for this).
    var isDone: Bool { sheet == nil && pending.isEmpty }
    let currentVersion: String

    /// What's New: its notes, for the launch sheet and the What's New command.
    let whatsNew: WhatsNewModel

    init() {
        let defaults = UserDefaults.standard
        currentVersion = Diagnostics.appVersion
        whatsNew = WhatsNewModel(version: defaults.string(forKey: "FasihWhatsNewVersion") ?? Diagnostics.appVersion)
        let args = ProcessInfo.processInfo.arguments
        // UI tests, the development checks and screenshots open straight to the app
        if defaults.bool(forKey: "FasihSkipLaunchSheets") || args.contains("-FasihSelfTest") || args.contains("-FasihAXDump") {
            pending = []
            return
        }
        let last = defaults.string(forKey: Self.versionKey)
        pending = LaunchSheet.plan(lastVersion: last, currentVersion: currentVersion,
                                   existingInstall: last != nil || Self.hasEarlierInstall(),
                                   helpImproveAnswered: defaults.bool(forKey: Self.helpImproveKey),
                                   diagnosticsOn: SettingsStore.shared.current.detailedDiagnostics)
        // an older version installed over a newer one: its What's New is not shown later
        if let last, LaunchSheet.isVersion(last, newerThan: currentVersion) {
            defaults.set(currentVersion, forKey: Self.versionKey)
        }
        Diagnostics.log(.app, "launch: \(pending.isEmpty ? "no sheets" : pending.map(\.rawValue).joined(separator: ", "))")
    }

    /// Whether Fasih was used on this device before this launch: its settings or dictionary, voices it installed, or
    /// preferences an earlier version kept.
    static func hasEarlierInstall() -> Bool {
        let defaults = UserDefaults.standard
        let keys = ["registeredInstallation", "windowDiacritizer", "windowKeepMarks", "windowDiacritizerMovedToRawiBarq",
                    "iCloudVoiceSync", "trainerAuthor", versionKey, helpImproveKey]
        if keys.contains(where: { defaults.object(forKey: $0) != nil }) { return true }
        let fm = FileManager.default
        let paths = FasihPaths.shared
        let support = paths.supportDirectory
        if ["settings.json", "user-dic.json"].contains(where: { fm.fileExists(atPath: support.appendingPathComponent($0).path) }) {
            return true
        }
        for folder in ["Packs", "RHVoice", "Neural", "Languages"] {
            let items = (try? fm.contentsOfDirectory(atPath: support.appendingPathComponent(folder).path)) ?? []
            if items.contains(where: { !$0.hasPrefix(".") }) { return true }
        }
        return false
    }

    /// A window opened: it shows the sheets unless another one does.
    func claimHost(_ window: UUID) {
        if host == nil { host = window }
    }

    /// A window closed: the next window to open shows the sheets.
    func releaseHost(_ window: UUID) {
        if host == window { host = nil }
    }

    /// Shows the first sheet, a moment after the window appears.
    func start() async {
        guard sheet == nil, !pending.isEmpty else { return }
        try? await Task.sleep(for: .milliseconds(600))
        showNext()
    }

    /// The sheet on screen was answered: it is closed, and the next one follows.
    func finish() {
        sheet = nil
    }

    /// Called once the sheet is gone (answered, or swiped away): it is remembered as seen, and the next one is shown.
    func dismissed() {
        guard let shown else { return }
        self.shown = nil
        let defaults = UserDefaults.standard
        switch shown {
        case .welcome, .whatsNew: defaults.set(currentVersion, forKey: Self.versionKey)
        case .helpImprove: defaults.set(true, forKey: Self.helpImproveKey)
        }
        Task {
            // after the sheet's closing animation
            try? await Task.sleep(for: .milliseconds(450))
            showNext()
        }
    }

    private func showNext() {
        guard sheet == nil, !pending.isEmpty else { return }
        var next = pending.removeFirst()
        // diagnostics turned on meanwhile (Settings, or a development launch): not asked
        if next == .helpImprove && SettingsStore.shared.current.detailedDiagnostics {
            UserDefaults.standard.set(true, forKey: Self.helpImproveKey)
            guard !pending.isEmpty else { return }
            next = pending.removeFirst()
        }
        if next == .whatsNew { Task { await whatsNew.load() } }
        shown = next
        sheet = next
    }
}

/// What's New in this version: the notes of its release on GitHub, in the app's language; the last notes fetched when
/// GitHub can't be reached; else the notes bundled with the app (`Resources/WhatsNew.md`).
///
/// This is the only request Fasih makes for itself besides voice downloads and checks: GitHub's public API, without an
/// account, cookies or anything stored by the request; asked when What's New is shown.
@MainActor @Observable
final class WhatsNewModel {
    enum State: Equatable {
        case loading
        case loaded(ReleaseNotes)
        case unavailable
    }

    private(set) var state = State.loading
    /// The version whose notes are shown ("2.2").
    let version: String
    private var loading = false

    init(version: String) {
        self.version = version
    }

    /// The app's language: Arabic, or English.
    static var language: String { ReleaseNotes.baseLanguage(Bundle.main.preferredLocalizations.first ?? "en") }

    private struct Cached: Codable {
        var version: String
        var body: String
        var fetched: Date
    }

    private static var cacheURL: URL {
        (FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("WhatsNew.json")
    }

    /// Loads the notes: the cached ones of this version at once (refreshed quietly), else from GitHub with a short
    /// timeout, else the bundled ones.
    func load() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        let language = Self.language
        if let cached = Self.readCache(), cached.version == version, let notes = ReleaseNotes.parse(cached.body, language: language) {
            state = .loaded(notes)
            if Date().timeIntervalSince(cached.fetched) > 3600 { _ = try? await fetch() }
            return
        }
        if case .loaded = state {} else { state = .loading }
        do {
            let body = try await fetch()
            if let notes = ReleaseNotes.parse(body, language: language) {
                state = .loaded(notes)
                return
            }
        } catch {
            Diagnostics.log(.app, "what's new \(version): \(Diagnostics.failureCategory(error)); bundled notes shown")
        }
        if let notes = bundledNotes(language: language) {
            state = .loaded(notes)
        } else {
            state = .unavailable
        }
    }

    /// The release's body from GitHub, kept for next time.
    private func fetch() async throws -> String {
        let body = try await ReleaseNotes.fetchBody(version: version, timeout: 6)
        if let data = try? JSONEncoder().encode(Cached(version: version, body: body, fetched: Date())) {
            try? data.write(to: Self.cacheURL, options: .atomic)
        }
        return body
    }

    private static func readCache() -> Cached? {
        (try? Data(contentsOf: cacheURL)).flatMap { try? JSONDecoder().decode(Cached.self, from: $0) }
    }

    /// The notes bundled with this version: only when written for it (`<!-- version: 2.2 -->`), so a later version
    /// never shows an earlier one's notes as its own.
    func bundledNotes(language: String) -> ReleaseNotes? {
        guard let url = Bundle.main.url(forResource: "WhatsNew", withExtension: "md"),
              let body = try? String(contentsOf: url, encoding: .utf8),
              body.contains("<!-- version: \(version) -->") else { return nil }
        return ReleaseNotes.parse(body, language: language)
    }
}
