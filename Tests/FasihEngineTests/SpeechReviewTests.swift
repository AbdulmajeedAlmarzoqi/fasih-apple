@testable import FasihEngine
@testable import FasihKit
import Foundation
import XCTest

/// Short speech requests and state changes shared by VoiceOver, Read & Speak and the app.
final class SpeechReviewTests: XCTestCase {
    override class func setUp() { EngineTests.setUp() }

    func testConcurrentVoiceListingAndPreloadShareOneEngine() {
        final class Instances: @unchecked Sendable {
            private let lock = NSLock()
            private var engines = [SpeechEngine]()
            func add(_ engine: SpeechEngine) { lock.withLock { engines.append(engine) } }
            var unique: Int { lock.withLock { Set(engines.map(ObjectIdentifier.init)).count } }
            var count: Int { lock.withLock { engines.count } }
        }
        let instances = Instances()
        let host = SynthesisHost.shared
        host.releaseEngine(reason: "test cold start")
        // A cancelled request is a barrier on the speech queue, without rebuilding the engine.
        let barrier = AudioQueue(id: 7)
        barrier.cancel()
        let released = expectation(description: "previous engine released")
        host.speak(SpeechSequence(text: ""), voice: nil, forSystem: false, sink: barrier) { _ in released.fulfill() }
        wait(for: [released], timeout: 5)
        DispatchQueue.concurrentPerform(iterations: 4) { _ in
            if let engine = host.currentEngine(settings: FasihSettings()) { instances.add(engine) }
        }
        XCTAssertEqual(instances.count, 4)
        XCTAssertEqual(instances.unique, 1)
    }

    func testBoundedRenderQueuePreservesSamplesAcrossWraps() {
        let queue = AudioQueue(id: 1, maxBufferedFrames: 11)
        let written = expectation(description: "producer finished")
        let expected = (0..<951).map { Int16($0 - 500) }
        DispatchQueue.global().async {
            queue.write(Array(expected.prefix(101)))
            queue.mark("bookmark")
            queue.write(Array(expected.dropFirst(101)))
            queue.finish()
            written.fulfill()
        }
        defer { queue.cancel() }
        var block = [Float](repeating: 0, count: 7)
        var output = [Float]()
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            let part = queue.read(into: &block, count: block.count)
            output.append(contentsOf: block.prefix(part.frames))
            if part.complete { break }
            if part.frames == 0 { usleep(200) }
        }
        wait(for: [written], timeout: 1)
        XCTAssertEqual(output, expected.map { Float($0) / 32768 })
        XCTAssertEqual(queue.takeMarkers().map(\.frame), [101])
    }

    func testCancelDiscardsBufferedSpeechAndWakesProducer() {
        let queue = AudioQueue(id: 2, maxBufferedFrames: 2)
        let started = expectation(description: "writer active")
        let ended = expectation(description: "writer unblocked")
        DispatchQueue.global().async {
            queue.write([1, 2])
            queue.mark("stale")
            started.fulfill()
            queue.write([3, 4, 5, 6])
            queue.mark("late")
            queue.finish()
            ended.fulfill()
        }
        wait(for: [started], timeout: 1)
        queue.cancel()
        wait(for: [ended], timeout: 1)
        var block = [Float](repeating: 0, count: 8)
        let part = queue.read(into: &block, count: block.count)
        XCTAssertEqual(part.frames, 0)
        XCTAssertTrue(part.complete)
        XCTAssertTrue(queue.takeMarkers().isEmpty)
    }

    func testLateCancellationCannotStopNewerAudioUnit() {
        let host = SynthesisHost.shared
        let obsolete = AudioQueue(id: 1)
        let active = AudioQueue(id: 1)  // request numbers are local to each audio unit
        let ended = expectation(description: "active request completed")
        let discarded = expectation(description: "old parse finished after cancellation")
        let token = host.speak(SpeechSequence(text: "مرحبا بكم"), voice: "Aseel", forSystem: true, sink: active) { ok in
            XCTAssertTrue(ok)
            active.finish()
            ended.fulfill()
        }
        obsolete.cancel()
        let old = host.speak(SpeechSequence(text: "السلام عليكم"), voice: "Aseel", forSystem: true, sink: obsolete) { ok in
            XCTAssertFalse(ok)
            discarded.fulfill()
        }
        wait(for: [ended, discarded], timeout: 5)
        XCTAssertTrue(old.isCancelled)
        XCTAssertFalse(token.isCancelled)
        var first: Float = 0
        XCTAssertEqual(active.read(into: &first, count: 1).frames, 1)
    }

    func testRangeSentinelsDoNotOverflow() {
        let sequence = SSMLReader.read("<speak>Hello.</speak>")
        for range in [NSRange(location: NSNotFound, length: 1), NSRange(location: 1, length: Int.max)] {
            XCTAssertEqual(sequence.ssmlRange(of: range), range)
        }
    }

    func testExplicitSystemVoiceWinsOverSecondaryForItsOwnLanguage() {
        let fake = NeuralRoutingTests.FakeNeural()
        fake.languages["neural:en-fake:1"] = "en_US"
        var options = SpeakOptions()
        options.secondaryVoice = "neural:en-fake:0"
        let request = SSMLReader.read(#"<speak xml:lang="en-US">Open the file</speak>"#)
        _ = NeuralRoutingTests().speak(request, primary: "neural:en-fake:1", options: options, neural: fake)
        XCTAssertEqual(fake.calls.map(\.voice), ["neural:en-fake:1"])
        fake.calls.removeAll()
        _ = NeuralRoutingTests().speak(request, primary: "Bdl", options: options, neural: fake)
        XCTAssertTrue(fake.calls.isEmpty, "the voice VoiceOver requested is already an English voice")
    }

    func testNeuralRateChangesKeepPitchAndSecondaryOffset() {
        let fake = NeuralRoutingTests.FakeNeural()
        var options = SpeakOptions()
        options.secondaryVoice = "neural:en-fake:0"
        options.secondaryRate = 60
        let request = SSMLReader.read("""
            <speak>first <prosody rate="150%">second <prosody pitch="+10%">third</prosody> fourth</prosody> last</speak>
            """)
        _ = NeuralRoutingTests().speak(request, primary: "Aseel", options: options, neural: fake)
        XCTAssertEqual(fake.calls.map(\.rate), [60, 89, 89, 89, 60])
        XCTAssertEqual(fake.calls.map(\.pitch), [50, 50, 62, 50, 50])
        XCTAssertEqual(fake.calls.map(\.ends), [false, false, false, false, true])
    }

    func testNeuralVolumeRestoredAfterSilentSpan() {
        let fake = NeuralRoutingTests.FakeNeural()
        let request = SSMLReader.read("""
            <speak><prosody volume="silent">أول</prosody><mark name="a"/>ثان<mark name="b"/><prosody volume="50%">ثالث</prosody><mark name="c"/>رابع</speak>
            """)
        let out = NeuralRoutingTests().speak(request, primary: "neural:fake:0", neural: fake)
        XCTAssertEqual(out.sink.marks.map(\.1), ["a", "b", "c"])
        let n = fake.samplesPerCall
        XCTAssertEqual(out.sink.marks.map(\.0), [n, n*2, n*3])
        guard out.sink.samples.count == 4*n else { return XCTFail("all four spans must keep their duration") }
        let samples = (0..<4).map { out.sink.samples[$0*n] }
        let half = Int16((Float(fake.level)*OutputVolume.gain(forVolume: 0.5)).rounded())
        XCTAssertEqual(samples, [0, fake.level, half, fake.level])
    }

    func testCompactVolumeOnlyMutesItsSpan() throws {
        let engine = try EngineTests().engine()
        let request = SSMLReader.read("""
            <speak><prosody volume="silent">مرحبا</prosody><mark name="here"/>السلام عليكم</speak>
            """)
        let sink = EngineTests.Collect()
        engine.speak(request, primary: "Aseel", options: SpeakOptions(), sink: sink, cancel: CancelToken())
        let split = try XCTUnwrap(sink.marks.first?.0)
        XCTAssertGreaterThan(split,0)
        XCTAssertTrue(sink.samples.prefix(split).allSatisfy { $0 == 0 })
        XCTAssertTrue(sink.samples.dropFirst(split).contains { abs(Int($0)) > 200 })
    }
}
