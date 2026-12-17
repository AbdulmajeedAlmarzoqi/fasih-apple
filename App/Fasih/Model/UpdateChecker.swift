import FasihEngine
import FasihKit
import Foundation
import Observation
import SwiftUI

/// Checks for newer versions of the voice packs the user downloaded (voice data, which the app
/// downloads and installs itself), once a day automatically unless turned off. The app itself
/// is updated only through the App Store.
@MainActor @Observable
final class UpdateChecker {
    private(set) var checking = false
    private(set) var packUpdates: [VoicePack] = []
    private(set) var message: String?
    /// The update screen's "Update Voices" was chosen: the screen shows each voice's progress.
    private(set) var updating = false
    var showResult = false

    /// Once a day when the app starts.
    func checkAutomatically(model: AppModel) async {
        guard model.settings.checkForUpdatesAutomatically else { return }
        if let last = model.settings.lastUpdateCheck, Date().timeIntervalSince(last) < 86_400 { return }
        await check(model: model, manual: false)
    }

    func check(model: AppModel, manual: Bool) async {
        guard !checking, !updating else { return }
        checking = true
        defer { checking = false }
        await model.voiceStore.loadFasihCatalog()
        // 2.2: the language packs (German, Norwegian, Turkish) are brought up to date at once, in the background
        if model.voiceStore.catalogError == nil {
            let store = model.voiceStore
            Task { await store.updateLanguagePacks() }
        }
        packUpdates = model.voiceStore.updatesAvailable
        // a check that couldn't reach the list isn't a check: the next launch tries again instead of a day later
        if model.voiceStore.catalogError == nil { model.settings.lastUpdateCheck = Date() }
        if !packUpdates.isEmpty {
            if manual {
                message = nil
                showResult = true
            } else {
                // found by the daily check: said once, without a window over what the user is doing (Fasih 2.2); the
                // Voices tab shows how many, and each voice its update
                AccessibilityNotification.Announcement(packUpdates.count == 1
                    ? String(localized: "An update is available for \(packUpdates[0].displayName). It’s in Voices.")
                    : String(localized: "Updates are available for \(packUpdates.count) voices. They’re in Voices.")).post()
            }
        } else if manual {
            message = model.voiceStore.catalogError == nil
                ? String(localized: "Your voices are up to date.")
                : String(localized: "Fasih couldn’t check for voice updates. Check your internet connection and try again.")
            showResult = true
        }
    }

    /// Downloads every update; the screen stays open with their progress (the downloads go on
    /// if it is closed).
    func updatePacks(model: AppModel) {
        updating = true
        for p in packUpdates { model.voiceStore.install(p, quality: model.settings.engineQuality) }
    }

    /// The update screen was closed.
    func closed() {
        updating = false
        packUpdates = []
        message = nil
    }
}
