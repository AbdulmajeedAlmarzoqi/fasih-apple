import CRHVoice
import Foundation

/// The unit table of a premium voice (`data/units.bin`, FSUV0003), which Fasih's packs carry in a
/// form that compresses far better and the engine cannot read: its fixed fields column by column
/// and its join features as codebook indices (`units.bin.q`, FSUQ0003), or, in older packs, the
/// whole table column by column (`units.bin.t`, FSUT0003). Ports of `_unpack_vq_units` and
/// `_untranspose_units` (Fasih's `addon_src/globalPlugins/fasihVoices.py`): byte for byte the
/// add-on's result.
public enum UnitTable {
    public enum UnitTableError: Error, LocalizedError {
        case damaged(String)
        case mapNotWritten(String)
        public var errorDescription: String? {
            switch self {
            case .damaged(let f): return "The voice's unit table is damaged (\(f))."
            case .mapNotWritten(let why): return "The voice's unit table could not be prepared (\(why))."
            }
        }
    }

    /// Rebuilds `units.bin` in a premium voice's data folder from `units.bin.t`, then from
    /// `units.bin.q`, deleting each source, as the add-on does after unpacking a pack.
    public static func rebuild(in data: URL) throws {
        let fm = FileManager.default
        let out = data.appendingPathComponent("units.bin")
        for (name, decode) in [("units.bin.t", untranspose), ("units.bin.q", unpackQuantized)] as [(String, (Data) throws -> Data)] {
            let src = data.appendingPathComponent(name)
            guard fm.fileExists(atPath: src.path) else { continue }
            let table = try autoreleasepool { try decode(try Data(contentsOf: src, options: .alwaysMapped)) }
            let tmp = data.appendingPathComponent("units.bin.tmp")
            try table.write(to: tmp)
            if fm.fileExists(atPath: out.path) { try fm.removeItem(at: out) }
            try fm.moveItem(at: tmp, to: out)
            try fm.removeItem(at: src)
        }
    }

    /// The header: unit, utterance, join-dimension and context counts, and the length of the part
    /// every form keeps as it is (magic, counts, sd[jd], the utterances, the shared-edge bitmask).
    struct Header {
        var nu, nutt, jd, nc: Int
        var headerLength: Int { 28 + 4 * jd + 20 * nutt + (nu + 7) / 8 }
    }

    static func header(_ d: UnsafeRawBufferPointer, magic: String) throws -> Header {
        guard d.count >= 28, String(decoding: d[0..<8], as: UTF8.self) == magic else { throw UnitTableError.damaged(magic) }
        let h = Header(nu: Int(u32(d, 8)), nutt: Int(u32(d, 12)), jd: Int(u32(d, 16)), nc: Int(u32(d, 20)))
        guard h.headerLength <= d.count else { throw UnitTableError.damaged(magic) }
        return h
    }

    @inline(__always)
    static func u32(_ d: UnsafeRawBufferPointer, _ o: Int) -> UInt32 {
        UInt32(d[o]) | UInt32(d[o + 1]) << 8 | UInt32(d[o + 2]) << 16 | UInt32(d[o + 3]) << 24
    }

    /// `_untranspose_units`: FSUT0003 (fixed-size records column by column) → FSUV0003.
    public static func untranspose(_ input: Data) throws -> Data {
        try input.withUnsafeBytes { d -> Data in
            let h = try header(d, magic: "FSUT0003")
            let rec = 16 + h.nc + 2 * (h.jd + 1), hl = h.headerLength
            guard hl + h.nu * rec <= d.count else { throw UnitTableError.damaged("FSUT0003") }
            var out = Data(count: d.count)
            out.withUnsafeMutableBytes { o in
                o.copyMemory(from: d)
                o.copyBytes(from: Array("FSUV0003".utf8))
                for j in 0..<rec {
                    let column = hl + j * h.nu
                    for k in 0..<h.nu { o[hl + j + k * rec] = d[column + k] }
                }
            }
            return out
        }
    }

    /// `_unpack_vq_units`: FSUQ0003 (fixed fields column by column, join features as one code per
    /// edge and dimension group, with each group's 256-entry codebook) → FSUV0003.
    public static func unpackQuantized(_ input: Data) throws -> Data {
        try input.withUnsafeBytes { d -> Data in
            let bad = UnitTableError.damaged("FSUQ0003")
            let h = try header(d, magic: "FSUQ0003")
            let dims = h.jd + 1, rec = 16 + h.nc + 2 * dims, hl = h.headerLength, fixed = 16 + h.nc
            var p = hl
            guard p + 8 <= d.count else { throw bad }
            let groupCount = Int(u32(d, p)), nrest = Int(u32(d, p + 4))
            p += 8
            var groups: [(start: Int, length: Int, book: Int)] = []
            for _ in 0..<groupCount {
                guard p + 8 <= d.count else { throw bad }
                let g0 = Int(u32(d, p)), gl = Int(u32(d, p + 4))
                p += 8
                guard g0 + gl <= dims, p + 256 * 2 * gl <= d.count else { throw bad }
                groups.append((g0, gl, p))
                p += 256 * 2 * gl
            }
            let edges = h.nu + nrest
            guard p + fixed * h.nu + groups.count * edges <= d.count else { throw bad }
            var out = Data(count: hl + h.nu * rec + nrest * 2 * dims)
            out.withUnsafeMutableBytes { o in
                o.copyBytes(from: Array("FSUV0003".utf8))
                UnsafeMutableRawBufferPointer(rebasing: o[8..<hl]).copyMemory(from: UnsafeRawBufferPointer(rebasing: d[8..<hl]))
                // the fixed fields: column j of the units goes to byte j of every record
                for j in 0..<fixed {
                    let column = p + j * h.nu
                    for k in 0..<h.nu { o[hl + j + k * rec] = d[column + k] }
                }
                p += fixed * h.nu
                // the join features: each edge's code picks 2·gl bytes of its group's codebook; the
                // units' edges sit in their records, the unshared right edges after them
                let rbase = hl + h.nu * rec
                for (gi, g) in groups.enumerated() {
                    let codes = p + gi * edges, width = 2 * g.length
                    for e in 0..<edges {
                        let entry = g.book + Int(d[codes + e]) * width
                        let dest = e < h.nu ? hl + fixed + 2 * g.start + e * rec
                                            : rbase + 2 * g.start + (e - h.nu) * 2 * dims
                        UnsafeMutableRawBufferPointer(rebasing: o[dest..<(dest + width)])
                            .copyMemory(from: UnsafeRawBufferPointer(rebasing: d[entry..<(entry + width)]))
                    }
                }
            }
            return out
        }
    }
}

extension UnitTable {
    /// Writes `units.map` in a premium voice's data folder: the unit table, its indexes, the pitch marks and the
    /// packet offsets, laid out as the engine uses them (`fasih_units_write_map`). The engine then maps it read-only
    /// instead of building them in memory: about 190 MB for a 13-hour voice, which the system counted against the
    /// speech extension's limit, become clean memory it does not count and can take back. For a moment it takes as
    /// much memory as the voice did before: the app does it, never the extension.
    public static func writeMap(in data: URL) throws {
        var error = [CChar](repeating: 0, count: 512)
        guard fasih_units_write_map(data.path, &error, UInt(error.count)) == 0 else {
            throw UnitTableError.mapNotWritten(String(cString: error))
        }
    }

    /// Whether the folder's `units.map` was made from its present files by this engine.
    public static func mapIsCurrent(in data: URL) -> Bool {
        fasih_units_map_is_current(data.path) == 1
    }
}
