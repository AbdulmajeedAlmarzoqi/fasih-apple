import CShine
import Foundation

/// MP3 by shine (Fasih 2.2's `Mp3Writer`): constant bit rate, mono, at the voice's rate (24 kHz: MPEG-2), quality 1
/// (shine's psychoacoustic model). The file starts with an ID3v2.3 tag holding the title, then shine's Info frame
/// (LAME format), written again once the sound is complete, which gives players the exact length and the encoder
/// delay to skip.
final class MP3Writer: AudioFileWriter {
    let sampleRate: Int
    private(set) var framesWritten: Int64 = 0
    private let file: FileOutput
    private let encoder: shine_t
    /// Samples per call to the encoder (576 at MPEG-2 rates, 1152 at MPEG-1 rates).
    private let samplesPerPass: Int
    private var pending: [Int16] = []
    private var infoOffset: UInt64 = 0
    private var infoSize = 0
    private var closed = false

    /// The rates shine encodes (MPEG-1, MPEG-2 and MPEG-2.5).
    static let sampleRates = [8000, 11025, 12000, 16000, 22050, 24000, 32000, 44100, 48000]

    init(url: URL, sampleRate: Int, kbps: Int, title: String) throws {
        guard Self.sampleRates.contains(sampleRate), shine_check_config(Int32(sampleRate), Int32(kbps)) >= 0 else {
            throw AudioFileError.encoder("MP3: \(sampleRate) Hz at \(kbps) kbps")
        }
        var config = shine_config_t()
        shine_set_config_mpeg_defaults(&config.mpeg)
        config.wave.channels = 1
        config.wave.samplerate = Int32(sampleRate)
        config.mpeg.mode = SHINE_MONO
        config.mpeg.bitrate = Int32(kbps)
        config.mpeg.quality = 1
        guard let enc = shine_initialise(&config) else { throw AudioFileError.encoder("MP3: the encoder could not start") }
        encoder = enc
        self.sampleRate = sampleRate
        samplesPerPass = Int(shine_samples_per_pass(enc))
        pending.reserveCapacity(samplesPerPass)
        do {
            file = try FileOutput(url: url)
            if !title.isEmpty { try file.write(Self.id3Tag(title: title)) }
            // a placeholder of the right size: the encoder delay only, until the end is known
            var written: Int32 = 0
            guard let info = shine_info_frame(enc, nil, 0, &written), written > 0 else {
                throw AudioFileError.encoder("MP3: no Info frame")
            }
            infoOffset = file.length
            infoSize = Int(written)
            try file.write(UnsafeRawBufferPointer(start: info, count: infoSize))
        } catch {
            shine_close(enc)
            throw error
        }
    }

    deinit {
        if !closed { shine_close(encoder) }
    }

    func write(_ samples: UnsafeBufferPointer<Int16>) throws {
        var i = 0
        while i < samples.count {
            let n = min(samplesPerPass - pending.count, samples.count - i)
            pending.append(contentsOf: UnsafeBufferPointer(rebasing: samples[i..<i + n]))
            i += n
            if pending.count == samplesPerPass { try encodePending() }
        }
        framesWritten += Int64(samples.count)
    }

    private func encodePending() throws {
        var written: Int32 = 0
        let out = pending.withUnsafeBufferPointer { shine_encode_buffer_interleaved(encoder, $0.baseAddress, &written) }
        pending.removeAll(keepingCapacity: true)
        try emit(out, written)
    }

    private func emit(_ bytes: UnsafeMutablePointer<UInt8>?, _ count: Int32) throws {
        guard count >= 0 else { throw AudioFileError.encoder("MP3: the encoder failed") }
        if count > 0, let bytes { try file.write(UnsafeRawBufferPointer(start: bytes, count: Int(count))) }
    }

    func finish() throws {
        guard !closed else { return }
        if !pending.isEmpty {
            pending += [Int16](repeating: 0, count: samplesPerPass - pending.count)
            try encodePending()
        }
        var written: Int32 = 0
        try emit(shine_flush(encoder, &written), written)
        // the Info frame again, now with the length, the frame count and the padding at the end
        var infoWritten: Int32 = 0
        if let info = shine_info_frame(encoder, nil, Int(framesWritten), &infoWritten), Int(infoWritten) == infoSize {
            try file.overwrite(Data(bytes: info, count: infoSize), at: infoOffset)
        }
        shine_close(encoder)
        closed = true
        try file.close()
    }

    func abandon() {
        if !closed { shine_close(encoder) }
        closed = true
        file.abandon()
    }

    /// An ID3v2.3 tag with the title (TIT2, UTF-16 with a byte order mark), as every player reads it.
    static func id3Tag(title: String) -> [UInt8] {
        var text: [UInt8] = [0x01, 0xFF, 0xFE]    // UTF-16, little-endian BOM
        for unit in title.utf16 { text += [UInt8(unit & 0xFF), UInt8(unit >> 8)] }
        text += [0, 0]
        var frame = Array("TIT2".utf8)
        let n = UInt32(text.count)
        frame += [UInt8(n >> 24), UInt8((n >> 16) & 0xFF), UInt8((n >> 8) & 0xFF), UInt8(n & 0xFF), 0, 0]
        frame += text
        // the tag's size, without its header, in four 7-bit bytes ("syncsafe")
        let size = UInt32(frame.count)
        var tag: [UInt8] = Array("ID3".utf8) + [3, 0, 0]
        tag += [UInt8((size >> 21) & 0x7F), UInt8((size >> 14) & 0x7F), UInt8((size >> 7) & 0x7F), UInt8(size & 0x7F)]
        return tag + frame
    }
}
