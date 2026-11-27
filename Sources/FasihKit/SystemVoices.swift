import AVFAudio
import FasihEngine
import Foundation

/// The voices Fasih offers to the system (VoiceOver, Spoken Content, AVSpeechSynthesizer):
/// its Arabic voices. Text in other languages is read inside the same utterance by
/// Fasih's secondary voice (Bdl, Evan, Elise...), as in NVDA.
public enum SystemVoices {
    /// Voice identifiers. The system puts the extension's bundle identifier before them,
    /// so they are matched by suffix.
    public static let prefix = "com.abdulmajeedalmarzoqi.fasih.voice."

    public static func identifier(for voice: FasihVoice) -> String { prefix + voice.id }

    /// The Fasih voice an identifier from a request stands for.
    public static func voice(forIdentifier identifier: String) -> FasihVoice? {
        guard let r = identifier.range(of: prefix, options: .backwards) else { return nil }
        let id = String(identifier[r.upperBound...])
        return VoiceLibrary.shared.arabicVoices.first { $0.id == id }
    }

    /// Arabic as Apple's own Arabic voices are filed (ar-001), plus the regional codes the
    /// system may ask for.
    static let arabic = ["ar-001", "ar", "ar-SA", "ar-AE", "ar-EG", "ar-JO", "ar-KW", "ar-LB", "ar-MA", "ar-QA",
                         "ar-SY", "ar-IQ", "ar-BH", "ar-OM", "ar-YE", "ar-DZ", "ar-TN", "ar-LY", "ar-SD", "ar-PS"]
    static let others = ["en-US", "en-GB", "en-AU", "en-IE", "en-IN", "en-ZA", "en-CA", "en", "fr-FR", "fr-CA", "fr-BE",
                         "fr-CH", "fr"]

    /// The languages Fasih's secondary voices read, besides Arabic: English (Bdl) and French
    /// (Elise), which are always there, and those of the voices installed from the RHVoice
    /// catalog (`engineVoices`). `primary`: one locale per language,
    /// as the system files voices; `supported`: also the regional variants, the bare
    /// languages and the device's own locales of them (such as en-SA).
    static func otherLanguages(engineVoices: [EngineVoice]) -> (primary: [String], supported: [String]) {
        var primary = ["en-US", "fr-FR"]
        var bases: Set<String> = ["en", "fr"]
        for v in engineVoices where !v.isArabic {
            let parts = v.language.split(whereSeparator: { $0 == "_" || $0 == "-" }).map(String.init)
            guard let base = parts.first?.lowercased(), !base.isEmpty, !bases.contains(base) else { continue }
            bases.insert(base)
            primary.append(parts.count > 1 ? "\(base)-\(parts[1].uppercased())" : base)
        }
        var supported = others + primary + bases.sorted()
        for l in Locale.preferredLanguages {
            if let base = l.split(separator: "-").first.map(String.init), bases.contains(base) { supported.append(l) }
        }
        var seen = Set<String>()
        return (primary, supported.filter { seen.insert($0).inserted })
    }

    /// The voices offered to the system. Arabic comes first, so the system files them as
    /// Arabic voices. With "Read Other Languages with Fasih" on, the languages of Fasih's
    /// secondary voices are primary languages too: text entirely in one of them (what is
    /// typed on an English keyboard, a page marked as English) is then left to Fasih, which
    /// reads it with its own voice for that language, instead of going to the system's voice.
    /// (The system switches voices for text whose language is not among a voice's primary
    /// languages; supported languages only cover the other languages inside a phrase.)
    public static func providerVoices(readOtherLanguages: Bool) -> [AVSpeechSynthesisProviderVoice] {
        let ar = Locale.preferredLanguages.first?.hasPrefix("ar") ?? false
        let library = VoiceLibrary.shared
        // the catalog voices' languages come from the engine, loaded (or reloaded) only when
        // there are some: English and French need no engine
        let engineVoices = library.installedCatalogVoices.isEmpty
            ? [] : SynthesisHost.shared.currentEngine(settings: SettingsStore.shared.current)?.voices ?? []
        let foreign: (primary: [String], supported: [String]) =
            readOtherLanguages ? otherLanguages(engineVoices: engineVoices) : ([], [])
        return library.arabicVoices.map { v in
            let name = ar ? "\(v.nameArabic) (فصيح)" : "\(v.name) (Fasih)"
            let p = AVSpeechSynthesisProviderVoice(name: name, identifier: identifier(for: v),
                                                   primaryLanguages: ["ar-001"] + foreign.primary,
                                                   supportedLanguages: arabic + foreign.supported)
            p.gender = v.isFemale ? .female : .male
            p.version = v.version ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
            p.voiceSize = Int64(library.size(of: v))
            return p
        }
    }
}

extension VoiceLibrary {
    /// Bytes on disk for a voice (its model and patches).
    func size(of voice: FasihVoice) -> Int {
        let dir = source(of: voice)
        guard let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total = 0
        for case let u as URL in e {
            total += (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        }
        return total
    }
}
