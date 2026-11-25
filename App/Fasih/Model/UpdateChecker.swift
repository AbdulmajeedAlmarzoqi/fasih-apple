import FasihEngine
import FasihKit
import Foundation
import Observation

/// Checks for newer versions of the voice packs the user downloaded (voice data, which the app
/// downloads and installs itself), once a day automatically unless turned off. The app itself
/// is updated only through the App Store.
@MainActor @Observable
final class UpdateChecker {
    private(set) var checking = false
    private(set) var packUpdates: [VoicePack] = []
    private(set) var message: String?
    var showResult = false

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
        model.settings.lastUpdateCheck = Date()
        if !packUpdates.isEmpty {
            message = nil
            showResult = true
        } else if manual {
            message = model.voiceStore.catalogError == nil
                ? String(localized: "Your voices are up to date.")
                : String(localized: "Fasih couldn’t check for voice updates. Check your internet connection and try again.")
            showResult = true
        }
    }

    func updatePacks(model: AppModel) {
        for p in packUpdates { model.voiceStore.install(p, quality: model.settings.quality) }
        packUpdates = []
    }
}
