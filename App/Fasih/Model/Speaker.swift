import AVFoundation
import Accessibility
import FasihEngine
import FasihKit
import Observation

#if os(iOS)
/// Serialize activation and release across speech, recorded samples and the conversion player.
/// An older request can still be completing on the audio service after its UI was dismissed.
@MainActor
enum FasihAudioSession {
    private static var tail: Task<Void, Error>?
    private static var generation = 0
    private enum Failure: Error { case refused }

    static func activate() async throws { try await change(active: true) }
    static func deactivate() async throws { try await change(active: false) }

    private static func change(active: Bool) async throws {
        try Task.checkCancellation()
        let previous = tail
        generation &+= 1
        let id = generation
        let next = Task.detached(priority: .userInitiated) {
            _ = await previous?.result
            try Task.checkCancellation()
            let session = AVAudioSession.sharedInstance()
            if active && (session.category != .playback || session.mode != .spokenAudio) {
                try session.setCategory(.playback, mode: .spokenAudio)
            }
            if #available(iOS 27.0, *) {
                if active {
                    guard try await session.activate() else { throw Failure.refused }
                } else {
                    guard try await session.deactivate(options: .notifyOthersOnDeactivation) else { throw Failure.refused }
                }
            } else {
                try session.setActive(active, options: active ? [] : .notifyOthersOnDeactivation)
            }
        }
        tail = next
        defer { if id == generation { tail = nil } }
        try await withTaskCancellationHandler {
            try await next.value
            try Task.checkCancellation()
        } onCancel: { next.cancel() }
    }
}
#endif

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
    private let playerStops = DispatchQueue(label: "com.abdulmajeedalmarzoqi.fasih.player.stop", qos: .default)
    @ObservationIgnored private var startedPlayer = false
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24000, channels: 1, interleaved: false)!
    private var token: CancelToken?
    /// The current utterance's audio, closed when it is stopped.
    private var sink: PlayerSink?
    private var utterance = 0
    private var samplePlayer: AVAudioPlayer?
    private let sampleDelegate = SampleDelegate()
    private var sampleTask: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?
    private var startup: Task<Void, Never>?
    /// The voice whose sample is playing, or being fetched to play: a row shows Stop for it.
    private(set) var sampleVoice: String?
    /// Whether that sample is still being downloaded.
    private(set) var sampleLoading = false
    @ObservationIgnored private var configurationObserver: NSObjectProtocol?
    @ObservationIgnored private var otherAudioObserver: NSObjectProtocol?
    #if os(iOS)
    @ObservationIgnored private var sessionObservers: [NSObjectProtocol] = []
    #endif
    /// Audio made elsewhere being played (`play(_:)`): told whether it was heard to the end.
    @ObservationIgnored private var playing: (utterance: Int, done: CheckedContinuation<Bool, Never>)?

    init() {
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        #if os(iOS)
        // once, before the engine first starts: changing it later reconfigures the engine
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio)
        sessionObservers.append(NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: session, queue: .main
        ) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
            MainActor.assumeIsolated { self?.interrupt() }
        })
        sessionObservers.append(NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: session, queue: .main
        ) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
            MainActor.assumeIsolated { self?.interrupt() }
        })
        #endif
        sampleDelegate.onFinish = { [weak self] player, success in
            // the sample played to its end (not one stopped or replaced since)
            guard let self, player === self.samplePlayer else { return }
            self.samplePlayer = nil
            self.sampleVoice = nil
            if !success { self.playbackFailed() }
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

    private func interrupt() {
        if isSpeaking || sampleVoice != nil || samplePlayer != nil { stop() }
    }

    private func playbackFailed() {
        AccessibilityNotification.Announcement(String(localized: "Couldn’t play the audio file.")).post()
    }

    /// AVAudioPlayerNode.stop drains the pending callbacks synchronously. Wait for an
    /// earlier stop without blocking the main actor or the player's completion queue.
    private func waitForStop() async {
        await withCheckedContinuation { done in
            playerStops.async { done.resume() }
        }
    }

    private func start(_ id: Int) async -> Bool {
        await waitForStop()
        guard id == utterance, isSpeaking, !Task.isCancelled else { return false }
        do {
            #if os(iOS)
            try await FasihAudioSession.activate()
            #endif
            guard id == utterance, isSpeaking, !Task.isCancelled else { return false }
            if !engine.isRunning {
                engine.prepare()
                try engine.start()
            }
            player.volume = 1
            if !player.isPlaying {
                if #available(iOS 27.0, macOS 27.0, *) {
                    try player.playAudio()
                } else {
                    player.play()
                }
            }
            startedPlayer = true
            return true
        } catch {
            guard id == utterance else { return false }
            if Task.isCancelled { stop(); return false }
            Diagnostics.error(.speech, "Audio playback failed: \(Diagnostics.failureCategory(error))")
            stop()
            playbackFailed()
            return false
        }
    }

    private func engineReconfigured() {
        guard isSpeaking, sink != nil else { return }
        stop()
    }

    /// Speaks plain text with the app's voice and settings (or `voice`).
    func speak(_ text: String, voice: String? = nil, secondary: String? = nil) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        speak(SpeechSequence(text: text), voice: voice, secondary: secondary)
    }

    func speak(_ sequence: SpeechSequence, voice: String? = nil, secondary: String? = nil) {
        stop()
        willPlay()
        let id = utterance
        isSpeaking = true
        startup = Task { [weak self] in
            guard let self, await self.start(id) else { return }
            self.startup = nil
            self.synthesize(sequence, voice: voice, secondary: secondary, id: id)
        }
    }

    private func synthesize(_ sequence: SpeechSequence, voice: String?, secondary: String?, id: Int) {
        let sink = PlayerSink(player: player, format: format) { [weak self] in
            Task { @MainActor in
                guard let self, self.utterance == id, self.isSpeaking else { return }
                self.stop()
                self.playbackFailed()
            }
        }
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
        willPlay()
        let id = utterance
        isSpeaking = true
        guard await start(id) else {
            if id == utterance { stop() }
            return false
        }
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
        sink = nil
        token = nil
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
        // Late completion of the previous synthesis must not cancel the new player's watchdog.
        guard utterance == id, self.sink === sink, isSpeaking else { return }
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            var lastFrame: AVAudioFramePosition?
            var lastProgress = ContinuousClock.now
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                guard let self, self.utterance == id, self.isSpeaking else { return }
                guard self.engine.isRunning, self.player.isPlaying else { self.stop(); return }
                // A missing render time at startup does not mean playback is finished.
                let played = self.playedFrames()
                if let played, played >= sink.startFrame + sink.totalFrames + 12_000 {
                    self.finish(id)
                    return
                }
                if played != lastFrame {
                    lastFrame = played
                    lastProgress = .now
                } else if lastProgress.duration(to: .now) >= .seconds(5) {
                    self.stop()
                    self.playbackFailed()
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
        utterance &+= 1
        startup?.cancel()
        startup = nil
        token?.cancel()
        token = nil
        // before the player stops: audio the engine still writes after the cancel is dropped, never played at the
        // start of the next utterance
        sink?.close()
        sink = nil
        watchdog?.cancel()
        watchdog = nil
        if startedPlayer {
            startedPlayer = false
            player.volume = 0
            let node = player
            playerStops.async { node.stop() }
        }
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
    private func play(file: URL, voice: String) {
        stop()
        willPlay()
        sampleVoice = voice
        let id = utterance
        sampleTask = Task { [weak self] in
            do {
                await self?.waitForStop()
                try Task.checkCancellation()
                #if os(iOS)
                try await FasihAudioSession.activate()
                #endif
                guard let self, self.utterance == id, !Task.isCancelled else { return }
                self.sampleTask = nil
                let sample = try AVAudioPlayer(contentsOf: file)
                sample.delegate = self.sampleDelegate
                guard sample.play() else {
                    self.sampleVoice = nil
                    self.playbackFailed()
                    return
                }
                self.samplePlayer = sample
            } catch {
                guard let self, self.utterance == id, !Task.isCancelled else { return }
                self.sampleTask = nil
                self.sampleVoice = nil
                Diagnostics.error(.speech, "Sample playback failed: \(Diagnostics.failureCategory(error))")
                self.playbackFailed()
            }
        }
    }

    // MARK: - voice samples

    /// Whether `voice`'s sample is playing (or being fetched to play).
    func isPlayingSample(of voice: String) -> Bool { sampleVoice == voice }

    /// Plays a voice's recorded sample, or stops it if it is the one playing.
    func toggleSample(of voice: String, file: URL) {
        if stopIfPlaying(voice) { return }
        play(file: file, voice: voice)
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
                self.play(file: file, voice: voice)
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
        if isSpeaking { sampleVoice = voice }
    }

    private func stopIfPlaying(_ voice: String) -> Bool {
        guard sampleVoice == voice else { return false }
        stop()
        return true
    }
}

/// Tells the speaker when a recorded sample has played to its end.
private final class SampleDelegate: NSObject, AVAudioPlayerDelegate, @unchecked Sendable {
    var onFinish: (@MainActor (AVAudioPlayer, Bool) -> Void)?

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let box = UncheckedPlayer(player: player)
        Task { @MainActor [onFinish] in onFinish?(box.player, flag) }
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        audioPlayerDidFinishPlaying(player, successfully: false)
    }
}

private struct UncheckedPlayer: @unchecked Sendable { let player: AVAudioPlayer }

/// Receives the engine's audio on its queue and schedules it on the player node.
final class PlayerSink: SpeechSink, @unchecked Sendable {
    private let player: AVAudioPlayerNode
    private let format: AVAudioFormat
    private let lock = NSCondition()
    private var pendingFrames = 0
    private let onStall: (@Sendable () -> Void)?
    private var interrupted = false
    private var finished = false
    private var onPlayed: (() -> Void)?
    private var frames: AVAudioFramePosition = 0
    private var start: AVAudioFramePosition?
    /// Held while a buffer is scheduled and while the sink is closed (never with `lock`, which the player's completion
    /// handlers take).
    private let scheduling = NSLock()
    private var closed = false

    init(player: AVAudioPlayerNode, format: AVAudioFormat, onStall: (@Sendable () -> Void)? = nil) {
        self.player = player
        self.format = format
        self.onStall = onStall
    }

    /// A fast synthesizer can produce minutes of PCM in seconds. Only its background writer
    /// waits for room. Voice comparisons on the main actor write a single, already prepared clip.
    private func waitForPlayback() -> Bool {
        guard let onStall else { return true }
        lock.lock()
        let limit = Int(format.sampleRate * 8)
        while !interrupted && pendingFrames >= limit {
            if !lock.wait(until: Date(timeIntervalSinceNow: 10)), !interrupted, pendingFrames >= limit {
                interrupted = true
                lock.unlock()
                onStall()
                return false
            }
        }
        let ready = !interrupted
        lock.unlock()
        return ready
    }

    /// Frames written so far.
    var totalFrames: AVAudioFramePosition { lock.lock(); defer { lock.unlock() }; return frames }
    /// Where the player was when the first buffer was written.
    var startFrame: AVAudioFramePosition { lock.lock(); defer { lock.unlock() }; return start ?? 0 }

    func write(_ samples: [Int16]) {
        guard !samples.isEmpty, waitForPlayback(),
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
        pendingFrames += samples.count
        frames += AVAudioFramePosition(samples.count)
        if start == nil { start = position }
        lock.unlock()
        let count = samples.count
        player.scheduleBuffer(buf, completionCallbackType: .dataPlayedBack) { [weak self] _ in self?.played(count) }
    }

    /// The utterance was stopped: nothing more is scheduled.
    func close() {
        scheduling.lock()
        closed = true
        scheduling.unlock()
        lock.lock()
        interrupted = true
        lock.broadcast()
        lock.unlock()
    }

    func mark(_ name: String) {}

    private func played(_ count: Int) {
        lock.lock()
        pendingFrames -= count
        lock.signal()
        let done = finished && pendingFrames == 0
        let cb = done ? onPlayed : nil
        if done { onPlayed = nil }
        lock.unlock()
        cb?()
    }

    /// Calls `cb` once everything written so far has been heard (now, if it already has).
    func whenPlayed(_ cb: @escaping () -> Void) {
        lock.lock()
        finished = true
        if pendingFrames == 0 {
            lock.unlock()
            cb()
        } else {
            onPlayed = cb
            lock.unlock()
        }
    }
}

extension Speaker {
    /// Fasih’s Tiny-voca sample sentences, in the speaker’s language. A secondary voice must
    /// receive the language tag as well, even if the user's usual secondary voice differs.
    func playSample(of voice: TinyVoice) {
        let text = Self.tinySamples[voice.language] ?? voice.speaker.id
        if voice.isMain {
            speak(text, voice: voice.id)
        } else {
            speak(SpeechSequence(items: [.text(text)], language: voice.language), voice: voice.id, secondary: voice.id)
        }
    }

    private static let tinySamples: [String: String] = [
        "ar": "ذَهَبَ الوَلَدُ إِلَى المَدْرَسَةِ صَبَاحًا، وَقَرَأَ كِتَابًا جَدِيدًا عَنْ تَارِيخِ المُدُنِ القَدِيمَةِ.",
        "da": "Vejret er meget smukt i dag, og børnene leger i haven. I aften læser de en ny bog sammen.",
        "de": "Der Junge ging heute Morgen zur Schule und las ein neues Buch über die Geschichte alter Städte.",
        "el": "Ο καιρός είναι πολύ όμορφος σήμερα και τα παιδιά παίζουν στον κήπο. Το βράδυ θα διαβάσουν ένα βιβλίο.",
        "en": "The boy walked to school this morning and read a new book about the history of old cities.",
        "es": "El niño fue a la escuela esta mañana y leyó un libro nuevo sobre la historia de las ciudades antiguas.",
        "fa": "امروز هوا خیلی خوب است و بچه‌ها در باغ بازی می‌کنند. شب آنها یک کتاب تازه می‌خوانند.",
        "fr": "Le garçon est allé à l'école ce matin et a lu un nouveau livre sur l'histoire des villes anciennes.",
        "hi": "आज मौसम बहुत अच्छा है और बच्चे बगीचे में खेल रहे हैं। शाम को वे एक नई किताब पढ़ेंगे।",
        "lg": "Leero obudde bulungi nnyo, era abaana bazannyira mu nnimiro. Akawungeezi bajja kusoma ekitabo.",
        "ms": "Cuaca hari ini sangat baik dan kanak-kanak bermain di taman. Malam ini mereka akan membaca buku baharu.",
        "nl": "Het weer is vandaag erg mooi en de kinderen spelen in de tuin. Vanavond lezen ze samen een nieuw boek.",
        "pt": "O menino foi à escola hoje de manhã e leu um livro novo sobre a história das cidades antigas.",
        "ru": "Сегодня очень хорошая погода, и дети играют в саду. Вечером они вернутся домой и будут читать книгу.",
        "si": "අද කාලගුණය ඉතා හොඳයි. ළමයි වත්තේ සෙල්ලම් කරති.",
        "sw": "Hali ya hewa ni nzuri sana leo, na watoto wanacheza bustanini. Jioni watasoma kitabu kipya.",
        "tr": "Bugün hava çok güzel ve çocuklar bahçede oynuyor. Akşam eve dönüp yeni bir kitap okuyacaklar.",
        "ur": "آج موسم بہت اچھا ہے اور بچے باغ میں کھیل رہے ہیں۔ شام کو وہ ایک نئی کتاب پڑھیں گے۔",
        "uz": "Bugun havo juda yaxshi va bolalar bog'da o'ynashmoqda. Kechqurun ular yangi kitob o'qiydilar.",
        "zh": "今天天气很好，孩子们在花园里玩。晚上他们回家一起读一本新书。",
    ]
}
