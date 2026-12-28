import FasihKit
import FasihNeural
import FasihPhonon
import SwiftUI

/// The engines of the Voice Store. Each has a screen of its own with all it offers: the languages of Fasih's voices, the
/// neural voices with their vocoders, the Phonon voices, and the languages of RHVoice's.
enum StoreEngine: String, CaseIterable, Identifiable {
    case fasih, neural, phonon, tiny, rhvoice
    var id: String { rawValue }

    /// Product names stay as their makers write them in every language: Phonon, MixerTTS, RHVoice.
    var title: LocalizedStringKey {
        switch self {
        case .fasih: "Fasih Voices"
        case .neural: "Neural Voices"
        case .tiny: "Tiny-voca Voices"
        case .phonon: "Phonon Voices"
        case .rhvoice: "RHVoice Voices"
        }
    }

    /// What it offers, under its name.
    var summary: LocalizedStringKey {
        switch self {
        case .fasih: "Premium and compact voices"
        case .neural: "MixerTTS, FastPitch, and vocoders"
        case .tiny: "Small models, dialects, and bilingual voices"
        case .phonon: "By Gradium, in Arabic and more"
        case .rhvoice: "Voices in many languages"
        }
    }

    var symbol: String {
        switch self {
        case .fasih: "person.wave.2.fill"
        case .neural: "point.3.connected.trianglepath.dotted"
        case .tiny: "waveform.badge.mic"
        case .phonon: "waveform"
        case .rhvoice: "globe"
        }
    }

    /// The engines whose voices are listed by language, then by voice.
    var hasLanguages: Bool { self == .fasih || self == .rhvoice }
}

/// What a search of the Voice Store finds in each engine: languages (to open), and voices or models (to play and
/// download right there).
struct StoreSearch {
    struct CatalogResult: Identifiable {
        let language: CatalogLanguage
        let voice: CatalogVoice
        var id: String { "\(language.id)-\(voice.id)" }
    }

    let query: String
    private(set) var fasihLanguages: [StoreLanguage] = []
    private(set) var packs: [VoicePack] = []
    private(set) var neural: [NeuralItem] = []
    private(set) var tiny: [TinyCatalogModel] = []
    private(set) var phonon: [PhononCatalogModel] = []
    private(set) var rhvoiceLanguages: [StoreLanguage] = []
    private(set) var catalog: [CatalogResult] = []

    /// `query` is normalized (`SearchText`); an empty one finds nothing.
    @MainActor
    init(_ query: String, in store: VoiceStore, engines: [StoreEngine] = StoreEngine.allCases) {
        self.query = query
        guard !query.isEmpty else { return }
        if engines.contains(.fasih) {
            let groups = store.storeLanguages(of: .fasih)
            fasihLanguages = groups.filter { $0.language.matches(query) }
            packs = groups.flatMap(\.packs).filter { SearchText.matches(query, $0.name, $0.arabicName) }
        }
        if engines.contains(.neural) {
            neural = NeuralCatalog.items.filter { $0.matches(query) }
        }
        if engines.contains(.phonon), PhononModel.isSupported {
            phonon = PhononCatalogModel.allByTitle.filter { $0.matches(query) }
        }
        if engines.contains(.tiny) { tiny = store.tiny.models.filter { $0.matchesTiny(query) } }
        if engines.contains(.rhvoice) {
            let groups = store.storeLanguages(of: .rhvoice)
            rhvoiceLanguages = groups.filter { $0.language.matches(query) }
            catalog = groups.flatMap { $0.catalogVoices(matching: query) }
        }
    }

    var count: Int {
        fasihLanguages.count + packs.count + neural.count + tiny.count + phonon.count + rhvoiceLanguages.count + catalog.count
    }
    var isEmpty: Bool { count == 0 }
}

extension StoreLanguage {
    /// Its RHVoice voices whose name matches (all of them, with an empty query).
    func catalogVoices(matching query: String) -> [StoreSearch.CatalogResult] {
        catalog.flatMap { group in
            group.voices.filter { SearchText.matches(query, $0.name) }.map { StoreSearch.CatalogResult(language: group.language, voice: $0) }
        }
    }
}

extension VoiceStore {
    /// Why an engine's list couldn't be loaded, or is not the latest.
    func error(of engine: StoreEngine) -> String? {
        switch engine {
        case .fasih: catalogError
        case .rhvoice: rhvoiceError
        case .neural, .phonon, .tiny: nil   // their catalogues come with the app
        }
    }

    /// Whether an engine's list is still on its way.
    func isLoading(_ engine: StoreEngine) -> Bool {
        switch engine {
        case .fasih: !catalogLoaded
        case .rhvoice: languages.isEmpty && rhvoiceError == nil
        case .neural, .phonon, .tiny: false
        }
    }

    /// Loads an engine's list again.
    func load(_ engine: StoreEngine) async {
        switch engine {
        case .fasih: await loadFasihCatalog()
        case .rhvoice: await loadRHVoiceCatalog()
        case .neural, .phonon, .tiny: break
        }
    }

    /// Loads an engine's list the first time it is needed.
    func loadIfNeeded(_ engine: StoreEngine) async {
        switch engine {
        case .fasih: if !catalogLoaded { await loadFasihCatalog() }
        case .rhvoice: if languages.isEmpty { await loadRHVoiceCatalog() }
        case .neural, .phonon, .tiny: break
        }
    }

    /// Whether voices of an engine already on this device have a newer version in the store (Fasih's own are updated
    /// from Voices, which says so).
    func hasUpdates(_ engine: StoreEngine) -> Bool {
        (engine == .fasih && !updatesAvailable.isEmpty)
            || (engine == .phonon && PhononCatalog.models.contains { phonon.hasUpdate($0) })
    }
}
