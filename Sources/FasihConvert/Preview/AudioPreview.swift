import FasihKit
import Foundation
import Observation

/// What the app does around the preview's playback: the audio session, Now Playing and the app's other audio.
@MainActor public protocol AudioPreviewHost: AnyObject {
    /// Before it plays: false if audio can't play now (the audio session couldn't be activated).
    func previewWillPlay(_ preview: AudioPreview) -> Bool
    /// It stopped playing (paused, ended or failed) and the audio hardware was released.
    func previewDidStop(_ preview: AudioPreview)
    /// It started or stopped playing, the position jumped or the speed changed.
    func previewDidChange(_ preview: AudioPreview)
    /// The file was unloaded, or is no longer there.
    func previewDidUnload(_ preview: AudioPreview)
    /// It couldn't play, or stopped on an error.
    func previewDidFail(_ preview: AudioPreview)
}

/// Hosts that need to activate an audio session asynchronously (iPhone and iPad).
/// Hosts without a session, including Mac, start the player immediately.
@MainActor public protocol AudioPreviewSessionHost: AudioPreviewHost {
    func activatePreview(_ preview: AudioPreview) async throws
}

/// The converted file's player (Convert to Audio's Audio File section): play and pause, skip back and forward, a
/// position to move to, and the speed. One file at a time; loading it, decoding and the audio engine work off the main
/// thread. Every command can be given at any moment, as often as wanted: one that doesn't apply does nothing, a
/// position is kept within the file, and the end goes back to the start, paused.
@MainActor @Observable
public final class AudioPreview {
    public enum Status: Equatable, Sendable {
        case empty
        case loading
        case ready
        case unavailable(Problem)
    }

    public enum Problem: Equatable, Sendable {
        /// The file was deleted or moved.
        case missing
        /// The file can't be read: damaged, or not audio the preview plays.
        case unreadable
    }

    /// The speeds offered; the pitch is kept.
    public static let rates: [Double] = [0.75, 1, 1.25, 1.5, 2]
    /// Skip Back and Skip Forward.
    public static let skipInterval: TimeInterval = 15
    /// How often the position is updated while playing.
    static let tick: Duration = .milliseconds(250)

    public private(set) var status = Status.empty
    public private(set) var isPlaying = false
    /// Seconds.
    public private(set) var duration: TimeInterval = 0
    /// Where playback is, in seconds; while scrubbing, where the person has dragged to.
    public private(set) var position: TimeInterval = 0
    public private(set) var rate: Double = 1
    public private(set) var isScrubbing = false
    /// The file's title, for Now Playing.
    public private(set) var title = ""
    public private(set) var url: URL?
    /// Whether the player is on screen with the app in front: the position is updated only then.
    public var isVisible = true {
        didSet { updateTicker() }
    }
    public weak var host: AudioPreviewHost?

    @ObservationIgnored private var output: PreviewOutput?
    /// Where playback starts or was stopped (frames).
    @ObservationIgnored private var frame: Int64 = 0
    @ObservationIgnored private var loadGeneration = 0
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var resume: Task<Void, Never>?
    @ObservationIgnored private var activation: Task<Void, Never>?
    @ObservationIgnored private var playbackGeneration = 0
    @ObservationIgnored private var watcher: DispatchSourceFileSystemObject?
    @ObservationIgnored private var reconfigurations: [ContinuousClock.Instant] = []
    @ObservationIgnored private var stalledTicks = 0
    @ObservationIgnored private var lastTickFrame: Int64 = -1
    @ObservationIgnored private let open: @Sendable (URL) throws -> PreviewOutput

    public convenience init() {
        self.init(open: { try PreviewEngine(url: $0) })
    }

    init(open: @escaping @Sendable (URL) throws -> PreviewOutput) {
        self.open = open
    }

    // MARK: - the file

    /// Loads the file to play (off the main thread); the same file again keeps its position.
    public func load(_ url: URL, title: String) {
        self.title = title
        if self.url == url, status == .loading || status == .ready { return }
        unload()
        self.title = title
        self.url = url
        status = .loading
        loadGeneration += 1
        let generation = loadGeneration
        let open = self.open
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { () -> Result<OutputBox, Error> in
                Result { OutputBox(output: try open(url)) }
            }.value
            guard let self, self.loadGeneration == generation else {
                if case .success(let box) = result { box.output.close() }
                return
            }
            switch result {
            case .success(let box):
                self.loaded(box.output, url: url)
            case .failure(let error):
                let missing = !FileManager.default.fileExists(atPath: url.path)
                PreviewLog.error("preview: the file couldn't be opened (\(missing ? "missing" : Diagnostics.describe(error)))")
                self.status = .unavailable(missing ? .missing : .unreadable)
            }
        }
    }

    private func loaded(_ output: PreviewOutput, url: URL) {
        output.onEvent = { [weak self] event in self?.handle(event) }
        self.output = output
        duration = Double(output.length) / output.sampleRate
        frame = 0
        position = 0
        status = .ready
        watch(url)
        PreviewLog.event("preview: loaded \(output.summary), \(Self.seconds(duration)) s")
    }

    /// Stops and releases the file (a new conversion started, the screen or window closed).
    public func unload() {
        loadGeneration += 1
        let wasLoaded = status != .empty
        release()
        url = nil
        title = ""
        status = .empty
        duration = 0
        position = 0
        frame = 0
        isScrubbing = false
        if wasLoaded { host?.previewDidUnload(self) }
    }

    /// Stops playing and closes the output and the file watcher.
    private func release() {
        resume?.cancel()
        resume = nil
        if isPlaying {
            isPlaying = false
            stopOutput()
        }
        output?.close()
        output = nil
        watcher?.cancel()
        watcher = nil
        updateTicker()
    }

    /// The file went away while loaded (deleted or moved): the player says so instead of failing later.
    private func watch(_ url: URL) {
        let fd = Darwin.open(url.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.delete, .rename, .revoke],
                                                               queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.fileWentAway() }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        watcher = source
    }

    private func fileWentAway() {
        guard status == .ready else { return }
        PreviewLog.event("preview: the file was deleted or moved")
        loadGeneration += 1
        release()
        status = .unavailable(.missing)
        position = 0
        frame = 0
        host?.previewDidUnload(self)
    }

    // MARK: - playing

    public func play() {
        guard status == .ready, !isPlaying, let output else { return }
        guard host?.previewWillPlay(self) ?? true else {
            PreviewLog.error("preview: the audio session couldn't be activated")
            host?.previewDidFail(self)
            return
        }
        resume?.cancel()
        resume = nil
        // at the end: from the start
        if frame >= output.length { frame = 0 }
        // A second tap pauses a pending start as well. No audio, position timer or
        // watchdog runs until the audio session is ready.
        isPlaying = true
        playbackGeneration += 1
        if let session = host as? AudioPreviewSessionHost {
            activation = Task { [weak self] in
                guard let self, !Task.isCancelled else { return }
                do {
                    try await session.activatePreview(self)
                    guard !Task.isCancelled, self.isPlaying, let output = self.output else { return }
                    self.activation = nil
                    self.startOutput(output)
                } catch {
                    guard !Task.isCancelled else { return }
                    self.activation = nil
                    self.stopOnError("the audio session couldn't be activated (\(Diagnostics.describe(error)))")
                }
            }
        } else {
            startOutput(output)
        }
    }

    private func startOutput(_ output: PreviewOutput) {
        reconfigurations = []
        stalledTicks = 0
        lastTickFrame = -1
        output.play(from: frame, rate: rate)
        if !isScrubbing { position = seconds(frame) }
        updateTicker()
        host?.previewDidChange(self)
        PreviewLog.event("preview: play at \(Self.seconds(position)) s, \(rate)x")
    }

    public func pause() {
        guard isPlaying, let output else { return }
        resume?.cancel()
        resume = nil
        if activation == nil { frame = output.currentFrame ?? frame }
        isPlaying = false
        stopOutput()
        if !isScrubbing { position = seconds(frame) }
        updateTicker()
        host?.previewDidChange(self)
        PreviewLog.event("preview: paused at \(Self.seconds(position)) s")
    }

    public func togglePlayback() {
        if isPlaying { pause() } else { play() }
    }

    /// Only the most recent stop can release the session. An earlier stop can still
    /// be draining its audio engine when another play/pause pair finishes.
    private func stopOutput() {
        activation?.cancel()
        activation = nil
        let generation = playbackGeneration
        output?.stop { [weak self] in
            guard let self, !self.isPlaying, self.playbackGeneration == generation else { return }
            self.host?.previewDidStop(self)
        }
    }

    /// Moves to `seconds`, kept within the file; past the end while playing, as if the end were reached.
    public func seek(to seconds: TimeInterval) {
        guard status == .ready, let output else { return }
        let target = self.frame(at: seconds)
        if isPlaying {
            guard target < output.length else {
                finish()
                return
            }
            resume?.cancel()
            resume = nil
            if activation == nil { output.play(from: target, rate: rate) }
            stalledTicks = 0
        }
        frame = target
        position = self.seconds(target)
        host?.previewDidChange(self)
    }

    /// Skips back (negative) or forward from where playback is.
    public func skip(by seconds: TimeInterval) {
        seek(to: currentTime + seconds)
    }

    /// Where playback is now (read from the output while playing).
    public var currentTime: TimeInterval {
        guard status == .ready else { return 0 }
        if isPlaying, activation == nil, let f = output?.currentFrame { return seconds(f) }
        return seconds(frame)
    }

    public func setRate(_ rate: Double) {
        let chosen = Self.rates.min { abs($0 - rate) < abs($1 - rate) } ?? 1
        guard chosen != self.rate else { return }
        self.rate = chosen
        if activation == nil { output?.setRate(chosen) }
        host?.previewDidChange(self)
        PreviewLog.event("preview: speed \(chosen)x")
    }

    // MARK: - scrubbing

    /// The person started dragging the position: what is shown follows the drag, playback goes on.
    public func beginScrubbing() {
        guard status == .ready else { return }
        isScrubbing = true
    }

    public func scrub(to seconds: TimeInterval) {
        guard isScrubbing else { return }
        position = self.seconds(frame(at: seconds))
    }

    /// The drag ended: playback moves there.
    public func endScrubbing() {
        guard isScrubbing else { return }
        isScrubbing = false
        seek(to: position)
    }

    // MARK: - events

    private func handle(_ event: PreviewOutputEvent) {
        guard activation == nil, let output else { return }
        switch event {
        case .ended:
            if isPlaying { finish() }
        case .reconfigured:
            guard isPlaying else { return }
            // the output device changed (headphones, AirPlay, the Mac's output): playback goes on there after a moment,
            // unless the host pauses it meanwhile (iOS pauses when headphones are unplugged) or it keeps changing
            let now = ContinuousClock.now
            reconfigurations = reconfigurations.filter { now - $0 < .seconds(5) } + [now]
            frame = output.currentFrame ?? frame
            output.stop(then: nil)
            guard reconfigurations.count <= 3 else {
                stopOnError("the audio output keeps changing")
                return
            }
            resume?.cancel()
            resume = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(300))
                guard let self, !Task.isCancelled, self.isPlaying, let output = self.output else { return }
                self.resume = nil
                output.play(from: self.frame, rate: self.rate)
            }
        case .failed:
            guard isPlaying else { return }
            frame = output.currentFrame ?? frame
            stopOnError("playback failed")
        }
    }

    /// The file played to its end: back to the start, paused.
    private func finish() {
        guard output != nil else { return }
        resume?.cancel()
        resume = nil
        isPlaying = false
        frame = 0
        if !isScrubbing { position = 0 }
        stopOutput()
        updateTicker()
        host?.previewDidChange(self)
        PreviewLog.event("preview: played to the end")
    }

    private func stopOnError(_ what: String) {
        resume?.cancel()
        resume = nil
        isPlaying = false
        stopOutput()
        position = seconds(frame)
        updateTicker()
        PreviewLog.error("preview: \(what)")
        host?.previewDidChange(self)
        host?.previewDidFail(self)
    }

    // MARK: - the position while playing

    private func updateTicker() {
        if isPlaying && isVisible && activation == nil {
            guard ticker == nil else { return }
            ticker = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: Self.tick)
                    guard !Task.isCancelled, let self else { return }
                    self.refresh()
                }
            }
        } else {
            ticker?.cancel()
            ticker = nil
        }
    }

    /// Reads where playback is (a few times a second, while playing on screen). Also a watchdog: playback that hasn't
    /// moved for five seconds ends if it is at the end (an end the output didn't report), else stops.
    func refresh() {
        guard isPlaying, activation == nil, let output else { return }
        let f = output.currentFrame ?? frame
        if !isScrubbing {
            let p = seconds(f)
            if p != position { position = p }
        }
        if resume == nil && f == lastTickFrame {
            stalledTicks += 1
            if stalledTicks >= Self.stalledLimit {
                if f >= output.length {
                    finish()
                } else {
                    frame = f
                    stopOnError("playback stalled")
                }
                return
            }
        } else {
            stalledTicks = 0
        }
        lastTickFrame = f
    }

    /// Five seconds of updates: longer than any output's latency (AirPlay's is about two).
    static let stalledLimit = 20

    // MARK: - frames and seconds

    private func frame(at seconds: TimeInterval) -> Int64 {
        guard let output, seconds.isFinite else { return 0 }
        // Clamp remote seek commands before the integer conversion, including a
        // finite value whose product with the sample rate would overflow.
        guard seconds > 0 else { return 0 }
        let frames = (seconds * output.sampleRate).rounded()
        return frames >= Double(output.length) ? output.length : Int64(frames)
    }

    private func seconds(_ frame: Int64) -> TimeInterval {
        guard let output, output.sampleRate > 0 else { return 0 }
        return Double(frame) / output.sampleRate
    }

    private static func seconds(_ t: TimeInterval) -> String {
        String(format: "%.2f", t)
    }
}

/// Carries a new output from the queue that opened it to the main actor.
private struct OutputBox: @unchecked Sendable {
    let output: PreviewOutput
}

/// The words and numbers of the preview's times and speeds, in the app's language (the system's formats).
public enum PreviewTime {
    /// "1:20", or "1:02:03" for a file an hour or longer: the clock the player shows.
    public static func clock(_ seconds: TimeInterval, total: TimeInterval, locale: Locale = .autoupdatingCurrent) -> String {
        let pattern: Duration.TimeFormatStyle.Pattern = total >= 3600 ? .hourMinuteSecond : .minuteSecond
        return Duration.seconds(whole(seconds)).formatted(.time(pattern: pattern).locale(locale))
    }

    /// "1 minute, 20 seconds", "2 hours, 5 seconds", "0 seconds": a position as VoiceOver says it.
    public static func spoken(_ seconds: TimeInterval, locale: Locale = .autoupdatingCurrent) -> String {
        Duration.seconds(whole(seconds)).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide).locale(locale))
    }

    /// The length as the player shows and says it: whole seconds, rounded as Convert to Audio's Duration is.
    public static func total(_ duration: TimeInterval) -> TimeInterval {
        duration.isFinite ? max(0, duration.rounded()) : 0
    }

    /// The time left: with the time played (whole seconds, rounded down), it adds up to the length shown.
    public static func remaining(_ position: TimeInterval, of duration: TimeInterval) -> TimeInterval {
        max(0, total(duration) - whole(position))
    }

    /// "0.75×", "1×", "1.5×".
    public static func speed(_ rate: Double, locale: Locale = .autoupdatingCurrent) -> String {
        rate.formatted(.number.precision(.fractionLength(0...2)).locale(locale)) + "×"
    }

    /// Whole seconds, rounded down (never negative).
    static func whole(_ seconds: TimeInterval) -> Double {
        seconds.isFinite ? max(0, seconds.rounded(.down)) : 0
    }
}
