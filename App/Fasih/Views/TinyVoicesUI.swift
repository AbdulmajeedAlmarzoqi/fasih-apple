import FasihKit
import SwiftUI

struct TinyStoreView: View {
    @Environment(VoiceStore.self) private var store
    @State private var search = ""

    var body: some View {
        let query = SearchText.normalize(search)
        let models = store.tiny.models.filter { $0.matchesTiny(query) }
        let languages = Dictionary(grouping: models, by: \.code)
        let codes = languages.keys.sorted { a, b in
            if (a == "ar") != (b == "ar") { return a == "ar" }
            return Format.language(a).localizedStandardCompare(Format.language(b)) == .orderedAscending
        }
        List {
            ForEach(codes, id: \.self) { code in
                Section {
                    ForEach(languages[code] ?? []) { TinyModelRow(item: $0) }
                } header: {
                    Text(verbatim: Format.language(code)).headerStyle()
                }
            }
        }
        #if os(macOS)
        .listStyle(.inset)
        .accessibilityLabel(Text(StoreEngine.tiny.title))
        #endif
        .overlay { if models.isEmpty { ContentUnavailableView.search(text: search) } }
        .navigationTitle(StoreEngine.tiny.title)
        #if os(iOS)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always))
        #else
        .storeSearchable($search)
        #endif
        .task { await store.tiny.discover() }
        .task(id: query) { await SearchAnnouncement.results(models.count, for: query) }
    }
}

/// Used both in the store and in search results. VoiceOver moves one model at a
/// time on iPhone and iPad. Mac keeps its native controls after a single summary.
struct TinyModelRow: View {
    @Environment(VoiceStore.self) private var store
    @Environment(AppModel.self) private var app
    @Environment(Speaker.self) private var speaker
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.openURL) private var openURL
    @State private var confirm = false
    @State private var showingVoices = false
    let item: TinyCatalogModel

    private var tiny: TinyVoiceStore { store.tiny }
    private var phase: VoiceStore.Phase { tiny.phases[item.id] ?? .idle }
    private var busy: Bool {
        switch phase {
        case .installing, .downloading, .preparing, .queued: true
        case .failed, .idle: false
        }
    }
    private var sample: TinyVoice? { tiny.voices.first { $0.model.key == item.key } }
    private var installed: Bool { sample != nil }
    private var playing: Bool { sample.map { speaker.isPlayingSample(of: $0.id) } ?? false }
    private var source: URL? { URL(string: "https://huggingface.co/" + item.repo) }
    private var details: [String?] {
        [item.dialectName ?? item.languageName, item.bilingual ? String(localized: "Bilingual") : nil,
         String(localized: "\(item.voices.count) Voices"), Format.bytes(item.size)]
    }
    private var license: String { item.license.flatMap { $0.isEmpty ? nil : $0 } ?? String(localized: "License not specified") }
    private var value: String {
        Format.spoken([DownloadProgressView.summary(phase), installed ? String(localized: "Installed") : nil,
                       playing ? String(localized: "Playing") : nil,
                       item.untested ? String(localized: "Not Tested") : nil] + details + [item.author, license])
    }

    var body: some View {
        row
            .contextMenu { actions }
            .sheet(isPresented: $showingVoices) { TinyModelVoices(item: item) }
            .confirmationDialog("Delete “\(item.displayTitle)”?", isPresented: $confirm, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if let id = speaker.sampleVoice, item.voices.contains(where: { item.name($0) == id }) { speaker.stop() }
                    var settings = app.settings
                    tiny.remove(item, settings: &settings)
                    app.settings = settings
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("All voices in this model will be removed from this device.")
            }
    }

    private var row: some View {
        #if os(macOS)
        HStack(spacing: 12) {
            summary
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: Format.spoken([item.displayTitle, value])))
                .accessibilityAddTraits(.isStaticText)
            HStack(spacing: 8) { controls }
                .controlSize(.small)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
        #else
        VStack(alignment: .leading, spacing: 8) {
            summary.accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { controls }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 8) { controls }
            }
            .rowButtons()
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("TinyModel." + item.id)
        .accessibilityLabel(Text(verbatim: item.displayTitle))
        .accessibilityValue(Text(verbatim: value))
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(busy ? .updatesFrequently : [])
        .accessibilityHint(busy ? Text("Cancel Download") : installed
                           ? (playing ? Text("Stops the sample.") : Text("Plays a sample.")) : Text("Downloads the voices."))
        .accessibilityAction { activate() }
        .accessibilityActions { actions }
        #endif
    }

    private var summary: some View {
        HStack(alignment: .center, spacing: 12) {
            if !typeSize.isAccessibilitySize {
                #if os(macOS)
                let size: CGFloat = 34
                #else
                let size: CGFloat = 44
                #endif
                Image(systemName: StoreEngine.tiny.symbol)
                    .font(.body.bold())
                    .foregroundStyle(.white)
                    .frame(width: size, height: size)
                    .background(LinearGradient(colors: [.fasihAccent, .fasihDeep], startPoint: .topLeading,
                                               endPoint: .bottomTrailing), in: .circle)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: item.displayTitle).font(.headline)
                if item.untested { Label("Not Tested", systemImage: "exclamationmark.triangle").font(.subheadline) }
                Text(verbatim: details.compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(.fasihSecondary)
                Text(verbatim: "\(item.author) · \(license)").font(.footnote).foregroundStyle(.fasihSecondary)
                if installed {
                    Label("Installed", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold)).foregroundStyle(Color.fasihAccent)
                }
                DownloadProgressView(phase: phase, name: item.displayTitle)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func named(_ action: String) -> Text { Text(verbatim: Format.spoken([action, item.displayTitle])) }

    @ViewBuilder private var controls: some View {
        Button("Voices") { showingVoices = true }
            .buttonStyle(.bordered)
            .accessibilityLabel(named(String(localized: "Voices")))
        if busy {
            Button("Cancel", role: .cancel) { tiny.cancel(item) }
                .buttonStyle(.bordered)
                .accessibilityLabel(named(String(localized: "Cancel Download")))
        } else if installed {
            Button(playing ? "Stop Sample" : "Play Sample") { activate() }
                .buttonStyle(.bordered)
                .accessibilityLabel(named(playing ? String(localized: "Stop Sample") : String(localized: "Play Sample")))
            Button("Delete", role: .destructive) { confirm = true }
                .buttonStyle(.bordered)
                .disabled(tiny.measuring)
                .accessibilityLabel(named(String(localized: "Delete Model")))
        } else {
            Button("Download") { tiny.download(item) }
                .buttonStyle(.borderedProminent)
                .accessibilityLabel(named(String(localized: "Download")))
        }
    }

    @ViewBuilder private var actions: some View {
        if busy {
            Button("Cancel Download", systemImage: "xmark.circle") { tiny.cancel(item) }
        } else if installed {
            Button(playing ? "Stop Sample" : "Play Sample", systemImage: playing ? "stop" : "play") { activate() }
        } else {
            Button("Download", systemImage: "arrow.down.circle") { tiny.download(item) }
        }
        Button("Voices", systemImage: "list.bullet") { showingVoices = true }
        if let source {
            Button("Source", systemImage: "arrow.up.right.square") { openURL(source) }
        }
        if installed && !busy && !tiny.measuring {
            Button("Delete Model", systemImage: "trash", role: .destructive) { confirm = true }
        }
    }

    private func activate() {
        if busy { tiny.cancel(item) }
        else if let sample { speaker.toggleSample(of: sample.id) { speaker.playSample(of: sample) } }
        else { tiny.download(item) }
    }
}

/// A separate list keeps all speakers accessible without adding dozens of stops to the store.
private struct TinyModelVoices: View {
    let item: TinyCatalogModel
    @Environment(\.dismiss) private var dismiss
    @Environment(VoiceStore.self) private var store
    @Environment(Speaker.self) private var speaker

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(item.voices) { v in
                        let gender = v.gender == "F" ? String(localized: "Female") : v.gender == "M" ? String(localized: "Male") : nil
                        let details = Format.spoken([item.displayStyle(v), gender])
                        if let voice = store.tiny.voices.first(where: { $0.id == item.name(v) }) {
                            let playing = speaker.isPlayingSample(of: voice.id)
                            Button {
                                speaker.toggleSample(of: voice.id) { speaker.playSample(of: voice) }
                            } label: {
                                HStack {
                                    Text(verbatim: v.id)
                                    Spacer()
                                    Text(verbatim: details).foregroundStyle(.fasihSecondary)
                                    Image(systemName: playing ? "stop.fill" : "play.fill")
                                }
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text(verbatim: v.id))
                            .accessibilityValue(Text(verbatim: Format.spoken([details, playing ? String(localized: "Playing") : nil])))
                            .accessibilityHint(playing ? Text("Stops the sample.") : Text("Plays a sample."))
                        } else {
                            LabeledContent { Text(verbatim: details) } label: { Text(verbatim: v.id) }
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(Text(verbatim: v.id))
                                .accessibilityValue(Text(verbatim: details))
                        }
                    }
                } header: {
                    Text("Voices").headerStyle()
                }
                if let url = URL(string: "https://huggingface.co/" + item.repo) {
                    Section {
                        Link("Source", destination: url)
                            .accessibilityValue(Text(verbatim: item.author))
                    }
                }
            }
            .navigationTitle(Text(verbatim: item.displayTitle))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        #if os(macOS)
        .frame(minWidth: 380, idealWidth: 440, minHeight: 320, idealHeight: 470)
        #endif
    }
}

struct TinySettingsSection: View {
    @Binding var settings: FasihSettings
    @Environment(VoiceStore.self) private var store

    var body: some View {
        if !store.tiny.voices.isEmpty {
            Section("Tiny-voca Voices") {
                if store.tiny.voices.contains(where: { $0.model.untested }) {
                    Button("Measure Voices Again") { store.tiny.measureAgain() }
                        .disabled(store.tiny.measuring)
                }
                Toggle("Use Arabic Dialects", isOn: $settings.tinyReading.dialects)
                if settings.tinyReading.dialects {
                    Picker("Dialect Diacritics", selection: $settings.tinyReading.harakat) {
                        Text("Dialect Dictionaries").tag(TinyOptions.Harakat.own)
                        Text("Dictionaries and Diacritizer").tag(TinyOptions.Harakat.both)
                        Text("Diacritizer").tag(TinyOptions.Harakat.diacritizer)
                    }
                }
                Toggle("Use Bilingual Voices", isOn: $settings.tinyReading.bilingual)
                PercentSlider(title: "Liveliness", value: $settings.tinyReading.liveliness, maximum: 200)
            }
        }
    }
}
