import Foundation
import os

/// Detailed diagnostics (Settings > Diagnostics): what the app and the speech extension do, written
/// to the device's unified log so it can be pulled from the device afterwards
/// (`Tools/diagnostics/pull.sh`) without the user doing anything more.
///
/// Messages are written at the notice level, the lowest the system keeps on disk ("Notice:
/// persisted to disk, up to a storage limit"; debug and info messages stay in memory and are
/// gone by the time the log is collected). Their text is public only while detailed diagnostics
/// are on, since it may hold what VoiceOver read: the user turned them on for that, and they turn
/// themselves off after a week (`FasihSettings.diagnosticsDuration`).
///
/// Events that are rare and need no text (memory warnings, the engine failing to load) are always
/// logged, through `always`.
public enum Diagnostics {
    public static let subsystem = "com.abdulmajeedalmarzoqi.fasih"
    static let logger = Logger(subsystem: subsystem, category: "diagnostics")

    /// Whether detailed diagnostics are on (read from the shared settings, which are re-read only
    /// when their file changed). Not for the render thread: read it once per request.
    public static var isOn: Bool { SettingsStore.shared.current.detailedDiagnostics }

    /// A detailed message, written only while detailed diagnostics are on.
    public static func log(_ message: @autoclosure () -> String) {
        guard isOn else { return }
        let text = message()
        logger.notice("\(text, privacy: .public)")
    }

    /// The same, when the caller already knows whether diagnostics are on (the render thread).
    public static func log(if on: Bool, _ message: @autoclosure () -> String) {
        guard on else { return }
        let text = message()
        logger.notice("\(text, privacy: .public)")
    }

    /// An event worth keeping whatever the setting: no user text in it.
    public static func always(_ message: String) {
        logger.notice("\(message, privacy: .public)")
    }

    /// An error, whatever the setting.
    public static func error(_ message: String) {
        logger.error("\(message, privacy: .public)")
    }

    /// The app's version and build, and the system's, for the first line of a process's log.
    public static var versions: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let v = info["CFBundleShortVersionString"] as? String ?? "?"
        let b = info["CFBundleVersion"] as? String ?? "?"
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        return "Fasih \(v) (\(b)), \(os), \(Bundle.main.bundleIdentifier ?? "?") pid \(getpid())"
    }

    /// The settings that change how the engine speaks, in one line.
    public static func settingsSummary(_ s: FasihSettings) -> String {
        "voice \(s.voice), secondary \(s.secondaryVoice ?? "automatic"), diacritizer \(s.diacritizer.rawValue), "
            + "mixed \(s.mixedPriority.rawValue), rate boost \(s.voiceOverRateBoost), pausal \(s.pausalEnding), "
            + "full case \(s.fullCaseEndings), proofreading \(s.proofreading), emojis \(s.readEmojis), trim \(s.trimLeadingSilence), "
            + "reading switches \(readingSwitches(s)), "
            + "quality \(s.engineQuality.stamp.split(whereSeparator: \.isNewline).joined(separator: " "))"
    }

    /// The Arabic reading switches, as one letter each (upper case: on): counted, dates, Hijri, times, currency,
    /// abbreviations, honorifics, phone.
    static func readingSwitches(_ s: FasihSettings) -> String {
        zip("cdhtxaep", [s.countedNouns, s.datesInWords, s.hijriDates, s.timesInWords, s.currencyInWords,
                         s.expandAbbreviations, s.expandHonorifics, s.codesDigitByDigit])
            .map { $1 ? $0.uppercased() : String($0) }.joined()
    }

    /// Text for the log, cut to a length the log keeps whole.
    public static func clip(_ s: String, _ limit: Int = 1500) -> String {
        s.count <= limit ? s : String(s.prefix(limit)) + "… (\(s.count) characters)"
    }

    private static var pressureSource: DispatchSourceMemoryPressure?

    /// Logs the system's memory warnings to this process with its memory then (the warning that
    /// comes before the system ends a process for its memory: "Responding to low-memory warnings").
    public static func watchMemoryPressure(_ onPressure: (@Sendable (DispatchSource.MemoryPressureEvent) -> Void)? = nil) {
        guard pressureSource == nil else { return }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .global(qos: .utility))
        source.setEventHandler { [weak source] in
            guard let event = source?.data else { return }
            always("memory pressure \(event.contains(.critical) ? "critical" : "warning"): \(ProcessMemory.summary)")
            onPressure?(event)
        }
        source.resume()
        pressureSource = source
    }
}
