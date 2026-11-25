import Foundation

/// One entry of the pronunciation dictionary: a word or phrase as written, and how to say it.
public struct DictionaryEntry: Codable, Hashable, Identifiable, Sendable {
    public var original: String
    public var replacement: String
    public var id: String { original }

    public init(original: String, replacement: String) {
        self.original = original
        self.replacement = replacement
    }
}

/// The user's pronunciation dictionary (Tools > Fasih > Pronunciation dictionary in NVDA).
/// It is kept in the add-on's own format (`user-dic.json`: a list of
/// `{"original": ..., "replacement": ...}`), so a dictionary can move between NVDA and the
/// app. A word matches however it is diacritized and also with و ف ب ل ك attached, but
/// never inside a longer word.
public final class PronunciationDictionary: @unchecked Sendable {
    public static let shared = PronunciationDictionary()
    private let lock = NSLock()
    private var cached: [DictionaryEntry] = []
    private var cachedStamp: Date?

    public var url: URL { FasihPaths.shared.supportDirectory.appendingPathComponent("user-dic.json") }

    /// Changes whenever the file does (the extension rebuilds its matchers then).
    public var stamp: Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
    }

    public var entries: [DictionaryEntry] {
        lock.lock()
        defer { lock.unlock() }
        let s = stamp
        if s != cachedStamp {
            cachedStamp = s
            cached = Self.decode((try? Data(contentsOf: url)) ?? Data())
        }
        return cached
    }

    /// Reads the add-on's format, keeping only complete entries (as its dialog does).
    public static func decode(_ data: Data) -> [DictionaryEntry] {
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return list.compactMap { e in
            guard let o = e["original"] as? String, let r = e["replacement"] as? String,
                  !o.isEmpty, !r.isEmpty else { return nil }
            return DictionaryEntry(original: o, replacement: r)
        }
    }

    public static func encode(_ entries: [DictionaryEntry]) -> Data {
        let list = entries.map { ["original": $0.original, "replacement": $0.replacement] }
        return (try? JSONSerialization.data(withJSONObject: list, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data("[]".utf8)
    }

    /// Saves the whole dictionary; the speech extension applies it at its next utterance.
    public func save(_ entries: [DictionaryEntry]) {
        lock.lock()
        defer { lock.unlock() }
        FasihPaths.shared.writeUnprotected(Self.encode(entries), to: url)
        cached = entries
        cachedStamp = stamp
    }

    /// Adds an entry, replacing one with the same written form (the add-on's Add).
    public func add(_ entry: DictionaryEntry) {
        var list = entries.filter { $0.original != entry.original }
        list.append(entry)
        save(list)
    }
}
