import FasihKit
import SwiftUI

@main
struct FasihApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(model.speaker)
                .environment(model.voiceStore)
                .task {
                    #if DEBUG
                    #if os(iOS)
                    AccessibilityDump.startIfRequested()
                    #endif
                    // development check of the system voices (debug builds only)
                    if SelfTest.requested { await SelfTest.run(); return }
                    #endif
                    await model.updates.checkAutomatically(model: model)
                }
        }
        #if os(macOS)
        .defaultSize(width: 1000, height: 700)
        #endif
        .commands {
            FasihCommands(model: model)
        }

        #if os(macOS)
        Settings {
            MacSettingsView()
                .environment(model)
                .environment(model.speaker)
                .environment(model.voiceStore)
        }

        Window("Privacy Policy", id: GuideWindow.privacyID) {
            PrivacyPolicyView()
                .frame(minWidth: 460, minHeight: 420)
        }
        .defaultSize(width: 560, height: 620)

        Window("Set Up Fasih", id: GuideWindow.id) {
            SetupGuideView()
                .environment(model)
                .frame(minWidth: 480, minHeight: 480)
        }
        .defaultSize(width: 560, height: 680)
        #endif
    }
}

/// The menu bar on Mac (and keyboard commands on iPad): About, Check for Voice Updates, Open and
/// Save, the dictionary's Import and Export, speech, and Help.
struct FasihCommands: Commands {
    let model: AppModel
    @FocusedValue(\.dictionaryActions) private var dictionary
    @FocusedValue(\.diacritizeActions) private var diacritize
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif

    var body: some Commands {
        #if os(macOS)
        CommandGroup(replacing: .appInfo) {
            Button("About Fasih") { AboutPanel.show() }
            Button("Check for Voice Updates…") {
                Task { await model.updates.check(model: model, manual: true) }
            }
        }
        CommandGroup(replacing: .newItem) {
            Button("New Entry…") { dictionary?.add() }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(dictionary == nil)
            Divider()
            Button("Open…") { diacritize?.open() }
                .keyboardShortcut("o", modifiers: .command)
                .disabled(diacritize == nil)
        }
        CommandGroup(replacing: .saveItem) {
            Button("Save…") { diacritize?.save?() }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(diacritize?.save == nil)
        }
        CommandGroup(replacing: .importExport) {
            Button("Import Dictionary…") { dictionary?.import() }
                .disabled(dictionary == nil)
            Button("Export Dictionary…") { dictionary?.export?() }
                .disabled(dictionary?.export == nil)
        }
        CommandGroup(replacing: .help) {
            Button("Use Fasih with VoiceOver") { openWindow(id: GuideWindow.id) }
                .keyboardShortcut("?", modifiers: .command)
            Button("Privacy Policy") { openWindow(id: GuideWindow.privacyID) }
        }
        #endif
        CommandMenu("Speech") {
            Button("Stop Speaking") { model.speaker.stop() }
                .keyboardShortcut(".", modifiers: .command)
        }
    }
}
