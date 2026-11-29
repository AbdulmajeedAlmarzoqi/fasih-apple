import FasihEngine
import FasihKit
import FasihText
import SwiftUI

/// All of Fasih's settings, shared with VoiceOver. On iPhone and iPad they are one form in
/// the Settings tab; on Mac they are panes of the app's Settings window (MacSettingsView).
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmReset = false

    var body: some View {
        @Bindable var model = model
        PairedSections {
            VoiceSettingsSection(settings: $model.settings)
            SpeechSettingsSection(settings: $model.settings)
            QualitySettingsSection(settings: $model.settings)
        } secondary: {
            ReadingSettingsSection(settings: $model.settings)
            VoiceOverSettingsSection(settings: $model.settings)
            UpdateSettingsSection(settings: $model.settings)
            Section {
                NavigationLink("Use Fasih with VoiceOver") { SetupGuideView() }
                NavigationLink("Privacy Policy") { PrivacyPolicyView() }
                NavigationLink("About Fasih") { AboutView() }
            }
            Section {
                Button("Reset Settings", role: .destructive) { confirmReset = true }
            }
        }
        .navigationTitle("Settings")
        .resetSettingsConfirmation(isPresented: $confirmReset)
    }
}

extension View {
    /// Asks before resetting every setting (voices and the dictionary are kept).
    func resetSettingsConfirmation(isPresented: Binding<Bool>) -> some View {
        modifier(ResetConfirmation(isPresented: isPresented))
    }
}

private struct ResetConfirmation: ViewModifier {
    @Binding var isPresented: Bool
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content.confirmationDialog("Reset all settings to their defaults?", isPresented: $isPresented, titleVisibility: .visible) {
            Button("Reset Settings", role: .destructive) { model.resetSpeechSettings() }
        } message: {
            Text("Your voices and your pronunciation dictionary will not be affected.")
        }
    }
}

// MARK: - sections

struct VoiceSettingsSection: View {
    @Binding var settings: FasihSettings
    @Environment(AppModel.self) private var model

    var body: some View {
        Section {
            VoicePicker(selection: $settings.voice)
                #if os(iOS)
                .pickerStyle(.navigationLink)
                #endif
            Picker("Secondary Voice", selection: $settings.secondaryVoice) {
                Text("Automatic").tag(String?.none)
                ForEach(model.secondaryChoices, id: \.name) { v in
                    Text("\(v.name) (\(Format.language(String(v.language.prefix(2)))))").tag(Optional(v.name))
                }
            }
            #if os(iOS)
            .pickerStyle(.navigationLink)
            #endif
        } header: {
            Text("Voices")
        } footer: {
            Text("Fasih reads Arabic with the selected voice and everything else with the secondary voice. Automatic uses a voice in the language of this \(DeviceKind.current.name) when one is installed, and English otherwise. To read Latin text in French, choose Elise. VoiceOver’s own voice is chosen in the VoiceOver settings.")
                .footnoteStyle()
        }
    }
}

struct SpeechSettingsSection: View {
    @Binding var settings: FasihSettings
    @Environment(Speaker.self) private var speaker

    var body: some View {
        Section {
            PercentSlider(title: "Speaking Rate", value: $settings.rate)
            Toggle("Rate Boost", isOn: $settings.rateBoost)
            PercentSlider(title: "Pitch", value: $settings.pitch)
            PercentSlider(title: "Volume", value: $settings.volume)
            Button("Play Sample", systemImage: "play.fill") {
                speaker.speak("هذا مثال على الصوت بالإعدادات الحالية.")
            }
        } header: {
            Text("Speech in This App")
        } footer: {
            Text("These settings apply when Fasih speaks in this app. VoiceOver uses its own speaking rate, pitch and volume.")
                .footnoteStyle()
        }
    }
}

struct QualitySettingsSection: View {
    @Binding var settings: FasihSettings
    @Environment(AppModel.self) private var model

    var body: some View {
        Section {
            PercentSlider(title: "Clarity", value: $settings.quality.clarity)
            Picker("Breathiness", selection: $settings.quality.breathiness) {
                Text("Natural (Recommended)").tag(VoiceQuality.Breathiness.natural)
                Text("Less").tag(VoiceQuality.Breathiness.less)
                Text("Low").tag(VoiceQuality.Breathiness.low)
                Text("Very Low").tag(VoiceQuality.Breathiness.veryLow)
            }
            if VoiceLibrary.shared.hasSharpening {
                Toggle(isOn: $settings.quality.sharpening) {
                    LabeledExplanation(title: "Sharpening", detail: "Makes the voice sound crisper.")
                }
            }
            Toggle(isOn: $settings.quality.modulationPostfilter) {
                LabeledExplanation(title: "Modulation Postfilter",
                                   detail: "Restores some of the natural movement of the voice, so it sounds livelier and less muffled.")
            }
            Toggle(isOn: $settings.quality.consonantRepair) {
                LabeledExplanation(title: "Consonant Repair",
                                   detail: "Removes the breathy noise some voices make on ق ط ش. The voice may sound slightly muffled.")
            }
            if model.applyingQuality {
                Label("Preparing Voices…", systemImage: "hourglass")
                    .foregroundStyle(.fasihSecondary)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        } header: {
            Text("Voice Quality")
        } footer: {
            Text("Clarity sets how strongly the postfilter sharpens the voice. Changes are applied to all compact voices, including VoiceOver’s, a moment after you make them. Premium voices speak their recordings as they are.")
                .footnoteStyle()
        }
    }
}

struct ReadingSettingsSection: View {
    @Binding var settings: FasihSettings

    var body: some View {
        Section {
            DiacritizerPicker(selection: $settings.diacritizer)
            Toggle("Read Emoji and Symbols", isOn: $settings.readEmojis)
            Toggle(isOn: $settings.pausalEnding) {
                LabeledExplanation(title: "Pausal Form at Sentence End",
                                   detail: "Reads the last word of each sentence in its pausal form (waqf).")
            }
            Toggle(isOn: $settings.fullCaseEndings) {
                LabeledExplanation(title: "Full Case Endings",
                                   detail: "Reads every case ending, as in classical recitation. When this is off, case endings inside a phrase are dropped, as in everyday reading.")
            }
            Picker(selection: $settings.mixedPriority) {
                Text("Automatic").tag(ArabicPipeline.MixedPriority.auto)
                Text("Prefer Arabic").tag(ArabicPipeline.MixedPriority.arabic)
                Text("Prefer Secondary Voice").tag(ArabicPipeline.MixedPriority.secondary)
            } label: {
                LabeledExplanation(title: "Mixed Arabic and Latin Text", detail: mixedDetail)
            }
            #if os(iOS)
            .pickerStyle(.navigationLink)
            #endif
            Toggle(isOn: $settings.trimLeadingSilence) {
                LabeledExplanation(title: "Trim Leading Silence",
                                   detail: "Shortens the silence before speech to 5 milliseconds, so speech starts sooner.")
            }
        } header: {
            Text("Reading")
        } footer: {
            Text("Rawi is the default diacritizer. Barq 3, by PlanetBlindTech, is many times faster, and in Fasih’s tests it makes fewer mistakes on modern sentences, news and classical text. Diacritics you type yourself are always kept.")
                .footnoteStyle()
        }
    }

    private var mixedDetail: LocalizedStringKey {
        switch settings.mixedPriority {
        case .auto: "Latin text is read as written by the secondary voice."
        case .arabic: "Numbers, symbols and Roman numerals are read in Arabic."
        case .secondary: "Numbers are also read by the secondary voice."
        }
    }
}

/// Who reads other languages: VoiceOver's Detect Languages setting decides (Fasih's voices
/// are offered as Arabic voices only, see `SystemVoices.providerVoices`).
struct VoiceOverSettingsSection: View {
    @Binding var settings: FasihSettings

    var body: some View {
        Section {
            LabeledExplanation(title: "Other Languages", detail: detail)
        } header: {
            Text("VoiceOver")
        }
    }

    private var detail: LocalizedStringKey {
        #if os(macOS)
        "VoiceOver’s Detect Languages setting decides who reads English, French and other languages. When it is on, VoiceOver switches to its own voice for each language. When it is off, Fasih reads them with its voices for those languages, including what you type."
        #else
        "VoiceOver’s Detect Languages setting (in VoiceOver’s Speech settings) decides who reads English, French and other languages. When it is on, VoiceOver switches to its own voice for each language. When it is off, Fasih reads them with its voices for those languages, including what you type."
        #endif
    }
}

struct UpdateSettingsSection: View {
    @Binding var settings: FasihSettings
    @Environment(AppModel.self) private var model

    var body: some View {
        Section {
            Toggle("Check for Voice Updates Automatically", isOn: $settings.checkForUpdatesAutomatically)
            LabeledContent {
                if model.updates.checking { ProgressView().controlSize(.small) }
            } label: {
                Button("Check for Voice Updates") {
                    Task { await model.updates.check(model: model, manual: true) }
                }
                .disabled(model.updates.checking)
            }
        } header: {
            Text("Voice Updates")
        } footer: {
            Text("Fasih checks once a day, when the app opens, for newer versions of the voices you downloaded.")
                .footnoteStyle()
        }
    }
}

/// The choice between the two diacritizers.
struct DiacritizerPicker: View {
    @Binding var selection: DiacritizerKind

    var body: some View {
        Picker("Diacritizer", selection: $selection) {
            Text(DiacritizerKind.rawi.title).tag(DiacritizerKind.rawi)
            Text(DiacritizerKind.barq.title).tag(DiacritizerKind.barq)
        }
    }
}

extension DiacritizerKind {
    var title: String {
        switch self {
        case .rawi: String(localized: "Rawi")
        case .barq: String(localized: "Barq")
        }
    }
}

extension VoiceLibrary {
    /// The name of an Arabic voice as the interface shows it.
    func displayName(of name: String) -> String {
        arabicVoices.first { $0.name == name }?.displayName ?? name
    }
}

#if os(macOS)
/// The Settings window on Mac (Fasih > Settings…, ⌘,): one pane per group, as in other Mac
/// apps.
struct MacSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmReset = false

    var body: some View {
        @Bindable var model = model
        TabView {
            Tab("Speech", systemImage: "waveform") {
                Form {
                    VoiceSettingsSection(settings: $model.settings)
                    SpeechSettingsSection(settings: $model.settings)
                    Section {
                        Button("Reset Settings…") { confirmReset = true }
                    }
                }
                .formStyle(.grouped)
            }
            Tab("Reading", systemImage: "text.book.closed") {
                Form {
                    ReadingSettingsSection(settings: $model.settings)
                    VoiceOverSettingsSection(settings: $model.settings)
                }
                .formStyle(.grouped)
            }
            Tab("Voice Quality", systemImage: "slider.horizontal.3") {
                Form { QualitySettingsSection(settings: $model.settings) }
                    .formStyle(.grouped)
            }
            Tab("Voice Updates", systemImage: "arrow.triangle.2.circlepath") {
                Form { UpdateSettingsSection(settings: $model.settings) }
                    .formStyle(.grouped)
            }
        }
        .scenePadding()
        .frame(width: 560, height: 520)
        .resetSettingsConfirmation(isPresented: $confirmReset)
    }
}
#endif

/// A 0–100 setting, shown and read as a percentage, adjusted by VoiceOver in steps of 5.
///
/// iPhone and iPad: one adjustable element (swipe up or down), as VoiceOver expects there.
/// Mac: the native slider itself, so VoiceOver finds a real slider (VO-Up and VO-Down, or the
/// arrow keys while interacting with it), labeled and with the percentage as its value.
struct PercentSlider: View {
    let title: LocalizedStringKey
    @Binding var value: Int

    private var percent: String { (Double(value) / 100).formatted(.percent.precision(.fractionLength(0))) }

    private var position: Binding<Double> {
        Binding(get: { Double(value) }, set: { value = min(100, max(0, Int($0.rounded()))) })
    }

    private func adjust(_ direction: AccessibilityAdjustmentDirection) {
        switch direction {
        case .increment: value = min(100, (value / 5) * 5 + 5)
        case .decrement: value = max(0, ((value + 4) / 5) * 5 - 5)
        @unknown default: break
        }
    }

    var body: some View {
        #if os(macOS)
        LabeledContent {
            HStack(spacing: 10) {
                Slider(value: position, in: 0...100) { Text(title) }
                    .labelsHidden()
                    .accessibilityValue(Text(percent))
                    .accessibilityAdjustableAction(adjust)
                Text(percent)
                    .monospacedDigit()
                    .foregroundStyle(.fasihSecondary)
                    .frame(minWidth: 44, alignment: .trailing)
                    .accessibilityHidden(true)   // the slider's own value says it
            }
        } label: {
            Text(title)
        }
        #else
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(percent).monospacedDigit().foregroundStyle(.fasihSecondary)
            }
            Slider(value: position, in: 0...100)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(Text(percent))
        .accessibilityAdjustableAction(adjust)
        #endif
    }
}
