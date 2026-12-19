import FasihEngine
import FasihPhonon
import Foundation

/// What keeps diagnostics free of the user's identity and content: redaction of every message, the user's own voices
/// as "user voice N", errors as their domain and code, and requests described by their shape.
extension Diagnostics {
    // MARK: - redaction

    /// A rule of `redact`: a pattern and what takes its place.
    private struct Rule: @unchecked Sendable {
        let regex: NSRegularExpression
        let template: String
        init(_ pattern: String, _ template: String) {
            regex = try! NSRegularExpression(pattern: pattern)
            self.template = template
        }
        func apply(_ s: String) -> String {
            regex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: template)
        }
    }

    private static let hex = "[0-9A-Fa-f]{1,4}"
    private static let uuid = "[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}"
    private static let simulator = "/Users/[^/]+/Library/Developer/CoreSimulator/Devices/\(uuid)/data"

    /// Containers first (their folder names hold the user's account name or a container's identifier), then the home
    /// folder and volumes.
    private static let pathRules: [Rule] = [
        Rule("file://", ""),
        Rule("(?:/private)?/var/mobile/Containers/Shared/AppGroup/\(uuid)", "<app group>"),
        Rule("(?:/private)?/var/mobile/Containers/Data/(?:Application|PluginKitPlugin)/\(uuid)", "<container>"),
        Rule("(?:/private)?/var/containers/Bundle/Application/\(uuid)", "<app bundle>"),
        Rule("\(simulator)/Containers/Shared/AppGroup/\(uuid)", "<app group>"),
        Rule("\(simulator)/Containers/Data/(?:Application|PluginKitPlugin)/\(uuid)", "<container>"),
        Rule("\(simulator)/Containers/Bundle/Application/\(uuid)", "<app bundle>"),
        Rule("/Users/[^/]+/Library/Group Containers/[^/\\s]+", "<app group>"),
        Rule("/Users/[^/]+/Library/Containers/[^/\\s]+/Data", "<container>"),
        Rule("(?:/private)?/var/folders/[^/\\s]+/[^/\\s]+/[A-Z](?=/|\\b)", "<temporary>"),
        Rule("(?:/Users/[^/]+|(?:/private)?/var/mobile)/Library/Mobile Documents", "<iCloud>"),
        Rule("/Users/[^/\\s]+", "~"),
        Rule("(?:/private)?/var/mobile(?=/|\\b)", "~"),
        Rule("/Volumes/[^/]+", "/Volumes/<volume>"),
    ]

    /// Where a path holds the user's own files: what follows is a file name, and only its extension is kept.
    /// (`<app group>` and `<app bundle>` are Fasih's own folders, kept as they are.)
    private static let userFiles = try! NSRegularExpression(pattern:
        "(~|<iCloud>|<temporary>|/Volumes/<volume>|<container>|(?:/private)?/tmp)/[^\\n\"“”‘’'«»<>,;|)\\]}]*")

    private static let otherRules: [Rule] = [
        // a name in quotes, as system errors give a file's ("The file “Book.epub” couldn’t be opened.")
        Rule("“[^”\\n]*”", "“…”"),
        Rule("«[^»\\n]*»", "«…»"),
        Rule("‘[^’\\n]*’", "‘…’"),
        Rule("[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}", "<email>"),
        Rule("\\b(?:\\d{1,3}\\.){3}\\d{1,3}\\b", "<ip>"),
        Rule("(?<![\\w:])(?:[0-9A-Fa-f]{1,4}:){3,7}[0-9A-Fa-f]{1,4}(?![\\w:])", "<ip>"),
        Rule("(?<![\\w:])(?:\(hex)(?::\(hex))*::(?:\(hex)(?::\(hex))*)?|::\(hex)(?::\(hex))*)(?![\\w:])", "<ip>"),
        Rule(uuid, "<UUID>"),
    ]

    /// A message as it may be kept: paths reduced to Fasih's own folders (a user's file to its extension), names in
    /// quotes, e-mail and network addresses and identifiers taken out, and the user's own voices named "user voice N".
    public static func redact(_ text: String, userVoices: UserVoices? = nil) -> String {
        var s = text
        if s.contains("/") {
            for rule in pathRules { s = rule.apply(s) }
            s = reduceUserFiles(s)
        }
        for rule in otherRules { s = rule.apply(s) }
        return (userVoices ?? self.userVoices).redact(s)
    }

    private static let fileExtension = try! NSRegularExpression(pattern: "\\.[A-Za-z0-9]{1,5}(?=\\s|$|\\.\\s|\\.$)")

    /// `~/Documents/My Book.epub` → `~/<file>.epub`.
    private static func reduceUserFiles(_ s: String) -> String {
        let ns = s as NSString
        var out = ""
        var last = 0
        for m in userFiles.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let root = ns.substring(with: m.range(at: 1))
            let rest = ns.substring(with: NSRange(location: NSMaxRange(m.range(at: 1)), length: NSMaxRange(m.range) - NSMaxRange(m.range(at: 1))))
            // a file name may hold spaces, so where the path ends is a guess: after the first ".ext" followed by a
            // space or the end (what follows is kept); with no extension, the rest of the line goes with it
            let r = rest as NSString
            if let e = fileExtension.firstMatch(in: rest, range: NSRange(location: 0, length: r.length)) {
                out += root + "/<file>" + r.substring(with: e.range) + reduceUserFiles(r.substring(from: NSMaxRange(e.range)))
            } else {
                out += root + "/<file>"
            }
            last = NSMaxRange(m.range)
        }
        out += ns.substring(from: last)
        return out
    }

    // MARK: - the user's own voices

    /// The voices the user trained or installed from a file (a pack with no address to download it from), then the Phonon
    /// voices they added from a file: named "user voice 1", "user voice 2"… in diagnostics, in the order of their
    /// identifiers.
    public struct UserVoices: Sendable {
        public struct Entry: Sendable {
            public var names: [String]
            public var label: String
            /// The label with what may be said of the voice: its language, quality and size.
            public var detail: String
        }
        public let entries: [Entry]

        public init(packs: [VoicePack], phonon: [PhononAddedVoice] = [], sizes: [String: Int64] = [:]) {
            let mine = packs.filter { $0.dataUrl.isEmpty }.sorted { $0.id < $1.id }
            let voices = mine.enumerated().map { i, p in
                let label = "user voice \(i + 1)"
                var detail = "\(label) (\(p.assumedLanguage), \(p.isPremium ? "premium" : "compact")"
                if let size = sizes[p.id] { detail += ", \(size / 1_000_000) MB" }
                detail += ")"
                // names of one letter would replace parts of other words
                let names = [p.id, p.name, p.name_ar, p.arabicName].filter { $0.count >= 2 }
                return Entry(names: Array(Set(names)).sorted { $0.count > $1.count }, label: label, detail: detail)
            }
            let added = phonon.sorted { $0.id < $1.id }.enumerated().map { i, v in
                let label = "user voice \(mine.count + i + 1)"
                // its id in the app, its end in the system's, and its name
                let names = [v.id, "phonon.\(v.model).\(v.name)", v.name].filter { $0.count >= 2 }
                return Entry(names: names, label: label, detail: "\(label) (\(v.language), Phonon \(v.model))")
            }
            entries = voices + added
        }

        /// The label of a voice known by its name or identifier, if it is one of the user's.
        public func label(for nameOrID: String) -> String? {
            entries.first { $0.names.contains(nameOrID) }.map { $0.detail }
        }

        /// The text with every whole-word mention of the user's voices replaced by their label.
        public func redact(_ text: String) -> String {
            guard !entries.isEmpty else { return text }
            var s = text
            for e in entries {
                for name in e.names where s.contains(name) {
                    s = Self.replaceWord(name, with: e.label, in: s)
                }
            }
            return s
        }

        static func replaceWord(_ word: String, with label: String, in text: String) -> String {
            var out = ""
            var rest = text[...]
            while let r = rest.range(of: word) {
                let before = r.lowerBound > rest.startIndex ? rest[rest.index(before: r.lowerBound)] : nil
                let after = r.upperBound < rest.endIndex ? rest[r.upperBound] : nil
                let isPart = { (c: Character?) in c.map { $0.isLetter || $0.isNumber || $0 == "_" } ?? false }
                if isPart(before) || isPart(after) {
                    out += rest[..<r.upperBound]
                } else {
                    out += rest[..<r.lowerBound] + label
                }
                rest = rest[r.upperBound...]
            }
            return out + rest
        }
    }

    private static let userVoicesLock = NSLock()
    nonisolated(unsafe) private static var cachedUserVoices: (stamp: [Date?], voices: UserVoices)?

    /// The user's voices now (looked at again when the voices folder, or the list of Phonon voices added, changed).
    public static var userVoices: UserVoices {
        let phonon = PhononHost.shared.store
        let stamp = [FasihPaths.shared.packs, phonon.addedListURL].map {
            (try? FileManager.default.attributesOfItem(atPath: $0.path))?[.modificationDate] as? Date
        }
        userVoicesLock.lock()
        defer { userVoicesLock.unlock() }
        if let c = cachedUserVoices, c.stamp == stamp { return c.voices }
        let voices = UserVoices(packs: VoiceLibrary.shared.installedPacks, phonon: phonon.addedVoices())
        cachedUserVoices = (stamp, voices)
        return voices
    }

    /// A voice as diagnostics name it: a built-in, store, catalogue or neural voice by its name or identifier; one of
    /// the user's own as "user voice N (language, quality)".
    public static func voice(_ nameOrID: String?) -> String {
        guard let nameOrID, !nameOrID.isEmpty else { return "-" }
        return userVoices.label(for: nameOrID) ?? nameOrID
    }

    /// A voice pack about to be installed: its identifier when it is published, else "user voice".
    public static func voice(pack: VoicePack) -> String {
        pack.dataUrl.isEmpty ? (userVoices.label(for: pack.id) ?? "user voice (\(pack.assumedLanguage), \(pack.isPremium ? "premium" : "compact"))")
                             : pack.id
    }

    /// The user's voices with their sizes on disk, for a report's header.
    public static func userVoicesWithSizes() -> UserVoices {
        let packs = VoiceLibrary.shared.installedPacks
        var sizes: [String: Int64] = [:]
        for p in packs where p.dataUrl.isEmpty {
            sizes[p.id] = folderSize(FasihPaths.shared.packs.appendingPathComponent(p.id))
        }
        return UserVoices(packs: packs, phonon: PhononHost.shared.store.addedVoices(), sizes: sizes)
    }

    private static func folderSize(_ url: URL) -> Int64 {
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let f as URL in e {
            total += Int64((try? f.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        return total
    }

    // MARK: - errors

    /// An error as diagnostics keep it: its domain and code (and its underlying error's); a Swift error's type and
    /// case, its values redacted. Never its localized description, which names files in the user's language.
    public static func describe(_ error: Error) -> String {
        let ns = error as NSError
        var s = "\(ns.domain) \(ns.code)"
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError {
            s += " (underlying \(underlying.domain) \(underlying.code))"
        }
        // a Swift error: its case says what happened ("damaged(data/units.bin)")
        if !(type(of: error) is NSError.Type) {
            let text = String(describing: error)
            s += ": " + redact(String(text.prefix(300)))
        }
        return s
    }

    /// Why something failed, in a word (downloads): cancelled, offline, server, storage, damaged, or the error.
    public static func failureCategory(_ error: Error) -> String {
        if error is CancellationError { return "cancelled" }
        if let e = error as? URLError {
            switch e.code {
            case .cancelled: return "cancelled"
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff: return "offline"
            case .timedOut, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .badServerResponse: return "server"
            default: return "network (URLError \(e.code.rawValue))"
            }
        }
        let ns = error as NSError
        if (ns.domain == NSCocoaErrorDomain && ns.code == NSFileWriteOutOfSpaceError)
            || (ns.domain == NSPOSIXErrorDomain && ns.code == Int(ENOSPC)) { return "storage" }
        if error is ZipArchive.ZipError { return "damaged (\(describe(error)))" }
        return describe(error)
    }

    // MARK: - the shape of a request

    /// A text by its shape: its length and its share of Arabic, Latin, digits and other characters.
    public static func shape(of text: String) -> String {
        var arabic = 0, latin = 0, digits = 0, spaces = 0, other = 0
        for u in text.unicodeScalars {
            let v = u.value
            if u.properties.numericType == .decimal { digits += 1 }
            else if (0x0600...0x06FF).contains(v) || (0x0750...0x077F).contains(v) || (0x08A0...0x08FF).contains(v)
                        || (0xFB50...0xFDFF).contains(v) || (0xFE70...0xFEFF).contains(v) { arabic += 1 }
            else if (0x41...0x5A).contains(v) || (0x61...0x7A).contains(v) || (0xC0...0x24F).contains(v) && v != 0xD7 && v != 0xF7 { latin += 1 }
            else if u.properties.isWhitespace { spaces += 1 }
            else { other += 1 }
        }
        let counted = arabic + latin + digits + other
        let count = text.count
        guard counted > 0 else { return "\(count) characters (spaces only)" }
        func pct(_ n: Int) -> String { "\(Int((Double(n) * 100 / Double(counted)).rounded()))%" }
        return "\(count) characters: Arabic \(pct(arabic)), Latin \(pct(latin)), digits \(pct(digits)), other \(pct(other))"
    }

    /// A request by its shape, never its text: what `shape(of:)` says of its text, its SSML elements, its marks, the
    /// languages it is marked with (codes only), whether it spells, its pauses and sentences, and its prosody.
    public static func shape(of sequence: SpeechSequence, ssml: String? = nil) -> String {
        var marks = 0, pauses = 0, sentences = 0, prosody = 0
        var spelled = false
        var languages: [String] = []
        func add(_ code: String?) {
            let c = languageCode(code)
            if !languages.contains(c) { languages.append(c) }
        }
        if let l = sequence.language { add(l) }
        for item in sequence.items {
            switch item {
            case .mark: marks += 1
            case .pause: pauses += 1
            case .sentenceBreak: sentences += 1
            case .rate, .pitch, .volume: prosody += 1
            case .characterMode(let on): if on { spelled = true }
            case .language(let l): if let l { add(l) }
            case .text: break
            }
        }
        let text = sequence.sourceText.isEmpty ? sequence.plainText : sequence.sourceText
        if text.trimmingCharacters(in: .whitespacesAndNewlines).count == 1 { spelled = true }
        var s = "text " + shape(of: text)
        if let ssml { s += "; SSML \(elementCount(ssml)) elements" }
        s += ", \(marks) marks, languages \(languages.isEmpty ? "-" : languages.joined(separator: " ")), spelled \(spelled), "
            + "\(pauses) pauses, \(sentences) sentence breaks, \(prosody) prosody changes; "
            + String(format: "rate %.2f, pitch %.2f, volume %.2f", sequence.rate, sequence.pitch, sequence.volume)
        return s
    }

    /// A language tag as it may be logged: a BCP 47 code ("ar-SA"), else "other".
    static func languageCode(_ tag: String?) -> String {
        guard let tag, !tag.isEmpty, tag.count <= 20,
              tag.range(of: "^[A-Za-z]{2,3}(?:[-_][A-Za-z0-9]{1,8})*$", options: .regularExpression) != nil
        else { return "other" }
        return tag
    }

    /// The SSML's elements: its start tags.
    static func elementCount(_ ssml: String) -> Int {
        var n = 0
        var previous: UInt8 = 0
        for b in ssml.utf8 {
            if previous == UInt8(ascii: "<"), (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) { n += 1 }
            previous = b
        }
        return n
    }
}
