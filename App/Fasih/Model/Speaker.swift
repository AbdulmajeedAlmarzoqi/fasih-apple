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
    private var utterance = 0
    private var samplePlayer: AVAudioPlayer?
    private var watchdog: Task<Void, Never>?
    @ObservationIgnored private var configurationObserver: NSObjectProtocol?

    init() {
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        #if os(iOS) || os(visionOS)
        // once, before the engine first starts: changing it later reconfigures the engine
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        #endif
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            // the engine has stopped itself; what was queued will not be played
            MainActor.assumeIsolated { self?.engineReconfigured() }
        }
    }

    private func start() {
        #if os(iOS) || os(visionOS)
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
        token = SynthesisHost.shared.speak(sequence, voice: voice, secondaryVoice: secondary, forSystem: false, sink: sink) { [weak self] _ in
            sink.whenPlayed {
                Task { @MainActor in self?.finish(id) }
            }
            Task { @MainActor in self?.watch(id, sink: sink) }
        }
    }

    /// The end of utterance `id` (ignored if another one has started since).
    private func finish(_ id: Int) {
        guard utterance == id, isSpeaking else { return }
        isSpeaking = false
        watchdog?.cancel()
        watchdog = nil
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
        watchdog?.cancel()
        watchdog = nil
        SynthesisHost.shared.cancel()
        player.stop()
        samplePlayer?.stop()
        isSpeaking = false
    }

    /// Plays a recorded sample (a voice pack's Listen button).
    func play(file: URL) {
        stop()
        #if os(iOS) || os(visionOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        samplePlayer = try? AVAudioPlayer(contentsOf: file)
        samplePlayer?.play()
    }
}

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
        lock.lock()
        pending += 1
        frames += AVAudioFramePosition(samples.count)
        if start == nil { start = position }
        lock.unlock()
        player.scheduleBuffer(buf, completionCallbackType: .dataPlayedBack) { [weak self] _ in self?.played() }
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
