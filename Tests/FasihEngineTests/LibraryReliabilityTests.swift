import FasihKit
import Foundation
import XCTest

final class LibraryReliabilityTests: XCTestCase {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-library-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testUnknownAndOutOfRangeDownloadSizes() {
        XCTAssertTrue(DownloadSafety.validSize(nil))
        XCTAssertTrue(DownloadSafety.validSize(Int(DownloadSafety.maxDownload)))
        XCTAssertFalse(DownloadSafety.validSize(-1))
        XCTAssertFalse(DownloadSafety.validSize(Int.max))
        XCTAssertFalse(DownloadSafety.validSize(Int(DownloadSafety.maxDownload) + 1))
    }

    func testCancelledDuringVerificationDoesNotProcessTheRestOfTheFile() throws {
        let url = try directory().appendingPathComponent("model")
        try Data(repeating: 0x61, count: 4 << 20).write(to: url)
        var calls = 0
        XCTAssertThrowsError(try DownloadSafety.matches(url, [.sha256("unused")], cancelled: {
            calls += 1
            return calls == 3
        })) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(calls, 3)
    }

    func testFailedNetworkUploadLeavesPreviousCopyAndDate() throws {
        let root = try directory()
        let folder = VoiceSync.Folder(root: root)
        let source = root.appendingPathComponent("local")
        let old = Data("first".utf8), new = Data("second".utf8)
        let key = "pack-test"
        try old.write(to: source)
        try folder.uploadNetwork(key, from: source)
        XCTAssertThrowsError(try folder.uploadNetwork(key, from: root.appendingPathComponent("gone")))
        XCTAssertEqual(try Data(contentsOf: folder.network(key)), old)
        try new.write(to: source)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: source.path)
        try folder.uploadNetwork(key, from: source)
        XCTAssertEqual(try Data(contentsOf: folder.network(key)), new)
        let stamp = try folder.network(key).resourceValues(forKeys: [.contentModificationDateKey])
        XCTAssertEqual(stamp.contentModificationDate, date)
    }

    func testConflictingCloudCopyCannotRemoveAPackOrItsNetwork() throws {
        let folder = VoiceSync.Folder(root: try directory())
        try folder.remove("pack-first")
        try folder.removeNetwork("pack-first")
        try FileManager.default.copyItem(at: folder.removal("pack-first"), to: folder.removal("pack-second"))
        try FileManager.default.copyItem(at: folder.networkRemoval("pack-first"), to: folder.networkRemoval("pack-second"))
        XCTAssertThrowsError(try folder.readRemoval(folder.removal("pack-second")))
        XCTAssertThrowsError(try folder.readNetworkRemoval(folder.networkRemoval("pack-second")))
        XCTAssertEqual(folder.list().removals.map(\.key), ["pack-first"])
        XCTAssertEqual(folder.listNetworkRemovals().map(\.key), ["pack-first"])
    }
}
