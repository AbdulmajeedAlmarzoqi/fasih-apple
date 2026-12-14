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
    private let fileURL: URL?

    /// `url`: another file than the App Group's user-dic.json (tests).
    init(url: URL? = nil) { fileURL = url }

    public var url: URL { fileURL ?? FasihPaths.shared.supportDirectory.appendingPathComponent("user-dic.json") }

    /// Where a dictionary file that cannot be read is kept when the dictionary is next saved (Fasih 2.2's
    /// user-dic.json.damaged), instead of being replaced by the new list.
    public var damagedURL: URL { url.appendingPathExtension("damaged") }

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

    /// Whether the dictionary file is there but cannot be read (not a JSON list of entries): its entries are then
    /// none, and the file is kept aside when the dictionary is saved.
    public var isDamaged: Bool {
        guard let data = try? Data(contentsOf: url) else { return false }
        return Self.decodeChecked(data) == nil
    }

    /// Reads the add-on's format, keeping only complete entries (as its dialog does); none for a file that cannot
    /// be read.
    public static func decode(_ data: Data) -> [DictionaryEntry] { decodeChecked(data) ?? [] }

    /// `decode`, or nil when the data is not a JSON list of entries (the add-on's dialog then says so).
    public static func decodeChecked(_ data: Data) -> [DictionaryEntry]? {
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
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

    /// Saves the whole dictionary; the speech extension applies it at its next utterance. A file that could not be
    /// read is first kept aside as user-dic.json.damaged (Fasih 2.2: it is never replaced by an empty list).
    public func save(_ entries: [DictionaryEntry]) {
        lock.lock()
        defer { lock.unlock() }
        if let data = try? Data(contentsOf: url), Self.decodeChecked(data) == nil {
            let fm = FileManager.default
            try? fm.removeItem(at: damagedURL)
            try? fm.moveItem(at: url, to: damagedURL)
        }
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
