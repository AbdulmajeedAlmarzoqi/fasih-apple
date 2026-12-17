@testable import FasihKit
import Foundation
import XCTest

/// A damaged or hostile archive (a Word file, a book, a voice file) throws; it never stops the app.
final class ZipDamageTests: XCTestCase {
    /// Little-endian bytes.
    func le(_ v: UInt64, _ n: Int) -> [UInt8] { (0..<n).map { UInt8((v >> (8 * UInt64($0))) & 0xFF) } }

    /// An end-of-central-directory record with nothing before it but `prefix`.
    func archive(prefix: [UInt8], count: UInt16 = 1, offset: UInt32 = 0) -> Data {
        Data(prefix + le(0x06054b50, 4) + le(0, 4) + le(UInt64(count), 2) + le(UInt64(count), 2)
             + le(46, 4) + le(UInt64(offset), 4) + le(0, 2))
    }

    func assertThrows(_ d: Data, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try ZipArchive(data: d), message, file: file, line: line)
    }

    func testAZIP64LocatorWithAHugeOffsetThrows() {
        // locator: signature, disk, offset of the ZIP64 end record (high bit set), disks
        let locator = le(0x07064b50, 4) + le(0, 4) + le(0xFFFF_FFFF_FFFF_FFF0, 8) + le(1, 4)
        assertThrows(archive(prefix: locator), "an offset past Int.max")
        let near = le(0x07064b50, 4) + le(0, 4) + le(UInt64(Int.max - 10), 8) + le(1, 4)
        assertThrows(archive(prefix: near), "an offset that overflows when added to")
    }

    func testAZIP64EndRecordWithHugeCountsThrows() {
        // a ZIP64 end record at 0 with an entry count and directory offset beyond any file
        var end = le(0x06064b50, 4) + le(44, 8) + le(45, 2) + le(45, 2) + le(0, 4) + le(0, 4)
        end += le(0xFFFF_FFFF_FFFF, 8) + le(0xFFFF_FFFF_FFFF, 8) + le(0, 8) + le(0xFFFF_FFFF_FFFF_FFFF, 8)
        let locator = le(0x07064b50, 4) + le(0, 4) + le(0, 8) + le(1, 4)
        assertThrows(archive(prefix: end + locator), "counts beyond the file")
    }

    func testADirectoryOffsetPastTheEndThrows() {
        assertThrows(archive(prefix: [], count: 3, offset: 0xFFFF_FFF0), "a directory past the end")
        assertThrows(archive(prefix: [], count: 0xFFFF, offset: 0), "more entries than the file can hold")
    }

    func testAnEntryWithAHugeZIP64SizeThrowsWhenRead() throws {
        // one central directory entry, stored, with a ZIP64 extra field claiming a size past any allocation
        let name = Array("a".utf8)
        let extra = le(0x0001, 2) + le(16, 2) + le(UInt64(1) << 40, 8) + le(10, 8)
        var cd = le(0x02014b50, 4) + le(20, 2) + le(20, 2) + le(0, 2) + le(0, 2) + le(0, 4) + le(0, 4)
        cd += le(0xFFFF_FFFF, 4) + le(0xFFFF_FFFF, 4) + le(UInt64(name.count), 2) + le(UInt64(extra.count), 2) + le(0, 2)
        cd += le(0, 2) + le(0, 2) + le(0, 4) + le(0, 4) + name + extra
        let local = le(0x04034b50, 4) + [UInt8](repeating: 0, count: 26)
        // the directory starts after the local header
        let fixed = Data(local + cd + le(0x06054b50, 4) + le(0, 4) + le(1, 2) + le(1, 2)
                         + le(UInt64(cd.count), 4) + le(UInt64(local.count), 4) + le(0, 2))
        let zip = try ZipArchive(data: fixed)
        XCTAssertEqual(zip.entries.count, 1)
        XCTAssertThrowsError(try zip.contents(of: zip.entries[0]))
    }
}
