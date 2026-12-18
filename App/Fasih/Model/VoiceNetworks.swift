import FasihEngine
import FasihKit
import Foundation
import Observation
import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Voice Networks (Fasih 2.2): a premium voice can learn, once, a small network from its own recordings that ranks the
/// pieces the engine may join by how the speaker really goes from one sound to the next. The app learns it (never the
/// speech extension, which only loads it), in a minute or so on a Mac and a few on an iPhone; the voice's switch
/// decides whether the engine uses it, and a network learned on one device reaches the others through iCloud. Each
/// premium voice's Voice Details shows its network: the switch, learning, a comparison, and deleting what it learned.
@MainActor @Observable
final class VoiceNetworks {
    typealias State = JoinNetwork.Status

    /// A network's file on this device: when it was learned and its size.
    struct Learned: Equatable {
        var date: Date
        var size: Int64
    }

    /// The comparison playing (or being prepared) for a voice, and which half is heard.
    struct Comparison: Equatable {
        enum Phase: Equatable { case preparing, withNetwork, withoutNetwork }
        var id: String
        var phase: Phase
    }

    private(set) var states: [String: State] = [:]
    private(set) var enabled: [String: Bool] = [:]
    /// Voices with a network file (valid or not), by id.
    private(set) var files: [String: Learned] = [:]
    private(set) var comparison: Comparison?
    @ObservationIgnored private var tokens: [String: CancelToken] = [:]
    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private var compareTask: Task<Void, Never>?
    /// The last comparison made (the voice, its network's date and the speech settings), heard again at once.
    @ObservationIgnored private var rendered: (key: String, with: [Int16], without: [Int16])?
    #if os(iOS)
    @ObservationIgnored private var backgroundTasks: [String: UIBackgroundTaskIdentifier] = [:]
    #endif

    private nonisolated static let changedKey = "voiceNetworkSwitchChanged"

    func attach(_ model: AppModel) {
        self.model = model
        refresh()
    }

    /// The premium voices installed on this device.
    var voices: [VoicePack] {
        (model?.voiceStore.installed.values.filter(\.isPremium) ?? [])
            .sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }

    nonisolated static func data(_ id: String) -> URL {
        FasihPaths.shared.packs.appendingPathComponent(id).appendingPathComponent("data")
    }

    func state(_ pack: VoicePack) -> State { states[pack.id] ?? .notLearned }
    func isEnabled(_ pack: VoicePack) -> Bool { enabled[pack.id] ?? false }
    func file(_ pack: VoicePack) -> Learned? { files[pack.id] }
    func isLearning(_ pack: VoicePack) -> Bool { if case .learning = state(pack) { true } else { false } }

    /// A premium voice's network in brief, for its row ("Network On", "Learning… 40%").
    func badge(_ pack: VoicePack) -> VoiceDetails.NetworkBadge? {
        VoiceDetails.networkBadge(state(pack), enabled: isEnabled(pack))
    }

    /// Reads each premium voice's switch and network from its folder (voices installed or removed, a network synced).
    func refresh() {
        let ids = voices.map(\.id)
        Task {
            // after TipKit is configured (at launch, once the app's model exists)
            VoiceNetworkTip.premiumVoiceInstalled = !ids.isEmpty
            let found = await Task.detached(priority: .utility) { () -> [(String, Bool, Bool, Learned?)] in
                ids.map { id in
                    let d = Self.data(id)
                    let file = JoinNetwork.fileInfo(in: d).map { Learned(date: $0.learned, size: $0.size) }
                    return (id, JoinNetwork.isEnabled(in: d), file != nil && JoinNetwork.isValid(in: d), file)
                }
            }.value
            for (id, on, valid, file) in found {
                enabled[id] = on
                files[id] = file
                if case .learning = states[id] { continue }
                if valid { states[id] = .learned } else if states[id] == .learned || states[id] == nil { states[id] = .notLearned }
            }
            // a network already on (switched on before Voice Details, or on another device): the tip has nothing to tell
            if found.contains(where: { $0.1 }) { VoiceNetworkTip().invalidate(reason: .actionPerformed) }
        }
    }

    /// The switch: on learns the network first when the voice has none.
    func setEnabled(_ on: Bool, for pack: VoicePack) {
        do {
            try JoinNetwork.setEnabled(on, in: Self.data(pack.id))
        } catch {
            states[pack.id] = .failed(error.localizedDescription)
            return
        }
        enabled[pack.id] = on
        Self.markChanged(VoiceSync.key(pack: pack.id))
        if on {
            VoiceNetworkTip().invalidate(reason: .actionPerformed)
            switch state(pack) {
            case .notLearned, .failed, .notBetter: learn(pack)
            default: break
            }
        } else if case .learning = state(pack) {
            cancel(pack)
        }
        model?.voiceSync.localChanged()
    }

    func learn(_ pack: VoicePack) {
        guard tokens[pack.id] == nil else { return }
        let token = CancelToken()
        tokens[pack.id] = token
        states[pack.id] = .learning(0)
        let id = pack.id, name = pack.displayName, data = Self.data(pack.id)
        AccessibilityNotification.Announcement(String(localized: "Learning “\(name)”…")).post()
        #if os(iOS)
        // learning goes on for a while if the app is put aside; it stops cleanly (nothing written) if iOS ends it
        backgroundTasks[id] = UIApplication.shared.beginBackgroundTask(withName: "Voice Network") { [weak self] in
            // the time is up: stop learning and end the task now, before iOS ends the app (the learning loop sees
            // the cancel and returns without writing anything)
            token.cancel()
            MainActor.assumeIsolated {
                if let t = self?.backgroundTasks.removeValue(forKey: id) { UIApplication.shared.endBackgroundTask(t) }
            }
        }
        #endif
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated], reason: "Learning a voice network")
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Result<JoinNetwork.Outcome, Error> in
                var last = -1
                return Result {
                    try JoinNetwork.learn(in: data, cancel: token) { fraction in
                        let percent = Int(fraction * 100)
                        if percent != last {
                            last = percent
                            Task { @MainActor in
                                if case .learning = self.states[id] { self.states[id] = .learning(fraction) }
                            }
                        }
                        return true
                    }
                }
            }.value
            ProcessInfo.processInfo.endActivity(activity)
            #if os(iOS)
            if let t = backgroundTasks.removeValue(forKey: id) { UIApplication.shared.endBackgroundTask(t) }
            #endif
            tokens[id] = nil
            switch result {
            case .success(.learned):
                states[id] = .learned
                files[id] = JoinNetwork.fileInfo(in: data).map { Learned(date: $0.learned, size: $0.size) }
                rendered = nil
                AccessibilityNotification.Announcement(String(localized: "“\(name)” is ready with its network.")).post()
                model?.voiceSync.localChanged()
            case .success(.notBetter):
                // nothing better than the plain join cost: the switch goes back off, as nothing would change
                states[id] = .notBetter
                switchOff(id, data)
                AccessibilityNotification.Announcement(String(localized: "“\(name)” doesn’t improve with a network.")).post()
            case .success(.cancelled):
                // a network learned before stays as it was; with none, the switch goes back off (it said the voice
                // uses a network it doesn't have)
                let learnedBefore = files[id] != nil && JoinNetwork.isValid(in: data)
                states[id] = learnedBefore ? .learned : .notLearned
                if !learnedBefore { switchOff(id, data) }
            case .failure(let e):
                states[id] = .failed(e.localizedDescription)
                if !(files[id] != nil && JoinNetwork.isValid(in: data)) { switchOff(id, data) }
                AccessibilityNotification.Announcement(String(localized: "Couldn’t learn the network for “\(name)”.")).post()
            }
        }
    }

    func cancel(_ pack: VoicePack) { tokens[pack.id]?.cancel() }

    /// The switch back off when learning leaves the voice without a network.
    private func switchOff(_ id: String, _ data: URL) {
        try? JoinNetwork.setEnabled(false, in: data)
        enabled[id] = false
        Self.markChanged(VoiceSync.key(pack: id))
    }

    /// Delete Learned Network: the voice goes back to its plain joins and Not Learned, its switch off, and the space is
    /// freed. iCloud is told by the caller (`VoiceSyncModel`), which knows whether this device only or all devices.
    func delete(_ pack: VoicePack) {
        if comparison?.id == pack.id { stopComparison() }
        cancel(pack)
        let data = Self.data(pack.id)
        do {
            try JoinNetwork.remove(in: data)
        } catch {
            states[pack.id] = .failed(error.localizedDescription)
            return
        }
        states[pack.id] = .notLearned
        enabled[pack.id] = false
        files[pack.id] = nil
        rendered = nil
        AccessibilityNotification.Announcement(String(localized: "The network of “\(pack.displayName)” was deleted.")).post()
    }

    /// A network deleted from all devices on another device: this copy goes too, quietly (the voice stays).
    func removedElsewhere(key: String) {
        guard let pack = voices.first(where: { VoiceSync.key(pack: $0.id) == key }) else { return }
        if comparison?.id == pack.id { stopComparison() }
        cancel(pack)
        try? JoinNetwork.remove(in: Self.data(pack.id))
        states[pack.id] = .notLearned
        enabled[pack.id] = false
        files[pack.id] = nil
        rendered = nil
    }

    // MARK: - the comparison

    /// Plays one sentence with the voice's network, then without it (again: stops). Each half is said first (an
    /// announcement VoiceOver speaks before the sound) and shown (`comparison`). It plays as the app's own speech: it
    /// stops whatever else plays in the app, and stops when something else starts.
    func toggleComparison(_ pack: VoicePack) {
        if comparison?.id == pack.id {
            stopComparison()
            return
        }
        stopComparison()
        guard let model, case .learned = state(pack) else { return }
        let speaker = model.speaker
        speaker.stop()
        comparison = Comparison(id: pack.id, phase: .preparing)
        let id = pack.id
        compareTask = Task { [weak self] in
            guard let self else { return }
            let audio: (with: [Int16], without: [Int16])
            do {
                audio = try await self.comparisonAudio(pack)
            } catch {
                guard !Task.isCancelled, self.comparison?.id == id else { return }
                self.comparison = nil
                AccessibilityNotification.Announcement(String(localized: "Couldn’t play the comparison.")).post()
                return
            }
            for (phase, samples) in [(Comparison.Phase.withNetwork, audio.with), (.withoutNetwork, audio.without)] {
                guard !Task.isCancelled, self.comparison?.id == id else { return }
                self.comparison = Comparison(id: id, phase: phase)
                await Self.announceAndWait(phase == .withNetwork ? String(localized: "With Network") : String(localized: "Without Network"))
                guard !Task.isCancelled, self.comparison?.id == id else { return }
                // false: stopped (the button, or other audio in the app)
                guard await speaker.play(samples) else {
                    if !Task.isCancelled, self.comparison?.id == id { self.comparison = nil }
                    return
                }
            }
            if self.comparison?.id == id { self.comparison = nil }
        }
    }

    func stopComparison() {
        compareTask?.cancel()
        compareTask = nil
        guard let c = comparison else { return }
        comparison = nil
        if c.phase != .preparing { model?.speaker.stop() }
    }

    /// The two halves, made offline (`NetworkComparison`), or the last ones when nothing changed since.
    private func comparisonAudio(_ pack: VoicePack) async throws -> (with: [Int16], without: [Int16]) {
        guard let model else { throw NetworkComparison.Failure.voiceUnavailable }
        let settings = model.settings
        let data = Self.data(pack.id)
        let key = [pack.id, pack.version, "\(files[pack.id]?.date.timeIntervalSince1970 ?? 0)", "\(settings.rate)",
                   "\(settings.pitch)", "\(settings.volume)", "\(settings.rateBoost)", settings.diacritizer.rawValue].joined(separator: "|")
        if let r = rendered, r.key == key { return (r.with, r.without) }
        let text = NetworkComparison.sentence(language: pack.voice.language)
        let token = CancelToken()
        let audio = try await withTaskCancellationHandler {
            try await Task.detached(priority: .userInitiated) {
                try NetworkComparison.render(data: data, text: text, settings: settings, cancel: token)
            }.value
        } onCancel: {
            token.cancel()
        }
        try Task.checkCancellation()
        rendered = (key, audio.with, audio.without)
        return audio
    }

    /// Says `text` to VoiceOver users and returns once it has been said (or after a few seconds); at once when VoiceOver
    /// is off, after a short pause.
    private static func announceAndWait(_ text: String) async {
        #if os(iOS)
        guard UIAccessibility.isVoiceOverRunning else {
            try? await Task.sleep(for: .milliseconds(300))
            return
        }
        let waiter = AnnouncementWaiter()
        AccessibilityNotification.Announcement(text).post()
        await waiter.wait(seconds: 3)
        try? await Task.sleep(for: .milliseconds(150))
        #else
        guard NSWorkspace.shared.isVoiceOverEnabled else {
            try? await Task.sleep(for: .milliseconds(300))
            return
        }
        AccessibilityNotification.Announcement(text).post()
        // macOS does not say when an announcement has been spoken
        try? await Task.sleep(for: .milliseconds(1200))
        #endif
    }

    // MARK: - iCloud

    /// When each voice's switch was last changed on this device (by key), for iCloud to follow the latest change.
    nonisolated static func changedDates() -> [String: Date] {
        let raw = UserDefaults.standard.dictionary(forKey: changedKey) as? [String: Double] ?? [:]
        return raw.mapValues { Date(timeIntervalSince1970: $0) }
    }

    nonisolated static func markChanged(_ key: String, at date: Date = Date()) {
        var raw = UserDefaults.standard.dictionary(forKey: changedKey) as? [String: Double] ?? [:]
        raw[key] = date.timeIntervalSince1970
        UserDefaults.standard.set(raw, forKey: changedKey)
    }

    /// The switch as another device left it (iCloud), with that device's date, so it is not sent back.
    func applySwitch(_ on: Bool, key: String, changed: Date) {
        guard let pack = voices.first(where: { VoiceSync.key(pack: $0.id) == key }) else { return }
        try? JoinNetwork.setEnabled(on, in: Self.data(pack.id))
        enabled[pack.id] = on
        Self.markChanged(key, at: changed)
    }
}

#if os(iOS)
/// Waits for VoiceOver to finish speaking the next announcement (UIKit says when).
@MainActor
private final class AnnouncementWaiter {
    private var observer: NSObjectProtocol?
    private var continuation: CheckedContinuation<Void, Never>?
    private var done = false

    init() {
        observer = NotificationCenter.default.addObserver(forName: UIAccessibility.announcementDidFinishNotification, object: nil,
                                                          queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.finish() }
        }
    }

    func wait(seconds: Double) async {
        guard !done else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            self?.finish()
        }
        await withCheckedContinuation { c in
            if done { c.resume() } else { continuation = c }
        }
    }

    private func finish() {
        done = true
        if let o = observer { NotificationCenter.default.removeObserver(o) }
        observer = nil
        continuation?.resume()
        continuation = nil
    }
}
#endif
