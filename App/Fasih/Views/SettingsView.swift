import FasihEngine
import FasihKit
import FasihText
import SwiftUI

/// All of Fasih's voice settings (NVDA's voice settings for Fasih), shared with VoiceOver.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(Speaker.self) private var speaker
    @State private var confirmReset = false

    var body: some View {
        @Bindable var model = model
        Form {
            voiceSection(settings: $model.settings)
            speechSection(settings: $model.settings)
            qualitySection(settings: $model.settings)
            readingSection(settings: $model.settings)
            voiceOverSection(settings: $model.settings)
            updatesSection(settings: $model.settings)
            Section {
                NavigationLink("How to use Fasih with VoiceOver") { SetupGuideView() }
                NavigationLink("About Fasih") { AboutView() }
                Button("Restore Default Settings", role: .destructive) { confirmReset = true }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
        .confirmationDialog("Restore the default settings?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Restore", role: .destructive) { model.resetSpeechSettings() }
        } message: {
            Text("Your voices and your pronunciation dictionary are kept.")
        }
    }

    // MARK: - sections

    private func voiceSection(settings: Binding<FasihSettings>) -> some View {
        Section {
            Picker("Voice", selection: settings.voice) {
                ForEach(VoiceLibrary.shared.arabicVoices) { v in Text(v.displayName).tag(v.name) }
            }
            #if os(iOS)
            .pickerStyle(.navigationLink)
            #endif
            Picker("Secondary voice (for non-Arabic text)", selection: settings.secondaryVoice) {
                Text("Automatic (a voice in the app's language, else English)").tag(String?.none)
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
            Text("Arabic goes to the Arabic voice and everything else to the secondary voice. Choose Elise to have Latin text read in French. VoiceOver chooses its Arabic voice in its own settings.")
        }
    }

    private func speechSection(settings: Binding<FasihSettings>) -> some View {
        Section {
            PercentSlider(title: "Rate", value: settings.rate)
            Toggle("Rate boost", isOn: settings.rateBoost)
            PercentSlider(title: "Pitch", value: settings.pitch)
            PercentSlider(title: "Volume", value: settings.volume)
            Button("Listen", systemImage: "play.fill") {
                speaker.speak("هذا مثال على الصوت بالإعدادات الحالية.")
            }
        } header: {
            Text("Speech in this app")
        } footer: {
            Text("These apply when Fasih speaks in this app. VoiceOver brings its own rate, pitch and volume, which you set in VoiceOver.")
        }
    }

    private func qualitySection(settings: Binding<FasihSettings>) -> some View {
        Section {
            PercentSlider(title: "Clarity", value: settings.quality.clarity)
            Picker("Breathiness", selection: settings.quality.breathiness) {
                Text("Natural (recommended)").tag(VoiceQuality.Breathiness.natural)
                Text("Less").tag(VoiceQuality.Breathiness.less)
                Text("Low").tag(VoiceQuality.Breathiness.low)
                Text("Very low").tag(VoiceQuality.Breathiness.veryLow)
            }
            if VoiceLibrary.shared.hasSharpening {
                Toggle("Sharpening (crisper sound)", isOn: settings.quality.sharpening)
            }
            Toggle(isOn: settings.quality.modulationPostfilter) {
                LabeledExplanation(title: "Modulation postfilter",
                                   detail: "Restores part of the natural movement of the voice, so it sounds livelier and less muffled.")
            }
            Toggle(isOn: settings.quality.consonantRepair) {
                LabeledExplanation(title: "Consonant repair",
                                   detail: "Removes the breathy cough some voices make on ق ط ش, at the cost of a somewhat muffled sound.")
            }
            if model.applyingQuality {
                Label("Preparing the voices…", systemImage: "hourglass")
                    .foregroundStyle(.secondary)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        } header: {
            Text("Voice quality")
        } footer: {
            Text("Clarity is how strongly the voice is sharpened by the postfilter. These settings rewrite the voices, a moment after the last change.")
        }
    }

    private func readingSection(settings: Binding<FasihSettings>) -> some View {
        Section {
            Picker("Diacritizer", selection: settings.diacritizer) {
                Text("Rawi (most accurate)").tag(DiacritizerKind.rawi)
                Text("Barq (fastest)").tag(DiacritizerKind.barq)
            }
            Toggle("Read emojis and symbols by name", isOn: settings.readEmojis)
            Toggle(isOn: settings.pausalEnding) {
                LabeledExplanation(title: "Pausal ending (waqf) at end of sentences",
                                   detail: "The last word of a sentence is read in its pausal form.")
            }
            Toggle(isOn: settings.fullCaseEndings) {
                LabeledExplanation(title: "Full case endings (classical reading)",
                                   detail: "Off: case endings are dropped in the middle of a phrase, as most people read. On: full iʿrāb.")
            }
            Picker("Mixed Arabic and Latin text", selection: settings.mixedPriority) {
                Text("Automatic: Latin text as written, by the secondary voice").tag(ArabicPipeline.MixedPriority.auto)
                Text("Arabic first: numbers, symbols and Roman numerals in Arabic").tag(ArabicPipeline.MixedPriority.arabic)
                Text("Secondary voice first: numbers too").tag(ArabicPipeline.MixedPriority.secondary)
            }
            #if os(iOS)
            .pickerStyle(.navigationLink)
            #endif
            Toggle(isOn: settings.trimLeadingSilence) {
                LabeledExplanation(title: "Start speaking without leading silence",
                                   detail: "The silence before the first sound is trimmed to 5 ms, so speech starts sooner.")
            }
        } header: {
            Text("Reading")
        } footer: {
            Text("Rawi is the most accurate on most text; Barq, PlanetBlindTech's diacritizer, is many times faster. Harakat you type yourself are always kept.")
        }
    }

    private func voiceOverSection(settings: Binding<FasihSettings>) -> some View {
        Section {
            Toggle(isOn: settings.readOtherLanguages) {
                LabeledExplanation(title: "Read other languages with Fasih",
                                   detail: "On: text marked as English or French is read by Fasih's voices, as in NVDA. Off: VoiceOver reads it with its own voice for that language.")
            }
        } header: {
            Text("VoiceOver")
        }
    }

    private func updatesSection(settings: Binding<FasihSettings>) -> some View {
        Section {
            Toggle("Check for updates automatically", isOn: settings.checkForUpdatesAutomatically)
            Toggle("Include beta versions", isOn: settings.includeBetas)
            Button {
                Task { await model.updates.check(model: model, manual: true) }
            } label: {
                HStack {
                    Text("Check for Updates")
                    if model.updates.checking { Spacer(); ProgressView() }
                }
            }
            .disabled(model.updates.checking)
        } header: {
            Text("Updates")
        } footer: {
            Text("Finds newer versions of the voices you downloaded, once a day when the app opens.")
        }
    }
}

/// A 0–100 setting, adjustable with VoiceOver by swiping up or down (one step) and read as a
/// percentage.
struct PercentSlider: View {
    let title: LocalizedStringKey
    @Binding var value: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text("\(value)").monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: Binding(get: { Double(value) }, set: { value = Int($0.rounded()) }), in: 0...100, step: 1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(Text("\(value)"))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = min(100, value + 5)
            case .decrement: value = max(0, value - 5)
            @unknown default: break
            }
        }
    }
}
