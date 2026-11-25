import FasihEngine
import AVFAudio
import FasihKit
import FasihText
import SwiftUI

/// The first screen: try Fasih's voices on any text, and see whether VoiceOver can use them.
struct ListenView: View {
    @Environment(AppModel.self) private var model
    @Environment(Speaker.self) private var speaker
    @Environment(VoiceStore.self) private var store
    @SceneStorage("listenText") private var text = "مرحبًا بك في فصيح. اكتب أي نص عربي هنا، أو الصقه، ثم استمع إليه مشكولًا بصوت طبيعي واضح."
    @FocusState private var editorFocused: Bool

    var body: some View {
        @Bindable var model = model
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HeroHeader()
                speakCard(settings: $model.settings)
                SystemVoiceCard()
                QuickSettingsCard(settings: $model.settings)
            }
            .padding()
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color.fasihBackground.ignoresSafeArea())
        .navigationTitle("Fasih")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                NavigationLink {
                    SetupGuideView()
                } label: {
                    Label("How to use with VoiceOver", systemImage: "questionmark.circle")
                }
            }
        }
    }

    @ViewBuilder
    private func speakCard(settings: Binding<FasihSettings>) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                Text("Try a voice")
                    .font(.title3.bold())
                    .accessibilityAddTraits(.isHeader)
                VoicePicker(selection: settings.voice)
                TextEditor(text: $text)
                    .focused($editorFocused)
                    .font(.title3)
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .frame(minHeight: 150)
                    .background(Color.fasihField, in: .rect(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.separator))
                    .accessibilityLabel("Text to speak")
                    .accessibilityHint("Type or paste Arabic text, then choose Speak.")
                HStack(spacing: 12) {
                    Button {
                        if speaker.isSpeaking { speaker.stop() } else { editorFocused = false; speaker.speak(text) }
                    } label: {
                        Label(speaker.isSpeaking ? "Stop" : "Speak",
                              systemImage: speaker.isSpeaking ? "stop.fill" : "play.fill")
                            .frame(maxWidth: .infinity)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.return, modifiers: .command)
                    .accessibilityHint(speaker.isSpeaking ? "Stops speaking." : "Speaks the text with the chosen voice.")

                    Menu {
                        Button("Paste", systemImage: "doc.on.clipboard") { pasteText() }
                        Button("Clear", systemImage: "xmark.circle", role: .destructive) { text = "" }
                        Menu("Sample texts") {
                            ForEach(SampleTexts.all, id: \.title) { s in
                                Button(s.title) { text = s.text }
                            }
                        }
                    } label: {
                        Label("More", systemImage: "ellipsis.circle")
                            .labelStyle(.iconOnly)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel("More actions")
                }
            }
        }
    }

    private func pasteText() {
        #if os(iOS) || os(visionOS)
        if let s = UIPasteboard.general.string { text = s }
        #else
        if let s = NSPasteboard.general.string(forType: .string) { text = s }
        #endif
    }
}

/// The header: the name, in calligraphy-like large type, over Fasih's colours.
struct HeroHeader: View {
    @ScaledMetric(relativeTo: .largeTitle) private var titleSize: CGFloat = 56

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: [.fasihDeep, Color(red: 0.03, green: 0.33, blue: 0.29)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            WaveDecoration()
                .stroke(.white.opacity(0.10), lineWidth: 2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text("فصيح")
                    .font(.system(size: titleSize, weight: .bold, design: .serif))
                    .environment(\.layoutDirection, .rightToLeft)
                Text("Arabic voices for VoiceOver, with diacritization")
                    .font(.headline)
            }
            .foregroundStyle(.white)
            .padding(22)
        }
        .frame(minHeight: 170)
        .clipShape(.rect(cornerRadius: 26))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Fasih. Arabic voices for VoiceOver, with diacritization"))
        .accessibilityAddTraits(.isHeader)
    }
}

/// Sound waves drawn behind the header.
struct WaveDecoration: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        for k in 0..<4 {
            let y0 = rect.height * (0.35 + Double(k) * 0.12)
            p.move(to: CGPoint(x: 0, y: y0))
            let steps = 60
            for i in 1...steps {
                let x = rect.width * Double(i) / Double(steps)
                let y = y0 + sin(Double(i) / Double(steps) * .pi * (3 + Double(k))) * (10 + Double(k) * 4)
                p.addLine(to: CGPoint(x: x, y: y))
            }
        }
        return p
    }
}

/// Whether the system offers Fasih's voices, and where to choose them.
struct SystemVoiceCard: View {
    @State private var available: Int?

    var body: some View {
        Card {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: (available ?? 0) > 0 ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .font(.title)
                    .foregroundStyle((available ?? 0) > 0 ? Color.fasihAccent : .orange)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    if let n = available, n > 0 {
                        Text("Fasih is ready for VoiceOver").font(.headline)
                        Text("\(n) Fasih voices are available to VoiceOver, Spoken Content and other apps. Choose one in the VoiceOver settings, under Speech.")
                            .font(.subheadline).foregroundStyle(.fasihSecondary)
                    } else if available == 0 {
                        Text("Fasih's voices are being registered").font(.headline)
                        Text("If they do not appear in the VoiceOver settings, open Fasih once more or restart the device.")
                            .font(.subheadline).foregroundStyle(.fasihSecondary)
                    } else {
                        Text("Checking the system voices…").font(.headline)
                    }
                    NavigationLink { SetupGuideView() } label: {
                        Label("How to use Fasih with VoiceOver", systemImage: "questionmark.circle")
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: 44)
                            .contentShape(.rect)
                    }
                }
            }
            .accessibilityElement(children: .contain)
        }
        .task { await refresh() }
    }

    private func refresh() async {
        AVSpeechSynthesisProviderVoice.updateSpeechVoices()
        try? await Task.sleep(for: .milliseconds(600))
        available = AVSpeechSynthesisVoice.speechVoices().filter { $0.identifier.contains(SystemVoices.prefix) }.count
    }
}

/// The settings people change most, close at hand.
struct QuickSettingsCard: View {
    @Binding var settings: FasihSettings

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                Text("Reading").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                Picker("Diacritizer", selection: $settings.diacritizer) {
                    Text("Rawi (most accurate)").tag(DiacritizerKind.rawi)
                    Text("Barq (fastest)").tag(DiacritizerKind.barq)
                }
                .pickerStyle(.segmented)
                .accessibilityLabel("Diacritizer")
                Toggle("Full case endings (classical reading)", isOn: $settings.fullCaseEndings)
                Toggle("Read emojis and symbols by name", isOn: $settings.readEmojis)
            }
        }
    }
}

/// Texts to try the voices with.
enum SampleTexts {
    struct Sample { let title: String; let text: String }
    static let all: [Sample] = [
        Sample(title: String(localized: "Greeting"), text: "السلام عليكم ورحمة الله وبركاته. أهلًا بك في فصيح."),
        Sample(title: String(localized: "News"), text: "أعلنت وزارة الصحة اليوم عن تسجيل 1234 إصابة جديدة، فيما تعافى 567 شخصًا خلال الأربع والعشرين ساعة الماضية."),
        Sample(title: String(localized: "Poetry"), text: "إذا الشعب يومًا أراد الحياة، فلا بد أن يستجيب القدر."),
        Sample(title: String(localized: "Screen reader"), text: "زر موافق. مربع اختيار غير محدد. تم نسخ 3 عناصر إلى الحافظة."),
        Sample(title: String(localized: "Arabic and English"), text: "اضغط Ctrl+C لنسخ النص، ثم افتح ملف report.pdf في الساعة 5 PM."),
        Sample(title: String(localized: "Numbers and dates"), text: "ولد في 15 كانون الثاني 1990، والسعر 40 دولارًا بدلًا من 50، والخصم 15%."),
    ]
}
