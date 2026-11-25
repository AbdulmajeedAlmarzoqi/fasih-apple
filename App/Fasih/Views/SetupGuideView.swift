import SwiftUI

/// How to choose Fasih in VoiceOver and Spoken Content, step by step.
struct SetupGuideView: View {
    var body: some View {
        List {
            Section {
                #if os(macOS)
                Step(number: 1, text: "Open System Settings, then Accessibility, then VoiceOver.")
                Step(number: 2, text: "Choose Open VoiceOver Utility, then Speech.")
                Step(number: 3, text: "In the Voices list, choose the language row for Arabic (or add it), then choose a Fasih voice, for example Aseel (Fasih).")
                Step(number: 4, text: "For Spoken Content, open System Settings, Accessibility, Spoken Content, then System voice, Manage Voices, Arabic.")
                #else
                Step(number: 1, text: "Open the Settings app, then Accessibility, then VoiceOver, then Speech.")
                Step(number: 2, text: "Choose Voice and pick a Fasih voice, for example Aseel (Fasih). If your device speaks another language, first choose Add New Language, then Arabic.")
                Step(number: 3, text: "Add Arabic to the Languages rotor to switch to it with a rotor gesture.")
                Step(number: 4, text: "For Speak Selection and Speak Screen, open Accessibility, then Spoken Content, then Voices, then Arabic.")
                #endif
            } header: {
                Text("Choose Fasih in VoiceOver")
            }
            Section {
                Bullet("Rate, pitch and volume come from VoiceOver. Fasih's own settings (diacritizer, secondary voice, waqf, voice quality) apply to VoiceOver right away.")
                Bullet("Text in English and French is read inside the same sentence by Fasih's secondary voice, as in NVDA.")
                Bullet("Words you add to the pronunciation dictionary are said your way everywhere.")
                Bullet("Voices you download become available to VoiceOver straight away.")
            } header: {
                Text("Good to know")
            }
            Section {
                Bullet("If the voices do not appear, open Fasih once, wait a moment, and look again. Restarting the device also refreshes the list.")
                Bullet("Fasih's voices work from the lock screen too, before the device is first unlocked after a restart.")
            } header: {
                Text("If something does not work")
            }
        }
        .navigationTitle("Use with VoiceOver")
    }
}

private struct Step: View {
    let number: Int
    let text: LocalizedStringKey

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)")
                .font(.headline)
                .frame(width: 30, height: 30)
                .background(Color.fasihAccent.opacity(0.18), in: .circle)
                .accessibilityHidden(true)
            Text(text)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Step \(number): ") + Text(text))
    }
}

private struct Bullet: View {
    let text: LocalizedStringKey
    init(_ text: LocalizedStringKey) { self.text = text }

    var body: some View {
        Label { Text(text) } icon: { Image(systemName: "checkmark.circle").foregroundStyle(Color.fasihAccent) }
    }
}

/// What a check for updates found.
struct UpdateSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            List {
                if let message = model.updates.message {
                    Text(message)
                }
                if let r = model.updates.appRelease {
                    Section {
                        Text(r.name).font(.headline)
                        if !r.notes.isEmpty {
                            Text(LocalizedStringKey(r.notes)).font(.callout)
                        }
                        Button("Download", systemImage: "arrow.down.circle") { openURL(r.url); dismiss() }
                        Button("Skip This Version") { model.updates.skip(r, model: model); dismiss() }
                        Button("Remind Me Later") { dismiss() }
                    } header: {
                        Text("Fasih \(r.version) is available")
                    }
                }
                if !model.updates.packUpdates.isEmpty {
                    Section {
                        ForEach(model.updates.packUpdates) { p in
                            Text("\(p.displayName) \(p.version)")
                        }
                        Button("Update the Voices", systemImage: "arrow.triangle.2.circlepath") {
                            model.updates.updatePacks(model: model)
                            dismiss()
                        }
                    } header: {
                        Text("Voice updates")
                    }
                }
            }
            .navigationTitle("Updates")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 360)
        #endif
    }
}
