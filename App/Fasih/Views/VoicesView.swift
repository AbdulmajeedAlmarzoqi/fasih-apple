import FasihEngine
import FasihKit
import SwiftUI

/// Voices: the ones the user has, Fasih's voice packs to download, and RHVoice's voices
/// in other languages (Tools > Fasih > Download voices in NVDA).
struct VoicesView: View {
    @Environment(AppModel.self) private var model
    @Environment(VoiceStore.self) private var store
    @Environment(Speaker.self) private var speaker
    @State private var confirmRemove: VoicePack?

    var body: some View {
        List {
            Section {
                ForEach(VoiceLibrary.shared.allVoices) { voice in
                    InstalledVoiceRow(voice: voice)
                }
            } header: {
                Text("Your voices")
            } footer: {
                Text("Arabic voices are offered to VoiceOver and Spoken Content. English and French voices read the non-Arabic parts of a text.")
            }

            Section {
                if let error = store.catalogError {
                    Label(error, systemImage: "wifi.exclamationmark").font(.footnote).foregroundStyle(.fasihSecondary)
                }
                ForEach(store.packs) { pack in
                    PackRow(pack: pack, onRemove: { confirmRemove = pack })
                }
            } header: {
                Text("Fasih voices to download")
            } footer: {
                Text("All Arabic voices speak at the same pace and loudness, so you can switch between them without readjusting VoiceOver.")
            }

            Section {
                NavigationLink {
                    CatalogLanguagesView()
                } label: {
                    LabeledExplanation(title: "Voices in other languages",
                                       detail: "RHVoice voices published for the RHVoice Voice Manager. An installed voice can read text in its language as Fasih's secondary voice.")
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
            Button("Remove", role: .destructive) {
                var s = model.settings
                store.remove(pack, settings: &s)
                model.settings = s
            }
        } message: { _ in
            Text("You can download it again at any time.")
        }
    }

    private var confirmTitle: Text {
        Text("Remove \(confirmRemove?.displayName ?? "")?")
    }
}

/// A voice the user has.
struct InstalledVoiceRow: View {
    let voice: FasihVoice
    @Environment(AppModel.self) private var model
    @Environment(Speaker.self) private var speaker

    private var isAppVoice: Bool { model.settings.voice == voice.name }

    var body: some View {
        HStack(spacing: 12) {
            VoiceAvatar(name: voice.displayName, female: voice.isFemale)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(voice.displayName).font(.headline)
                    if isAppVoice {
                        Text("In use").font(.caption.weight(.semibold))
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Color.fasihAccent.opacity(0.18), in: .capsule)
                    }
                }
                Text(([Format.language(voice.language), Format.gender(voice.gender)]
                      + (voice.bundled ? [String(localized: "Included")] : [])).joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(.fasihSecondary)
            }
            Spacer(minLength: 8)
            Button {
                listen()
            } label: {
                Label("Listen", systemImage: "play.circle.fill").labelStyle(.iconOnly).font(.title2)
            }
            .rowButtons()
            .accessibilityLabel("Listen to \(voice.displayName)")
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: Text("Listen")) { listen() }
        .accessibilityAction(named: Text("Use in the app")) { use() }
        .contextMenu {
            Button("Listen", systemImage: "play") { listen() }
            if voice.isArabic { Button("Use in the app", systemImage: "checkmark") { use() } }
        }
    }

    private func use() {
        guard voice.isArabic else { return }
        model.settings.voice = voice.name
        AccessibilityNotification.Announcement(String(localized: "\(voice.displayName) is now the app's voice.")).post()
    }

    private func listen() {
        switch voice.language {
        case "ar":
            speaker.speak("مرحبًا، أنا \(voice.nameArabic)، أحد أصوات فصيح. يسعدني أن أقرأ لك.", voice: voice.name)
        case "fr":
            speaker.speak("Bonjour, je suis \(voice.name), la voix française de Fasih.", secondary: voice.name)
        default:
            speaker.speak("Hello, I am \(voice.name), an English voice of Fasih.", secondary: voice.name)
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

    var body: some View {
        let state = store.state(of: pack)
        let phase = store.phases[pack.id] ?? .idle
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                VoiceAvatar(name: pack.displayName, female: pack.gender == "female")
                VStack(alignment: .leading, spacing: 3) {
                    Text(pack.displayName).font(.headline)
                    Text("\(Format.gender(pack.gender)) · \(Format.bytes(Int64(pack.size))) · \(statusText(state))")
                        .font(.subheadline).foregroundStyle(state == .updateAvailable ? Color.fasihAccent : .secondary)
                    Text(pack.localizedDescription).font(.footnote).foregroundStyle(.fasihSecondary)
                }
                .accessibilityElement(children: .combine)
            }
            HStack(spacing: 10) {
                if let sample = store.sampleURL(for: pack) {
                    Button { speaker.play(file: sample) } label: { Label("Listen", systemImage: "play.circle") }
                        .accessibilityLabel("Listen to a sample of \(pack.displayName)")
                }
                Spacer()
                actions(state: state, phase: phase)
            }
            .rowButtons()
            .controlSize(.small)
            DownloadProgressView(phase: phase, name: pack.displayName)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func actions(state: VoiceStore.PackState, phase: VoiceStore.Phase) -> some View {
        switch phase {
        case .downloading:
            Button(role: .cancel) { store.cancel(pack.id) } label: { Label("Cancel", systemImage: "xmark.circle") }
                .accessibilityLabel("Cancel downloading \(pack.displayName)")
        case .installing:
            ProgressView().accessibilityLabel("Installing \(pack.displayName)")
        default:
            if state == .installed || state == .updateAvailable {
                Button(role: .destructive, action: onRemove) { Label("Remove", systemImage: "trash") }
                    .accessibilityLabel("Remove \(pack.displayName)")
            }
            if state != .installed {
                Button { store.install(pack, quality: model.settings.quality) } label: {
                    Label(state == .updateAvailable ? "Update" : "Install",
                          systemImage: state == .updateAvailable ? "arrow.triangle.2.circlepath" : "arrow.down.circle")
                }
                .buttonStyle(.borderedProminent)
                .accessibilityLabel(state == .updateAvailable ? Text("Update \(pack.displayName)") : Text("Install \(pack.displayName)"))
            }
        }
    }

    private func statusText(_ s: VoiceStore.PackState) -> String {
        switch s {
        case .notInstalled: String(localized: "Not installed")
        case .installed: String(localized: "Installed")
        case .updateAvailable: String(localized: "Update available")
        }
    }
}

/// Size, speed, time elapsed and left, as the add-on's progress window shows them. The
/// amount is the element's value, which VoiceOver reads at its own pace.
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
        if p.bytesPerSecond > 0 { parts.append(String(localized: "\(Format.bytes(Int64(p.bytesPerSecond)))/s")) }
        parts.append(String(localized: "\(Format.duration(p.elapsed)) elapsed"))
        if let r = p.remaining { parts.append(String(localized: "\(Format.duration(r)) left")) }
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
            .background(LinearGradient(colors: female ? [.pink.opacity(0.85), .purple.opacity(0.85)] : [.fasihAccent, .fasihDeep],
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
                        Text(n > 0 ? String(localized: "\(n) installed") : String(localized: "\(lang.voices.count) voices"))
                            .foregroundStyle(.fasihSecondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .overlay {
            if store.languages.isEmpty && store.rhvoiceError == nil { ProgressView("Loading the catalogue…") }
        }
        .navigationTitle("Other languages")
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
                                Text(installed ? "Installed" : "Not installed").font(.subheadline).foregroundStyle(.fasihSecondary)
                            }
                            .accessibilityElement(children: .combine)
                            Spacer()
                            switch phase {
                            case .downloading:
                                Button("Cancel", role: .cancel) { store.cancel(key) }
                                    .accessibilityLabel("Cancel downloading \(voice.name)")
                            case .installing:
                                ProgressView().accessibilityLabel("Installing \(voice.name)")
                            default:
                                if installed {
                                    Button("Remove", role: .destructive) {
                                        var s = model.settings
                                        store.remove(voice, of: language, settings: &s)
                                        model.settings = s
                                    }
                                    .accessibilityLabel("Remove \(voice.name)")
                                } else {
                                    Button("Install") { store.install(voice, of: language) }
                                        .buttonStyle(.borderedProminent)
                                        .accessibilityLabel("Install \(voice.name)")
                                }
                            }
                        }
                        .rowButtons()
                        DownloadProgressView(phase: phase, name: voice.name)
                    }
                }
            } footer: {
                Text("RHVoice voices by their authors, from the catalogue of Alexander Linkov's RHVoice Voice Manager.")
            }
        }
        .navigationTitle(language.displayName)
    }
}
