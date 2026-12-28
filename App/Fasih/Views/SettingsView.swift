import FasihEngine
import FasihKit
import FasihNeural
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
            SentenceSettingsSection(settings: $model.settings)
            QualitySettingsSection(settings: $model.settings)
            // 3.0.1: once a neural voice is installed
            NeuralSettingsSection(settings: $model.settings)
            // 2.23: once a Phonon model is installed
            PhononSettingsSection(settings: $model.settings)
            TinySettingsSection(settings: $model.settings)
        } secondary: {
            ReadingSettingsSection(settings: $model.settings)
            VoiceOverSettingsSection(settings: $model.settings)
            UpdateSettingsSection(settings: $model.settings)
            VoiceSyncSettingsSection()
            DiagnosticsSettingsSection(settings: $model.settings)
            Section {
                NavigationLink("Use Fasih with VoiceOver") { SetupGuideView() }
                // only when this version has notes on GitHub
                if model.launch.whatsNew.isOffered {
                    NavigationLink("What’s New") { WhatsNewPage() }
                }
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
            SecondaryVoicePicker(selection: $settings.secondaryVoice)
                #if os(iOS)
                .pickerStyle(.navigationLink)
                #endif
            PercentSlider(title: "Secondary Voice Speed", value: $settings.secondaryRate, relativeSpeed: true)
        } header: {
            Text("Voices").headerStyle()
        } footer: {
            Text("The secondary voice reads text in other languages. Automatic chooses a voice in the language of your \(DeviceKind.current.name), or English.")
                .footnoteStyle()
        }
    }
}

// Settings follow Apple's own: a control's label is its name alone, so VoiceOver says the name
// and the state at once, and what needs explaining is in the footer of its section, read next.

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
            Text("Speech in This App").headerStyle()
        } footer: {
            Text("These settings apply only to speech in Fasih. VoiceOver uses its own speaking rate, pitch and volume.")
                .footnoteStyle()
        }
    }
}

/// Fasih 2.23's "Longest piece of a sentence" (`pieceLimit`): how long a piece of a long sentence every voice is given at
/// once, in the app, in VoiceOver and in Convert to Audio. Beside the app's speech settings, as in NVDA's Speech settings,
/// with a footer that says it applies to VoiceOver too.
struct SentenceSettingsSection: View {
    @Binding var settings: FasihSettings

    var body: some View {
        Section {
            PieceLimitStepper(value: $settings.pieceLimit)
        } footer: {
            Text("Fasih voices read longer sentences in parts, split at a comma or a space, in this app and in VoiceOver. With No Limit, each sentence is read whole, but speech may take longer to start.")
                .footnoteStyle()
        }
    }
}

/// Voice quality: applied to every compact voice, VoiceOver's included, as soon as it changes
/// (`AppModel.settings` writes the voices before saving it).
struct QualitySettingsSection: View {
    @Binding var settings: FasihSettings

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
                Toggle("Sharpening", isOn: $settings.quality.sharpening)
            }
        } header: {
            Text("Voice Quality").headerStyle()
        } footer: {
            Text("Voice quality settings apply to compact voices in Fasih and VoiceOver. Premium voices use their recordings unchanged.")
                .footnoteStyle()
        }
        Section {
            Toggle("Modulation Postfilter", isOn: $settings.quality.modulationPostfilter)
        } footer: {
            Text("Makes the voice sound livelier and less muffled.")
                .footnoteStyle()
        }
        Section {
            Toggle("Consonant Repair", isOn: $settings.quality.consonantRepair)
        } footer: {
            Text("Reduces the breathy sound of ق, ط and ش. The voice may sound slightly muffled.")
                .footnoteStyle()
        }
    }
}

struct ReadingSettingsSection: View {
    @Binding var settings: FasihSettings

    var body: some View {
        Section {
            DiacritizerPicker(selection: $settings.diacritizer)
        } header: {
            Text("Reading").headerStyle()
        } footer: {
            Text("Rawi + Barq makes the fewest mistakes, and Barq is the fastest. Diacritics that you type are always kept.")
                .footnoteStyle()
        }
        Section {
            Toggle("Read Emoji and Symbols", isOn: $settings.readEmojis)
            Toggle("Pausal Form at Sentence End", isOn: $settings.pausalEnding)
            Toggle("Full Case Endings", isOn: $settings.fullCaseEndings)
            Toggle("Proofreading", isOn: $settings.proofreading)
            Toggle("Trim Leading Silence", isOn: $settings.trimLeadingSilence)
        } footer: {
            Text("When Full Case Endings is on, every case ending is pronounced, as in classical Arabic. Proofreading reads diacritics exactly as written.")
                .footnoteStyle()
        }
        Section {
            Picker("Mixed Arabic and Latin Text", selection: $settings.mixedPriority) {
                Text("Automatic").tag(ArabicPipeline.MixedPriority.auto)
                Text("Prefer Arabic").tag(ArabicPipeline.MixedPriority.arabic)
                Text("Prefer Secondary Voice").tag(ArabicPipeline.MixedPriority.secondary)
            }
            #if os(iOS)
            .pickerStyle(.navigationLink)
            #endif
            ReadingVoicePicker(title: "Read Numbers With", selection: $settings.numbersVoice)
            ReadingVoicePicker(title: "Read Symbols With", selection: $settings.symbolsVoice)
        } footer: {
            Text("Automatic chooses a voice for numbers and symbols based on the surrounding text and the mixed text setting.")
                .footnoteStyle()
        }
        // Fasih 2.2's Arabic reading switches (the add-on's `_TEXTNORM_SETTINGS`)
        Section {
            Toggle("Match Numbers to Nouns", isOn: $settings.countedNouns)
            Toggle("Read Dates as Words", isOn: $settings.datesInWords)
            Toggle("Add Hijri Date", isOn: $settings.hijriDates)
            Toggle("Read Times as Words", isOn: $settings.timesInWords)
            Toggle("Read Prices with Currency", isOn: $settings.currencyInWords)
            Toggle("Expand Abbreviations", isOn: $settings.expandAbbreviations)
            Toggle("Expand Honorifics", isOn: $settings.expandHonorifics)
            Toggle("Read Codes Digit by Digit", isOn: $settings.codesDigitByDigit)
        } header: {
            Text("Numbers and Abbreviations").headerStyle()
        } footer: {
            Text("Turn off an option to hear that kind of text as written. Add Hijri Date reads the Hijri date after each date.")
                .footnoteStyle()
        }
    }

}

/// The default follows the language of the surrounding text. Each explicit choice overrides it.
private struct ReadingVoicePicker: View {
    let title: LocalizedStringKey
    @Binding var selection: ArabicPipeline.ReadingVoice

    var body: some View {
        Picker(title, selection: $selection) {
            Text("Automatic").tag(ArabicPipeline.ReadingVoice.auto)
            Text("Main Voice").tag(ArabicPipeline.ReadingVoice.primary)
            Text("Secondary Voice").tag(ArabicPipeline.ReadingVoice.secondary)
        }
        #if os(iOS)
        .pickerStyle(.navigationLink)
        #endif
    }
}

/// Who reads other languages: VoiceOver's Detect Languages setting decides (each of Fasih's
/// voices is offered under its own language, see `SystemVoices.providerVoices`).
struct VoiceOverSettingsSection: View {
    @Binding var settings: FasihSettings

    var body: some View {
        Section {
            Toggle("Rate Boost", isOn: $settings.voiceOverRateBoost)
        } header: {
            Text("VoiceOver").headerStyle()
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                Text("When Rate Boost is on, Fasih voices speak 2.5 times faster in VoiceOver and \(SystemNames.spokenContent).")
                Text(otherLanguages)
            }
            .footnoteStyle()
        }
    }

    private var otherLanguages: LocalizedStringKey {
        #if os(macOS)
        "When Detect Languages is on in VoiceOver, VoiceOver reads each language with the voice chosen for it, Fasih’s voices included. When it’s off, Fasih reads other languages with the secondary voice."
        #else
        "When Detect Languages is on in VoiceOver Speech settings, VoiceOver reads each language with the voice chosen for it in the rotor, Fasih’s voices included. When it’s off, Fasih reads other languages with the secondary voice."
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
            Text("Voice Updates").headerStyle()
        } footer: {
            Text("Fasih checks once a day, when the app opens, for newer versions of the voices you downloaded.")
                .footnoteStyle()
        }
    }
}

/// iCloud: the user's voices kept in their own iCloud and installed on their other devices (off unless turned on).
struct VoiceSyncSettingsSection: View {
    @Environment(VoiceSyncModel.self) private var sync

    var body: some View {
        Section {
            Toggle("Sync Voices", isOn: Binding(get: { sync.enabled }, set: { sync.setEnabled($0) }))
            if sync.enabled {
                LabeledContent("Status") { Text(status) }
                LabeledContent("Storage Used") { Text(Format.bytes(sync.usage)) }
            }
        } header: {
            Text("iCloud").headerStyle()
        } footer: {
            Text("Voices you add are installed on your other devices when Fasih opens. Voices you train or add from a file are stored in iCloud; others download from their source. Neural, Phonon, and Tiny-voca voices aren’t synced.")
                .footnoteStyle()
        }
    }

    private var status: String {
        switch sync.state {
        case .off: String(localized: "Off")
        case .noAccount: String(localized: "Not Signed In to iCloud")
        case .syncing: String(localized: "Syncing…")
        case .upToDate: String(localized: "Up to Date")
        case .failed: String(localized: "Couldn’t Sync")
        }
    }
}

/// The choice of diacritizer: Rawi + Barq (the default), Rawi or Barq.
struct DiacritizerPicker: View {
    @Binding var selection: DiacritizerKind

    var body: some View {
        Picker("Diacritizer", selection: $selection) {
            ForEach([DiacritizerKind.rawiBarq, .rawi, .barq], id: \.self) { Text($0.title).tag($0) }
        }
    }
}

extension DiacritizerKind {
    var title: String {
        switch self {
        case .rawiBarq: String(localized: "Rawi + Barq")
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
                pane("Speech") {
                    VoiceSettingsSection(settings: $model.settings)
                    SpeechSettingsSection(settings: $model.settings)
                    SentenceSettingsSection(settings: $model.settings)
                    Section {
                        Button("Reset Settings…") { confirmReset = true }
                    }
                }
            }
            Tab("Reading", systemImage: "text.book.closed") {
                pane("Reading") { ReadingSettingsSection(settings: $model.settings) }
            }
            Tab("Voice Quality", systemImage: "slider.horizontal.3") {
                pane("Voice Quality") {
                    QualitySettingsSection(settings: $model.settings)
                    // 3.0.1: once a neural voice is installed
                    NeuralSettingsSection(settings: $model.settings)
                    // 2.23: once a Phonon model is installed
                    PhononSettingsSection(settings: $model.settings)
                    TinySettingsSection(settings: $model.settings)
                }
            }
            Tab("VoiceOver", systemImage: "voiceover") {
                pane("VoiceOver") { VoiceOverSettingsSection(settings: $model.settings) }
            }
            Tab("Voice Updates", systemImage: "arrow.triangle.2.circlepath") {
                pane("Voice Updates") { UpdateSettingsSection(settings: $model.settings) }
            }
            Tab("iCloud", systemImage: "icloud") {
                pane("iCloud") { VoiceSyncSettingsSection() }
            }
            Tab("Diagnostics", systemImage: "stethoscope") {
                pane("Diagnostics") { DiagnosticsSettingsSection(settings: $model.settings) }
            }
        }
        .resetSettingsConfirmation(isPresented: $confirmReset)
    }

    /// A pane of the window, as tall as its settings: the window takes each pane's height,
    /// as the Settings windows of Apple's apps do. It has the tab's name, which VoiceOver reads
    /// when it enters the pane (and not just "scroll area").
    private func pane(_ title: LocalizedStringKey, @ViewBuilder _ content: () -> some View) -> some View {
        Form { content() }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .frame(width: 560)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(Text(title))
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

    /// The secondary rate has the same 0–100 control, but 50 is the full speed of the main voice.
    var relativeSpeed = false
    var maximum = 100

    private var percent: String {
        let ratio = relativeSpeed ? pow(2, Double(value - 50) / 50) : Double(value) / 100
        return ratio.formatted(.percent.precision(.fractionLength(0)))
    }

    private var position: Binding<Double> {
        Binding(get: { Double(value) }, set: { value = min(maximum, max(0, Int($0.rounded()))) })
    }

    private func adjust(_ direction: AccessibilityAdjustmentDirection) {
        switch direction {
        case .increment: value = min(maximum, (value / 5) * 5 + 5)
        case .decrement: value = max(0, ((value + 4) / 5) * 5 - 5)
        @unknown default: break
        }
    }

    var body: some View {
        #if os(macOS)
        LabeledContent {
            HStack(spacing: 10) {
                Slider(value: position, in: 0...Double(maximum)) { Text(title) }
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
            Slider(value: position, in: 0...Double(maximum))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(Text(percent))
        .accessibilityAdjustableAction(adjust)
        #endif
    }
}

/// The longest piece of a sentence: No Limit (0) to 4,000 characters, in steps of 50, as upstream's setting.
///
/// iPhone and iPad: one adjustable element (swipe up or down), its value spoken ("400 Characters"), as `PercentSlider`.
/// Mac: the native stepper beside its value, labeled, with the value as VoiceOver's (VO-Up and VO-Down).
struct PieceLimitStepper: View {
    @Binding var value: Int

    private static var title: LocalizedStringKey { "Maximum Sentence Length" }
    private let range = FasihSettings.pieceLimits
    private let step = FasihSettings.pieceLimitStep

    private var valueText: String {
        value == 0 ? String(localized: "No Limit") : String(localized: "\(value) Characters")
    }

    private func adjust(_ direction: AccessibilityAdjustmentDirection) {
        switch direction {
        case .increment: value = min(range.upperBound, (value / step) * step + step)
        case .decrement: value = max(range.lowerBound, ((value + step - 1) / step) * step - step)
        @unknown default: break
        }
    }

    var body: some View {
        #if os(macOS)
        LabeledContent {
            HStack(spacing: 8) {
                Text(valueText)
                    .monospacedDigit()
                    .foregroundStyle(.fasihSecondary)
                    .accessibilityHidden(true)   // the stepper's own value says it
                Stepper(value: $value, in: range, step: step) { Text(Self.title) }
                    .labelsHidden()
                    .accessibilityValue(Text(valueText))
            }
        } label: {
            Text(Self.title)
        }
        #else
        Stepper(value: $value, in: range, step: step) {
            HStack {
                Text(Self.title)
                Spacer()
                Text(valueText).monospacedDigit().foregroundStyle(.fasihSecondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(Self.title))
        .accessibilityValue(Text(valueText))
        .accessibilityAdjustableAction(adjust)
        #endif
    }
}
