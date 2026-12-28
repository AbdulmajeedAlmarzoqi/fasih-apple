import Foundation

/// Voices kept in the user's own iCloud, so every device of theirs has them (an opt-in setting of the app).
///
/// The app's iCloud container holds:
/// - `Voices/KEY.json` for each voice: a voice from the Voice Store or RHVoice's catalogue by its name only (each
///   device downloads it from where it is published), a voice from a file or trained on a Mac with its voice
///   pack beside it, `Voices/KEY.zip` (its unit table, `units.map`, is made again on each device);
/// - `Removed/KEY.json` for a voice deleted from all devices: each device deletes its copy, unless it was
///   installed there again later;
/// - `Networks/KEY.v3.fasihnet` and `Networks/KEY.json`, a premium voice's join network (the version of its file in
///   its name: `Networks/KEY.fasihnet` is a version 1 network, from Fasih 2.2 before 2.23) and its switch, and
///   `RemovedNetworks/KEY.json` for a network deleted from all devices (`networkPlan`).
///
/// A voice deleted from one device only is remembered on that device (`excluded`), and not installed there again;
/// so is a network removed from one device only.
/// Nothing is deleted because iCloud has not listed a file yet: only a removal deletes a voice.
public enum VoiceSync {
    public enum Kind: String, Codable, Sendable {
        /// From Fasih's Voice Store: downloaded again from there.
        case store
        /// From a file, or trained: its voice pack is in iCloud.
        case file
        /// From RHVoice's catalogue: downloaded again from there.
        case catalog
    }

    /// A voice in iCloud.
    public struct Entry: Codable, Equatable, Sendable {
        public var key: String
        public var kind: Kind
        public var name: String
        public var version: String
        /// When the device that wrote the entry installed the voice.
        public var added: Date
        /// A Voice Store or file voice: its entry, as the device has it.
        public var pack: VoicePack?
        /// An RHVoice voice.
        public var catalog: CatalogVoiceInfo?
        /// A file voice: the size of its pack in iCloud.
        public var size: Int?

        public init(key: String, kind: Kind, name: String, version: String, added: Date, pack: VoicePack? = nil,
                    catalog: CatalogVoiceInfo? = nil, size: Int? = nil) {
            self.key = key; self.kind = kind; self.name = name; self.version = version; self.added = added
            self.pack = pack; self.catalog = catalog; self.size = size
        }

        /// A voice pack installed on this device: a Voice Store voice has an address to download it from, a
        /// voice from a file has none.
        public static func pack(_ p: VoicePack, installed: Date) -> Entry {
            Entry(key: VoiceSync.key(pack: p.id), kind: p.dataUrl.isEmpty ? .file : .store, name: p.name, version: p.version,
                  added: installed, pack: p)
        }

        public static func catalog(_ c: CatalogVoiceInfo, installed: Date) -> Entry {
            Entry(key: VoiceSync.key(catalog: c.key), kind: .catalog, name: c.voiceName, version: c.version, added: installed, catalog: c)
        }
    }

    /// A voice deleted from all devices, and when.
    public struct Removal: Codable, Equatable, Sendable {
        public var key: String
        public var removed: Date
        public init(key: String, removed: Date) { self.key = key; self.removed = removed }
    }

    /// The key of a voice pack ("pack-aseel-premium") and of an RHVoice voice ("rhvoice-…"), as the app names them.
    public static func key(pack id: String) -> String { "pack-" + id }
    public static func key(catalog key: String) -> String { "rhvoice-" + key }

    /// A key that can name a file: letters, digits, "-", "_" and ".", not starting with ".".
    public static func isSafe(_ key: String) -> Bool {
        !key.isEmpty && !key.hasPrefix(".") && key.count <= 200
            && key.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("A"..."Z").contains($0) || ("0"..."9").contains($0) || "-_.".unicodeScalars.contains($0) }
    }

    /// What to do to bring this device and iCloud together.
    public struct Plan: Equatable, Sendable {
        /// Voices of this device iCloud does not have (or has an older copy of): their entries, and a file
        /// voice's pack.
        public var upload: [Entry] = []
        /// Voices in iCloud this device does not have.
        public var install: [Entry] = []
        /// File voices of which iCloud has a newer copy.
        public var replace: [Entry] = []
        /// Voices deleted from all devices.
        public var remove: [String] = []
        /// Voices installed again after they were deleted from all devices: their removal is cleared.
        public var clearRemovals: [String] = []
        /// Voices deleted from this device earlier and installed here again by hand.
        public var include: [String] = []

        public init() {}
        public var isEmpty: Bool { self == Plan() }
    }

    /// The plan, from the voices on this device (their entries, `added` being when they were installed), the
    /// entries and removals in iCloud, and the voices deleted from this device only.
    public static func plan(local: [Entry], remote: [Entry], removals: [Removal], excluded: Set<String>) -> Plan {
        var plan = Plan()
        var removedAt: [String: Date] = [:]
        for r in removals { removedAt[r.key] = max(removedAt[r.key] ?? r.removed, r.removed) }
        var live: [String: Entry] = [:]
        for e in remote where isSafe(e.key) {
            if let r = removedAt[e.key], e.added <= r { continue }
            if let have = live[e.key], have.added >= e.added { continue }
            live[e.key] = e
        }
        var here = Set<String>()
        for l in local.sorted(by: { $0.key < $1.key }) where isSafe(l.key) {
            if let r = removedAt[l.key] {
                if l.added <= r { plan.remove.append(l.key); continue }
                plan.clearRemovals.append(l.key)
            }
            here.insert(l.key)
            if excluded.contains(l.key) { plan.include.append(l.key) }
            guard let e = live[l.key] else { plan.upload.append(l); continue }
            if l.kind == .file && e.kind == .file && l.version != e.version {
                if e.added > l.added { plan.replace.append(e) } else { plan.upload.append(l) }
            }
        }
        for e in live.values.sorted(by: { $0.key < $1.key }) where !here.contains(e.key) && !excluded.contains(e.key)
            && !plan.remove.contains(e.key) {
            plan.install.append(e)
        }
        return plan
    }

    // MARK: - join networks

    /// A premium voice's join network in iCloud (Fasih 2.2's Voice Networks): `Networks/KEY.v3.fasihnet`, learned once
    /// on one device and valid on every copy of the same voice, and `Networks/KEY.json`, whether the voice uses it and
    /// when that was last chosen.
    ///
    /// Each version of the network files has a name of its own (`networkFileName`), so devices with different versions
    /// of Fasih never write over each other's networks: a version 1 network (`KEY.fasihnet`, which Fasih 2.2 before
    /// 2.23 learned and syncs) is never downloaded here, and never keeps this version's from going up. Once this
    /// version's is in iCloud, older copies are deleted from iCloud, once (`NetworkPlan.removeLegacy`): a device
    /// with an earlier Fasih may upload its copy again, and it is then left alone. The switch is the same for every
    /// version.
    public struct NetworkInfo: Codable, Equatable, Sendable {
        public var enabled: Bool
        public var changed: Date
        public init(enabled: Bool, changed: Date) { self.enabled = enabled; self.changed = changed }
    }

    /// A premium voice on this device: whether it has a network that fits it, whether its switch is on, when the
    /// switch was last changed here (nil: never), and when its network file was learned (its modification date, which
    /// a copy from iCloud keeps; nil: no file).
    public struct LocalNetwork: Equatable, Sendable {
        public var key: String
        public var hasNetwork: Bool
        public var enabled: Bool
        public var changed: Date?
        public var learned: Date?
        public init(key: String, hasNetwork: Bool, enabled: Bool, changed: Date?, learned: Date? = nil) {
            self.key = key; self.hasNetwork = hasNetwork; self.enabled = enabled; self.changed = changed
            self.learned = learned ?? (hasNetwork ? .distantPast : nil)
        }
    }

    /// A voice's network deleted from all devices, and when (`RemovedNetworks/KEY.json`): each device deletes the one
    /// it has, unless it learned it again later.
    public struct NetworkRemoval: Codable, Equatable, Sendable {
        public var key: String
        public var removed: Date
        public init(key: String, removed: Date) { self.key = key; self.removed = removed }
    }

    /// The name of a network file of `version` in iCloud's `Networks` folder: `KEY.fasihnet` for version 1 (as Fasih
    /// 2.2 before 2.23 named it), `KEY.vN.fasihnet` from version 2.
    public static func networkFileName(_ key: String, version: Int = JoinNetwork.version) -> String {
        version <= 1 ? key + ".fasihnet" : key + ".v\(version).fasihnet"
    }

    /// The key and version of a network file in iCloud's `Networks` folder, from its name; nil for any other file.
    public static func networkFile(_ name: String) -> (key: String, version: Int)? {
        guard name.hasSuffix(".fasihnet") else { return nil }
        let base = String(name.dropLast(".fasihnet".count))
        if let dot = base.lastIndex(of: "."), base[base.index(after: dot)...].hasPrefix("v"),
           let v = Int(base[base.index(dot, offsetBy: 2)...]), v >= 2 {
            let key = String(base[..<dot])
            return isSafe(key) ? (key, v) : nil
        }
        return isSafe(base) ? (base, 1) : nil
    }

    public struct NetworkPlan: Equatable, Sendable {
        /// Networks learned here that iCloud does not have (in this version).
        public var uploadNetwork: [String] = []
        /// Switches changed here more recently than iCloud's.
        public var uploadSwitch: [String] = []
        /// Networks iCloud has that this device's copy of the voice lacks.
        public var download: [String] = []
        /// Switches changed on another device more recently: the voice here follows.
        public var applySwitch: [String: Bool] = [:]
        /// Networks deleted from all devices: deleted here too (the file and the switch).
        public var remove: [String] = []
        /// Networks learned here again after they were deleted from all devices: their removal is cleared.
        public var clearRemovals: [String] = []
        /// Networks removed from this device only earlier, and learned here again: synced again.
        public var include: [String] = []
        /// Older networks in iCloud whose voice has this version's there now (or is getting it): deleted from iCloud.
        public var removeLegacy: [String] = []
        public init() {}
        public var isEmpty: Bool { self == NetworkPlan() }
    }

    /// The plan for the premium voices on this device, from what iCloud holds for each (its network file, its switch,
    /// a removal from all devices) and the networks removed from this device only (`excluded`), which are neither
    /// downloaded again nor follow the other devices' switch until the voice learns its network here again.
    /// `pendingSwitches`: switches iCloud has in a version this device hasn't downloaded yet. They are waited for:
    /// taking one for absent would put this device's older switch over another device's newer one, and the two
    /// devices would keep writing over each other.
    /// `remoteFiles` are the networks iCloud has in this version; `hasNetwork` is a network of this version that fits
    /// the voice here, so a network learned by an earlier Fasih (here or in iCloud) is neither uploaded nor downloaded,
    /// and this version's replaces it. `remoteLegacy`: the earlier networks iCloud has; `legacyRemoved`: those this
    /// device has deleted from iCloud before, which are not deleted again.
    public static func networkPlan(local: [LocalNetwork], remoteFiles: Set<String>, remoteSwitches: [String: NetworkInfo],
                                   removals: [NetworkRemoval] = [], excluded: Set<String> = [],
                                   pendingSwitches: Set<String> = [], remoteLegacy: Set<String> = [],
                                   legacyRemoved: Set<String> = []) -> NetworkPlan {
        var plan = NetworkPlan()
        var removedAt: [String: Date] = [:]
        for r in removals { removedAt[r.key] = max(removedAt[r.key] ?? r.removed, r.removed) }
        for l in local.sorted(by: { $0.key < $1.key }) where isSafe(l.key) {
            var cleared = false
            if let r = removedAt[l.key] {
                if l.hasNetwork, let learned = l.learned, learned > r {
                    // learned again since: it stays, and goes to iCloud again
                    plan.clearRemovals.append(l.key)
                    cleared = true
                } else if !l.hasNetwork, l.enabled, let changed = l.changed, changed > r {
                    // switched on here after the removal, to learn it anew: left alone while it learns (the removal
                    // would undo it, and no device could ever learn this voice's network again); once learned, the
                    // removal is cleared as above
                    continue
                } else {
                    // deleted from all devices: this copy too; nothing comes down or goes up, the switch included
                    if l.learned != nil || l.hasNetwork || l.enabled { plan.remove.append(l.key) }
                    continue
                }
            }
            let uploads = l.hasNetwork && (cleared || !remoteFiles.contains(l.key))
            // this version's network is in iCloud, or goes up now: older copies there are deleted (once)
            if remoteLegacy.contains(l.key) && !legacyRemoved.contains(l.key) && (remoteFiles.contains(l.key) || uploads) {
                plan.removeLegacy.append(l.key)
            }
            if excluded.contains(l.key) {
                guard l.hasNetwork else { continue }
                plan.include.append(l.key)
            }
            if uploads { plan.uploadNetwork.append(l.key) }
            if !l.hasNetwork && remoteFiles.contains(l.key) { plan.download.append(l.key) }
            // as iCloud keeps it: the switch's file has whole seconds, so a change made at 15:14:15.6 comes back as
            // 15:14:15, and compared as it was made it would look newer than its own copy, and go up again at every
            // look (seen on two devices with build 13: the same switch written over and over)
            let mine = Self.wholeSeconds(l.changed ?? .distantPast)
            if pendingSwitches.contains(l.key) {
                // a newer switch is on its way: decided once it is here
            } else if let r = remoteSwitches[l.key] {
                if mine > r.changed { plan.uploadSwitch.append(l.key) }
                else if r.changed > mine && r.enabled != l.enabled { plan.applySwitch[l.key] = r.enabled }
            } else if l.changed != nil {
                plan.uploadSwitch.append(l.key)
            }
        }
        return plan
    }

    /// A date as the switch's file keeps it (ISO 8601, whole seconds: the fraction is dropped).
    public static func wholeSeconds(_ date: Date) -> Date {
        date == .distantPast ? date : Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down))
    }

    /// The folders in iCloud (or, for tests, anywhere), read and written as iCloud documents are: through a file
    /// coordinator, so a file is never read half written.
    public struct Folder: Sendable {
        public let root: URL
        public init(root: URL) { self.root = root }

        public var voices: URL { root.appendingPathComponent("Voices", isDirectory: true) }
        public var networks: URL { root.appendingPathComponent("Networks", isDirectory: true) }
        /// A voice's network in this version (`networkFileName`).
        public func network(_ key: String) -> URL { network(key, version: JoinNetwork.version) }
        public func network(_ key: String, version: Int) -> URL {
            networks.appendingPathComponent(VoiceSync.networkFileName(key, version: version))
        }
        /// A voice's version 1 network (Fasih 2.2 before 2.23).
        public func legacyNetwork(_ key: String) -> URL { network(key, version: 1) }
        public func networkSwitch(_ key: String) -> URL { networks.appendingPathComponent(key + ".json") }
        public var removed: URL { root.appendingPathComponent("Removed", isDirectory: true) }
        /// Networks deleted from all devices (a folder of its own: `Removed` holds the voices').
        public var removedNetworks: URL { root.appendingPathComponent("RemovedNetworks", isDirectory: true) }
        public func entry(_ key: String) -> URL { voices.appendingPathComponent(key + ".json") }
        public func pack(_ key: String) -> URL { voices.appendingPathComponent(key + ".zip") }
        public func removal(_ key: String) -> URL { removed.appendingPathComponent(key + ".json") }
        public func networkRemoval(_ key: String) -> URL { removedNetworks.appendingPathComponent(key + ".json") }

        public func prepare() throws {
            for d in [voices, removed, networks, removedNetworks] {
                try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
            }
        }

        static let encoder: JSONEncoder = {
            let e = JSONEncoder()
            e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            e.dateEncodingStrategy = .iso8601
            return e
        }()
        static let decoder: JSONDecoder = {
            let d = JSONDecoder()
            d.dateDecodingStrategy = .iso8601
            return d
        }()

        /// Writes a file voice's pack (made by `write` at a URL the coordinator gives), then its entry: a device that
        /// sees the entry finds the pack complete.
        public func upload(_ entry: Entry, pack write: ((URL) throws -> Void)? = nil) throws {
            precondition(VoiceSync.isSafe(entry.key))
            try prepare()
            var e = entry
            if let write {
                try coordinatedWrite(pack(entry.key), write)
                e.size = (try? pack(entry.key).resourceValues(forKeys: [.fileSizeKey]))?.fileSize
            }
            let data = try Self.encoder.encode(e)
            try coordinatedWrite(self.entry(entry.key)) { try data.write(to: $0, options: .atomic) }
            try? delete(removal(entry.key))
        }

        /// A voice deleted from all devices: its removal written, its entry and pack deleted.
        public func remove(_ key: String, at date: Date = Date()) throws {
            precondition(VoiceSync.isSafe(key))
            try prepare()
            let data = try Self.encoder.encode(Removal(key: key, removed: date))
            try coordinatedWrite(removal(key)) { try data.write(to: $0, options: .atomic) }
            try? delete(entry(key))
            try? delete(pack(key))
            for version in 1...JoinNetwork.version { try? delete(network(key, version: version)) }
            try? delete(networkSwitch(key))
        }

        /// A join network learned on this device, copied to iCloud (with its date: when it was learned). A removal of
        /// it from all devices stays until it is cleared (`clearNetworkRemoval`, when the plan says it was learned
        /// again): a device that has not seen the removal yet cannot undo it by uploading its old copy.
        public func uploadNetwork(_ key: String, from file: URL) throws {
            precondition(VoiceSync.isSafe(key))
            try prepare()
            let fm = FileManager.default
            let url = network(key)
            // Copy the complete new network before replacing the last usable one. In
            // particular, a voice may disappear locally while its upload is pending.
            let temporary = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                       appropriateFor: url, create: true)
            defer { try? fm.removeItem(at: temporary) }
            let staged = temporary.appendingPathComponent(url.lastPathComponent)
            try fm.copyItem(at: file, to: staged)
            try coordinatedWrite(url) { target in
                if fm.fileExists(atPath: target.path) {
                    _ = try fm.replaceItemAt(target, withItemAt: staged, options: .usingNewMetadataOnly)
                } else {
                    try fm.moveItem(at: staged, to: target)
                }
            }
        }

        /// A voice's network deleted from all devices: its removal written (each device deletes its copy), its file
        /// (in every version) and switch deleted from iCloud.
        public func removeNetwork(_ key: String, at date: Date = Date()) throws {
            precondition(VoiceSync.isSafe(key))
            try prepare()
            let data = try Self.encoder.encode(NetworkRemoval(key: key, removed: date))
            try coordinatedWrite(networkRemoval(key)) { try data.write(to: $0, options: .atomic) }
            for version in 1...JoinNetwork.version { try? delete(network(key, version: version)) }
            try? delete(networkSwitch(key))
        }

        /// A voice's earlier networks deleted from iCloud, once this version's is there (`NetworkPlan.removeLegacy`).
        public func removeLegacyNetwork(_ key: String) throws {
            precondition(VoiceSync.isSafe(key))
            for version in 1..<JoinNetwork.version { try delete(network(key, version: version)) }
        }

        public func clearNetworkRemoval(_ key: String) throws { try delete(networkRemoval(key)) }

        public func readNetworkRemoval(_ url: URL) throws -> NetworkRemoval {
            let record = try Self.decoder.decode(NetworkRemoval.self, from: coordinatedRead(url))
            try checkKey(record.key, for: url)
            return record
        }

        /// The networks' removals as the folder lists them (tests, and a Mac whose iCloud files are all here).
        public func listNetworkRemovals() -> [NetworkRemoval] {
            ((try? FileManager.default.contentsOfDirectory(at: removedNetworks, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension == "json" }.compactMap { try? readNetworkRemoval($0) }
        }

        public func writeSwitch(_ key: String, _ info: NetworkInfo) throws {
            precondition(VoiceSync.isSafe(key))
            try prepare()
            let data = try Self.encoder.encode(info)
            try coordinatedWrite(networkSwitch(key)) { try data.write(to: $0, options: .atomic) }
        }

        public func readSwitch(_ url: URL) throws -> NetworkInfo { try Self.decoder.decode(NetworkInfo.self, from: coordinatedRead(url)) }

        /// A join network from iCloud, copied out to be checked and put beside its voice. The copy keeps the date it
        /// was learned (its modification date), which a removal from all devices is compared with.
        public func copyNetwork(_ key: String, to url: URL) throws {
            var failure: Error?
            var coordError: NSError?
            NSFileCoordinator().coordinate(readingItemAt: network(key), options: [], error: &coordError) { u in
                do {
                    try FileManager.default.copyItem(at: u, to: url)
                    if let date = try u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate {
                        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
                    }
                } catch { failure = error }
            }
            if let e = coordError ?? failure { throw e }
        }

        public func clearRemoval(_ key: String) throws { try delete(removal(key)) }

        /// A conflicted copy or half-updated metadata must never act on a different voice.
        private func checkKey(_ key: String, for url: URL) throws {
            guard VoiceSync.isSafe(key), key == url.deletingPathExtension().lastPathComponent else {
                throw CocoaError(.fileReadCorruptFile)
            }
        }

        public func readEntry(_ url: URL) throws -> Entry {
            let record = try Self.decoder.decode(Entry.self, from: coordinatedRead(url))
            try checkKey(record.key, for: url)
            let key: String?
            switch record.kind {
            case .store, .file: key = record.pack.map { VoiceSync.key(pack: $0.id) }
            case .catalog: key = record.catalog.map { VoiceSync.key(catalog: $0.key) }
            }
            guard record.key == key else { throw CocoaError(.fileReadCorruptFile) }
            return record
        }

        public func readRemoval(_ url: URL) throws -> Removal {
            let record = try Self.decoder.decode(Removal.self, from: coordinatedRead(url))
            try checkKey(record.key, for: url)
            return record
        }

        /// Copies a file voice's pack out of iCloud, to install it.
        public func copyPack(_ key: String, to url: URL) throws {
            var failure: Error?
            var coordError: NSError?
            NSFileCoordinator().coordinate(readingItemAt: pack(key), options: [], error: &coordError) { u in
                do { try FileManager.default.copyItem(at: u, to: url) } catch { failure = error }
            }
            if let e = coordError ?? failure { throw e }
        }

        /// The entries and removals as the folder lists them (tests, and a Mac whose iCloud files are all here).
        public func list() -> (entries: [Entry], removals: [Removal]) {
            let fm = FileManager.default
            let e = ((try? fm.contentsOfDirectory(at: voices, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension == "json" }.compactMap { try? readEntry($0) }
            let r = ((try? fm.contentsOfDirectory(at: removed, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension == "json" }.compactMap { try? readRemoval($0) }
            return (e, r)
        }

        private func coordinatedRead(_ url: URL) throws -> Data {
            var data: Data?, failure: Error?
            var coordError: NSError?
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordError) { u in
                do { data = try Data(contentsOf: u) } catch { failure = error }
            }
            if let e = coordError ?? failure { throw e }
            return data ?? Data()
        }

        private func coordinatedWrite(_ url: URL, _ body: (URL) throws -> Void) throws {
            var failure: Error?
            var coordError: NSError?
            NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordError) { u in
                do { try body(u) } catch { failure = error }
            }
            if let e = coordError ?? failure { throw e }
        }

        private func delete(_ url: URL) throws {
            guard FileManager.default.fileExists(atPath: url.path) else { return }
            var failure: Error?
            var coordError: NSError?
            NSFileCoordinator().coordinate(writingItemAt: url, options: .forDeleting, error: &coordError) { u in
                do { try FileManager.default.removeItem(at: u) } catch { failure = error }
            }
            if let e = coordError ?? failure { throw e }
        }
    }
}
