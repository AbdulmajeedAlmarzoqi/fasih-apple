import SwiftUI
#if os(macOS)
import AppKit
#endif

/// How to choose Fasih as the voice of VoiceOver and of Read & Speak (Spoken Content), step by
/// step, in Apple's own words for the device, its system version and its language.
struct SetupGuideView: View {
    private let device = DeviceKind.current
    private let arabicDevice = DeviceLanguage.isArabic

    var body: some View {
        List {
            Section {
                // ids unique across sections (a Mac list reuses rows with the same id)
                ForEach(voiceOverSteps.indices, id: \.self) { i in
                    Step(number: i + 1, text: voiceOverSteps[i])
                }
                #if os(macOS)
                Button("Open VoiceOver Utility") { MacSystem.openVoiceOverUtility() }
                #endif
            } header: {
                Text("Use Fasih with VoiceOver")
            } footer: {
                if !arabicDevice {
                    Text("Your \(device.name) uses a language other than Arabic, so Fasih is added as an additional voice. With Detect Languages on, VoiceOver reads Arabic text with Fasih and other text with its usual voice.")
                        .footnoteStyle()
                }
            }

            Section {
                ForEach(spokenContentSteps.indices.map { $0 + 100 }, id: \.self) { i in
                    Step(number: i - 99, text: spokenContentSteps[i - 100])
                }
                #if os(macOS)
                Button("Open Accessibility Settings") { MacSystem.openAccessibilitySettings() }
                #endif
            } header: {
                Text("Use Fasih with \(SystemNames.spokenContent)")
            } footer: {
                Text("\(SystemNames.spokenContent) reads selected text or the whole screen aloud.")
                    .footnoteStyle()
            }

            Section {
                Bullet(turnOnVoiceOver)
            } header: {
                Text("Turn VoiceOver On or Off")
            }

            Section {
                Bullet("VoiceOver sets the speaking rate, pitch and volume. Fasih’s own settings, such as the diacritizer and voice quality, apply to VoiceOver as soon as you change them.")
                Bullet("English and French words in an Arabic sentence are read by Fasih’s secondary voice, without a pause.")
                Bullet("Words in your pronunciation dictionary are pronounced your way wherever Fasih speaks.")
                Bullet("Voices you download are available to VoiceOver right away.")
            } header: {
                Text("Good to Know")
            }

            Section {
                Bullet("If Fasih’s voices don’t appear, open Fasih, wait a moment, then check again. Restarting your \(device.name) also refreshes the list of voices.")
                Bullet("Fasih’s voices also work on the Lock Screen, even before you unlock your \(device.name) for the first time after it restarts.")
            } header: {
                Text("Troubleshooting")
            }
        }
        .navigationTitle("Set Up Fasih")
        #if os(macOS)
        .listStyle(.inset)
        #endif
    }

    // MARK: - steps

    /// Choosing the VoiceOver voice, on this device.
    private var voiceOverSteps: [LocalizedStringKey] {
        switch device {
        case .mac:
            var steps: [LocalizedStringKey] = [
                "Choose Apple menu, then System Settings. Click Accessibility in the sidebar, click VoiceOver, then click Open VoiceOver Utility.",
                "In VoiceOver Utility, click the Speech category, then click Voices.",
            ]
            if SystemNames.hasPrimaryVoice {
                steps.append(arabicDevice
                    ? "Click the name of the primary voice, click Voice, then click a Fasih voice, such as Aseel (Fasih). Click Done."
                    : "Click the Add button, click Arabic in the sidebar, then click a Fasih voice, such as Aseel (Fasih). Click Done.")
            } else {
                steps.append("Click the Default Voice pop-up menu, then choose a Fasih voice, such as Aseel (Fasih).")
            }
            return steps
        case .iPad:
            return phoneSteps(open: "Open Settings, tap Accessibility in the sidebar, tap VoiceOver, then tap Speech.")
        case .iPhone, .visionPro:
            return phoneSteps(open: "Open Settings, tap Accessibility, tap VoiceOver, then tap Speech.")
        }
    }

    private func phoneSteps(open: LocalizedStringKey) -> [LocalizedStringKey] {
        if arabicDevice {
            return [open, SystemNames.hasPrimaryVoice
                ? "Tap the name of the current primary voice, then tap Voice."
                : "Tap Voice.",
                "Choose a Fasih voice, such as Aseel (Fasih)."]
        }
        return [open, SystemNames.hasPrimaryVoice
            ? "Tap Add Rotor Voice, tap Arabic, then choose a Fasih voice, such as Aseel (Fasih)."
            : "Tap Add New Language, tap Arabic, then choose a Fasih voice, such as Aseel (Fasih).",
            "Turn on Detect Languages."]
    }

    /// Choosing the voice for Read & Speak (Spoken Content).
    private var spokenContentSteps: [LocalizedStringKey] {
        let feature = SystemNames.spokenContent
        switch device {
        case .mac:
            return ["Choose Apple menu, then System Settings. Click Accessibility in the sidebar, then click \(feature).",
                    "Click the System voice pop-up menu, then choose a Fasih voice. If it isn’t listed, click the Info button next to System voice, then choose Arabic."]
        case .iPad:
            return ["Open Settings, tap Accessibility in the sidebar, then tap \(feature).",
                    "Tap Voices, tap Arabic, then choose a Fasih voice."]
        case .iPhone, .visionPro:
            return ["Open Settings, tap Accessibility, then tap \(feature).",
                    "Tap Voices, tap Arabic, then choose a Fasih voice."]
        }
    }

    /// The quickest way to turn VoiceOver on or off on this device.
    private var turnOnVoiceOver: LocalizedStringKey {
        switch device {
        case .mac:
            "Press Command-F5. On a Mac or Magic Keyboard with Touch ID, you can also hold down Command while you quickly press Touch ID three times."
        case .iPhone:
            DeviceKind.hasHomeButton
                ? "Ask Siri to “Turn on VoiceOver,” or triple-click the Home button if you set up the Accessibility Shortcut."
                : "Ask Siri to “Turn on VoiceOver,” or triple-click the side button if you set up the Accessibility Shortcut."
        case .iPad:
            DeviceKind.hasHomeButton
                ? "Ask Siri to “Turn on VoiceOver,” or triple-click the Home button if you set up the Accessibility Shortcut."
                : "Ask Siri to “Turn on VoiceOver,” or triple-click the top button if you set up the Accessibility Shortcut."
        case .visionPro:
            "Ask Siri to “Turn on VoiceOver,” or triple-click the Digital Crown if you set up the Accessibility Shortcut."
        }
    }
}

private struct Step: View {
    let number: Int
    let text: LocalizedStringKey

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(number, format: .number)
                .font(.headline)
                .frame(width: 30, height: 30)
                .background(Color.fasihAccent.opacity(0.18), in: .circle)
                .accessibilityHidden(true)
            Text(text)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Step \(number): \(Text(text))"))
    }
}

private struct Bullet: View {
    let text: LocalizedStringKey
    init(_ text: LocalizedStringKey) { self.text = text }

    var body: some View {
        Label { Text(text) } icon: { Image(systemName: "checkmark.circle").foregroundStyle(Color.fasihAccent) }
    }
}

#if os(macOS)
/// Opens Apple's own settings on Mac.
enum MacSystem {
    static func openVoiceOverUtility() {
        let url = URL(fileURLWithPath: "/System/Applications/Utilities/VoiceOver Utility.app")
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Accessibility-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// The guide in its own window on Mac (Help > Use Fasih with VoiceOver).
enum GuideWindow {
    static let id = "guide"
}
#endif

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
                        Text("Fasih \(r.version) Is Available")
                    }
                }
                if !model.updates.packUpdates.isEmpty {
                    Section {
                        ForEach(model.updates.packUpdates) { p in
                            Text("\(p.displayName) \(p.version)")
                        }
                        Button("Update Voices", systemImage: "arrow.triangle.2.circlepath") {
                            model.updates.updatePacks(model: model)
                            dismiss()
                        }
                    } header: {
                        Text("Voice Updates")
                    }
                }
            }
            .navigationTitle("Software Update")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 360)
        #endif
    }
}
