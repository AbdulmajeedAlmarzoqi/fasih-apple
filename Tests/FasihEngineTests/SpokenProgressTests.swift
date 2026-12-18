@testable import FasihKit
import Foundation
import XCTest

/// When Convert to Audio's progress is said to VoiceOver users: each new tenth, at least 20 seconds apart, never its end;
/// 2.23 (upstream 12eac8c, tests/test_spoken_progress.py): only while its window is in front, and back in front the next
/// line says where the work is.
final class SpokenProgressTests: XCTestCase {
    let start = Date(timeIntervalSinceReferenceDate: 1_000_000)
    func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    func testEachTenthAtMostEveryTwentySeconds() {
        var p = SpokenProgress(start: start)
        XCTAssertFalse(p.isDue(fraction: 0.05, inFront: true, now: at(30)), "no new tenth yet")
        XCTAssertFalse(p.isDue(fraction: 0.15, inFront: true, now: at(10)), "too soon after the start")
        XCTAssertTrue(p.isDue(fraction: 0.15, inFront: true, now: at(25)))
        XCTAssertFalse(p.isDue(fraction: 0.18, inFront: true, now: at(60)), "the same tenth")
        XCTAssertFalse(p.isDue(fraction: 0.25, inFront: true, now: at(40)), "too soon after the last line")
        XCTAssertTrue(p.isDue(fraction: 0.25, inFront: true, now: at(45)))
        XCTAssertTrue(p.isDue(fraction: 0.71, inFront: true, now: at(70)), "tenths skipped: said once, where it is")
        XCTAssertEqual(p.step, 7)
        XCTAssertFalse(p.isDue(fraction: 1, inFront: true, now: at(200)), "the end is said on its own")
        XCTAssertFalse(p.isDue(fraction: .nan, inFront: true, now: at(300)))
        XCTAssertFalse(p.isDue(fraction: .infinity, inFront: true, now: at(300)))
    }

    /// upstream: "nothing is said while another window is in front" and "back in front, the next line says where it is".
    func testOnlyWhileItsWindowIsInFront() {
        var p = SpokenProgress(start: start)
        for (k, f) in [0.1, 0.2, 0.3].enumerated() {
            XCTAssertFalse(p.isDue(fraction: f, inFront: false, now: at(Double(30 * (k + 1)))))
        }
        XCTAssertEqual(p.step, 0, "nothing counted meanwhile")
        XCTAssertTrue(p.isDue(fraction: 0.35, inFront: true, now: at(100)))
        XCTAssertFalse(p.isDue(fraction: 0.36, inFront: true, now: at(130)))
        XCTAssertFalse(p.isDue(fraction: 0.55, inFront: false, now: at(200)))
        XCTAssertTrue(p.isDue(fraction: 0.55, inFront: true, now: at(201)))
    }
}
