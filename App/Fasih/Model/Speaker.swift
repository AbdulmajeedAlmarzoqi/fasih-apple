import AVFoundation
import FasihEngine
import FasihKit
import Observation

/// The app's own speech (Try it, Listen buttons, previews): Fasih's engine in this process,
/// played through AVAudioEngine. VoiceOver uses the speech extension instead.
@MainActor @Observable
final class Speaker {
    private(set) var isSpeaking = false
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24000, channels: 1, interleaved: false)!
    private var token: CancelToken?
    private var utterance = 0
    private var samplePlayer: AVAudioPlayer?

    init() {
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
    }

    private func start() {
        #if os(iOS) || os(visionOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        if !engine.isRunning {
            engine.prepare()
            try? engine.start()
        }
        if !player.isPlaying { player.play() }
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
                Task { @MainActor in
                    guard let self, self.utterance == id else { return }
                    self.isSpeaking = false
                }
            }
        }
    }

    func stop() {
        token?.cancel()
        token = nil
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

    init(player: AVAudioPlayerNode, format: AVAudioFormat) {
        self.player = player
        self.format = format
    }

    func write(_ samples: [Int16]) {
        guard !samples.isEmpty,
              let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else { return }
        buf.frameLength = AVAudioFrameCount(samples.count)
        let out = buf.floatChannelData![0]
        for i in samples.indices { out[i] = Float(samples[i]) / 32768 }
        lock.lock(); pending += 1; lock.unlock()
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
