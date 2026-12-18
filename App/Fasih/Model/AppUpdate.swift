import FasihKit
import Foundation
import Observation

/// A newer Fasih on the App Store, offered in an alert with Update and Not Now (`AppStoreRelease.offer`): asked of the
/// App Store at most once a day while Fasih is open, after its launch sheets; offered once the version has been out a
/// day, if this device's system can run it; Not Now holds a week for that version.
///
/// The request goes to Apple's public lookup, with only Fasih's identifier and the device's region.
@MainActor @Observable
final class AppUpdateModel {
    /// The update offered now (the alert is up while it is set).
    private(set) var offer: AppStoreRelease?
    private var checking = false
    private static let checkedKey = "appStoreChecked"
    private static let notNowKey = "appStoreNotNow"
    #if os(macOS)
    private static let isMac = true
    #else
    private static let isMac = false
    #endif

    /// Asks the App Store, unless it was asked today.
    func check() async {
        let defaults = UserDefaults.standard
        // development: the alert for this version, without asking (`-FasihFakeStoreVersion 2.3`)
        if let fake = defaults.string(forKey: "FasihFakeStoreVersion") {
            if offer == nil, LaunchSheet.isVersion(fake, newerThan: Diagnostics.appVersion) {
                offer = AppStoreRelease(version: fake, trackID: 6839130639)
            }
            return
        }
        // UI tests and the development checks open straight to the app
        guard !defaults.bool(forKey: "FasihSkipLaunchSheets"), !checking, offer == nil else { return }
        if let last = defaults.object(forKey: Self.checkedKey) as? Date, Date().timeIntervalSince(last) < 20 * 3600 { return }
        checking = true
        defer { checking = false }
        do {
            let release = try await AppStoreRelease.fetch(bundleID: Bundle.main.bundleIdentifier ?? "com.abdulmajeedalmarzoqi.fasih",
                                                          country: Locale.current.region?.identifier, mac: Self.isMac)
            defaults.set(Date(), forKey: Self.checkedKey)
            let notNow = (defaults.dictionary(forKey: Self.notNowKey) as? [String: Double] ?? [:])
                .mapValues { Date(timeIntervalSince1970: $0) }
            offer = AppStoreRelease.offer(release, installed: Diagnostics.appVersion, osVersion: Self.osVersion,
                                          now: Date(), notNow: notNow)
            Diagnostics.log(.app, "app store: \(release?.version ?? "not listed")\(offer == nil ? "" : ", offered")")
        } catch {
            // asked again the next time Fasih is opened
            Diagnostics.log(.app, "app store check: \(Diagnostics.failureCategory(error))")
        }
    }

    /// Update: the App Store page to open.
    func update() -> URL? {
        defer { offer = nil }
        return offer.map { AppStoreRelease.storeURL(trackID: $0.trackID, mac: Self.isMac) }
    }

    /// Not Now: not offered again for a week (a later version is).
    func notNow() {
        guard let offer else { return }
        UserDefaults.standard.set([offer.version: Date().timeIntervalSince1970], forKey: Self.notNowKey)
        self.offer = nil
    }

    /// The alert went away some other way: offered again the next time Fasih asks.
    func dismiss() { offer = nil }

    private static var osVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }
}
