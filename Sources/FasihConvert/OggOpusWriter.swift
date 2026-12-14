import CFasihAudio
import Foundation

/// Opus in an Ogg file (RFC 7845), as Fasih 2.2's `OpusWriter` makes it: libopus encodes 20 ms frames of speech, and
/// the Ogg pages are written here (about a second of packets per page). OpusTags carries the title. The last page's
/// granule position says where the sound really ends, so players drop the padding of the last frame.
final class OggOpusWriter: AudioFileWriter {
    let sampleRate: Int
    private(set) var framesWritten: Int64 = 0
    private let file: FileOutput
    private let encoder: UnsafeMutableRawPointer
    private let frame: Int
    /// The encoder's lookahead at 48 kHz, which players skip (OpusHead's pre-skip).
    let preSkip: Int
    private var ogg = OggPageWriter(serial: 0x4661_7369)   // "Fasi", as Fasih 2.2's files
    private var pending: [Int16] = []
    private var packets: [[UInt8]] = []
    private var granule: Int64 = 0
    private var out = [UInt8](repeating: 0, count: 4000)
    private var closed = false

    /// The rates Opus encodes.
    static let sampleRates = [8000, 12000, 16000, 24000, 48000]
    /// Packets on one page: one second.
    static let packetsPerPage = 50

    init(url: URL, sampleRate: Int, kbps: Int, title: String) throws {
        guard Self.sampleRates.contains(sampleRate) else { throw AudioFileError.encoder("Opus: \(sampleRate) Hz") }
        var err: Int32 = 0
        guard let enc = fa_opus_open(Int32(sampleRate), Int32(kbps * 1000), &err) else {
            throw AudioFileError.encoder("Opus: error \(err)")
        }
        encoder = enc
        self.sampleRate = sampleRate
        frame = sampleRate / 50
        preSkip = Int(fa_opus_lookahead(enc)) * 48000 / sampleRate
        pending.reserveCapacity(frame)
        do {
            file = try FileOutput(url: url)
            try writeHeaders(title: title)
        } catch {
            fa_opus_close(enc)
            throw error
        }
    }

    deinit {
        if !closed { fa_opus_close(encoder) }
    }

    private func writeHeaders(title: String) throws {
        var head = ByteWriter()
        head.ascii("OpusHead")
        head.u8(1)                                // version
        head.u8(1)                                // channels
        head.u16(UInt16(preSkip))
        head.u32(UInt32(sampleRate))              // the input's rate, for information
        head.u16(0)                               // output gain
        head.u8(0)                                // channel mapping family: mono or stereo
        try file.write(ogg.page([head.bytes], granule: 0, first: true))
        var tags = ByteWriter()
        tags.ascii("OpusTags")
        let vendor = Array(String(cString: fa_opus_version()).utf8)
        tags.u32(UInt32(vendor.count))
        tags.append(vendor)
        let comments = [Array("ENCODER=Fasih".utf8)] + (title.isEmpty ? [] : [Array(("TITLE=" + title).utf8)])
        tags.u32(UInt32(comments.count))
        for c in comments {
            tags.u32(UInt32(c.count))
            tags.append(c)
        }
        // a packet may span pages; the tags are short, so one page holds them
        try file.write(ogg.page([tags.bytes], granule: 0))
    }

    func write(_ samples: UnsafeBufferPointer<Int16>) throws {
        var i = 0
        while i < samples.count {
            let n = min(frame - pending.count, samples.count - i)
            pending.append(contentsOf: UnsafeBufferPointer(rebasing: samples[i..<i + n]))
            i += n
            if pending.count == frame { try encodePending() }
        }
        framesWritten += Int64(samples.count)
    }

    private func encodePending() throws {
        let n = pending.withUnsafeBufferPointer { fa_opus_encode(encoder, $0.baseAddress, Int32(frame), &out, Int32(out.count)) }
        pending.removeAll(keepingCapacity: true)
        guard n >= 0 else { throw AudioFileError.encoder("Opus: error \(n)") }
        if packets.count >= Self.packetsPerPage || !OggPageWriter.fits(packets + [Array(out[0..<Int(n)])]) {
            try flushPage()
        }
        packets.append(Array(out[0..<Int(n)]))
        granule += 960                            // 20 ms at 48 kHz
    }

    private func flushPage(last: Bool = false) throws {
        guard !packets.isEmpty || last else { return }
        try file.write(ogg.page(packets, granule: granule, last: last))
        packets.removeAll(keepingCapacity: true)
    }

    func finish() throws {
        guard !closed else { return }
        let real = framesWritten * 48000 / Int64(sampleRate)
        // the last two packets (the rest of the sound, padded, and one frame of silence that brings out the
        // encoder's lookahead) go on the last page, so the end it trims is within that page's packets
        if packets.count + 2 > Self.packetsPerPage { try flushPage() }
        pending += [Int16](repeating: 0, count: frame - pending.count)
        try encodePending()
        pending = [Int16](repeating: 0, count: frame)
        try encodePending()
        granule = min(granule, real + Int64(preSkip))
        try flushPage(last: true)
        fa_opus_close(encoder)
        closed = true
        try file.close()
    }

    func abandon() {
        if !closed { fa_opus_close(encoder) }
        closed = true
        file.abandon()
    }
}

/// Ogg pages of one logical stream (RFC 3533).
struct OggPageWriter {
    let serial: UInt32
    private(set) var sequence: UInt32 = 0

    init(serial: UInt32) { self.serial = serial }

    /// Whether these packets fit on one page: at most 255 lacing values.
    static func fits(_ packets: [[UInt8]]) -> Bool {
        packets.reduce(0) { $0 + $1.count / 255 + 1 } <= 255
    }

    /// One page holding whole packets.
    mutating func page(_ packets: [[UInt8]], granule: Int64, first: Bool = false, last: Bool = false) -> [UInt8] {
        var lacing: [UInt8] = []
        for p in packets {
            lacing += [UInt8](repeating: 255, count: p.count / 255)
            lacing.append(UInt8(p.count % 255))
        }
        var w = ByteWriter()
        w.ascii("OggS")
        w.u8(0)                                               // version
        w.u8((first ? 2 : 0) | (last ? 4 : 0))                // beginning, end of stream
        w.u64(UInt64(bitPattern: granule))
        w.u32(serial)
        w.u32(sequence)
        w.u32(0)                                              // CRC, filled in below
        w.u8(UInt8(lacing.count))
        w.append(lacing)
        for p in packets { w.append(p) }
        var bytes = w.bytes
        let crc = Self.crc(bytes)
        bytes[22] = UInt8(crc & 0xFF)
        bytes[23] = UInt8((crc >> 8) & 0xFF)
        bytes[24] = UInt8((crc >> 16) & 0xFF)
        bytes[25] = UInt8(crc >> 24)
        sequence += 1
        return bytes
    }

    /// Ogg's CRC-32: polynomial 0x04C11DB7, not reflected, starting from 0.
    static func crc(_ bytes: [UInt8]) -> UInt32 {
        var c: UInt32 = 0
        for b in bytes { c = (c << 8) ^ crcTable[Int(((c >> 24) & 0xFF) ^ UInt32(b))] }
        return c
    }

    static let crcTable: [UInt32] = (0..<256).map { i -> UInt32 in
        var r = UInt32(i) << 24
        for _ in 0..<8 { r = r & 0x8000_0000 != 0 ? (r << 1) ^ 0x04C1_1DB7 : r << 1 }
        return r
    }
}
