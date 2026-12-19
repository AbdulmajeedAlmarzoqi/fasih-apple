import FasihKit
import FasihNeural
import SwiftUI

// Fasih 2.2's neural voices in the app: their downloads in the Voice Store (a model, the voices; a vocoder, the sound),
// and the voices themselves among the user's voices, tagged Neural as Fasih's are tagged Premium.

extension Format {
    /// The tag of a neural voice, as Premium and Compact tag Fasih's voices.
    static var neural: String { String(localized: "Neural", comment: "A neural voice: one of Fasih 2.2's optional voices") }
}

extension NeuralVoiceInfo {
    /// Its name: a product's is the same in every language, "Mixer 1" (its Arabic spelling is how Fasih says it, and finds
    /// it); a person's is in the interface's, as Fasih's other voices' ("خالد").
    var displayName: String { model.isOneVoice && VoiceDescriptions.arabicInterface ? nameArabic : name }
}

extension NeuralItem {
    /// Its name in the interface's language, without the catalogue's note: "MixerTTS Lite", "Vocos 22 kHz".
    var title: String {
        let arabic = VoiceDescriptions.arabicInterface
        if kind == .vocoder { return arabic ? shortArabic : short }
        let full = arabic ? nameArabic : name
        return full.components(separatedBy: " (").first ?? full
    }

    /// The kind of model, as a voice's details name it: "MixerTTS Lite", or "MixerTTS" for Khaled, whose title is the voice's.
    var modelTitle: String { architecture ?? title }

    /// What its row says of it: its voices (an English model's are secondary voices), who made it when Fasih's author did,
    /// what sets it apart, and its size.
    var details: [String] {
        var d: [String] = []
        if kind == .model {
            if isEnglish {
                d.append(String(localized: "Secondary Voice"))
            } else {
                d.append(String(localized: "\(speakers.count) Voices"))
                if let maker = VoiceDescriptions.arabicInterface ? authorArabic : author {
                    d.append(String(localized: "By \(maker)", comment: "Who made a neural voice: By Riad Assoum"))
                }
                switch id {
                case "mixer128": d.append(String(localized: "Best Quality", comment: "A neural model: the best of the three"))
                case "mixer80": d.append(String(localized: "Smaller and Faster", comment: "A neural model: the lite one"))
                default: break
                }
            }
        }
        d.append(Format.bytes(size))
        return d
    }

    /// A search finds it by its name, in English or Arabic, by its voices' language, as the Phonon models are found, and
    /// as a neural voice.
    func matches(_ query: String) -> Bool {
        let languages = language.map { VoiceLanguage(code: $0, name: $0).searchNames } ?? []
        return SearchText.matches(query, [name, nameArabic, short, shortArabic, Format.neural] + languages)
    }
}

extension Speaker {
    /// A few words in a neural voice: an Arabic voice reads them as the app's voice would, an English one as the
    /// secondary voice it is.
    func playSample(of voice: NeuralVoiceInfo) {
        if voice.language == "ar" {
            speak("مرحبًا، أنا \(voice.nameArabic). يسعدني أن أقرأ لك.", voice: voice.id)
        } else {
            speak("Hello, I am \(voice.name).", secondary: voice.id)
        }
    }
}

// MARK: - the Voice Store

/// The neural voices' models by language, then the vocoders: all the neural engine's screen offers, on every platform.
private struct NeuralStoreSections: View {
    /// Whether the notes go under the sections (on Mac they are in a bar under the list).
    let showsNotes: Bool

    var body: some View {
        Section {
            ForEach(NeuralCatalog.models.filter { !$0.isEnglish }) { NeuralItemRow(item: $0) }
        } header: {
            Text(Format.language("ar")).headerStyle()
        } footer: {
            if showsNotes { Text(NeuralNotes.optional).footnoteStyle() }
        }
        Section {
            ForEach(NeuralCatalog.models.filter(\.isEnglish)) { NeuralItemRow(item: $0) }
        } header: {
            Text(Format.language("en")).headerStyle()
        }
        Section {
            ForEach(NeuralCatalog.vocoders) { NeuralItemRow(item: $0) }
        } header: {
            Text("Vocoders").headerStyle()
        } footer: {
            if showsNotes { Text(NeuralNotes.vocoders).footnoteStyle() }
        }
    }
}

/// The neural voices' screen in the Voice Store (iPhone and iPad).
struct NeuralStoreView: View {
    var body: some View {
        List { NeuralStoreSections(showsNotes: true) }
            .navigationTitle(StoreEngine.neural.title)
            .neuralItemDialogs()
    }
}

/// The notes under the neural voices.
enum NeuralNotes {
    static var optional: String {
        String(localized: "Neural voices are optional and aren’t part of Fasih. They’re for noncommercial use only.")
    }
    static var vocoders: String {
        String(localized: "Neural voices need a vocoder. Vocos 44 kHz sounds brighter and is slightly slower.")
    }
}

#if os(macOS)
/// The neural voices' screen in the Voice Store on Mac.
struct MacNeuralStoreView: View {
    var body: some View {
        List { NeuralStoreSections(showsNotes: false) }
            .listStyle(.inset)
            .accessibilityLabel(Text(StoreEngine.neural.title))
            .navigationTitle(StoreEngine.neural.title)
            .storeNotes {
                Text(NeuralNotes.optional)
                Text(NeuralNotes.vocoders)
            }
            .neuralItemDialogs()
    }
}
#endif

/// A model or a vocoder: its name, what it is and its size, and Download, Cancel or Delete. VoiceOver reads it as one
/// element on iPhone and iPad (Download is its action, Cancel and Delete in its actions), and as a row of a name and its
/// buttons on Mac.
struct NeuralItemRow: View {
    let item: NeuralItem
    @Environment(VoiceStore.self) private var voiceStore

    private var store: NeuralVoiceStore { voiceStore.neural }
    private var phase: VoiceStore.Phase { store.phase(item) }
    private var installed: Bool { store.isInstalled(item) }
    private var busy: Bool { store.isBusy(item) }
    private var isDownloading: Bool { if case .downloading = phase { true } else { false } }

    private var spokenValue: String {
        Format.spoken(item.details + [installed ? String(localized: "Installed") : nil, DownloadProgressView.summary(phase)])
    }

    var body: some View {
        #if os(macOS)
        macRow
        #else
        phoneRow
        #endif
    }

    #if os(macOS)
    private var macRow: some View {
        HStack(alignment: .center, spacing: 12) {
            symbol(size: 34)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.title).font(.body.weight(.semibold))
                    if installed {
                        Text("Installed").font(.caption).foregroundStyle(.secondary)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(.quaternary, in: .capsule)
                    }
                }
                Text(item.details.joined(separator: " · ")).font(.callout).foregroundStyle(.secondary)
                DownloadProgressView(phase: phase, name: item.title)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isStaticText)
            .accessibilityLabel(Text(verbatim: Format.spoken([item.title, spokenValue])))
            HStack(spacing: 8) { control }
                .controlSize(.small)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
        .contextMenu { menu }
    }
    #else
    private var phoneRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                symbol(size: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title).font(.headline)
                    Text(item.details.joined(separator: " · ")).font(.subheadline).foregroundStyle(.fasihSecondary)
                    if installed {
                        Label("Installed", systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.fasihAccent)
                    }
                }
                Spacer(minLength: 8)
                control
            }
            .rowButtons()
            .controlSize(.small)
            DownloadProgressView(phase: phase, name: item.title)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(item.title))
        .accessibilityValue(Text(spokenValue))
        .accessibilityAddTraits(!installed && !busy ? .isButton : [])
        .accessibilityAddTraits(isDownloading ? .updatesFrequently : [])
        .accessibilityAction { if !installed && !busy { store.requestDownload(item) } }
        .accessibilityActions { menu }
        .contextMenu { menu }
    }
    #endif

    /// A model's waveform, a vocoder's: the size of the avatars of the voices' rows (none at the accessibility sizes).
    @ViewBuilder
    private func symbol(size: CGFloat) -> some View {
        #if os(iOS)
        let hidden = typeSize.isAccessibilitySize
        #else
        let hidden = false
        #endif
        if !hidden {
            Image(systemName: item.kind == .model ? "waveform" : "dot.radiowaves.left.and.right")
                .font(size < 40 ? .body.bold() : .title3.bold())
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(LinearGradient(colors: [.fasihAccent, .fasihDeep], startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: .circle)
                .accessibilityHidden(true)
        }
    }

    #if os(iOS)
    @Environment(\.dynamicTypeSize) private var typeSize
    #endif

    /// Download, Cancel or Delete, as the row's button.
    @ViewBuilder
    private var control: some View {
        switch phase {
        case .queued, .downloading:
            Button("Cancel", role: .cancel) { store.cancel(item) }
                .buttonStyle(.bordered)
                .accessibilityLabel(named(String(localized: "Cancel Download")))
        case .installing:
            EmptyView()   // the progress view says it
        default:
            if installed {
                Button("Delete", role: .destructive) { store.pendingDelete = item }
                    .buttonStyle(.bordered)
                    .accessibilityLabel(named(String(localized: "Delete")))
            } else {
                Button("Download") { store.requestDownload(item) }
                    .buttonStyle(.borderedProminent)
                    .accessibilityLabel(named(String(localized: "Download")))
            }
        }
    }

    /// The same, for the context menu and VoiceOver's actions.
    @ViewBuilder
    private var menu: some View {
        switch phase {
        case .queued, .downloading:
            Button("Cancel Download", systemImage: "xmark.circle") { store.cancel(item) }
        case .installing:
            EmptyView()
        default:
            if installed {
                Button("Delete", systemImage: "trash", role: .destructive) { store.pendingDelete = item }
            } else {
                Button("Download", systemImage: "arrow.down.circle") { store.requestDownload(item) }
            }
        }
    }

    /// A button's name with the item's ("Download, MixerTTS"), so the buttons of different rows are told apart.
    private func named(_ action: String) -> Text { Text(verbatim: Format.spoken([action, item.title])) }
}

extension View {
    /// The questions the neural voices' downloads ask: a vocoder to download with a model, and Delete. Only the screen
    /// whose rows can ask is active, so one question is never shown by two screens.
    func neuralItemDialogs(isActive: Bool = true) -> some View { modifier(NeuralItemDialogs(isActive: isActive)) }
}

private struct NeuralItemDialogs: ViewModifier {
    let isActive: Bool
    @Environment(AppModel.self) private var model
    @Environment(VoiceStore.self) private var voiceStore

    func body(content: Content) -> some View {
        let store = voiceStore.neural
        content
            // a model alone has no voice: Vocos 22 kHz comes with it, said before the download (as upstream does)
            .alert(Text("Vocoder Required"),
                   isPresented: Binding(get: { isActive && store.pendingDownload != nil }, set: { if !$0 { store.pendingDownload = nil } }),
                   presenting: store.pendingDownload) { item in
                Button("Download") {
                    store.pendingDownload = nil
                    store.download(item)
                }
                .keyboardShortcut(.defaultAction)
                Button("Cancel", role: .cancel) { store.pendingDownload = nil }
            } message: { item in
                let vocoder = store.vocoderNeeded(for: item)
                Text("Neural voices need a vocoder. \(vocoder?.title ?? "") (\(Format.bytes(vocoder?.size ?? 0))) will also be downloaded.")
            }
            .alert(Text("Delete “\(store.pendingDelete?.title ?? "")”?"),
                   isPresented: Binding(get: { isActive && store.pendingDelete != nil }, set: { if !$0 { store.pendingDelete = nil } }),
                   presenting: store.pendingDelete) { item in
                Button("Delete", role: .destructive) {
                    store.pendingDelete = nil
                    var s = model.settings
                    store.remove(item, settings: &s)
                    model.settings = s
                }
                Button("Cancel", role: .cancel) { store.pendingDelete = nil }
            } message: { item in
                Text(deleteMessage(item, store: store))
            }
    }

    private func deleteMessage(_ item: NeuralItem, store: NeuralVoiceStore) -> String {
        if item.kind == .model {
            return String(localized: "Its voices will be removed. You can download it again at any time.")
        }
        if store.installedVocoders.count == 1 {
            return String(localized: "Neural voices can’t speak without a vocoder. You can download it again at any time.")
        }
        return String(localized: "You can download it again at any time.")
    }
}

// MARK: - the user's voices

/// A neural voice the user has (iPhone and iPad). Activating it plays a few words in it (again: stops them); an Arabic
/// one can be made the voice Fasih speaks with in this app. It is deleted with its model, in the Voice Store. Its info
/// button opens its details.
struct NeuralVoiceRow: View {
    let voice: NeuralVoiceInfo
    let onInfo: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(Speaker.self) private var speaker
    @Environment(\.dynamicTypeSize) private var typeSize

    private var isAppVoice: Bool { model.settings.voice == voice.id }
    private var canUse: Bool { voice.language == "ar" && !isAppVoice }
    private var playing: Bool { speaker.isPlayingSample(of: voice.id) }
    private var details: [String] { [Format.language(voice.language), Format.neural, voice.model.modelTitle] }

    var body: some View {
        HStack(spacing: 4) {
            Button(action: toggleSample) {
                HStack(spacing: 12) {
                    if !typeSize.isAccessibilitySize {
                        VoiceAvatar(name: voice.displayName, female: false)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(voice.displayName).font(.headline)
                        Text(details.joined(separator: " · ")).font(.subheadline).foregroundStyle(.fasihSecondary)
                        if isAppVoice {
                            Label("Used in This App", systemImage: "checkmark.circle.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.fasihAccent)
                        }
                    }
                    Spacer(minLength: 8)
                    SampleSymbol(playing: playing, loading: false)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .padding(.vertical, 4)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(voice.displayName))
            .accessibilityValue(Text(Format.spoken(details + [isAppVoice ? String(localized: "used in this app") : nil,
                                                              playing ? String(localized: "Playing") : nil])))
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(playing ? Text("Stops the sample.") : Text("Plays a sample."))
            .accessibilityAction { toggleSample() }
            .accessibilityActions {
                Button("More Info", action: onInfo)
                if canUse { Button("Use in This App") { use() } }
            }
            .contextMenu {
                Button(playing ? "Stop Sample" : "Play Sample", systemImage: playing ? "stop" : "play") { toggleSample() }
                if canUse { Button("Use in This App", systemImage: "checkmark.circle") { use() } }
            }
            VoiceInfoButton(name: voice.displayName, action: onInfo)
        }
    }

    private func use() {
        model.settings.voice = voice.id
        AccessibilityNotification.Announcement(String(localized: "Fasih now speaks with \(voice.displayName) in this app.")).post()
    }

    private func toggleSample() {
        speaker.toggleSample(of: voice.id) { speaker.playSample(of: voice) }
    }
}

// MARK: - settings

/// The neural voices' settings (Fasih 3.0's "Neural voice settings"), shown once a neural voice is installed: the vocoder,
/// when both are installed; the vocoder's noise reduction; and how fast the model itself may speak.
struct NeuralSettingsSection: View {
    @Binding var settings: FasihSettings
    @Environment(VoiceStore.self) private var store

    var body: some View {
        if !store.neural.voices.isEmpty {
            // otherwise the vocoder installed is the one used
            let vocoders = store.neural.installedVocoders
            if vocoders.count > 1 {
                Section {
                    Picker("Vocoder", selection: Binding(
                        get: { vocoders.first { $0.id == settings.neuralVocoder }?.id ?? vocoders[0].id },
                        set: { settings.neuralVocoder = $0 })) {
                        ForEach(vocoders) { Text($0.title).tag($0.id) }
                    }
                } header: {
                    header
                } footer: {
                    Text("Vocos 44 kHz sounds brighter and is slightly slower.")
                        .footnoteStyle()
                }
            }
            Section {
                PercentSlider(title: "Noise Reduction", value: $settings.neuralNoiseReduction)
            } header: {
                if vocoders.count < 2 { header }
            } footer: {
                Text("Reduces faint noise in neural voices. Higher values may make the voice sound muffled.")
                    .footnoteStyle()
            }
            Section {
                Picker("Maximum Model Speed", selection: $settings.neuralMaximumPaceTenths) {
                    ForEach(NeuralSound.maximumPaces, id: \.self) { tenths in
                        Text("\((Double(tenths) / 10).formatted(.number.precision(.fractionLength(1))))×",
                             comment: "A speed, as a multiple of the voice’s own: 1.5×").tag(tenths)
                    }
                }
            } footer: {
                Text("At faster speaking rates, Fasih speeds up the finished audio instead. Higher values sound more natural but may slur words.")
                    .footnoteStyle()
            }
        }
    }

    private var header: some View { Text("Neural Voices").headerStyle() }
}
