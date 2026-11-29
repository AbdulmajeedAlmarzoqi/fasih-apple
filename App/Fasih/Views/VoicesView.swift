import FasihEngine
import FasihKit
import SwiftUI

/// Voices: the ones the user has, Fasih's voice packs to download, and RHVoice's voices in
/// other languages.
struct VoicesView: View {
    @Environment(AppModel.self) private var model
    @Environment(VoiceStore.self) private var store
    @Environment(Speaker.self) private var speaker
    @State private var confirmRemove: VoicePack?

    var body: some View {
        PairedSections(kind: .list) {
            Section {
                // ids unique across sections: an installed voice and its pack share an id,
                // and a Mac list reuses rows with the same id
                ForEach(VoiceLibrary.shared.allVoices, id: \.installedRowID) { voice in
                    InstalledVoiceRow(voice: voice)
                }
            } header: {
                Text("Installed Voices")
            } footer: {
                Text(String(localized: "Arabic voices are available to VoiceOver and \(SystemNames.spokenContent) on this \(DeviceKind.current.name). English and French voices read the parts of a text that are not in Arabic."))
                    .footnoteStyle()
            }
        } secondary: {
            Section {
                if let error = store.catalogError {
                    Label(error, systemImage: "wifi.exclamationmark").font(.footnote).foregroundStyle(.fasihSecondary)
                }
                ForEach(store.packs, id: \.packRowID) { pack in
                    PackRow(pack: pack, onRemove: { confirmRemove = pack })
                }
            } header: {
                Text("Fasih Voices")
            } footer: {
                Text("All Arabic voices speak at the same rate and volume, so you can switch between them without adjusting VoiceOver again.")
                    .footnoteStyle()
            }

            Section {
                NavigationLink {
                    CatalogLanguagesView()
                } label: {
                    LabeledExplanation(title: "Voices in Other Languages",
                                       detail: "RHVoice voices for other languages. An installed voice reads text in its language as the secondary voice.")
                }
            }
        }
        .id(store.revision)
        .navigationTitle("Voices")
        .refreshable { await store.loadFasihCatalog() }
        .task { if !store.catalogLoaded { await store.loadFasihCatalog() } }
        .onChange(of: store.revision) { model.voicesChanged() }
        .confirmationDialog(confirmTitle, isPresented: Binding(get: { confirmRemove != nil }, set: { if !$0 { confirmRemove = nil } }),
                            titleVisibility: .visible, presenting: confirmRemove) { pack in
            Button("Delete Voice", role: .destructive) {
                var s = model.settings
                store.remove(pack, settings: &s)
                model.settings = s
            }
        } message: { _ in
            Text("You can download it again at any time.")
        }
    }

    private var confirmTitle: Text {
        Text("Delete “\(confirmRemove?.displayName ?? "")”?")
    }
}

/// A voice the user has. The row plays a sample; an Arabic voice can also be made the voice
/// Fasih speaks with in this app (VoiceOver's own voice is chosen in its settings).
struct InstalledVoiceRow: View {
    let voice: FasihVoice
    @Environment(AppModel.self) private var model
    @Environment(Speaker.self) private var speaker

    private var isAppVoice: Bool { model.settings.voice == voice.name }

    private var details: String {
        ([Format.language(voice.language), Format.gender(voice.gender)]
            + (voice.isPremium ? [Format.voiceKind(premium: true)] : [])
            + (voice.bundled ? [String(localized: "Included")] : [])).joined(separator: " · ")
    }

    var body: some View {
        Button(action: playSample) {
            HStack(spacing: 12) {
                VoiceAvatar(name: voice.displayName, female: voice.isFemale)
                VStack(alignment: .leading, spacing: 3) {
                    Text(voice.displayName).font(.headline)
                    Text(details).font(.subheadline).foregroundStyle(.fasihSecondary)
                    if isAppVoice {
                        Label("Used in This App", systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.fasihAccent)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: "play.circle.fill")
                    .font(.title2)
                    .foregroundStyle(Color.fasihAccent)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 4)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(Text(voice.displayName))
        .accessibilityValue(isAppVoice ? Text("\(details), used in this app") : Text(details))
        .accessibilityHint("Plays a sample.")
        .accessibilityActions {
            if voice.isArabic && !isAppVoice {
                Button("Use in This App") { use() }
            }
        }
        .contextMenu {
            Button("Play Sample", systemImage: "play") { playSample() }
            if voice.isArabic && !isAppVoice {
                Button("Use in This App", systemImage: "checkmark") { use() }
            }
        }
    }

    private func use() {
        guard voice.isArabic else { return }
        model.settings.voice = voice.name
        AccessibilityNotification.Announcement(String(localized: "Fasih now speaks with \(voice.displayName) in this app.")).post()
    }

    private func playSample() { speaker.playSample(of: voice) }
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

/// A voice pack from Fasih's "voices" release.
struct PackRow: View {
    let pack: VoicePack
    let onRemove: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(VoiceStore.self) private var store
    @Environment(Speaker.self) private var speaker
    @State private var loadingSample = false

    private func playOnlineSample() {
        loadingSample = true
        Task {
            defer { loadingSample = false }
            do {
                speaker.play(file: try await VoiceStore.onlineSample(for: pack))
            } catch {
                AccessibilityNotification.Announcement(
                    String(localized: "The sample couldn’t be downloaded. Check your internet connection.")).post()
            }
        }
    }

    var body: some View {
        let state = store.state(of: pack)
        let phase = store.phases[pack.id] ?? .idle
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                VoiceAvatar(name: pack.displayName, female: pack.gender == "female")
                VStack(alignment: .leading, spacing: 3) {
                    Text(pack.displayName).font(.headline)
                    Text([Format.gender(pack.gender), Format.voiceKind(premium: pack.isPremium), Format.bytes(Int64(pack.size)),
                          statusText(state)].joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(state == .updateAvailable ? Color.fasihAccent : Color.fasihSecondary)
                    Text(pack.localizedDescription).font(.footnote).foregroundStyle(.fasihSecondary)
                }
                .accessibilityElement(children: .combine)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    sampleButton
                    Spacer()
                    actions(state: state, phase: phase)
                }
                // large text: the buttons one under the other
                VStack(alignment: .leading, spacing: 10) {
                    sampleButton
                    actions(state: state, phase: phase)
                }
            }
            .rowButtons()
            .controlSize(.small)
            DownloadProgressView(phase: phase, name: pack.displayName)
        }
        .padding(.vertical, 4)
    }

    /// The recorded sample that came with the app, or the one published with the voice (played
    /// from the internet), or once the voice is downloaded, the voice itself saying a few words.
    @ViewBuilder
    private var sampleButton: some View {
        if let sample = store.sampleURL(for: pack) {
            Button { speaker.play(file: sample) } label: { Label("Play Sample", systemImage: "play.circle") }
                .accessibilityLabel(Text("Play Sample, \(pack.displayName)"))
        } else if pack.sampleUrl != nil {
            Button(action: playOnlineSample) {
                if loadingSample {
                    Label { Text("Play Sample") } icon: { ProgressView().controlSize(.mini) }
                } else {
                    Label("Play Sample", systemImage: "play.circle")
                }
            }
            .disabled(loadingSample)
            .accessibilityLabel(Text("Play Sample, \(pack.displayName)"))
        } else if let installed = store.installed[pack.id] {
            Button { speaker.playSample(of: installed.voice) } label: { Label("Play Sample", systemImage: "play.circle") }
                .accessibilityLabel(Text("Play Sample, \(pack.displayName)"))
        }
    }

    @ViewBuilder
    private func actions(state: VoiceStore.PackState, phase: VoiceStore.Phase) -> some View {
        switch phase {
        case .downloading:
            Button("Cancel", role: .cancel) { store.cancel(pack.id) }
                .buttonStyle(.bordered)
                .accessibilityLabel(Text("Cancel Download, \(pack.displayName)"))
        case .installing:
            ProgressView().accessibilityLabel(Text("Installing \(pack.displayName)"))
        default:
            if state == .installed || state == .updateAvailable {
                Button("Delete", role: .destructive, action: onRemove)
                    .buttonStyle(.bordered)
                    .accessibilityLabel(Text("Delete \(pack.displayName)"))
            }
            if state != .installed {
                Button(state == .updateAvailable ? "Update" : "Download") {
                    store.install(pack, quality: model.settings.quality)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityLabel(state == .updateAvailable ? Text("Update \(pack.displayName)") : Text("Download \(pack.displayName)"))
            }
        }
    }

    private func statusText(_ s: VoiceStore.PackState) -> String {
        switch s {
        case .notInstalled: String(localized: "Not Downloaded")
        case .installed: String(localized: "Downloaded")
        case .updateAvailable: String(localized: "Update Available")
        }
    }
}

/// Size, speed, time elapsed and time remaining. The amount is the element's value, which
/// VoiceOver reads at its own pace.
struct DownloadProgressView: View {
    let phase: VoiceStore.Phase
    let name: String

    var body: some View {
        switch phase {
        case .downloading(let p):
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
        if p.bytesPerSecond > 0 { parts.append(String(localized: "\(Format.bytes(Int64(p.bytesPerSecond))) per second")) }
        if let r = p.remaining { parts.append(String(localized: "\(Format.duration(r)) remaining")) }
        return parts.joined(separator: " · ")
    }
}

/// A round badge with the voice's initial.
struct VoiceAvatar: View {
    let name: String
    let female: Bool

    var body: some View {
        Image(systemName: "waveform")
            .font(.title3.bold())
            .foregroundStyle(.white)
            .frame(width: 44, height: 44)
            .background(LinearGradient(colors: female ? [Color(red: 0.62, green: 0.13, blue: 0.40), Color(red: 0.40, green: 0.16, blue: 0.55)]
                                                : [.fasihAccent, .fasihDeep],
                                       startPoint: .topLeading, endPoint: .bottomTrailing), in: .circle)
            .accessibilityHidden(true)
    }
}

/// RHVoice's catalogue: languages, then their voices.
struct CatalogLanguagesView: View {
    @Environment(VoiceStore.self) private var store

    var body: some View {
        List {
            if let e = store.rhvoiceError {
                Label(e, systemImage: "wifi.exclamationmark").foregroundStyle(.fasihSecondary)
            }
            ForEach(store.languages) { lang in
                NavigationLink {
                    CatalogVoicesView(language: lang)
                } label: {
                    HStack {
                        Text(lang.displayName)
                        Spacer()
                        let n = lang.voices.filter { store.installedCatalog.contains(store.catalogKey(lang, $0)) }.count
                        Text(n > 0 ? String(localized: "\(n) Downloaded") : String(localized: "\(lang.voices.count) Voices"))
                            .foregroundStyle(.fasihSecondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .overlay {
            if store.languages.isEmpty && store.rhvoiceError == nil { ProgressView("Loading…") }
        }
        .navigationTitle("Other Languages")
        .task { if store.languages.isEmpty { await store.loadRHVoiceCatalog() } }
        .refreshable { await store.loadRHVoiceCatalog() }
    }
}

struct CatalogVoicesView: View {
    let language: CatalogLanguage
    @Environment(AppModel.self) private var model
    @Environment(VoiceStore.self) private var store

    var body: some View {
        List {
            Section {
                ForEach(language.voices) { voice in
                    let key = store.catalogKey(language, voice)
                    let installed = store.installedCatalog.contains(key)
                    let phase = store.phases[key] ?? .idle
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(voice.name).font(.headline)
                                Text(installed ? "Downloaded" : "Not Downloaded").font(.subheadline).foregroundStyle(.fasihSecondary)
                            }
                            .accessibilityElement(children: .combine)
                            Spacer()
                            switch phase {
                            case .downloading:
                                Button("Cancel", role: .cancel) { store.cancel(key) }
                                    .accessibilityLabel(Text("Cancel Download, \(voice.name)"))
                            case .installing:
                                ProgressView().accessibilityLabel(Text("Installing \(voice.name)"))
                            default:
                                if installed {
                                    Button("Delete", role: .destructive) {
                                        var s = model.settings
                                        store.remove(voice, of: language, settings: &s)
                                        model.settings = s
                                    }
                                    .accessibilityLabel(Text("Delete \(voice.name)"))
                                } else {
                                    Button("Download") { store.install(voice, of: language) }
                                        .buttonStyle(.borderedProminent)
                                        .accessibilityLabel(Text("Download \(voice.name)"))
                                }
                            }
                        }
                        .rowButtons()
                        DownloadProgressView(phase: phase, name: voice.name)
                    }
                }
            } footer: {
                Text("These voices are made by their authors and listed in the RHVoice Voice Manager catalog by Alexander Linkov.")
                    .footnoteStyle()
            }
        }
        .navigationTitle(language.displayName)
    }
}

private extension FasihVoice {
    var installedRowID: String { "installed-\(id)" }
}

private extension VoicePack {
    var packRowID: String { "pack-\(id)" }
}
