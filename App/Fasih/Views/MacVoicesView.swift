#if os(macOS)
import FasihEngine
import FasihKit
import FasihNeural
import FasihPhonon
import SwiftUI

/// Voices on Mac, laid out as Spoken Content's Manage Voices: the languages on the left, the
/// voices of the one selected on the right. The same view shows the user's voices (Voices in
/// the sidebar) and the voices to download (Voice Store). The search field in the toolbar finds
/// a language or a voice; in the store, the Filter menu narrows the voices of the language.
///
/// Each voice is a row of the list, which VoiceOver reads as a whole (its name, details and
/// description) and whose buttons it reaches by interacting with the row: Play Sample, Download
/// or Update, and Get Info (ⓘ) for a voice the user has. Double-clicking a row, or pressing
/// Return, plays its sample; the Delete key deletes a downloaded voice; the context menu has the
/// rest. Get Info (⌘I, the File menu, the context menu, a row's ⓘ) shows the selected voice's
/// details in the inspector.
struct MacVoicesView: View {
    enum Mode { case installed, store }
    let mode: Mode

    @Environment(AppModel.self) private var model
    @Environment(VoiceStore.self) private var store
    @Environment(Speaker.self) private var speaker
    @State private var languageID: String?
    /// The voices selected: several act together (Download, Save, Delete), as the add-on's checked voices.
    @State private var selection: Set<String> = []
    @State private var search = ""
    @State private var kind = StoreLanguageView.KindFilter.all
    @State private var gender = StoreLanguageView.GenderFilter.all
    @State private var order = StoreLanguageView.Order.name
    @State private var confirmRemove: RemovableVoice?
    @State private var confirmRemoveAll: [RemovableVoice]?
    /// A voice file to choose: of any kind, or a Phonon voice (Add Voice File… of the Phonon voices).
    @State private var importing: VoiceFileRequest?
    /// Voice Details of the selected voice, beside the list (Voices only).
    @State private var showInspector = false
    /// The width of the languages and the voices (without the inspector), and the window they are in.
    @State private var contentWidth: CGFloat = 0
    @State private var window: NSWindow?

    /// The languages' column, and the voices' narrowest and comfortable widths beside the inspector.
    private static let languagesWidth: CGFloat = 170
    private static let voicesMinWidth: CGFloat = 380
    private static let voicesWidthWithInspector: CGFloat = 460
    private static let detailsWidth: CGFloat = 300

    private var actions: VoiceActions { VoiceActions(model: model, store: store, speaker: speaker) }
    private var query: String { SearchText.normalize(search) }

    // MARK: - what is shown

    /// The languages of this mode, with all their voices.
    private var languages: [MacLanguage] {
        switch mode {
        case .installed:
            return store.installedLanguages.map { g in
                MacLanguage(language: g.language,
                            voices: g.voices.map { .installed($0) } + g.neuralVoices.map { .neural($0) }
                                + g.phononVoices.map { .phonon($0) } + g.catalogVoices.map { .installedCatalog($0) })
            }
        case .store:
            return store.storeLanguages.map { g in
                MacLanguage(language: g.language,
                            voices: g.packs.map { .pack($0) } + g.catalog.flatMap { c in c.voices.map { .catalog(c.language, $0) } })
            }
        }
    }

    /// With a search, the languages whose name matches, and those with a voice that does.
    private var shownLanguages: [MacLanguage] {
        guard !query.isEmpty else { return languages }
        return languages.compactMap { l in
            if l.language.matches(query) { return l }
            let voices = l.voices.filter { $0.matches(query) }
            return voices.isEmpty ? nil : MacLanguage(language: l.language, voices: voices)
        }
    }

    private var selected: MacLanguage? {
        shownLanguages.first { $0.id == languageID } ?? shownLanguages.first
    }

    /// The sidebar's entry for the neural voices' downloads (the store), in the place of a language.
    static let neuralID = "neural-voices"
    private var showsNeural: Bool { mode == .store && languageID == Self.neuralID }
    /// The sidebar's entry for the Phonon voices' downloads (the store, 2.23).
    static let phononID = "phonon-voices"
    private var showsPhonon: Bool { mode == .store && languageID == Self.phononID }

    /// The voices of the language selected, filtered and ordered (the store's filters).
    private func voices(of language: MacLanguage) -> [MacVoice] {
        guard mode == .store else { return language.voices }
        var packs = language.voices.compactMap { v -> VoicePack? in if case .pack(let p) = v { p } else { nil } }.filter { p in
            (kind == .all || (kind == .premium) == p.isPremium)
                && (gender == .all || (gender == .female) == (p.gender == "female"))
        }
        switch order {
        case .name: packs.sort { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        case .size: packs.sort { $0.size < $1.size }
        }
        // RHVoice's voices say neither kind nor gender: listed while no such filter is on
        let catalog = kind == .all && gender == .all ? language.voices.filter { if case .catalog = $0 { true } else { false } } : []
        return packs.map { .pack($0) } + catalog
    }

    private var filtered: Bool { kind != .all || gender != .all }

    // MARK: - body

    var body: some View {
        let selected = selected
        // the languages, the voices and the selected voice's details side by side, as Finder's preview column, laid out by
        // SwiftUI itself: an HSplitView, and the system's inspector column too, kept the voices' width when the details
        // opened and pushed the details out of the window
        HStack(spacing: 0) {
            languageList
                .frame(width: Self.languagesWidth)
            Divider()
            Group {
                if showsNeural {
                    MacNeuralItemsView()
                } else if showsPhonon {
                    MacPhononModelsView { importing = .phonon }
                } else if let selected {
                    voiceList(selected)
                } else {
                    emptyState
                }
            }
            .frame(minWidth: Self.voicesMinWidth, maxWidth: .infinity, maxHeight: .infinity)
            if mode == .installed && showInspector {
                Divider()
                details(selected)
                    .frame(width: Self.detailsWidth)
                    .frame(maxHeight: .infinity)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { contentWidth = $0 }
        .navigationTitle(mode == .installed ? "Voices" : "Voice Store")
        .navigationSubtitle(showsNeural ? String(localized: "Neural Voices")
                            : showsPhonon ? String(localized: "Phonon Voices") : selected?.language.displayName ?? "")
        .searchable(text: $search, placement: .toolbar, prompt: Text("Search Languages or Voices"))
        // with the details open the window can't get narrower than the three columns need
        .onChange(of: sectionMinWidth, initial: true) { _, width in model.sectionMinWidth = width }
        .onDisappear { model.sectionMinWidth = 0 }
        .background(WindowReader { window = $0 })
        .toolbar {
            if mode == .store, !showsNeural, !showsPhonon, selected?.hasPacks == true { filterMenu }
            ToolbarItem {
                Button("Install a Voice from a File…", systemImage: "square.and.arrow.down.on.square") { importing = .any }
                    .help("Install a voice pack (.zip), official or not, a voice saved as an NVDA add-on, or a Phonon voice (.safetensors)")
            }
            if mode == .installed {
                ToolbarItem {
                    Button(showInspector ? "Hide Inspector" : "Show Inspector", systemImage: "sidebar.trailing") {
                        setInspector(!showInspector)
                    }
                    .help(showInspector ? "Hide Inspector" : "Show Inspector")
                }
            }
        }
        .task {
            if !store.catalogLoaded { await store.loadFasihCatalog() }
            if mode == .store, store.languages.isEmpty { await store.loadRHVoiceCatalog() }
        }
        .task(id: query) { await SearchAnnouncement.results(shownLanguages.reduce(0) { $0 + $1.voices.count }, for: query) }
        .onChange(of: languageID) { selection = [] }
        .removeVoiceDialog($confirmRemove)
        .removeVoicesDialog($confirmRemoveAll)
        .neuralItemDialogs()
        .phononModelDialogs()
        .installVoiceFile($importing)
        .onChange(of: model.menuCommand, initial: true) { _, command in
            guard mode == .installed else { return }
            if command == .installVoiceFile {
                model.menuCommand = nil
                importing = .any
            } else if command == .getInfo {
                model.menuCommand = nil
                setInspector(!showInspector)
            }
        }
    }

    /// The selected voice's details, beside the list (or why there are none).
    @ViewBuilder private func details(_ language: MacLanguage?) -> some View {
        if let inspected = inspected(in: language) {
            VoiceDetailsView(voice: inspected).id(inspected)
        } else {
            ContentUnavailableView(selection.count > 1 ? "Multiple Voices Selected" : "No Voice Selected", systemImage: "waveform")
        }
    }

    /// The voice the inspector shows: the one selected, if it is one the user has.
    private func inspected(in language: MacLanguage?) -> VoiceRef? {
        guard selection.count == 1, let id = selection.first,
              let v = language.map(voices(of:))?.first(where: { $0.id == id }) else { return nil }
        return v.ref
    }

    /// Get Info on a voice: it is selected and its details shown.
    private func showInfo(_ v: MacVoice) {
        selection = [v.id]
        setInspector(true)
    }

    /// The narrowest the languages, the voices and the inspector fit in, while the inspector is open.
    private var sectionMinWidth: CGFloat {
        guard mode == .installed, showInspector else { return 0 }
        return Self.languagesWidth + 1 + Self.voicesMinWidth + 1 + Self.detailsWidth
    }

    /// Shows or hides the inspector. Before showing it in a window too narrow for it, widens the window
    /// (as far as its screen allows, moving it left if it would go past the screen's edge), as Xcode
    /// does for its inspectors: the voices keep a readable width.
    private func setInspector(_ on: Bool) {
        if on, !showInspector, let window, let screen = (window.screen ?? NSScreen.main)?.visibleFrame,
           !window.styleMask.contains(.fullScreen) {
            let missing = Self.languagesWidth + 1 + Self.voicesWidthWithInspector + 1 + Self.detailsWidth - contentWidth
            if missing > 0 {
                var frame = window.frame
                frame.size.width = min(frame.width + missing.rounded(.up), screen.width)
                frame.origin.x = max(screen.minX, min(frame.minX, screen.maxX - frame.width))
                window.setFrame(frame, display: true, animate: true)
            }
        }
        showInspector = on
    }

    // MARK: - languages

    private var languageList: some View {
        List(selection: Binding(get: { showsNeural ? Self.neuralID : showsPhonon ? Self.phononID : selected?.id },
                                set: { languageID = $0 })) {
            Section {
                ForEach(shownLanguages) { l in
                    Text(l.language.displayName)
                        .badge(l.voices.count)
                        // one element with its own name: a row's badge takes the place of its
                        // text in VoiceOver ("35" and not "Arabic")
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(verbatim: Format.spoken([l.language.displayName,
                                                                          String(localized: "\(l.voices.count) Voices")])))
                        .tag(l.id)
                }
            } header: {
                Text("Languages")
            }
            if mode == .store, store.languages.isEmpty, store.rhvoiceError == nil {
                ProgressView("Loading…").controlSize(.small).frame(maxWidth: .infinity)
            }
            if mode == .store {
                // 2.2: the neural voices' models and vocoders
                Section {
                    Text("Neural Voices")
                        .badge(NeuralCatalog.items.count)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text("Neural Voices"))
                        .tag(Self.neuralID)
                    // 2.23: Gradium's Phonon models, Arabic first (on an Intel Mac, why there are none)
                    Group {
                        if PhononModel.isSupported {
                            Text("Phonon Voices").badge(PhononCatalog.models.count)
                        } else {
                            Text("Phonon Voices")
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("Phonon Voices"))
                    .tag(Self.phononID)
                }
            }
        }
        .listStyle(.sidebar)
        // its own name (a sidebar-style list is called Sidebar)
        .accessibilityLabel(Text("Languages"))
        .safeAreaInset(edge: .bottom) { errors }
    }

    @ViewBuilder
    private var errors: some View {
        let messages = mode == .store ? [store.catalogError, store.rhvoiceError].compactMap { $0 } : []
        if !messages.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(messages, id: \.self) { m in
                    Label(m, systemImage: "wifi.exclamationmark").font(.caption).foregroundStyle(.secondary)
                }
                Button("Try Again") { Task { await store.loadCatalogs() } }.controlSize(.small)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.bar)
        }
    }

    // MARK: - voices

    private func voiceList(_ language: MacLanguage) -> some View {
        let voices = voices(of: language)
        // the premium voices' tip points to the first one's info button
        let tipped = mode == .installed ? voices.first(where: { if case .installed(let f) = $0 { f.isPremium } else { false } })?.id : nil
        return List(selection: $selection) {
            Section {
                ForEach(voices) { v in
                    MacVoiceRow(voice: v, actions: actions, onRemove: { confirmRemove = $0 }, onInfo: { showInfo(v) },
                                showsTip: v.id == tipped)
                        .tag(v.id)
                }
            } header: {
                Text("\(voices.count) Voices")
            }
        }
        .listStyle(.inset)
        .accessibilityLabel(Text("Voices"))
        // notes in a bar under the list (a list's section footer is cut to one line on Mac)
        .safeAreaInset(edge: .bottom, spacing: 0) { footer(language, voices) }
        .overlay {
            if voices.isEmpty {
                if filtered {
                    ContentUnavailableView {
                        Label("No Voices", systemImage: "line.3.horizontal.decrease.circle")
                    } description: {
                        Text("No voice matches these filters.")
                    } actions: {
                        Button("Show All Voices") { resetFilters() }
                    }
                } else {
                    ContentUnavailableView("All Voices Downloaded", systemImage: "checkmark.circle",
                                           description: Text("The voices of this language are among your installed voices."))
                }
            }
        }
        .contextMenu(forSelectionType: String.self) { ids in
            let chosen = voices.filter { ids.contains($0.id) }
            if chosen.count > 1 {
                MacVoicesMenu(voices: chosen, actions: actions) { confirmRemoveAll = $0 }
            } else if let v = chosen.first {
                MacVoiceMenu(voice: v, actions: actions, includeSample: true, onRemove: { confirmRemove = $0 },
                             onInfo: v.ref == nil ? nil : { showInfo(v) })
            }
        } primaryAction: { ids in
            if let v = voices.first(where: { ids.contains($0.id) }) { actions.primary(v) }
        }
        .onDeleteCommand {
            let removable = voices.filter { selection.contains($0.id) }.compactMap(actions.removable)
            if removable.count == 1 { confirmRemove = removable[0] } else if removable.count > 1 { confirmRemoveAll = removable }
        }
    }

    @ViewBuilder
    private func footer(_ language: MacLanguage, _ voices: [MacVoice]) -> some View {
        let notes: [LocalizedStringKey] = {
            var n: [LocalizedStringKey] = []
            if mode == .installed && language.id == "ar" {
                n.append("Arabic voices are available to VoiceOver and \(SystemNames.spokenContent) on this Mac.")
            }
            if mode == .store && language.voices.contains(where: { if case .pack(let p) = $0 { p.isPremium } else { false } }) {
                n.append("Premium voices are made of real recorded speech and take more space. Compact voices are smaller and quicker to download.")
            }
            if voices.contains(where: { if case .catalog = $0 { true } else { false } }) {
                n.append("These voices are made by their authors and listed in the RHVoice Voice Manager catalog by Alexander Linkov.")
            }
            return n
        }()
        if !notes.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(notes.indices, id: \.self) { i in
                    Text(notes[i]).fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.bar)
            .overlay(alignment: .top) { Divider() }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if !query.isEmpty {
            ContentUnavailableView.search(text: search)
        } else if mode == .store && store.catalogLoaded && !store.languages.isEmpty {
            ContentUnavailableView("All Voices Downloaded", systemImage: "checkmark.circle",
                                   description: Text("Every voice is on this device. A voice you delete comes back here."))
        } else {
            ProgressView("Loading…")
        }
    }

    // MARK: - filters (the store)

    @ToolbarContentBuilder
    private var filterMenu: some ToolbarContent {
        ToolbarItem {
            Menu {
                Picker("Voice Type", selection: $kind) {
                    Text("All").tag(StoreLanguageView.KindFilter.all)
                    Text("Premium", comment: "A voice made of real recordings").tag(StoreLanguageView.KindFilter.premium)
                    Text("Compact", comment: "A statistical voice").tag(StoreLanguageView.KindFilter.compact)
                }
                .pickerStyle(.inline)
                Picker("Gender", selection: $gender) {
                    Text("All").tag(StoreLanguageView.GenderFilter.all)
                    Text("Male").tag(StoreLanguageView.GenderFilter.male)
                    Text("Female").tag(StoreLanguageView.GenderFilter.female)
                }
                .pickerStyle(.inline)
                Picker("Sort By", selection: $order) {
                    Text("Name").tag(StoreLanguageView.Order.name)
                    Text("Size").tag(StoreLanguageView.Order.size)
                }
                .pickerStyle(.inline)
                if filtered || order != .name {
                    Divider()
                    Button("Show All Voices") { resetFilters() }
                }
            } label: {
                Label(filterTitle, systemImage: filtered || order != .name
                      ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
            }
            .help(filterTitle)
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
}

// MARK: - model

/// A language of the list, with the voices shown for it.
struct MacLanguage: Identifiable {
    let language: VoiceLanguage
    let voices: [MacVoice]
    var id: String { language.id }
    var hasPacks: Bool { voices.contains { if case .pack = $0 { true } else { false } } }
}

/// A voice of either list: one the user has (Fasih's or RHVoice's) or one to download.
enum MacVoice: Identifiable {
    case installed(FasihVoice)
    case installedCatalog(CatalogVoiceInfo)
    case pack(VoicePack)
    case catalog(CatalogLanguage, CatalogVoice)
    /// A neural voice (2.2), deleted with its model in the store.
    case neural(NeuralVoiceInfo)
    /// A Phonon voice (2.23), deleted with its model in the store.
    case phonon(PhononVoiceInfo)

    var id: String {
        switch self {
        case .neural(let v): "neural-" + v.id
        case .phonon(let v): "phonon-" + v.id
        case .installed(let v): "installed-" + v.id
        case .installedCatalog(let c): "rhvoice-" + c.key
        case .pack(let p): "pack-" + p.id
        case .catalog(let l, let v): "catalog-\(l.id)-\(v.id)"
        }
    }

    var name: String {
        switch self {
        case .installed(let v): v.displayName
        case .installedCatalog(let c): c.voiceName
        case .pack(let p): p.displayName
        case .catalog(_, let v): v.name
        case .neural(let v): v.displayName
        case .phonon(let v): v.displayName
        }
    }

    /// A voice the user has, for its details (nil for the store's).
    var ref: VoiceRef? {
        switch self {
        case .installed(let f): .fasih(f.id)
        case .installedCatalog(let c): .catalog(c.key)
        case .neural(let n): .neural(n.id)
        case .phonon(let p): .phonon(p.id)
        case .pack, .catalog: nil
        }
    }

    func matches(_ query: String) -> Bool {
        switch self {
        case .installed(let v): SearchText.matches(query, v.name, v.nameArabic)
        case .installedCatalog(let c): SearchText.matches(query, c.voiceName)
        case .pack(let p): SearchText.matches(query, p.name, p.arabicName)
        case .catalog(_, let v): SearchText.matches(query, v.name)
        case .neural(let v): SearchText.matches(query, v.name, v.nameArabic)
        case .phonon(let v): v.matches(query)
        }
    }
}

/// What can be done with a voice, in one place for its row, its menus and the list's commands.
@MainActor
struct VoiceActions {
    let model: AppModel
    let store: VoiceStore
    let speaker: Speaker

    /// The key the sample is known by while it plays.
    func sampleKey(_ v: MacVoice) -> String? {
        switch v {
        case .installed(let f): f.name
        case .installedCatalog(let c): c.key
        case .pack(let p): hasSample(p) ? p.name : nil
        case .catalog: nil
        case .neural(let v): v.id
        case .phonon(let v): v.id
        }
    }

    func isPlaying(_ v: MacVoice) -> Bool { sampleKey(v).map(speaker.isPlayingSample(of:)) ?? false }

    func hasSample(_ p: VoicePack) -> Bool { store.sampleURL(for: p) != nil || p.sampleUrl != nil }

    /// The id of its download or update.
    func downloadID(_ v: MacVoice) -> String {
        switch v {
        case .installed(let f): f.id
        case .installedCatalog(let c): c.key
        case .pack(let p): p.id
        case .catalog(let l, let c): store.catalogKey(l, c)
        case .neural(let v): v.id
        case .phonon(let v): v.id
        }
    }

    func phase(_ v: MacVoice) -> VoiceStore.Phase { store.phases[downloadID(v)] ?? .idle }
    func busy(_ v: MacVoice) -> Bool { store.isBusy(downloadID(v)) }

    /// Double-click or Return: the sample, or with no sample to play, the download.
    func primary(_ v: MacVoice) {
        if sampleKey(v) != nil { toggleSample(v) } else if !busy(v) { download(v) }
    }

    func toggleSample(_ v: MacVoice) {
        switch v {
        case .installed(let f):
            speaker.toggleSample(of: f.name) { speaker.playSample(of: f) }
        case .installedCatalog(let c):
            // the voice's name, then its language's name in that language ("Anna. Deutsch.")
            let own = c.languageCode.flatMap { Locale(identifier: $0).localizedString(forLanguageCode: $0) }
            let text = [c.voiceName, own.map { $0.prefix(1).uppercased() + $0.dropFirst() }].compactMap { $0 }.joined(separator: ". ") + "."
            speaker.toggleSample(of: c.key) { speaker.speak(text, secondary: c.voiceName) }
        case .pack(let p):
            if let file = store.sampleURL(for: p) {
                speaker.toggleSample(of: p.name, file: file)
            } else if p.sampleUrl != nil {
                speaker.toggleSample(of: p.name, load: { try await VoiceStore.onlineSample(for: p) }) {
                    AccessibilityNotification.Announcement(
                        String(localized: "The sample couldn’t be downloaded. Check your internet connection.")).post()
                }
            }
        case .catalog:
            break
        case .neural(let v):
            speaker.toggleSample(of: v.id) { speaker.playSample(of: v) }
        case .phonon(let v):
            speaker.toggleSample(of: v.id) { speaker.playSample(of: v) }
        }
    }

    func download(_ v: MacVoice) {
        switch v {
        case .pack(let p): store.install(p, quality: model.settings.engineQuality, offerUse: true)
        case .catalog(let l, let c): store.install(c, of: l)
        default: break
        }
    }

    func update(_ v: MacVoice) -> VoicePack? {
        if case .installed(let f) = v { return store.update(forVoice: f.id) }
        return nil
    }

    func cancel(_ v: MacVoice) { store.cancel(downloadID(v)) }

    /// An Arabic voice not yet the one Fasih speaks with in this app.
    func canUse(_ v: MacVoice) -> Bool {
        if case .installed(let f) = v { return f.isArabic && model.settings.voice != f.name }
        if case .neural(let n) = v { return n.language == "ar" && model.settings.voice != n.id }
        if case .phonon(let p) = v { return p.isArabic && model.settings.voice != p.id }
        return false
    }

    func isAppVoice(_ v: MacVoice) -> Bool {
        if case .installed(let f) = v { return model.settings.voice == f.name }
        if case .neural(let n) = v { return model.settings.voice == n.id }
        if case .phonon(let p) = v { return model.settings.voice == p.id }
        return false
    }

    func use(_ v: MacVoice) {
        switch v {
        case .installed(let f) where f.isArabic:
            model.settings.voice = f.name
            AccessibilityNotification.Announcement(String(localized: "Fasih now speaks with \(f.displayName) in this app.")).post()
        case .neural(let n) where n.language == "ar":
            model.settings.voice = n.id
            AccessibilityNotification.Announcement(String(localized: "Fasih now speaks with \(n.displayName) in this app.")).post()
        case .phonon(let p) where p.isArabic:
            model.settings.voice = p.id
            AccessibilityNotification.Announcement(String(localized: "Fasih now speaks with \(p.displayName) in this app.")).post()
        default:
            break
        }
    }

    /// A Fasih voice that can be saved as a voice pack: a downloaded one (from this Mac), or one of
    /// the store's (downloaded to be saved). Voices that came with the app and RHVoice's cannot.
    func savable(_ v: MacVoice) -> VoicePack? {
        switch v {
        case .installed(let f): store.installed[f.id]
        case .pack(let p): p
        default: nil
        }
    }

    /// A downloaded voice, which can be deleted (one that came with the app cannot).
    func removable(_ v: MacVoice) -> RemovableVoice? {
        switch v {
        case .installed(let f): store.installed[f.id].map { .pack($0) }
        case .installedCatalog(let c): .catalog(c)
        case .phonon(let p) where p.isAdded: .phonon(p)
        default: nil
        }
    }
}

// MARK: - rows

/// A voice's row: its avatar, name, details and description, then its buttons.
struct MacVoiceRow: View {
    let voice: MacVoice
    let actions: VoiceActions
    let onRemove: (RemovableVoice) -> Void
    /// Get Info (ⓘ), for a voice the user has.
    let onInfo: () -> Void
    /// The row the premium voices' tip points to.
    var showsTip = false
    @Environment(VoiceStore.self) private var store
    @Environment(VoiceNetworks.self) private var networks

    private var phase: VoiceStore.Phase { actions.phase(voice) }
    private var playing: Bool { actions.isPlaying(voice) }
    private var loading: Bool { playing && actions.speaker.sampleLoading }

    private var details: [String] {
        switch voice {
        case .installed(let v):
            // a premium voice's network in brief ("Network On", "Learning… 40%")
            let network = store.installed[v.id].flatMap { $0.isPremium ? networks.badge($0) : nil }
            return Format.tags(VoiceDetails.rowTags(voice: v, language: false, network: network))
        case .installedCatalog(let c):
            // 2.2: an RHVoice Turkish voice is silent while a Fasih Turkish voice is installed
            return ["RHVoice"] + [store.unavailableNote(c)].compactMap { $0 }
        case .pack(let p):
            return [Format.gender(p.gender), Format.voiceKind(premium: p.isPremium), Format.bytes(Int64(p.size))]
        case .catalog(_, let v):
            return [v.ctry2code.flatMap { Locale.current.localizedString(forRegionCode: $0) }, "RHVoice"].compactMap { $0 }
        case .neural(let v):
            return [Format.neural, v.model.title]
        case .phonon(let v):
            return [v.languageName(among: store.phonon.voices), v.genderName, Format.phonon].compactMap { $0 }
        }
    }

    private var description: String? {
        switch voice {
        case .installed(let v): v.localizedDescription.isEmpty ? nil : v.localizedDescription
        case .pack(let p): p.localizedDescription.isEmpty ? nil : p.localizedDescription
        default: nil
        }
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            avatar
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(voice.name).font(.body.weight(.semibold))
                    if actions.isAppVoice(voice) {
                        Text("Used in This App").font(.caption).foregroundStyle(.secondary)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(.quaternary, in: .capsule)
                    }
                    if actions.update(voice) != nil && !actions.busy(voice) {
                        Text("Update Available").font(.caption).foregroundStyle(Color.fasihAccent)
                    }
                }
                Text(details.joined(separator: " · ")).font(.callout).foregroundStyle(.secondary)
                if let description {
                    Text(description).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                DownloadProgressView(phase: phase, name: voice.name)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // VoiceOver reads the voice as one text: its name, details, state and description.
            // All of it is the label: VoiceOver on Mac reads a text's value before its label, and
            // the name would come last.
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isStaticText)
            .accessibilityLabel(Text(verbatim: Format.spoken([voice.name, spokenValue])))
            controls
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
    }

    /// A button's name with the voice's ("Play Sample, Aisha"), so the buttons of different
    /// voices are told apart in VoiceOver's lists of items.
    private func named(_ action: String) -> Text {
        Text(verbatim: Format.spoken([action, voice.name]))
    }

    private var spokenValue: String {
        Format.spoken(details + [
            actions.isAppVoice(voice) ? String(localized: "used in this app") : nil,
            !actions.busy(voice) && actions.update(voice) != nil ? String(localized: "Update Available") : nil,
            DownloadProgressView.summary(phase),
            loading ? String(localized: "Loading Sample…") : playing ? String(localized: "Playing") : nil,
            description,
        ])
    }

    @ViewBuilder
    private var avatar: some View {
        switch voice {
        case .installed(let v): VoiceAvatar(name: v.displayName, female: v.isFemale, size: 34)
        case .pack(let p): VoiceAvatar(name: p.displayName, female: p.gender == "female", size: 34)
        case .neural(let v): VoiceAvatar(name: v.displayName, female: false, size: 34)
        case .phonon(let v): VoiceAvatar(name: v.displayName, female: v.gender == "female", size: 34)
        default:
            Image(systemName: "globe")
                .font(.body.bold())
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(Color.fasihDeep, in: .circle)
                .accessibilityHidden(true)
        }
    }

    /// Play Sample, then Download, Update or Cancel, then Get Info (ⓘ).
    @ViewBuilder
    private var controls: some View {
        HStack(spacing: 8) {
            if actions.sampleKey(voice) != nil {
                Button { actions.toggleSample(voice) } label: {
                    if loading {
                        Label { Text("Loading Sample…") } icon: { ProgressView().controlSize(.mini) }
                    } else {
                        Label(playing ? "Stop Sample" : "Play Sample", systemImage: playing ? "stop.fill" : "play.fill")
                    }
                }
                .accessibilityLabel(named(loading ? String(localized: "Loading Sample…")
                                          : playing ? String(localized: "Stop Sample") : String(localized: "Play Sample")))
            }
            switch phase {
            case .queued, .downloading:
                Button("Cancel", role: .cancel) { actions.cancel(voice) }
                    .accessibilityLabel(named(actions.removable(voice) == nil ? String(localized: "Cancel Download") : String(localized: "Cancel Update")))
            case .installing:
                ProgressView().controlSize(.small)
            default:
                switch voice {
                case .pack, .catalog:
                    Button("Download") { actions.download(voice) }
                        .buttonStyle(.borderedProminent)
                        .accessibilityLabel(named(String(localized: "Download")))
                default:
                    if let update = actions.update(voice) {
                        Button("Update") { actions.store.install(update, quality: actions.model.settings.engineQuality) }
                            .accessibilityLabel(named(String(localized: "Update")))
                    }
                }
            }
            if voice.ref != nil {
                // the voice's details in the inspector: Use in This App, Save Voice, Delete and the rest
                VoiceInfoButton(name: voice.name, tip: showsTip ? VoiceNetworkTip() : nil, action: onInfo)
                    .controlSize(.regular)
            }
        }
        .controlSize(.small)
        .labelStyle(.titleAndIcon)
    }
}

/// A voice's commands, for its More menu and the list's context menu.
struct MacVoiceMenu: View {
    let voice: MacVoice
    let actions: VoiceActions
    let includeSample: Bool
    let onRemove: (RemovableVoice) -> Void
    /// Get Info, for a voice the user has.
    var onInfo: (() -> Void)?
    @Environment(\.saveVoices) private var saveVoices

    var body: some View {
        if includeSample, actions.sampleKey(voice) != nil {
            let playing = actions.isPlaying(voice)
            Button(playing ? "Stop Sample" : "Play Sample") { actions.toggleSample(voice) }
        }
        if let onInfo {
            Button("Get Info", action: onInfo)
                .keyboardShortcut("i", modifiers: .command)
        }
        if actions.canUse(voice) {
            Button("Use in This App") { actions.use(voice) }
        }
        switch actions.phase(voice) {
        case .queued, .downloading:
            Button(actions.removable(voice) == nil ? "Cancel Download" : "Cancel Update") { actions.cancel(voice) }
        case .installing:
            EmptyView()
        default:
            if includeSample {
                switch voice {
                case .pack, .catalog: Button("Download") { actions.download(voice) }
                default:
                    if let update = actions.update(voice) {
                        Button("Update") { actions.store.install(update, quality: actions.model.settings.engineQuality) }
                    }
                }
            }
            if let p = actions.savable(voice), let saveVoices {
                Button("Save Voice…") { saveVoices([p]) }
            }
            if let r = actions.removable(voice) {
                Divider()
                Button("Delete…", role: .destructive) { onRemove(r) }
            }
        }
    }
}

/// The context menu of several selected voices: what can be done to them all at once (the add-on's
/// Install, Save and Remove acting on the checked voices). Several voices download one after the other.
struct MacVoicesMenu: View {
    let voices: [MacVoice]
    let actions: VoiceActions
    let onRemove: ([RemovableVoice]) -> Void
    @Environment(\.saveVoices) private var saveVoices

    var body: some View {
        let idle = voices.filter { !actions.busy($0) }
        let packs = idle.compactMap { v -> VoicePack? in if case .pack(let p) = v { p } else { nil } }
        let catalog = idle.filter { if case .catalog = $0 { true } else { false } }
        let savable = voices.compactMap(actions.savable)
        let removable = idle.compactMap(actions.removable)
        if packs.count + catalog.count > 0 {
            Button("Download \(packs.count + catalog.count) Voices") {
                actions.store.installAll(packs, quality: actions.model.settings.engineQuality)
                catalog.forEach(actions.download)
            }
        }
        if !savable.isEmpty, let saveVoices {
            Button("Save \(savable.count) Voices…") { saveVoices(savable) }
        }
        if !removable.isEmpty {
            Divider()
            Button("Delete \(removable.count) Voices…", role: .destructive) { onRemove(removable) }
        }
    }
}
#endif
