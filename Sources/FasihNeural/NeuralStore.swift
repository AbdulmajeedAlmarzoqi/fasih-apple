import CNeural
import CryptoKit
import Foundation

public enum NeuralError: Error, Equatable, CustomStringConvertible {
    /// A downloaded file's SHA-256 is not the pinned one.
    case checksumMismatch(file: String, expected: String, actual: String)
    case missingFile(String)
    /// A model could not be prepared or loaded (the runner's message).
    case model(String)
    /// The item, voice or speaker is not installed or does not exist.
    case notInstalled(String)
    case noVocoder
    /// eSpeak NG could not start (its data is missing from the bundle).
    case noPhonemizer
    case cancelled

    public var description: String {
        switch self {
        case let .checksumMismatch(f, e, a): return "\(f): SHA-256 \(a), expected \(e)"
        case let .missingFile(f): return "missing \(f)"
        case let .model(m): return m
        case let .notInstalled(i): return "\(i) is not installed"
        case .noVocoder: return "no vocoder is installed"
        case .noPhonemizer: return "eSpeak NG could not start"
        case .cancelled: return "cancelled"
        }
    }
}

/// One neural voice: a speaker of an installed model. Its id is upstream's: "neural:mixer128:0".
public struct NeuralVoiceInfo: Hashable, Identifiable, Sendable {
    public static let prefix = "neural:"
    public let id: String
    public let model: NeuralItem
    public let speaker: Int
    /// "Mixer 1", "Mixer English LJ" (upstream's label), or "Khaled", the voice of a model of its own.
    public let name: String
    public let nameArabic: String
    /// "ar" (a main voice) or "en" (a secondary voice, for Latin text).
    public let language: String

    public static func id(model: String, speaker: Int) -> String { "\(prefix)\(model):\(speaker)" }

    /// "neural:mixer128:2" -> ("mixer128", 2); nil for any other voice.
    public static func parse(_ id: String) -> (model: String, speaker: Int)? {
        guard id.hasPrefix(prefix) else { return nil }
        let rest = id.dropFirst(prefix.count)
        guard let colon = rest.lastIndex(of: ":"), let spk = Int(rest[rest.index(after: colon)...]) else {
            return rest.isEmpty ? nil : (String(rest), 0)
        }
        return (String(rest[..<colon]), spk)
    }
}

/// The neural voices' files, in a folder of the App Group (`FasihPaths.shared.neuralVoices`) so the speech extension
/// reads what the app downloads. The app downloads an item's files (`NeuralItem.files`: pinned URLs, sizes,
/// SHA-256s) wherever it likes, then gives them to `install`, which checks them, prepares each model (its weights
/// aligned, `fn_prepare_model`) and puts the item in place. The extension only reads.
///
/// Layout: `<folder>/<item id>/<file>`: a model as its prepared copy (`.fnm`, which records the original's SHA-256),
/// other files as downloaded. An item is installed when all its files are there and each prepared copy was made from
/// the file the catalogue pins.
public final class NeuralStore: @unchecked Sendable {
    public let folder: URL
    private let lock = NSLock()

    public init(folder: URL) {
        self.folder = folder
    }

    public func directory(of item: NeuralItem) -> URL { folder.appendingPathComponent(item.id, isDirectory: true) }

    public func url(of file: NeuralFile, in item: NeuralItem) -> URL {
        directory(of: item).appendingPathComponent(file.installedName)
    }

    /// Whether an item is installed: its files are there and its prepared models come from the pinned files.
    public func isInstalled(_ item: NeuralItem) -> Bool {
        let fm = FileManager.default
        for f in item.files {
            let u = url(of: f, in: item)
            guard fm.fileExists(atPath: u.path) else { return false }
            if f.isModel {
                var sha = [UInt8](repeating: 0, count: 32)
                var size: UInt64 = 0
                guard fn_prepared_info(u.path, &sha, &size) != 0, Self.hex(sha) == f.sha256, size == UInt64(f.size) else {
                    return false
                }
            }
        }
        return true
    }

    public var installedItems: [NeuralItem] { NeuralCatalog.items.filter(isInstalled) }

    /// The bytes an item takes on disk.
    public func diskSize(of item: NeuralItem) -> Int64 {
        item.files.reduce(0) { sum, f in
            let a = try? FileManager.default.attributesOfItem(atPath: url(of: f, in: item).path)
            return sum + ((a?[.size] as? NSNumber)?.int64Value ?? 0)
        }
    }

    /// The voices that can speak: one per speaker of each installed model, once a vocoder is installed too (as
    /// upstream's `voices()`): Arabic ones are main voices, English ones secondary voices.
    public func voices() -> [NeuralVoiceInfo] {
        let installed = installedItems
        guard installed.contains(where: { $0.kind == .vocoder }) else { return [] }
        return installed.filter { $0.kind == .model }.sorted { $0.order < $1.order }.flatMap { m in
            m.speakers.enumerated().map { k, s in
                NeuralVoiceInfo(id: NeuralVoiceInfo.id(model: m.id, speaker: k), model: m, speaker: k,
                                name: s.isEmpty ? m.short : "\(m.short) \(s)",
                                nameArabic: s.isEmpty ? m.shortArabic : "\(m.shortArabic) \(s)", language: m.language ?? "ar")
            }
        }
    }

    public func voice(_ id: String) -> NeuralVoiceInfo? { voices().first { $0.id == id } }

    /// The vocoder to use: the one asked for if installed, else the first installed in the catalogue's order.
    public func vocoder(preferring id: String? = nil) -> NeuralItem? {
        let v = installedItems.filter { $0.kind == .vocoder }.sorted { $0.order < $1.order }
        return v.first { $0.id == id } ?? v.first
    }

    /// Installs an item from its files (in the order of `item.files`; `NeuralInstaller` takes them out of a zip): each is checked against its pinned
    /// SHA-256, a model is prepared (a few hundredths of a second), and the item's folder is replaced at once. The
    /// downloaded files are left where they are (the caller removes them). Call it off the main thread.
    public func install(_ item: NeuralItem, from downloaded: [URL]) throws {
        guard downloaded.count == item.files.count else { throw NeuralError.missingFile(item.id) }
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let staging = folder.appendingPathComponent(".\(item.id)-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }
        for (file, link) in zip(item.files, downloaded) {
            let src = link.resolvingSymlinksInPath()
            let digest = try Self.sha256(of: src)
            guard digest == file.sha256 else {
                throw NeuralError.checksumMismatch(file: file.name, expected: file.sha256, actual: digest)
            }
            let dst = staging.appendingPathComponent(file.installedName)
            if file.isModel {
                var sha = Self.bytes(hex: digest)
                var err = [CChar](repeating: 0, count: 512)
                guard fn_prepare_model(src.path, dst.path, &sha, &err, err.count) == 0 else {
                    throw NeuralError.model(String(cString: err))
                }
            } else {
                try fm.copyItem(at: src, to: dst)
            }
        }
        // the prepared model must load (an operator the runner lacks is found now, not when it is chosen)
        for file in item.files where file.isModel {
            try Self.check(model: staging.appendingPathComponent(file.installedName), kind: item.kind)
        }
        lock.lock()
        defer { lock.unlock() }
        let target = directory(of: item)
        if fm.fileExists(atPath: target.path) {
            _ = try fm.replaceItemAt(target, withItemAt: staging)
        } else {
            try fm.moveItem(at: staging, to: target)
        }
        Self.unprotect(target)
    }

    /// Removes an item. A voice that has it open keeps reading it until it is closed.
    public func remove(_ item: NeuralItem) throws {
        lock.lock()
        defer { lock.unlock() }
        let target = directory(of: item)
        if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
    }

    /// The SHA-256 of a file, read in blocks (a model is up to 187 MB), as lowercase hex.
    public static func sha256(of url: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        var hasher = SHA256()
        while let chunk = try h.read(upToCount: 4 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hex(Array(hasher.finalize()))
    }

    static func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02x", $0) }.joined() }

    static func bytes(hex: String) -> [UInt8] {
        var out: [UInt8] = []
        var it = hex.makeIterator()
        while let a = it.next(), let b = it.next(), let v = UInt8(String([a, b]), radix: 16) { out.append(v) }
        return out
    }

    /// Loads a model to see that the runner can run it.
    static func check(model: URL, kind: NeuralItemKind) throws {
        var err = [CChar](repeating: 0, count: 512)
        guard fn_model_check(model.path, &err, err.count) != 0 else { throw NeuralError.model(String(cString: err)) }
    }

    /// The speech extension reads these files before the first unlock after a restart (as the other voices).
    static func unprotect(_ url: URL) {
        #if os(iOS)
        let fm = FileManager.default
        try? fm.setAttributes([.protectionKey: FileProtectionType.none], ofItemAtPath: url.path)
        if let e = fm.enumerator(at: url, includingPropertiesForKeys: nil) {
            for case let u as URL in e {
                try? fm.setAttributes([.protectionKey: FileProtectionType.none], ofItemAtPath: u.path)
            }
        }
        #endif
    }
}
