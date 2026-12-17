import Foundation

/// The diagnostics kept on the device while diagnostics are on: one line per event, in one file per process kind
/// (`app.log`, `extension.log`). Nothing in it is user content (`Diagnostics` redacts every message), and it leaves the
/// device only when the user shares it.
///
/// - The app's file is in the App Group's Diagnostics folder.
/// - The speech extension's: on Mac beside it, in the App Group; on iPhone and iPad in the extension's own Caches, since
///   the sandbox refuses it any write in the App Group (`deny file-write-data`, even into a file the app made). The app
///   asks the extension for its lines through the audio unit's state (`DiagnosticsExchange`).
///
/// A line is `<time, UTC, ISO 8601>\t<process>\t<category>\t<message>`.
///
/// - Writes happen on a utility queue of their own: a caller never waits for the disk.
/// - Each write appends under an exclusive `flock` (several speech extension processes may write at once on Mac),
///   with `O_APPEND`.
/// - A file is capped (`maxBytes`): past the cap it is cut down to its newest `keepBytes`, whole lines, in place.
///   Lines older than `maxAge` are dropped then, whenever the app or the extension starts, and when the file is read.
/// - Deleting empties the files instead of removing them (another process may have one open).
public final class DiagnosticsFile: @unchecked Sendable {
    public enum Process: String, Sendable, CaseIterable {
        case app
        case `extension`
    }

    public static let shared: DiagnosticsFile = {
        #if os(iOS)
        if FasihPaths.isExtension {
            return DiagnosticsFile(folder: extensionFolder, process: .extension, mayCreate: true, files: [.extension])
        }
        // the app's file only: the extension's is in its own container
        return DiagnosticsFile(folder: FasihPaths.shared.diagnostics, process: .app, files: [.app])
        #else
        return DiagnosticsFile(folder: FasihPaths.shared.diagnostics, process: FasihPaths.isExtension ? .extension : .app)
        #endif
    }()

    /// The iOS speech extension's folder: Diagnostics in its own Caches (kept out of backups by the system).
    static var extensionFolder: URL {
        let fm = FileManager.default
        return (fm.urls(for: .cachesDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory)
            .appendingPathComponent("Diagnostics", isDirectory: true)
    }

    public let folder: URL
    public let process: Process
    public let maxBytes: Int
    public let keepBytes: Int
    public let maxAge: TimeInterval
    /// Whether this process may make its file.
    private let mayCreate: Bool
    /// The files this instance prepares, reads and empties.
    public let files: [Process]

    private let queue = DispatchQueue(label: "com.abdulmajeedalmarzoqi.fasih.diagnostics", qos: .utility)
    private var fd: Int32 = -1
    private var openedInode: UInt64 = 0
    /// When opening failed: not tried again before this (the app makes the file when diagnostics are turned on).
    private var retryAfter: Date = .distantPast
    /// After a refusal (the sandbox, or data protection before the first unlock), the wait doubles, up to 10 minutes:
    /// each refused attempt is reported by the system.
    private var refusedWait: TimeInterval = 30
    private var reportedRefusal = false
    private let formatter: Date.ISO8601FormatStyle = .iso8601.year().month().day().time(includingFractionalSeconds: true)
        .timeZone(separator: .omitted)

    /// 2 MB per file at most, cut down to 1 MB; 14 days.
    public init(folder: URL, process: Process, maxBytes: Int = 2_000_000, keepBytes: Int = 1_000_000,
                maxAge: TimeInterval = 14 * 24 * 3600, mayCreate: Bool? = nil, files: [Process] = Process.allCases) {
        self.folder = folder
        self.process = process
        self.files = files
        self.maxBytes = maxBytes
        self.keepBytes = min(keepBytes, maxBytes)
        self.maxAge = maxAge
        #if os(iOS)
        self.mayCreate = mayCreate ?? (process == .app)
        #else
        self.mayCreate = mayCreate ?? true
        #endif
    }

    deinit {
        if fd >= 0 { close(fd) }
    }

    public func url(for process: Process) -> URL { folder.appendingPathComponent(process.rawValue + ".log") }
    private var path: String { url(for: process).path }

    // MARK: - writing

    /// Appends a line, later, on the file's own queue.
    public func append(category: String, message: String, date: Date = Date()) {
        queue.async { self.write(self.line(category: category, message: message, date: date)) }
    }

    /// Appends a line now (tests, and the last line before a process ends).
    public func appendNow(category: String, message: String, date: Date = Date()) {
        queue.sync { self.write(self.line(category: category, message: message, date: date)) }
    }

    /// Waits for the lines asked for so far to be written.
    public func flush() { queue.sync {} }

    func line(category: String, message: String, date: Date) -> String {
        let clean = String(message.prefix(4000).map { $0 == "\n" || $0 == "\r" || $0 == "\t" || $0 == "\0" ? " " : $0 })
        return "\(date.formatted(formatter))\t\(process.rawValue)\t\(category)\t\(clean)\n"
    }

    private func write(_ line: String) {
        guard openIfNeeded() else { return }
        flock(fd, LOCK_EX)
        defer { flock(fd, LOCK_UN) }
        var st = stat()
        if fstat(fd, &st) == 0, Int(st.st_size) + line.utf8.count > maxBytes {
            compact(fd, keeping: keepBytes)
        }
        var line = line
        _ = line.withUTF8 { Darwin.write(fd, $0.baseAddress, $0.count) }
    }

    /// Opens this process's file, again when it was replaced or removed since (another process, or Delete
    /// Diagnostics on an older version).
    private func openIfNeeded() -> Bool {
        var st = stat()
        let exists = stat(path, &st) == 0
        if fd >= 0 {
            if exists && UInt64(st.st_ino) == openedInode { return true }
            close(fd)
            fd = -1
        }
        guard Date() >= retryAfter else { return false }
        if !exists && !mayCreate {
            retryAfter = Date().addingTimeInterval(30)
            return false
        }
        if mayCreate { prepareFolder() }
        // read too: a file past its cap is cut down in place
        let flags = O_RDWR | O_APPEND | O_CLOEXEC | (mayCreate ? O_CREAT : 0)
        let f = open(path, flags, 0o600)
        guard f >= 0 else {
            let error = errno
            if error == EPERM || error == EACCES {
                retryAfter = Date().addingTimeInterval(refusedWait)
                refusedWait = min(refusedWait * 2, 600)
                if !reportedRefusal {
                    reportedRefusal = true
                    Diagnostics.always(.system, "diagnostics file not writable by the \(process.rawValue) (errno \(error)); "
                        + "its events are in the system log only")
                }
            } else {
                retryAfter = Date().addingTimeInterval(30)
            }
            return false
        }
        refusedWait = 30
        var opened = stat()
        fstat(f, &opened)
        fd = f
        openedInode = UInt64(opened.st_ino)
        return true
    }

    private func prepareFolder() {
        let fm = FileManager.default
        if !fm.fileExists(atPath: folder.path) {
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    // MARK: - keeping it small

    /// Cuts an open file down to its newest `bytes` (whole lines, none older than `maxAge`); the caller holds its lock.
    private func compact(_ fd: Int32, keeping bytes: Int, now: Date = Date()) {
        guard let data = readAll(fd) else { return }
        let kept = trimmed(data, keeping: bytes, now: now)
        guard kept.count != data.count else { return }
        ftruncate(fd, 0)
        _ = kept.withUnsafeBytes { Darwin.pwrite(fd, $0.baseAddress, kept.count, 0) }
    }

    /// The newest lines of `data` within `bytes`, starting at a line, without those older than `maxAge`.
    func trimmed(_ data: Data, keeping bytes: Int, now: Date) -> Data {
        var start = data.startIndex
        if data.count > bytes {
            start = data.index(data.endIndex, offsetBy: -bytes)
            // the first whole line from there
            if start > data.startIndex, data[data.index(before: start)] != 0x0A {
                if let nl = data[start...].firstIndex(of: 0x0A) { start = data.index(after: nl) } else { start = data.endIndex }
            }
        }
        // lines too old: the file is in time order, so they are at its start
        let oldest = now.addingTimeInterval(-maxAge)
        while start < data.endIndex {
            let end = data[start...].firstIndex(of: 0x0A) ?? data.endIndex
            if let date = Self.date(ofLine: data[start..<end]), date >= oldest { break }
            start = end < data.endIndex ? data.index(after: end) : end
        }
        return Data(data[start...])
    }

    private func readAll(_ fd: Int32) -> Data? {
        var st = stat()
        guard fstat(fd, &st) == 0 else { return nil }
        let size = Int(st.st_size)
        var data = Data(count: size)
        let n = data.withUnsafeMutableBytes { pread(fd, $0.baseAddress, size, 0) }
        guard n >= 0 else { return nil }
        if n < size { data.removeSubrange(n...) }
        return data
    }

    /// The time a line starts with.
    static func date(ofLine line: Data) -> Date? {
        guard let tab = line.firstIndex(of: 0x09), let s = String(data: line[line.startIndex..<tab], encoding: .utf8) else { return nil }
        return try? Date(s, strategy: Date.ISO8601FormatStyle.iso8601.year().month().day()
            .time(includingFractionalSeconds: true).timeZone(separator: .omitted))
    }

    // MARK: - the app's side

    /// When the app or the extension starts, and when diagnostics are turned on: drops lines past `maxAge` from the
    /// files, and (`create`) makes the folder and the files.
    public func prepare(create: Bool = true, now: Date = Date()) {
        queue.sync {
            if create { prepareFolder() }
            for p in files {
                let f = open(url(for: p).path, O_RDWR | O_CLOEXEC | (create ? O_CREAT : 0), 0o600)
                guard f >= 0 else { continue }
                flock(f, LOCK_EX)
                if needsCompacting(f, now: now) { compact(f, keeping: maxBytes, now: now) }
                flock(f, LOCK_UN)
                close(f)
            }
        }
    }

    /// Whether a file is past its cap, or starts with a line past `maxAge` (read from its first bytes only).
    private func needsCompacting(_ fd: Int32, now: Date) -> Bool {
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_size > 0 else { return false }
        if Int(st.st_size) > maxBytes { return true }
        var head = Data(count: 64)
        let n = head.withUnsafeMutableBytes { pread(fd, $0.baseAddress, 64, 0) }
        guard n > 0 else { return false }
        guard let date = Self.date(ofLine: head.prefix(n)) else { return true }
        return date < now.addingTimeInterval(-maxAge)
    }

    /// Every line kept in the files, in time order (lines past `maxAge` left out).
    public func lines(now: Date = Date()) -> [String] {
        queue.sync {
            var lists: [[String]] = []
            for p in files {
                let f = open(url(for: p).path, O_RDONLY | O_CLOEXEC)
                guard f >= 0 else { continue }
                flock(f, LOCK_SH)
                let data = readAll(f)
                flock(f, LOCK_UN)
                close(f)
                guard let data else { continue }
                lists.append(data.split(separator: 0x0A, omittingEmptySubsequences: true)
                    .compactMap { String(data: Data($0), encoding: .utf8) })
            }
            return Self.merge(lists, since: now.addingTimeInterval(-maxAge))
        }
    }

    /// Lines of several files (or of the iOS speech extension's reply) in time order: lines of the same time keep their
    /// order; lines without a time, or older than `since`, are left out.
    public static func merge(_ lists: [[String]], since: Date = .distantPast) -> [String] {
        var all: [(Date, Int, String)] = []
        for list in lists {
            for line in list {
                guard let date = date(ofLine: Data(line.utf8)), date >= since else { continue }
                all.append((date, all.count, line))
            }
        }
        return all.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.2)
    }

    /// Empties the files (they stay: another process may have one open).
    public func clear() {
        queue.sync {
            for p in files {
                let f = open(url(for: p).path, O_WRONLY | O_CLOEXEC)
                guard f >= 0 else { continue }
                flock(f, LOCK_EX)
                ftruncate(f, 0)
                flock(f, LOCK_UN)
                close(f)
            }
        }
    }

    /// The size of the files, in bytes.
    public var size: Int {
        files.reduce(0) { total, p in
            total + ((try? FileManager.default.attributesOfItem(atPath: url(for: p).path)[.size] as? Int) ?? 0)
        }
    }
}

extension Diagnostics {
    /// What Share Diagnostics sends and View Diagnostics shows: a header (versions, device model, languages, settings,
    /// voices), then every line kept, oldest first. English, for whoever reads it to find the problem.
    /// `notes`: what the report could not include, such as the speech extension's events when it could not be asked.
    public static func report(lines: [String], appLanguage: String, deviceLanguage: String, now: Date = Date(),
                              settings: FasihSettings = SettingsStore.shared.current, notes: [String] = []) -> String {
        let time = Date.ISO8601FormatStyle.iso8601
        var header = [
            "Fasih Diagnostics",
            "Created: \(now.formatted(time))",
            "App: Fasih \(appVersion) (\(appBuild)), language \(languageCode(baseLanguage(appLanguage)))",
            "Device: \(modelIdentifier), \(systemVersion), language \(languageCode(baseLanguage(deviceLanguage)))",
            "Diagnostics: \(settings.detailedDiagnostics ? "on" : "off"), \(lines.count) events",
            "Settings: \(settingsSummary(settings))",
            "Voices: \(voicesSummary(userVoices: userVoicesWithSizes()))",
        ]
        header += notes
        header = header.map { redact($0) }
        header.append("This file has no text that Fasih read, no file names and no personal information. "
                      + "Times are UTC. Lines: time, process, category, event.")
        return (header + ["", String(repeating: "-", count: 40)] + lines).joined(separator: "\n") + "\n"
    }

    /// A language without its region or script ("ar-SA" → "ar"): the region says where someone is.
    static func baseLanguage(_ tag: String) -> String { String(tag.prefix { $0 != "-" && $0 != "_" }) }
}

/// The iOS app asking its speech extension for the extension's diagnostics, through the audio unit's state: the app
/// makes an instance of the extension's unit (out of process), sets its `fullState` with a request, and reads
/// `fullState` back with the answer. Only that instance answers, for a few seconds after the request; every other host
/// gets the unit's own state.
public enum DiagnosticsExchange {
    public static let requestKey = "fasih.diagnostics.request"
    public static let replyKey = "fasih.diagnostics"

    public enum Request: String, Sendable {
        /// The extension's lines.
        case read
        /// Empty the extension's file.
        case delete
    }

    /// A state carrying a request: the unit's own state (its type, subtype, manufacturer...) with the request added.
    public static func state(_ base: [String: Any]?, asking request: Request) -> [String: Any] {
        var state = base ?? [:]
        state[requestKey] = request.rawValue
        state.removeValue(forKey: replyKey)
        return state
    }

    /// The request a state carries, if any.
    public static func request(in state: [String: Any]?) -> Request? {
        (state?[requestKey] as? String).flatMap(Request.init(rawValue:))
    }

    /// The answer: the unit's own state with the extension's lines (empty after `delete`) as one text.
    public static func reply(_ base: [String: Any]?, lines: [String]) -> [String: Any] {
        var state = base ?? [:]
        state.removeValue(forKey: requestKey)
        state[replyKey] = lines.joined(separator: "\n")
        return state
    }

    /// The lines of an answer; nil when the state is not one.
    public static func lines(in state: [String: Any]?) -> [String]? {
        guard let text = state?[replyKey] as? String else { return nil }
        return text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
    }
}
