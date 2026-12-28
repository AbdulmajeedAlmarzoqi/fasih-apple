import FasihEngine
import AVFAudio
import FasihKit
import FasihText
import SwiftUI

/// The first screen: try Fasih's voices on any text, and see whether VoiceOver can use them.
struct ListenView: View {
    var body: some View {
        #if os(macOS)
        MacListenView()
        #else
        PhoneListenView()
        #endif
    }
}

/// The text people try the voices with, kept between launches.
private let defaultListenText = "مرحبًا بك في فصيح. اكتب أي نص عربي هنا، أو الصقه، ثم استمع إليه مشكولًا بصوت طبيعي واضح."

#if !os(macOS)
/// Listen on iPhone and iPad: a grouped form, as in Settings.
struct PhoneListenView: View {
    @Environment(AppModel.self) private var model
    @SceneStorage("listenText") private var text = defaultListenText
    @FocusState private var editorFocused: Bool

    var body: some View {
        @Bindable var model = model
        PairedSections {
            Section {
                HeroHeader()
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            Section {
                VoicePicker(selection: $model.settings.voice)
                TextEditor(text: $text)
                    .focused($editorFocused)
                    .font(.title3)
                    // a long text scrolls in its box: grown to the text's height, the box put what follows it out of reach
                    .frame(minHeight: 150, maxHeight: 320)
                    .accessibilityLabel("Text")
                HStack(spacing: 12) {
                    SpeakButton(text: text) { editorFocused = false }
                    TextActionsMenu(text: $text)
                }
                .rowButtons()
            } header: {
                Text("Try a Voice").headerStyle()
            }
        } secondary: {
            Section {
                SystemVoiceStatus()
                NavigationLink {
                    SetupGuideView()
                } label: {
                    Label("Use Fasih with VoiceOver", systemImage: "questionmark.circle")
                }
            }
            Section {
                DiacritizerPicker(selection: $model.settings.diacritizer)
                Toggle("Full Case Endings", isOn: $model.settings.fullCaseEndings)
                Toggle("Read Emoji and Symbols", isOn: $model.settings.readEmojis)
            } header: {
                Text("Reading").headerStyle()
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Fasih")
        .toolbar {
            // Convert to Audio, with the text typed here
            ToolbarItem(placement: .primaryAction) {
                NavigationLink {
                    ConvertView(initialText: text)
                } label: {
                    Label("Convert to Audio", systemImage: "waveform.badge.plus")
                }
            }
            ToolbarItem(placement: .primaryAction) {
                NavigationLink {
                    SetupGuideView()
                } label: {
                    Label("Use Fasih with VoiceOver", systemImage: "questionmark.circle")
                }
            }
        }
    }
}
#endif

#if os(macOS)
/// The Listen pane on Mac: the text fills the window, with the voice and Speak at the bottom,
/// as in other Mac apps.
struct MacListenView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @SceneStorage("listenText") private var text = defaultListenText

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            SystemVoiceStatus(compact: true)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            Divider()
            TextEditor(text: $text)
                .font(.title2)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Color.fasihField)
                .accessibilityLabel("Text")
            Divider()
            HStack(spacing: 16) {
                VoicePicker(selection: $model.settings.voice)
                    .frame(maxWidth: 280)
                DiacritizerPicker(selection: $model.settings.diacritizer)
                    .frame(maxWidth: 260)
                Spacer()
                SpeakButton(text: text)
            }
            .padding(16)
            .background(.bar)
        }
        .navigationTitle("Listen")
        .toolbar {
            ToolbarItem { TextActionsMenu(text: $text) }
            // Convert to Audio, with the text typed here
            ToolbarItem {
                Button("Convert to Audio…", systemImage: "waveform.badge.plus") {
                    ConvertModel.shared.use(text: text)
                    openWindow(id: ConvertWindow.id)
                }
            }
        }
    }
}
#endif

/// Speak, or Stop while speaking (⌘Return).
struct SpeakButton: View {
    let text: String
    var beforeSpeaking: () -> Void = {}
    @Environment(Speaker.self) private var speaker

    var body: some View {
        Button {
            if speaker.isSpeaking { speaker.stop() } else { beforeSpeaking(); speaker.speak(text) }
        } label: {
            Label(speaker.isSpeaking ? "Stop" : "Speak", systemImage: speaker.isSpeaking ? "stop.fill" : "play.fill")
                .labelStyle(.titleAndIcon)
                .contentTransition(.symbolEffect(.replace))
                #if !os(macOS)
                .frame(maxWidth: .infinity)
                #endif
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .keyboardShortcut(.return, modifiers: .command)
        .disabled(!speaker.isSpeaking && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        .accessibilityHint(speaker.isSpeaking ? Text("Stops speaking.") : Text("Speaks the text with the selected voice."))
    }
}

/// Paste, Clear and sample texts.
struct TextActionsMenu: View {
    @Binding var text: String

    var body: some View {
        Menu {
            Button("Paste", systemImage: "doc.on.clipboard") { paste() }
            Button("Clear", systemImage: "xmark.circle", role: .destructive) { text = "" }
                .disabled(text.isEmpty)
            Menu("Sample Text", systemImage: "text.quote") {
                ForEach(SampleTexts.all, id: \.title) { s in
                    Button(s.title) { text = s.text }
                }
            }
        } label: {
            Label("More", systemImage: "ellipsis.circle")
                #if !os(macOS)
                .labelStyle(.iconOnly)
                .frame(minWidth: 44, minHeight: 44)
                #endif
        }
    }

    private func paste() {
        #if os(iOS)
        if let s = UIPasteboard.general.string { text = s }
        #else
        if let s = NSPasteboard.general.string(forType: .string) { text = s }
        #endif
    }
}

/// The header: the app's name in large type, in the app's language, over Fasih's colours.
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
                Text("Fasih")
                    .font(.system(size: titleSize, weight: .bold, design: .serif))
                Text("Arabic voices for VoiceOver, with automatic diacritization")
                    .font(.headline)
            }
            .foregroundStyle(.white)
            .padding(22)
        }
        .frame(minHeight: 170)
        .clipShape(.rect(cornerRadius: 26))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Fasih. Arabic voices for VoiceOver, with automatic diacritization"))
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

/// Whether the system offers Fasih's voices, and where to learn how to choose them.
struct SystemVoiceStatus: View {
    var compact = false
    @State private var available: Int?
    @State private var countRequest = 0
    @Environment(\.scenePhase) private var scenePhase
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif

    private var device: String { DeviceKind.current.name }

    var body: some View {
        HStack(alignment: compact ? .center : .top, spacing: 14) {
            Image(systemName: (available ?? 0) > 0 ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                .font(compact ? .title2 : .title)
                .foregroundStyle((available ?? 0) > 0 ? Color.fasihAccent : .orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                if let n = available, n > 0 {
                    Text("Fasih Is Ready for VoiceOver").font(.headline)
                    Text("\(Text("\(n) Fasih voices are ready to use.")) \(Text("To use Fasih with VoiceOver, choose a Fasih voice in the VoiceOver settings on this \(device)."))")
                        .font(.subheadline).foregroundStyle(.fasihSecondary)
                } else if available == 0 {
                    Text("Fasih’s Voices Are Not Available Yet").font(.headline)
                    Text("If they don’t appear in the VoiceOver settings after a moment, open Fasih again or restart your \(device).")
                        .font(.subheadline).foregroundStyle(.fasihSecondary)
                } else {
                    Text("Checking Voices…").font(.headline)
                }
            }
            if compact {
                Spacer()
                guideLink
            }
        }
        .accessibilityElement(children: .contain)
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            await refresh()
        }
        .task {
            // The system may finish registering the voices well after our first check.
            // Reading here never asks for another registration, which would trigger a loop.
            for await _ in NotificationCenter.default.notifications(named: AVSpeechSynthesizer.availableVoicesDidChangeNotification) {
                guard !Task.isCancelled else { return }
                await readCount()
            }
        }
    }

    @ViewBuilder
    private var guideLink: some View {
        #if os(macOS)
        Button("Use Fasih with VoiceOver…") { openWindow(id: GuideWindow.id) }
        #endif
    }

    private func refresh() async {
        AVSpeechSynthesisProviderVoice.updateSpeechVoices()
        do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
        await readCount()
        guard !Task.isCancelled else { return }
        // none listed: the system may hold the extension at an old path (after an update), so it is
        // declared to the system again (`ExtensionRegistration`), and the voices counted again
        if available == 0 {
            ExtensionRegistration.refresh(reason: "no voices listed")
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            await readCount()
        }
    }

    private func readCount() async {
        countRequest += 1
        let current = countRequest
        let count = await ExtensionRegistration.voiceCount()
        guard !Task.isCancelled, current == countRequest else { return }
        available = count
    }
}

/// Texts to try the voices with.
enum SampleTexts {
    struct Sample { let title: String; let text: String }
    static let all: [Sample] = [
        Sample(title: String(localized: "Greeting"), text: "السلام عليكم ورحمة الله وبركاته. أهلًا بك في فصيح."),
        Sample(title: String(localized: "News"), text: "أعلنت وزارة الصحة اليوم عن تسجيل 1234 إصابة جديدة، فيما تعافى 567 شخصًا خلال الأربع والعشرين ساعة الماضية."),
        Sample(title: String(localized: "Poetry"), text: "إذا الشعب يومًا أراد الحياة، فلا بد أن يستجيب القدر."),
        Sample(title: String(localized: "Screen Reader"), text: "زر موافق. مربع اختيار غير محدد. تم نسخ 3 عناصر إلى الحافظة."),
        Sample(title: String(localized: "Arabic and English"), text: "اضغط Ctrl+C لنسخ النص، ثم افتح ملف report.pdf في الساعة 5 PM."),
        Sample(title: String(localized: "Numbers and Dates"), text: "ولد في 15 كانون الثاني 1990، والسعر 40 دولارًا بدلًا من 50، والخصم 15%."),
    ]
}
