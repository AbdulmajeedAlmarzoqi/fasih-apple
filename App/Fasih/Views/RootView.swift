import FasihKit
import SwiftUI

/// The app's sections: tabs on iPhone, a sidebar on iPad and Mac. On Mac, Settings is the
/// app's Settings window instead of a section, and the Voice Store is a section of its own
/// (on iPhone and iPad it is opened from Voices).
enum AppSection: String, CaseIterable, Identifiable {
    case listen, voices, voiceStore, trainer, diacritize, dictionary, settings
    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .listen: "Listen"
        case .voices: "Voices"
        case .voiceStore: "Voice Store"
        case .trainer: "Voice Training"
        case .diacritize: "Diacritize"
        case .dictionary: "Dictionary"
        case .settings: "Settings"
        }
    }

    var symbol: String {
        switch self {
        case .listen: "waveform"
        case .voices: "person.wave.2"
        case .voiceStore: "arrow.down.circle"
        case .trainer: "waveform.badge.plus"
        case .diacritize: "character.textbox"
        case .dictionary: "character.book.closed"
        case .settings: "gearshape"
        }
    }

    @ViewBuilder
    var content: some View {
        switch self {
        case .listen: ListenView()
        #if os(macOS)
        case .voices: MacVoicesView(mode: .installed)
        case .voiceStore: MacVoiceStoreView()
        case .trainer: TrainerView()
        #else
        case .voices: VoicesView()
        case .voiceStore: VoiceStoreView()
        // training is on Mac only
        case .trainer: VoiceStoreView()
        #endif
        case .diacritize: DiacritizeView()
        case .dictionary: DictionaryView()
        case .settings: SettingsView()
        }
    }

    #if os(macOS)
    static let sidebar: [AppSection] = [.listen, .voices, .voiceStore, .trainer, .diacritize, .dictionary]
    #else
    static let tabs: [AppSection] = [.listen, .voices, .diacritize, .dictionary, .settings]
    #endif
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @SceneStorage("section") private var section: AppSection = .listen
    /// Voices to save as voice packs, asked for by a voice's Save Voice or several selected voices.
    @State private var saveRequest: [VoicePack]?
    /// Files shared with Fasih from another app, or opened with it, then the request to install the voices in them.
    @State private var opened: [URL] = []
    @State private var openedVoices: VoiceFileRequest?
    /// This window, for the launch sheets (shown in one window only).
    @State private var window = UUID()
    @Environment(\.openURL) private var openURL

    var body: some View {
        @Bindable var updates = model.updates
        @Bindable var store = model.voiceStore
        let launch = model.launch
        #if os(macOS)
        let files = OpenedFiles.shared
        #endif
        content
            .saveVoices($saveRequest)
            .installVoiceFile($openedVoices)
            #if os(macOS)
            // an open window is there for files opened: SwiftUI would open another for each
            .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
            // `AppDelegate` is given them: one window takes them, the one that shows the launch sheets
            .onChange(of: files.waiting, initial: true) { takeFiles() }
            .onChange(of: launch.host) { _, host in
                // the window that did was closed: another one open takes its place
                if host == nil { launch.claimHost(window) }
                takeFiles()
            }
            #else
            .onOpenURL { if $0.isFileURL { opened.append($0) } }
            #endif
            .task(id: opened) { await installOpened() }
            .sheet(isPresented: $updates.showResult) {
                UpdateSheet()
            }
            // the welcome, What's New and Help Improve Fasih, one at a time (`LaunchFlow`)
            .sheet(item: Binding(get: { launch.host == window ? launch.sheet : nil },
                                 set: { if $0 == nil { launch.finish() } }),
                   onDismiss: { launch.dismissed() }) { sheet in
                LaunchSheetView(sheet: sheet)
            }
            .onAppear { launch.claimHost(window) }
            .onDisappear { launch.releaseHost(window) }
            // a voice just downloaded from the store: offered for the app to speak with (Fasih 2.2)
            .alert(store.offeredVoice.map { Text("Use “\($0.displayName)”?") } ?? Text(verbatim: ""),
                   isPresented: Binding(get: { store.offeredVoice.map { $0.name != model.settings.voice } ?? false },
                                        set: { if !$0 { store.offeredVoice = nil } }),
                   presenting: store.offeredVoice) { voice in
                Button("Use Voice") {
                    model.settings.voice = voice.name
                    store.offeredVoice = nil
                }
                .keyboardShortcut(.defaultAction)
                Button("Not Now", role: .cancel) { store.offeredVoice = nil }
            } message: { voice in
                Text("Fasih can read with \(voice.displayName) in this app. You can change this in Voices.")
            }
            // a newer Fasih on the App Store (`AppUpdateModel`): in the window that shows the launch sheets, never over one
            .alert("Update Available",
                   isPresented: Binding(get: { launch.host == window && launch.sheet == nil && model.appUpdate.offer != nil },
                                        set: { if !$0 { model.appUpdate.dismiss() } }),
                   presenting: model.appUpdate.offer) { release in
                Button("Update") {
                    if let url = model.appUpdate.update() { openURL(url) }
                }
                .keyboardShortcut(.defaultAction)
                Button("Not Now", role: .cancel) { model.appUpdate.notNow() }
            } message: { release in
                Text("Fasih \(release.version) is available on the App Store.")
            }
            // the engines follow the voices installed or deleted, wherever that happened
            .onChange(of: model.voiceStore.revision) { model.voicesChanged() }
            .onChange(of: model.voiceStore.neural.revision) { model.voicesChanged() }
            .onChange(of: model.voiceStore.tiny.revision) { model.voicesChanged() }
            .onChange(of: model.voiceStore.phonon.revision) { model.voicesChanged() }
            // a menu bar command shows its section, which then carries it out
            .onChange(of: model.menuCommand) { _, command in
                if let command, section != command.section { section = command.section }
            }
    }

    #if os(macOS)
    private func takeFiles() {
        guard model.launch.host == window, !OpenedFiles.shared.waiting.isEmpty else { return }
        opened += OpenedFiles.shared.waiting
        OpenedFiles.shared.waiting = []
    }
    #endif

    /// Installs the voices in the files opened. Files shared together come one by one: a moment is given for the rest. The
    /// launch sheets, and whatever is in front of the window, are done with first.
    private func installOpened() async {
        guard !opened.isEmpty else { return }
        repeat {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
        } while !model.launch.isDone || SharedFiles.isSomethingInFront
        openedVoices = .files(opened)
        opened = []
    }

    #if os(macOS)
    /// A Mac window: a source list in the sidebar and the section on the right.
    private var content: some View {
        NavigationSplitView {
            List(selection: Binding<AppSection?>(get: { section == .settings ? .listen : section },
                                                 set: { if let s = $0 { section = s } })) {
                ForEach(AppSection.sidebar) { s in
                    let updates = s == .voices ? model.voiceStore.updatesAvailable.count : 0
                    Label(s.title, systemImage: s.symbol)
                        .badge(updates)
                        // the badge would take the place of the section's name in VoiceOver
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(updates > 0 ? Text("\(Text(s.title)), \(Text("Voice Updates Available"))") : Text(s.title))
                        .tag(s)
                }
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 260)
        } detail: {
            NavigationStack {
                (section == .settings ? AppSection.listen : section).content
            }
            // a screen opened in one section (an engine of the Voice Store) is left with it
            .id(section)
            .environment(model.trainer)
        }
        .frame(minWidth: max(760, 180 + model.sectionMinWidth), minHeight: 520)
    }
    #else
    private var content: some View {
        TabView(selection: $section) {
            ForEach(AppSection.tabs) { s in
                Tab(s.title, systemImage: s.symbol, value: s) {
                    NavigationStack { s.content }
                }
                .badge(s == .voices ? model.voiceStore.updatesAvailable.count : 0)
            }
        }
        .tabViewStyle(.sidebarAdaptable)
    }
    #endif
}
