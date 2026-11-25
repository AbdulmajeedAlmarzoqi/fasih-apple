import CryptoKit
import Foundation

/// Downloads files one after another with progress (size, speed, time elapsed and left), a
/// checksum check and a prompt cancel: the add-on's `_Downloader`.
final class Downloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    struct Item { let key: String; let url: URL; let md5Base64: String?; let expectedSize: Int? }

    struct Progress: Equatable, Sendable {
        var received: Int64 = 0
        var total: Int64?
        var bytesPerSecond: Double = 0
        var elapsed: TimeInterval = 0
        var fraction: Double? { total.map { $0 > 0 ? min(1, Double(received) / Double($0)) : 0 } }
        var remaining: TimeInterval? {
            guard let total, bytesPerSecond > 1 else { return nil }
            return Double(total - received) / bytesPerSecond
        }
    }

    enum DownloadError: LocalizedError {
        case damaged, http(Int), cancelled
        var errorDescription: String? {
            switch self {
            case .damaged: return String(localized: "The downloaded file is damaged. Try downloading it again.")
            case .http(let c): return String(localized: "The server returned error \(c). Try again later.")
            case .cancelled: return String(localized: "The download was canceled.")
            }
        }
    }

    private var session: URLSession!
    private let items: [Item]
    private let folder: URL
    private let onProgress: @Sendable (Progress) -> Void
    private var continuation: CheckedContinuation<URL, Error>?
    private var task: URLSessionDownloadTask?
    private var progress = Progress()
    private var doneBefore: Int64 = 0
    private var start = Date()
    private var samples: [(Date, Int64)] = []
    private let lock = NSLock()
    private var cancelled = false

    init(items: [Item], folder: URL, onProgress: @escaping @Sendable (Progress) -> Void) {
        self.items = items
        self.folder = folder
        self.onProgress = onProgress
        super.init()
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20       // a stalled server ends the download
        config.waitsForConnectivity = false
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    /// Downloads every item; returns key -> local file.
    func run() async throws -> [String: URL] {
        start = Date()
        let known = items.compactMap(\.expectedSize)
        progress.total = known.count == items.count ? Int64(known.reduce(0, +)) : nil
        var out: [String: URL] = [:]
        defer { session.invalidateAndCancel() }
        for item in items {
            try Task.checkCancellation()
            if isCancelled { throw DownloadError.cancelled }
            let tmp = try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (c: CheckedContinuation<URL, Error>) in
                    lock.lock()
                    continuation = c
                    let t = session.downloadTask(with: item.url)
                    task = t
                    lock.unlock()
                    t.resume()
                }
            } onCancel: {
                self.cancel()
            }
            let dest = folder.appendingPathComponent(item.key + ".zip")
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: tmp, to: dest)
            if let md5 = item.md5Base64, let want = Data(base64Encoded: md5) {
                let got = try Self.md5(of: dest)
                guard got == want else { throw DownloadError.damaged }
            }
            doneBefore = progress.received
            out[item.key] = dest
        }
        return out
    }

    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }

    func cancel() {
        lock.lock()
        cancelled = true
        let t = task
        let c = continuation
        continuation = nil
        lock.unlock()
        t?.cancel()
        c?.resume(throwing: DownloadError.cancelled)   // the window closes at once
    }

    static func md5(of url: URL) throws -> Data {
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        var md5 = Insecure.MD5()
        while let chunk = try h.read(upToCount: 1 << 20), !chunk.isEmpty { md5.update(data: chunk) }
        return Data(md5.finalize())
    }

    // MARK: URLSessionDownloadDelegate

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let now = Date()
        progress.received = doneBefore + totalBytesWritten
        if progress.total == nil && totalBytesExpectedToWrite > 0 && items.count == 1 { progress.total = totalBytesExpectedToWrite }
        samples.append((now, progress.received))
        while samples.count > 2, now.timeIntervalSince(samples[0].0) > 3 { samples.removeFirst() }
        if let first = samples.first, now > first.0 {
            progress.bytesPerSecond = Double(progress.received - first.1) / now.timeIntervalSince(first.0)
        }
        progress.elapsed = now.timeIntervalSince(start)
        onProgress(progress)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // the file is deleted when this returns: keep it
        let keep = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        lock.lock()
        let c = continuation
        continuation = nil
        lock.unlock()
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            c?.resume(throwing: DownloadError.http(http.statusCode))
            return
        }
        do {
            try FileManager.default.moveItem(at: location, to: keep)
            c?.resume(returning: keep)
        } catch {
            c?.resume(throwing: error)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        lock.lock()
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume(throwing: error)
    }
}
