import FasihEngine
import FasihKit
import SwiftUI

/// Fasih's voices to download: those of its published list that are not on this device, with
/// a search by name (in English or Arabic, with or without diacritics) and filters by kind and
/// gender. A voice is one element for VoiceOver: activating it plays its sample and again
/// stops it, Download (or Cancel Download) is its action, and its description is in the More
/// Content rotor. Once downloaded, it leaves this list for the user's voices.
struct VoiceStoreView: View {
    @Environment(VoiceStore.self) private var store
    @State private var search = ""
    @State private var kind = KindFilter.all
    @State private var gender = GenderFilter.all
    @State private var order = Order.name
    /// The filters last announced to VoiceOver (nil until the first look).
    @State private var announced: String?

    enum KindFilter: Hashable, CaseIterable { case all, premium, compact }
    enum GenderFilter: Hashable, CaseIterable { case all, male, female }
    enum Order: Hashable, CaseIterable { case name, size }

    private var filtered: Bool { kind != .all || gender != .all }

    private var shown: [VoicePack] {
        let q = SearchText.normalize(search)
        var list = store.availablePacks.filter { p in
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

    var body: some View {
        let voices = shown
        List {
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

            if let error = store.catalogError {
                Section {
                    Label(error, systemImage: "wifi.exclamationmark").font(.footnote).foregroundStyle(.fasihSecondary)
                }
            }

            Section {
                ForEach(voices) { pack in
                    StorePackRow(pack: pack)
                }
                if voices.isEmpty { emptyState.listRowBackground(Color.clear) }
            } header: {
                if !voices.isEmpty { Text("\(voices.count) Voices") }
            } footer: {
                Text("Premium voices are made of real recorded speech and take more space. Compact voices are smaller and quicker to download. All Arabic voices speak at the same rate and volume, so you can switch between them without adjusting VoiceOver again.")
                    .footnoteStyle()
            }
        }
        #if os(iOS)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Search by Name"))
        #else
        .searchable(text: $search, prompt: Text("Search by Name"))
        #endif
        .navigationTitle("Voice Store")
        .toolbar { filterMenu }
        .refreshable { await store.loadFasihCatalog() }
        .task { if !store.catalogLoaded { await store.loadFasihCatalog() } }
        // VoiceOver hears how many voices a search or filter leaves, once the typing pauses
        .task(id: "\(search)|\(kind)|\(gender)") { await announceCount(of: voices.count) }
    }

    @ViewBuilder
    private var emptyState: some View {
        if store.availablePacks.isEmpty && store.catalogLoaded {
            ContentUnavailableView("All Voices Downloaded", systemImage: "checkmark.circle",
                                   description: Text("Every Fasih voice is on this device. A voice you delete comes back here."))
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
        } else if !store.catalogLoaded {
            ProgressView("Loading…").frame(maxWidth: .infinity)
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
/// that came with the app, or the one published with the voice; again, stops it.
struct StorePackRow: View {
    let pack: VoicePack
    @Environment(AppModel.self) private var model
    @Environment(VoiceStore.self) private var store
    @Environment(Speaker.self) private var speaker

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
                    VoiceAvatar(name: pack.displayName, female: pack.gender == "female")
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
        .accessibilityCustomContent(Text("Description"), Text(pack.localizedDescription))
        .contextMenu {
            if hasSample {
                Button(playing ? "Stop Sample" : "Play Sample", systemImage: playing ? "stop" : "play") { toggleSample() }
            }
            actions
        }
    }

    private var spokenValue: String {
        Format.spoken(details + [
            DownloadProgressView.summary(phase),
            loading ? String(localized: "Loading Sample…") : playing ? String(localized: "Playing") : nil,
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
        case .downloading:
            Button("Cancel Download", systemImage: "xmark.circle") { store.cancel(pack.id) }
        case .installing:
            EmptyView()
        default:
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
        case .downloading:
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
        store.install(pack, quality: model.settings.quality)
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
