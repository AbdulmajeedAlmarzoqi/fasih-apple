import Compression
import Foundation

/// Writes ZIP archives, for saving voices as voice packs (Fasih 2.1's Save): Fasih's NVDA add-on,
/// Python's zipfile and the Finder read them. Files are streamed in pieces, never read whole (a
/// premium voice's recordings are one file of up to 230 MB): stored, or deflated with Apple's
/// Compression framework (raw DEFLATE), each followed by a data descriptor with its CRC-32 and
/// sizes. Archives and entries stay under 4 GB (no ZIP64), which every voice does.
public final class ZipWriter {
    public enum WriteError: Error, LocalizedError {
        case tooLarge(String)
        public var errorDescription: String? {
            switch self {
            case .tooLarge(let p): return "\(p) is too large for a ZIP archive."
            }
        }
    }

    private struct Record { let path: Data; let method: UInt16; let crc: UInt32; let csize: UInt32; let size: UInt32; let offset: UInt32 }

    private let handle: FileHandle
    private var offset: UInt64 = 0
    private var records: [Record] = []
    private let time: UInt16
    private let date: UInt16

    /// Creates the archive at `url` (replacing a file there).
    public init(url: URL) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try FileHandle(forWritingTo: url)
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: Date())
        time = UInt16((c.hour ?? 0) << 11 | (c.minute ?? 0) << 5 | (c.second ?? 0) / 2)
        date = UInt16(max(0, (c.year ?? 1980) - 1980) << 9 | (c.month ?? 1) << 5 | (c.day ?? 1))
    }

    deinit { try? handle.close() }

    /// Adds a file under `path` ("data/voice.info"), deflated or, for what does not shrink
    /// (recordings), stored.
    public func addFile(_ file: URL, as path: String, compress: Bool = true) throws {
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        try addEntry(path, compress: compress) { body in
            while let chunk = try autoreleasepool(invoking: { try input.read(upToCount: 1 << 20) }), !chunk.isEmpty {
                try Task.checkCancellation()
                try body(chunk)
            }
        }
    }

    /// Adds `data` under `path`.
    public func addData(_ data: Data, as path: String, compress: Bool = true) throws {
        try addEntry(path, compress: compress) { body in if !data.isEmpty { try body(data) } }
    }

    /// Writes the central directory. The archive is complete after this.
    public func finish() throws {
        let start = offset
        for r in records {
            var h = Data()
            h.le32(0x02014b50); h.le16(0x0314); h.le16(20); h.le16(0x0808); h.le16(r.method); h.le16(time); h.le16(date)
            h.le32(r.crc); h.le32(r.csize); h.le32(r.size); h.le16(UInt16(r.path.count)); h.le16(0); h.le16(0)
            h.le16(0); h.le16(0); h.le32(0o100644 << 16); h.le32(r.offset)
            h.append(r.path)
            try write(h)
        }
        let size = offset - start
        guard records.count < 0xFFFF, start < 0xFFFF_FFFF, size < 0xFFFF_FFFF else { throw WriteError.tooLarge("The archive") }
        var e = Data()
        e.le32(0x06054b50); e.le16(0); e.le16(0); e.le16(UInt16(records.count)); e.le16(UInt16(records.count))
        e.le32(UInt32(size)); e.le32(UInt32(start)); e.le16(0)
        try write(e)
        try handle.close()
    }

    // MARK: -

    private func write(_ d: Data) throws {
        try handle.write(contentsOf: d)
        offset += UInt64(d.count)
    }

    /// One entry: a local header with the general purpose flag's bit 3 (sizes and CRC-32 follow
    /// the data), the data as `produce` hands it over, then the data descriptor.
    private func addEntry(_ path: String, compress: Bool, produce: ((Data) throws -> Void) throws -> Void) throws {
        guard offset < 0xFFFF_FFFF else { throw WriteError.tooLarge(path) }
        let name = Data(path.utf8)
        let method: UInt16 = compress ? 8 : 0
        let local = UInt32(offset)
        var h = Data()
        // bit 3: a data descriptor; bit 11: the name is UTF-8
        h.le32(0x04034b50); h.le16(20); h.le16(0x0808); h.le16(method); h.le16(time); h.le16(date)
        h.le32(0); h.le32(0); h.le32(0); h.le16(UInt16(name.count)); h.le16(0)
        h.append(name)
        try write(h)

        var crc = CRC32()
        var size: UInt64 = 0
        let dataStart = offset
        if compress {
            let filter = try OutputFilter(.compress, using: .zlib) { [unowned self] out in
                if let out { try self.write(out) }
            }
            try produce { chunk in
                crc.update(chunk)
                size += UInt64(chunk.count)
                try filter.write(chunk)
            }
            try filter.finalize()
        } else {
            try produce { chunk in
                crc.update(chunk)
                size += UInt64(chunk.count)
                try write(chunk)
            }
        }
        let csize = offset - dataStart
        guard size < 0xFFFF_FFFF, csize < 0xFFFF_FFFF else { throw WriteError.tooLarge(path) }
        var d = Data()
        d.le32(0x08074b50); d.le32(crc.value); d.le32(UInt32(csize)); d.le32(UInt32(size))
        try write(d)
        records.append(Record(path: name, method: method, crc: crc.value, csize: UInt32(csize), size: UInt32(size), offset: local))
    }
}

/// CRC-32 (ISO 3309, as ZIP uses it), eight bytes at a time.
struct CRC32 {
    private(set) var value: UInt32 = 0

    private static let tables: [[UInt32]] = {
        var t = [[UInt32]](repeating: [UInt32](repeating: 0, count: 256), count: 8)
        for i in 0..<256 {
            var c = UInt32(i)
            for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
            t[0][i] = c
        }
        for i in 0..<256 {
            for k in 1..<8 { t[k][i] = (t[k - 1][i] >> 8) ^ t[0][Int(t[k - 1][i] & 0xFF)] }
        }
        return t
    }()

    mutating func update(_ data: Data) {
        var c = ~value
        let t = Self.tables
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let p = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            t[0].withUnsafeBufferPointer { t0 in t[1].withUnsafeBufferPointer { t1 in t[2].withUnsafeBufferPointer { t2 in
            t[3].withUnsafeBufferPointer { t3 in t[4].withUnsafeBufferPointer { t4 in t[5].withUnsafeBufferPointer { t5 in
            t[6].withUnsafeBufferPointer { t6 in t[7].withUnsafeBufferPointer { t7 in
                var i = 0
                let n = raw.count
                while n - i >= 8 {
                    let a = c ^ (UInt32(p[i]) | UInt32(p[i + 1]) << 8 | UInt32(p[i + 2]) << 16 | UInt32(p[i + 3]) << 24)
                    c = t7[Int(a & 0xFF)] ^ t6[Int((a >> 8) & 0xFF)] ^ t5[Int((a >> 16) & 0xFF)] ^ t4[Int(a >> 24)]
                        ^ t3[Int(p[i + 4])] ^ t2[Int(p[i + 5])] ^ t1[Int(p[i + 6])] ^ t0[Int(p[i + 7])]
                    i += 8
                }
                while i < n {
                    c = t0[Int((c ^ UInt32(p[i])) & 0xFF)] ^ (c >> 8)
                    i += 1
                }
            } } } } } } } }
        }
        value = ~c
    }
}

private extension Data {
    mutating func le16(_ v: UInt16) { Swift.withUnsafeBytes(of: v.littleEndian) { append(contentsOf: $0) } }
    mutating func le32(_ v: UInt32) { Swift.withUnsafeBytes(of: v.littleEndian) { append(contentsOf: $0) } }
}
