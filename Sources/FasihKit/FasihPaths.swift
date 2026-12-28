import Foundation

/// Where Fasih's files are.
///
/// * The bundled data (languages, the bundled voices, the diacritizers' models, the
///   dictionaries) lives in the speech extension's bundle, which VoiceOver loads; the app
///   reads it from its embedded extension.
/// * Everything written (settings, the pronunciation dictionary, downloaded voices, voices
///   rewritten for other quality settings) lives in the App Group container, shared by the
///   app and the extension. These files are written without data protection: VoiceOver
///   starts the extension before the first unlock after a restart, when protected files
///   cannot be read, and a screen reader must speak from the lock screen.
public final class FasihPaths: @unchecked Sendable {
    /// The App Group shared by the app and the extension. On the Mac it is prefixed with the
    /// team identifier (such groups need no provisioning entitlement there).
    #if os(macOS)
    public static let appGroup = "JLNFD3HP3G.com.abdulmajeedalmarzoqi.fasih"
    #else
    public static let appGroup = "group.com.abdulmajeedalmarzoqi.fasih"
    #endif
    public static let extensionName = "FasihSynth.appex"
    public static let shared = FasihPaths()

    /// Whether this process is the speech extension. On iOS its access to the App Group is
    /// read-only: the sandbox denies every write (a folder, its data protection, its backup
    /// flag) and reports each one, so the extension creates and changes nothing there; the app
    /// makes the folders and writes the files.
    public static let isExtension = Bundle.main.bundleURL.pathExtension == "appex"

    /// For tests and command-line tools: the folders to use instead of the bundle's. Setting one takes effect at once,
    /// even after the paths were first read (they were kept from the first read, so a test that set its folder after
    /// another test had read them worked on the real App Group).
    public static var overrideBundleData: URL? { didSet { shared.forgetPaths() } }
    public static var overrideSupport: URL? { didSet { shared.forgetPaths() } }

    /// Whether this process runs tests (XCTest or Swift Testing, under SwiftPM or Xcode): then the user's App Group and
    /// Application Support are never used, even when no test set a folder, so no test can change or delete the voices,
    /// settings or diagnostics of the person running it.
    public static let isRunningTests: Bool = {
        let env = ProcessInfo.processInfo.environment
        return NSClassFromString("XCTestCase") != nil || env["XCTestConfigurationFilePath"] != nil
            || env["XCTestBundlePath"] != nil || ProcessInfo.processInfo.processName == "xctest"
            || ProcessInfo.processInfo.processName.hasSuffix("PackageTests")
    }()

    /// Forgets the folders computed so far: the next read computes them again from the overrides.
    private func forgetPaths() {
        onceLock.lock()
        _resources = nil
        _supportDirectory = nil
        onceLock.unlock()
        subLock.lock()
        subFolders = [:]
        subLock.unlock()
    }

    /// The folder holding FasihData, Models and Text.
    public var resources: URL { once(\._resources, makeResources) }

    // Computed once, under a lock: Swift's `lazy` is not safe when two threads read it first at the same time, as
    // the speech extension's threads do right after it starts. The makers never read one another.
    private let onceLock = NSLock()
    private var _resources: URL?
    private var _hasAppGroup: Bool?
    private var _supportDirectory: URL?

    private func once<T>(_ slot: ReferenceWritableKeyPath<FasihPaths, T?>, _ make: () -> T) -> T {
        onceLock.lock()
        defer { onceLock.unlock() }
        if let v = self[keyPath: slot] { return v }
        let v = make()
        self[keyPath: slot] = v
        return v
    }

    private func makeResources() -> URL {
        if let o = Self.overrideBundleData { return o }
        let main = Bundle.main
        if main.bundleURL.pathExtension == "appex", let r = main.resourceURL { return r }
        if let plugins = main.builtInPlugInsURL,
           let ext = Bundle(url: plugins.appendingPathComponent(Self.extensionName)),
           let r = ext.resourceURL, FileManager.default.fileExists(atPath: r.appendingPathComponent("FasihData").path) {
            return r
        }
        return main.resourceURL ?? main.bundleURL
    }

    public var data: URL { resources.appendingPathComponent("FasihData") }
    public var models: URL { resources.appendingPathComponent("Models") }
    public var text: URL { resources.appendingPathComponent("Text") }

    /// Whether the App Group is available (it is not when an app is re-signed without it).
    public var hasAppGroup: Bool {
        once(\._hasAppGroup) { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Self.appGroup) != nil }
    }

    /// `<group>/Library/Application Support/Fasih`.
    public var supportDirectory: URL { once(\._supportDirectory, makeSupportDirectory) }

    private func makeSupportDirectory() -> URL {
        let fm = FileManager.default
        let base: URL
        if let o = Self.overrideSupport {
            base = o
        } else if Self.isRunningTests {
            // never the real App Group under tests: a folder of this process's own
            base = fm.temporaryDirectory.appendingPathComponent("fasih-tests-default-\(getpid())", isDirectory: true)
        } else if let group = fm.containerURL(forSecurityApplicationGroupIdentifier: Self.appGroup) {
            base = group.appendingPathComponent("Library/Application Support/Fasih", isDirectory: true)
        } else {
            base = (fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory)
                .appendingPathComponent("Fasih", isDirectory: true)
        }
        if !Self.isExtension { createUnprotectedDirectory(base) }
        return base
    }

    /// Voices written for non-default quality settings: one folder per voice.
    public var builtVoices: URL { sub("Voices") }
    /// Fasih voice packs downloaded from its "voices" release, as unpacked.
    public var packs: URL { sub("Packs") }
    /// RHVoice catalogue voices (other languages), as unpacked.
    public var catalogVoices: URL { sub("RHVoice") }
    /// Fasih's language packs (2.2: German, Norwegian, Turkish), one folder per language (`LanguagePacks`).
    public var languagePacks: URL { sub("Languages") }
    /// Neural voices (Fasih 2.2), downloaded and prepared by the app: `NeuralStore(folder:)` of FasihNeural.
    public var neuralVoices: URL { sub("Neural") }
    /// Optional Tiny-voca weights and measured speaker manifests, shared with the speech extension.
    public var tinyVoices: URL { sub("TinyVoca") }
    /// Phonon voices (Fasih 2.23): Core ML bundles installed and compiled by the app, one folder per model, with their
    /// voices' details and calibrations (`PhononStore(folder:)` of FasihPhonon).
    public var phononVoices: URL { sub("Phonon") }
    /// Voice files shared with Fasih on Mac (Share > Fasih), left here by the share extension (App/Share) for the app to
    /// take. The extension makes this path itself: it has none of FasihKit in it.
    public var sharedFiles: URL { sub("Shared") }
    /// A writable folder RHVoice may use as its data path.
    public var engineData: URL { sub("Engine") }
    public var caches: URL { sub("Caches") }

    /// Diagnostics (`DiagnosticsFile`): one file per process kind, written by the app and the speech extension. Unlike
    /// the rest of the container, protected until the first unlock (nothing in it is needed to speak), and kept out of
    /// backups. Made by the app; the extension only writes into the files the app made.
    public lazy var diagnostics: URL = {
        let u = supportDirectory.appendingPathComponent("Diagnostics", isDirectory: true)
        guard !Self.isExtension else { return u }
        let fm = FileManager.default
        if !fm.fileExists(atPath: u.path) { try? fm.createDirectory(at: u, withIntermediateDirectories: true) }
        #if os(iOS)
        try? fm.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: u.path)
        #endif
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var url = u
        try? url.setResourceValues(values)
        return u
    }()

    private let subLock = NSLock()
    private var subFolders: [String: URL] = [:]

    /// A folder of the support directory, made once per process (it was made again, with its
    /// protection and backup flag set again, every time its path was asked for).
    private func sub(_ name: String) -> URL {
        subLock.lock()
        defer { subLock.unlock() }
        if let u = subFolders[name] { return u }
        var u = supportDirectory.appendingPathComponent(name, isDirectory: true)
        if !Self.isExtension {
            createUnprotectedDirectory(u)
            // voices can be downloaded or written again, so they stay out of backups (a premium
            // voice is up to 300 MB once unpacked), as Apple's data storage guidelines ask
            if ["Packs", "Voices", "RHVoice", "Languages", "Neural", "Phonon", "TinyVoca", "Engine", "Caches"].contains(name) {
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try? u.setResourceValues(values)
            }
        }
        subFolders[name] = u
        return u
    }

    public func createUnprotectedDirectory(_ url: URL) {
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            try? fm.createDirectory(at: url, withIntermediateDirectories: true)
        }
        unprotect(url)
    }

    /// Writes a file in one step, readable before the first unlock.
    public func writeUnprotected(_ data: Data, to url: URL) {
        createUnprotectedDirectory(url.deletingLastPathComponent())
        #if os(iOS)
        try? data.write(to: url, options: [.atomic, .noFileProtection])
        #else
        try? data.write(to: url, options: .atomic)
        #endif
        unprotect(url)
    }

    /// Takes data protection off a file or folder (and everything in a folder).
    public func unprotect(_ url: URL, recursive: Bool = false) {
        #if os(iOS)
        let fm = FileManager.default
        try? fm.setAttributes([.protectionKey: FileProtectionType.none], ofItemAtPath: url.path)
        if recursive, let e = fm.enumerator(at: url, includingPropertiesForKeys: nil) {
            for case let u as URL in e {
                try? fm.setAttributes([.protectionKey: FileProtectionType.none], ofItemAtPath: u.path)
            }
        }
        #endif
    }
}
