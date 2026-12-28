import FasihEngine
import FasihKit
import FasihNeural
import FasihPhonon
import SwiftUI

/// Voices: the user's voices by language, then the voice store. The search field finds a
/// language (to open) or a voice (to play, use or delete right there). A downloaded voice
/// leaves the store and joins the user's voices.
///
/// Every voice is one element for VoiceOver, so a list is one swipe per voice: activating it
/// plays its sample (and again stops it), its details and description are its value, and what
/// else can be done with it (use, update, delete, download) is in its actions. Sighted users
/// have the same as buttons, a menu and a context menu.
struct VoicesView: View {
    @Environment(VoiceStore.self) private var store
    @State private var confirmRemove: RemovableVoice?
    @State private var search = ""
    @State private var importing: VoiceFileRequest?
    /// The voice whose details are open (its info button).
    @State private var details: VoiceRef?

    var body: some View {
        let query = SearchText.normalize(search)
        let groups = store.installedLanguages
        PairedSections(kind: .list) {
            if query.isEmpty {
                Section {
                    ForEach(groups) { group in
                        NavigationLink {
                            InstalledLanguageView(language: group.language)
                        } label: {
                            LanguageRow(name: group.language.displayName, count: group.count)
                        }
                    }
                } header: {
                    Text("Installed Voices").headerStyle()
                } footer: {
                    Text(String(localized: "Arabic voices are available to VoiceOver and \(SystemNames.spokenContent) on this \(DeviceKind.current.name). English and French voices read the parts of a text that are not in Arabic."))
                        .footnoteStyle()
                }
            } else {
                results(for: query, in: groups)
            }
        } secondary: {
            if query.isEmpty {
                Section {
                    NavigationLink("Voice Store") { VoiceStoreView() }
                } footer: {
                    Text("Download voices in Arabic and other languages.").footnoteStyle()
                }
            }
        }
        .navigationTitle("Voices")
        #if os(iOS)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Search Languages or Voices"))
        #else
        .searchable(text: $search, prompt: Text("Search Languages or Voices"))
        #endif
        .refreshable { await store.loadFasihCatalog() }
        .task { if !store.catalogLoaded { await store.loadFasihCatalog() } }
        .task(id: query) { await SearchAnnouncement.results(resultCount(query, groups), for: query) }
        .removeVoiceDialog($confirmRemove)
        .navigationDestination(item: $details) { VoiceDetailsView(voice: $0) }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Install a Voice from a File", systemImage: "square.and.arrow.down.on.square") { importing = .any }
            }
        }
        .installVoiceFile($importing)
    }

    /// The languages and the voices a search finds; a voice is the same row as in its language.
    @ViewBuilder
    private func results(for query: String, in groups: [InstalledLanguage]) -> some View {
        let languages = groups.filter { $0.language.matches(query) }
        let voices = groups.flatMap(\.voices).filter { SearchText.matches(query, $0.name, $0.nameArabic) }
        let neural = groups.flatMap(\.neuralVoices).filter { SearchText.matches(query, $0.name, $0.nameArabic) }
        let tiny = groups.flatMap(\.tinyVoices).filter { $0.matchesInstalled(query) }
        let phonon = groups.flatMap(\.phononVoices).filter { $0.matches(query) }
        let catalog = groups.flatMap(\.catalogVoices).filter { SearchText.matches(query, $0.voiceName) }
        if !languages.isEmpty {
            Section {
                ForEach(languages) { group in
                    NavigationLink {
                        InstalledLanguageView(language: group.language)
                    } label: {
                        LanguageRow(name: group.language.displayName, count: group.count)
                    }
                }
            } header: {
                Text("Languages").headerStyle()
            }
        }
        if !voices.isEmpty || !neural.isEmpty || !phonon.isEmpty || !tiny.isEmpty || !catalog.isEmpty {
            Section {
                ForEach(voices, id: \.installedRowID) { voice in
                    InstalledVoiceRow(voice: voice) { confirmRemove = .pack($0) } onInfo: { details = .fasih(voice.id) }
                }
                ForEach(neural) { voice in
                    NeuralVoiceRow(voice: voice) { details = .neural(voice.id) }
                }
                ForEach(phonon) { voice in
                    PhononVoiceRow(voice: voice) { confirmRemove = .phonon(voice) } onInfo: { details = .phonon(voice.id) }
                }
                ForEach(tiny) { voice in
                    InstalledTinyVoiceRow(voice: voice) { details = .tiny(voice.id) }
                }
                ForEach(catalog, id: \.key) { voice in
                    InstalledCatalogVoiceRow(voice: voice) { confirmRemove = .catalog(voice) } onInfo: { details = .catalog(voice.key) }
                }
            } header: {
                Text("Voices").headerStyle()
            }
        }
        if languages.isEmpty && voices.isEmpty && neural.isEmpty && phonon.isEmpty && tiny.isEmpty && catalog.isEmpty {
            ContentUnavailableView.search(text: search).listRowBackground(Color.clear)
        }
    }

    private func resultCount(_ query: String, _ groups: [InstalledLanguage]) -> Int {
        guard !query.isEmpty else { return 0 }
        return groups.filter { $0.language.matches(query) }.count
            + groups.flatMap(\.voices).filter { SearchText.matches(query, $0.name, $0.nameArabic) }.count
            + groups.flatMap(\.neuralVoices).filter { SearchText.matches(query, $0.name, $0.nameArabic) }.count
            + groups.flatMap(\.tinyVoices).filter { $0.matchesInstalled(query) }.count
            + groups.flatMap(\.phononVoices).filter { $0.matches(query) }.count
            + groups.flatMap(\.catalogVoices).filter { SearchText.matches(query, $0.voiceName) }.count
    }
}

/// The user's voices in one language.
struct InstalledLanguageView: View {
    let language: VoiceLanguage
    @Environment(VoiceStore.self) private var store
    @Environment(\.saveVoices) private var saveVoices
    @State private var confirmRemove: RemovableVoice?
    @State private var confirmRemoveAll: [RemovableVoice]?
    /// The voice whose details are open (its info button).
    @State private var details: VoiceRef?
    /// Select: several downloaded voices are saved or deleted together (the add-on's checked voices).
    @State private var selecting = false
    @State private var selected: Set<String> = []

    /// A bundled Fasih voice may be exported, but can never be deleted.
    struct Choice: Identifiable {
        let id: String
        let name: String
        let details: String
        let removable: RemovableVoice?
        let pack: VoicePack?

        init(_ voice: RemovableVoice, details: String) {
            self.id = voice.id
            self.name = voice.name
            self.details = details
            self.removable = voice
            self.pack = nil
        }

        init(_ pack: VoicePack, bundled: Bool) {
            id = "pack-" + pack.id
            name = pack.displayName
            details = Format.spoken([Format.gender(pack.gender), Format.voiceKind(premium: pack.isPremium),
                                     bundled ? String(localized: "Included") : nil])
            self.pack = pack
            removable = bundled ? nil : .pack(pack)
        }
    }

    private func choices(_ group: InstalledLanguage) -> [Choice] {
        group.voices.compactMap { voice in
            store.exportable(voice).map { Choice($0, bundled: voice.bundled) }
        } + group.phononVoices.filter(\.isAdded).map { Choice(.phonon($0), details: Format.phonon) }
            + group.catalogVoices.map { Choice(.catalog($0), details: "RHVoice") }
    }

    var body: some View {
        let group = store.installedLanguages.first { $0.id == language.id }
        let choices = group.map(choices) ?? []
        let chosen = choices.filter { selected.contains($0.id) }
        List {
            if let group, group.count > 0 {
                if selecting {
                    Section {
                        ForEach(choices) { c in
                            SelectableVoiceRow(name: c.name, details: c.details, isSelected: selected.contains(c.id)) {
                                if selected.contains(c.id) { selected.remove(c.id) } else { selected.insert(c.id) }
                            }
                        }
                    } header: {
                        Text("\(chosen.count) Selected").headerStyle()
                    } footer: {
                        Text("Save Fasih voices as voice packs or NVDA add-ons.").footnoteStyle()
                    }
                } else {
                    Section {
                        // the premium voices' tip points to the first one's info button
                        let tipped = group.voices.first(where: \.isPremium)?.id
                        // ids unique across sections: an installed voice and its pack share an id,
                        // and a Mac list reuses rows with the same id
                        ForEach(group.voices, id: \.installedRowID) { voice in
                            InstalledVoiceRow(voice: voice, onRemove: { confirmRemove = .pack($0) },
                                              onInfo: { details = .fasih(voice.id) }, showsTip: voice.id == tipped)
                        }
                        // 2.2: the neural voices, deleted with their model in the Voice Store; 2.23: the Phonon voices too
                        ForEach(group.neuralVoices) { voice in
                            NeuralVoiceRow(voice: voice) { details = .neural(voice.id) }
                        }
                        ForEach(group.phononVoices) { voice in
                            PhononVoiceRow(voice: voice) { confirmRemove = .phonon(voice) } onInfo: { details = .phonon(voice.id) }
                        }
                        ForEach(group.tinyVoices) { voice in
                            InstalledTinyVoiceRow(voice: voice) { details = .tiny(voice.id) }
                        }
                        ForEach(group.catalogVoices, id: \.key) { voice in
                            InstalledCatalogVoiceRow(voice: voice) { confirmRemove = .catalog(voice) } onInfo: { details = .catalog(voice.key) }
                        }
                    } header: {
                        Text("\(group.count) Voices").headerStyle()
                    }
                }
            } else {
                ContentUnavailableView("No Voices", systemImage: "waveform",
                                       description: Text("Voices you download in this language appear here."))
                    .listRowBackground(Color.clear)
            }
        }
        .navigationTitle(language.displayName)
        .toolbar {
            if !choices.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Button(selecting ? "Done" : "Select") {
                        selecting.toggle()
                        selected = []
                    }
                }
            }
            #if os(iOS)
            if selecting {
                ToolbarItem(placement: .topBarLeading) {
                    Button(chosen.count == choices.count ? "Deselect All" : "Select All") {
                        selected = chosen.count == choices.count ? [] : Set(choices.map(\.id))
                    }
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    let packs = chosen.compactMap(\.pack)
                    Button("Save \(packs.count) Voices") { saveVoices?.callAsFunction(packs); selecting = false; selected = [] }
                        .disabled(packs.isEmpty)
                    Spacer()
                    let removable = chosen.compactMap(\.removable)
                    Button("Delete \(removable.count) Voices", role: .destructive) { confirmRemoveAll = removable }
                        .disabled(removable.isEmpty)
                }
            }
            #endif
        }
        #if os(iOS)
        // the tab bar would cover Save and Delete, as Select's own bar takes its place
        .toolbarVisibility(selecting ? .hidden : .automatic, for: .tabBar)
        #endif
        .onChange(of: "\(store.revision)-\(store.phonon.revision)") { selected = selected.intersection(Set(choices.map(\.id))) }
        .removeVoiceDialog($confirmRemove)
        .removeVoicesDialog($confirmRemoveAll)
        .navigationDestination(item: $details) { VoiceDetailsView(voice: $0) }
    }
}

/// A language in a list: its name, and how many voices it has.
struct LanguageRow: View {
    let name: String
    let count: Int
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // side by side; one under the other at the accessibility sizes, so no word is cut
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout())
        layout {
            Text(name)
            if !stacked { Spacer() }
            Text("\(count) Voices").foregroundStyle(.fasihSecondary)
        }
        // a link reads its label as one element already; this keeps the two in one on Mac too
        .accessibilityElement(children: .combine)
    }
}

/// Says, once the typing pauses, how many results a search finds (quietly, after VoiceOver
/// has read what was typed).
enum SearchAnnouncement {
    @MainActor
    static func results(_ count: Int, for query: String) async {
        guard !query.isEmpty else { return }
        try? await Task.sleep(for: .milliseconds(900))
        guard !Task.isCancelled else { return }
        var text = AttributedString(String(localized: "\(count) Results"))
        text.accessibilitySpeechAnnouncementPriority = .low
        AccessibilityNotification.Announcement(text).post()
    }
}

// MARK: - deleting

/// A downloaded voice the user asked to delete.
enum RemovableVoice: Identifiable {
    case pack(VoicePack)
    case catalog(CatalogVoiceInfo)
    /// A Phonon voice the user added from a file (3.0).
    case phonon(PhononVoiceInfo)

    var id: String {
        switch self {
        case .pack(let p): "pack-" + p.id
        case .catalog(let c): "rhvoice-" + c.key
        case .phonon(let v): "phonon-" + v.id
        }
    }

    /// The user's own Phonon voice: no download brings it back, only its file.
    var isAddedPhonon: Bool { if case .phonon = self { true } else { false } }

    var name: String {
        switch self {
        case .pack(let p): p.displayName
        case .catalog(let c): c.voiceName
        case .phonon(let v): v.displayName
        }
    }
}

extension View {
    /// Asks before deleting a downloaded voice (a premium voice is a 150-230 MB download).
    func removeVoiceDialog(_ voice: Binding<RemovableVoice?>) -> some View {
        modifier(RemoveVoiceDialog(voice: voice))
    }

    /// Asks once before deleting several voices (the add-on's Remove acting on the checked voices).
    func removeVoicesDialog(_ voices: Binding<[RemovableVoice]?>) -> some View {
        modifier(RemoveVoicesDialog(voices: voices))
    }
}

private struct RemoveVoicesDialog: ViewModifier {
    @Binding var voices: [RemovableVoice]?
    @Environment(AppModel.self) private var model
    @Environment(VoiceStore.self) private var store
    @Environment(VoiceSyncModel.self) private var sync

    func body(content: Content) -> some View {
        content.confirmationDialog(Text("Delete \(voices?.count ?? 0) Voices?"),
                                   isPresented: Binding(get: { voices != nil }, set: { if !$0 { voices = nil } }),
                                   titleVisibility: .visible, presenting: voices) { list in
            if list.contains(where: sync.isSynced) {
                // with iCloud: on this device only, or on all the user's devices
                Button("Remove from This Device", role: .destructive) { delete(list, everywhere: false) }
                Button("Delete from All Devices", role: .destructive) { delete(list, everywhere: true) }
            } else {
                Button("Delete \(list.count) Voices", role: .destructive) { delete(list, everywhere: false) }
            }
        } message: { list in
            Text(Format.spoken(list.map(\.name)) + "\n" + (list.contains(where: sync.isSynced)
                ? String(localized: "These voices are in iCloud. Remove them from this device only, or delete them from all your devices.")
                : list.contains(where: \.isAddedPhonon)
                ? String(localized: "To use a voice you added again, you’ll need its file.")
                : String(localized: "You can download them again at any time.")))
        }
    }

    private func delete(_ list: [RemovableVoice], everywhere: Bool) {
        if everywhere { sync.deletedEverywhere(list) } else { sync.deletedHere(list.filter(sync.isSynced)) }
        var s = model.settings
        store.removeAll(list, settings: &s)
        model.settings = s
        voices = nil
    }
}

private struct RemoveVoiceDialog: ViewModifier {
    @Binding var voice: RemovableVoice?
    @Environment(AppModel.self) private var model
    @Environment(VoiceStore.self) private var store
    @Environment(VoiceSyncModel.self) private var sync

    func body(content: Content) -> some View {
        content.confirmationDialog(Text("Delete “\(voice?.name ?? "")”?"),
                                   isPresented: Binding(get: { voice != nil }, set: { if !$0 { voice = nil } }),
                                   titleVisibility: .visible, presenting: voice) { voice in
            if sync.isSynced(voice) {
                // with iCloud: on this device only, or on all the user's devices
                Button("Remove from This Device", role: .destructive) { delete(voice, everywhere: false) }
                Button("Delete from All Devices", role: .destructive) { delete(voice, everywhere: true) }
            } else {
                Button("Delete Voice", role: .destructive) { delete(voice, everywhere: false) }
            }
        } message: { voice in
            if sync.isSynced(voice) {
                Text("This voice is in iCloud. Remove it from this device only, or delete it from all your devices.")
            } else {
                switch voice {
                case .pack: Text("You can download it again at any time from the Voice Store.")
                case .catalog: Text("You can download it again at any time.")
                case .phonon: Text("To use this voice again, you’ll need its file.")
                }
            }
        }
    }

    private func delete(_ voice: RemovableVoice, everywhere: Bool) {
        if sync.isSynced(voice) {
            if everywhere { sync.deletedEverywhere([voice]) } else { sync.deletedHere([voice]) }
        }
        var s = model.settings
        switch voice {
        case .pack(let p): store.remove(p, settings: &s)
        case .catalog(let c): store.remove(c, settings: &s)
        case .phonon(let v): store.phonon.remove(v, settings: &s)
        }
        model.settings = s
    }
}

// MARK: - installed voices

/// A voice the user has. Activating the row plays a few words in that voice (again: stops
/// them). An Arabic voice can be made the voice Fasih speaks with in this app (VoiceOver's own
/// voice is chosen in its settings); a downloaded voice can be updated and deleted. Its info
/// button (ⓘ), a separate element after the row, opens its details.
struct InstalledVoiceRow: View {
    let voice: FasihVoice
    let onRemove: (VoicePack) -> Void
    let onInfo: () -> Void
    /// The row the premium voices' tip points to (the first premium voice of the list).
    var showsTip = false
    @Environment(\.saveVoices) private var saveVoices
    @Environment(AppModel.self) private var model
    @Environment(VoiceStore.self) private var store
    @Environment(VoiceNetworks.self) private var networks
    @Environment(Speaker.self) private var speaker
    @Environment(\.dynamicTypeSize) private var typeSize

    private var isAppVoice: Bool { model.settings.voice == voice.name }
    private var canUse: Bool { voice.isArabic && !isAppVoice }
    /// The downloaded pack (nil for a voice that came with the app).
    private var pack: VoicePack? { store.installed[voice.id] }
    private var update: VoicePack? { store.update(forVoice: voice.id) }
    private var phase: VoiceStore.Phase { store.phases[voice.id] ?? .idle }
    private var busy: Bool { store.isBusy(voice.id) }
    private var playing: Bool { speaker.isPlayingSample(of: voice.name) }
    /// A premium voice's network in brief ("Network On", "Learning… 40%").
    private var network: VoiceDetails.NetworkBadge? { pack.flatMap { $0.isPremium ? networks.badge($0) : nil } }

    private var details: [String] {
        Format.tags(VoiceDetails.rowTags(voice: voice, language: true, network: network))
    }

    var body: some View {
        HStack(spacing: 4) {
            row
            VoiceInfoButton(name: voice.displayName, tip: showsTip ? VoiceNetworkTip() : nil, action: onInfo)
        }
    }

    /// Everything but the info button: one element for VoiceOver.
    private var row: some View {
        VStack(alignment: .leading, spacing: 8) {
            if typeSize.isAccessibilitySize {
                // the text across the row, the buttons under it (no avatar)
                Button(action: toggleSample) { info.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect) }
                    .buttonStyle(.plain)
                HStack {
                    SampleSymbol(playing: playing, loading: false)
                    Spacer()
                    trailingControls
                }
            } else {
                HStack(spacing: 12) {
                    Button(action: toggleSample) {
                        HStack(spacing: 12) {
                            VoiceAvatar(name: voice.displayName, female: voice.isFemale)
                            info
                            Spacer(minLength: 8)
                            SampleSymbol(playing: playing, loading: false)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    trailingControls
                }
            }
            DownloadProgressView(phase: phase, name: voice.displayName)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(voice.displayName))
        .accessibilityValue(Text(spokenValue))
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(isDownloading || isLearning ? .updatesFrequently : [])
        .accessibilityHint(playing ? Text("Stops the sample.") : Text("Plays a sample."))
        .accessibilityAction { toggleSample() }
        .accessibilityActions { accessibilityActionList }
        .contextMenu {
            Button(playing ? "Stop Sample" : "Play Sample", systemImage: playing ? "stop" : "play") { toggleSample() }
            actions
        }
    }

    private var isDownloading: Bool { if case .downloading = phase { true } else { false } }
    private var isLearning: Bool { if case .learning = network { true } else { false } }

    /// The name, the details, the description, and what is special about the voice.
    private var info: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(voice.displayName).font(.headline)
            Text(details.joined(separator: " · ")).font(.subheadline).foregroundStyle(.fasihSecondary)
            if !voice.localizedDescription.isEmpty {
                Text(voice.localizedDescription).font(.footnote).foregroundStyle(.fasihSecondary)
            }
            if isAppVoice {
                Label("Used in This App", systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.fasihAccent)
            }
            if update != nil && !busy {
                Text("Update Available").font(.caption.weight(.semibold)).foregroundStyle(Color.fasihAccent)
            }
        }
    }

    /// VoiceOver's actions, most used first and Delete last. VoiceOver lists the actions of a
    /// group in the opposite order they are declared in (as it does a row's swipe actions), so
    /// they are declared last to first. More Info, as the info button after the row.
    @ViewBuilder
    private var accessibilityActionList: some View {
        switch phase {
        case .queued, .downloading: Button("Cancel Update") { store.cancel(voice.id) }
        case .installing: EmptyView()
        default:
            if let pack { Button("Delete") { onRemove(pack) } }
            if let pack = store.exportable(voice), let saveVoices { Button("Save Voice") { saveVoices([pack]) } }
            if let update { Button("Update") { store.install(update, quality: model.settings.engineQuality) } }
        }
        Button("More Info", action: onInfo)
        if canUse { Button("Use in This App") { use() } }
    }

    /// The details, the state, then the description, as the row shows them.
    private var spokenValue: String {
        Format.spoken(details + [
            isAppVoice ? String(localized: "used in this app") : nil,
            !busy && update != nil ? String(localized: "Update Available") : nil,
            DownloadProgressView.summary(phase),
            playing ? String(localized: "Playing") : nil,
            voice.localizedDescription,
        ])
    }

    /// The buttons a sighted user sees beside the info button: Update (or Cancel while
    /// updating). The other actions are in the voice's details and its context menu.
    @ViewBuilder
    private var trailingControls: some View {
        switch phase {
        case .queued, .downloading:
            Button("Cancel", role: .cancel) { store.cancel(voice.id) }
                .buttonStyle(.bordered).controlSize(.small)
        case .installing:
            ProgressView().controlSize(.small)
        default:
            if let update {
                Button("Update") { store.install(update, quality: model.settings.engineQuality) }
                    .buttonStyle(.bordered).controlSize(.small)
            }
        }
    }

    @ViewBuilder
    private var actions: some View {
        if canUse {
            Button("Use in This App", systemImage: "checkmark.circle") { use() }
        }
        switch phase {
        case .queued, .downloading:
            Button("Cancel Update", systemImage: "xmark.circle") { store.cancel(voice.id) }
        case .installing:
            EmptyView()
        default:
            if let update {
                Button("Update", systemImage: "arrow.down.circle") { store.install(update, quality: model.settings.engineQuality) }
            }
            if let pack = store.exportable(voice), let saveVoices {
                Button("Save Voice…", systemImage: "square.and.arrow.up") { saveVoices([pack]) }
            }
            if let pack {
                Button("Delete", systemImage: "trash", role: .destructive) { onRemove(pack) }
            }
        }
    }

    private func use() {
        guard voice.isArabic else { return }
        model.settings.voice = voice.name
        AccessibilityNotification.Announcement(String(localized: "Fasih now speaks with \(voice.displayName) in this app.")).post()
    }

    private func toggleSample() {
        speaker.toggleSample(of: voice.name) { speaker.playSample(of: voice) }
    }
}

/// A downloaded RHVoice voice (another language). Activating it says the voice's name and its
/// language's name, in its language; its info button opens its details.
struct InstalledCatalogVoiceRow: View {
    let voice: CatalogVoiceInfo
    let onRemove: () -> Void
    let onInfo: () -> Void
    @Environment(Speaker.self) private var speaker
    @Environment(VoiceStore.self) private var store

    private var playing: Bool { speaker.isPlayingSample(of: voice.key) }
    // 2.2: an RHVoice Turkish voice is silent while a Fasih Turkish voice is installed
    private var details: [String] { [voice.languageDisplayName, "RHVoice"] + [store.unavailableNote(voice)].compactMap { $0 } }

    var body: some View {
        HStack(spacing: 4) {
            Button(action: toggleSample) {
                SampleRow(playing: playing) {
                    Image(systemName: "globe")
                        .font(.title3.bold())
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Color.fasihDeep, in: .circle)
                        .accessibilityHidden(true)
                } info: {
                    Text(voice.voiceName).font(.headline)
                    Text(details.joined(separator: " · ")).font(.subheadline).foregroundStyle(.fasihSecondary)
                }
            }
            .buttonStyle(.plain)
            .padding(.vertical, 4)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(voice.voiceName))
            .accessibilityValue(Text(Format.spoken(details + [playing ? String(localized: "Playing") : nil])))
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(playing ? Text("Stops the sample.") : Text("Plays a sample."))
            .accessibilityAction { toggleSample() }
            .accessibilityActions {
                Button("Delete", action: onRemove)
                Button("More Info", action: onInfo)
            }
            .contextMenu {
                Button(playing ? "Stop Sample" : "Play Sample", systemImage: playing ? "stop" : "play") { toggleSample() }
                Button("Delete", systemImage: "trash", role: .destructive, action: onRemove)
            }
            VoiceInfoButton(name: voice.voiceName, action: onInfo)
        }
    }

    /// The voice's name, then its language's name in that language ("Anna. Deutsch."), read by
    /// the voice as the secondary voice.
    private func toggleSample() {
        let code = voice.languageCode
        let own = code.flatMap { Locale(identifier: $0).localizedString(forLanguageCode: $0) }
        let text = [voice.voiceName, own.map { $0.prefix(1).uppercased() + $0.dropFirst() }].compactMap { $0 }.joined(separator: ". ") + "."
        speaker.toggleSample(of: voice.key) { speaker.speak(text, secondary: voice.voiceName) }
    }
}

/// What the button of a voice's row shows (a neural, Phonon or RHVoice voice): its avatar, its name and what is said of
/// it, and the sample's symbol. At the accessibility sizes, as Fasih's own voices' rows: no avatar, the text across the
/// row and the symbol under it, so a long name is not broken to make room for the symbol.
struct SampleRow<Avatar: View, Info: View>: View {
    let playing: Bool
    @ViewBuilder let avatar: Avatar
    @ViewBuilder let info: Info
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    text
                    SampleSymbol(playing: playing, loading: false)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 12) {
                    avatar
                    text
                    Spacer(minLength: 8)
                    SampleSymbol(playing: playing, loading: false)
                }
            }
        }
        .contentShape(.rect)
    }

    private var text: some View { VStack(alignment: .leading, spacing: 3) { info } }
}

/// The play or stop symbol at the end of a voice's row (the row itself is the button).
struct SampleSymbol: View {
    let playing: Bool
    let loading: Bool

    var body: some View {
        Group {
            if loading {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: playing ? "stop.circle.fill" : "play.circle.fill")
                    .font(.title2)
                    .foregroundStyle(Color.fasihAccent)
                    .contentTransition(.symbolEffect(.replace))
            }
        }
        .frame(minWidth: 28)
        .accessibilityHidden(true)
    }
}

extension Speaker {
    /// A few words in the voice's own language, spoken by that voice: the sample of any voice
    /// the user has, also one that came with no recorded sample.
    func playSample(of voice: FasihVoice) {
        switch voice.language {
        case "ar":
            let one = voice.isFemale ? "إحدى" : "أحد"
            speak("مرحبًا، أنا \(voice.nameArabic)، \(one) أصوات فصيح. يسعدني أن أقرأ لك.", voice: voice.name)
        case "fr":
            speak("Bonjour, je suis \(voice.name), une voix française de Fasih.", secondary: voice.name)
        default:
            speak("Hello, I am \(voice.name), a voice of Fasih.", secondary: voice.name)
        }
    }
}

// MARK: - progress

/// Size, speed, time elapsed and time remaining. The amount is the element's value, which
/// VoiceOver reads at its own pace.
struct DownloadProgressView: View {
    let phase: VoiceStore.Phase
    let name: String

    var body: some View {
        switch phase {
        case .downloading(let progress):
            let p = progress.value
            VStack(alignment: .leading, spacing: 4) {
                if let f = p.fraction {
                    ProgressView(value: f)
                } else {
                    ProgressView()
                }
                Text(detail(p)).font(.caption).foregroundStyle(.fasihSecondary).monospacedDigit()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Downloading \(name)"))
            .accessibilityValue(Text(detail(p)))
            .accessibilityAddTraits(.updatesFrequently)
        case .installing:
            Label { Text("Installing…") } icon: { ProgressView().controlSize(.mini) }
                .font(.caption).foregroundStyle(.fasihSecondary)
        case .preparing:
            Label { Text("Preparing for This Device…") } icon: { ProgressView().controlSize(.mini) }
                .font(.caption).foregroundStyle(.fasihSecondary)
        case .queued:
            Label("Waiting to Download", systemImage: "clock")
                .font(.caption).foregroundStyle(.fasihSecondary)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.red)
        default:
            EmptyView()
        }
    }

    private func detail(_ p: Downloader.Progress) -> String {
        var parts: [String] = []
        if let total = p.total {
            parts.append(String(localized: "\(Format.bytes(p.received)) of \(Format.bytes(total))"))
            if let f = p.fraction { parts.append(f.formatted(.percent.precision(.fractionLength(0)))) }
        } else {
            parts.append(Format.bytes(p.received))
        }
        if p.waitingForNetwork {
            parts.append(String(localized: "Waiting for Network…"))
        } else {
            if p.bytesPerSecond > 0 { parts.append(String(localized: "\(Format.bytes(Int64(p.bytesPerSecond))) per second")) }
            if let r = p.remaining { parts.append(String(localized: "\(Format.duration(r)) remaining")) }
        }
        return parts.joined(separator: " · ")
    }

    /// What a row's VoiceOver value says of a download: how far it is, and the time left.
    static func summary(_ phase: VoiceStore.Phase) -> String? {
        switch phase {
        case .downloading(let progress):
            let p = progress.value
            var parts = [String(localized: "Downloading")]
            if let f = p.fraction { parts.append(f.formatted(.percent.precision(.fractionLength(0)))) }
            if p.waitingForNetwork { parts.append(String(localized: "Waiting for Network…")) }
            if let r = p.remaining { parts.append(String(localized: "\(Format.duration(r)) remaining")) }
            return Format.spoken(parts)
        case .installing:
            return String(localized: "Installing…")
        case .preparing:
            return String(localized: "Preparing for This Device…")
        case .queued:
            return String(localized: "Waiting to Download")
        case .failed(let message):
            return message
        case .idle:
            return nil
        }
    }
}

/// A round badge with a waveform, coloured for the voice's gender.
struct VoiceAvatar: View {
    let name: String
    let female: Bool
    var size: CGFloat = 44

    var body: some View {
        Image(systemName: "waveform")
            .font(size < 40 ? .body.bold() : .title3.bold())
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(LinearGradient(colors: female ? [Color(red: 0.62, green: 0.13, blue: 0.40), Color(red: 0.40, green: 0.16, blue: 0.55)]
                                                : [.fasihAccent, .fasihDeep],
                                       startPoint: .topLeading, endPoint: .bottomTrailing), in: .circle)
            .accessibilityHidden(true)
    }
}

// MARK: - RHVoice's catalogue

/// A voice of RHVoice's catalogue. There is no sample to play, so activating it downloads it.
struct CatalogVoiceRow: View {
    let language: CatalogLanguage
    let voice: CatalogVoice
    @Environment(VoiceStore.self) private var store

    private var key: String { store.catalogKey(language, voice) }
    private var phase: VoiceStore.Phase { store.phases[key] ?? .idle }
    private var busy: Bool { store.isBusy(key) }
    private var country: String? { voice.ctry2code.flatMap { Locale.current.localizedString(forRegionCode: $0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(voice.name).font(.headline)
                    if let country { Text(country).font(.subheadline).foregroundStyle(.fasihSecondary) }
                }
                Spacer()
                switch phase {
                case .queued, .downloading:
                    Button("Cancel", role: .cancel) { store.cancel(key) }.buttonStyle(.bordered)
                case .installing:
                    ProgressView()
                default:
                    Button("Download") { store.install(voice, of: language) }.buttonStyle(.borderedProminent)
                }
            }
            .rowButtons()
            .controlSize(.small)
            DownloadProgressView(phase: phase, name: voice.name)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(voice.name))
        .accessibilityValue(Text(Format.spoken([country, DownloadProgressView.summary(phase)])))
        .accessibilityAddTraits(busy ? [] : .isButton)
        .accessibilityAddTraits(busy ? .updatesFrequently : [])
        .accessibilityHint(busy ? Text(verbatim: "") : Text("Downloads the voice."))
        .accessibilityAction { if !busy { store.install(voice, of: language) } }
        .accessibilityActions {
            if case .downloading = phase {
                Button("Cancel Download") { store.cancel(key) }
            }
        }
    }
}

private extension FasihVoice {
    var installedRowID: String { "installed-\(id)" }
}

// MARK: - Installed Tiny-voca voices

extension TinyVoice {
    func matchesInstalled(_ query: String) -> Bool {
        SearchText.matches(query, [label, model.label(speaker, language: "en"), model.label(speaker, language: "ar"),
                                  model.label(speaker, language: "fr"), "Tiny-voca", "تايني فوكا", model.author,
                                  model.dialectName ?? "", speaker.style ?? "", Format.language(language)])
    }

    var installedDetails: [String] {
        var tags = ["Tiny-voca", model.dialectName ?? Format.language(language)]
        if let gender { tags.append(Format.gender(gender)) }
        if model.bilingual { tags.append(String(localized: "Bilingual")) }
        if !isMain { tags.append(String(localized: "Secondary Voice")) }
        return tags
    }
}

/// A sample plays with the installed speaker. Deletion belongs to its model, which other voices may share.
private struct InstalledTinyVoiceRow: View {
    let voice: TinyVoice
    let onInfo: () -> Void
    @Environment(Speaker.self) private var speaker
    @Environment(AppModel.self) private var model

    private var playing: Bool { speaker.isPlayingSample(of: voice.id) }
    private var current: Bool { model.settings.voice == voice.id }

    var body: some View {
        HStack(spacing: 4) {
            Button(action: toggleSample) {
                SampleRow(playing: playing) {
                    VoiceAvatar(name: voice.label, female: voice.gender == "female")
                } info: {
                    Text(voice.label).font(.headline)
                    Text(voice.installedDetails.joined(separator: " · ")).font(.subheadline).foregroundStyle(.fasihSecondary)
                    if current {
                        Label("Used in This App", systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.fasihAccent)
                    }
                }
            }
            .buttonStyle(.plain)
            .padding(.vertical, 4)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(voice.label))
            .accessibilityValue(Text(Format.spoken(voice.installedDetails + [
                current ? String(localized: "used in this app") : nil,
                playing ? String(localized: "Playing") : nil
            ])))
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(playing ? Text("Stops the sample.") : Text("Plays a sample."))
            .accessibilityAction { toggleSample() }
            .accessibilityActions {
                Button("More Info", action: onInfo)
                if voice.isMain && !current { Button("Use in This App", action: use) }
            }
            .contextMenu {
                Button(playing ? "Stop Sample" : "Play Sample", systemImage: playing ? "stop" : "play", action: toggleSample)
                if voice.isMain && !current { Button("Use in This App", systemImage: "checkmark.circle", action: use) }
            }
            VoiceInfoButton(name: voice.label, action: onInfo)
        }
    }

    private func use() {
        model.settings.voice = voice.id
        AccessibilityNotification.Announcement(String(localized: "Fasih now speaks with \(voice.label) in this app.")).post()
    }

    private func toggleSample() {
        speaker.toggleSample(of: voice.id) { speaker.playSample(of: voice) }
    }
}
