import Foundation

/// Tools/resources/fst_map.cpp, for the language packs the app downloads (Fasih 2.2's German, Norwegian and Turkish):
/// an RHVoice FST file rewritten in the layout the engine maps instead of reading (`fst::load_mapped`, the
/// fasih-apple-compact-fst patch). The bundled languages are converted when the app is built; a downloaded language is
/// converted when it is installed, so its dictionary (German's and Norwegian's have over half a million words) takes
/// none of the speech extension's memory, as the bundled English and French ones do. The output is the tool's, byte
/// for byte.
///
/// RHVoice's format, big-endian: per part an alphabet (u16 number of symbols, each a u8 length and its bytes) and its
/// states (u32 number of states; each a u8 final flag, a u32 number of arcs and its arcs: u32 target, u16 input symbol,
/// u16 output symbol); after the first part, optionally a u8 number of further parts. The mapped layout, little-endian
/// (every Apple device), each section aligned to 8 bytes: "FASIHFST", u32 version 1, u32 0x01020304, u32 number of
/// parts, u32 0; per part u64 alphabet offset, alphabet size, number of states, index offset and arcs offset; then the
/// sections.
public enum FSTMap {
    public enum Failure: Error, Equatable {
        case truncated(Int), tooMany, arcToNowhere, trailingBytes
    }

    static let magic = Array("FASIHFST".utf8)

    /// Whether a file's bytes are already in the mapped layout.
    public static func isMapped(_ data: Data) -> Bool { data.count >= 8 && Array(data.prefix(8)) == magic }

    /// Converts a file in place; a file already converted is left as it is.
    public static func convertFile(at url: URL) throws {
        let data = try Data(contentsOf: url)
        if isMapped(data) { return }
        try convert(data).write(to: url, options: .atomic)
    }

    private struct Reader {
        let d: [UInt8]
        var at = 0
        func need(_ n: Int) throws { if n > d.count - at { throw Failure.truncated(at) } }
        mutating func u8() throws -> UInt8 { try need(1); defer { at += 1 }; return d[at] }
        mutating func u16() throws -> UInt16 {
            try need(2); defer { at += 2 }
            return UInt16(d[at]) << 8 | UInt16(d[at + 1])
        }
        mutating func u32() throws -> UInt32 {
            try need(4); defer { at += 4 }
            return UInt32(d[at]) << 24 | UInt32(d[at + 1]) << 16 | UInt32(d[at + 2]) << 8 | UInt32(d[at + 3])
        }
        mutating func skip(_ n: Int) throws { try need(n); at += n }
    }

    private struct Part {
        var alphabet: ArraySlice<UInt8>
        /// First arc of each state, the top bit for a final state; then the number of arcs.
        var index: [UInt32]
        /// The arcs as the engine's struct arc: u32 target, u16 input symbol, u16 output symbol, little-endian.
        var arcs: [UInt8]
    }

    private static func readPart(_ r: inout Reader) throws -> Part {
        let start = r.at
        let symbols = try r.u16()
        for _ in 0..<symbols { try r.skip(Int(try r.u8())) }
        let alphabet = r.d[start..<r.at]
        let states = try r.u32()
        guard states < 0x7fff_ffff else { throw Failure.tooMany }
        var index: [UInt32] = []
        index.reserveCapacity(Int(states) + 1)
        var arcs: [UInt8] = []
        var count: UInt64 = 0
        for _ in 0..<states {
            let final = try r.u8() != 0
            let n = try r.u32()
            guard count + UInt64(n) < 0x7fff_ffff else { throw Failure.tooMany }
            index.append(UInt32(count) | (final ? 0x8000_0000 : 0))
            try r.need(Int(n) * 8)
            for _ in 0..<n {
                let target = try r.u32()
                guard target < states else { throw Failure.arcToNowhere }
                let input = try r.u16(), output = try r.u16()
                withUnsafeBytes(of: target.littleEndian) { arcs.append(contentsOf: $0) }
                withUnsafeBytes(of: input.littleEndian) { arcs.append(contentsOf: $0) }
                withUnsafeBytes(of: output.littleEndian) { arcs.append(contentsOf: $0) }
            }
            count += UInt64(n)
        }
        index.append(UInt32(count))
        return Part(alphabet: alphabet, index: index, arcs: arcs)
    }

    /// The mapped layout of an FST file's bytes.
    public static func convert(_ input: Data) throws -> Data {
        var r = Reader(d: [UInt8](input))
        var parts = [try readPart(&r)]
        if r.at < r.d.count {
            let more = try r.u8()
            for _ in 0..<more { parts.append(try readPart(&r)) }
        }
        guard r.at == r.d.count else { throw Failure.trailingBytes }

        var out = [UInt8](repeating: 0, count: 24 + parts.count * 40)
        func put<T: FixedWidthInteger>(_ at: Int, _ v: T) {
            withUnsafeBytes(of: v.littleEndian) { b in for (i, x) in b.enumerated() { out[at + i] = x } }
        }
        func pad() { out.append(contentsOf: [UInt8](repeating: 0, count: (8 - out.count % 8) % 8)) }
        out.replaceSubrange(0..<8, with: magic)
        put(8, UInt32(1))
        put(12, UInt32(0x0102_0304))
        put(16, UInt32(parts.count))
        for (i, p) in parts.enumerated() {
            let entry = 24 + i * 40
            pad()
            put(entry, UInt64(out.count))
            put(entry + 8, UInt64(p.alphabet.count))
            put(entry + 16, UInt64(p.index.count - 1))
            out.append(contentsOf: p.alphabet)
            pad()
            put(entry + 24, UInt64(out.count))
            for v in p.index { withUnsafeBytes(of: v.littleEndian) { out.append(contentsOf: $0) } }
            pad()
            put(entry + 32, UInt64(out.count))
            out.append(contentsOf: p.arcs)
        }
        return Data(out)
    }
}
