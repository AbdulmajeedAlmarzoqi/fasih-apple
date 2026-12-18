import AVFoundation
import FasihEngine
import FasihKit
import Observation

/// The app's own speech (Try it, Listen buttons, previews): Fasih's engine in this process,
/// played through AVAudioEngine. VoiceOver uses the speech extension instead.
///
/// `isSpeaking` ends when the last buffer has been heard. The player node reports that, but it
/// stops reporting when the engine stops itself (a change of audio route or configuration), so
/// a watchdog also ends the utterance once the engine has stopped or the audio has played out.
@MainActor @Observable
final class Speaker {
    private(set) var isSpeaking = false
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24000, channels: 1, interleaved: false)!
    private var token: CancelToken?
    /// The current utterance's audio, closed when it is stopped.
    private var sink: PlayerSink?
    private var utterance = 0
    private var samplePlayer: AVAudioPlayer?
    private let sampleDelegate = SampleDelegate()
    private var sampleTask: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?
    /// The voice whose sample is playing, or being fetched to play: a row shows Stop for it.
    private(set) var sampleVoice: String?
    /// Whether that sample is still being downloaded.
    private(set) var sampleLoading = false
    @ObservationIgnored private var configurationObserver: NSObjectProtocol?
    @ObservationIgnored private var otherAudioObserver: NSObjectProtocol?
    /// Audio made elsewhere being played (`play(_:)`): told whether it was heard to the end.
    @ObservationIgnored private var playing: (utterance: Int, done: CheckedContinuation<Bool, Never>)?

    init() {
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        #if os(iOS)
        // once, before the engine first starts: changing it later reconfigures the engine
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        #endif
        sampleDelegate.onFinish = { [weak self] player in
            // the sample played to its end (not one stopped or replaced since)
            guard let self, player === self.samplePlayer else { return }
            self.sampleVoice = nil
        }
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            // the engine has stopped itself; what was queued will not be played
            MainActor.assumeIsolated { self?.engineReconfigured() }
        }
        // Convert to Audio's player starts: speech and samples stop (one thing plays at a time)
        otherAudioObserver = NotificationCenter.default.addObserver(forName: .fasihAudioWillPlay, object: nil, queue: .main) {
            [weak self] note in
            let other = !(note.object is Speaker)
            MainActor.assumeIsolated {
                guard other, let self, self.isSpeaking || self.sampleVoice != nil || self.samplePlayer != nil else { return }
                self.stop()
            }
        }
    }

    /// Tells the rest of the app that this is about to play.
    private func willPlay() {
        NotificationCenter.default.post(name: .fasihAudioWillPlay, object: self)
    }

    private func start() {
        willPlay()
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        if !engine.isRunning {
            engine.prepare()
            try? engine.start()
        }
        if !player.isPlaying { player.play() }
    }

    private func engineReconfigured() {
        guard isSpeaking else { return }
        stop()
    }

    /// Speaks plain text with the app's voice and settings (or `voice`).
    func speak(_ text: String, voice: String? = nil, secondary: String? = nil) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        speak(SpeechSequence(text: text), voice: voice, secondary: secondary)
    }

    func speak(_ sequence: SpeechSequence, voice: String? = nil, secondary: String? = nil) {
        stop()
        start()
        utterance += 1
        let id = utterance
        isSpeaking = true
        let sink = PlayerSink(player: player, format: format)
        self.sink = sink
        token = SynthesisHost.shared.speak(sequence, voice: voice, secondaryVoice: secondary, forSystem: false, sink: sink) { [weak self] _ in
            sink.whenPlayed {
                Task { @MainActor in self?.finish(id) }
            }
            Task { @MainActor in self?.watch(id, sink: sink) }
        }
    }

    /// Plays audio the engine made elsewhere (24 kHz, 16-bit mono: Voice Networks' comparison) as the app's own speech:
    /// it stops whatever else plays in the app, and stops when something else starts. Returns true once it has been
    /// heard to the end, false when it was stopped.
    func play(_ samples: [Int16]) async -> Bool {
        stop()
        guard !samples.isEmpty else { return true }
        start()
        utterance += 1
        let id = utterance
        isSpeaking = true
        let sink = PlayerSink(player: player, format: format)
        self.sink = sink
        sink.write(samples)
        return await withCheckedContinuation { done in
            playing = (id, done)
            sink.whenPlayed { [weak self] in
                Task { @MainActor in self?.finish(id) }
            }
            watch(id, sink: sink)
        }
    }

    /// The end of utterance `id` (ignored if another one has started since).
    private func finish(_ id: Int) {
        guard utterance == id, isSpeaking else { return }
        isSpeaking = false
        sampleVoice = nil
        watchdog?.cancel()
        watchdog = nil
        if let p = playing, p.utterance == id {
            playing = nil
            p.done.resume(returning: true)
        }
    }

    /// After synthesis: ends the utterance if the engine or the player has stopped, or once the
    /// player has played everything written (with half a second to spare), should the player's
    /// own report not come.
    private func watch(_ id: Int, sink: PlayerSink) {
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, self.utterance == id, self.isSpeaking else { return }
                let played = self.playedFrames()
                if !self.engine.isRunning || !self.player.isPlaying || played == nil
                    || played! >= sink.startFrame + sink.totalFrames + 12_000 {
                    self.finish(id)
                    return
                }
            }
        }
    }

    /// Frames the player has played since it was last started.
    fileprivate func playedFrames() -> AVAudioFramePosition? {
        guard let t = player.lastRenderTime, let pt = player.playerTime(forNodeTime: t) else { return nil }
        return pt.sampleTime
    }

    func stop() {
        token?.cancel()
        token = nil
        // before the player stops: audio the engine still writes after the cancel is dropped, never played at the
        // start of the next utterance
        sink?.close()
        sink = nil
        watchdog?.cancel()
        watchdog = nil
        SynthesisHost.shared.cancel()
        player.stop()
        samplePlayer?.stop()
        samplePlayer = nil
        sampleTask?.cancel()
        sampleTask = nil
        sampleVoice = nil
        sampleLoading = false
        isSpeaking = false
        if let p = playing {
            playing = nil
            p.done.resume(returning: false)
        }
    }

    /// Plays a recorded sample (a voice pack's Listen button).
    func play(file: URL) {
        stop()
        willPlay()
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        samplePlayer = try? AVAudioPlayer(contentsOf: file)
        samplePlayer?.delegate = sampleDelegate
        samplePlayer?.play()
    }

    // MARK: - voice samples

    /// Whether `voice`'s sample is playing (or being fetched to play).
    func isPlayingSample(of voice: String) -> Bool { sampleVoice == voice }

    /// Plays a voice's recorded sample, or stops it if it is the one playing.
    func toggleSample(of voice: String, file: URL) {
        if stopIfPlaying(voice) { return }
        play(file: file)
        sampleVoice = voice
    }

    /// Plays a voice's sample once `load` has fetched it (from the internet), or stops it if it
    /// is the one playing or loading. `failed` runs if it couldn't be fetched.
    func toggleSample(of voice: String, load: @escaping @Sendable () async throws -> URL,
                      failed: @escaping @MainActor () -> Void) {
        if stopIfPlaying(voice) { return }
        stop()
        sampleVoice = voice
        sampleLoading = true
        sampleTask = Task { [weak self] in
            do {
                let file = try await load()
                guard let self, !Task.isCancelled, self.sampleVoice == voice else { return }
                self.sampleTask = nil
                self.play(file: file)
                self.sampleVoice = voice
            } catch {
                guard let self, !Task.isCancelled, self.sampleVoice == voice else { return }
                self.sampleTask = nil
                self.sampleVoice = nil
                self.sampleLoading = false
                failed()
            }
        }
    }

    /// Speaks a few words with a voice the user has (`speaking` starts it), or stops it if it is
    /// the one speaking.
    func toggleSample(of voice: String, speaking: () -> Void) {
        if stopIfPlaying(voice) { return }
        speaking()
        sampleVoice = voice
    }

    private func stopIfPlaying(_ voice: String) -> Bool {
        guard sampleVoice == voice else { return false }
        stop()
        return true
    }
}

/// Tells the speaker when a recorded sample has played to its end.
private final class SampleDelegate: NSObject, AVAudioPlayerDelegate, @unchecked Sendable {
    var onFinish: (@MainActor (AVAudioPlayer) -> Void)?

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let box = UncheckedPlayer(player: player)
        Task { @MainActor [onFinish] in onFinish?(box.player) }
    }
}

private struct UncheckedPlayer: @unchecked Sendable { let player: AVAudioPlayer }

/// Receives the engine's audio on its queue and schedules it on the player node.
final class PlayerSink: SpeechSink, @unchecked Sendable {
    private let player: AVAudioPlayerNode
    private let format: AVAudioFormat
    private let lock = NSLock()
    private var pending = 0
    private var finished = false
    private var onPlayed: (() -> Void)?
    private var frames: AVAudioFramePosition = 0
    private var start: AVAudioFramePosition?
    /// Held while a buffer is scheduled and while the sink is closed (never with `lock`, which the player's completion
    /// handlers take).
    private let scheduling = NSLock()
    private var closed = false

    init(player: AVAudioPlayerNode, format: AVAudioFormat) {
        self.player = player
        self.format = format
    }

    /// Frames written so far.
    var totalFrames: AVAudioFramePosition { lock.lock(); defer { lock.unlock() }; return frames }
    /// Where the player was when the first buffer was written.
    var startFrame: AVAudioFramePosition { lock.lock(); defer { lock.unlock() }; return start ?? 0 }

    func write(_ samples: [Int16]) {
        guard !samples.isEmpty,
              let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else { return }
        buf.frameLength = AVAudioFrameCount(samples.count)
        let out = buf.floatChannelData![0]
        for i in samples.indices { out[i] = Float(samples[i]) / 32768 }
        var position: AVAudioFramePosition = 0
        if let t = player.lastRenderTime, let pt = player.playerTime(forNodeTime: t) { position = pt.sampleTime }
        // scheduled while `scheduling` is held: `close` either comes first (the audio is dropped) or after (the
        // player's stop then clears it)
        scheduling.lock()
        defer { scheduling.unlock() }
        guard !closed else { return }
        lock.lock()
        pending += 1
        frames += AVAudioFramePosition(samples.count)
        if start == nil { start = position }
        lock.unlock()
        player.scheduleBuffer(buf, completionCallbackType: .dataPlayedBack) { [weak self] _ in self?.played() }
    }

    /// The utterance was stopped: nothing more is scheduled.
    func close() {
        scheduling.lock()
        closed = true
        scheduling.unlock()
    }

    func mark(_ name: String) {}

    private func played() {
        lock.lock()
        pending -= 1
        let done = finished && pending == 0
        let cb = done ? onPlayed : nil
        if done { onPlayed = nil }
        lock.unlock()
        cb?()
    }

    /// Calls `cb` once everything written so far has been heard (now, if it already has).
    func whenPlayed(_ cb: @escaping () -> Void) {
        lock.lock()
        finished = true
        if pending == 0 {
            lock.unlock()
            cb()
        } else {
            onPlayed = cb
            lock.unlock()
        }
    }
}
