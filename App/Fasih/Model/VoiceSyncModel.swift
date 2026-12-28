import FasihKit
import Foundation
import Observation
import SwiftUI

/// iCloud voice sync on this device (`VoiceSync`): off until the user turns it on in Settings.
///
/// While Fasih is open it watches the app's iCloud container and brings it and this device together: voices of
/// this device go to iCloud (a voice from a file or trained with its voice pack, the others by name), voices of
/// the user's other devices are installed here (from iCloud, or from where they are published), and a voice
/// deleted from all devices is deleted here. Fasih's speech extension never touches iCloud: it speaks with the
/// voices installed here, as before.
@MainActor @Observable
final class VoiceSyncModel {
    nonisolated static let containerID = "iCloud.com.abdulmajeedalmarzoqi.fasih"
    private static let enabledKey = "iCloudVoiceSync"
    private static let excludedKey = "iCloudVoiceSyncExcluded"
    private static let excludedNetworksKey = "iCloudVoiceSyncExcludedNetworks"
    private static let legacyRemovedKey = "iCloudVoiceSyncLegacyNetworksRemoved.v\(JoinNetwork.version)"

    enum State: Equatable {
        case off
        /// No iCloud account on this device (or iCloud Drive is off for Fasih).
        case noAccount
        case syncing
        case upToDate(Date)
        case failed(String)
    }

    private(set) var state: State = .off
    private(set) var enabled = UserDefaults.standard.bool(forKey: enabledKey)
    /// What the voices take in iCloud, in bytes.
    private(set) var usage: Int64 = 0
    /// The voices in iCloud, by key (`VoiceSync.key`).
    private(set) var synced: Set<String> = []
    /// The premium voices whose network is in iCloud, by key.
    private(set) var syncedNetworks: Set<String> = []

    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private var folder: VoiceSync.Folder?
    @ObservationIgnored private var query: NSMetadataQuery?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var accountObserver: NSObjectProtocol?
    @ObservationIgnored private var debounce: Task<Void, Never>?
    // A disabled or changed iCloud account invalidates all in-flight reads, including
    // a container lookup that started before the new query existed.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var running = false
    @ObservationIgnored private var again = false
    /// Voices being installed from iCloud now.
    @ObservationIgnored private var installing: Set<String> = []

    /// Voices deleted from this device only: not installed here again (until the user installs them here).
    private var excluded: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: Self.excludedKey) ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: Self.excludedKey) }
    }

    /// Networks removed from this device only: not downloaded again, nor switched by the other devices, until the voice
    /// learns its network here again.
    private var excludedNetworks: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: Self.excludedNetworksKey) ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: Self.excludedNetworksKey) }
    }

    /// Version 1 networks this device has deleted from iCloud (Fasih 2.23's are version 2): not deleted again, so a
    /// device with an earlier Fasih that uploads its copy again doesn't make the two write over each other.
    private var legacyNetworksRemoved: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: Self.legacyRemovedKey) ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: Self.legacyRemovedKey) }
    }

    func attach(_ model: AppModel) {
        self.model = model
        if enabled { start() }
    }

    func setEnabled(_ on: Bool) {
        guard on != enabled else { return }
        enabled = on
        UserDefaults.standard.set(on, forKey: Self.enabledKey)
        if on { start() } else { stop() }
    }

    /// Voices were installed or deleted here.
    func localChanged() { schedule() }

    /// The app came to the front: anything new from the other devices.
    func refresh() { schedule(after: 0.2) }

    /// The key of a voice the app lists.
    static func key(_ voice: RemovableVoice) -> String {
        switch voice {
        case .pack(let p): VoiceSync.key(pack: p.id)
        case .catalog(let c): VoiceSync.key(catalog: c.key)
        // never kept in iCloud: no key it can hold (`VoiceSync.isSafe`), so nothing of it is ever written there
        case .phonon(let v): v.id
        }
    }

    /// Whether deleting a voice should ask "this device or all devices".
    func isSynced(_ voice: RemovableVoice) -> Bool { enabled && synced.contains(Self.key(voice)) }

    /// A voice deleted from this device only: it stays in iCloud and on the other devices.
    func deletedHere(_ voices: [RemovableVoice]) {
        var ex = excluded
        for v in voices { ex.insert(Self.key(v)) }
        excluded = ex
    }

    /// A voice deleted from all devices: its removal goes to iCloud, and its entry and pack are deleted there.
    func deletedEverywhere(_ voices: [RemovableVoice]) {
        // only keys iCloud can hold: a voice with any other key was never synced
        let keys = voices.map(Self.key).filter(VoiceSync.isSafe)
        synced.subtract(keys)
        guard let folder else { return }
        Task.detached(priority: .userInitiated) {
            for k in keys { try? folder.remove(k) }
        }
    }

    // MARK: - voice networks

    /// Whether deleting a premium voice's network should ask "this device or all devices".
    func isNetworkSynced(_ pack: VoicePack) -> Bool { enabled && syncedNetworks.contains(VoiceSync.key(pack: pack.id)) }

    /// A network deleted from this device only: the other devices keep theirs, and it is not downloaded here again.
    func networkDeletedHere(_ pack: VoicePack) {
        var ex = excludedNetworks
        ex.insert(VoiceSync.key(pack: pack.id))
        excludedNetworks = ex
    }

    /// A network deleted from all devices: its removal goes to iCloud (each device deletes its copy), with its file and
    /// switch there.
    func networkDeletedEverywhere(_ pack: VoicePack) {
        let key = VoiceSync.key(pack: pack.id)
        guard VoiceSync.isSafe(key) else { return }
        syncedNetworks.remove(key)
        var ex = excludedNetworks
        ex.remove(key)
        excludedNetworks = ex
        guard let folder else { return }
        Task.detached(priority: .userInitiated) { try? folder.removeNetwork(key) }
    }

    // MARK: - starting and stopping

    private func start() {
        stopWatching()
        watchAccount()
        let session = generation
        guard FileManager.default.ubiquityIdentityToken != nil else { state = .noAccount; return }
        state = .syncing
        Task {
            // this can take a while the first time, and must not run on the main thread
            let root = await Task.detached { FileManager.default.url(forUbiquityContainerIdentifier: Self.containerID) }.value
            guard enabled, session == generation else { return }
            guard let root else { state = .noAccount; return }
            let folder = VoiceSync.Folder(root: root)
            do {
                try await Task.detached { try folder.prepare() }.value
            } catch {
                guard generation == session else { return }
                state = .failed(error.localizedDescription)
                return
            }
            guard generation == session else { return }
            self.folder = folder
            startQuery()
        }
    }

    private func stop() {
        stopWatching()
        if let o = accountObserver { NotificationCenter.default.removeObserver(o) }
        accountObserver = nil
        state = .off
    }

    private func stopWatching() {
        generation += 1
        usage = 0
        synced = []
        syncedNetworks = []
        debounce?.cancel()
        query?.stop()
        query = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        folder = nil
    }

    /// Signing in or out of iCloud, or turning iCloud Drive off for Fasih.
    private func watchAccount() {
        guard accountObserver == nil else { return }
        accountObserver = NotificationCenter.default.addObserver(forName: .NSUbiquityIdentityDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.enabled else { return }
                self.start()
            }
        }
    }

    /// Every file of the container, and its changes, as iCloud tells them.
    private func startQuery() {
        let q = NSMetadataQuery()
        q.searchScopes = [NSMetadataQueryUbiquitousDataScope]
        q.predicate = NSPredicate(format: "%K LIKE '*'", NSMetadataItemFSNameKey)
        for name in [Notification.Name.NSMetadataQueryDidFinishGathering, .NSMetadataQueryDidUpdate] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: q, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.schedule() }
            })
        }
        query = q
        q.start()
    }

    private func schedule(after delay: Double = 1) {
        guard enabled, folder != nil else { return }
        debounce?.cancel()
        debounce = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await self?.reconcile()
        }
    }

    // MARK: - bringing iCloud and this device together

    private struct Listed: Sendable {
        var url: URL
        var size: Int64
        var current: Bool
        var key: String { url.deletingPathExtension().lastPathComponent }
        var folder: String { url.deletingLastPathComponent().lastPathComponent }
    }

    private func reconcile() async {
        guard enabled, let folder, let query, query.isStarted, !query.isGathering, model != nil else { return }
        let session = generation
        if running { again = true; return }
        running = true
        defer {
            running = false
            if again { again = false; schedule() }
        }
        state = .syncing

        query.disableUpdates()
        var listed: [Listed] = []
        for i in 0..<query.resultCount {
            guard let item = query.result(at: i) as? NSMetadataItem,
                  let url = item.value(forAttribute: NSMetadataItemURLKey) as? URL else { continue }
            let size = (item.value(forAttribute: NSMetadataItemFSSizeKey) as? NSNumber)?.int64Value ?? 0
            let status = item.value(forAttribute: NSMetadataUbiquitousItemDownloadingStatusKey) as? String
            listed.append(Listed(url: url, size: size, current: status == NSMetadataUbiquitousItemDownloadingStatusCurrent))
        }
        query.enableUpdates()
        usage = listed.reduce(0) { $0 + $1.size }

        let jsons = listed.filter { $0.url.pathExtension == "json" && ["Voices", "Removed"].contains($0.folder) }
        // entries and removals not on this device yet: asked for, and their voices left alone until they are here
        let pending = Set(jsons.filter { !$0.current }.map(\.key))
        let read = await Task.detached(priority: .utility) { () -> (entries: [VoiceSync.Entry], removals: [VoiceSync.Removal], local: [VoiceSync.Entry]) in
            var entries: [VoiceSync.Entry] = [], removals: [VoiceSync.Removal] = []
            for j in jsons {
                guard j.current else { try? FileManager.default.startDownloadingUbiquitousItem(at: j.url); continue }
                if j.folder == "Voices" { if let e = try? folder.readEntry(j.url) { entries.append(e) } }
                else if let r = try? folder.readRemoval(j.url) { removals.append(r) }
            }
            return (entries, removals, Self.localEntries())
        }.value

        guard session == generation else { return }
        // A pending deletion or upload may be newer than the metadata already here.
        // Leave the entire key alone, including removal markers, until both are current.
        let plan = VoiceSync.plan(local: read.local.filter { !pending.contains($0.key) },
                                  remote: read.entries.filter { !pending.contains($0.key) },
                                  removals: read.removals, excluded: excluded)
        let packs = Dictionary(listed.filter { $0.folder == "Voices" && $0.url.pathExtension == "zip" }
            .map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        await apply(plan, packs: packs)
        guard session == generation else { return }
        await reconcileNetworks(listed, folder: folder)
        guard session == generation else { return }

        // what iCloud holds now
        let removedAt = Dictionary(read.removals.map { ($0.key, $0.removed) }, uniquingKeysWith: { max($0, $1) })
        var keys = Set(read.entries.filter { e in removedAt[e.key].map { e.added > $0 } ?? true }.map(\.key))
        if case .failed = state {} else { keys.formUnion(plan.upload.map(\.key)) }
        keys.subtract(plan.remove)
        synced = keys
        if case .failed = state {} else { state = .upToDate(Date()) }
    }

    private func apply(_ plan: VoiceSync.Plan, packs: [String: Listed]) async {
        guard let model, let folder else { return }
        let session = generation
        if !plan.include.isEmpty { excluded.subtract(plan.include) }

        // deleted on another device, from all devices
        let removed = plan.remove
        if !removed.isEmpty {
            let store = model.voiceStore
            var s = model.settings
            var names: [String] = []
            for key in removed {
                if let p = store.installed.values.first(where: { VoiceSync.key(pack: $0.id) == key }) {
                    store.remove(p, settings: &s, announcing: false)
                    names.append(p.displayName)
                } else if let c = store.catalogVoices.first(where: { VoiceSync.key(catalog: $0.key) == key }) {
                    store.remove(c, settings: &s, announcing: false)
                    names.append(c.voiceName)
                }
            }
            model.settings = s
            if !names.isEmpty {
                AccessibilityNotification.Announcement(String(localized: "Deleted from all devices: \(Format.spoken(names))")).post()
            }
        }

        // this device's voices to iCloud (not one whose entry in iCloud is still on its way here)
        let uploads = plan.upload
        let clear = plan.clearRemovals
        if !uploads.isEmpty || !clear.isEmpty {
            do {
                try await Task.detached(priority: .utility) {
                    for e in uploads {
                        if e.kind == .file, let p = e.pack {
                            let source = FasihPaths.shared.packs.appendingPathComponent(p.id)
                            try folder.upload(e) { try VoicePackFile.save(packFolder: source, pack: p, to: $0) }
                        } else {
                            try folder.upload(e)
                        }
                    }
                    // A failed replacement must not clear the previous deletion first.
                    for k in clear { try folder.clearRemoval(k) }
                }.value
            } catch {
                guard session == generation else { return }
                state = .failed(error.localizedDescription)
            }
        }

        // the other devices' voices to this one
        for e in plan.install + plan.replace where !installing.contains(e.key) {
            guard session == generation else { return }
            await install(e, pack: packs[e.key])
        }
    }

    private func install(_ e: VoiceSync.Entry, pack listed: Listed?) async {
        guard let model, let folder else { return }
        let store = model.voiceStore
        let session = generation
        switch e.kind {
        case .store:
            if !store.catalogLoaded { await store.loadFasihCatalog() }
            guard session == generation, let id = e.pack?.id, let p = store.packs.first(where: { $0.id == id }), !store.isBusy(p.id) else { return }
            store.install(p, quality: model.settings.engineQuality)
        case .catalog:
            if store.languages.isEmpty { await store.loadRHVoiceCatalog() }
            guard session == generation, let c = e.catalog, let lang = store.languages.first(where: { $0.id == c.languageID }),
                  let v = lang.voices.first(where: { $0.id == c.voiceID }), !store.isBusy(store.catalogKey(lang, v)) else { return }
            store.install(v, of: lang)
        case .file:
            guard let listed else { return }
            // the pack is downloaded first; iCloud tells when it is here, and this runs again
            guard listed.current else {
                try? FileManager.default.startDownloadingUbiquitousItem(at: listed.url)
                return
            }
            installing.insert(e.key)
            defer { installing.remove(e.key) }
            let key = e.key
            do {
                let c = try await Task.detached(priority: .utility) { () throws -> VoicePackFile.Candidate in
                    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-icloud-\(UUID().uuidString)")
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    let copy = dir.appendingPathComponent(key + ".zip")
                    do {
                        try folder.copyPack(key, to: copy)
                        return try VoicePackFile.inspect(copy)
                    } catch {
                        try? FileManager.default.removeItem(at: dir)
                        throw error
                    }
                }.value
                defer { try? FileManager.default.removeItem(at: c.file.deletingLastPathComponent()) }
                // another voice of the same name here: left as it is
                guard session == generation, !store.isBusy(c.pack.id), !store.nameConflict(for: c.pack) else { return }
                // Metadata and its pack can reach this device in either order.
                guard VoiceSync.key(pack: c.pack.id) == key, c.pack.version == e.version else { return }
                try await store.install(file: c, quality: model.settings.engineQuality)
            } catch {
                guard session == generation else { return }
                state = .failed(error.localizedDescription)
            }
        }
    }

    /// Voice Networks: a network learned on one device goes to iCloud, the voice on another device takes it (once it is
    /// checked against that copy of the voice), and each voice's switch follows the latest change, wherever it was made.
    /// A network deleted from all devices is deleted here (unless it was learned here again since); one removed from this
    /// device only is left out here until the voice learns it again. Only networks of the engine's version are synced
    /// (each version has a name of its own in iCloud): one learned by an earlier Fasih is never downloaded, and its
    /// copy in iCloud is deleted once this version's is there.
    private func reconcileNetworks(_ listed: [Listed], folder: VoiceSync.Folder) async {
        guard let model else { return }
        let session = generation
        let premium = model.voiceStore.installed.values.filter(\.isPremium).map(\.id)
        // each network file with its key and version (from its name)
        let files = listed.filter { $0.folder == "Networks" }
            .compactMap { l in VoiceSync.networkFile(l.url.lastPathComponent).map { (listed: l, key: $0.key, version: $0.version) } }
        let switches = listed.filter { $0.folder == "Networks" && $0.url.pathExtension == "json" }
        let removalFiles = listed.filter { $0.folder == "RemovedNetworks" && $0.url.pathExtension == "json" }
        let fileByKey = Dictionary(files.filter { $0.version == JoinNetwork.version }.map { ($0.key, $0.listed) },
                                   uniquingKeysWith: { a, _ in a })
        let legacy = Set(files.filter { $0.version < JoinNetwork.version }.map(\.key))
        // removals not on this device yet: their voices are left alone until they are here
        let pending = Set(removalFiles.filter { !$0.current }.map(\.key))
        // switches changed in iCloud and not downloaded yet: waited for, not written over
        let pendingSwitches = Set(switches.filter { !$0.current }.map(\.key))
        // in iCloud in any version: deleting it here asks "this device or all devices"
        syncedNetworks = Set(fileByKey.keys).union(legacy)
        guard !premium.isEmpty else { return }
        let changed = VoiceNetworks.changedDates()
        let excluded = excludedNetworks
        let read = await Task.detached(priority: .utility) {
            () -> (local: [VoiceSync.LocalNetwork], remote: [String: VoiceSync.NetworkInfo], removals: [VoiceSync.NetworkRemoval]) in
            var remote: [String: VoiceSync.NetworkInfo] = [:]
            for s in switches {
                guard s.current else { try? FileManager.default.startDownloadingUbiquitousItem(at: s.url); continue }
                if let info = try? folder.readSwitch(s.url) { remote[s.key] = info }
            }
            var removals: [VoiceSync.NetworkRemoval] = []
            for r in removalFiles {
                guard r.current else { try? FileManager.default.startDownloadingUbiquitousItem(at: r.url); continue }
                if let removal = try? folder.readNetworkRemoval(r.url) { removals.append(removal) }
            }
            let local = premium.map { id -> VoiceSync.LocalNetwork in
                let d = VoiceNetworks.data(id), key = VoiceSync.key(pack: id)
                return VoiceSync.LocalNetwork(key: key, hasNetwork: JoinNetwork.isValid(in: d), enabled: JoinNetwork.isEnabled(in: d),
                                              changed: changed[key], learned: JoinNetwork.fileInfo(in: d)?.learned)
            }.filter { !pending.contains($0.key) }
            return (local, remote, removals)
        }.value
        guard session == generation else { return }
        let plan = VoiceSync.networkPlan(local: read.local, remoteFiles: Set(fileByKey.keys), remoteSwitches: read.remote,
                                         removals: read.removals, excluded: excluded, pendingSwitches: pendingSwitches,
                                         remoteLegacy: legacy, legacyRemoved: legacyNetworksRemoved)
        syncedNetworks.subtract(read.removals.map(\.key).filter { !plan.clearRemovals.contains($0) })
        guard !plan.isEmpty else { return }
        if !plan.include.isEmpty { excludedNetworks = excludedNetworks.subtracting(plan.include) }
        // deleted from all devices on another device
        for key in plan.remove { model.voiceNetworks.removedElsewhere(key: key) }
        for (key, on) in plan.applySwitch {
            if let info = read.remote[key] { model.voiceNetworks.applySwitch(on, key: key, changed: info.changed) }
        }
        let localByKey = Dictionary(read.local.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        do {
            try await Task.detached(priority: .utility) {
                func id(_ key: String) -> String { String(key.dropFirst("pack-".count)) }
                // learned again after a removal: the removal goes first, so no device deletes the new copy
                for key in plan.clearRemovals { try folder.clearNetworkRemoval(key) }
                for key in plan.uploadNetwork {
                    try folder.uploadNetwork(key, from: VoiceNetworks.data(id(key)).appendingPathComponent(JoinNetwork.fileName))
                }
                for key in plan.uploadSwitch {
                    guard let l = localByKey[key] else { continue }
                    try folder.writeSwitch(key, VoiceSync.NetworkInfo(enabled: l.enabled, changed: l.changed ?? Date()))
                }
                for key in plan.download {
                    guard let f = fileByKey[key] else { continue }
                    guard f.current else { try? FileManager.default.startDownloadingUbiquitousItem(at: f.url); continue }
                    let data = VoiceNetworks.data(id(key))
                    let incoming = data.appendingPathComponent(JoinNetwork.fileName + ".icloud")
                    try? FileManager.default.removeItem(at: incoming)
                    try folder.copyNetwork(key, to: incoming)
                    // it takes the place of this device's file (none, or one out of date) only if it fits this copy of
                    // the voice (one learned for another version of the voice does not, and is deleted)
                    JoinNetwork.install(incoming, in: data)
                }
                // this version's network is in iCloud now: the earlier copies go (after the upload above)
                for key in plan.removeLegacy { try folder.removeLegacyNetwork(key) }
            }.value
            guard session == generation else { return }
            syncedNetworks.formUnion(plan.uploadNetwork)
            // deleted once: not again, whatever a device with an earlier Fasih uploads later
            if !plan.removeLegacy.isEmpty {
                legacyNetworksRemoved = legacyNetworksRemoved.union(plan.removeLegacy)
                Diagnostics.log(.sync, "earlier networks deleted from iCloud: \(plan.removeLegacy.count)")
            }
        } catch {
            guard session == generation else { return }
            state = .failed(error.localizedDescription)
        }
        model.voiceNetworks.refresh()
    }

    /// The voices installed here (not the bundled ones), and when.
    nonisolated static func localEntries() -> [VoiceSync.Entry] {
        let library = VoiceLibrary.shared, paths = FasihPaths.shared
        func date(_ url: URL) -> Date {
            (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        }
        let packs = library.installedPacks.map {
            VoiceSync.Entry.pack($0, installed: date(paths.packs.appendingPathComponent($0.id).appendingPathComponent("pack.json")))
        }
        let catalog = library.installedCatalogVoices.map {
            VoiceSync.Entry.catalog($0, installed: date(paths.catalogVoices.appendingPathComponent($0.key).appendingPathComponent("info.json")))
        }
        return packs + catalog
    }
}
