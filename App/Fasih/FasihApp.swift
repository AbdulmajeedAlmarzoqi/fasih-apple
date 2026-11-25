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
                    if SelfTest.requested { await SelfTest.run(); return }
                    await model.updates.checkAutomatically(model: model)
                }
        }
        #if os(macOS)
        .defaultSize(width: 980, height: 720)
        #endif
        .commands {
            SpeechCommands(model: model)
        }
    }
}

/// Keyboard commands (iPad with a keyboard, and Mac): stop speech from anywhere.
struct SpeechCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandMenu("Speech") {
            Button("Stop Speaking") { model.speaker.stop() }
                .keyboardShortcut(".", modifiers: .command)
        }
    }
}
