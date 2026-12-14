import Foundation

/// The kinds of audio file Convert to Audio makes (Fasih 2.2's `audio_out.FORMATS`, with M4A added).
public enum AudioFileFormat: String, CaseIterable, Codable, Identifiable, Sendable {
    /// MPEG-1/2 Layer III, by shine (Fasih 2.2's encoder): plays everywhere.
    case mp3
    /// AAC in an MPEG-4 file, by Apple's encoder.
    case m4a
    /// Opus in an Ogg file, by libopus: the smallest files.
    case opus
    /// 16-bit PCM, not compressed.
    case wav

    public var id: String { rawValue }

    public var fileExtension: String { rawValue }

    /// The bit rates offered, in kbps; none for WAV. MP3's stop at 160, the most MPEG-2 (16, 22.05 and 24 kHz) has;
    /// AAC's at 24 kHz mono are those Apple's encoder takes, from 32; Opus's are Fasih 2.2's.
    public var bitrates: [Int] {
        switch self {
        case .mp3: [32, 48, 64, 96, 128, 160]
        case .m4a: [32, 48, 64]
        case .opus: [16, 24, 32, 48, 64]
        case .wav: []
        }
    }

    /// The bit rate chosen until another is: Fasih 2.2's for MP3 and Opus.
    public var defaultBitrate: Int? {
        switch self {
        case .mp3: 64
        case .m4a: 48
        case .opus: 32
        case .wav: nil
        }
    }

    /// The bit rate to use for `kbps`: itself if offered, else the nearest offered one.
    public func bitrate(near kbps: Int?) -> Int? {
        guard let kbps, !bitrates.isEmpty else { return defaultBitrate }
        return bitrates.min { abs($0 - kbps) < abs($1 - kbps) }
    }

    /// Bytes per second of audio at a bit rate (WAV: 16-bit samples at `sampleRate`), for an estimate of the size.
    public func bytesPerSecond(bitrate kbps: Int?, sampleRate: Int = 24000) -> Double {
        if self == .wav { return Double(sampleRate * 2) }
        return Double(kbps ?? defaultBitrate ?? 64) * 1000 / 8
    }
}

/// What one file is made with.
public struct AudioFileSettings: Equatable, Sendable {
    public var format: AudioFileFormat
    /// kbps; ignored for WAV.
    public var bitrate: Int?
    /// The title written in the file's tags (Opus and MP3), when not empty.
    public var title: String

    public init(format: AudioFileFormat, bitrate: Int? = nil, title: String = "") {
        self.format = format
        self.bitrate = format.bitrate(near: bitrate)
        self.title = title
    }
}

/// Where the sound of a conversion goes: 16-bit mono samples in, a file out, written as they come (a book is never
/// held in memory).
public protocol AudioFileWriter: AnyObject {
    var sampleRate: Int { get }
    /// Samples written so far.
    var framesWritten: Int64 { get }
    func write(_ samples: UnsafeBufferPointer<Int16>) throws
    /// Completes the file (the encoder's last frames, the header's sizes). Call it once.
    func finish() throws
    /// Closes the file without completing it, after an error or a cancel; the caller removes it.
    func abandon()
}

public extension AudioFileWriter {
    func write(_ samples: [Int16]) throws {
        try samples.withUnsafeBufferPointer { try write($0) }
    }

    /// `frames` samples of silence.
    func writeSilence(frames: Int) throws {
        guard frames > 0 else { return }
        let zeros = [Int16](repeating: 0, count: min(frames, 4800))
        var left = frames
        while left > 0 {
            let n = min(left, zeros.count)
            try zeros.withUnsafeBufferPointer { try write(UnsafeBufferPointer(rebasing: $0[0..<n])) }
            left -= n
        }
    }

    /// The audio written, in seconds.
    var duration: TimeInterval { Double(framesWritten) / Double(sampleRate) }
}

public enum AudioFileWriters {
    /// A writer for these settings, creating (or replacing) the file at `url`.
    public static func make(_ settings: AudioFileSettings, url: URL, sampleRate: Int) throws -> AudioFileWriter {
        switch settings.format {
        case .wav: try WAVWriter(url: url, sampleRate: sampleRate)
        case .mp3: try MP3Writer(url: url, sampleRate: sampleRate, kbps: settings.bitrate ?? 64, title: settings.title)
        case .opus: try OggOpusWriter(url: url, sampleRate: sampleRate, kbps: settings.bitrate ?? 32, title: settings.title)
        case .m4a: try M4AWriter(url: url, sampleRate: sampleRate, kbps: settings.bitrate ?? 48)
        }
    }
}

/// Why a file could not be written.
public enum AudioFileError: Error, Equatable {
    /// The encoder refused these settings, or failed.
    case encoder(String)
    /// The file could not be created.
    case cannotCreate
}

/// A file written front to back through a buffer, whose beginning (a header) can be written again at the end.
final class FileOutput {
    let url: URL
    private let handle: FileHandle
    private var buffer = Data()
    /// Bytes written so far, the buffer included.
    private(set) var length: UInt64 = 0
    private static let bufferSize = 1 << 18

    init(url: URL) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw AudioFileError.cannotCreate }
        self.url = url
        handle = try FileHandle(forWritingTo: url)
        buffer.reserveCapacity(Self.bufferSize)
    }

    func write(_ bytes: UnsafeRawBufferPointer) throws {
        guard bytes.count > 0 else { return }
        buffer.append(bytes.bindMemory(to: UInt8.self))
        length += UInt64(bytes.count)
        if buffer.count >= Self.bufferSize { try flush() }
    }

    func write(_ data: Data) throws {
        try data.withUnsafeBytes { try write($0) }
    }

    func write(_ bytes: [UInt8]) throws {
        try bytes.withUnsafeBytes { try write($0) }
    }

    func flush() throws {
        guard !buffer.isEmpty else { return }
        try handle.write(contentsOf: buffer)
        buffer.removeAll(keepingCapacity: true)
    }

    /// Writes `data` over what is at `position`, then goes on at the end.
    func overwrite(_ data: Data, at position: UInt64) throws {
        try flush()
        try handle.seek(toOffset: position)
        try handle.write(contentsOf: data)
        try handle.seekToEnd()
    }

    func close() throws {
        defer { try? handle.close() }
        try flush()
        try handle.synchronize()
    }

    func abandon() {
        try? handle.close()
    }
}

/// Little-endian bytes, as RIFF and Ogg write them.
struct ByteWriter {
    var bytes: [UInt8] = []
    mutating func ascii(_ s: String) { bytes += Array(s.utf8) }
    mutating func u8(_ v: UInt8) { bytes.append(v) }
    mutating func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { bytes += $0 } }
    mutating func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { bytes += $0 } }
    mutating func u64(_ v: UInt64) { withUnsafeBytes(of: v.littleEndian) { bytes += $0 } }
    mutating func append(_ b: [UInt8]) { bytes += b }
    var data: Data { Data(bytes) }
}
