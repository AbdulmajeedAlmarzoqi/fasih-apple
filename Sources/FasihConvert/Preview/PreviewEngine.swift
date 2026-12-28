import AVFoundation
import FasihKit
import Foundation

/// What `AudioPreview` drives: a loaded file played from a frame at a speed. `PreviewEngine` in the app; a stand-in in
/// the model's tests.
protocol PreviewOutput: AnyObject {
    var sampleRate: Double { get }
    /// The frames in the file.
    var length: Int64 { get }
    /// The kind of file, its rate and channels, for diagnostics.
    var summary: String { get }
    /// What happened by itself while playing; called on the main thread, only for the playback going on.
    var onEvent: (@MainActor (PreviewOutputEvent) -> Void)? { get set }
    /// Plays from `frame` (clamped to the file): starts, or moves the playback going on there.
    func play(from frame: Int64, rate: Double)
    func setRate(_ rate: Double)
    /// Stops at once (the audio scheduled is dropped); `stopped` runs on the main thread once the audio hardware is
    /// released.
    func stop(then stopped: (@MainActor () -> Void)?)
    /// The frame being played while playing, nil when stopped.
    var currentFrame: Int64? { get }
    /// Stops and releases the file.
    func close()
}

enum PreviewOutputEvent: Equatable, Sendable {
    /// The last sample was heard.
    case ended
    /// The engine stopped by itself: the output device or its format changed.
    case reconfigured
    /// The audio couldn't start, or stopped on an error.
    case failed
}

/// Plays a `PreviewSource` through AVAudioEngine: a player node fed blocks of a quarter second (four ahead, decoded
/// on a queue of their own as the ones before are played), then a time-pitch unit for the speed (bypassed at 1×, so
/// the file is heard exactly as it is), then the main mixer.
///
/// An engine is made for each playback and released when it stops, so a change of route or an interruption never
/// leaves one half-configured; a seek while playing only reschedules the player. Every change from the main thread
/// starts a new segment, and the queue's work and the player's callbacks for an older segment are ignored.
final class PreviewEngine: PreviewOutput, @unchecked Sendable {
    let sampleRate: Double
    let length: Int64
    let summary: String
    /// Set and called on the main thread.
    var onEvent: (@MainActor (PreviewOutputEvent) -> Void)?

    private let source: PreviewSource
    private let format: AVAudioFormat
    private let blockFrames: AVAudioFrameCount
    private let queue = DispatchQueue(label: "com.abdulmajeedalmarzoqi.fasih.preview", qos: .userInitiated)
    /// Guards `run`, `closed` and the runs' segment state.
    private let lock = NSLock()
    private var run: Run?
    private var closed = false
    /// Tests: the engine renders offline (manual rendering) in the source's format.
    private let offline: Bool

    /// Blocks scheduled ahead of the one playing.
    static let queuedBlocks = 4

    /// One engine, from play to stop.
    final class Run: @unchecked Sendable {
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let pitch = AVAudioUnitTimePitch()
        // the lock's
        var segment = 0
        var startFrame: Int64
        var lastFrame: Int64
        var playing = false
        /// Where the audio scheduled ends, once the end of the file was read.
        var endFrame: Int64?
        var stopped = false
        /// Seconds between the player rendering a sample and its being heard (the output's latency).
        var latency = 0.0
        /// The speed asked for last (set on the time-pitch unit on the queue, in order).
        var rate = 1.0
        // the queue's
        var built = false
        var nextFrame: Int64 = 0
        var queued = 0
        var readAll = false
        var observer: NSObjectProtocol?

        init(startFrame: Int64) {
            self.startFrame = startFrame
            lastFrame = startFrame
        }
    }

    init(source: PreviewSource, offline: Bool = false) {
        self.source = source
        self.offline = offline
        format = source.format
        sampleRate = source.format.sampleRate
        length = source.length
        summary = source.summary
        blockFrames = AVAudioFrameCount(max(1024, Int(sampleRate / 4)))
    }

    convenience init(url: URL) throws {
        self.init(source: try PreviewSources.open(url))
    }

    deinit {
        if let run { Self.teardown(run) }
    }

    // MARK: - from the main thread

    func play(from frame: Int64, rate: Double) {
        let frame = min(max(0, frame), length)
        lock.lock()
        guard !closed else {
            lock.unlock()
            return
        }
        if let r = run {
            // a seek: the same engine, a new segment
            r.segment += 1
            r.startFrame = frame
            r.lastFrame = frame
            r.playing = false
            r.endFrame = nil
            r.rate = rate
            let segment = r.segment
            lock.unlock()
            queue.async {
                self.applyRate(r)
                self.startSegment(r, segment)
            }
        } else {
            let r = Run(startFrame: frame)
            r.rate = rate
            run = r
            lock.unlock()
            queue.async {
                self.build(r)
                self.startSegment(r, 0)
            }
        }
    }

    func setRate(_ rate: Double) {
        lock.lock()
        let r = run
        r?.rate = rate
        lock.unlock()
        if let r { queue.async { self.applyRate(r) } }
    }

    func stop(then stopped: (@MainActor () -> Void)? = nil) {
        lock.lock()
        let r = run
        r?.stopped = true
        run = nil
        lock.unlock()
        guard let r else {
            if let stopped { DispatchQueue.main.async { MainActor.assumeIsolated { stopped() } } }
            return
        }
        // silent at once, even if the queue is still decoding; the engine stops on the queue
        r.player.volume = 0
        queue.async {
            Self.teardown(r)
            if let stopped { DispatchQueue.main.async { MainActor.assumeIsolated { stopped() } } }
        }
    }

    var currentFrame: Int64? {
        lock.lock()
        guard let r = run, !r.stopped else {
            lock.unlock()
            return nil
        }
        let (playing, segment, start, end, last) = (r.playing, r.segment, r.startFrame, r.endFrame ?? length, r.lastFrame)
        let ahead = r.latency * r.rate * sampleRate
        lock.unlock()
        // the player's own clock, read without the lock (it raises an exception for a time that isn't valid yet:
        // checked first); it runs ahead of what is heard by the output's latency
        guard playing, let time = r.player.lastRenderTime, time.isSampleTimeValid,
              let playerTime = r.player.playerTime(forNodeTime: time), playerTime.isSampleTimeValid else { return last }
        let heard = playerTime.sampleTime - Int64(ahead)
        let frame = min(max(start, start + heard), end)
        lock.lock()
        if r.segment == segment { r.lastFrame = frame }
        lock.unlock()
        return frame
    }

    func close() {
        stop(then: nil)
        lock.lock()
        closed = true
        lock.unlock()
    }

    /// The speed asked for last, on the time-pitch unit (on the queue, so changes are applied in order).
    private func applyRate(_ r: Run) {
        lock.lock()
        let rate = r.rate
        lock.unlock()
        r.pitch.rate = Float(rate)
        // 1×: the file exactly as it is
        r.pitch.bypass = rate == 1
    }

    // MARK: - on the queue

    private func isCurrent(_ r: Run, _ segment: Int? = nil) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return run === r && !r.stopped && (segment == nil || r.segment == segment)
    }

    private func build(_ r: Run) {
        guard isCurrent(r) else { return }
        r.engine.attach(r.player)
        r.engine.attach(r.pitch)
        r.engine.connect(r.player, to: r.pitch, format: format)
        r.engine.connect(r.pitch, to: r.engine.mainMixerNode, format: format)
        applyRate(r)
        do {
            if offline {
                try r.engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
            }
            r.observer = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange, object: r.engine, queue: nil) { [weak self, weak r] _ in
                guard let self, let r else { return }
                self.reconfigured(r)
            }
            r.engine.prepare()
            try r.engine.start()
            r.built = true
            let latency = offline ? 0 : min(5, max(0, r.engine.outputNode.presentationLatency))
            lock.lock()
            r.latency = latency
            lock.unlock()
        } catch {
            fail(r, "the audio engine couldn't start (\(Diagnostics.describe(error)))")
        }
    }

    /// Plays the segment from its start frame: the source sought, the first blocks scheduled, the player started.
    private func startSegment(_ r: Run, _ segment: Int) {
        guard r.built else { return }
        lock.lock()
        let current = run === r && !r.stopped && r.segment == segment
        let start = r.startFrame
        lock.unlock()
        guard current else { return }
        r.player.stop()
        r.queued = 0
        r.readAll = false
        do {
            try source.seek(to: start)
        } catch {
            fail(r, "seeking failed (\(Diagnostics.describe(error)))", segment: segment)
            return
        }
        r.nextFrame = start
        fill(r, segment)
        guard isCurrent(r, segment) else { return }
        if r.readAll && r.queued == 0 {
            finished(r, segment)
            return
        }
        if #available(macOS 27, iOS 27, *) {
            do { try r.player.playAudio() }
            catch {
                fail(r, "the player couldn't start (\(Diagnostics.describe(error)))", segment: segment)
                return
            }
        } else {
            r.player.play()
        }
        lock.lock()
        if r.segment == segment { r.playing = true }
        lock.unlock()
    }

    /// Schedules blocks until four wait to be played, or the file is read to its end.
    private func fill(_ r: Run, _ segment: Int) {
        while r.queued < Self.queuedBlocks, !r.readAll, isCurrent(r, segment) {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: blockFrames) else { break }
            do {
                try source.read(into: buffer)
            } catch {
                // the rest of a damaged file can't be read: what was read plays, then the preview ends
                PreviewLog.error("preview: reading stopped (\(Diagnostics.describe(error)))")
                buffer.frameLength = 0
            }
            if buffer.frameLength == 0 {
                r.readAll = true
                break
            }
            r.nextFrame += Int64(buffer.frameLength)
            if r.nextFrame >= length { r.readAll = true }
            r.queued += 1
            // the last block: when it has been heard (offline, where nothing is heard: once rendered); the others: once
            // rendered, so the next is decoded in time
            let type: AVAudioPlayerNodeCompletionCallbackType = r.readAll && !offline ? .dataPlayedBack : .dataRendered
            r.player.scheduleBuffer(buffer, completionCallbackType: type) { [weak self, weak r] _ in
                guard let self, let r else { return }
                self.queue.async { self.played(r, segment) }
            }
        }
        if r.readAll {
            lock.lock()
            if r.segment == segment { r.endFrame = r.nextFrame }
            lock.unlock()
        }
    }

    private func played(_ r: Run, _ segment: Int) {
        guard isCurrent(r, segment) else { return }
        r.queued -= 1
        if !r.readAll { fill(r, segment) }
        if r.readAll && r.queued == 0 { finished(r, segment) }
    }

    /// The last block has been heard: the end is reported once the time-pitch unit's own delay has passed too.
    private func finished(_ r: Run, _ segment: Int) {
        let delay = offline ? 0 : 0.05 + (r.pitch.bypass ? 0 : r.pitch.latency)
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.report(.ended, r, segment)
        }
    }

    private func reconfigured(_ r: Run) {
        PreviewLog.event("preview: the audio output changed")
        report(.reconfigured, r, nil)
    }

    private func fail(_ r: Run, _ what: String, segment: Int? = nil) {
        PreviewLog.error("preview: " + what)
        report(.failed, r, segment)
    }

    /// Tells the main thread, if this playback is still the one going on when it gets there.
    private func report(_ event: PreviewOutputEvent, _ r: Run, _ segment: Int?) {
        guard isCurrent(r, segment) else { return }
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.isCurrent(r, segment) else { return }
                self.onEvent?(event)
            }
        }
    }

    private static func teardown(_ r: Run) {
        if let observer = r.observer { NotificationCenter.default.removeObserver(observer) }
        r.observer = nil
        r.player.stop()
        r.engine.stop()
    }

    // MARK: - tests

    /// Offline engines (tests): renders `frames` of output, once the queue's work so far is done.
    func renderOffline(_ frames: AVAudioFrameCount) throws -> AVAudioPCMBuffer? {
        try queue.sync {
            lock.lock()
            let r = run
            lock.unlock()
            guard let r, r.built, let buffer = AVAudioPCMBuffer(pcmFormat: r.engine.manualRenderingFormat,
                                                                frameCapacity: frames) else { return nil }
            let status = try r.engine.renderOffline(frames, to: buffer)
            return status == .success ? buffer : nil
        }
    }

    /// Waits until the queue has done what was asked of it so far (tests).
    func waitUntilIdle() {
        queue.sync {}
    }
}

/// The preview's events in Diagnostics: what played and how it ended, never a file's name.
enum PreviewLog {
    static func event(_ message: @autoclosure () -> String) {
        Diagnostics.log(.convert, message())
    }

    static func error(_ message: String) {
        Diagnostics.error(.convert, message)
    }
}
