@testable import FasihKit
import Foundation
import XCTest

/// No test may touch the App Group or Application Support of the person running the tests: their voices, settings
/// and diagnostics (a test once removed their neural voices).
final class TestIsolationTests: XCTestCase {
    func testTestsNeverUseTheRealSupportFolder() {
        XCTAssertTrue(FasihPaths.isRunningTests)
        let temporary = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path
        let support = FasihPaths.shared.supportDirectory.resolvingSymlinksInPath().path
        XCTAssertTrue(support.hasPrefix(temporary), support)
        XCTAssertFalse(support.contains("Group Containers"), support)
    }

    func testSettingAFolderTakesEffectAtOnce() {
        let before = FasihPaths.overrideSupport
        defer { FasihPaths.overrideSupport = before }
        _ = FasihPaths.shared.packs
        let mine = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-isolation-\(UUID().uuidString)")
        FasihPaths.overrideSupport = mine
        XCTAssertEqual(FasihPaths.shared.supportDirectory.standardizedFileURL, mine.standardizedFileURL)
        XCTAssertTrue(FasihPaths.shared.packs.path.hasPrefix(mine.path))
        try? FileManager.default.removeItem(at: mine)
    }
}
