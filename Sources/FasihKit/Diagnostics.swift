import FasihEngine
import FasihNeural
import Foundation
import os

/// Diagnostics (Settings > Diagnostics): what the app and the speech extension do, kept to find a problem precisely
/// without revealing who the user is or what Fasih read.
///
/// While diagnostics are on, each event goes to a file on the device (`DiagnosticsFile`, which the user can view,
/// share and delete in Settings) and to the device's unified log (`Tools/diagnostics/pull.sh`), at the notice level,
/// the lowest the system keeps on disk. Events that are rare (the extension starting, memory warnings, the engine
/// failing to load, errors) always go to the unified log.
///
/// Every message passes through `redact` first, and the callers log the shape of things instead of their content:
///
/// - Never logged: text that is read, diacritized or converted, SSML, dictionary entries, document and file names,
///   paths outside Fasih's own folders, the names of voices the user trained or installed from a file ("user voice 1"
///   instead), Apple Account or iCloud identifiers, the device's name, any persistent identifier, network addresses.
/// - Logged: versions, the device model ("iPhone16,2"), the app's language, the process, memory, timings,
///   cancellations, errors (their domain and code), built-in and store voice identifiers, the settings, engine events,
///   downloads (the item, its size, how it ended), and a request's shape: its length, its share of Arabic, Latin,
///   digits and other characters, its SSML elements, marks and languages, spelling, rate, pitch and volume.
public enum Diagnostics {
    public static let subsystem = "com.abdulmajeedalmarzoqi.fasih"

    /// What an event is about: the unified log's category and the file's.
    public enum Category: String, Sendable, CaseIterable {
        case general, app, speech, engine, voices, downloads, memory, system, convert, sync
    }

    private static let loggers: [Category: Logger] = Dictionary(uniqueKeysWithValues: Category.allCases.map {
        ($0, Logger(subsystem: subsystem, category: $0.rawValue))
    })

    /// Whether diagnostics are on (read from the shared settings, which are re-read only when their file changed).
    /// Not for the render thread: read it once per request.
    public static var isOn: Bool { SettingsStore.shared.current.detailedDiagnostics }

    // MARK: - logging

    /// An event, kept only while diagnostics are on.
    public static func log(_ message: @autoclosure () -> String) {
        guard isOn else { return }
        write(.general, message(), level: .default, toFile: true)
    }

    public static func log(_ category: Category, _ message: @autoclosure () -> String) {
        guard isOn else { return }
        write(category, message(), level: .default, toFile: true)
    }

    /// The same, when the caller already knows whether diagnostics are on (a request, read once).
    public static func log(if on: Bool, _ message: @autoclosure () -> String) {
        guard on else { return }
        write(.general, message(), level: .default, toFile: true)
    }

    public static func log(if on: Bool, _ category: Category, _ message: @autoclosure () -> String) {
        guard on else { return }
        write(category, message(), level: .default, toFile: true)
    }

    /// A rare event, in the unified log whatever the setting (and in the file while diagnostics are on).
    public static func always(_ message: String) { always(.general, message) }

    public static func always(_ category: Category, _ message: String) {
        write(category, message, level: .default, toFile: isOn)
    }

    /// An error, whatever the setting.
    public static func error(_ message: String) { error(.general, message) }

    public static func error(_ category: Category, _ message: String) {
        write(category, "error: " + message, level: .error, toFile: isOn)
    }

    private static func write(_ category: Category, _ message: String, level: OSLogType, toFile: Bool) {
        let text = redact(message)
        loggers[category]?.log(level: level, "\(text, privacy: .public)")
        if toFile { DiagnosticsFile.shared.append(category: category.rawValue, message: text) }
    }

    // MARK: - what is said

    /// The app's version and build, the system's, the device model and the process, for the first line of a process.
    public static var versions: String {
        "Fasih \(appVersion) (\(appBuild)), \(systemVersion), \(modelIdentifier), "
            + "\(FasihPaths.isExtension ? "speech extension" : "app") pid \(getpid())"
    }

    public static var appVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?" }
    public static var appBuild: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?" }

    /// "iOS 27.3 (26D62)", "macOS 27.3 (26C62)".
    public static var systemVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        #if os(macOS)
        let name = "macOS"
        #else
        let name = ProcessInfo.processInfo.isiOSAppOnMac ? "iOS app on macOS" : "iOS"
        #endif
        // the system's build, as "Version 27.3 (Build 24D60)" gives it (in Simulator, the simulated system's)
        let text = ProcessInfo.processInfo.operatingSystemVersionString
        let build = text.range(of: "(?<=Build )[A-Za-z0-9]+", options: .regularExpression).map { " (\(text[$0]))" } ?? ""
        return "\(name) \(v.majorVersion).\(v.minorVersion)" + (v.patchVersion > 0 ? ".\(v.patchVersion)" : "") + build
    }

    /// The hardware model, such as "iPhone16,2" or "Mac15,9" (in Simulator, the simulated model): no name, no serial.
    public static var modelIdentifier: String {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return simulated + " (Simulator)" }
        #if os(macOS)
        return sysctlString("hw.model") ?? "Mac"
        #else
        var system = utsname()
        uname(&system)
        return withUnsafeBytes(of: system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        #endif
    }

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// The settings that change how the engine speaks, in one line (a voice the user made is "user voice N").
    public static func settingsSummary(_ s: FasihSettings) -> String {
        "voice \(voice(s.voice)), secondary \(s.secondaryVoice.map { voice($0) } ?? "automatic"), diacritizer \(s.diacritizer.rawValue), "
            + "mixed \(s.mixedPriority.rawValue), rate boost \(s.voiceOverRateBoost), pausal \(s.pausalEnding), "
            + "full case \(s.fullCaseEndings), proofreading \(s.proofreading), emojis \(s.readEmojis), trim \(s.trimLeadingSilence), "
            + "reading switches \(readingSwitches(s)), app rate \(s.rate) pitch \(s.pitch) volume \(s.volume) boost \(s.rateBoost), "
            + "vocoder \(s.neuralVocoder ?? "automatic"), neural noise reduction \(s.neuralNoiseReduction) "
            + "fastest pace \(s.neuralSound.maximumPace) wait \(s.neuralWaitBeforeSpeaking), "
            + "Phonon own diacritics \(s.phononOwnDiacritics) final vowels \(s.phononFinalVowels) variation \(s.phononVariation) "
            + "wait \(s.phononWaitBeforeSpeaking), "
            + "quality \(s.engineQuality.stamp.split(whereSeparator: \.isNewline).joined(separator: " "))"
    }

    /// The Arabic reading switches, as one letter each (upper case: on): counted, dates, Hijri, times, currency,
    /// abbreviations, honorifics, phone.
    static func readingSwitches(_ s: FasihSettings) -> String {
        zip("cdhtxaep", [s.countedNouns, s.datesInWords, s.hijriDates, s.timesInWords, s.currencyInWords,
                         s.expandAbbreviations, s.expandHonorifics, s.codesDigitByDigit])
            .map { $1 ? $0.uppercased() : String($0) }.joined()
    }

    /// The voices installed, by kind: built-in and published ones by identifier and version, the user's own as
    /// "user voice N" with their language, quality and size; the number of dictionary entries.
    public static func voicesSummary(userVoices mine: UserVoices? = nil) -> String {
        let library = VoiceLibrary.shared
        let packs = library.installedPacks
        let store = packs.filter { !$0.dataUrl.isEmpty }.map { "\($0.id) \($0.version)" }
        let user = (mine ?? userVoices).entries.map(\.detail)
        let catalog = library.installedCatalogVoices.map { "\($0.languageID)-\($0.voiceID) \($0.version)" }
        let neural = NeuralHost.shared.store.installedItems.map(\.id)
        let phonon = PhononHost.shared.store.installedModels().map {
            "\($0.key) \($0.built)\($0.isCompiled ? "" : " (not compiled)")\($0.added.isEmpty ? "" : " +\($0.added.count) added")"
        }
        let languages = LanguagePacks.installed.map { "\($0.id) \($0.version)" }
        func list(_ a: [String]) -> String { a.isEmpty ? "none" : a.joined(separator: ", ") }
        let networks = packs.filter(\.isPremium).sorted { $0.id < $1.id }.map { p in
            let data = FasihPaths.shared.packs.appendingPathComponent(p.id).appendingPathComponent("data")
            return voice(pack: p) + " " + network(on: JoinNetwork.isEnabled(in: data), present: JoinNetwork.isPresent(in: data),
                                                  header: JoinNetwork.header(in: data))
        }
        return "built-in \(list(library.bundledVoices.map(\.id))); store \(list(store)); user \(list(user)); "
            + "catalog \(list(catalog)); neural \(list(neural)); Phonon \(list(phonon)); languages \(list(languages)); "
            + "voice networks \(list(networks)); dictionary \(PronunciationDictionary.shared.entries.count) entries"
    }

    /// A premium voice's network (Voice Details), as the engine will take it: its switch, and its file from its header
    /// (the version and the held-out accuracies; whether it fits the voice's recordings needs the voice loaded, which
    /// the engine checks when it loads it). "on, learned 95.2% (57.6% without)", "on, learned by an earlier Fasih
    /// (version 1), not used", "off, not learned".
    public static func network(on: Bool, present: Bool, header: JoinNetwork.Header?) -> String {
        let file: String
        if !present {
            file = "not learned"
        } else if let h = header, h.isCurrent {
            file = String(format: "learned %.1f%% (%.1f%% without)", 100 * h.accuracy.network, 100 * h.accuracy.plain)
        } else if let h = header {
            file = "learned by \(h.version < JoinNetwork.version ? "an earlier" : "another") Fasih (version \(h.version)), not used"
        } else {
            file = "damaged, not used"
        }
        return (on ? "on, " : "off, ") + file
    }

    // MARK: - memory

    private static var pressureSource: DispatchSourceMemoryPressure?

    /// Logs the system's memory warnings to this process with its memory then (the warning that
    /// comes before the system ends a process for its memory: "Responding to low-memory warnings").
    public static func watchMemoryPressure(_ onPressure: (@Sendable (DispatchSource.MemoryPressureEvent) -> Void)? = nil) {
        guard pressureSource == nil else { return }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .global(qos: .utility))
        source.setEventHandler { [weak source] in
            guard let event = source?.data else { return }
            always(.memory, "memory pressure \(event.contains(.critical) ? "critical" : "warning"): \(ProcessMemory.summary)")
            onPressure?(event)
        }
        source.resume()
        pressureSource = source
    }
}
