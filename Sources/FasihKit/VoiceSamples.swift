import CryptoKit
import Foundation

/// The sample of a voice published after this version of the app, played from the internet (`sampleUrl`, https
/// only) as the add-on's download window plays it (fasihVoices.py `_play_sample`): fetched once and kept. 2.23
/// (c834862): kept in the app's own caches under a name made from the whole link, and read only up to 8 MB (a sample
/// is a few hundred KB).
public enum VoiceSamples {
    /// MAX_SAMPLE.
    public static let maxSize = 8 << 20

    public enum Failure: Error, Equatable {
        case notSecure, http(Int), tooLarge, notAWAV
    }

    /// The app's own caches: the system may empty them, they are never backed up, and they are kept apart from the
    /// user's voices and settings (the App Group).
    public static var cacheFolder: URL {
        (FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("Samples", isDirectory: true)
    }

    /// Where a link's sample is kept: the first 16 hexadecimal digits of the link's SHA-256.
    public static func cacheFile(for url: URL, in folder: URL) -> URL {
        let hash = SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent(String(hash.prefix(16)) + ".wav")
    }

    /// The sample of `url`, from the caches or fetched into them: a WAV file (it starts with RIFF), at most 8 MB, over a
    /// secure connection to its end.
    public static func fetch(_ url: URL, cacheFolder folder: URL = cacheFolder, session: URLSession = .shared) async throws -> URL {
        guard url.scheme?.lowercased() == "https" else { throw Failure.notSecure }
        let fm = FileManager.default
        let cached = cacheFile(for: url, in: folder)
        if fm.fileExists(atPath: cached.path) { return cached }
        let (bytes, response) = try await session.bytes(for: URLRequest(url: url, timeoutInterval: 20))
        guard let http = response as? HTTPURLResponse else { throw Failure.http(0) }
        guard DownloadSafety.allowsRedirect(from: url, to: http.url) else { throw Failure.notSecure }
        guard http.statusCode == 200 else { throw Failure.http(http.statusCode) }
        if http.expectedContentLength > maxSize { throw Failure.tooLarge }
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
            if data.count > maxSize { throw Failure.tooLarge }
        }
        guard data.prefix(4) == Data("RIFF".utf8) else { throw Failure.notAWAV }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let part = cached.appendingPathExtension("part")
        try data.write(to: part)
        try? fm.removeItem(at: cached)
        try fm.moveItem(at: part, to: cached)
        return cached
    }

    /// Samples cached by versions before 2.23, in the App Group's own folder (Caches/fasih-sample-NAME), are removed.
    public static func removeOldCache(in folder: URL) {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix("fasih-sample-") {
            try? fm.removeItem(at: folder.appendingPathComponent(name))
        }
    }
}
