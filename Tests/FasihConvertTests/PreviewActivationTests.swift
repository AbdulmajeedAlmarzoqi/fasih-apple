@testable import FasihConvert
import XCTest

/// A session request stays in flight even if the caller cancels it, as it can on a route change.
@MainActor private final class DeferredSession: AudioPreviewSessionHost {
    var requests = [CheckedContinuation<Void, Error>]()
    var stops = 0
    var failures = 0
    var unloads = 0

    func previewWillPlay(_ preview: AudioPreview) -> Bool { true }
    func activatePreview(_ preview: AudioPreview) async throws {
        try await withCheckedThrowingContinuation { requests.append($0) }
    }
    func previewDidStop(_ preview: AudioPreview) { stops += 1 }
    func previewDidFail(_ preview: AudioPreview) { failures += 1 }
    func previewDidUnload(_ preview: AudioPreview) { unloads += 1 }
    func previewDidChange(_ preview: AudioPreview) {}
}

extension AudioPreviewTests {
    func testSeekingDuringActivationUsesOnlyTheLatestFrameAndSpeed() async throws {
        let preview = try await loaded()
        let session = DeferredSession()
        preview.host = session
        preview.play()
        try await until { session.requests.count == 1 }
        XCTAssertTrue(preview.isPlaying)
        preview.seek(to: 20)
        preview.skip(by: 15)
        preview.setRate(1.5)
        for _ in 0...AudioPreview.stalledLimit { preview.refresh() }
        XCTAssertEqual(preview.currentTime, 35)
        XCTAssertTrue(output.plays.isEmpty)
        XCTAssertEqual(session.failures, 0)
        session.requests.removeFirst().resume()
        try await until { self.output.plays.count == 1 }
        XCTAssertEqual(output.plays.first?.frame, 35 * 24_000)
        XCTAssertEqual(output.plays.first?.rate, 1.5)
        preview.pause()
        try await until { session.stops == 1 }
    }

    func testPauseAndReplaySuppressLateActivationFailure() async throws {
        let preview = try await loaded()
        let session = DeferredSession()
        preview.host = session
        preview.play()
        try await until { session.requests.count == 1 }
        preview.togglePlayback()
        XCTAssertFalse(preview.isPlaying)
        preview.seek(to: 17)
        preview.play()
        try await until { session.requests.count == 2 }
        session.requests.removeFirst().resume(throwing: CocoaError(.fileReadUnknown))
        session.requests.removeFirst().resume()
        try await until { self.output.plays.count == 1 }
        XCTAssertEqual(output.plays.first?.frame, 17 * 24_000)
        XCTAssertEqual(session.stops, 0)
        XCTAssertEqual(session.failures, 0)
        preview.pause()
        try await until { session.stops == 1 }
    }

    func testUnloadDuringActivationDoesNotRestartPlayback() async throws {
        let preview = try await loaded()
        let session = DeferredSession()
        preview.host = session
        preview.play()
        try await until { session.requests.count == 1 }
        preview.unload()
        session.requests.removeFirst().resume()
        try await until { session.stops == 1 }
        XCTAssertTrue(output.closed)
        XCTAssertTrue(output.plays.isEmpty)
        XCTAssertEqual(session.unloads, 1)
        XCTAssertEqual(session.failures, 0)
    }

    func testFailureDuringActivationLeavesPositionAndAllowsRetry() async throws {
        let preview = try await loaded()
        let session = DeferredSession()
        preview.host = session
        preview.seek(to: 31)
        preview.play()
        try await until { session.requests.count == 1 }
        session.requests.removeFirst().resume(throwing: CocoaError(.fileReadUnknown))
        try await until { session.failures == 1 && session.stops == 1 }
        XCTAssertEqual(preview.position, 31)
        XCTAssertFalse(preview.isPlaying)
        XCTAssertTrue(output.plays.isEmpty)
        preview.play()
        try await until { session.requests.count == 1 }
        session.requests.removeFirst().resume()
        try await until { self.output.plays.count == 1 }
        preview.seek(to: .greatestFiniteMagnitude)
        XCTAssertFalse(preview.isPlaying)
        XCTAssertEqual(preview.position, 0)
        try await until { session.stops == 2 }
    }
}
