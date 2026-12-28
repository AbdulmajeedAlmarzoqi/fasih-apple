#if os(macOS)
import FasihKit
import FasihNeural
import FasihPhonon
import SwiftUI

/// The Voice Store on Mac: a row for each engine, as System Settings lists its own, opening a screen with all the engine
/// offers (the toolbar's Back button returns here). The search field finds a language (to open) or a voice (to play and
/// download right there) in every engine.
struct MacVoiceStoreView: View {
    @Environment(VoiceStore.self) private var store
    @State private var search = ""
    @State private var importing: VoiceFileRequest?

    var body: some View {
        let found = StoreSearch(SearchText.normalize(search), in: store)
        Form {
            if found.query.isEmpty {
                Section {
                    // on an Intel Mac the Phonon screen says why it has no voices
                    ForEach(StoreEngine.allCases) { engine in
                        NavigationLink {
                            MacStoreEngineView(engine: engine)
                        } label: {
                            StoreEngineRow(engine: engine, hasUpdates: store.hasUpdates(engine))
                        }
                    }
                }
            } else {
                StoreErrorSection(engines: StoreEngine.allCases)
                MacStoreResults(found: found, search: search)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Voice Store")
        .storeSearchable($search)
        .toolbar {
            ToolbarItem { InstallVoiceFileButton { importing = .any } }
        }
        .installVoiceFile($importing)
        // only a search lists the neural and Phonon models here; their own screens ask for themselves
        .neuralItemDialogs(isActive: !found.query.isEmpty)
        .phononModelDialogs(isActive: !found.query.isEmpty)
        .task {
            // the lists the search looks in, ready before their screens open
            await store.loadIfNeeded(.fasih)
            await store.loadIfNeeded(.rhvoice)
        }
        .task(id: found.query) { await SearchAnnouncement.results(found.count, for: found.query) }
    }
}

/// An engine's own screen in the Voice Store on Mac.
struct MacStoreEngineView: View {
    let engine: StoreEngine
    /// The language to open it at.
    var languageID: String?

    var body: some View {
        switch engine {
        case .fasih, .rhvoice: MacVoicesView(mode: .store(engine), languageID: languageID)
        case .neural: MacNeuralStoreView()
        case .tiny: TinyStoreView()
        case .phonon: MacPhononStoreView()
        }
    }
}

/// What a search finds, engine by engine; a voice is the same row as in its engine's screen.
private struct MacStoreResults: View {
    let found: StoreSearch
    /// The text as typed, for No Results.
    let search: String

    var body: some View {
        if !found.fasihLanguages.isEmpty || !found.packs.isEmpty {
            Section(StoreEngine.fasih.title) {
                ForEach(found.fasihLanguages) { MacStoreLanguageLink(engine: .fasih, group: $0) }
                ForEach(found.packs) { MacStoreResultRow(voice: .pack($0)) }
            }
        }
        if !found.neural.isEmpty {
            Section {
                ForEach(found.neural) { NeuralItemRow(item: $0) }
            } header: {
                Text(StoreEngine.neural.title)
            } footer: {
                Text(NeuralNotes.optional)
            }
        }
        if !found.tiny.isEmpty {
            Section("Tiny-voca Voices") {
                ForEach(found.tiny) { TinyModelRow(item: $0) }
            }
        }
        if !found.phonon.isEmpty {
            Section {
                ForEach(found.phonon) { PhononModelRow(model: $0) }
            } header: {
                Text(StoreEngine.phonon.title)
            } footer: {
                Text(PhononNotes.optional)
            }
        }
        if !found.rhvoiceLanguages.isEmpty || !found.catalog.isEmpty {
            Section(StoreEngine.rhvoice.title) {
                ForEach(found.rhvoiceLanguages) { MacStoreLanguageLink(engine: .rhvoice, group: $0) }
                ForEach(found.catalog) { MacStoreResultRow(voice: .catalog($0.language, $0.voice)) }
            }
        }
        if found.isEmpty {
            ContentUnavailableView.search(text: search)
        }
    }
}

/// A language a search found, opening its engine's screen at it.
private struct MacStoreLanguageLink: View {
    let engine: StoreEngine
    let group: StoreLanguage

    var body: some View {
        NavigationLink {
            MacStoreEngineView(engine: engine, languageID: group.id)
        } label: {
            LanguageRow(name: group.language.displayName, count: group.count)
        }
    }
}

/// A voice a search found, to play and download right there.
private struct MacStoreResultRow: View {
    let voice: MacVoice
    @Environment(AppModel.self) private var model
    @Environment(VoiceStore.self) private var store
    @Environment(Speaker.self) private var speaker

    var body: some View {
        let actions = VoiceActions(model: model, store: store, speaker: speaker)
        // a voice of the store has no details to show and nothing to delete
        MacVoiceRow(voice: voice, actions: actions, onRemove: { _ in }, onInfo: {})
            .contextMenu { MacVoiceMenu(voice: voice, actions: actions, includeSample: true, onRemove: { _ in }) }
    }
}

/// Install a Voice from a File…, in the toolbar.
struct InstallVoiceFileButton: View {
    let action: () -> Void

    var body: some View {
        Button("Install a Voice from a File…", systemImage: "square.and.arrow.down.on.square", action: action)
            .help("Install a voice pack (.zip), official or not, a voice saved as an NVDA add-on, or a Phonon voice (.safetensors)")
    }
}

extension View {
    /// Notes in a bar under a list of voices (a list's section footer is cut to one line on Mac), with a button beside
    /// them if there is one.
    func storeNotes(@ViewBuilder _ notes: () -> some View,
                    @ViewBuilder accessory: () -> some View = { EmptyView() }) -> some View {
        let notes = notes(), accessory = accessory()
        return safeAreaInset(edge: .bottom, spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) { notes }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                accessory
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.bar)
            .overlay(alignment: .top) { Divider() }
        }
        // the window asks a screen for its smallest size, offering it no width: the notes would wrap letter by letter, and
        // their height (over 2,000 points) would push all of the window's content out of it
        .frame(minWidth: 380, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
    }
}
#endif
