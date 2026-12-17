@testable import FasihEngine
import Foundation
import XCTest

/// Fasih 2.22's tests/test_voice_patch.py (d7bb154): a voice pack's variant patch (FPAT) is checked before it is applied.
/// An edit past the end of voice.data was appended to it and a cut patch stopped the writing, so a damaged pack made a
/// corrupt voice, or none; it is now left out, and the voice is written with the other patches.
final class VoicePatchTests: XCTestCase {
    static func patch(_ items: [(UInt64, [UInt8])], count: UInt32? = nil) -> Data {
        var d = Data("FPAT".utf8)
        withUnsafeBytes(of: (count ?? UInt32(items.count)).littleEndian) { d.append(contentsOf: $0) }
        for (off, bytes) in items {
            withUnsafeBytes(of: off.littleEndian) { d.append(contentsOf: $0) }
            withUnsafeBytes(of: UInt32(bytes.count).littleEndian) { d.append(contentsOf: $0) }
            d.append(contentsOf: bytes)
        }
        return d
    }

    static func edits(_ p: Data, _ size: Int) -> [[UInt8]]? {
        VoiceWriter.patchEdits(p, size: size).map { $0.map { [UInt8]("\($0.offset):".utf8) + [UInt8]($0.bytes) } }
    }

    func testPatchEdits() {
        let ab = [UInt8]("ab".utf8), xyz = [UInt8]("xyz".utf8)
        XCTAssertEqual(Self.edits(Self.patch([(0, ab), (8, xyz)]), 16), [[UInt8]("0:ab".utf8), [UInt8]("8:xyz".utf8)],
                       "a good patch gives its edits")
        XCTAssertEqual(Self.edits(Self.patch([(14, ab)]), 16), [[UInt8]("14:ab".utf8)], "an edit that ends at the end is fine")
        XCTAssertNil(Self.edits(Self.patch([(15, ab)]), 16), "an edit past the end is refused")
        XCTAssertNil(Self.edits(Self.patch([(1 << 40, [UInt8]("a".utf8))]), 16), "an offset far past the end is refused")
        XCTAssertNil(Self.edits(Self.patch([(UInt64.max - 1, ab)]), 16), "an offset that overflows is refused")
        XCTAssertNil(Self.edits(Self.patch([(0, [UInt8]("abcd".utf8))]).dropLast(2), 16), "a cut patch is refused")
        XCTAssertNil(Self.edits(Self.patch([(0, [UInt8]("a".utf8))], count: 1 << 30), 16), "a count larger than the patch is refused")
        XCTAssertNil(Self.edits(Self.patch([(0, [UInt8]("a".utf8))]) + Data("junk".utf8), 16), "bytes after the last edit are refused")
        XCTAssertNil(Self.edits(Data("NOPE".utf8) + Data(count: 8), 16), "a file that is not a patch is refused")
        XCTAssertNil(Self.edits(Data("FP".utf8), 16))
        XCTAssertEqual(Self.edits(Self.patch([]), 16), [], "an empty patch has no edits")
    }

    /// The voice writer leaves a damaged patch out, applies the others, and says which it left out.
    func testTheWriterLeavesADamagedPatchOut() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("VoicePatchTests-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let pack = root.appendingPathComponent("pack"), out = root.appendingPathComponent("out")
        let variants = pack.appendingPathComponent("variants")
        try fm.createDirectory(at: variants, withIntermediateDirectories: true)
        try fm.createDirectory(at: pack.appendingPathComponent("data/24000"), withIntermediateDirectories: true)
        try Data(count: 16).write(to: variants.appendingPathComponent("base.data"))
        try Self.patch([(15, [UInt8]("zz".utf8))]).write(to: variants.appendingPathComponent("b6.patch"))      // past the end
        try Self.patch([(2, [UInt8]("ok".utf8))]).write(to: variants.appendingPathComponent("repair.patch"))
        var q = VoiceQuality()
        q.breathiness = .less
        q.consonantRepair = true
        let leftOut = try VoiceWriter.write(pack: pack, output: out, quality: q)
        XCTAssertEqual(leftOut, ["b6.patch"])
        let model = try Data(contentsOf: out.appendingPathComponent("24000/voice.data"))
        XCTAssertEqual(model.count, 16, "nothing appended")
        XCTAssertEqual([UInt8](model), [0, 0] + [UInt8]("ok".utf8) + [UInt8](repeating: 0, count: 12))
        XCTAssertTrue(VoiceWriter.isCurrent(output: out, quality: q))
    }
}
