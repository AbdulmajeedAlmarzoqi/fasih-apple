import Foundation

/// 16-bit PCM WAV files, the format of the trainer's prepared recordings (24 kHz mono, as soundfile writes them).
public enum WAV {
    public struct Audio: Sendable {
        public var samples: [Int16]
        public var rate: Int
    }

    public enum Failure: Error { case notPCM16(String) }

    /// The samples of a mono or multichannel 16-bit PCM file (channels averaged, as the trainer reads recordings).
    public static func read(_ url: URL) throws -> Audio {
        let d = try Data(contentsOf: url, options: .mappedIfSafe)
        func u16(_ o: Int) -> Int { Int(d[o]) | Int(d[o + 1]) << 8 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
        guard d.count >= 12, d.prefix(4) == Data("RIFF".utf8), d[8..<12] == Data("WAVE".utf8) else {
            throw Failure.notPCM16(url.lastPathComponent)
        }
        var o = 12, channels = 1, rate = 0, bits = 0, format = 0
        while o + 8 <= d.count {
            let id = String(decoding: d[o..<o + 4], as: UTF8.self), size = u32(o + 4), body = o + 8
            if id == "fmt " {
                format = u16(body); channels = u16(body + 2); rate = u32(body + 4); bits = u16(body + 14)
            } else if id == "data" {
                guard format == 1 || format == 0xFFFE, bits == 16, channels > 0 else { throw Failure.notPCM16(url.lastPathComponent) }
                let n = min(size, d.count - body) / (2 * channels)
                var out = [Int16](repeating: 0, count: n)
                d.withUnsafeBytes { raw in
                    let p = raw.baseAddress!.advanced(by: body)
                    if channels == 1 {
                        out.withUnsafeMutableBytes { $0.copyMemory(from: UnsafeRawBufferPointer(start: p, count: n * 2)) }
                    } else {
                        for i in 0..<n {
                            var s = 0
                            for c in 0..<channels { s += Int(Int16(littleEndian: p.loadUnaligned(fromByteOffset: (i * channels + c) * 2, as: Int16.self))) }
                            out[i] = Int16(s / channels)
                        }
                    }
                }
                return Audio(samples: out, rate: rate)
            }
            o = body + size + (size & 1)
        }
        throw Failure.notPCM16(url.lastPathComponent)
    }

    public static func write(_ samples: [Int16], rate: Int, to url: URL) throws {
        var d = Data(capacity: 44 + samples.count * 2)
        func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + samples.count * 2); d.append(contentsOf: Array("WAVEfmt ".utf8))
        u32(16); u16(1); u16(1); u32(rate); u32(rate * 2); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(samples.count * 2)
        samples.withUnsafeBytes { d.append(contentsOf: $0) }
        try d.write(to: url, options: .atomic)
    }
}
