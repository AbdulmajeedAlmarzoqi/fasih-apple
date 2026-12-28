import FasihEngine
import FasihKit
import FasihNeural
import SwiftUI

/// The Voice Store (iPhone and iPad): a row for each engine, as Settings lists its own, opening a screen with all the
/// engine offers. The search field finds a language (to open) or a voice (to play and download right there) in every
/// engine, by its name in English or Arabic, with or without diacritics. A downloaded voice leaves the store for the
/// user's voices.
struct VoiceStoreView: View {
    @Environment(VoiceStore.self) private var store
    @State private var search = ""

    var body: some View {
        let found = StoreSearch(SearchText.normalize(search), in: store)
        List {
            if found.query.isEmpty {
                Section {
                    ForEach(StoreEngine.allCases) { engine in
                        if engine != .phonon || store.phonon.isSupported {
                            NavigationLink {
                                StoreEngineView(engine: engine)
                            } label: {
                                StoreEngineRow(engine: engine, hasUpdates: store.hasUpdates(engine))
                            }
                        }
                    }
                }
            } else {
                StoreErrorSection(engines: StoreEngine.allCases)
                StoreResults(found: found, search: search)
            }
        }
        // only a search lists the neural and Phonon models here; their own screens ask for themselves
        .neuralItemDialogs(isActive: !found.query.isEmpty)
        .phononModelDialogs(isActive: !found.query.isEmpty)
        .storeSearchable($search)
        .navigationTitle("Voice Store")
        .refreshable { await store.loadCatalogs() }
        .task {
            // the lists the search looks in, ready before their screens open
            await store.loadIfNeeded(.fasih)
            await store.loadIfNeeded(.rhvoice)
        }
        .task(id: found.query) { await SearchAnnouncement.results(found.count, for: found.query) }
    }
}

/// An engine in the Voice Store: its icon, its name and what it offers.
struct StoreEngineRow: View {
    let engine: StoreEngine
    let hasUpdates: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 14) {
            // the text across the whole row at the accessibility sizes
            if !typeSize.isAccessibilitySize {
                Image(systemName: engine.symbol)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(LinearGradient(colors: [.fasihAccent, .fasihDeep], startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: .rect(cornerRadius: 9))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(engine.title)
                Text(engine.summary).font(.subheadline).foregroundStyle(.fasihSecondary)
                if hasUpdates {
                    Text("Update Available").font(.caption.weight(.semibold)).foregroundStyle(Color.fasihAccent)
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

/// An engine's own screen in the Voice Store (iPhone and iPad).
struct StoreEngineView: View {
    let engine: StoreEngine

    var body: some View {
        switch engine {
        case .fasih, .rhvoice: StoreLanguagesView(engine: engine)
        case .neural: NeuralStoreView()
        case .tiny: TinyStoreView()
        case .phonon: PhononStoreView()
        }
    }
}

/// The languages of an engine's voices to download: Fasih's, or RHVoice's. The search field finds its languages and its
/// voices.
struct StoreLanguagesView: View {
    let engine: StoreEngine
    @Environment(VoiceStore.self) private var store
    @State private var search = ""

    var body: some View {
        let found = StoreSearch(SearchText.normalize(search), in: store, engines: [engine])
        List {
            StoreErrorSection(engines: [engine])
            if found.query.isEmpty {
                let groups = store.storeLanguages(of: engine, includingInstalled: true)
                if !groups.isEmpty {
                    Section {
                        ForEach(groups) { StoreLanguageLink(engine: engine, group: $0) }
                    } header: {
                        Text("Languages").headerStyle()
                    }
                } else if store.isLoading(engine) {
                    ProgressView("Loading…").frame(maxWidth: .infinity)
                } else if store.error(of: engine) == nil {
                    ContentUnavailableView("All Voices Downloaded", systemImage: "checkmark.circle",
                                           description: Text("Every voice is on this device. A voice you delete comes back here."))
                        .listRowBackground(Color.clear)
                }
            } else {
                StoreResults(found: found, search: search)
            }
        }
        .storeSearchable($search)
        .navigationTitle(engine.title)
        .refreshable {
            await store.load(engine)
            if engine == .fasih { await store.loadStatistics(refresh: true) }
        }
        .task { if engine == .fasih { await store.loadStatistics() } }
        .task { await store.loadIfNeeded(engine) }
        .task(id: found.query) { await SearchAnnouncement.results(found.count, for: found.query) }
    }
}

/// A language of an engine, opening its voices.
struct StoreLanguageLink: View {
    let engine: StoreEngine
    let group: StoreLanguage

    var body: some View {
        NavigationLink {
            StoreLanguageView(engine: engine, language: group.language)
        } label: {
            LanguageRow(name: group.language.displayName, count: group.count)
        }
    }
}

/// Why the lists of `engines` couldn't be loaded, with Try Again.
struct StoreErrorSection: View {
    let engines: [StoreEngine]
    @Environment(VoiceStore.self) private var store

    var body: some View {
        ForEach(engines.filter { store.error(of: $0) != nil }) { engine in
            Section {
                Label(store.error(of: engine) ?? "", systemImage: "wifi.exclamationmark")
                    .font(.footnote)
                    .foregroundStyle(.fasihSecondary)
                Button("Try Again") { Task { await store.load(engine) } }
            }
        }
    }
}

/// What a search finds, engine by engine; a voice is the same row as in its language.
struct StoreResults: View {
    let found: StoreSearch
    /// The text as typed, for No Results.
    let search: String

    var body: some View {
        if !found.fasihLanguages.isEmpty || !found.packs.isEmpty {
            Section {
                ForEach(found.fasihLanguages) { StoreLanguageLink(engine: .fasih, group: $0) }
                ForEach(found.packs) { StorePackRow(pack: $0) }
            } header: {
                Text(StoreEngine.fasih.title).headerStyle()
            }
        }
        if !found.neural.isEmpty {
            Section {
                ForEach(found.neural) { NeuralItemRow(item: $0) }
            } header: {
                Text(StoreEngine.neural.title).headerStyle()
            } footer: {
                Text(NeuralNotes.optional).footnoteStyle()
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
                Text(StoreEngine.phonon.title).headerStyle()
            } footer: {
                Text(PhononNotes.optional).footnoteStyle()
            }
        }
        if !found.rhvoiceLanguages.isEmpty || !found.catalog.isEmpty {
            Section {
                ForEach(found.rhvoiceLanguages) { StoreLanguageLink(engine: .rhvoice, group: $0) }
                ForEach(found.catalog) { CatalogVoiceRow(language: $0.language, voice: $0.voice) }
            } header: {
                Text(StoreEngine.rhvoice.title).headerStyle()
            }
        }
        if found.isEmpty {
            ContentUnavailableView.search(text: search).listRowBackground(Color.clear)
        }
    }
}

extension View {
    /// The store's search field, always in view on iPhone and iPad.
    func storeSearchable(_ text: Binding<String>) -> some View {
        #if os(iOS)
        searchable(text: text, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Search Languages or Voices"))
        #else
        searchable(text: text, placement: .toolbar, prompt: Text("Search Languages or Voices"))
        #endif
    }
}

/// A new visit shows voices still to download. Installed voices can be shown without leaving
/// the store, including when every voice in this language is already on the device.
struct PackFilters: Equatable {
    enum Kind { case all, premium, compact }
    enum Gender { case all, male, female }
    enum Status { case all, notInstalled, installed, updates }

    var kind = Kind.all
    var gender = Gender.all
    var status = Status.notInstalled
    var order = VoiceCatalogStatistics.Order.name

    var restricted: Bool { kind != .all || gender != .all || status != .all }

    @MainActor
    func apply(to packs: [VoicePack], in store: VoiceStore) -> [VoicePack] {
        let matching = packs.filter { p in
            guard kind == .all || (kind == .premium) == p.isPremium,
                  gender == .all || (gender == .female ? "female" : "male") == p.gender else { return false }
            switch status {
            case .all: return true
            case .notInstalled: return store.state(of: p) == .notInstalled
            case .installed: return store.state(of: p) != .notInstalled
            case .updates: return store.state(of: p) == .updateAvailable
            }
        }
        return store.statistics.sorted(matching, by: order, name: \.displayName)
    }

    var title: String {
        var parts = [String(localized: "Filter")]
        if kind != .all { parts.append(Format.voiceKind(premium: kind == .premium)) }
        if gender != .all { parts.append(Format.gender(gender == .female ? "female" : "male")) }
        switch status {
        case .all: break
        case .notInstalled: parts.append(String(localized: "Not Installed"))
        case .installed: parts.append(String(localized: "Installed"))
        case .updates: parts.append(String(localized: "Update Available"))
        }
        switch order {
        case .name: break
        case .downloads: parts.append(String(localized: "Most Downloaded"))
        case .newest: parts.append(String(localized: "Newest"))
        case .smallest: parts.append(String(localized: "Smallest Download"))
        }
        return Format.spoken(parts)
    }
}

struct PackFilterMenu: View {
    @Binding var filters: PackFilters
    @Environment(VoiceStore.self) private var store

    var body: some View {
        Menu {
            #if os(macOS)
            Picker("Voice Type", selection: $filters.kind) {
                Text("All").tag(PackFilters.Kind.all)
                Text("Premium", comment: "A voice made of real recordings").tag(PackFilters.Kind.premium)
                Text("Compact", comment: "A statistical voice").tag(PackFilters.Kind.compact)
            }
            #endif
            Picker("Gender", selection: $filters.gender) {
                Text("All").tag(PackFilters.Gender.all)
                Text("Male").tag(PackFilters.Gender.male)
                Text("Female").tag(PackFilters.Gender.female)
            }
            Picker("Status", selection: $filters.status) {
                Text("All").tag(PackFilters.Status.all)
                Text("Not Installed").tag(PackFilters.Status.notInstalled)
                Text("Installed").tag(PackFilters.Status.installed)
                Text("Update Available").tag(PackFilters.Status.updates)
            }
            Picker("Sort By", selection: $filters.order) {
                Text("Name").tag(VoiceCatalogStatistics.Order.name)
                if !store.statistics.isEmpty {
                    Text("Most Downloaded").tag(VoiceCatalogStatistics.Order.downloads)
                    Text("Newest").tag(VoiceCatalogStatistics.Order.newest)
                }
                Text("Smallest Download").tag(VoiceCatalogStatistics.Order.smallest)
            }
            if filters.restricted || filters.order != .name {
                Button("Show All Voices", systemImage: "arrow.uturn.backward") { filters = PackFilters(status: .all) }
            }
        } label: {
            Label(filters.title, systemImage: filters.restricted || filters.order != .name
                  ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
        }
        .pickerStyle(.menu)
        .help(filters.title)
    }
}

/// The voices of one engine in one language to download, with an order and a search by name; Fasih's also with filters by
/// kind and gender (RHVoice's catalogue says neither).
struct StoreLanguageView: View {
    let engine: StoreEngine
    let language: VoiceLanguage
    @Environment(VoiceStore.self) private var store
    @Environment(AppModel.self) private var model
    @Environment(\.saveVoices) private var saveVoices
    @State private var search = ""
    /// Select: several voices are downloaded (one after the other) or saved together, as the add-on's
    /// checked voices.
    @State private var selecting = false
    @State private var selected: Set<String> = []
    @State private var filters = PackFilters()
    /// The filters last announced to VoiceOver (nil until the first look).
    @State private var announced: String?

    private var group: StoreLanguage? {
        store.storeLanguages(of: engine, includingInstalled: true).first { $0.id == language.id }
    }

    private var announcementKey: String { "\(search)|\(filters.kind)|\(filters.gender)|\(filters.status)" }

    private func packs(of group: StoreLanguage?) -> [VoicePack] {
        let q = SearchText.normalize(search)
        return filters.apply(to: (group?.packs ?? []).filter { SearchText.matches(q, $0.name, $0.arabicName) }, in: store)
    }

    var body: some View {
        let group = group
        let packs = packs(of: group)
        let catalog = group?.catalogVoices(matching: SearchText.normalize(search)) ?? []
        let hasPacks = !(group?.packs.isEmpty ?? true)
        let kinds = Set((group?.packs ?? []).map(\.isPremium)).count > 1
        List {
            if kinds {
                Section {
                    Picker("Voice Type", selection: $filters.kind) {
                        Text("All").tag(PackFilters.Kind.all)
                        Text("Premium", comment: "A voice made of real recordings").tag(PackFilters.Kind.premium)
                        Text("Compact", comment: "A statistical voice").tag(PackFilters.Kind.compact)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                }
            }

            if selecting {
                let ids = packs.map(\.id) + catalog.map { store.catalogKey($0.language, $0.voice) }
                Section {
                    ForEach(packs) { pack in
                        SelectableVoiceRow(name: pack.displayName,
                                           details: Format.spoken(store.packDetails(pack)),
                                           isSelected: selected.contains(pack.id)) { toggle(pack.id) }
                    }
                    ForEach(catalog) { item in
                        let key = store.catalogKey(item.language, item.voice)
                        SelectableVoiceRow(name: item.voice.name, details: "RHVoice", isSelected: selected.contains(key)) { toggle(key) }
                    }
                } header: {
                    Text("\(selected.intersection(ids).count) Selected").headerStyle()
                } footer: {
                    if engine == .fasih {
                        Text("Several voices download one after the other. Save keeps Fasih voices as voice packs (.zip), to install on another device or to share; Fasih on Windows installs them too.")
                            .footnoteStyle()
                    } else {
                        Text("Several voices download one after the other.").footnoteStyle()
                    }
                }
            } else if !packs.isEmpty {
                Section {
                    ForEach(packs) { pack in StorePackRow(pack: pack) }
                } header: {
                    Text("\(packs.count) Voices").headerStyle()
                } footer: {
                    if kinds {
                        Text("Premium voices are made of real recorded speech and take more space. Compact voices are smaller and quicker to download. All Arabic voices speak at the same rate and volume, so you can switch between them without adjusting VoiceOver again.")
                            .footnoteStyle()
                    }
                }
            }
            if !catalog.isEmpty && !selecting {
                Section {
                    ForEach(catalog) { CatalogVoiceRow(language: $0.language, voice: $0.voice) }
                } header: {
                    Text("\(catalog.count) Voices").headerStyle()
                } footer: {
                    Text("These voices are made by their authors and listed in the RHVoice Voice Manager catalog by Alexander Linkov.")
                        .footnoteStyle()
                }
            }
            if packs.isEmpty && catalog.isEmpty { emptyState(group).listRowBackground(Color.clear) }
        }
        #if os(iOS)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Search by Name"))
        #else
        .searchable(text: $search, prompt: Text("Search by Name"))
        #endif
        .navigationTitle(language.displayName)
        .toolbar {
            if hasPacks && !selecting {
                ToolbarItem(placement: .primaryAction) { PackFilterMenu(filters: $filters) }
            }
            if selecting || !packs.isEmpty || !catalog.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Button(selecting ? "Done" : "Select") {
                        selecting.toggle()
                        selected = []
                    }
                }
            }
            #if os(iOS)
            if selecting {
                selectionBar(packs: packs, catalog: catalog)
            }
            #endif
        }
        #if os(iOS)
        // the tab bar would cover Save and Download, as Select's own bar takes its place
        .toolbarVisibility(selecting ? .hidden : .automatic, for: .tabBar)
        #endif
        // VoiceOver hears how many voices a search or filter leaves, once the typing pauses
        .task(id: announcementKey) { await announceCount(of: packs.count + catalog.count) }
    }

    private func toggle(_ id: String) {
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
    }

    #if os(iOS)
    /// Select All, then Download and Save for the voices selected.
    @ToolbarContentBuilder
    private func selectionBar(packs: [VoicePack], catalog: [StoreSearch.CatalogResult]) -> some ToolbarContent {
        let all = Set(packs.map(\.id) + catalog.map { store.catalogKey($0.language, $0.voice) })
        let chosenPacks = packs.filter { selected.contains($0.id) }
        let downloads = chosenPacks.filter { store.state(of: $0) != .installed }
        let chosenCatalog = catalog.filter { selected.contains(store.catalogKey($0.language, $0.voice)) }
        ToolbarItem(placement: .topBarLeading) {
            Button(all.isSubset(of: selected) ? "Deselect All" : "Select All") {
                selected = all.isSubset(of: selected) ? [] : all
            }
        }
        ToolbarItemGroup(placement: .bottomBar) {
            // RHVoice's voices are downloaded only: Fasih saves its own voice packs
            if engine == .fasih {
                Button("Save \(chosenPacks.count) Voices") {
                    saveVoices?.callAsFunction(chosenPacks)
                    selecting = false
                    selected = []
                }
                .disabled(chosenPacks.isEmpty)
            }
            Spacer()
            Button("Download \(downloads.count + chosenCatalog.count) Voices") {
                store.installAll(downloads, quality: model.settings.engineQuality)
                for item in chosenCatalog { store.install(item.voice, of: item.language) }
                selecting = false
                selected = []
            }
            .disabled(downloads.isEmpty && chosenCatalog.isEmpty)
        }
    }
    #endif

    @ViewBuilder
    private func emptyState(_ group: StoreLanguage?) -> some View {
        if group == nil {
            ContentUnavailableView("All Voices Downloaded", systemImage: "checkmark.circle",
                                   description: Text("The voices of this language are among your installed voices."))
        } else if !search.isEmpty {
            ContentUnavailableView.search(text: search)
        } else if filters.restricted {
            ContentUnavailableView {
                Label("No Voices", systemImage: "line.3.horizontal.decrease.circle")
            } description: {
                Text("No voice matches these filters.")
            } actions: {
                Button("Show All Voices") { filters = PackFilters(status: .all) }
            }
        }
    }

    /// Says how many voices are shown after a search or a filter changes (not on first look),
    /// quietly, after VoiceOver has said what was chosen.
    private func announceCount(of count: Int) async {
        let key = announcementKey
        guard let last = announced else { announced = key; return }
        guard last != key else { return }
        try? await Task.sleep(for: .milliseconds(900))
        guard !Task.isCancelled else { return }
        announced = key
        var text = AttributedString(String(localized: "\(count) Voices"))
        text.accessibilitySpeechAnnouncementPriority = .low
        AccessibilityNotification.Announcement(text).post()
    }
}

/// A voice of the store. Activating the row (or Play Sample) plays the voice's sample: the one
/// that came with the app, or the one published with the voice; again, stops it. Its details
/// and description are its VoiceOver value, as the row shows them.
struct StorePackRow: View {
    let pack: VoicePack
    @Environment(\.saveVoices) private var saveVoices
    @Environment(AppModel.self) private var model
    @Environment(VoiceStore.self) private var store
    @Environment(Speaker.self) private var speaker
    @Environment(\.dynamicTypeSize) private var typeSize

    private var phase: VoiceStore.Phase { store.phases[pack.id] ?? .idle }
    private var busy: Bool { store.isBusy(pack.id) }
    private var isDownloading: Bool { if case .downloading = phase { true } else { false } }
    private var playing: Bool { speaker.isPlayingSample(of: pack.name) }
    private var loading: Bool { playing && speaker.sampleLoading }
    private var hasSample: Bool { store.sampleURL(for: pack) != nil || pack.sampleUrl != nil }

    private var details: [String] {
        (pack.assumedLanguage == "ar" ? [] : [Format.language(pack.assumedLanguage)])
            + store.packDetails(pack)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: toggleSample) {
                HStack(alignment: .top, spacing: 12) {
                    // the text across the whole row at the accessibility sizes
                    if !typeSize.isAccessibilitySize {
                        VoiceAvatar(name: pack.displayName, female: pack.gender == "female")
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(pack.displayName).font(.headline)
                        Text(details.joined(separator: " · ")).font(.subheadline).foregroundStyle(.fasihSecondary)
                        Text(pack.localizedDescription).font(.footnote).foregroundStyle(.fasihSecondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    sampleButton
                    Spacer()
                    downloadControl
                }
                // large text: the buttons one under the other
                VStack(alignment: .leading, spacing: 10) {
                    sampleButton
                    downloadControl
                }
            }
            .rowButtons()
            .controlSize(.small)
            DownloadProgressView(phase: phase, name: pack.displayName)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(pack.displayName))
        .accessibilityValue(Text(spokenValue))
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(isDownloading ? .updatesFrequently : [])
        .accessibilityHint(hint)
        .accessibilityAction { activate() }
        .accessibilityActions { actions }
        .contextMenu {
            if hasSample {
                Button(playing ? "Stop Sample" : "Play Sample", systemImage: playing ? "stop" : "play") { toggleSample() }
            }
            actions
        }
    }

    /// The details, the state, then the description, as the row shows them.
    private var spokenValue: String {
        Format.spoken(details + [
            DownloadProgressView.summary(phase),
            loading ? String(localized: "Loading Sample…") : playing ? String(localized: "Playing") : nil,
            pack.localizedDescription,
        ])
    }

    private var hint: Text {
        if !hasSample {
            if busy || store.state(of: pack) == .installed { return Text(verbatim: "") }
            return store.state(of: pack) == .updateAvailable ? Text("Updates the voice.") : Text("Downloads the voice.")
        }
        return playing ? Text("Stops the sample.") : Text("Plays a sample.")
    }

    /// Double-tap: the sample, or with no sample to play, the download.
    private func activate() {
        if hasSample { toggleSample() }
        else if !busy && store.state(of: pack) == .installed { saveVoices?.callAsFunction([pack]) }
        else if !busy { download() }
    }

    @ViewBuilder
    private var actions: some View {
        switch phase {
        case .queued, .downloading:
            Button("Cancel Download", systemImage: "xmark.circle") { store.cancel(pack.id) }
        case .installing:
            EmptyView()
        default:
            if let saveVoices {
                Button("Save Voice…", systemImage: "square.and.arrow.up") { saveVoices([pack]) }
            }
            switch store.state(of: pack) {
            case .notInstalled: Button("Download", systemImage: "arrow.down.circle") { download() }
            case .updateAvailable: Button("Update", systemImage: "arrow.down.circle") { download() }
            case .installed: EmptyView()
            }
        }
    }

    @ViewBuilder
    private var sampleButton: some View {
        if hasSample {
            Button(action: toggleSample) {
                if loading {
                    Label { Text("Loading Sample…") } icon: { ProgressView().controlSize(.mini) }
                } else if playing {
                    Label("Stop Sample", systemImage: "stop.circle")
                } else {
                    Label("Play Sample", systemImage: "play.circle")
                }
            }
        }
    }

    @ViewBuilder
    private var downloadControl: some View {
        switch phase {
        case .queued, .downloading:
            Button("Cancel", role: .cancel) { store.cancel(pack.id) }
                .buttonStyle(.bordered)
        case .installing:
            EmptyView()   // the progress view below says it
        default:
            switch store.state(of: pack) {
            case .notInstalled: Button("Download", action: download).buttonStyle(.borderedProminent)
            case .updateAvailable: Button("Update", action: download).buttonStyle(.borderedProminent)
            case .installed:
                if let saveVoices { Button("Save Voice…", systemImage: "square.and.arrow.up") { saveVoices([pack]) } }
            }
        }
    }

    private func download() {
        guard store.state(of: pack) != .installed else { return }
        store.install(pack, quality: model.settings.engineQuality, offerUse: true)
    }

    private func toggleSample() {
        if let file = store.sampleURL(for: pack) {
            speaker.toggleSample(of: pack.name, file: file)
        } else if pack.sampleUrl != nil {
            let p = pack
            speaker.toggleSample(of: pack.name, load: { try await VoiceStore.onlineSample(for: p) }) {
                AccessibilityNotification.Announcement(
                    String(localized: "The sample couldn’t be downloaded. Check your internet connection.")).post()
            }
        }
    }
}
