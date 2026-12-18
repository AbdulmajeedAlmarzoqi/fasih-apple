import AVFoundation
import COpus
import Foundation

/// Ogg Opus (RFC 7845), as `OggOpusWriter` makes it, decoded by libopus a packet at a time: never more than a page of
/// the file and one packet's samples in memory.
///
/// The timeline is the stream's: output frame 0 is the first sample after the pre-skip, and the last page's granule
/// position ends it (the padding of the last frame trimmed). A seek finds, by bisection over the file, the last page
/// that ends a second or more before the target, decodes from there and drops what comes before the target: playback
/// starts on the exact sample, sounding as it does when played through. Pages whose checksum fails are skipped (their
/// time is silence); the time is then taken from the next good page's granule position.
final class OggOpusSource: PreviewSource {
    let format: AVAudioFormat
    let length: Int64
    let summary: String

    private let file: OggFile
    private let serial: UInt32
    /// The rate libopus decodes at: the file's input rate where Opus decodes at it (Fasih's voices: 24 kHz), else 48 kHz.
    private let rate: Int
    private let channels: Int
    /// 48 kHz samples per output frame.
    private let ratio: Int64
    /// The first audio page's offset.
    private let dataStart: UInt64
    /// The 48 kHz time at which the stream starts (0 in Fasih's files).
    private let startGranule: Int64
    /// The 48 kHz time of output frame 0: the start plus the pre-skip.
    private let origin: Int64
    private let gain: Float
    private let decoder: OpaquePointer

    // where reading is
    private var nextPageOffset: UInt64
    private var packets: [[UInt8]] = []
    private var packetIndex = 0
    /// A packet that goes on in the next page.
    private var partial: [UInt8] = []
    /// After a seek or a damaged page: the rest of a packet whose beginning was not read is dropped.
    private var droppingFragment = false
    /// The 48 kHz time at which the next packet starts.
    private var time: Int64 = 0
    /// After a damaged page: the time is taken from the next page's granule position.
    private var timeFromGranule = false
    private var sawLastPage = false
    /// Decoded samples not yet returned (interleaved), and how many of their frames were.
    private var pcm: [Float] = []
    private var pcmRead = 0
    /// The output frame of the next sample returned.
    private var position: Int64 = 0
    private var decoded: [Float]
    private var reportedDamage = false

    /// How long before a seek's target decoding starts (48 kHz): a second. RFC 7845 asks for at least 80 ms; with
    /// Fasih's speech that left the first 100 ms after a seek up to 4 dB louder than when played through (the decoder's
    /// state not yet settled), and a second makes them the same to within 3% (PreviewTests). Decoding a second takes a
    /// few milliseconds.
    static let preRoll: Int64 = 48000
    /// The rates libopus decodes at.
    static let rates = [8000, 12000, 16000, 24000, 48000]

    init(url: URL) throws {
        file = try OggFile(url: url)
        // the identification header, alone on the first page
        guard let first = file.page(at: 0), first.isFirst else { throw PreviewSourceError.damaged }
        let (headPackets, _, _) = first.packets(continuing: nil, dropping: false)
        guard headPackets.count == 1, let head = headPackets.first, head.count >= 19,
              head.prefix(8) == ArraySlice("OpusHead".utf8) else { throw PreviewSourceError.unsupported }
        guard head[8] & 0xF0 == 0 else { throw PreviewSourceError.unsupported }        // major version 0
        let channels = Int(head[9])
        let preSkip = Int64(OggFile.u16(head, 10))
        let inputRate = Int(OggFile.u32(head, 12))
        let gainQ8 = Int16(bitPattern: OggFile.u16(head, 16))
        // mapping family 0: mono or stereo, one stream
        guard head[18] == 0, (1...2).contains(channels) else { throw PreviewSourceError.unsupported }
        serial = first.serial
        self.channels = channels
        gain = gainQ8 == 0 ? 1 : Float(pow(10, Double(gainQ8) / (20 * 256)))
        rate = Self.rates.contains(inputRate) ? inputRate : 48000
        ratio = Int64(48000 / rate)

        // the comment header, which may span pages; the audio starts on a page of its own
        var offset = first.end
        var carried: [UInt8]?
        while true {
            guard let page = file.page(at: offset), page.serial == serial else { throw PreviewSourceError.damaged }
            let (complete, rest, _) = page.packets(continuing: carried, dropping: false)
            offset = page.end
            if !complete.isEmpty { break }
            carried = rest
        }
        dataStart = offset

        // the first audio page says where the stream starts; the last one, where it ends
        guard let firstAudio = file.nextPage(from: dataStart, serial: serial, before: file.size) else {
            throw PreviewSourceError.empty
        }
        var start: Int64 = 0
        if firstAudio.granule >= 0, !firstAudio.isLast {
            let (complete, _, _) = firstAudio.packets(continuing: nil, dropping: true)
            start = max(0, firstAudio.granule - complete.reduce(0) { $0 + Self.duration($1) })
        }
        startGranule = start
        origin = start + preSkip
        guard let end = file.lastGranule(serial: serial, after: dataStart) else { throw PreviewSourceError.damaged }
        length = max(0, (end - origin) / ratio)
        guard length > 0 else { throw PreviewSourceError.empty }

        var err: Int32 = 0
        guard let dec = opus_decoder_create(Int32(rate), Int32(channels), &err), err == OPUS_OK else {
            throw PreviewSourceError.unsupported
        }
        decoder = dec
        decoded = [Float](repeating: 0, count: 5760 / Int(ratio) * channels)   // 120 ms, the longest packet
        format = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: AVAudioChannelCount(channels))!
        summary = "Ogg Opus (libopus), \(rate) Hz, \(channels) ch"
        nextPageOffset = dataStart
        time = startGranule
    }

    deinit {
        opus_decoder_destroy(decoder)
    }

    // MARK: - seeking

    func seek(to frame: Int64) throws {
        let target = min(max(0, frame), length)
        position = target
        pcm.removeAll(keepingCapacity: true)
        pcmRead = 0
        packets = []
        packetIndex = 0
        partial = []
        sawLastPage = false
        timeFromGranule = false
        _ = opus_decoder_init(decoder, Int32(rate), Int32(channels))
        let from = origin + target * ratio - Self.preRoll
        if from > startGranule, let page = lastPage(endingAtOrBefore: from) {
            // the packets of the pages after it start where it ends
            nextPageOffset = page.end
            time = page.granule
            droppingFragment = true
            #if DEBUG
            if ProcessInfo.processInfo.environment["FASIH_DEBUG_OGG"] != nil { print("[ogg] seek \(frame): from \(from), page at \(page.offset)..\(page.end) granule \(page.granule)") }
            #endif
        } else {
            nextPageOffset = dataStart
            time = startGranule
            droppingFragment = false
        }
    }

    /// The last audio page whose granule position is at or before `granule`: a bisection over the file, then a walk
    /// over the last stretch.
    private func lastPage(endingAtOrBefore granule: Int64) -> OggFile.Page? {
        var low = dataStart, high = file.size
        var best: OggFile.Page?
        while high - low > 65536 {
            let middle = low + (high - low) / 2
            guard let page = file.nextGranulePage(from: middle, serial: serial, before: high) else {
                high = middle
                continue
            }
            if page.granule <= granule {
                best = page
                low = page.end
            } else {
                high = middle
            }
        }
        // the pages from `low` on that end at or before `granule` all start before `high`
        var offset = low
        while let page = file.nextPage(from: offset, serial: serial, before: file.size) {
            if page.granule >= 0 {
                if page.granule > granule { break }
                best = page
            }
            offset = page.end
        }
        return best
    }

    // MARK: - decoding

    func read(into buffer: AVAudioPCMBuffer) throws {
        let capacity = Int(buffer.frameCapacity)
        guard let out = buffer.floatChannelData else { throw PreviewSourceError.unsupported }
        var filled = 0
        while filled < capacity {
            let available = pcm.count / channels - pcmRead
            if available > 0 {
                let n = min(available, capacity - filled)
                pcm.withUnsafeBufferPointer { p in
                    for c in 0..<channels {
                        let dst = out[c] + filled
                        var i = pcmRead * channels + c
                        for k in 0..<n {
                            dst[k] = p[i]
                            i += channels
                        }
                    }
                }
                pcmRead += n
                filled += n
                continue
            }
            pcm.removeAll(keepingCapacity: true)
            pcmRead = 0
            if !decodeNextPacket() { break }
        }
        buffer.frameLength = AVAudioFrameCount(filled)
    }

    /// Decodes the next packet into `pcm`, keeping only the samples from `position` to the end of the stream; false at
    /// the end.
    private func decodeNextPacket() -> Bool {
        guard position < length, let packet = nextPacket() else { return false }
        // an empty packet holds no audio
        guard !packet.isEmpty else { return true }
        let start = time
        let duration48 = Self.duration(packet)
        time += max(0, duration48)
        let maxFrames = decoded.count / channels
        var n = packet.withUnsafeBufferPointer { p in
            decoded.withUnsafeMutableBufferPointer { d in
                opus_decode_float(decoder, p.baseAddress, Int32(p.count), d.baseAddress!, Int32(maxFrames), 0)
            }
        }
        if n < 0 {
            // a damaged packet: libopus conceals it, else silence of its length
            let frames = Int32(min(maxFrames, Int(max(0, duration48) / ratio)))
            n = frames > 0 ? decoded.withUnsafeMutableBufferPointer { d in
                opus_decode_float(decoder, nil, 0, d.baseAddress!, frames, 0)
            } : 0
            if n < 0 {
                n = frames
                for i in 0..<Int(frames) * channels { decoded[i] = 0 }
            }
            reportDamage("an Opus packet could not be decoded")
        }
        let frames = Int64(n)
        let first = Self.floorDivide(start - origin, ratio)
        if first > position {
            // a gap (pages lost): silence keeps the timeline, up to a minute; beyond that the position jumps
            let gap = first - position
            if gap <= Int64(rate) * 60 {
                pcm.append(contentsOf: repeatElement(0, count: Int(min(gap, length - position)) * channels))
            }
            position = min(first, length)
        }
        // the part of the packet from `position` to the end of the stream
        let from = Int(max(0, position - first))
        let to = Int(min(frames, length - first))
        if to > from {
            if gain != 1 {
                for i in from * channels..<to * channels { decoded[i] *= gain }
            }
            pcm.append(contentsOf: decoded[from * channels..<to * channels])
            position = first + Int64(to)
        }
        return true
    }

    private func nextPacket() -> [UInt8]? {
        while packetIndex >= packets.count {
            guard loadPage() else { return nil }
        }
        defer { packetIndex += 1 }
        return packets[packetIndex]
    }

    /// Reads the next page's packets; false at the end of the stream.
    private func loadPage() -> Bool {
        guard !sawLastPage, nextPageOffset < file.size else { return false }
        let page: OggFile.Page
        if let read = file.page(at: nextPageOffset), read.serial == serial {
            page = read
        } else {
            // damaged (or not this stream's): on to the next good page
            guard let next = file.nextPage(from: nextPageOffset + 1, serial: serial, before: file.size) else { return false }
            reportDamage("a damaged Ogg page was skipped")
            page = next
            partial = []
            droppingFragment = true
            timeFromGranule = true
        }
        nextPageOffset = page.end
        sawLastPage = page.isLast
        let continuing = page.isContinued && !droppingFragment && !partial.isEmpty ? partial : nil
        let dropping = page.isContinued && continuing == nil
        let (complete, rest, stillDropping) = page.packets(continuing: continuing, dropping: dropping)
        partial = rest
        droppingFragment = stillDropping
        if dropping && !timeFromGranule && !page.isLast && page.granule >= 0 {
            // the packet whose end was dropped started at `time`, its length unknown: the page says where the rest start
            timeFromGranule = true
        }
        if timeFromGranule, page.granule >= 0 {
            if !page.isLast { time = page.granule - complete.reduce(0) { $0 + Self.duration($1) } }
            timeFromGranule = false
        }
        packets = complete
        packetIndex = 0
        #if DEBUG
        if ProcessInfo.processInfo.environment["FASIH_DEBUG_OGG"] != nil { print("[ogg] page at \(page.offset) granule \(page.granule) packets \(complete.count) time \(time)") }
        #endif
        return true
    }

    private func reportDamage(_ what: String) {
        guard !reportedDamage else { return }
        reportedDamage = true
        PreviewLog.event("preview: \(what)")
    }

    /// A packet's length at 48 kHz (its table of contents); 0 if it has none.
    static func duration(_ packet: [UInt8]) -> Int64 {
        guard !packet.isEmpty else { return 0 }
        let n = packet.withUnsafeBufferPointer { opus_packet_get_nb_samples($0.baseAddress!, Int32($0.count), 48000) }
        return n > 0 ? Int64(n) : 0
    }

    static func floorDivide(_ a: Int64, _ b: Int64) -> Int64 {
        let q = a / b
        return (a % b != 0 && (a < 0) != (b < 0)) ? q - 1 : q
    }
}

/// An Ogg file's pages, read from the file as they are needed (RFC 3533).
final class OggFile {
    struct Page {
        let offset: UInt64
        let end: UInt64
        let flags: UInt8
        /// The 48 kHz time at which the last packet that ends on the page ends; -1 if none does.
        let granule: Int64
        let serial: UInt32
        let lacing: [UInt8]
        let body: ArraySlice<UInt8>

        var isContinued: Bool { flags & 1 != 0 }
        var isFirst: Bool { flags & 2 != 0 }
        var isLast: Bool { flags & 4 != 0 }

        /// The packets that end on this page (`continuing`, a packet begun on the previous page, put before the first;
        /// with `dropping`, the head of a packet whose beginning was not read is left out), what goes on to the next
        /// page, and whether the packet being dropped goes on too.
        func packets(continuing: [UInt8]?, dropping: Bool) -> (complete: [[UInt8]], rest: [UInt8], dropping: Bool) {
            var complete: [[UInt8]] = []
            var current: [UInt8] = isContinued ? (continuing ?? []) : []
            var skipping = isContinued && dropping
            var p = body.startIndex
            for l in lacing {
                let n = Int(l)
                if !skipping { current += body[p..<p + n] }
                p += n
                if l < 255 {
                    if skipping { skipping = false } else { complete.append(current) }
                    current = []
                }
            }
            return (complete, skipping ? [] : current, skipping)
        }
    }

    let size: UInt64
    private let fd: Int32
    private var cacheStart: UInt64 = 0
    private var cache: [UInt8] = []
    private static let window = 1 << 16

    init(url: URL) throws {
        fd = open(url.path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        var info = stat()
        guard fstat(fd, &info) == 0 else {
            let code = errno
            close(fd)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
        }
        size = UInt64(info.st_size)
    }

    deinit {
        close(fd)
    }

    /// `count` bytes at `offset`, through a 64 KB window read ahead; nil past the end or on a read error.
    private func bytes(_ offset: UInt64, _ count: Int) -> ArraySlice<UInt8>? {
        guard count >= 0, offset + UInt64(count) <= size else { return nil }
        if offset >= cacheStart, offset + UInt64(count) <= cacheStart + UInt64(cache.count) {
            let i = Int(offset - cacheStart)
            return cache[i..<i + count]
        }
        let n = Int(min(UInt64(max(count, Self.window)), size - offset))
        var data = [UInt8](repeating: 0, count: n)
        var got = 0
        while got < n {
            let r = data.withUnsafeMutableBytes { pread(fd, $0.baseAddress! + got, n - got, off_t(offset) + off_t(got)) }
            if r < 0 && errno == EINTR { continue }
            guard r > 0 else { return nil }
            got += r
        }
        cache = data
        cacheStart = offset
        return cache[0..<count]
    }

    /// The page at `offset`, if one starts there whole and its checksum is right.
    func page(at offset: UInt64) -> Page? {
        guard let header = bytes(offset, 27) else { return nil }
        let h = Array(header)
        guard h[0] == 0x4F, h[1] == 0x67, h[2] == 0x67, h[3] == 0x53, h[4] == 0 else { return nil }   // "OggS", version 0
        let segments = Int(h[26])
        guard let lacingBytes = bytes(offset + 27, segments) else { return nil }
        let lacing = Array(lacingBytes)
        let bodyLength = lacing.reduce(0) { $0 + Int($1) }
        guard let body = bytes(offset + 27 + UInt64(segments), bodyLength) else { return nil }
        var whole = h + lacing
        whole[22] = 0; whole[23] = 0; whole[24] = 0; whole[25] = 0
        whole += body
        guard OggPageWriter.crc(whole) == Self.u32(h, 22) else { return nil }
        let granule = Int64(bitPattern: UInt64(Self.u32(h, 6)) | UInt64(Self.u32(h, 10)) << 32)
        return Page(offset: offset, end: offset + 27 + UInt64(segments + bodyLength), flags: h[5], granule: granule,
                    serial: Self.u32(h, 14), lacing: lacing, body: body)
    }

    /// The first good page of `serial` that starts at or after `offset` and before `limit`.
    func nextPage(from offset: UInt64, serial: UInt32, before limit: UInt64) -> Page? {
        var o = offset
        while o < min(limit, size), size - o >= 27 {
            let n = Int(min(UInt64(Self.window), size - o))
            guard let chunk = bytes(o, n) else { return nil }
            var found: UInt64?
            var i = chunk.startIndex
            while i + 3 < chunk.endIndex {
                if chunk[i] == 0x4F, chunk[i + 1] == 0x67, chunk[i + 2] == 0x67, chunk[i + 3] == 0x53 {
                    found = o + UInt64(i - chunk.startIndex)
                    break
                }
                i += 1
            }
            guard let candidate = found else {
                o += UInt64(max(1, n - 3))
                continue
            }
            guard candidate < limit else { return nil }
            if let page = page(at: candidate), page.serial == serial { return page }
            o = candidate + 1
        }
        return nil
    }

    /// The first page at or after `offset` (and starting before `limit`) on which a packet ends.
    func nextGranulePage(from offset: UInt64, serial: UInt32, before limit: UInt64) -> Page? {
        var o = offset
        while let page = nextPage(from: o, serial: serial, before: limit) {
            if page.granule >= 0 { return page }
            o = page.end
        }
        return nil
    }

    /// The granule position of the stream's last page that has one: where the stream ends.
    func lastGranule(serial: UInt32, after start: UInt64) -> Int64? {
        var span: UInt64 = UInt64(Self.window)
        while true {
            let from = size > span ? max(start, size - span) : start
            var last: Int64?
            var o = from
            while let page = nextPage(from: o, serial: serial, before: size) {
                if page.granule >= 0 { last = page.granule }
                o = page.end
            }
            if let last { return last }
            if from <= start { return nil }
            span *= 4
        }
    }

    static func u16<C: Collection>(_ b: C, _ o: Int) -> UInt16 where C.Element == UInt8, C.Index == Int {
        UInt16(b[b.startIndex + o]) | UInt16(b[b.startIndex + o + 1]) << 8
    }

    static func u32<C: Collection>(_ b: C, _ o: Int) -> UInt32 where C.Element == UInt8, C.Index == Int {
        (0..<4).reduce(UInt32(0)) { $0 | UInt32(b[b.startIndex + o + $1]) << (8 * UInt32($1)) }
    }
}
