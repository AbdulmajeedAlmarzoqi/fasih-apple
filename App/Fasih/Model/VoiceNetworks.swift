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
/// speech extension, which only loads it), in a minute or two on a Mac and a few on an iPhone; the voice's switch
/// decides whether the engine uses it, and a network learned on one device reaches the others through iCloud. Each
/// premium voice's Voice Details shows its network: the switch, learning, how often it picks the right piece, a
/// comparison, and deleting what it learned.
///
/// Fasih 2.23 learns longer (four passes over the voice's joins) and writes version 2 files: a network learned before
/// is out of date, which the engine does not use and Voice Details says, until the voice learns it again (here, or on
/// another device, whose network then comes through iCloud). Learning goes on when the app is put aside (iOS 26: the
/// system's continued processing; before, it pauses until the app is opened again), and one that was interrupted when
/// the app was ended starts again at the next launch.
@MainActor @Observable
final class VoiceNetworks {
    typealias State = JoinNetwork.Status

    /// A network's file on this device: when it was learned, its size, and how often it picks the right piece with
    /// and without it (from its header; nil when it is out of date).
    struct Learned: Equatable {
        var date: Date
        var size: Int64
        var accuracy: JoinNetwork.Accuracy?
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
    /// Why a voice's network file is out of date, by id.
    private(set) var outdated: [String: JoinNetwork.Outdated] = [:]
    private(set) var comparison: Comparison?
    @ObservationIgnored private var tokens: [String: CancelToken] = [:]
    /// What keeps each voice's learning going while the app is put aside.
    @ObservationIgnored private var activities: [String: ConversionActivity] = [:]
    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private var compareTask: Task<Void, Never>?
    /// The last comparison made (the voice, its network's date and the speech settings), heard again at once.
    @ObservationIgnored private var rendered: (key: String, with: [Int16], without: [Int16])?

    private nonisolated static let changedKey = "voiceNetworkSwitchChanged"
    /// Voices learning now (by id), kept until learning ends: one still there at launch was interrupted by the app
    /// being ended, and learns again.
    private nonisolated static let learningKey = "voiceNetworkLearning"

    func attach(_ model: AppModel) {
        self.model = model
        Task {
            await reload()
            resumeInterrupted()
        }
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
    func outdatedReason(_ pack: VoicePack) -> JoinNetwork.Outdated? { outdated[pack.id] }
    func isLearning(_ pack: VoicePack) -> Bool { if case .learning = state(pack) { true } else { false } }

    /// A premium voice's network in brief, for its row ("Network On", "Learning… 40%").
    func badge(_ pack: VoicePack) -> VoiceDetails.NetworkBadge? {
        VoiceDetails.networkBadge(state(pack), enabled: isEnabled(pack))
    }

    /// Reads each premium voice's switch and network from its folder (voices installed or removed, a network synced).
    func refresh() {
        Task { await reload() }
    }

    private func reload() async {
        let ids = voices.map(\.id)
        // after TipKit is configured (at launch, once the app's model exists)
        VoiceNetworkTip.premiumVoiceInstalled = !ids.isEmpty
        let found = await Task.detached(priority: .utility) { () -> [(id: String, on: Bool, condition: JoinNetwork.Condition, file: Learned?)] in
            ids.map { id in
                let d = Self.data(id)
                let condition = JoinNetwork.condition(in: d)
                var file = JoinNetwork.fileInfo(in: d).map { Learned(date: $0.learned, size: $0.size) }
                if case .learned(let a) = condition { file?.accuracy = a }
                return (id, JoinNetwork.isEnabled(in: d), condition, file)
            }
        }.value
        for f in found {
            enabled[f.id] = f.on
            files[f.id] = f.file
            if case .outdated(let why) = f.condition { outdated[f.id] = why } else { outdated[f.id] = nil }
            if case .learning = states[f.id] { continue }
            switch f.condition {
            case .learned: states[f.id] = .learned
            case .outdated:
                // a failure to learn it again stays said
                if case .failed = states[f.id] {} else { states[f.id] = .outdated }
            case .none:
                if [.learned, .outdated, nil].contains(states[f.id]) { states[f.id] = .notLearned }
            }
        }
        // a network already on (switched on before Voice Details, or on another device): the tip has nothing to tell
        if found.contains(where: { $0.on }) { VoiceNetworkTip().invalidate(reason: .actionPerformed) }
    }

    /// Learning that the app's end interrupted (it was put aside, then ended by the system, or quit) starts again, for a
    /// voice whose switch is still on and which has no network it can use yet.
    private func resumeInterrupted() {
        let ids = Set(UserDefaults.standard.stringArray(forKey: Self.learningKey) ?? [])
        Self.setLearning([])
        for pack in voices where ids.contains(pack.id) && tokens[pack.id] == nil && isEnabled(pack) {
            switch state(pack) {
            case .notLearned, .outdated:
                Diagnostics.log(.voices, "voice network of \(Diagnostics.voice(pack: pack)): learning again (interrupted)")
                learn(pack)
            default: break
            }
        }
    }

    private nonisolated static func setLearning(_ ids: Set<String>) {
        UserDefaults.standard.set(ids.sorted(), forKey: learningKey)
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
            case .notLearned, .failed, .notBetter, .outdated: learn(pack)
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
        let before = state(pack)
        states[pack.id] = .learning(0)
        let id = pack.id, name = pack.displayName, data = Self.data(pack.id), voice = Diagnostics.voice(pack: pack)
        Self.setLearning(Set(UserDefaults.standard.stringArray(forKey: Self.learningKey) ?? []).union([id]))
        AccessibilityNotification.Announcement(String(localized: "Learning “\(name)”…")).post()
        Diagnostics.log(.voices, "voice network of \(voice): learning\(before == .outdated ? " again (out of date)" : "")")
        // it goes on if the app is put aside (iOS 26: the system's continued processing, which shows its progress and
        // can cancel it; before, it pauses when the time the system grants runs out, until the app is opened again)
        let activity = ConversionActivity(.learning)
        activity.onExpire = { token.cancel() }
        activity.begin(title: name, status: String(localized: "Voice Network"))
        activities[id] = activity
        let started = Date()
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
                                self.activities[id]?.update(fraction: fraction, status: Format.percent(fraction))
                            }
                        }
                        return true
                    }
                }
            }.value
            tokens[id] = nil
            activities[id] = nil
            Self.setLearning(Set(UserDefaults.standard.stringArray(forKey: Self.learningKey) ?? []).subtracting([id]))
            let seconds = Int(Date().timeIntervalSince(started))
            // what the voice had before: a network it uses, or one out of date (learned by an earlier Fasih)
            let condition = await Task.detached(priority: .userInitiated) { JoinNetwork.condition(in: data) }.value
            switch result {
            case .success(.learned(let accuracy, let plain)):
                activity.end(success: true)
                states[id] = .learned
                outdated[id] = nil
                files[id] = JoinNetwork.fileInfo(in: data).map {
                    Learned(date: $0.learned, size: $0.size, accuracy: JoinNetwork.Accuracy(network: accuracy, plain: plain))
                }
                rendered = nil
                AccessibilityNotification.Announcement(String(localized: "“\(name)” is ready with its network.")).post()
                Diagnostics.log(.voices, String(format: "voice network of %@: learned in %d s, %.1f%% (%.1f%% without)",
                                                voice, seconds, 100 * accuracy, 100 * plain))
                model?.voiceSync.localChanged()
            case .success(.notBetter):
                // nothing better than the plain join cost: the switch goes back off, as nothing would change; a network
                // out of date goes too (the engine can't use it)
                activity.end(success: true)
                states[id] = .notBetter
                if case .outdated = condition {
                    try? FileManager.default.removeItem(at: data.appendingPathComponent(JoinNetwork.fileName))
                    files[id] = nil
                    outdated[id] = nil
                }
                switchOff(id, data)
                AccessibilityNotification.Announcement(String(localized: "“\(name)” doesn’t improve with a network.")).post()
                Diagnostics.log(.voices, "voice network of \(voice): not better than the plain joins, after \(seconds) s")
            case .success(.cancelled):
                // a network learned before stays as it was, and so does one out of date (with the switch as the person
                // left it, so it learns when asked again); with none, the switch goes back off (it said the voice uses a
                // network it doesn't have)
                activity.end(success: false)
                switch condition {
                case .learned: states[id] = .learned
                case .outdated: states[id] = .outdated
                case .none:
                    states[id] = .notLearned
                    switchOff(id, data)
                }
                Diagnostics.log(.voices, "voice network of \(voice): learning cancelled after \(seconds) s")
            case .failure(let e):
                activity.end(success: false)
                states[id] = .failed(e.localizedDescription)
                if case .none = condition { switchOff(id, data) }
                AccessibilityNotification.Announcement(String(localized: "Couldn’t learn the network for “\(name)”.")).post()
                Diagnostics.error(.voices, "voice network of \(voice): \(Diagnostics.describe(e))")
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
        outdated[pack.id] = nil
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
        outdated[pack.id] = nil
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
        // whole seconds, as iCloud's copy keeps it (`VoiceSync.wholeSeconds`)
        raw[key] = VoiceSync.wholeSeconds(date).timeIntervalSince1970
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
