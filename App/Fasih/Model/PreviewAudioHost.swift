import AVFoundation
import FasihConvert
import FasihKit
import SwiftUI
#if os(iOS)
import MediaPlayer
#endif

extension Notification.Name {
    /// Something in the app (the notification's object) is about to play audio: whatever else in the app plays stops,
    /// so one thing plays at a time (Listen and the voices' samples, Convert to Audio's player).
    static let fasihAudioWillPlay = Notification.Name("FasihAudioWillPlay")
}

/// What Convert to Audio's player needs from the app: the app's own speech stops when it plays (and it pauses when the
/// speech starts); on iPhone and iPad, the audio session (playback while it plays, released when it stops, so other
/// apps' audio comes back), interruptions (a call pauses it; it resumes only if the system says so), headphones
/// unplugged (it pauses), and Now Playing on the Lock Screen and in Control Center (play, pause, 15 seconds back and
/// forward, the position, the speed), cleared when the file is unloaded.
@MainActor
final class PreviewAudioHost: AudioPreviewHost {
    static let shared = PreviewAudioHost()

    private weak var preview: AudioPreview?
    /// The app's other audio started since the player last played: the session is theirs now.
    private var otherAudioPlaying = false
    private var observers: [NSObjectProtocol] = []
    #if os(iOS)
    private var observingSession = false
    private var requestedSession = false
    private var deactivation: Task<Void, Never>?
    private var resumeAfterInterruption = false
    private var commands: [(MPRemoteCommand, Any)] = []
    #endif

    private init() {
        observers.append(NotificationCenter.default.addObserver(forName: .fasihAudioWillPlay, object: nil, queue: .main) { note in
            let other = !(note.object is PreviewAudioHost)
            MainActor.assumeIsolated {
                if other { PreviewAudioHost.shared.otherAudioWillPlay() }
            }
        })
    }

    private func otherAudioWillPlay() {
        otherAudioPlaying = true
        #if os(iOS)
        deactivation?.cancel()
        requestedSession = false
        resumeAfterInterruption = false
        clearNowPlaying()
        #endif
        guard let preview, preview.isPlaying else { return }
        Diagnostics.log(.convert, "preview: paused for the app's speech")
        preview.pause()
    }

    // MARK: - AudioPreviewHost

    func previewWillPlay(_ preview: AudioPreview) -> Bool {
        self.preview = preview
        otherAudioPlaying = false
        NotificationCenter.default.post(name: .fasihAudioWillPlay, object: self)
        #if os(iOS)
        deactivation?.cancel()
        resumeAfterInterruption = false
        observeSession()
        #endif
        return true
    }

    func previewDidStop(_ preview: AudioPreview) {
        #if os(iOS)
        updateNowPlaying(preview)
        // the app's speech may have taken the session over meanwhile
        guard !otherAudioPlaying, requestedSession else { return }
        deactivation = Task { [weak self, weak preview] in
            guard let self, !Task.isCancelled, !self.otherAudioPlaying, preview?.isPlaying != true else { return }
            do {
                try await FasihAudioSession.deactivate()
                if !Task.isCancelled { self.requestedSession = false }
            } catch {
                if !Task.isCancelled {
                    Diagnostics.log(.convert, "preview: audio session release failed (\(Diagnostics.describe(error)))")
                }
            }
        }
        #endif
    }

    func previewDidChange(_ preview: AudioPreview) {
        #if os(iOS)
        updateNowPlaying(preview)
        #endif
    }

    func previewDidUnload(_ preview: AudioPreview) {
        #if os(iOS)
        resumeAfterInterruption = false
        clearNowPlaying()
        #endif
    }

    func previewDidFail(_ preview: AudioPreview) {
        AccessibilityNotification.Announcement(String(localized: "Couldn’t play the audio file.")).post()
    }

    #if os(iOS)
    // MARK: - the audio session

    private func observeSession() {
        guard !observingSession else { return }
        observingSession = true
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: .main) { note in
            let info = note.userInfo ?? [:]
            let type = (info[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            let resume = (info[AVAudioSessionInterruptionOptionKey] as? UInt)
                .map { AVAudioSession.InterruptionOptions(rawValue: $0).contains(.shouldResume) } ?? false
            MainActor.assumeIsolated { PreviewAudioHost.shared.interrupted(began: type == .began, shouldResume: resume) }
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session, queue: .main) { note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init)
            MainActor.assumeIsolated {
                // headphones unplugged, a Bluetooth device gone: pause, as Apple's players do
                if reason == .oldDeviceUnavailable { PreviewAudioHost.shared.pause("the audio route was lost") }
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: session,
                                            queue: .main) { _ in
            MainActor.assumeIsolated { PreviewAudioHost.shared.pause("the media services were reset") }
        })
    }

    private func interrupted(began: Bool, shouldResume: Bool) {
        guard let preview else { return }
        if began {
            guard preview.isPlaying else { return }
            Diagnostics.log(.convert, "preview: interrupted")
            resumeAfterInterruption = true
            preview.pause()
        } else {
            Diagnostics.log(.convert, "preview: interruption ended\(shouldResume ? ", resuming" : "")")
            if resumeAfterInterruption && shouldResume && !otherAudioPlaying { preview.play() }
            resumeAfterInterruption = false
        }
    }

    private func pause(_ why: String) {
        resumeAfterInterruption = false
        guard let preview, preview.isPlaying else { return }
        Diagnostics.log(.convert, "preview: paused, \(why)")
        preview.pause()
    }

    // MARK: - Now Playing

    private func showNowPlaying(_ preview: AudioPreview) {
        if commands.isEmpty {
            let center = MPRemoteCommandCenter.shared()
            func add(_ command: MPRemoteCommand, _ action: @escaping @MainActor (AudioPreview, MPRemoteCommandEvent) -> Void) {
                command.isEnabled = true
                let target = command.addTarget { [weak preview] event in
                    guard let preview else { return .noActionableNowPlayingItem }
                    let box = EventBox(event: event)
                    Task { @MainActor in action(preview, box.event) }
                    return .success
                }
                commands.append((command, target))
            }
            add(center.playCommand) { p, _ in p.play() }
            add(center.pauseCommand) { p, _ in p.pause() }
            add(center.togglePlayPauseCommand) { p, _ in p.togglePlayback() }
            center.skipBackwardCommand.preferredIntervals = [NSNumber(value: AudioPreview.skipInterval)]
            center.skipForwardCommand.preferredIntervals = [NSNumber(value: AudioPreview.skipInterval)]
            add(center.skipBackwardCommand) { p, e in
                p.skip(by: -((e as? MPSkipIntervalCommandEvent)?.interval ?? AudioPreview.skipInterval))
            }
            add(center.skipForwardCommand) { p, e in
                p.skip(by: (e as? MPSkipIntervalCommandEvent)?.interval ?? AudioPreview.skipInterval)
            }
            add(center.changePlaybackPositionCommand) { p, e in
                if let e = e as? MPChangePlaybackPositionCommandEvent { p.seek(to: e.positionTime) }
            }
            center.changePlaybackRateCommand.supportedPlaybackRates = AudioPreview.rates.map { NSNumber(value: $0) }
            add(center.changePlaybackRateCommand) { p, e in
                if let e = e as? MPChangePlaybackRateCommandEvent { p.setRate(Double(e.playbackRate)) }
            }
        }
        updateNowPlaying(preview)
    }

    /// The title, the length, where playback is and its speed (the system moves the time on from there).
    private func updateNowPlaying(_ preview: AudioPreview) {
        guard !commands.isEmpty, preview.status == .ready else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: preview.title,
            MPMediaItemPropertyArtist: String(localized: "Fasih"),
            MPMediaItemPropertyPlaybackDuration: preview.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: preview.currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: preview.isPlaying ? preview.rate : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
    }

    private func clearNowPlaying() {
        guard !commands.isEmpty else { return }
        for (command, target) in commands {
            command.removeTarget(target)
            command.isEnabled = false
        }
        commands = []
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }
    #endif
}

#if os(iOS)
extension PreviewAudioHost: AudioPreviewSessionHost {
    func activatePreview(_ preview: AudioPreview) async throws {
        try Task.checkCancellation()
        requestedSession = true
        try await FasihAudioSession.activate()
        // The person may have paused, switched files or started a voice sample while
        // the audio service was busy. Do not reclaim Now Playing for that request.
        try Task.checkCancellation()
        guard self.preview === preview, preview.isPlaying, !otherAudioPlaying else { throw CancellationError() }
        showNowPlaying(preview)
    }
}

/// Carries a remote command's event to the main actor.
private struct EventBox: @unchecked Sendable {
    let event: MPRemoteCommandEvent
}
#endif
