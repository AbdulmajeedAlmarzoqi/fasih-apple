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
        public let size: Int
        let localHeaderOffset: Int
        /// The CRC-32 the archive records for the entry's bytes: an entry whose bytes do not match is damaged.
        public let crc: UInt32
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

    private static func u64(_ d: Data, _ o: Int) -> UInt64 {
        UInt64(u32(d, o)) | UInt64(u32(d, o + 4)) << 32
    }

    /// The largest entry read into memory (the biggest voice file, a premium voice's recordings, is about 300 MB, and
    /// is written in pieces, never read whole).
    static let largestEntry = 2 << 30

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
        var count = Int(u16(d, eocd + 10))
        var p = Int(u32(d, eocd + 16))
        // ZIP64 (archives over 4 GB or 65,535 entries, such as a corpus of recordings): the locator just before the
        // record points to the ZIP64 end record, which holds the real entry count and directory offset
        if eocd >= 20, u32(d, eocd - 20) == 0x07064b50 {
            // every value read from the file is checked before any arithmetic with it: a damaged archive throws, never traps
            guard let z = Int(exactly: u64(d, eocd - 20 + 8)), z <= d.count - 56, u32(d, z) == 0x06064b50,
                  let n = Int(exactly: u64(d, z + 32)), let o = Int(exactly: u64(d, z + 48)) else {
                throw ZipError.damaged("ZIP64 end record")
            }
            count = n
            p = o
        }
        // each directory entry takes at least 46 bytes
        guard count <= d.count / 46 else { throw ZipError.damaged("central directory") }
        var out: [Entry] = []
        for _ in 0..<count {
            guard p >= 0, p <= d.count - 46, u32(d, p) == 0x02014b50 else { throw ZipError.damaged("central directory") }
            let method = u16(d, p + 10)
            let crc = u32(d, p + 16)
            var csize = Int(u32(d, p + 20)), size = Int(u32(d, p + 24))
            let nlen = Int(u16(d, p + 28)), xlen = Int(u16(d, p + 30)), clen = Int(u16(d, p + 32))
            var local = Int(u32(d, p + 42))
            guard nlen + xlen <= d.count - 46 - p else { throw ZipError.damaged("name") }
            let nameData = d.subdata(in: (d.startIndex + p + 46)..<(d.startIndex + p + 46 + nlen))
            let name = String(data: nameData, encoding: .utf8) ?? String(decoding: nameData, as: UTF8.self)
            // ZIP64 extra field (0x0001): the 64-bit values of the fields set to 0xFFFFFFFF, in this order
            if size == 0xFFFFFFFF || csize == 0xFFFFFFFF || local == 0xFFFFFFFF {
                var x = p + 46 + nlen
                let end = x + xlen
                while x + 4 <= end {
                    let id = u16(d, x), len = Int(u16(d, x + 2))
                    if id == 0x0001 {
                        var f = x + 4
                        let limit = min(x + 4 + len, end)   // the field, within the entry's extra data
                        func value() throws -> Int {
                            guard let v = Int(exactly: u64(d, f)) else { throw ZipError.damaged(name) }
                            f += 8
                            return v
                        }
                        if size == 0xFFFFFFFF, f + 8 <= limit { size = try value() }
                        if csize == 0xFFFFFFFF, f + 8 <= limit { csize = try value() }
                        if local == 0xFFFFFFFF, f + 8 <= limit { local = try value() }
                        break
                    }
                    x += 4 + len
                }
            }
            out.append(Entry(path: name, method: method, compressedSize: csize, size: size, localHeaderOffset: local, crc: crc))
            p += 46 + nlen + xlen + clen
        }
        return out
    }

    /// Where an entry's data starts, every offset and size checked against the archive's length before it is used.
    private func dataStart(of entry: Entry) throws -> Int {
        let d = data
        let p = entry.localHeaderOffset
        guard p >= 0, p <= d.count - 30, Self.u32(d, p) == 0x04034b50 else { throw ZipError.damaged(entry.path) }
        let start = p + 30 + Int(Self.u16(d, p + 26)) + Int(Self.u16(d, p + 28))
        guard entry.compressedSize >= 0, start <= d.count, entry.compressedSize <= d.count - start else {
            throw ZipError.damaged(entry.path)
        }
        return start
    }

    /// The bytes of one entry.
    public func contents(of entry: Entry) throws -> Data {
        let d = data
        let start = try dataStart(of: entry)
        // read into memory: a size beyond any voice's is a damaged or hostile archive, not an allocation to attempt
        guard entry.size >= 0, entry.size <= Self.largestEntry else { throw ZipError.damaged(entry.path) }
        let raw = d.subdata(in: (d.startIndex + start)..<(d.startIndex + start + entry.compressedSize))
        let out: Data
        switch entry.method {
        case 0:
            out = raw
        case 8:
            if entry.size == 0 { out = Data(); break }
            var buffer = Data(count: entry.size)
            let n = buffer.withUnsafeMutableBytes { dst in
                raw.withUnsafeBytes { src in
                    compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, entry.size,
                                              src.bindMemory(to: UInt8.self).baseAddress!, raw.count, nil, COMPRESSION_ZLIB)
                }
            }
            guard n == entry.size else { throw ZipError.damaged(entry.path) }
            out = buffer
        default:
            throw ZipError.unsupported(entry.path)
        }
        // a byte changed in a stored entry, or a deflated one that still decodes to the right length (Fasih 2.2 checks
        // each member's CRC too)
        var crc = CRC32()
        crc.update(out)
        guard crc.value == entry.crc else { throw ZipError.damaged(entry.path) }
        return out
    }

    /// Writes one entry to a file. A stored entry is copied from the (memory-mapped) archive in
    /// pieces, never whole: a premium voice's recordings are one stored entry of up to 230 MB.
    func write(_ entry: Entry, to file: URL) throws {
        guard entry.method == 0 else { return try contents(of: entry).write(to: file) }
        let d = data
        let start = try dataStart(of: entry)
        FileManager.default.createFile(atPath: file.path, contents: nil)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        let piece = 4 << 20
        var offset = start
        var crc = CRC32()
        while offset < start + entry.compressedSize {
            let end = min(offset + piece, start + entry.compressedSize)
            try autoreleasepool {
                let chunk = d[(d.startIndex + offset)..<(d.startIndex + end)]
                crc.update(chunk)
                try handle.write(contentsOf: chunk)
            }
            offset = end
        }
        guard crc.value == entry.crc else { throw ZipError.damaged(entry.path) }
    }

    /// Writes one entry to a file (a stored entry in pieces, never whole in memory).
    public func extract(_ entry: Entry, to file: URL) throws { try write(entry, to: file) }

    public func contents(ofPath path: String) throws -> Data? {
        guard let e = entries.first(where: { $0.path == path }) else { return nil }
        return try contents(of: e)
    }

    /// The components of an entry's path inside the archive, or nil when the path could
    /// leave the destination folder: an absolute path, a `..` component, a drive letter
    /// or a NUL. Backslashes count as separators, as Windows archivers write them.
    ///
    /// The check is made on the name alone. Comparing standardized file URLs instead is
    /// unreliable: standardizing drops a leading `/private` only from paths that already
    /// exist, so an existing folder in `/private/var/...` (every app container on iPhone
    /// and iPad) and a file about to be created in it no longer share a prefix.
    public static func safeComponents(of path: String) -> [String]? {
        if path.contains("\0") { return nil }
        let normalized = path.replacingOccurrences(of: "\\", with: "/")
        if normalized.hasPrefix("/") { return nil }
        var parts: [String] = []
        for part in normalized.split(separator: "/", omittingEmptySubsequences: true) {
            if part == "." { continue }
            if part == ".." { return nil }
            // "C:" at the start: a Windows drive
            if parts.isEmpty, part.count == 2, part.last == ":", part.first?.isLetter == true { return nil }
            parts.append(String(part))
        }
        return parts
    }

    /// The CRC-32 of a file, read in pieces: whether a file unpacked earlier is still the entry's bytes.
    public static func crc(ofFile url: URL) throws -> UInt32 {
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        var crc = CRC32()
        while let chunk = try h.read(upToCount: 4 << 20), !chunk.isEmpty { crc.update(chunk) }
        return crc.value
    }

    /// Unpacks everything into `folder` (entries whose paths would leave it are refused).
    public func extract(to folder: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for e in entries {
            guard let parts = Self.safeComponents(of: e.path) else { throw ZipError.unsafePath(e.path) }
            if parts.isEmpty { continue }   // the archive's own root
            let target = parts.reduce(folder) { $0.appendingPathComponent($1) }
            if e.isDirectory {
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
                continue
            }
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try write(e, to: target)
        }
    }
}
