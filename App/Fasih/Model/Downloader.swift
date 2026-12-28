import FasihKit
import Foundation
import Network
#if os(iOS)
import UIKit
#endif

/// Downloads files one after another with progress (size, speed, time elapsed and left), a
/// checksum check and a prompt cancel: the add-on's `_Downloader`. As in Fasih 2.23, a file with no
/// hash to check is refused, a secure link may not end on an insecure one, a file is at most 2 GB,
/// and it takes its place in the folder only once its hash matched (`DownloadSafety`).
///
/// A download survives what interrupts it on the way. When the connection drops, stalls, or the
/// server can't be reached, it tries again a little later; when the device has no network, it
/// waits for one. Either way it continues where it stopped (both voice servers accept byte
/// ranges), instead of failing and starting again from nothing. On Mac the
/// system doesn't nap the app or sleep while a voice downloads; on iPhone and iPad a download
/// that is still running when the app leaves the screen gets the time the system allows, then
/// pauses and continues when the app comes back.
final class Downloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    /// A file to download, and what it must hash to: its SHA-256 (hexadecimal) when the list gives one (Fasih 2.2),
    /// else its MD5 (base64).
    struct Item {
        let key: String
        let url: URL
        let md5Base64: String?
        let expectedSize: Int?
        var sha256Hex: String? = nil

        /// What the file must hash to: its SHA-256 and its MD5, those the list gives.
        var hashes: [DownloadSafety.Hash] { DownloadSafety.hashes(sha256Hex: sha256Hex, md5Base64: md5Base64) }
    }

    struct Progress: Equatable, Sendable {
        var received: Int64 = 0
        var total: Int64?
        var bytesPerSecond: Double = 0
        var elapsed: TimeInterval = 0
        /// The connection is lost: the download continues when the network is back.
        var waitingForNetwork = false
        var fraction: Double? { total.map { $0 > 0 ? min(1, Double(received) / Double($0)) : 0 } }
        var remaining: TimeInterval? {
            guard let total, bytesPerSecond > 1, !waitingForNetwork else { return nil }
            return Double(max(0, total - received)) / bytesPerSecond
        }
    }

    enum DownloadError: LocalizedError {
        /// `notTheFileListed` (3.0.1): all of it came, twice, and it is not the file the list describes (the list is older than
        /// the server's file): trying again does not help.
        case damaged, notTheFileListed, http(Int), cancelled
        var errorDescription: String? {
            switch self {
            case .damaged: return String(localized: "The downloaded file is damaged. Try downloading it again.")
            case .notTheFileListed:
                return String(localized: "The file on the server has changed. Try again after updating Fasih.")
            case .http(404), .http(410):
                return String(localized: "The file is no longer on the server. Try again after updating Fasih.")
            case .http(let c): return String(localized: "The server returned error \(c). Try again later.")
            case .cancelled: return String(localized: "The download was canceled.")
            }
        }
    }

    /// How long a transfer may receive nothing before it counts as interrupted (and continues).
    static let stallTimeout: TimeInterval = 45
    /// Interruptions in a row, without any progress between them, after which a download fails.
    static let maxAttempts = 8

    private var session: URLSession!
    private let items: [Item]
    private let folder: URL
    private let onProgress: @Sendable (Progress) -> Void
    private let lock = NSLock()
    // guarded by `lock`
    private var continuation: CheckedContinuation<URL, Error>?
    private var task: URLSessionDownloadTask?
    private var progress = Progress()
    private var doneBefore: Int64 = 0
    private var samples: [(Date, Int64)] = []
    private var lastReport = Date.distantPast
    private var cancelled = false
    /// A transfer paused because the system suspends the app (iPhone and iPad), and the data
    /// it continues from.
    private var pausing = false
    private var pausedResumeData: Data?
    private var start = Date()
    /// Whether the device has a network, to wait for one rather than count its absence as failures.
    private let network = NWPathMonitor()

    init(items: [Item], folder: URL, onProgress: @escaping @Sendable (Progress) -> Void) {
        self.items = items
        self.folder = folder
        self.onProgress = onProgress
        super.init()
    }

    /// Downloads every item; returns key -> local file.
    func run() async throws -> [String: URL] {
        // A session retains its delegate until invalidation. Create it only after preflight,
        // including when a caller cancelled or failed to create its destination folder.
        try checkCancelled()
        for item in items where item.hashes.isEmpty || !DownloadSafety.validSize(item.expectedSize) {
            throw DownloadError.notTheFileListed
        }
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = Self.stallTimeout
        // fails at once without a network: the download then waits for one itself (URLSession's
        // own waiting only ends when the network changes, not when a server is back)
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        start = Date()
        let known = items.compactMap(\.expectedSize)
        locked { progress.total = known.count == items.count ? Int64(known.reduce(0, +)) : nil }
        var out: [String: URL] = [:]
        let awake = KeepAwake()
        network.start(queue: DispatchQueue(label: "Fasih.Downloader.network"))
        defer {
            awake.end()
            network.cancel()
            session.invalidateAndCancel()
        }
        for item in items {
            let dest = folder.appendingPathComponent(item.key + ".zip")
            var checked = false
            while true {
                let tmp = try await transfer(item)
                // 2.23: the file takes its place only once its hash matched; a damaged one is removed
                defer { try? FileManager.default.removeItem(at: tmp) }
                let matches = try? DownloadSafety.matches(tmp, item.hashes, cancelled: { self.isCancelled || Task.isCancelled })
                try checkCancelled()
                if matches == true {
                    if FileManager.default.fileExists(atPath: dest.path) {
                        _ = try FileManager.default.replaceItemAt(dest, withItemAt: tmp)
                    } else {
                        try FileManager.default.moveItem(at: tmp, to: dest)
                    }
                    break
                }
                // a file damaged on the way: downloaded once more, from the start. A transfer cut short never comes this far
                // (URLSession fails it), so a second whole file that does not match is another file
                guard !checked else { throw DownloadError.notTheFileListed }
                checked = true
                locked { progress.received = doneBefore }
            }
            locked { doneBefore = progress.received }
            out[item.key] = dest
        }
        return out
    }

    /// One file, continued after each interruption until it arrives, fails for good or is canceled.
    private func transfer(_ item: Item) async throws -> URL {
        var resumeData: Data?
        var failures = 0
        var receivedAtFailure: Int64 = -1
        while true {
            try checkCancelled()
            do {
                let file = try await attempt(item.url, resumeData: resumeData)
                report(waiting: false, force: true)
                return file
            } catch {
                try checkCancelled()
                let received = locked { progress.received }
                // progress since the last interruption: a new run of attempts
                if received > receivedAtFailure { failures = 0 }
                receivedAtFailure = received
                if locked({ pausing }) {
                    // paused for the system: continues where it stopped when the app is back
                    resumeData = await pausedData(else: (error as? URLError)?.downloadTaskResumeData)
                    if resumeData == nil { locked { progress.received = doneBefore } }
                    try await waitUntilActive()
                    continue
                } else if Self.isTransient(error) {
                    // where the transfer stopped, when the server allows continuing from there
                    resumeData = (error as? URLError)?.downloadTaskResumeData
                    if !hasNetwork {
                        // no network: not a failure of the server; continues as soon as it's back
                        if resumeData == nil { locked { progress.received = doneBefore } }
                        report(waiting: true, force: true)
                        try await waitForNetwork()
                        continue
                    }
                    failures += 1
                    guard failures < Self.maxAttempts else { throw error }
                } else if resumeData != nil, case DownloadError.http = error {
                    // a continued transfer the server refused (its link expired): from the start
                    resumeData = nil
                    failures += 1
                    guard failures < Self.maxAttempts else { throw error }
                } else {
                    throw error
                }
                if resumeData == nil { locked { progress.received = doneBefore } }
                report(waiting: true, force: true)
                try await pause(after: failures)
            }
        }
    }

    /// Starts (or continues) a transfer and waits for its file.
    private func attempt(_ url: URL, resumeData: Data?) async throws -> URL {
        let t = resumeData.map { session.downloadTask(withResumeData: $0) } ?? session.downloadTask(with: url)
        let background = BackgroundTime { [weak self, weak t] in
            if let t { self?.pauseForBackground(t) }
        }
        defer { background.end() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<URL, Error>) in
                lock.lock()
                if cancelled {
                    lock.unlock()
                    c.resume(throwing: DownloadError.cancelled)
                    return
                }
                continuation = c
                task = t
                pausing = false
                pausedResumeData = nil
                samples.removeAll()
                lock.unlock()
                t.resume()
            }
        } onCancel: {
            self.cancel()
        }
    }

    /// A short wait before continuing, longer after each interruption in a row (1, 2, 4 … 30 s).
    /// It ends early when the download is canceled.
    private func pause(after failures: Int) async throws {
        let end = Date().addingTimeInterval(TimeInterval(min(30, 1 << max(0, failures - 1))))
        while Date() < end {
            try checkCancelled()
            try? await Task.sleep(for: .milliseconds(250))
        }
        try checkCancelled()
    }

    private var hasNetwork: Bool { network.currentPath.status == .satisfied }

    /// On iPhone and iPad, waits until the app is on screen again (its background time is over).
    private func waitUntilActive() async throws {
        #if os(iOS)
        while await MainActor.run(body: { UIApplication.shared.applicationState == .background }) {
            try checkCancelled()
            try? await Task.sleep(for: .milliseconds(500))
        }
        #endif
        try checkCancelled()
    }

    /// Waits until the device has a network again (or the download is canceled).
    private func waitForNetwork() async throws {
        while !hasNetwork {
            try checkCancelled()
            try? await Task.sleep(for: .milliseconds(500))
        }
        try checkCancelled()
    }

    private func checkCancelled() throws {
        if isCancelled || Task.isCancelled { throw DownloadError.cancelled }
    }

    /// Interruptions a download continues after: the network, a stalled or busy server.
    static func isTransient(_ error: Error) -> Bool {
        if case DownloadError.http(let code) = error { return code == 408 || code == 429 || code >= 500 }
        guard let e = error as? URLError else { return false }
        switch e.code {
        case .timedOut, .networkConnectionLost, .notConnectedToInternet, .cannotConnectToHost,
             .cannotFindHost, .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff,
             .callIsActive, .secureConnectionFailed, .cannotLoadFromNetwork,
             .backgroundSessionWasDisconnected, .resourceUnavailable:
            return true
        default:
            return false
        }
    }

    var isCancelled: Bool { locked { cancelled } }

    func cancel() {
        let (t, c) = locked { () -> (URLSessionDownloadTask?, CheckedContinuation<URL, Error>?) in
            cancelled = true
            defer { continuation = nil }
            return (task, continuation)
        }
        t?.cancel()
        c?.resume(throwing: DownloadError.cancelled)   // the window closes at once
    }

    /// The system is about to suspend the app (iPhone and iPad): the transfer stops where it is,
    /// and continues from there when the app runs again.
    private func pauseForBackground(_ t: URLSessionDownloadTask) {
        let current = locked {
            guard task === t, continuation != nil, !cancelled else { return false }
            pausing = true
            return true
        }
        guard current else { return }
        t.cancel(byProducingResumeData: { [weak self, weak t] data in
            guard let self, let t else { return }
            self.locked {
                if self.task === t && self.pausing { self.pausedResumeData = data }
            }
        })
    }

    /// The data a paused transfer continues from, which comes with its cancellation.
    private func pausedData(else fallback: Data?) async -> Data? {
        for _ in 0..<20 {
            if locked({ pausedResumeData }) != nil { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return locked { () -> Data? in
            defer { pausing = false; pausedResumeData = nil }
            return pausedResumeData ?? fallback
        }
    }

    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    /// Sends the progress, at most a few times a second (each report redraws the voice's row and
    /// updates what VoiceOver reads), and always when the download waits or continues.
    private func report(waiting: Bool? = nil, force: Bool = false) {
        let now = Date()
        let p = locked { () -> Progress? in
            if let waiting { progress.waitingForNetwork = waiting }
            progress.elapsed = now.timeIntervalSince(start)
            guard force || now.timeIntervalSince(lastReport) >= 0.25 else { return nil }
            lastReport = now
            return progress
        }
        if let p { onProgress(p) }
    }

    // MARK: URLSessionDownloadDelegate

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didResumeAtOffset fileOffset: Int64,
                    expectedTotalBytes: Int64) {
        guard locked({ task === downloadTask && continuation != nil }) else { return }
        locked { progress.received = doneBefore + fileOffset }
        report(waiting: false, force: true)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard locked({ task === downloadTask && continuation != nil }) else { return }
        // 2.23: a file is at most 2 GB, whatever the server says or sends
        if totalBytesWritten > DownloadSafety.maxDownload || totalBytesExpectedToWrite > DownloadSafety.maxDownload {
            fail(downloadTask, DownloadError.damaged)
            return
        }
        let now = Date()
        let wasWaiting = locked { () -> Bool in
            progress.received = doneBefore + totalBytesWritten
            if progress.total == nil && totalBytesExpectedToWrite > 0 && items.count == 1 { progress.total = totalBytesExpectedToWrite }
            samples.append((now, progress.received))
            while samples.count > 2, now.timeIntervalSince(samples[0].0) > 3 { samples.removeFirst() }
            if let first = samples.first, now > first.0 {
                progress.bytesPerSecond = Double(progress.received - first.1) / now.timeIntervalSince(first.0)
            }
            return progress.waitingForNetwork
        }
        report(waiting: false, force: wasWaiting)
    }

    func urlSession(_ session: URLSession, taskIsWaitingForConnectivity task: URLSessionTask) {
        guard locked({ self.task === task && continuation != nil }) else { return }
        report(waiting: true, force: true)
    }

    /// 2.23: a secure link may not be redirected to an insecure one.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        if DownloadSafety.allowsRedirect(from: task.originalRequest?.url, to: request.url) {
            completionHandler(request)
        } else {
            fail(task, DownloadError.damaged)
            completionHandler(nil)
        }
    }

    // A cancelled task can finish after another item has started. Only the matching
    // task may take its continuation, and only one delegate callback may take it.
    private func takeContinuation(for completed: URLSessionTask) -> CheckedContinuation<URL, Error>? {
        locked {
            guard task === completed else { return nil }
            defer { continuation = nil }
            return continuation
        }
    }

    /// Ends the current transfer with an error of the download's own (an insecure redirect, a file over the cap).
    private func fail(_ failing: URLSessionTask, _ error: Error) {
        let c = takeContinuation(for: failing)
        failing.cancel()
        c?.resume(throwing: error)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // the file is deleted when this returns: keep it
        let keep = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-download-" + UUID().uuidString)
        // nothing waits for a file of a transfer that was canceled or failed: the system deletes it
        guard let c = takeContinuation(for: downloadTask) else { return }
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            c.resume(throwing: DownloadError.http(http.statusCode))
            return
        }
        // 2.23: where the transfer ended, after any redirect, is still secure
        guard DownloadSafety.allowsRedirect(from: downloadTask.originalRequest?.url, to: downloadTask.response?.url) else {
            c.resume(throwing: DownloadError.damaged)
            return
        }
        do {
            try FileManager.default.moveItem(at: location, to: keep)
            c.resume(returning: keep)
        } catch {
            c.resume(throwing: error)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        takeContinuation(for: task)?.resume(throwing: error)
    }
}

/// While voices download on Mac, the system neither naps the app nor sleeps.
private final class KeepAwake: @unchecked Sendable {
    #if os(macOS)
    private let activity = ProcessInfo.processInfo.beginActivity(
        options: [.userInitiated, .idleSystemSleepDisabled], reason: "Downloading voices")
    #endif

    func end() {
        #if os(macOS)
        ProcessInfo.processInfo.endActivity(activity)
        #endif
    }
}

/// On iPhone and iPad, a transfer keeps running for a while after the app leaves the screen;
/// `expiring` is called just before the system suspends the app. (Nothing to do on Mac.)
private final class BackgroundTime: @unchecked Sendable {
    #if os(iOS)
    private var id = UIBackgroundTaskIdentifier.invalid
    private var ended = false
    #endif

    init(expiring: @escaping @Sendable () -> Void) {
        #if os(iOS)
        DispatchQueue.main.async { [self] in
            guard !ended else { return }
            id = UIApplication.shared.beginBackgroundTask(withName: "Downloading voices") { [self] in
                expiring()
                finish()
            }
            #if DEBUG
            // development builds: the system's end of background time, after this many seconds in
            // the background (the simulator doesn't end it), to test pausing and continuing
            let limit = UserDefaults.standard.integer(forKey: "FasihSimulatedBackgroundTime")
            if limit > 0 { simulateExpiry(after: limit, expiring: expiring) }
            #endif
        }
        #endif
    }

    #if os(iOS) && DEBUG
    private func simulateExpiry(after limit: Int, background seconds: Int = 0, expiring: @escaping @Sendable () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [self] in
            guard !ended else { return }
            let inBackground = UIApplication.shared.applicationState == .background
            let total = inBackground ? seconds + 1 : 0
            if total >= limit {
                expiring()
                finish()
            } else {
                simulateExpiry(after: limit, background: total, expiring: expiring)
            }
        }
    }
    #endif

    func end() {
        #if os(iOS)
        DispatchQueue.main.async { [self] in finish() }
        #endif
    }

    #if os(iOS)
    private func finish() {
        ended = true
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
    #endif
}
