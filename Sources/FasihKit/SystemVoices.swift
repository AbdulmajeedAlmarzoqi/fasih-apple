import AVFAudio
import FasihEngine
import Foundation

/// The voices Fasih offers to the system (VoiceOver, Spoken Content, AVSpeechSynthesizer):
/// its Arabic voices. Text in other languages that reaches them is read inside the same
/// utterance by Fasih's secondary voice (Bdl, Evan, Elise...), as in NVDA.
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

    /// The language Fasih's voices are filed under: Arabic (World), as Apple's own Arabic
    /// voices are (Maged, Laila, Mariam, Tarik). A voice's language is a BCP 47 code whose
    /// region is its variety, and the system lists voices under it.
    static let primary = "ar-001"

    /// Arabic in every variety the system may ask for, read without switching voice.
    static let arabic = ["ar-001", "ar", "ar-SA", "ar-AE", "ar-EG", "ar-JO", "ar-KW", "ar-LB", "ar-MA", "ar-QA",
                         "ar-SY", "ar-IQ", "ar-BH", "ar-OM", "ar-YE", "ar-DZ", "ar-TN", "ar-LY", "ar-SD", "ar-PS"]

    /// The voices offered to the system, as Arabic voices only. Who reads the other languages
    /// is then VoiceOver's choice (its Detect Languages setting), as Apple intends: with it on,
    /// VoiceOver gives English, French... to its own voice for that language; with it off,
    /// everything comes to Fasih, whose engine reads those languages with its own voices
    /// (Bdl, Elise, the catalog voices). A language a voice lists is one the system does not
    /// switch away from (`supportedLanguages`: "without the need to switch voice"), so listing
    /// others would keep VoiceOver's Detect Languages from working.
    public static func providerVoices() -> [AVSpeechSynthesisProviderVoice] {
        let ar = Locale.preferredLanguages.first?.hasPrefix("ar") ?? false
        let library = VoiceLibrary.shared
        return library.arabicVoices.map { v in
            let name = ar ? "\(v.nameArabic) (فصيح)" : "\(v.name) (Fasih)"
            let p = AVSpeechSynthesisProviderVoice(name: name, identifier: identifier(for: v),
                                                   primaryLanguages: [primary], supportedLanguages: arabic)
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
