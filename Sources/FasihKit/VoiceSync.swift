import Foundation

/// Voices kept in the user's own iCloud, so every device of theirs has them (an opt-in setting of the app).
///
/// The app's iCloud container holds:
/// - `Voices/KEY.json` for each voice: a voice from the Voice Store or RHVoice's catalogue by its name only (each
///   device downloads it from where it is published), a voice from a file or trained on a Mac with its voice
///   pack beside it, `Voices/KEY.zip` (its unit table, `units.map`, is made again on each device);
/// - `Removed/KEY.json` for a voice deleted from all devices: each device deletes its copy, unless it was
///   installed there again later.
///
/// A voice deleted from one device only is remembered on that device (`excluded`), and not installed there again.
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

    /// A premium voice's join network in iCloud (Fasih 2.2's Voice Networks): `Networks/KEY.fasihnet`, learned once on
    /// one device and valid on every copy of the same voice, and `Networks/KEY.json`, whether the voice uses it and
    /// when that was last chosen.
    public struct NetworkInfo: Codable, Equatable, Sendable {
        public var enabled: Bool
        public var changed: Date
        public init(enabled: Bool, changed: Date) { self.enabled = enabled; self.changed = changed }
    }

    /// A premium voice on this device: whether it has a network that fits it, whether its switch is on, and when the
    /// switch was last changed here (nil: never).
    public struct LocalNetwork: Equatable, Sendable {
        public var key: String
        public var hasNetwork: Bool
        public var enabled: Bool
        public var changed: Date?
        public init(key: String, hasNetwork: Bool, enabled: Bool, changed: Date?) {
            self.key = key; self.hasNetwork = hasNetwork; self.enabled = enabled; self.changed = changed
        }
    }

    public struct NetworkPlan: Equatable, Sendable {
        /// Networks learned here that iCloud does not have.
        public var uploadNetwork: [String] = []
        /// Switches changed here more recently than iCloud's.
        public var uploadSwitch: [String] = []
        /// Networks iCloud has that this device's copy of the voice lacks.
        public var download: [String] = []
        /// Switches changed on another device more recently: the voice here follows.
        public var applySwitch: [String: Bool] = [:]
        public init() {}
        public var isEmpty: Bool { self == NetworkPlan() }
    }

    /// The plan for the premium voices on this device, from what iCloud holds for each (its network file, its switch).
    public static func networkPlan(local: [LocalNetwork], remoteFiles: Set<String>, remoteSwitches: [String: NetworkInfo]) -> NetworkPlan {
        var plan = NetworkPlan()
        for l in local.sorted(by: { $0.key < $1.key }) where isSafe(l.key) {
            if l.hasNetwork && !remoteFiles.contains(l.key) { plan.uploadNetwork.append(l.key) }
            if !l.hasNetwork && remoteFiles.contains(l.key) { plan.download.append(l.key) }
            let mine = l.changed ?? .distantPast
            if let r = remoteSwitches[l.key] {
                if mine > r.changed { plan.uploadSwitch.append(l.key) }
                else if r.changed > mine && r.enabled != l.enabled { plan.applySwitch[l.key] = r.enabled }
            } else if l.changed != nil {
                plan.uploadSwitch.append(l.key)
            }
        }
        return plan
    }

    /// The folders in iCloud (or, for tests, anywhere), read and written as iCloud documents are: through a file
    /// coordinator, so a file is never read half written.
    public struct Folder: Sendable {
        public let root: URL
        public init(root: URL) { self.root = root }

        public var voices: URL { root.appendingPathComponent("Voices", isDirectory: true) }
        public var networks: URL { root.appendingPathComponent("Networks", isDirectory: true) }
        public func network(_ key: String) -> URL { networks.appendingPathComponent(key + ".fasihnet") }
        public func networkSwitch(_ key: String) -> URL { networks.appendingPathComponent(key + ".json") }
        public var removed: URL { root.appendingPathComponent("Removed", isDirectory: true) }
        public func entry(_ key: String) -> URL { voices.appendingPathComponent(key + ".json") }
        public func pack(_ key: String) -> URL { voices.appendingPathComponent(key + ".zip") }
        public func removal(_ key: String) -> URL { removed.appendingPathComponent(key + ".json") }

        public func prepare() throws {
            for d in [voices, removed, networks] { try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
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
            try? delete(network(key))
            try? delete(networkSwitch(key))
        }

        /// A join network learned on this device, copied to iCloud.
        public func uploadNetwork(_ key: String, from file: URL) throws {
            precondition(VoiceSync.isSafe(key))
            try prepare()
            try coordinatedWrite(network(key)) { u in
                _ = try? FileManager.default.removeItem(at: u)
                try FileManager.default.copyItem(at: file, to: u)
            }
        }

        public func writeSwitch(_ key: String, _ info: NetworkInfo) throws {
            precondition(VoiceSync.isSafe(key))
            try prepare()
            let data = try Self.encoder.encode(info)
            try coordinatedWrite(networkSwitch(key)) { try data.write(to: $0, options: .atomic) }
        }

        public func readSwitch(_ url: URL) throws -> NetworkInfo { try Self.decoder.decode(NetworkInfo.self, from: coordinatedRead(url)) }

        /// A join network from iCloud, copied out to be checked and put beside its voice.
        public func copyNetwork(_ key: String, to url: URL) throws {
            var failure: Error?
            var coordError: NSError?
            NSFileCoordinator().coordinate(readingItemAt: network(key), options: [], error: &coordError) { u in
                do { try FileManager.default.copyItem(at: u, to: url) } catch { failure = error }
            }
            if let e = coordError ?? failure { throw e }
        }

        public func clearRemoval(_ key: String) throws { try delete(removal(key)) }

        public func readEntry(_ url: URL) throws -> Entry { try Self.decoder.decode(Entry.self, from: coordinatedRead(url)) }
        public func readRemoval(_ url: URL) throws -> Removal { try Self.decoder.decode(Removal.self, from: coordinatedRead(url)) }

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
