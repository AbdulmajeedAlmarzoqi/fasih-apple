import AVFoundation
import CFasihAudio
import COpus
@testable import FasihConvert
import Foundation
import XCTest

/// The audio files: each format written from a known signal, then read back (AVAudioFile for WAV, M4A and MP3; the
/// Ogg pages and libopus's decoder for Opus; the MP3 frame headers and the Info frame parsed here).
final class EncoderTests: XCTestCase {
    static let rate = 24000

    /// A sound with the spectrum of speech roughly (a few harmonics, a syllable-like envelope), 16-bit mono.
    static func signal(seconds: Double, rate: Int = rate) -> [Int16] {
        let n = Int(seconds * Double(rate))
        return (0..<n).map { i in
            let t = Double(i) / Double(rate)
            let envelope = 0.55 + 0.45 * sin(2 * .pi * 4 * t)
            let f0 = 140 + 30 * sin(2 * .pi * 0.7 * t)
            var v = 0.0
            for (k, a) in [(1.0, 0.5), (2.0, 0.3), (3.0, 0.2), (5.0, 0.1), (9.0, 0.05)] { v += a * sin(2 * .pi * f0 * k * t) }
            return Int16(max(-32767, min(32767, v * envelope * 12000)))
        }
    }

    static func rms<S: Sequence>(_ s: S) -> Double where S.Element == Float {
        var sum = 0.0, n = 0.0
        for x in s { sum += Double(x) * Double(x); n += 1 }
        return n > 0 ? sqrt(sum / n) : 0
    }

    var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-encoders-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    /// FASIH_KEEP_AUDIO=1 keeps the files (their folder is printed), to listen to them.
    override func tearDownWithError() throws {
        if ProcessInfo.processInfo.environment["FASIH_KEEP_AUDIO"] != nil {
            print("[encoders] files kept in \(dir.path)")
        } else {
            try? FileManager.default.removeItem(at: dir)
        }
    }

    /// Writes `samples` in uneven chunks, with some silence written as silence, as a conversion does.
    func write(_ settings: AudioFileSettings, _ samples: [Int16], name: String) throws -> URL {
        let url = dir.appendingPathComponent(name + "." + settings.format.fileExtension)
        let w = try AudioFileWriters.make(settings, url: url, sampleRate: Self.rate)
        var i = 0
        var step = 1
        while i < samples.count {
            let n = min(samples.count - i, 37 * step % 3001 + 1)
            try samples[i..<i + n].withUnsafeBufferPointer { try w.write($0) }
            i += n
            step += 1
        }
        try w.writeSilence(frames: 2400)
        XCTAssertEqual(w.framesWritten, Int64(samples.count + 2400))
        try w.finish()
        return url
    }

    /// The file through AVAudioFile, as float samples.
    func readAV(_ url: URL) throws -> (format: AVAudioFormat, samples: [Float]) {
        let f = try AVAudioFile(forReading: url)
        let buf = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)))
        try f.read(into: buf)
        let p = try XCTUnwrap(buf.floatChannelData)[0]
        return (f.fileFormat, Array(UnsafeBufferPointer(start: p, count: Int(buf.frameLength))))
    }

    // MARK: - WAV

    func testWAV() throws {
        let s = Self.signal(seconds: 3.3)
        let url = try write(AudioFileSettings(format: .wav), s, name: "signal")
        let (format, read) = try readAV(url)
        XCTAssertEqual(format.sampleRate, 24000)
        XCTAssertEqual(format.channelCount, 1)
        XCTAssertEqual(read.count, s.count + 2400)
        for i in stride(from: 0, to: s.count, by: 97) { XCTAssertEqual(read[i], Float(s[i]) / 32768, accuracy: 1e-6) }
        XCTAssertEqual(read[s.count + 100], 0)
        let size = try XCTUnwrap(try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int)
        XCTAssertEqual(size, WAVWriter.headerSize + (s.count + 2400) * 2)
    }

    /// Past 4 GB the header is RF64's: the 64-bit sizes in ds64, which takes the place of the JUNK chunk.
    func testWAVHeaderBecomesRF64() throws {
        let small = WAVWriter.header(sampleRate: 24000, dataBytes: 1000).bytes
        XCTAssertEqual(small.count, WAVWriter.headerSize)
        XCTAssertEqual(String(decoding: small[0..<4], as: UTF8.self), "RIFF")
        XCTAssertEqual(String(decoding: small[12..<16], as: UTF8.self), "JUNK")
        XCTAssertEqual(Self.u32(small, 4), 72 + 1000)
        XCTAssertEqual(Self.u32(small, 76), 1000)

        let bytes: UInt64 = 5_000_000_000
        let big = WAVWriter.header(sampleRate: 24000, dataBytes: bytes).bytes
        XCTAssertEqual(big.count, WAVWriter.headerSize)
        XCTAssertEqual(String(decoding: big[0..<4], as: UTF8.self), "RF64")
        XCTAssertEqual(Self.u32(big, 4), UInt32.max)
        XCTAssertEqual(String(decoding: big[12..<16], as: UTF8.self), "ds64")
        XCTAssertEqual(Self.u64(big, 20), 72 + bytes)
        XCTAssertEqual(Self.u64(big, 28), bytes)
        XCTAssertEqual(Self.u64(big, 36), bytes / 2)
        XCTAssertEqual(String(decoding: big[72..<76], as: UTF8.self), "data")
        XCTAssertEqual(Self.u32(big, 76), UInt32.max)
    }

    static func u32(_ b: [UInt8], _ o: Int) -> UInt32 {
        (0..<4).reduce(UInt32(0)) { $0 | UInt32(b[o + $1]) << (8 * UInt32($1)) }
    }

    static func u64(_ b: [UInt8], _ o: Int) -> UInt64 {
        (0..<8).reduce(UInt64(0)) { $0 | UInt64(b[o + $1]) << (8 * UInt64($1)) }
    }

    // MARK: - M4A

    func testM4A() throws {
        let s = Self.signal(seconds: 4)
        var lastSize = 0
        for kbps in AudioFileFormat.m4a.bitrates {
            let url = try write(AudioFileSettings(format: .m4a, bitrate: kbps), s, name: "aac\(kbps)")
            let (format, read) = try readAV(url)
            XCTAssertEqual(format.sampleRate, 24000)
            XCTAssertEqual(format.channelCount, 1)
            XCTAssertEqual(format.streamDescription.pointee.mFormatID, kAudioFormatMPEG4AAC)
            // the file records the encoder's priming and padding: the length is the sound's, to within a frame
            XCTAssertEqual(Double(read.count), Double(s.count + 2400), accuracy: 1024, "\(kbps) kbps")
            let original = Self.rms(s.map { Float($0) / 32768 })
            XCTAssertEqual(Self.rms(read.prefix(s.count)), original, accuracy: original * 0.15, "\(kbps) kbps")
            // the encoder's rate is an average it may stay under; Apple's writer keeps 32 KB at the front for the
            // file's index ("optimized")
            let size = try XCTUnwrap(try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int)
            XCTAssertLessThan(Double(size - 32768), Double(kbps) * 1000 / 8 * 4.1 * 1.2, "\(kbps) kbps")
            XCTAssertGreaterThan(size, lastSize)
            lastSize = size
        }
    }

    // MARK: - Opus

    struct OggPage {
        var flags: UInt8
        var granule: Int64
        var serial: UInt32
        var sequence: UInt32
        var packets: [[UInt8]]
    }

    /// The pages of an Ogg file, each one's CRC checked, packets put together across pages.
    static func oggPages(_ data: [UInt8]) throws -> [OggPage] {
        var pages: [OggPage] = []
        var p = 0
        var partial: [UInt8] = []
        while p < data.count {
            XCTAssertEqual(String(decoding: data[p..<p + 4], as: UTF8.self), "OggS", "page at \(p)")
            let flags = data[p + 5]
            let granule = Int64(bitPattern: u64(data, p + 6))
            let serial = u32(data, p + 14), seq = u32(data, p + 18), crc = u32(data, p + 22)
            let nseg = Int(data[p + 26])
            let lacing = Array(data[(p + 27)..<(p + 27 + nseg)])
            let bodyStart = p + 27 + nseg
            let bodyLength = lacing.reduce(0) { $0 + Int($1) }
            var header = Array(data[p..<bodyStart + bodyLength])
            header[22] = 0; header[23] = 0; header[24] = 0; header[25] = 0
            XCTAssertEqual(OggPageWriter.crc(header), crc, "CRC of page \(seq)")
            var packets: [[UInt8]] = []
            var q = bodyStart
            for l in lacing {
                partial += data[q..<q + Int(l)]
                q += Int(l)
                if l < 255 {
                    packets.append(partial)
                    partial = []
                }
            }
            pages.append(OggPage(flags: flags, granule: granule, serial: serial, sequence: seq, packets: packets))
            p = bodyStart + bodyLength
        }
        XCTAssertTrue(partial.isEmpty)
        return pages
    }

    func testOggOpus() throws {
        let s = Self.signal(seconds: 5.37)
        for kbps in AudioFileFormat.opus.bitrates {
            let url = try write(AudioFileSettings(format: .opus, bitrate: kbps, title: "كتاب: Test «1»"), s, name: "opus\(kbps)")
            let pages = try Self.oggPages(Array(try Data(contentsOf: url)))
            XCTAssertGreaterThan(pages.count, 5)
            // pages in order, one stream, the first and the last marked
            for (i, page) in pages.enumerated() {
                XCTAssertEqual(page.sequence, UInt32(i))
                XCTAssertEqual(page.serial, pages[0].serial)
                XCTAssertEqual(page.flags & 2 != 0, i == 0)
                XCTAssertEqual(page.flags & 4 != 0, i == pages.count - 1)
            }
            // OpusHead alone on the first page, OpusTags alone on the second
            XCTAssertEqual(pages[0].packets.count, 1)
            let head = pages[0].packets[0]
            XCTAssertEqual(String(decoding: head[0..<8], as: UTF8.self), "OpusHead")
            XCTAssertEqual(head[8], 1)
            XCTAssertEqual(head[9], 1)
            let preSkip = Int(UInt16(head[10]) | UInt16(head[11]) << 8)
            XCTAssertEqual(Self.u32(head, 12), 24000)
            XCTAssertGreaterThan(preSkip, 0)
            XCTAssertEqual(pages[1].packets.count, 1)
            let tags = pages[1].packets[0]
            XCTAssertEqual(String(decoding: tags[0..<8], as: UTF8.self), "OpusTags")
            XCTAssertTrue(String(decoding: tags, as: UTF8.self).contains("TITLE=كتاب: Test «1»"))
            XCTAssertTrue(String(decoding: tags, as: UTF8.self).contains("libopus"))
            XCTAssertEqual(pages[0].granule, 0)
            XCTAssertEqual(pages[1].granule, 0)

            // the end: the last granule position is the sound's length at 48 kHz, plus the pre-skip
            let audioPages = pages.dropFirst(2)
            XCTAssertEqual(audioPages.last?.granule, Int64((s.count + 2400) * 2 + preSkip))
            // the end trimmed lies within the last page's packets
            let lastPage = try XCTUnwrap(audioPages.last)
            let beforeLast = audioPages.dropLast().last?.granule ?? 0
            XCTAssertGreaterThan(lastPage.granule, beforeLast)
            XCTAssertLessThanOrEqual(Int(beforeLast) + lastPage.packets.count * 960 - Int(lastPage.granule), lastPage.packets.count * 960)

            // decoded by libopus: the length (after the pre-skip, up to the end) and the level
            var err: Int32 = 0
            let dec = try XCTUnwrap(opus_decoder_create(48000, 1, &err))
            defer { opus_decoder_destroy(dec) }
            var decoded: [Float] = []
            var pcm = [Int16](repeating: 0, count: 5760)
            for page in audioPages {
                for packet in page.packets {
                    let n = packet.withUnsafeBufferPointer { opus_decode(dec, $0.baseAddress, Int32($0.count), &pcm, 5760, 0) }
                    XCTAssertEqual(n, 960)
                    decoded += pcm[0..<Int(max(0, n))].map { Float($0) / 32768 }
                }
            }
            let playable = Array(decoded[preSkip..<Int(lastPage.granule)])
            XCTAssertEqual(playable.count, (s.count + 2400) * 2)
            let original = Self.rms(s.map { Float($0) / 32768 })
            XCTAssertEqual(Self.rms(playable.prefix(s.count * 2)), original, accuracy: original * 0.2, "\(kbps) kbps")
            let size = Double(try XCTUnwrap(try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int))
            let expected = Double(kbps) * 1000 / 8 * 5.47
            XCTAssertEqual(size, expected, accuracy: expected * 0.4, "\(kbps) kbps")
        }
    }

    func testOggCRC() {
        // as Fasih 2.2's `_ogg_crc` computes them
        XCTAssertEqual(OggPageWriter.crc(Array("OggS".utf8)), 0x5FB0_A94F)
        XCTAssertEqual(OggPageWriter.crc(Array("123456789".utf8)), 0x89A1_897F)
        XCTAssertEqual(OggPageWriter.crc([]), 0)
    }

    // MARK: - MP3

    struct MP3Frame {
        var offset: Int
        var length: Int
        var kbps: Int
        var sampleRate: Int
        var mono: Bool
    }

    /// The MPEG audio frames after the ID3 tag: every one a valid MPEG-2 Layer III header, back to back to the end.
    static func mp3Frames(_ d: [UInt8]) throws -> (title: String?, frames: [MP3Frame]) {
        var p = 0
        var title: String?
        if d.count > 10, String(decoding: d[0..<3], as: UTF8.self) == "ID3" {
            let size = Int(d[6]) << 21 | Int(d[7]) << 14 | Int(d[8]) << 7 | Int(d[9])
            var q = 10
            while q + 10 <= 10 + size {
                let id = String(decoding: d[q..<q + 4], as: UTF8.self)
                let n = Int(d[q + 4]) << 24 | Int(d[q + 5]) << 16 | Int(d[q + 6]) << 8 | Int(d[q + 7])
                if id == "TIT2" {
                    let body = Array(d[(q + 10)..<(q + 10 + n)])
                    XCTAssertEqual(body[0], 1)
                    let units = stride(from: 3, to: body.count - 1, by: 2).map { UInt16(body[$0]) | UInt16(body[$0 + 1]) << 8 }
                    title = String(decoding: units.prefix { $0 != 0 }, as: UTF16.self)
                }
                q += 10 + n
            }
            p = 10 + size
        }
        let mpeg2Rates = [8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160]
        var frames: [MP3Frame] = []
        while p < d.count {
            guard p + 4 <= d.count, d[p] == 0xFF, d[p + 1] & 0xE0 == 0xE0 else {
                XCTFail("no frame header at \(p) of \(d.count)")
                break
            }
            let version = (d[p + 1] >> 3) & 3, layer = (d[p + 1] >> 1) & 3
            XCTAssertEqual(version, 2, "MPEG-2")
            XCTAssertEqual(layer, 1, "Layer III")
            let bitrateIndex = Int(d[p + 2] >> 4), rateIndex = Int((d[p + 2] >> 2) & 3), padding = Int((d[p + 2] >> 1) & 1)
            XCTAssertTrue((1...14).contains(bitrateIndex))
            let kbps = mpeg2Rates[bitrateIndex - 1]
            let sampleRate = [22050, 24000, 16000][rateIndex]
            let length = 72 * kbps * 1000 / sampleRate + padding
            frames.append(MP3Frame(offset: p, length: length, kbps: kbps, sampleRate: sampleRate, mono: d[p + 3] >> 6 == 3))
            p += length
        }
        XCTAssertEqual(p, d.count, "the last frame ends the file")
        return (title, frames)
    }

    func testMP3() throws {
        let s = Self.signal(seconds: 4.21)
        for kbps in AudioFileFormat.mp3.bitrates {
            let url = try write(AudioFileSettings(format: .mp3, bitrate: kbps, title: "فصيح Test"), s, name: "mp3-\(kbps)")
            let data = Array(try Data(contentsOf: url))
            let (title, frames) = try Self.mp3Frames(data)
            XCTAssertEqual(title, "فصيح Test")
            // the sound's frames at the bit rate chosen (the Info frame may take a higher one, to hold its tables)
            XCTAssertTrue(frames.dropFirst().allSatisfy { $0.kbps == kbps }, "\(kbps) kbps")
            XCTAssertTrue(frames.allSatisfy { $0.sampleRate == 24000 && $0.mono }, "\(kbps) kbps")

            // the Info frame (LAME format): the frame count, and the encoder delay and the padding that give the length
            let info = try XCTUnwrap(frames.first)
            let tag = info.offset + 4 + 9                      // MPEG-2 mono: 9 bytes of side information
            XCTAssertEqual(String(decoding: data[tag..<tag + 4], as: UTF8.self), "Info")
            let flags = Self.be32(data, tag + 4)
            XCTAssertEqual(flags & 1, 1, "frame count present")
            let audioFrames = frames.count - 1
            XCTAssertEqual(Int(Self.be32(data, tag + 8)), audioFrames)
            var lame = tag + 8 + (flags & 1 != 0 ? 4 : 0) + (flags & 2 != 0 ? 4 : 0) + (flags & 4 != 0 ? 100 : 0) + (flags & 8 != 0 ? 4 : 0)
            XCTAssertEqual(String(decoding: data[lame..<lame + 4], as: UTF8.self), "LAME", "\(kbps) kbps")
            lame += 21
            let delay = Int(data[lame]) << 4 | Int(data[lame + 1]) >> 4
            let pad = (Int(data[lame + 1]) & 0xF) << 8 | Int(data[lame + 2])
            XCTAssertEqual(audioFrames * 576 - delay - pad, s.count + 2400, "exact length, \(kbps) kbps")

            // decoded by the system
            let (format, read) = try readAV(url)
            XCTAssertEqual(format.sampleRate, 24000)
            XCTAssertEqual(Double(read.count), Double(s.count + 2400), accuracy: 2 * 576 + 1105, "\(kbps) kbps")
            let original = Self.rms(s.map { Float($0) / 32768 })
            XCTAssertEqual(Self.rms(read), Self.rms(s.map { Float($0) / 32768 } + [Float](repeating: 0, count: 2400)),
                           accuracy: original * 0.2, "\(kbps) kbps")
        }
    }

    static func be32(_ b: [UInt8], _ o: Int) -> Int {
        Int(b[o]) << 24 | Int(b[o + 1]) << 16 | Int(b[o + 2]) << 8 | Int(b[o + 3])
    }

    func testMP3WithoutTitleStartsWithAFrame() throws {
        let url = try write(AudioFileSettings(format: .mp3, bitrate: 64), Self.signal(seconds: 0.5), name: "untitled")
        let data = Array(try Data(contentsOf: url))
        XCTAssertEqual(data[0], 0xFF)
        let (title, frames) = try Self.mp3Frames(data)
        XCTAssertNil(title)
        XCTAssertGreaterThan(frames.count, 10)
    }

    /// A writer closed without finishing leaves no open handle and no encoder behind.
    func testAbandon() throws {
        for format in AudioFileFormat.allCases {
            let url = dir.appendingPathComponent("abandoned." + format.fileExtension)
            let w = try AudioFileWriters.make(AudioFileSettings(format: format), url: url, sampleRate: Self.rate)
            try w.write(Self.signal(seconds: 0.3))
            w.abandon()
            XCTAssertNoThrow(try FileManager.default.removeItem(at: url))
        }
    }

    /// Fasih 2.23 (19dcccb): the encoder's call refuses no encoder, no buffers or no room with OPUS_BAD_ARG instead of
    /// crashing, and a frame of no samples too.
    func testEncoderGuardsItsArguments() throws {
        var err: Int32 = 0
        let enc = try XCTUnwrap(fa_opus_open(Int32(Self.rate), 32000, &err))
        defer { fa_opus_close(enc) }
        let pcm = [Int16](repeating: 0, count: 480)
        var out = [UInt8](repeating: 0, count: 1500)
        XCTAssertEqual(fa_opus_encode(nil, pcm, 480, &out, 1500), OPUS_BAD_ARG)
        XCTAssertEqual(fa_opus_encode(enc, nil, 480, &out, 1500), OPUS_BAD_ARG)
        XCTAssertEqual(fa_opus_encode(enc, pcm, 480, nil, 1500), OPUS_BAD_ARG)
        XCTAssertEqual(fa_opus_encode(enc, pcm, 480, &out, 0), OPUS_BAD_ARG)
        XCTAssertEqual(fa_opus_encode(enc, pcm, 0, &out, 1500), OPUS_BAD_ARG)
        XCTAssertGreaterThan(fa_opus_encode(enc, pcm, 480, &out, 1500), 0)   // 20 ms at 24 kHz
    }

    func testBitrateChoices() {
        XCTAssertEqual(AudioFileFormat.mp3.bitrate(near: 70), 64)
        XCTAssertEqual(AudioFileFormat.opus.bitrate(near: 128), 64)
        XCTAssertEqual(AudioFileFormat.m4a.bitrate(near: nil), 48)
        XCTAssertNil(AudioFileFormat.wav.bitrate(near: 64))
        XCTAssertEqual(AudioFileSettings(format: .mp3, bitrate: 1000).bitrate, 160)
    }
}
