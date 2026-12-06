import FasihKit
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// How to choose Fasih as the voice of VoiceOver and of Read & Speak (Spoken Content), step by
/// step, in Apple's own words for the device, its system version and its language.
struct SetupGuideView: View {
    private let device = DeviceKind.current
    private let arabicDevice = DeviceLanguage.isArabic
    /// On iPhone Duo, whether it is open: the steps follow what Settings shows on each display.
    @State private var fold = Fold.none

    var body: some View {
        PairedSections(kind: .list) {
            Section {
                // ids unique across sections (a Mac list reuses rows with the same id)
                ForEach(voiceOverSteps.indices, id: \.self) { i in
                    Step(number: i + 1, text: voiceOverSteps[i])
                }
                #if os(macOS)
                Button("Open VoiceOver Utility") { MacSystem.openVoiceOverUtility() }
                #endif
            } header: {
                Text("Use Fasih with VoiceOver").headerStyle()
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
                Text("Use Fasih with \(SystemNames.spokenContent)").headerStyle()
            } footer: {
                Text("\(SystemNames.spokenContent) reads selected text or the whole screen aloud.")
                    .footnoteStyle()
            }
        } secondary: {
            Section {
                Bullet(turnOnVoiceOver)
            } header: {
                Text("Turn VoiceOver On or Off").headerStyle()
            }

            Section {
                Bullet("VoiceOver sets the speaking rate, pitch and volume. Fasih’s own settings, such as the diacritizer and voice quality, apply to VoiceOver as soon as you change them.")
                Bullet("Words in your pronunciation dictionary are pronounced your way wherever Fasih speaks.")
                Bullet("Voices you download are available to VoiceOver right away.")
                if fold != .none {
                    Bullet("On iPhone Duo, the tab bar and the buttons of each screen are along the side of the screen next to the front camera. When it’s open in portrait, they are at the top and bottom, as on other iPhone models.")
                }
            } header: {
                Text("Good to Know").headerStyle()
            }

            Section {
                Bullet("If Fasih’s voices don’t appear, open Fasih, wait a moment, then check again. Restarting your \(device.name) also refreshes the list of voices.")
                Bullet("Fasih’s voices also work on the Lock Screen, even before you unlock your \(device.name) for the first time after it restarts.")
            } header: {
                Text("Troubleshooting").headerStyle()
            }
        }
        .navigationTitle("Set Up Fasih")
        #if os(macOS)
        .listStyle(.inset)
        // the list's name in VoiceOver (otherwise just "table")
        .accessibilityLabel(Text("Set Up Fasih"))
        #else
        .modifier(FoldReader(fold: $fold))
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
        case .iPhone:
            // the open iPhone Duo shows Settings with a sidebar, as iPad does
            return phoneSteps(open: fold == .open
                ? "Open Settings, tap Accessibility in the sidebar, tap VoiceOver, then tap Speech."
                : "Open Settings, tap Accessibility, tap VoiceOver, then tap Speech.")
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
        case .iPhone:
            return [fold == .open
                        ? "Open Settings, tap Accessibility in the sidebar, then tap \(feature)."
                        : "Open Settings, tap Accessibility, then tap \(feature).",
                    "Tap Voices, tap Arabic, then choose a Fasih voice."]
        }
    }

    /// The quickest way to turn VoiceOver on or off on this device.
    private var turnOnVoiceOver: LocalizedStringKey {
        switch device {
        case .mac:
            "Press Command-F5. On a Mac or Magic Keyboard with Touch ID, you can also hold down Command while you quickly press Touch ID three times."
        case .iPhone:
            if fold != .none {
                // iPhone Duo's buttons are not where they are on other iPhone models
                "Ask Siri to “Turn on VoiceOver,” or triple-click the side button if you set up the Accessibility Shortcut. On iPhone Duo, the side button is the Touch ID button on the right edge, above Camera Control. The volume buttons are on the top edge."
            } else if DeviceKind.hasHomeButton {
                "Ask Siri to “Turn on VoiceOver,” or triple-click the Home button if you set up the Accessibility Shortcut."
            } else {
                "Ask Siri to “Turn on VoiceOver,” or triple-click the side button if you set up the Accessibility Shortcut."
            }
        case .iPad:
            DeviceKind.hasHomeButton
                ? "Ask Siri to “Turn on VoiceOver,” or triple-click the Home button if you set up the Accessibility Shortcut."
                : "Ask Siri to “Turn on VoiceOver,” or triple-click the top button if you set up the Accessibility Shortcut."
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
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel(Text("Step \(number): \(Text(text))"))
    }
}

#if os(iOS)
/// Keeps `fold` up to date with the device's hinge (iPhone Duo, from iOS 27.1).
private struct FoldReader: ViewModifier {
    @Binding var fold: Fold

    func body(content: Content) -> some View {
        if #available(iOS 27.1, *) {
            content.onHingeChange { _, context in
                guard let hinge = context.hinge else { return fold = .none }
                fold = hinge.status == .closed ? .closed : .open
            }
        } else {
            content
        }
    }
}
#endif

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
    static let privacyID = "privacy"
}
#endif

/// What a check for voice updates found.
struct UpdateSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(VoiceStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    private var updates: [VoicePack] { model.updates.packUpdates }
    private var totalSize: String { Format.bytes(Int64(updates.reduce(0) { $0 + $1.size })) }
    private var allDone: Bool { model.updates.updating && updates.allSatisfy { store.state(of: $0) == .installed } }
    private var inProgress: Bool {
        model.updates.updating && updates.contains { p in
            switch store.phases[p.id] {
            case .queued?, .downloading?, .installing?: return true
            default: return false
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if let message = model.updates.message {
                    Text(message)
                }
                if !updates.isEmpty {
                    Section {
                        ForEach(updates) { p in
                            UpdateRow(pack: p, updating: model.updates.updating)
                        }
                    } header: {
                        Text("Voice Updates Available").headerStyle()
                    } footer: {
                        Text("Download size: \(totalSize) — your voices keep working while they update.")
                            .footnoteStyle()
                    }
                    Section {
                        if allDone {
                            Label("Your voices are up to date.", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(Color.fasihAccent)
                        } else {
                            Button(inProgress ? "Updating…" : "Update Voices", systemImage: "arrow.triangle.2.circlepath") {
                                model.updates.updatePacks(model: model)
                            }
                            .disabled(inProgress)
                        }
                    }
                }
            }
            .navigationTitle("Voice Updates")
            #if os(macOS)
            .accessibilityLabel(Text("Voice Updates"))
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .onDisappear { model.updates.closed() }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 360)
        #endif
    }
}

/// One voice of the update screen: its new version and size, then its progress.
private struct UpdateRow: View {
    let pack: VoicePack
    let updating: Bool
    @Environment(VoiceStore.self) private var store

    var body: some View {
        let phase = store.phases[pack.id] ?? .idle
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(pack.displayName).font(.headline)
                    Text("Version \(pack.version) · \(Format.bytes(Int64(pack.size)))")
                        .font(.subheadline).foregroundStyle(.fasihSecondary)
                }
                Spacer()
                if updating && store.state(of: pack) == .installed {
                    Label("Updated", systemImage: "checkmark.circle.fill")
                        .labelStyle(.iconOnly)
                        .foregroundStyle(Color.fasihAccent)
                        .accessibilityLabel(Text("Updated"))
                } else if case .installing = phase {
                    ProgressView().accessibilityLabel(Text("Installing \(pack.displayName)"))
                }
            }
            .accessibilityElement(children: .combine)
            // its own element, so VoiceOver follows the progress
            DownloadProgressView(phase: phase, name: pack.displayName)
        }
        .padding(.vertical, 2)
    }
}
