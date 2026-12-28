import CryptoKit
import Foundation

/// What Fasih 2.23 asks of every voice, language and model download (fasihVoices.py `_Downloader`, ca5cf03): a file
/// with no hash to check is refused, a secure link may not end on an insecure one, a file is at most 2 GB, and the
/// downloaded file takes its place only once its hash matched.
public enum DownloadSafety {
    /// MAX_DOWNLOAD: more than any voice, language or model.
    public static let maxDownload: Int64 = 2 << 30

    /// A server may omit the size. Reject out-of-range metadata before summing sizes or
    /// estimating disk space, and enforce the same bound when reading the completed file.
    public static func validSize(_ bytes: Int?) -> Bool {
        guard let bytes else { return true }
        return bytes >= 0 && Int64(bytes) <= maxDownload
    }

    /// A hash the downloaded file must have.
    public enum Hash: Equatable, Sendable {
        /// SHA-256 in lowercase hexadecimal (Fasih's own lists).
        case sha256(String)
        /// MD5 as RHVoice's catalogue gives it, in base64 (nil when it is not base64: it never matches).
        case md5(Data?)
    }

    /// The hashes a file is checked against: each one its list gives (when it gives a SHA-256 and an MD5, both must
    /// match). Empty when it gives none, and such a file is refused.
    public static func hashes(sha256Hex: String?, md5Base64: String?) -> [Hash] {
        var out: [Hash] = []
        if let s = sha256Hex, !s.isEmpty { out.append(.sha256(s.lowercased())) }
        if let m = md5Base64, !m.isEmpty { out.append(.md5(Data(base64Encoded: m))) }
        return out
    }

    /// Whether the file has every one of the hashes (never for no hash at all).
    public static func matches(_ file: URL, _ hashes: [Hash], cancelled: () -> Bool = { false }) throws -> Bool {
        guard !hashes.isEmpty else { return false }
        if cancelled() { throw CancellationError() }
        let h = try FileHandle(forReadingFrom: file)
        defer { try? h.close() }
        guard try h.seekToEnd() <= UInt64(maxDownload) else { return false }
        try h.seek(toOffset: 0)
        var sha = SHA256(), md5 = Insecure.MD5()
        var bytes: Int64 = 0
        while let chunk = try h.read(upToCount: 1 << 20), !chunk.isEmpty {
            if cancelled() { throw CancellationError() }
            bytes += Int64(chunk.count)
            guard bytes <= maxDownload else { return false }
            sha.update(data: chunk)
            md5.update(data: chunk)
        }
        let shaHex = sha.finalize().map { String(format: "%02x", $0) }.joined(), md5Digest = Data(md5.finalize())
        return hashes.allSatisfy { hash in
            switch hash {
            case .sha256(let want): return want == shaHex
            case .md5(let want): return want == md5Digest
            }
        }
    }

    /// Whether a link may lead to another: a secure (https) link may not end on an insecure one.
    public static func allowsRedirect(from original: URL?, to next: URL?) -> Bool {
        guard original?.scheme?.lowercased() == "https" else { return true }
        return next?.scheme?.lowercased() == "https"
    }
}
