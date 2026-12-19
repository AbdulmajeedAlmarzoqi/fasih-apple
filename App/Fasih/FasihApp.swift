import FasihKit
import SwiftUI

@main
struct FasihApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase
    #if os(macOS)
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    #endif

    init() {
        // the premium voices' tip (Voice Details); before any view asks for it
        VoiceNetworkTip.configure()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(model.speaker)
                .environment(model.voiceStore)
                .environment(model.voiceSync)
                .environment(model.voiceNetworks)
                .task {
                    #if DEBUG
                    #if os(iOS)
                    AccessibilityDump.startIfRequested()
                    #endif
                    // development check of the system voices (debug builds only)
                    if SelfTest.requested { await SelfTest.run(); return }
                    #endif
                    // the welcome, What's New, Help Improve Fasih; the daily voice update check waits for them, so its
                    // announcement is not spoken over them
                    await model.launch.start()
                    while !model.launch.isDone { try? await Task.sleep(for: .seconds(1)) }
                    await model.updates.checkAutomatically(model: model)
                    // a newer Fasih on the App Store, once the sheets are done
                    await model.appUpdate.check()
                }
        }
        #if os(macOS)
        .defaultSize(width: 1000, height: 700)
        #endif
        // back in Fasih: what the other devices added or deleted meanwhile; What's New put off for want of a
        // connection; a newer Fasih on the App Store (at most once a day)
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            model.voiceSync.refresh()
            if model.launch.isDone {
                Task {
                    await model.launch.showPutOffWhatsNew()
                    await model.appUpdate.check()
                }
            }
        }
        .commands {
            FasihCommands(model: model)
        }

        #if os(macOS)
        Settings {
            MacSettingsView()
                .environment(model)
                .environment(model.speaker)
                .environment(model.voiceStore)
                .environment(model.voiceSync)
                .environment(model.voiceNetworks)
        }

        Window("Privacy Policy", id: GuideWindow.privacyID) {
            PrivacyPolicyView()
                .frame(minWidth: 460, minHeight: 420)
        }
        .defaultSize(width: 560, height: 620)

        // Convert to Audio (File > Convert to Audio…, and Listen's toolbar)
        Window("Convert to Audio", id: ConvertWindow.id) {
            NavigationStack {
                ConvertView()
            }
            .environment(model)
            .environment(model.speaker)
            .environment(model.voiceStore)
            .frame(minWidth: 480, minHeight: 520)
        }
        .defaultSize(width: 560, height: 760)

        Window("Diagnostics", id: DiagnosticsWindow.id) {
            DiagnosticsLogView()
                .frame(minWidth: 520, idealWidth: 720, minHeight: 360, idealHeight: 560)
        }
        .defaultSize(width: 720, height: 560)

        Window("What’s New in Fasih", id: WhatsNewWindow.id) {
            WhatsNewWindowView()
                .environment(model)
        }
        .windowResizability(.contentSize)
        // opened from the Help menu only, which offers it only when this version has notes
        .commandsRemoved()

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
        // each command shows its section, which carries it out (MenuCommand)
        CommandGroup(replacing: .newItem) {
            Button("New Entry…") { model.menuCommand = .newEntry }
                .keyboardShortcut("n", modifiers: .command)
            Divider()
            Button("Open…") { model.menuCommand = .openText }
                .keyboardShortcut("o", modifiers: .command)
        }
        // after Close (⌘W), which the save group holds: replacing the group removed Close
        CommandGroup(after: .saveItem) {
            Button("Save…") { model.menuCommand = .saveResult }
                .keyboardShortcut("s", modifiers: .command)
            Divider()
            Button("Convert to Audio…") { openWindow(id: ConvertWindow.id) }
                .keyboardShortcut("e", modifiers: [.command, .shift])
            Divider()
            // the selected voice's details, in Voices' inspector (as Finder's Get Info)
            Button("Get Info") { model.menuCommand = .getInfo }
                .keyboardShortcut("i", modifiers: .command)
        }
        CommandGroup(replacing: .importExport) {
            Button("Import Dictionary…") { model.menuCommand = .importDictionary }
            Button("Export Dictionary…") { model.menuCommand = .exportDictionary }
            Divider()
            Button("Install a Voice from a File…") { model.menuCommand = .installVoiceFile }
            #if os(macOS)
            Button("Train New Voice…") { model.menuCommand = .trainVoice }
            #endif
        }
        CommandGroup(replacing: .help) {
            Button("Use Fasih with VoiceOver") { openWindow(id: GuideWindow.id) }
                .keyboardShortcut("?", modifiers: .command)
            // only when this version has notes on GitHub
            if model.launch.whatsNew.isOffered {
                Button("What’s New in Fasih") { openWindow(id: WhatsNewWindow.id) }
            }
            Button("Privacy Policy") { openWindow(id: GuideWindow.privacyID) }
        }
        #endif
        CommandMenu("Speech") {
            Button("Stop Speaking") { model.speaker.stop() }
                .keyboardShortcut(".", modifiers: .command)
        }
    }
}
