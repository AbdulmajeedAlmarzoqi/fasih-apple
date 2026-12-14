import Foundation
import FasihTextSupport

/// One entry of the user's pronunciation dictionary (user-dic.json): the word or phrase as
/// written, and how to say it (diacritized where needed).
public struct UserDictionaryEntry: Hashable, Sendable {
    public var original: String
    public var replacement: String

    public init(original: String, replacement: String) {
        self.original = original
        self.replacement = replacement
    }
}

/// The user's pronunciation dictionary, compiled (pbt/dictionary_manager.py:
/// `load_user_dictionary`, `apply_user_dictionary`).
///
/// An entry matches however the text is diacritized (`build_flexible_regex`), with the usual
/// alif / hamza / ya / waw variants, with the prefixes و ف ب ل ك attached to an Arabic entry
/// (they are kept), and never inside a longer word. Longer entries are applied first.
///
/// Immutable and cheap to build (one regex per entry), so the pipeline can build a new one
/// whenever the user edits the dictionary and swap it in without touching the defaults
/// (`DictionaryManager`).
public final class UserDictionary: Sendable {
    /// The file name the Python reads in the configuration folder.
    public static let fileName = "user-dic.json"

    /// The dictionary with no entry.
    public static let empty = UserDictionary(entries: [])

    /// The entries it was built from, in their order.
    public let entries: [UserDictionaryEntry]
    /// The compiled rules, in the order they are applied.
    public let rules: [CompiledRule]

    /// Builds the matchers from entries, as `load_user_dictionary` does once it has read
    /// the file: sorted by the length of `original` (longest first, ties in file order),
    /// both sides stripped, entries with an empty side skipped.
    public init(entries: [UserDictionaryEntry]) {
        self.entries = entries
        // sorted(entries, key=lambda e: len(e.get("original", "")), reverse=True): stable
        let sorted = entries.enumerated().sorted { a, b in
            let la = a.element.original.pyLen, lb = b.element.original.pyLen
            return la != lb ? la > lb : a.offset < b.offset
        }
        var rules: [CompiledRule] = []
        for (_, entry) in sorted {
            let orig = entry.original.pyStrip
            let repl = entry.replacement.pyStrip
            guard !orig.isEmpty && !repl.isEmpty, let pat = FlexibleRegex.buildUser(orig) else { continue }
            rules.append(CompiledRule(original: orig, replacement: repl, pattern: pat, asTemplate: false))
        }
        self.rules = rules
    }

    /// `load_user_dictionary(config_dir)`: reads `<configDirectory>/user-dic.json`. A missing
    /// file gives an empty dictionary, and so does any file the Python cannot read in full
    /// (not JSON, not a list of objects, a non-string original or replacement).
    public convenience init(configDirectory: URL) {
        self.init(contentsOf: configDirectory.appendingPathComponent(Self.fileName))
    }

    /// Reads a user-dic.json file (see `init(configDirectory:)`).
    public convenience init(contentsOf url: URL) {
        self.init(entries: (try? UserDictionary.readEntries(contentsOf: url)) ?? [])
    }

    /// True when no entry can apply.
    public var isEmpty: Bool { rules.isEmpty }

    /// `apply_user_dictionary(text)`: the entries (longest first), each once, on the text as written (2.2: an entry
    /// no longer rewrites what another produced).
    public func applyUserDictionary(_ text: String) -> String {
        if text.isEmpty || text.pyIsBlank || rules.isEmpty { return text }
        var frozen: [String] = []
        return DictionaryManager.thaw(applyUserDictionary(text, frozen: &frozen), frozen)
    }

    /// `apply_user_dictionary(text, frozen)`: what the entries produce stays as placeholders in `frozen`, so the
    /// default rules that follow do not rewrite it either; `DictionaryManager.thaw` restores it.
    public func applyUserDictionary(_ text: String, frozen: inout [String]) -> String {
        if text.isEmpty || text.pyIsBlank || rules.isEmpty { return text }
        return applyFrozen(rules, text, frozen: &frozen, scope: false)
    }

    // MARK: - the file

    public struct FormatError: Error, Sendable {}

    /// The entries of a user-dic.json file as `load_user_dictionary` accepts them: a JSON
    /// list of objects whose "original" and "replacement" (missing: "") are strings. Throws
    /// where the Python's loading fails (the whole dictionary is then empty). Entries are
    /// returned as written (not stripped, empty ones included).
    public static func readEntries(contentsOf url: URL) throws -> [UserDictionaryEntry] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try parseEntries(try Data(contentsOf: url))
    }

    /// `readEntries(contentsOf:)` on the file's bytes.
    public static func parseEntries(_ data: Data) throws -> [UserDictionaryEntry] {
        guard case .array(let items) = try PyJSON.parse(data) else { throw FormatError() }
        var out: [UserDictionaryEntry] = []
        out.reserveCapacity(items.count)
        for item in items {
            guard case .object = item else { throw FormatError() }
            func field(_ key: String) throws -> String {
                guard let v = item.get(key) else { return "" }
                guard let s = v.string else { throw FormatError() }
                return s
            }
            out.append(UserDictionaryEntry(original: try field("original"), replacement: try field("replacement")))
        }
        return out
    }
}

/// The user dictionary as its editor sees it (the NVDA add-on's "Fasih pronunciation
/// dictionary" dialog, globalPlugins/fasihVoices.py), with the same rules, so a file can move
/// between NVDA and the app in either direction: list, add, edit, remove, save.
public struct UserDictionaryDocument: Sendable, Equatable {
    public private(set) var entries: [UserDictionaryEntry]

    public init(entries: [UserDictionaryEntry] = []) {
        self.entries = entries
    }

    /// Reads a user-dic.json file as the dialog does: entries whose original and replacement
    /// are both non-empty (as written, not stripped); an unreadable file gives no entry.
    public init(contentsOf url: URL) {
        self.init(data: try? Data(contentsOf: url))
    }

    /// See `init(contentsOf:)`.
    public init(data: Data?) {
        guard let data, case .array(let items)? = try? PyJSON.parse(data) else {
            entries = []
            return
        }
        var out: [UserDictionaryEntry] = []
        for item in items {
            guard case .object = item else { entries = []; return }  // e.get raises
            // e.get("original") and e.get("replacement"): truthy (a non-string value
            // cannot be shown or edited here and is left out)
            guard let o = item.get("original")?.string, let r = item.get("replacement")?.string,
                  !o.isEmpty, !r.isEmpty else { continue }
            out.append(UserDictionaryEntry(original: o, replacement: r))
        }
        entries = out
    }

    /// Adds an entry (the dialog's Add): both sides are stripped and must be non-empty; an
    /// entry with the same original is replaced, and the new entry goes last. Returns its
    /// index, or nil when nothing was added.
    @discardableResult
    public mutating func add(original: String, replacement: String) -> Int? {
        let o = original.pyStrip, r = replacement.pyStrip
        guard !o.isEmpty && !r.isEmpty else { return nil }
        entries = entries.filter { !$0.original.pyEquals(o) } + [UserDictionaryEntry(original: o, replacement: r)]
        return entries.count - 1
    }

    /// Changes the entry at `index` (the dialog's Edit): both sides stripped, non-empty.
    /// Returns false (and changes nothing) otherwise.
    @discardableResult
    public mutating func edit(at index: Int, original: String, replacement: String) -> Bool {
        let o = original.pyStrip, r = replacement.pyStrip
        guard entries.indices.contains(index), !o.isEmpty && !r.isEmpty else { return false }
        entries[index] = UserDictionaryEntry(original: o, replacement: r)
        return true
    }

    /// Removes the entry at `index` (the dialog's Remove).
    public mutating func remove(at index: Int) {
        guard entries.indices.contains(index) else { return }
        entries.remove(at: index)
    }

    /// The file's bytes, as the dialog writes them:
    /// `json.dump(entries, f, ensure_ascii=False, indent=1)`.
    public func jsonData() -> Data {
        Data(UserDictionaryDocument.pythonJSON(entries).utf8)
    }

    /// Saves the file atomically (the dialog writes a .tmp file and replaces).
    public func write(to url: URL) throws {
        try jsonData().write(to: url, options: .atomic)
    }

    /// The compiled dictionary for the pipeline.
    public func compiled() -> UserDictionary { UserDictionary(entries: entries) }

    static func pythonJSON(_ entries: [UserDictionaryEntry]) -> String {
        if entries.isEmpty { return "[]" }
        var out = "[\n"
        for (i, e) in entries.enumerated() {
            out += " {\n  \"original\": " + jsonString(e.original) + ",\n  \"replacement\": " + jsonString(e.replacement) + "\n }"
            out += i == entries.count - 1 ? "\n" : ",\n"
        }
        out += "]"
        return out
    }

    /// A JSON string as Python's encoder writes it with ensure_ascii=False.
    static func jsonString(_ s: String) -> String {
        var out = "\""
        for c in s.unicodeScalars {
            switch c {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            default:
                if c.value < 0x20 {
                    let h = String(c.value, radix: 16)
                    out += "\\u" + String(repeating: "0", count: 4 - h.count) + h
                } else {
                    out.unicodeScalars.append(c)
                }
            }
        }
        return out + "\""
    }
}
