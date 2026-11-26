import Foundation
import XCTest
@testable import FasihKit

/// Voice archives must unpack wherever the destination folder is, including the
/// `/private/var/...` containers of iPhone and iPad, while archives whose entries would
/// leave the folder are still refused.
final class ZipArchiveTests: XCTestCase {
    /// A ZIP of stored (uncompressed) entries, built in memory.
    static func makeZip(_ files: [(String, Data)]) -> Data {
        var out = Data(), central = Data()
        func u16(_ v: Int, _ d: inout Data) { d.append(UInt8(v & 0xff)); d.append(UInt8((v >> 8) & 0xff)) }
        func u32(_ v: Int, _ d: inout Data) { u16(v & 0xffff, &d); u16((v >> 16) & 0xffff, &d) }
        func crc32(_ data: Data) -> Int {
            var c: UInt32 = 0xffff_ffff
            for b in data {
                c ^= UInt32(b)
                for _ in 0..<8 { c = (c & 1) != 0 ? (c >> 1) ^ 0xedb8_8320 : c >> 1 }
            }
            return Int(c ^ 0xffff_ffff)
        }
        for (name, body) in files {
            let n = Data(name.utf8), offset = out.count, crc = crc32(body)
            u32(0x04034b50, &out); u16(20, &out); u16(0, &out); u16(0, &out); u16(0, &out); u16(0, &out)
            u32(crc, &out); u32(body.count, &out); u32(body.count, &out); u16(n.count, &out); u16(0, &out)
            out.append(n); out.append(body)
            u32(0x02014b50, &central); u16(20, &central); u16(20, &central); u16(0, &central); u16(0, &central)
            u16(0, &central); u16(0, &central); u32(crc, &central); u32(body.count, &central); u32(body.count, &central)
            u16(n.count, &central); u16(0, &central); u16(0, &central); u16(0, &central); u16(0, &central)
            u32(0, &central); u32(offset, &central); central.append(n)
        }
        let cdOffset = out.count
        out.append(central)
        u32(0x06054b50, &out); u16(0, &out); u16(0, &out); u16(files.count, &out); u16(files.count, &out)
        u32(central.count, &out); u32(cdOffset, &out); u16(0, &out)
        return out
    }

    /// A new, existing folder addressed through `/private/var/...`, as app containers are on
    /// iPhone and iPad.
    func privateVarFolder() throws -> URL {
        let tmp = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path
        XCTAssertTrue(tmp.hasPrefix("/var/") || tmp.hasPrefix("/private/var/"), "unexpected temporary folder \(tmp)")
        let base = tmp.hasPrefix("/private") ? tmp : "/private" + tmp
        let folder = URL(fileURLWithPath: base).appendingPathComponent("fasih-zip-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    func testSafeComponents() {
        XCTAssertEqual(ZipArchive.safeComponents(of: "data/voice.info"), ["data", "voice.info"])
        XCTAssertEqual(ZipArchive.safeComponents(of: "./data//24000/bpf.txt"), ["data", "24000", "bpf.txt"])
        XCTAssertEqual(ZipArchive.safeComponents(of: "variants/"), ["variants"])
        XCTAssertEqual(ZipArchive.safeComponents(of: "data\\voice.params"), ["data", "voice.params"])
        XCTAssertEqual(ZipArchive.safeComponents(of: "..data/x..y"), ["..data", "x..y"])
        XCTAssertNil(ZipArchive.safeComponents(of: "../evil"))
        XCTAssertNil(ZipArchive.safeComponents(of: "data/../../evil"))
        XCTAssertNil(ZipArchive.safeComponents(of: "data\\..\\..\\evil"))
        XCTAssertNil(ZipArchive.safeComponents(of: "/etc/passwd"))
        XCTAssertNil(ZipArchive.safeComponents(of: "\\evil"))
        XCTAssertNil(ZipArchive.safeComponents(of: "C:/evil"))
        XCTAssertNil(ZipArchive.safeComponents(of: "data/a\0b"))
    }

    /// The bug users met: "The archive contains an unsafe path: data/voice.info."
    func testExtractsIntoPrivateVarFolder() throws {
        let folder = try privateVarFolder()
        let zip = Self.makeZip([("data/voice.info", Data("name=Evan\n".utf8)),
                                ("data/24000/bpf.txt", Data("1 2 3\n".utf8)),
                                ("variants/", Data()),
                                ("variants/base.data", Data([0, 1, 2, 3]))])
        try ZipArchive(data: zip).extract(to: folder)
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("data/voice.info"), encoding: .utf8), "name=Evan\n")
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("variants/base.data")), Data([0, 1, 2, 3]))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("data/24000/bpf.txt").path))
    }

    /// A destination that does not exist yet is created.
    func testExtractsIntoNewFolder() throws {
        let folder = try privateVarFolder().appendingPathComponent("data")
        try ZipArchive(data: Self.makeZip([("voice.info", Data("x".utf8))])).extract(to: folder)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("voice.info").path))
    }

    func testRefusesEntriesThatLeaveTheFolder() throws {
        for evil in ["../evil.txt", "data/../../evil.txt", "/tmp/evil.txt", "data\\..\\..\\evil.txt"] {
            let folder = try privateVarFolder()
            let zip = Self.makeZip([("data/voice.info", Data("ok".utf8)), (evil, Data("bad".utf8))])
            XCTAssertThrowsError(try ZipArchive(data: zip).extract(to: folder), evil) { error in
                guard case ZipArchive.ZipError.unsafePath = error else { return XCTFail("\(evil): \(error)") }
            }
            let parent = folder.deletingLastPathComponent()
            XCTAssertFalse(FileManager.default.fileExists(atPath: parent.appendingPathComponent("evil.txt").path), evil)
        }
    }
}
