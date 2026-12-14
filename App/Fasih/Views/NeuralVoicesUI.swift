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
    /// Its name in the interface's language: "Mixer 1", "ميكسر 1".
    var displayName: String { VoiceDescriptions.arabicInterface ? nameArabic : name }
}

extension NeuralItem {
    /// Its name in the interface's language, without the catalogue's note: "MixerTTS Lite", "Vocos 22 kHz".
    var title: String {
        let arabic = VoiceDescriptions.arabicInterface
        if kind == .vocoder { return arabic ? shortArabic : short }
        let full = arabic ? nameArabic : name
        return full.components(separatedBy: " (").first ?? full
    }

    /// What its row says of it: its voices (an English model's are secondary voices), what sets it apart, whether it is
    /// for the app only on this device, and its size.
    var details: [String] {
        var d: [String] = []
        if kind == .model {
            if isEnglish {
                d += [Format.language("en"), String(localized: "Secondary Voice")]
            } else {
                d.append(String(localized: "\(speakers.count) Voices"))
                switch id {
                case "mixer128": d.append(String(localized: "Best Quality", comment: "A neural model: the best of the three"))
                case "mixer80": d.append(String(localized: "Smaller and Faster", comment: "A neural model: the lite one"))
                default: break
                }
            }
            // FastPitch and English Large: not the system voice on iPhone and iPad
            if !NeuralHost.isSystemVoice(self) { d.append(String(localized: "In This App Only")) }
        }
        d.append(Format.bytes(size))
        return d
    }

    func matches(_ query: String) -> Bool { SearchText.matches(query, name, nameArabic, short, shortArabic) }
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

/// The Voice Store's neural voices on iPhone and iPad: the models, then the vocoders, each with its download.
struct NeuralVoicesSections: View {
    /// A search's text (normalized): only the items it finds.
    var query = ""

    var body: some View {
        let models = NeuralCatalog.models.filter { $0.matches(query) }
        let vocoders = NeuralCatalog.vocoders.filter { $0.matches(query) }
        if !models.isEmpty {
            Section {
                ForEach(models) { NeuralItemRow(item: $0) }
            } header: {
                Text("Neural Voices").headerStyle()
            } footer: {
                Text(NeuralNotes.optional).footnoteStyle()
            }
        }
        if !vocoders.isEmpty {
            Section {
                ForEach(vocoders) { NeuralItemRow(item: $0) }
            } header: {
                Text("Vocoders").headerStyle()
            } footer: {
                Text(NeuralNotes.vocoders).footnoteStyle()
            }
        }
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
/// The Voice Store's neural voices on Mac, in the place of a language's voices.
struct MacNeuralItemsView: View {
    var body: some View {
        List {
            Section {
                ForEach(NeuralCatalog.models) { NeuralItemRow(item: $0) }
            } header: {
                Text("Neural Voices")
            }
            Section {
                ForEach(NeuralCatalog.vocoders) { NeuralItemRow(item: $0) }
            } header: {
                Text("Vocoders")
            }
        }
        .listStyle(.inset)
        .accessibilityLabel(Text("Neural Voices"))
        // notes in a bar under the list, as for the languages' voices
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(NeuralNotes.optional).fixedSize(horizontal: false, vertical: true)
                Text(NeuralNotes.vocoders).fixedSize(horizontal: false, vertical: true)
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
    /// The questions the neural voices' downloads ask: a vocoder to download with a model, and Delete.
    func neuralItemDialogs() -> some View { modifier(NeuralItemDialogs()) }
}

private struct NeuralItemDialogs: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(VoiceStore.self) private var voiceStore

    func body(content: Content) -> some View {
        let store = voiceStore.neural
        content
            // a model alone has no voice: Vocos 22 kHz comes with it, said before the download (as upstream does)
            .alert(Text("Vocoder Required"),
                   isPresented: Binding(get: { store.pendingDownload != nil }, set: { if !$0 { store.pendingDownload = nil } }),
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
                   isPresented: Binding(get: { store.pendingDelete != nil }, set: { if !$0 { store.pendingDelete = nil } }),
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
/// one can be made the voice Fasih speaks with in this app. It is deleted with its model, in the Voice Store.
struct NeuralVoiceRow: View {
    let voice: NeuralVoiceInfo
    @Environment(AppModel.self) private var model
    @Environment(Speaker.self) private var speaker
    @Environment(\.dynamicTypeSize) private var typeSize

    private var isAppVoice: Bool { model.settings.voice == voice.id }
    private var canUse: Bool { voice.language == "ar" && !isAppVoice }
    private var playing: Bool { speaker.isPlayingSample(of: voice.id) }
    private var details: [String] { [Format.language(voice.language), Format.neural, voice.model.title] }

    var body: some View {
        HStack(spacing: 12) {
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
            if canUse {
                Menu {
                    Button("Use in This App", systemImage: "checkmark.circle") { use() }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                        .labelStyle(.iconOnly)
                        .font(.title3)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(.rect)
                }
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .menuIndicator(.hidden)
                .fixedSize()
            } else {
                Color.clear.frame(width: 44, height: 44).accessibilityHidden(true)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(voice.displayName))
        .accessibilityValue(Text(Format.spoken(details + [isAppVoice ? String(localized: "used in this app") : nil,
                                                          playing ? String(localized: "Playing") : nil])))
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(playing ? Text("Stops the sample.") : Text("Plays a sample."))
        .accessibilityAction { toggleSample() }
        .accessibilityActions {
            if canUse { Button("Use in This App") { use() } }
        }
        .contextMenu {
            Button(playing ? "Stop Sample" : "Play Sample", systemImage: playing ? "stop" : "play") { toggleSample() }
            if canUse { Button("Use in This App", systemImage: "checkmark.circle") { use() } }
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
