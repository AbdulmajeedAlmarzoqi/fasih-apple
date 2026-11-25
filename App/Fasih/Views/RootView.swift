import FasihKit
import SwiftUI

/// The app's sections. On iPhone they are tabs; on iPad and Mac a sidebar.
enum AppSection: String, CaseIterable, Identifiable {
    case listen, voices, diacritize, dictionary, settings
    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .listen: "Listen"
        case .voices: "Voices"
        case .diacritize: "Diacritize"
        case .dictionary: "Dictionary"
        case .settings: "Settings"
        }
    }

    var symbol: String {
        switch self {
        case .listen: "waveform"
        case .voices: "person.wave.2"
        case .diacritize: "character.textbox"
        case .dictionary: "character.book.closed"
        case .settings: "gearshape"
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @SceneStorage("section") private var section: AppSection = .listen

    var body: some View {
        @Bindable var updates = model.updates
        TabView(selection: $section) {
            Tab(AppSection.listen.title, systemImage: AppSection.listen.symbol, value: .listen) {
                NavigationStack { ListenView() }
            }
            Tab(AppSection.voices.title, systemImage: AppSection.voices.symbol, value: .voices) {
                NavigationStack { VoicesView() }
            }
            .badge(model.voiceStore.updatesAvailable.count)
            Tab(AppSection.diacritize.title, systemImage: AppSection.diacritize.symbol, value: .diacritize) {
                NavigationStack { DiacritizeView() }
            }
            Tab(AppSection.dictionary.title, systemImage: AppSection.dictionary.symbol, value: .dictionary) {
                NavigationStack { DictionaryView() }
            }
            Tab(AppSection.settings.title, systemImage: AppSection.settings.symbol, value: .settings) {
                NavigationStack { SettingsView() }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .sheet(isPresented: $updates.showResult) {
            UpdateSheet()
        }
    }
}
