import Foundation

/// 16-bit mono PCM in a WAV file. The header keeps room (a JUNK chunk) for RF64's ds64 chunk, which takes its place
/// when the sound passes the 4 GB a RIFF file can hold (about 24 hours at 24 kHz), as EBU Tech 3306 describes.
final class WAVWriter: AudioFileWriter {
    let sampleRate: Int
    private(set) var framesWritten: Int64 = 0
    private let file: FileOutput
    /// RIFF header (12) + JUNK chunk (8 + 28) + fmt chunk (8 + 16) + data chunk header (8).
    static let headerSize = 80

    init(url: URL, sampleRate: Int) throws {
        self.sampleRate = sampleRate
        file = try FileOutput(url: url)
        try file.write(Self.header(sampleRate: sampleRate, dataBytes: 0).data)
    }

    /// The header for `dataBytes` bytes of samples: WAV up to 4 GB, RF64 beyond.
    static func header(sampleRate: Int, dataBytes: UInt64) -> ByteWriter {
        let riffSize = UInt64(headerSize - 8) + dataBytes
        let rf64 = riffSize > UInt64(UInt32.max)
        var w = ByteWriter()
        w.ascii(rf64 ? "RF64" : "RIFF")
        w.u32(rf64 ? UInt32.max : UInt32(riffSize))
        w.ascii("WAVE")
        // ds64 (RF64) or JUNK of the same size (WAV): the 64-bit sizes, and an empty table
        w.ascii(rf64 ? "ds64" : "JUNK")
        w.u32(28)
        if rf64 {
            w.u64(riffSize)
            w.u64(dataBytes)
            w.u64(dataBytes / 2)
            w.u32(0)
        } else {
            w.append([UInt8](repeating: 0, count: 28))
        }
        w.ascii("fmt ")
        w.u32(16)
        w.u16(1)                              // PCM
        w.u16(1)                              // mono
        w.u32(UInt32(sampleRate))
        w.u32(UInt32(sampleRate * 2))         // bytes per second
        w.u16(2)                              // bytes per frame
        w.u16(16)                             // bits per sample
        w.ascii("data")
        w.u32(rf64 ? UInt32.max : UInt32(dataBytes))
        return w
    }

    func write(_ samples: UnsafeBufferPointer<Int16>) throws {
        guard !samples.isEmpty else { return }
        #if _endian(big)
        let le = samples.map { $0.littleEndian }
        try le.withUnsafeBytes { try file.write($0) }
        #else
        try file.write(UnsafeRawBufferPointer(samples))
        #endif
        framesWritten += Int64(samples.count)
    }

    func finish() throws {
        try file.overwrite(Self.header(sampleRate: sampleRate, dataBytes: UInt64(framesWritten) * 2).data, at: 0)
        try file.close()
    }

    func abandon() { file.abandon() }
}
