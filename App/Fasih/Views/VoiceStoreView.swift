import FasihEngine
import FasihKit
import FasihNeural
import SwiftUI

/// The voice store: the languages that have voices to download, Fasih's and RHVoice's, then
/// the voices of the one chosen, with its filters. The search field finds a language (to open)
/// or a voice (to play and download right there), by its name in English or Arabic, with or
/// without diacritics. A downloaded voice leaves the store for the user's voices.
struct VoiceStoreView: View {
    @Environment(VoiceStore.self) private var store
    @State private var search = ""
    /// Add Voice File… of the Phonon voices (3.0).
    @State private var importing: VoiceFileRequest?

    var body: some View {
        let query = SearchText.normalize(search)
        let groups = store.storeLanguages
        List {
            if let error = store.catalogError {
                Section {
                    Label(error, systemImage: "wifi.exclamationmark").font(.footnote).foregroundStyle(.fasihSecondary)
                }
            }
            if let error = store.rhvoiceError {
                Section {
                    Label(error, systemImage: "wifi.exclamationmark").font(.footnote).foregroundStyle(.fasihSecondary)
                }
            }
            if query.isEmpty {
                Section {
                    ForEach(groups) { group in
                        NavigationLink {
                            StoreLanguageView(language: group.language)
                        } label: {
                            LanguageRow(name: group.language.displayName, count: group.count)
                        }
                    }
                    if loadingLanguages {
                        ProgressView("Loading…").frame(maxWidth: .infinity)
                    }
                } header: {
                    if !groups.isEmpty { Text("Languages").headerStyle() }
                }
                if groups.isEmpty && !loadingLanguages && store.catalogLoaded {
                    ContentUnavailableView("All Voices Downloaded", systemImage: "checkmark.circle",
                                           description: Text("Every voice is on this device. A voice you delete comes back here."))
                        .listRowBackground(Color.clear)
                }
                // 2.2: the neural voices' models and vocoders, downloaded and deleted here
                NeuralVoicesSections()
                // 2.23: the Phonon voices' models, Arabic first
                PhononStoreSection(onAddVoice: { importing = .phonon })
            } else {
                results(for: query, in: groups)
            }
        }
        .neuralItemDialogs()
        .phononModelDialogs()
        .installVoiceFile($importing)
        #if os(iOS)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Search Languages or Voices"))
        #else
        .searchable(text: $search, prompt: Text("Search Languages or Voices"))
        #endif
        .navigationTitle("Voice Store")
        .refreshable { await store.loadCatalogs() }
        .task {
            if !store.catalogLoaded { await store.loadFasihCatalog() }
            if store.languages.isEmpty { await store.loadRHVoiceCatalog() }
        }
        .task(id: query) { await SearchAnnouncement.results(resultCount(query, groups), for: query) }
    }

    /// RHVoice's catalogue still on its way.
    private var loadingLanguages: Bool { store.languages.isEmpty && store.rhvoiceError == nil }

    /// The languages and the voices a search finds; a voice is the same row as in its language.
    @ViewBuilder
    private func results(for query: String, in groups: [StoreLanguage]) -> some View {
        let languages = groups.filter { $0.language.matches(query) }
        let packs = groups.flatMap(\.packs).filter { SearchText.matches(query, $0.name, $0.arabicName) }
        let catalog = Self.catalogVoices(in: groups, matching: query)
        let neural = NeuralCatalog.items.filter { $0.matches(query) }
        if !languages.isEmpty {
            Section {
                ForEach(languages) { group in
                    NavigationLink {
                        StoreLanguageView(language: group.language)
                    } label: {
                        LanguageRow(name: group.language.displayName, count: group.count)
                    }
                }
            } header: {
                Text("Languages").headerStyle()
            }
        }
        if !packs.isEmpty || !catalog.isEmpty {
            Section {
                ForEach(packs) { pack in StorePackRow(pack: pack) }
                ForEach(catalog, id: \.voice.id) { item in CatalogVoiceRow(language: item.language, voice: item.voice) }
            } header: {
                Text("Voices").headerStyle()
            }
        }
        NeuralVoicesSections(query: query)
        PhononStoreSection(query: query)
        if languages.isEmpty && packs.isEmpty && catalog.isEmpty && neural.isEmpty && PhononStoreSection.count(query) == 0 {
            ContentUnavailableView.search(text: search).listRowBackground(Color.clear)
        }
    }

    static func catalogVoices(in groups: [StoreLanguage], matching query: String) -> [(language: CatalogLanguage, voice: CatalogVoice)] {
        groups.flatMap(\.catalog).flatMap { g in
            g.voices.filter { SearchText.matches(query, $0.name) }.map { (g.language, $0) }
        }
    }

    private func resultCount(_ query: String, _ groups: [StoreLanguage]) -> Int {
        guard !query.isEmpty else { return 0 }
        return groups.filter { $0.language.matches(query) }.count
            + groups.flatMap(\.packs).filter { SearchText.matches(query, $0.name, $0.arabicName) }.count
            + Self.catalogVoices(in: groups, matching: query).count
            + NeuralCatalog.items.filter { $0.matches(query) }.count
            + PhononStoreSection.count(query)
    }
}

/// The voices of one language to download, with filters by kind and gender, an order, and a
/// search by name. Fasih's voices come first; RHVoice's say neither kind nor gender, so they
/// are listed while no such filter is on.
struct StoreLanguageView: View {
    let language: VoiceLanguage
    @Environment(VoiceStore.self) private var store
    @Environment(AppModel.self) private var model
    @Environment(\.saveVoices) private var saveVoices
    @State private var search = ""
    /// Select: several voices are downloaded (one after the other) or saved together, as the add-on's
    /// checked voices.
    @State private var selecting = false
    @State private var selected: Set<String> = []
    @State private var kind = KindFilter.all
    @State private var gender = GenderFilter.all
    @State private var order = Order.name
    /// The filters last announced to VoiceOver (nil until the first look).
    @State private var announced: String?

    enum KindFilter: Hashable, CaseIterable { case all, premium, compact }
    enum GenderFilter: Hashable, CaseIterable { case all, male, female }
    enum Order: Hashable, CaseIterable { case name, size }

    private var filtered: Bool { kind != .all || gender != .all }
    private var group: StoreLanguage? { store.storeLanguages.first { $0.id == language.id } }

    private func packs(of group: StoreLanguage?) -> [VoicePack] {
        let q = SearchText.normalize(search)
        var list = (group?.packs ?? []).filter { p in
            (kind == .all || (kind == .premium) == p.isPremium)
                && (gender == .all || (gender == .female) == (p.gender == "female"))
                && SearchText.matches(q, p.name, p.arabicName)
        }
        switch order {
        case .name: list.sort { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        case .size: list.sort { $0.size < $1.size }
        }
        return list
    }

    private func catalog(of group: StoreLanguage?) -> [(language: CatalogLanguage, voice: CatalogVoice)] {
        guard !filtered, let group else { return [] }
        return VoiceStoreView.catalogVoices(in: [group], matching: SearchText.normalize(search))
    }

    var body: some View {
        let group = group
        let packs = packs(of: group)
        let catalog = catalog(of: group)
        let hasPacks = !(group?.packs.isEmpty ?? true)
        let both = hasPacks && !(group?.catalog.isEmpty ?? true)
        let kinds = Set((group?.packs ?? []).map(\.isPremium)).count > 1
        List {
            if kinds {
                Section {
                    Picker("Voice Type", selection: $kind) {
                        Text("All").tag(KindFilter.all)
                        Text("Premium", comment: "A voice made of real recordings").tag(KindFilter.premium)
                        Text("Compact", comment: "A statistical voice").tag(KindFilter.compact)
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
                                           details: Format.spoken([Format.gender(pack.gender), Format.voiceKind(premium: pack.isPremium),
                                                                   Format.bytes(Int64(pack.size))]),
                                           isSelected: selected.contains(pack.id)) { toggle(pack.id) }
                    }
                    ForEach(catalog, id: \.voice.id) { item in
                        let key = store.catalogKey(item.language, item.voice)
                        SelectableVoiceRow(name: item.voice.name, details: "RHVoice", isSelected: selected.contains(key)) { toggle(key) }
                    }
                } header: {
                    Text("\(selected.intersection(ids).count) Selected").headerStyle()
                } footer: {
                    Text("Several voices download one after the other. Save keeps Fasih voices as voice packs (.zip), to install on another device or to share; Fasih on Windows installs them too.")
                        .footnoteStyle()
                }
            } else if !packs.isEmpty {
                Section {
                    ForEach(packs) { pack in StorePackRow(pack: pack) }
                } header: {
                    Text(both ? "Fasih Voices" : "\(packs.count) Voices").headerStyle()
                } footer: {
                    if kinds {
                        Text("Premium voices are made of real recorded speech and take more space. Compact voices are smaller and quicker to download. All Arabic voices speak at the same rate and volume, so you can switch between them without adjusting VoiceOver again.")
                            .footnoteStyle()
                    }
                }
            }
            if !catalog.isEmpty && !selecting {
                Section {
                    ForEach(catalog, id: \.voice.id) { item in CatalogVoiceRow(language: item.language, voice: item.voice) }
                } header: {
                    Text(both ? "RHVoice Voices" : "\(catalog.count) Voices").headerStyle()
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
            if hasPacks && !selecting { filterMenu }
            if !packs.isEmpty || !catalog.isEmpty {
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
        .task(id: "\(search)|\(kind)|\(gender)") { await announceCount(of: packs.count + catalog.count) }
    }

    private func toggle(_ id: String) {
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
    }

    #if os(iOS)
    /// Select All, then Download and Save for the voices selected.
    @ToolbarContentBuilder
    private func selectionBar(packs: [VoicePack], catalog: [(language: CatalogLanguage, voice: CatalogVoice)]) -> some ToolbarContent {
        let all = Set(packs.map(\.id) + catalog.map { store.catalogKey($0.language, $0.voice) })
        let chosenPacks = packs.filter { selected.contains($0.id) }
        let chosenCatalog = catalog.filter { selected.contains(store.catalogKey($0.language, $0.voice)) }
        ToolbarItem(placement: .topBarLeading) {
            Button(all.isSubset(of: selected) ? "Deselect All" : "Select All") {
                selected = all.isSubset(of: selected) ? [] : all
            }
        }
        ToolbarItemGroup(placement: .bottomBar) {
            Button("Save \(chosenPacks.count) Voices") {
                saveVoices?.callAsFunction(chosenPacks)
                selecting = false
                selected = []
            }
            .disabled(chosenPacks.isEmpty)
            Spacer()
            Button("Download \(chosenPacks.count + chosenCatalog.count) Voices") {
                store.installAll(chosenPacks, quality: model.settings.engineQuality)
                for item in chosenCatalog { store.install(item.voice, of: item.language) }
                selecting = false
                selected = []
            }
            .disabled(chosenPacks.isEmpty && chosenCatalog.isEmpty)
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
        } else if filtered {
            ContentUnavailableView {
                Label("No Voices", systemImage: "line.3.horizontal.decrease.circle")
            } description: {
                Text("No voice matches these filters.")
            } actions: {
                Button("Show All Voices") { resetFilters() }
            }
        }
    }

    @ToolbarContentBuilder
    private var filterMenu: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu {
                // submenus titled with their name, showing the choice in use (as Files' Sort By)
                Picker("Gender", systemImage: "person.2", selection: $gender) {
                    Text("All").tag(GenderFilter.all)
                    Text("Male").tag(GenderFilter.male)
                    Text("Female").tag(GenderFilter.female)
                }
                .pickerStyle(.menu)
                Picker("Sort By", systemImage: "arrow.up.arrow.down", selection: $order) {
                    Text("Name").tag(Order.name)
                    Text("Size").tag(Order.size)
                }
                .pickerStyle(.menu)
                if filtered || order != .name {
                    Button("Show All Voices", systemImage: "arrow.uturn.backward") { resetFilters() }
                }
            } label: {
                // the filters in use are in the title, which VoiceOver reads (a toolbar button
                // takes no accessibility value)
                Label {
                    Text(filterTitle)
                } icon: {
                    Image(systemName: filtered || order != .name ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
            }
        }
    }

    /// "Filter", then the filters and order in use: "Filter, Female, Sorted by Size".
    private var filterTitle: String {
        var parts = [String(localized: "Filter")]
        if kind != .all { parts.append(Format.voiceKind(premium: kind == .premium)) }
        if gender != .all { parts.append(Format.gender(gender == .female ? "female" : "male")) }
        if order == .size { parts.append(String(localized: "Sorted by Size")) }
        return Format.spoken(parts)
    }

    private func resetFilters() {
        kind = .all
        gender = .all
        order = .name
    }

    /// Says how many voices are shown after a search or a filter changes (not on first look),
    /// quietly, after VoiceOver has said what was chosen.
    private func announceCount(of count: Int) async {
        let key = "\(search)|\(kind)|\(gender)"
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
            + [Format.gender(pack.gender), Format.voiceKind(premium: pack.isPremium), Format.bytes(Int64(pack.size))]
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
        if !hasSample { return busy ? Text(verbatim: "") : Text("Downloads the voice.") }
        return playing ? Text("Stops the sample.") : Text("Plays a sample.")
    }

    /// Double-tap: the sample, or with no sample to play, the download.
    private func activate() {
        if hasSample { toggleSample() } else if !busy { download() }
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
            Button("Download", systemImage: "arrow.down.circle") { download() }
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
            Button("Download", action: download)
                .buttonStyle(.borderedProminent)
        }
    }

    private func download() {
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
