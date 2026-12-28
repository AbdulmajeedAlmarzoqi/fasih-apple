import FasihEngine
import FasihKit
import FasihNeural
import FasihPhonon
import Foundation

/// A language of the user's voices or of the voice store, as the Voices tab lists them: the
/// user picks a language, then a voice.
struct VoiceLanguage: Hashable, Identifiable {
    /// The ISO 639-1 code ("ar", "en"), or RHVoice's name for a language without one.
    let id: String
    /// The name in the interface's language.
    let displayName: String
    /// What a search finds it by: its name in the interface's language, in Arabic, in English,
    /// in itself, and RHVoice's name for it.
    let searchNames: [String]

    init(code: String?, name: String) {
        guard let code else {
            id = name
            displayName = name
            searchNames = [name]
            return
        }
        id = code
        let names = [Locale.current, Locale(identifier: "ar"), Locale(identifier: "en"), Locale(identifier: code)]
            .compactMap { $0.localizedString(forLanguageCode: code) }
        displayName = names.first ?? name
        searchNames = names + [name]
    }

    func matches(_ query: String) -> Bool { SearchText.matches(query, searchNames) }

    /// Arabic first, Fasih's own language, then by name.
    static func ordered(_ a: VoiceLanguage, _ b: VoiceLanguage) -> Bool {
        if (a.id == "ar") != (b.id == "ar") { return a.id == "ar" }
        return a.displayName.localizedStandardCompare(b.displayName) == .orderedAscending
    }
}

/// The voices the user has in one language: Fasih's (bundled or downloaded), the neural ones (2.2), the Phonon ones (2.23)
/// and RHVoice's.
struct InstalledLanguage: Identifiable {
    let language: VoiceLanguage
    var voices: [FasihVoice] = []
    var neuralVoices: [NeuralVoiceInfo] = []
    var tinyVoices: [TinyVoice] = []
    var phononVoices: [PhononVoiceInfo] = []
    var catalogVoices: [CatalogVoiceInfo] = []
    var id: String { language.id }
    var count: Int { voices.count + neuralVoices.count + tinyVoices.count + phononVoices.count + catalogVoices.count }
}

/// The voices of one engine in one language not on this device yet: Fasih's packs, or RHVoice's voices.
struct StoreLanguage: Identifiable {
    let language: VoiceLanguage
    var packs: [VoicePack] = []
    var catalog: [CatalogGroup] = []
    var id: String { language.id }
    var count: Int { packs.count + catalog.reduce(0) { $0 + $1.voices.count } }
}

/// RHVoice voices of one of its catalogue's languages.
struct CatalogGroup: Identifiable {
    let language: CatalogLanguage
    let voices: [CatalogVoice]
    var id: String { language.id }
}

extension VoiceStore {
    /// The user's voices, by language.
    var installedLanguages: [InstalledLanguage] {
        var groups: [String: InstalledLanguage] = [:]
        for v in voices {
            let l = VoiceLanguage(code: v.language, name: v.language)
            groups[l.id, default: InstalledLanguage(language: l)].voices.append(v)
        }
        // Arabic neural voices with the Arabic voices; the English ones (secondary voices) with the English voices
        for v in neural.voices {
            let l = VoiceLanguage(code: v.language, name: v.language)
            groups[l.id, default: InstalledLanguage(language: l)].neuralVoices.append(v)
        }
        // 2.23: the Arabic Phonon voices with the Arabic voices; the others (secondary voices) under their language
        for v in phonon.voices {
            let l = VoiceLanguage(code: v.language, name: v.language)
            groups[l.id, default: InstalledLanguage(language: l)].phononVoices.append(v)
        }
        for v in tiny.voices {
            let l = VoiceLanguage(code: v.language, name: v.language)
            groups[l.id, default: InstalledLanguage(language: l)].tinyVoices.append(v)
        }
        for c in catalogVoices {
            let l = VoiceLanguage(code: code(of: c), name: c.languageName)
            groups[l.id, default: InstalledLanguage(language: l)].catalogVoices.append(c)
        }
        return groups.values.sorted { VoiceLanguage.ordered($0.language, $1.language) }
    }

    /// The voices of an engine to download, by language: those of Fasih's voice list, or of RHVoice's catalogue once it
    /// is loaded (the neural and Phonon voices are downloaded by model, not by language).
    func storeLanguages(of engine: StoreEngine, includingInstalled: Bool = false) -> [StoreLanguage] {
        var groups: [String: StoreLanguage] = [:]
        switch engine {
        case .fasih:
            for (code, packs) in Dictionary(grouping: includingInstalled ? self.packs : availablePacks, by: \.assumedLanguage) {
                groups[code] = StoreLanguage(language: VoiceLanguage(code: code, name: code), packs: packs)
            }
        case .rhvoice:
            for lang in languages {
                let voices = available(in: lang).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                guard !voices.isEmpty else { continue }
                let l = VoiceLanguage(code: lang.lang2code, name: lang.name)
                groups[l.id, default: StoreLanguage(language: l)].catalog.append(CatalogGroup(language: lang, voices: voices))
            }
        case .neural, .phonon, .tiny:
            break
        }
        return groups.values.sorted { VoiceLanguage.ordered($0.language, $1.language) }
    }

    /// An RHVoice voice's language code: from the catalogue when it is loaded, else from the
    /// language's name.
    func code(of voice: CatalogVoiceInfo) -> String? {
        languages.first { $0.id == voice.languageID }?.lang2code ?? voice.languageCode
    }
}
