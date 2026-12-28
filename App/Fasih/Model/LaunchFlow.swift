import FasihKit
import Foundation
import Network
import Observation

/// The sheets Fasih shows when it opens, one at a time: the welcome on the very first launch, What's New after an
/// update, then Help Improve Fasih once (`LaunchSheet.plan`). Each is shown once: the version that showed its welcome
/// or What's New, and the answer to Help Improve Fasih, are kept in the app's preferences.
///
/// What's New is shown only with its notes from GitHub: if they can't be fetched (no connection), it waits for the
/// connection or the next time Fasih is opened; if the version has none, it isn't shown.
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
    /// What's New after an update, put off until its notes can be fetched.
    private var whatsNewPutOff = false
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
        for folder in ["Packs", "RHVoice", "Neural", "Phonon", "TinyVoca", "Languages"] {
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

    /// Shows the first sheet, a moment after the window appears; What's New once its notes are here. Whether this
    /// version has notes (for the What's New command) is asked in any case.
    func start() async {
        whatsNew.onReconnect = { [weak self] in Task { await self?.showPutOffWhatsNew() } }
        guard sheet == nil, !pending.isEmpty else {
            Task { await whatsNew.load() }
            return
        }
        if pending.contains(.whatsNew) {
            async let pause: Void = Task.sleep(for: .milliseconds(600))
            await whatsNew.load()
            try? await pause
        } else {
            Task { await whatsNew.load() }
            try? await Task.sleep(for: .milliseconds(600))
        }
        showNext()
    }

    /// What's New put off for want of a connection: shown once its notes can be fetched (the connection back, or
    /// Fasih opened again), if nothing else is on screen.
    func showPutOffWhatsNew() async {
        guard whatsNewPutOff, isDone else { return }
        await whatsNew.load()
        guard whatsNewPutOff, isDone else { return }
        switch whatsNew.state {
        case .loaded:
            whatsNewPutOff = false
            pending = [.whatsNew]
            showNext()
        case .unavailable(.notPublished):
            whatsNewPutOff = false
            UserDefaults.standard.set(currentVersion, forKey: Self.versionKey)
        default:
            break
        }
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
        while sheet == nil, !pending.isEmpty {
            let next = pending.removeFirst()
            // diagnostics turned on meanwhile (Settings, or a development launch): not asked
            if next == .helpImprove && SettingsStore.shared.current.detailedDiagnostics {
                UserDefaults.standard.set(true, forKey: Self.helpImproveKey)
                continue
            }
            if next == .whatsNew {
                switch whatsNew.state {
                case .loaded:
                    break
                case .unavailable(.notPublished):
                    // this version has no notes: nothing to show, now or later
                    UserDefaults.standard.set(currentVersion, forKey: Self.versionKey)
                    continue
                default:
                    // no connection: shown later, with its notes
                    whatsNewPutOff = true
                    continue
                }
            }
            shown = next
            sheet = next
        }
    }
}

/// What's New in this version: the notes of its release on GitHub, in the app's language, fetched each time Fasih is
/// opened and never kept on the device. Never another version's notes. Without a connection What's New says so (and
/// loads by itself once the connection is back); a version with no notes doesn't offer What's New at all.
///
/// The request goes to GitHub's public API, without an account, cookies or anything stored by it.
@MainActor @Observable
final class WhatsNewModel {
    enum State: Equatable {
        case idle
        case loading
        case loaded(ReleaseNotes)
        case unavailable(ReleaseNotes.Unavailable)
    }

    private(set) var state = State.idle
    /// Whether this version has notes, as last found (nil: not known yet).
    private(set) var published: Bool?
    /// What's New is offered (Settings, the Help menu) unless this version is known to have no notes.
    var isOffered: Bool { published != false }
    /// The version whose notes are shown ("2.2").
    let version: String
    /// Called when the connection comes back after the notes couldn't be fetched.
    var onReconnect: (() -> Void)?
    private var loading = false
    private let monitor = NWPathMonitor()
    private static let publishedKey = "whatsNewPublished"

    init(version: String) {
        self.version = version
        published = (UserDefaults.standard.dictionary(forKey: Self.publishedKey) as? [String: Bool])?[version]
        monitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in self?.reconnected() }
        }
        monitor.start(queue: DispatchQueue(label: "Fasih.WhatsNew.connection", qos: .utility))
    }

    /// GitHub's API; in development builds another server can stand in (`-FasihWhatsNewHost 127.0.0.1:9`, which
    /// refuses the connection, shows What's New without one).
    private static var host: String {
        #if DEBUG
        if let host = UserDefaults.standard.string(forKey: "FasihWhatsNewHost") { return host }
        #endif
        return ReleaseNotes.apiHost
    }

    /// The app’s language, including French since Fasih 3.2.
    static var language: String { ReleaseNotes.baseLanguage(Bundle.main.preferredLocalizations.first ?? "en") }

    /// Fetches this version's notes from GitHub (once they are here, they stay for this run).
    func load() async {
        if case .loaded = state { return }
        guard !loading else { return }
        loading = true
        defer { loading = false }
        state = .loading
        do {
            let body = try await ReleaseNotes.fetchBody(version: version, timeout: 8, host: Self.host)
            if let notes = ReleaseNotes.parse(body, language: Self.language) {
                state = .loaded(notes)
                remember(published: true)
            } else {
                state = .unavailable(.notPublished)
                remember(published: false)
            }
        } catch {
            let reason = ReleaseNotes.unavailable(error)
            state = .unavailable(reason)
            if reason == .notPublished { remember(published: false) }
            Diagnostics.log(.app, "what's new \(version): \(Diagnostics.failureCategory(error))")
        }
    }

    /// Kept for the next launch, so What's New isn't offered and then withdrawn while GitHub is asked again.
    private func remember(published: Bool) {
        self.published = published
        UserDefaults.standard.set([version: published], forKey: Self.publishedKey)
    }

    private func reconnected() {
        guard case .unavailable(let reason) = state, reason != .notPublished else { return }
        Task {
            await load()
            onReconnect?()
        }
    }
}
