import FasihEngine
import FasihKit
import Foundation
import Observation

/// Check for updates (Tools > Fasih > Check for updates in NVDA): newer versions of the
/// voice packs the user downloaded, which the app installs itself, and, when this build
/// names the GitHub repository it is released from (Info.plist key `FasihReleasesRepository`),
/// a newer version of the app, with what changed. Once a day automatically, unless turned off;
/// beta versions only when asked for.
@MainActor @Observable
final class UpdateChecker {
    struct Release: Equatable, Identifiable {
        let version: String
        let name: String
        let notes: String
        let url: URL
        let prerelease: Bool
        var id: String { version }
    }

    private(set) var checking = false
    private(set) var appRelease: Release?
    private(set) var packUpdates: [VoicePack] = []
    private(set) var message: String?
    var showResult = false

    static var repository: String? {
        let r = Bundle.main.object(forInfoDictionaryKey: "FasihReleasesRepository") as? String
        return (r?.isEmpty ?? true) ? nil : r
    }

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    /// Once a day when the app starts.
    func checkAutomatically(model: AppModel) async {
        guard model.settings.checkForUpdatesAutomatically else { return }
        if let last = model.settings.lastUpdateCheck, Date().timeIntervalSince(last) < 86_400 { return }
        await check(model: model, manual: false)
    }

    func check(model: AppModel, manual: Bool) async {
        guard !checking else { return }
        checking = true
        defer { checking = false }
        await model.voiceStore.loadFasihCatalog()
        packUpdates = model.voiceStore.updatesAvailable
        appRelease = nil
        var failed = false
        if let repo = Self.repository {
            do {
                appRelease = try await latestRelease(repo: repo, includeBetas: model.settings.includeBetas)
                if let r = appRelease, !VoiceStore.newer(r.version, than: Self.currentVersion)
                    || (!manual && r.version == model.settings.skippedVersion) {
                    appRelease = nil
                }
            } catch {
                failed = true
            }
        }
        model.settings.lastUpdateCheck = Date()
        if appRelease != nil || !packUpdates.isEmpty {
            message = nil
            showResult = true
        } else if manual {
            message = failed ? String(localized: "Fasih could not reach GitHub. Check your connection and try again.")
                             : String(localized: "Fasih and your voices are up to date.")
            showResult = true
        }
    }

    private func latestRelease(repo: String, includeBetas: Bool) async throws -> Release? {
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)/releases?per_page=30")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.timeoutInterval = 15
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200,
              let list = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { throw URLError(.badServerResponse) }
        // anyone already running a beta is offered newer betas
        let onBeta = Self.currentVersion.lowercased().contains("beta") || Self.currentVersion.contains("-")
        for r in list {
            guard (r["draft"] as? Bool) != true, let tag = r["tag_name"] as? String else { continue }
            let pre = (r["prerelease"] as? Bool) ?? false
            if pre && !(includeBetas || onBeta) { continue }
            let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
            return Release(version: version, name: (r["name"] as? String) ?? tag, notes: (r["body"] as? String) ?? "",
                           url: URL(string: (r["html_url"] as? String) ?? "https://github.com/\(repo)/releases")!,
                           prerelease: pre)
        }
        return nil
    }

    func skip(_ release: Release, model: AppModel) {
        model.settings.skippedVersion = release.version
        appRelease = nil
    }

    func updatePacks(model: AppModel) {
        for p in packUpdates { model.voiceStore.install(p, quality: model.settings.quality) }
        packUpdates = []
    }
}
