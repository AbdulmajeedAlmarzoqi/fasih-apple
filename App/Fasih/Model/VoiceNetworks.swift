import FasihEngine
import FasihKit
import Foundation
import Observation
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Voice Networks (Fasih 2.2): a premium voice can learn, once, a small network from its own recordings that ranks the
/// pieces the engine may join by how the speaker really goes from one sound to the next. The app learns it (never the
/// speech extension, which only loads it), in a minute or so on a Mac and a few on an iPhone; the voice's switch
/// decides whether the engine uses it, and a network learned on one device reaches the others through iCloud.
@MainActor @Observable
final class VoiceNetworks {
    enum State: Equatable {
        case notLearned
        case learning(Double)
        case learned
        /// It learned nothing better than the plain join cost: nothing was written.
        case notBetter
        case failed(String)
    }

    private(set) var states: [String: State] = [:]
    private(set) var enabled: [String: Bool] = [:]
    @ObservationIgnored private var tokens: [String: CancelToken] = [:]
    @ObservationIgnored private weak var model: AppModel?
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

    /// Reads each premium voice's switch and network from its folder (voices installed or removed, a network synced).
    func refresh() {
        let ids = voices.map(\.id)
        Task {
            let found = await Task.detached(priority: .utility) { () -> [(String, Bool, Bool)] in
                ids.map { id in
                    let d = Self.data(id)
                    return (id, JoinNetwork.isEnabled(in: d), JoinNetwork.isValid(in: d))
                }
            }.value
            for (id, on, valid) in found {
                enabled[id] = on
                if case .learning = states[id] { continue }
                if valid { states[id] = .learned } else if states[id] == .learned || states[id] == nil { states[id] = .notLearned }
            }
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
                AccessibilityNotification.Announcement(String(localized: "“\(name)” is ready with its network.")).post()
                model?.voiceSync.localChanged()
            case .success(.notBetter):
                // nothing better than the plain join cost: the switch goes back off, as nothing would change
                states[id] = .notBetter
                try? JoinNetwork.setEnabled(false, in: data)
                enabled[id] = false
                Self.markChanged(VoiceSync.key(pack: id))
                AccessibilityNotification.Announcement(String(localized: "“\(name)” doesn’t improve with a network.")).post()
            case .success(.cancelled):
                states[id] = .notLearned
            case .failure(let e):
                states[id] = .failed(e.localizedDescription)
                AccessibilityNotification.Announcement(String(localized: "Couldn’t learn the network for “\(name)”.")).post()
            }
        }
    }

    func cancel(_ pack: VoicePack) { tokens[pack.id]?.cancel() }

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
