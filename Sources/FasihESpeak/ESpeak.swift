import CESpeakNG
import Foundation

/// English text to IPA with eSpeak NG 1.52.0 (Sources/CESpeakNG), for the English neural voices (nipponjo's MixerTTS
/// LJ Speech models read IPA). The same phonemes as upstream Fasih 2.2's neural host on Windows: the same eSpeak NG
/// version and English data (byte for byte), and the same calls (`espeak_TextToPhonemes` clause by clause, joined by
/// one space; see `fasih_espeak_ipa`).
public enum ESpeak {
    /// The eSpeak NG version built in.
    public static let version = "1.52.0"

    /// The IPA of `text` for an eSpeak voice ("en-us", upstream's for every English model; the data holds eSpeak's
    /// English voices), or nil when eSpeak NG cannot start (its data is missing) or does not know the voice.
    /// Empty for a text without words. eSpeak NG drops punctuation (upstream's `ipa_ids` calls it clause by clause to
    /// keep it). The result depends on the text and the voice only: each text is read as a fresh eSpeak NG reads it.
    /// Thread-safe: eSpeak NG has global state, so calls from several threads take turns. The first call starts
    /// eSpeak NG (see `start()`).
    public static func ipa(_ text: String, voice: String = "en-us") -> String? {
        guard start(), let ipa = fasih_espeak_ipa(text, voice) else { return nil }
        defer { free(ipa) }
        return String(cString: ipa)
    }

    /// Separated IPA, or eSpeak names for tone-bearing Mandarin syllables.
    public static func tokens(_ text: String, voice: String, native: Bool = false) -> String? {
        guard start(), let p = fasih_espeak_tokens(text, voice, native ? 1 : 0) else { return nil }
        defer { free(p) }
        return String(cString: p)
    }

    /// Starts eSpeak NG if it has not started (a few milliseconds: it reads its 0.8 MB of data into memory), and tells
    /// whether it is ready. `ipa` calls it; call it ahead to take that time elsewhere.
    @discardableResult
    public static func start() -> Bool { ready }

    private static let ready: Bool = {
        guard let data = dataDirectory else { return false }
        return data.withUnsafeFileSystemRepresentation { $0.map { fasih_espeak_init($0) } ?? 0 } == 1
    }()

    /// The espeak-ng-data folder of FasihESpeak's resources (`Bundle.module`): the module's bundle where an app, an app
    /// extension, a framework or `swift test` has it, as `Bundle.module` looks for it, but nil instead of its
    /// fatalError when the bundle is missing. An app without its own copy finds the one of its extension (PlugIns).
    public static let dataDirectory: URL? = {
        let name = "FasihKit_FasihESpeak.bundle"
        let here = Bundle(for: BundleFinder.self)
        var places: [URL?] = [
            Bundle.main.resourceURL,                        // an app or app extension (macOS: Contents/Resources)
            Bundle.main.bundleURL,                          // iOS apps' and extensions' root; command-line tools
            here.resourceURL,                               // a framework
            here.bundleURL.deletingLastPathComponent(),     // swift test and Xcode's package tests: beside the .xctest
        ]
        if let plugIns = Bundle.main.builtInPlugInsURL,
           let found = try? FileManager.default.contentsOfDirectory(at: plugIns, includingPropertiesForKeys: nil) {
            places += found.filter { $0.pathExtension == "appex" }.map { Bundle(url: $0)?.resourceURL ?? $0 }
        }
        for case let place? in places {
            if let bundle = Bundle(url: place.appendingPathComponent(name)),
               let data = bundle.url(forResource: "espeak-ng-data", withExtension: nil) {
                return data
            }
        }
        return nil
    }()
}

private final class BundleFinder {}
