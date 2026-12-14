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
        case .voiceStore: MacVoicesView(mode: .store)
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

    var body: some View {
        @Bindable var updates = model.updates
        content
            .saveVoices($saveRequest)
            .sheet(isPresented: $updates.showResult) {
                UpdateSheet()
            }
            // the engines follow the voices installed or deleted, wherever that happened
            .onChange(of: model.voiceStore.revision) { model.voicesChanged() }
            // a menu bar command shows its section, which then carries it out
            .onChange(of: model.menuCommand) { _, command in
                if let command, section != command.section { section = command.section }
            }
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
            .environment(model.trainer)
        }
        .frame(minWidth: 760, minHeight: 520)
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
