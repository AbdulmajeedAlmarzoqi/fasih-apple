import AVFoundation
import Foundation

/// A converted file's audio, decoded a block at a time from any point: what the preview plays. Never the whole file
/// in memory (a book can be many hours long).
protocol PreviewSource: AnyObject {
    /// Float samples, not interleaved, at the file's own rate and channel count.
    var format: AVAudioFormat { get }
    /// The frames in the file.
    var length: Int64 { get }
    /// What it is, for diagnostics: the kind of file, its rate and channels (never its name).
    var summary: String { get }
    /// Reading goes on from `frame` (clamped to the file).
    func seek(to frame: Int64) throws
    /// Fills `buffer` from where reading is; its `frameLength` is the frames read, 0 at the end.
    func read(into buffer: AVAudioPCMBuffer) throws
}

enum PreviewSourceError: Error, Equatable {
    /// Not an audio file the preview reads, or a layout it doesn't play (more than two channels).
    case unsupported
    /// The file's structure is broken.
    case damaged
    /// The file has no audio.
    case empty
}

enum PreviewSources {
    /// The source for a file: Ogg Opus through `OggOpusSource`, anything else through the system (`AVAudioFile`).
    ///
    /// The system reads Ogg Opus too, but not well enough for a player (macOS 27.3, measured on Fasih's speech): after
    /// a seek the first 100 ms come out up to 4 dB louder than when played through, a seek now and then lands a 20 ms
    /// frame off, and AVFoundation's duration leaves out the end trim. Fasih's page reader with libopus seeks to the
    /// sample, and the same way on every system version the app supports.
    static func open(_ url: URL) throws -> PreviewSource {
        if try isOgg(url) { return try OggOpusSource(url: url) }
        return try SystemAudioSource(url: url)
    }

    /// Whether the file starts with an Ogg page, whatever its name says.
    static func isOgg(_ url: URL) throws -> Bool {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let head = try handle.read(upToCount: 4) ?? Data()
        return head == Data("OggS".utf8)
    }
}

/// MP3, M4A and WAV: Apple's decoders through `AVAudioFile`, which reads them a block at a time and seeks to the sample
/// (they account for the encoders' priming and padding, which M4A files and the MP3 files' Info frame record).
final class SystemAudioSource: PreviewSource {
    let format: AVAudioFormat
    let length: Int64
    let summary: String
    private let file: AVAudioFile

    init(url: URL) throws {
        file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        format = file.processingFormat
        length = file.length
        guard format.sampleRate > 0, (1...2).contains(format.channelCount) else { throw PreviewSourceError.unsupported }
        guard length > 0 else { throw PreviewSourceError.empty }
        let kind = file.fileFormat.streamDescription.pointee.mFormatID
        summary = "\(Self.name(kind)), \(Int(format.sampleRate)) Hz, \(format.channelCount) ch"
    }

    func seek(to frame: Int64) throws {
        file.framePosition = min(max(0, frame), length)
    }

    func read(into buffer: AVAudioPCMBuffer) throws {
        buffer.frameLength = 0
        let left = length - file.framePosition
        guard left > 0 else { return }
        try file.read(into: buffer, frameCount: AVAudioFrameCount(min(Int64(buffer.frameCapacity), left)))
    }

    private static func name(_ id: AudioFormatID) -> String {
        switch id {
        case kAudioFormatMPEGLayer3: "MP3"
        case kAudioFormatMPEG4AAC: "AAC"
        case kAudioFormatLinearPCM: "PCM"
        default: "format \(id)"
        }
    }
}
