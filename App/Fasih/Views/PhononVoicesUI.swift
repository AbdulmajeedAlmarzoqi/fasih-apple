import FasihEngine
import FasihKit
import FasihPhonon
import SwiftUI

// Fasih 2.23's Phonon voices in the app: their models in the Voice Store (Arabic first, then the other languages), the
// voices themselves among the user's voices, tagged Phonon as Fasih's are tagged Premium, and their settings.

extension Format {
    /// The tag of a Phonon voice, as Premium and Neural tag other voices.
    static var phonon: String { String(localized: "Phonon", comment: "A Phonon voice: one of Gradium's optional voices") }
}

extension PhononVoiceInfo {
    /// Its name in the interface's language: "Bilal", "بلال".
    var displayName: String { VoiceDescriptions.arabicInterface && isArabic ? nameArabic : name }

    /// "Female", "Male", or nil for a character voice (Gradium's catalogue gives it no gender).
    var genderName: String? { gender.map(Format.gender) }

    /// Its language, with the region of its accent where its language's voices have more than one: "Arabic",
    /// "English (United Kingdom)", "Spanish (Mexico)".
    func languageName(among voices: [PhononVoiceInfo]) -> String {
        if let region, Set(voices.filter { $0.language == language }.compactMap(\.region)).count > 1,
           let name = Locale.current.localizedString(forIdentifier: "\(language)_\(region)") {
            return name
        }
        return Format.language(language)
    }

    /// A search finds it by its name, in English or Arabic, or by Phonon's name.
    func matches(_ query: String) -> Bool { SearchText.matches(query, [name, nameArabic, "Phonon", "فونون", Format.phonon]) }
}

extension PhononCatalogModel {
    /// Its languages in the interface's language, by which the Voice Store lists it: "Arabic"; "English, French, German,
    /// Portuguese, and Spanish". The model's own name is `name`.
    var languagesTitle: String { languages.map(Format.language).formatted(.list(type: .and)) }

    /// Its voices' names, the Arabic ones in Arabic in an Arabic interface.
    var voiceNames: [String] {
        guard isArabic && VoiceDescriptions.arabicInterface else { return voices }
        return voices.map { PhononStore.knownVoices[$0]?.arabic ?? $0 }
    }

    /// The names under its title, when they are few: "Bilal, Ammar, Suhaib, Asma, Zainab, and Tala".
    var voiceList: String? { voices.count <= 8 ? voiceNames.formatted(.list(type: .and)) : nil }

    /// What its row says of it: how many voices, and the download's size.
    var details: [String] { [String(localized: "\(voices.count) Voices"), Format.bytes(size)] }

    /// A search finds it by its languages' names (in the interface's language, in Arabic, in English and in each
    /// language itself), by its voices' names, and by Phonon's name.
    func matches(_ query: String) -> Bool {
        guard !query.isEmpty else { return true }
        let names = languages.flatMap { VoiceLanguage(code: $0, name: $0).searchNames }
        return SearchText.matches(query, names + voices + voiceNames + ["Phonon", "فونون", Format.phonon])
    }

    /// Every model: Arabic, then the others in the order of their names.
    static var allByTitle: [PhononCatalogModel] { [PhononCatalog.arabic] + otherModelsByTitle }

    /// The other languages' models in the order of their names.
    static var otherModelsByTitle: [PhononCatalogModel] {
        PhononCatalog.otherModels.sorted { $0.languagesTitle.localizedStandardCompare($1.languagesTitle) == .orderedAscending }
    }
}

/// A short line in a Phonon voice's own language, with its name where its language writes names in Latin letters.
///
/// A voice the user added may have any name: one written in other letters than its language's would be read by another
/// voice, or spelled, so it is left out.
enum PhononSamples {
    static func text(for voice: PhononVoiceInfo) -> String {
        let n = voice.name
        if voice.isAdded, !named(n, inLettersOf: voice.language) { return unnamed(voice.language) }
        switch voice.language {
        case "ar": return "مرحبًا، أنا \(voice.nameArabic). يسعدني أن أقرأ لك."
        case "fr": return "Bonjour, je m’appelle \(n)."
        case "de": return "Hallo, ich heiße \(n)."
        case "es": return "Hola, me llamo \(n)."
        case "pt": return "Olá, meu nome é \(n)."
        case "it": return "Ciao, mi chiamo \(n)."
        case "nl": return "Hallo, mijn naam is \(n)."
        case "fi": return "Hei, nimeni on \(n)."
        case "no": return "Hei, jeg heter \(n)."
        case "sv": return "Hej, jag heter \(n)."
        case "pl": return "Cześć, mam na imię \(n)."
        case "ja": return "こんにちは。よろしくお願いします。"
        case "ko": return "안녕하세요. 만나서 반갑습니다."
        case "hi": return "नमस्ते, आपसे मिलकर खुशी हुई।"
        default: return "Hello, my name is \(n)."
        }
    }

    private static func named(_ name: String, inLettersOf language: String) -> Bool {
        let letters = name.unicodeScalars.filter(\.properties.isAlphabetic)
        let arabic = letters.filter { (0x0600...0x06FF).contains($0.value) }.count
        return !letters.isEmpty && (language == "ar" ? arabic == letters.count : letters.allSatisfy { $0.value < 0x0250 })
    }

    private static func unnamed(_ language: String) -> String {
        switch language {
        case "ar": "مرحبًا، يسعدني أن أقرأ لك."
        case "fr": "Bonjour, je lis pour vous."
        case "de": "Hallo, ich lese für Sie."
        case "es": "Hola, leo para usted."
        case "pt": "Olá, eu leio para você."
        case "it": "Ciao, leggo per te."
        case "nl": "Hallo, ik lees voor u."
        case "fi": "Hei, luen sinulle."
        case "no": "Hei, jeg leser for deg."
        case "sv": "Hej, jag läser för dig."
        case "pl": "Cześć, czytam dla ciebie."
        case "ja": "こんにちは。よろしくお願いします。"
        case "ko": "안녕하세요. 만나서 반갑습니다."
        case "hi": "नमस्ते, आपसे मिलकर खुशी हुई।"
        default: "Hello, I read for you."
        }
    }
}

extension Speaker {
    /// A few words in a Phonon voice: an Arabic voice reads them as the app's voice would; one of another language reads
    /// a line of its own language, as the voice of that language it is.
    func playSample(of voice: PhononVoiceInfo) {
        let text = PhononSamples.text(for: voice)
        if voice.isArabic {
            speak(text, voice: voice.id)
        } else {
            speak(SpeechSequence(items: [.text(text)], language: voice.language), voice: voice.id, secondary: voice.id)
        }
    }
}

/// The notes under the Phonon voices.
enum PhononNotes {
    static var optional: String {
        String(localized: "Phonon voices are optional voices by Gradium. They’re for noncommercial use only.")
    }
    static var otherLanguages: String {
        String(localized: "Phonon voices in other languages read text in their language as secondary voices.")
    }
    /// Under Add Voice File….
    static var addVoice: String {
        String(localized: "Add a voice you made or downloaded in Gradium Studio, or one from Gradium’s voice catalog.")
    }
    static var unsupported: String {
        String(localized: "Phonon voices need a Mac with Apple silicon.")
    }
}

// MARK: - the Voice Store

/// The Phonon voices' screen in the Voice Store (iPhone and iPad): the Arabic model, Add Voice File…, then the models of
/// the other languages.
struct PhononStoreView: View {
    @State private var importing: VoiceFileRequest?

    var body: some View {
        List {
            Section {
                PhononModelRow(model: PhononCatalog.arabic)
            } footer: {
                Text(PhononNotes.optional).footnoteStyle()
            }
            // 3.0: a voice from the user's own file
            Section {
                Button("Add Voice File…") { importing = .phonon }
            } footer: {
                Text(PhononNotes.addVoice).footnoteStyle()
            }
            Section {
                ForEach(PhononCatalogModel.otherModelsByTitle) { PhononModelRow(model: $0) }
            } header: {
                Text("Other Languages").headerStyle()
            } footer: {
                Text(PhononNotes.otherLanguages).footnoteStyle()
            }
        }
        .navigationTitle(StoreEngine.phonon.title)
        .phononModelDialogs()
        .installVoiceFile($importing)
    }
}

#if os(macOS)
/// The Phonon voices' screen in the Voice Store on Mac: Arabic, then the other languages, with Add Voice File… under them.
struct MacPhononStoreView: View {
    @Environment(VoiceStore.self) private var voiceStore
    @State private var importing: VoiceFileRequest?

    var body: some View {
        if voiceStore.phonon.isSupported {
            List {
                Section {
                    PhononModelRow(model: PhononCatalog.arabic)
                }
                Section {
                    ForEach(PhononCatalogModel.otherModelsByTitle) { PhononModelRow(model: $0) }
                } header: {
                    Text("Other Languages")
                }
            }
            .listStyle(.inset)
            .accessibilityLabel(Text(StoreEngine.phonon.title))
            .navigationTitle(StoreEngine.phonon.title)
            .storeNotes {
                Text(PhononNotes.optional)
                Text(PhononNotes.otherLanguages)
            } accessory: {
                Button("Add Voice File…") { importing = .phonon }
                    .help(PhononNotes.addVoice)
                    .accessibilityHint(Text(PhononNotes.addVoice))
            }
            .phononModelDialogs()
            .installVoiceFile($importing)
        } else {
            // an Intel Mac: Gradium's core is built for Apple silicon only
            ContentUnavailableView {
                Label(StoreEngine.phonon.title, systemImage: StoreEngine.phonon.symbol)
            } description: {
                Text(PhononNotes.unsupported)
            }
            .navigationTitle(StoreEngine.phonon.title)
        }
    }
}
#endif

/// A Phonon model: its languages, voices and size, its sample once installed, and Download, Update, Cancel or Delete.
/// VoiceOver reads it as one element on iPhone and iPad (activating it downloads it, or plays its sample once installed;
/// the rest is in its actions), and as a row of a description and its buttons on Mac.
struct PhononModelRow: View {
    let model: PhononCatalogModel
    @Environment(VoiceStore.self) private var voiceStore
    @Environment(Speaker.self) private var speaker
    @Environment(\.dynamicTypeSize) private var typeSize

    private var store: PhononVoiceStore { voiceStore.phonon }
    private var phase: VoiceStore.Phase { store.phase(model) }
    private var installed: Bool { store.isInstalled(model) }
    private var update: Bool { store.hasUpdate(model) && !busy }
    private var busy: Bool { store.isBusy(model) }
    private var isDownloading: Bool { if case .downloading = phase { true } else { false } }
    /// The voice its sample is played in: the first of the model's voices installed.
    private var sampleVoice: PhononVoiceInfo? {
        let installed = store.voices(of: model)
        return model.voices.lazy.compactMap { name in installed.first { $0.name == name } }.first
    }
    private var playing: Bool { sampleVoice.map { speaker.isPlayingSample(of: $0.id) } ?? false }

    /// The voices the user added to it: "Added by You: Sami and Mona".
    private var addedList: String? {
        let names = store.addedVoices(of: model).map(\.name)
        return names.isEmpty ? nil : String(localized: "Added by You: \(names.formatted(.list(type: .and)))")
    }

    private var state: [String?] {
        [addedList,
         installed ? String(localized: "Installed") : nil,
         update ? String(localized: "Update Available") : nil,
         DownloadProgressView.summary(phase),
         playing ? String(localized: "Playing") : nil]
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
                    Text(model.languagesTitle).font(.body.weight(.semibold))
                    if installed {
                        Text("Installed").font(.caption).foregroundStyle(.secondary)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(.quaternary, in: .capsule)
                    }
                    if update {
                        Text("Update Available").font(.caption).foregroundStyle(Color.fasihAccent)
                    }
                }
                Text(model.details.joined(separator: " · ")).font(.callout).foregroundStyle(.secondary)
                if let list = model.voiceList {
                    Text(list).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if let addedList {
                    Text(addedList).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                DownloadProgressView(phase: phase, name: model.languagesTitle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isStaticText)
            .accessibilityLabel(Text(verbatim: Format.spoken([model.languagesTitle] + model.details + [model.voiceList] + state)))
            HStack(spacing: 8) {
                sampleButton
                controls
            }
            .controlSize(.small)
            .labelStyle(.titleAndIcon)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
        .contextMenu { menu }
    }
    #else
    /// Being installed and compiled for this device, after the download: no button meanwhile.
    private var settingUp: Bool {
        switch phase {
        case .installing, .preparing: true
        default: false
        }
    }

    private var phoneRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                symbol(size: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.languagesTitle).font(.headline)
                    Text(model.details.joined(separator: " · ")).font(.subheadline).foregroundStyle(.fasihSecondary)
                    if let list = model.voiceList {
                        Text(list).font(.footnote).foregroundStyle(.fasihSecondary)
                    }
                    if let addedList {
                        Text(addedList).font(.footnote).foregroundStyle(.fasihSecondary)
                    }
                    if installed {
                        Label("Installed", systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.fasihAccent)
                    }
                    if update {
                        Text("Update Available").font(.caption.weight(.semibold)).foregroundStyle(Color.fasihAccent)
                    }
                }
                Spacer(minLength: 8)
                // Download or Cancel beside it, as the neural voices' rows have them
                if !installed {
                    controls
                        .rowButtons()
                        .controlSize(.small)
                }
            }
            // installed: its sample, then Update and Delete (or Cancel, while an update downloads)
            if installed && !settingUp {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        sampleButton
                        Spacer()
                        controls
                    }
                    // large text: the buttons one under the other
                    VStack(alignment: .leading, spacing: 10) {
                        sampleButton
                        controls
                    }
                }
                .rowButtons()
                .controlSize(.small)
            }
            DownloadProgressView(phase: phase, name: model.languagesTitle)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(model.languagesTitle))
        .accessibilityValue(Text(Format.spoken(model.details + [model.voiceList] + state)))
        .accessibilityAddTraits(busy ? [] : .isButton)
        .accessibilityAddTraits(isDownloading ? .updatesFrequently : [])
        .accessibilityHint(hint)
        .accessibilityAction { activate() }
        .accessibilityActions { menu }
        .contextMenu { menu }
    }
    #endif

    private var hint: Text {
        if busy { return Text(verbatim: "") }
        if installed { return playing ? Text("Stops the sample.") : Text("Plays a sample.") }
        return Text("Downloads the voices.")
    }

    /// Double-tap: the sample once installed, else the download.
    private func activate() {
        if installed { toggleSample() } else if !busy { store.download(model) }
    }

    /// The model's waveform, the size of the avatars of the voices' rows (none at the accessibility sizes).
    @ViewBuilder
    private func symbol(size: CGFloat) -> some View {
        if !typeSize.isAccessibilitySize {
            Image(systemName: "waveform")
                .font(size < 40 ? .body.bold() : .title3.bold())
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(LinearGradient(colors: [.fasihAccent, .fasihDeep], startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: .circle)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var sampleButton: some View {
        if installed, sampleVoice != nil, !busy {
            Button(action: toggleSample) {
                Label(playing ? "Stop Sample" : "Play Sample", systemImage: playing ? "stop.circle" : "play.circle")
            }
            .accessibilityLabel(named(playing ? String(localized: "Stop Sample") : String(localized: "Play Sample")))
        }
    }

    /// Download, Cancel, or Update and Delete.
    @ViewBuilder
    private var controls: some View {
        switch phase {
        case .queued, .downloading:
            Button("Cancel", role: .cancel) { store.cancel(model) }
                .buttonStyle(.bordered)
                .accessibilityLabel(named(installed ? String(localized: "Cancel Update") : String(localized: "Cancel Download")))
        case .installing, .preparing:
            EmptyView()   // the progress view says it
        default:
            if installed {
                if update {
                    Button("Update") { store.download(model) }
                        .buttonStyle(.borderedProminent)
                        .accessibilityLabel(named(String(localized: "Update")))
                }
                Button("Delete", role: .destructive) { store.pendingDelete = model }
                    .buttonStyle(.bordered)
                    .accessibilityLabel(named(String(localized: "Delete")))
            } else {
                Button("Download") { store.download(model) }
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
            Button(installed ? "Cancel Update" : "Cancel Download", systemImage: "xmark.circle") { store.cancel(model) }
        case .installing, .preparing:
            EmptyView()
        default:
            if installed {
                if sampleVoice != nil {
                    Button(playing ? "Stop Sample" : "Play Sample", systemImage: playing ? "stop" : "play") { toggleSample() }
                }
                if update {
                    Button("Update", systemImage: "arrow.down.circle") { store.download(model) }
                }
                Button("Delete", systemImage: "trash", role: .destructive) { store.pendingDelete = model }
            } else {
                Button("Download", systemImage: "arrow.down.circle") { store.download(model) }
            }
        }
    }

    private func toggleSample() {
        guard let voice = sampleVoice else { return }
        speaker.toggleSample(of: voice.id) { speaker.playSample(of: voice) }
    }

    /// A button's name with the model's ("Download, Arabic"), so the buttons of different rows are told apart.
    private func named(_ action: String) -> Text { Text(verbatim: Format.spoken([action, model.languagesTitle])) }
}

extension View {
    /// The question the Phonon models ask before Delete.
    func phononModelDialogs(isActive: Bool = true) -> some View { modifier(PhononModelDialogs(isActive: isActive)) }
}

private struct PhononModelDialogs: ViewModifier {
    let isActive: Bool
    @Environment(AppModel.self) private var model
    @Environment(VoiceStore.self) private var voiceStore

    func body(content: Content) -> some View {
        let store = voiceStore.phonon
        content
            .alert(Text("Delete “\(store.pendingDelete?.languagesTitle ?? "")”?"),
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
                let added = store.addedVoices(of: item).map(\.name)
                if added.isEmpty {
                    Text("Its Phonon voices will be removed. You can download them again at any time.")
                } else {
                    Text("Its Phonon voices will be removed, including those you added: \(added.formatted(.list(type: .and))). To use yours again, you’ll need their files.")
                }
            }
    }
}

// MARK: - the user's voices

/// A Phonon voice the user has (iPhone and iPad). Activating it plays a few words in it (again: stops them); an Arabic
/// one can be made the voice Fasih speaks with in this app. It is deleted with its model, in the Voice Store; one the
/// user added, on its own. Its info button opens its details.
struct PhononVoiceRow: View {
    let voice: PhononVoiceInfo
    /// Delete, for a voice the user added.
    let onRemove: () -> Void
    let onInfo: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(VoiceStore.self) private var store
    @Environment(Speaker.self) private var speaker
    @Environment(\.dynamicTypeSize) private var typeSize

    private var isAppVoice: Bool { model.settings.voice == voice.id }
    private var canUse: Bool { voice.isArabic && !isAppVoice }
    private var playing: Bool { speaker.isPlayingSample(of: voice.id) }
    /// "Arabic · Male · Phonon", as Fasih's voices say "Arabic · Male · Premium"; a character voice has no gender.
    private var details: [String] {
        [voice.languageName(among: store.phonon.voices), voice.genderName, Format.phonon].compactMap { $0 }
    }

    var body: some View {
        HStack(spacing: 4) {
            Button(action: toggleSample) {
                HStack(spacing: 12) {
                    if !typeSize.isAccessibilitySize {
                        VoiceAvatar(name: voice.displayName, female: voice.gender == "female")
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
                // VoiceOver lists them last to first: Delete is the last it offers
                if voice.isAdded { Button("Delete", action: onRemove) }
                Button("More Info", action: onInfo)
                if canUse { Button("Use in This App") { use() } }
            }
            .contextMenu {
                Button(playing ? "Stop Sample" : "Play Sample", systemImage: playing ? "stop" : "play") { toggleSample() }
                if canUse { Button("Use in This App", systemImage: "checkmark.circle") { use() } }
                if voice.isAdded {
                    Divider()
                    Button("Delete", systemImage: "trash", role: .destructive, action: onRemove)
                }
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

/// How the Phonon voices read (upstream's Phonon settings), once a Phonon model is installed: their own diacritics, the
/// final vowel, the variation, waiting before speaking (2.23), and Measure Voices Again. Fasih's own settings (rate, the reading options, the dictionary)
/// apply to them as to every Fasih voice.
struct PhononSettingsSection: View {
    @Binding var settings: FasihSettings
    @Environment(VoiceStore.self) private var store

    /// The variation as the picker offers it: the model's own (-1), or 0 to 100 in steps of 10.
    private var variation: Binding<Int> {
        Binding(get: {
            let v = settings.phononVariation
            return v < 0 ? -1 : min(100, (v + 5) / 10 * 10)
        }, set: { settings.phononVariation = $0 })
    }

    var body: some View {
        if store.phonon.hasInstalledModels {
            Section {
                Toggle("Use Phonon’s Own Diacritics", isOn: $settings.phononOwnDiacritics)
            } header: {
                Text("Phonon Voices").headerStyle()
            } footer: {
                Text("Arabic Phonon voices read without Fasih’s diacritizer. Diacritics you write and those in your dictionary are still read.")
                    .footnoteStyle()
            }
            Section {
                Toggle("Say Final Vowel", isOn: $settings.phononFinalVowels)
            } footer: {
                Text("When Fasih keeps a sentence’s final vowel, Phonon voices say it.")
                    .footnoteStyle()
            }
            Section {
                Picker("Variation", selection: variation) {
                    Text("Model’s Own").tag(-1)
                    ForEach(0...10, id: \.self) { step in
                        Text((step * 10).formatted()).tag(step * 10)
                    }
                }
            } footer: {
                Text("How much each reading may differ from the last. At 0, a sentence is read the same way every time.")
                    .footnoteStyle()
            }
            Section {
                Toggle("Wait Before Speaking", isOn: $settings.phononWaitBeforeSpeaking)
            } footer: {
                Text("Phonon voices start speaking only when this device can keep up with the whole sentence, so speech never breaks. Speech may start later.")
                    .footnoteStyle()
            }
            Section {
                if store.phonon.isMeasuring {
                    LabeledContent {
                        ProgressView().controlSize(.small)
                    } label: {
                        Text("Measuring Voices…")
                    }
                    .accessibilityElement(children: .combine)
                } else {
                    Button("Measure Voices Again") {
                        store.phonon.measureAgain()
                        AccessibilityNotification.Announcement(String(localized: "Measuring Voices…")).post()
                    }
                }
            } footer: {
                Text("Each Phonon voice is matched to Fasih’s voices in loudness, speed, and tone.")
                    .footnoteStyle()
            }
        }
    }
}
