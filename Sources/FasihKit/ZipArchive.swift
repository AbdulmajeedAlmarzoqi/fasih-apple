import Compression
import Foundation

/// Reads ZIP archives (stored and deflated entries): Fasih's voice packs, RHVoice's
/// catalogue voices and Word (.docx) files. Apple's Compression framework decodes the
/// raw DEFLATE streams; nothing else is needed.
public struct ZipArchive {
    public struct Entry {
        public let path: String
        let method: UInt16
        let compressedSize: Int
        let size: Int
        let localHeaderOffset: Int
        public var isDirectory: Bool { path.hasSuffix("/") }
    }

    public enum ZipError: Error, LocalizedError {
        case notAZip, unsupported(String), damaged(String), unsafePath(String)
        public var errorDescription: String? {
            switch self {
            case .notAZip: return "The file is not a ZIP archive."
            case .unsupported(let p): return "Unsupported compression in \(p)."
            case .damaged(let p): return "The archive is damaged (\(p))."
            case .unsafePath(let p): return "The archive contains an unsafe path: \(p)."
            }
        }
    }

    private let data: Data
    public let entries: [Entry]

    public init(url: URL) throws {
        try self.init(data: Data(contentsOf: url, options: .mappedIfSafe))
    }

    public init(data: Data) throws {
        self.data = data
        entries = try Self.readDirectory(data)
    }

    private static func u16(_ d: Data, _ o: Int) -> UInt16 {
        UInt16(d[d.startIndex + o]) | UInt16(d[d.startIndex + o + 1]) << 8
    }
    private static func u32(_ d: Data, _ o: Int) -> UInt32 {
        UInt32(u16(d, o)) | UInt32(u16(d, o + 2)) << 16
    }

    private static func readDirectory(_ d: Data) throws -> [Entry] {
        guard d.count >= 22 else { throw ZipError.notAZip }
        // the end-of-central-directory record is within the last 64 KB + 22 bytes
        var eocd = -1
        var i = d.count - 22
        let lowest = max(0, d.count - 22 - 65535)
        while i >= lowest {
            if u32(d, i) == 0x06054b50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw ZipError.notAZip }
        let count = Int(u16(d, eocd + 10))
        var p = Int(u32(d, eocd + 16))
        var out: [Entry] = []
        for _ in 0..<count {
            guard p + 46 <= d.count, u32(d, p) == 0x02014b50 else { throw ZipError.damaged("central directory") }
            let method = u16(d, p + 10)
            let csize = Int(u32(d, p + 20)), size = Int(u32(d, p + 24))
            let nlen = Int(u16(d, p + 28)), xlen = Int(u16(d, p + 30)), clen = Int(u16(d, p + 32))
            let local = Int(u32(d, p + 42))
            guard p + 46 + nlen <= d.count else { throw ZipError.damaged("name") }
            let nameData = d.subdata(in: (d.startIndex + p + 46)..<(d.startIndex + p + 46 + nlen))
            let name = String(data: nameData, encoding: .utf8) ?? String(decoding: nameData, as: UTF8.self)
            out.append(Entry(path: name, method: method, compressedSize: csize, size: size, localHeaderOffset: local))
            p += 46 + nlen + xlen + clen
        }
        return out
    }

    /// The bytes of one entry.
    public func contents(of entry: Entry) throws -> Data {
        let d = data
        let p = entry.localHeaderOffset
        guard p + 30 <= d.count, Self.u32(d, p) == 0x04034b50 else { throw ZipError.damaged(entry.path) }
        let start = p + 30 + Int(Self.u16(d, p + 26)) + Int(Self.u16(d, p + 28))
        guard start + entry.compressedSize <= d.count else { throw ZipError.damaged(entry.path) }
        let raw = d.subdata(in: (d.startIndex + start)..<(d.startIndex + start + entry.compressedSize))
        switch entry.method {
        case 0:
            return raw
        case 8:
            if entry.size == 0 { return Data() }
            var out = Data(count: entry.size)
            let n = out.withUnsafeMutableBytes { dst in
                raw.withUnsafeBytes { src in
                    compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, entry.size,
                                              src.bindMemory(to: UInt8.self).baseAddress!, raw.count, nil, COMPRESSION_ZLIB)
                }
            }
            guard n == entry.size else { throw ZipError.damaged(entry.path) }
            return out
        default:
            throw ZipError.unsupported(entry.path)
        }
    }

    public func contents(ofPath path: String) throws -> Data? {
        guard let e = entries.first(where: { $0.path == path }) else { return nil }
        return try contents(of: e)
    }

    /// Unpacks everything into `folder` (paths that would leave it are refused).
    public func extract(to folder: URL) throws {
        let fm = FileManager.default
        let root = folder.standardizedFileURL.path
        for e in entries {
            let target = folder.appendingPathComponent(e.path).standardizedFileURL
            guard target.path.hasPrefix(root + "/") || target.path == root else { throw ZipError.unsafePath(e.path) }
            if e.isDirectory {
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
                continue
            }
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try contents(of: e).write(to: target)
        }
    }
}
