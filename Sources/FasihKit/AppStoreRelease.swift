import Foundation

/// Fasih's latest version on the App Store, from Apple's public lookup, and whether to offer it: only a newer version
/// than the one installed, that this device's system can run, out for a day (so the App Store has it everywhere), and
/// not again for a week after Not Now.
public struct AppStoreRelease: Codable, Equatable, Sendable {
    public var version: String
    /// The app's App Store identifier, for its page.
    public var trackID: Int
    public var minimumOSVersion: String?
    public var released: Date?

    public init(version: String, trackID: Int, minimumOSVersion: String? = nil, released: Date? = nil) {
        self.version = version
        self.trackID = trackID
        self.minimumOSVersion = minimumOSVersion
        self.released = released
    }

    /// How long a new version is out before it is offered.
    public static let settleTime: TimeInterval = 24 * 3600
    /// How long Not Now holds for that version.
    public static let remindAfter: TimeInterval = 7 * 24 * 3600

    // MARK: - offering

    /// The update to offer, if any. `notNow`: when Not Now was chosen, by version.
    public static func offer(_ release: AppStoreRelease?, installed: String, osVersion: String, now: Date,
                             notNow: [String: Date]) -> AppStoreRelease? {
        guard let release, LaunchSheet.isVersion(release.version, newerThan: installed) else { return nil }
        if let minimum = release.minimumOSVersion, LaunchSheet.isVersion(minimum, newerThan: osVersion) { return nil }
        if let released = release.released, now.timeIntervalSince(released) < settleTime { return nil }
        if let asked = notNow[release.version], now.timeIntervalSince(asked) < remindAfter { return nil }
        return release
    }

    // MARK: - the lookup

    /// Apple's public lookup of an app by its bundle, in a region's store (two letters, "sa"); the Mac app's listing on
    /// Mac: an app sold once for every device (Fasih) has one for each platform, and only `desktopSoftware` answers with the
    /// Mac's (`macSoftware` answers with the iPhone's, whose version may be out before the Mac's).
    public static func lookupURL(bundleID: String, country: String?, mac: Bool) -> URL {
        var components = URLComponents(string: "https://itunes.apple.com/lookup")!
        var query = [URLQueryItem(name: "bundleId", value: bundleID)]
        if mac { query.append(URLQueryItem(name: "entity", value: "desktopSoftware")) }
        if let country, country.count == 2, country.allSatisfy(\.isLetter) {
            query.append(URLQueryItem(name: "country", value: country.lowercased()))
        }
        components.queryItems = query
        return components.url!
    }

    /// The release a lookup found for this app on its own platform, or nil: never the other platform's, whose version this
    /// device's App Store may not have yet. A Mac listing says so by its kind (an app for Mac alone), or by the devices it
    /// supports (an app sold once for every device, whose listings are all "software").
    public static func parse(_ data: Data, bundleID: String, mac: Bool) -> AppStoreRelease? {
        struct Response: Decodable { var results: [Result] }
        struct Result: Decodable {
            var version: String?
            var trackId: Int?
            var bundleId: String?
            var kind: String?
            var minimumOsVersion: String?
            var currentVersionReleaseDate: String?
            var supportedDevices: [String]?

            var isForMac: Bool {
                if kind == "mac-software" { return true }
                guard let supportedDevices, !supportedDevices.isEmpty else { return false }
                return supportedDevices.allSatisfy { $0.hasPrefix("MacDesktop") }
            }
        }
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else { return nil }
        guard let result = response.results.first(where: { ($0.bundleId == nil || $0.bundleId == bundleID) && $0.isForMac == mac }),
              let version = result.version, let trackID = result.trackId else { return nil }
        let released = result.currentVersionReleaseDate.flatMap { ISO8601DateFormatter().date(from: $0) }
        return AppStoreRelease(version: version, trackID: trackID, minimumOSVersion: result.minimumOsVersion, released: released)
    }

    /// The app's page in the App Store app.
    public static func storeURL(trackID: Int, mac: Bool) -> URL {
        URL(string: "\(mac ? "macappstore" : "itms-apps")://apps.apple.com/app/id\(trackID)")!
    }

    /// Asks the lookup: no account, no cookies, nothing stored, a short timeout; the request says only which app and
    /// which region's store.
    public static func fetch(bundleID: String, country: String?, mac: Bool, timeout: TimeInterval = 10) async throws
        -> AppStoreRelease? {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout * 2
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: lookupURL(bundleID: bundleID, country: country, mac: mac))
        request.setValue("Fasih", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw ReleaseNotes.FetchError.badResponse(status) }
        return parse(data, bundleID: bundleID, mac: mac)
    }
}
