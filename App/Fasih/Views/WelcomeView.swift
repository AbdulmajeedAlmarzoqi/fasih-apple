import FasihKit
import SwiftUI

/// The layout of Apple's welcome and What's New sheets: a large title and content that scrolls, the buttons fixed at
/// the bottom, at a readable width on iPad and Mac.
struct OnboardingScaffold<Content: View, Buttons: View>: View {
    /// A sheet, with its buttons under the content; else a page pushed in a navigation stack, with none.
    var isSheet = true
    @ViewBuilder var content: Content
    @ViewBuilder var buttons: Buttons

    #if os(macOS)
    private var top: CGFloat { isSheet ? 40 : 24 }
    #else
    private var top: CGFloat { isSheet ? 56 : 16 }
    #endif

    var body: some View {
        let scroll = ScrollView {
            content
                .frame(maxWidth: 520)
                .padding(.horizontal, 28)
                .padding(.top, top)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        if isSheet {
            scroll.modifier(BottomBar {
                VStack(spacing: 14) { buttons }
                    .frame(maxWidth: 520)
                    .padding(.horizontal, 28)
                    .padding(.top, 12)
                    .padding(.bottom, 20)
                    .frame(maxWidth: .infinity)
            })
        } else {
            scroll
        }
    }
}

/// The buttons under the content: on the sheet's own background, with the system's scroll edge effect when content
/// passes under them (iOS and macOS 26), else on a bar.
private struct BottomBar<Bar: View>: ViewModifier {
    let bar: Bar

    init(@ViewBuilder _ bar: () -> Bar) { self.bar = bar() }

    func body(content: Content) -> some View {
        if #available(iOS 26, macOS 26, *) {
            content.safeAreaBar(edge: .bottom, spacing: 0) { bar }
        } else {
            content.safeAreaInset(edge: .bottom, spacing: 0) { bar.background(.bar) }
        }
    }
}

/// The large, bold title of a welcome or What's New sheet, read as a heading.
struct OnboardingTitle: View {
    let text: Text

    var body: some View {
        text
            .font(.largeTitle.bold())
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The prominent button at the bottom of a sheet (Continue, Turn On Diagnostics).
struct OnboardingButton: View {
    let title: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                #if os(macOS)
                .frame(minWidth: 220)
                #else
                .frame(maxWidth: .infinity)
                #endif
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .keyboardShortcut(.defaultAction)
    }
}

/// A feature of the welcome: its symbol in the accent color, a short bold title and one line under it, read as one.
struct FeatureRow: View {
    let symbol: String
    let title: LocalizedStringKey
    let detail: Text
    @ScaledMetric(relativeTo: .title) private var iconWidth: CGFloat = 44
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // at the accessibility text sizes the symbol goes above the text, which keeps the width
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                                  : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
        layout {
            Image(systemName: symbol)
                .font(.title)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.tint)
                .frame(width: typeSize.isAccessibilitySize ? nil : iconWidth)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                detail
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The sheet shown at launch (`LaunchFlow`): the welcome, What's New or Help Improve Fasih.
struct LaunchSheetView: View {
    let sheet: LaunchSheet
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            switch sheet {
            case .welcome:
                WelcomeView { model.launch.finish() }
            case .whatsNew:
                WhatsNewView(model: model.launch.whatsNew) { model.launch.finish() }
            case .helpImprove:
                HelpImproveView { on in
                    if on { DiagnosticsSwitch.set(true, settings: &model.settings) }
                    model.launch.finish()
                }
            }
        }
        // the welcome and Help Improve Fasih ask for an answer; What's New may be swiped away
        .interactiveDismissDisabled(sheet != .whatsNew)
        #if os(macOS)
        .frame(width: 560, height: 640)
        #else
        .presentationSizing(.form)
        #endif
    }
}

/// Welcome to Fasih: what the app and its engine do, on the very first launch.
struct WelcomeView: View {
    let onContinue: () -> Void

    var body: some View {
        OnboardingScaffold {
            VStack(spacing: 44) {
                OnboardingTitle(text: Text("Welcome to Fasih"))
                VStack(alignment: .leading, spacing: 30) {
                    FeatureRow(symbol: "voiceover", title: "Arabic Voices for VoiceOver",
                               detail: Text("Use Fasih’s voices with VoiceOver and \(SystemNames.spokenContent) across your \(DeviceKind.current.name)."))
                    FeatureRow(symbol: "character.textbox", title: "Automatic Diacritization",
                               detail: Text("Rawi + Barq adds diacritics as Fasih reads, so Arabic sounds natural."))
                    FeatureRow(symbol: "arrow.down.circle", title: "More Voices", detail: moreVoices)
                    FeatureRow(symbol: "waveform.badge.plus", title: "Convert to Audio",
                               detail: Text("Save documents, books and text as audio files."))
                }
            }
        } buttons: {
            OnboardingButton(title: "Continue", action: onContinue)
        }
    }

    private var moreVoices: Text {
        #if os(macOS)
        Text("Download premium and neural voices, or train your own from your recordings.")
        #else
        Text("Download premium and neural voices, and voices in other languages.")
        #endif
    }
}

/// Help Improve Fasih: asks once to turn on diagnostics, as Apple asks to share analytics.
struct HelpImproveView: View {
    let onAnswer: (Bool) -> Void

    var body: some View {
        NavigationStack {
            OnboardingScaffold {
                VStack(spacing: 24) {
                    Image(systemName: "stethoscope")
                        .font(.system(size: 56))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                    OnboardingTitle(text: Text("Help Improve Fasih"))
                    VStack(spacing: 14) {
                        Text("Turn on diagnostics to help find and fix problems with Fasih’s voices and speech.")
                        Text("Diagnostics stay on this \(DeviceKind.current.name) and never include what Fasih reads. They’re shared only if you choose.")
                        Text("You can change this in Settings.")
                            .foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    NavigationLink("About Diagnostics & Privacy") { DiagnosticsPrivacyView() }
                        #if os(macOS)
                        .buttonStyle(.link)
                        #endif
                }
            } buttons: {
                OnboardingButton(title: "Turn On Diagnostics") { onAnswer(true) }
                Button("Not Now") { onAnswer(false) }
                    #if os(macOS)
                    // looks like a link, as in Apple's own setup screens, but is a button to VoiceOver
                    .buttonStyle(.borderless)
                    .foregroundStyle(.tint)
                    #else
                    .buttonStyle(.borderless)
                    .font(.headline)
                    #endif
                    .keyboardShortcut(.cancelAction)
            }
            #if os(iOS)
            .toolbar(.hidden, for: .navigationBar)
            #endif
        }
    }
}

/// About Diagnostics & Privacy: what diagnostics hold, what they never hold, where they are kept, how they are shared.
struct DiagnosticsPrivacyView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                part("What Diagnostics Include",
                     Text("Versions of Fasih and the system, the device model, the app’s language, settings, installed voices, memory use, timings and errors, and the length and kind of text read, such as its share of Arabic letters."))
                part("What Diagnostics Never Include",
                     Text("The text Fasih reads, diacritizes or converts, your dictionary, file names, the names of voices you train or add, your name, Apple Account, device name, location or network address."))
                part("Where Diagnostics Are Kept",
                     Text("Only on this \(DeviceKind.current.name), for up to 14 days. Fasih never sends them anywhere on its own."))
                part("Sharing Diagnostics",
                     Text("In Settings, choose Share Diagnostics to send them, or View Diagnostics to see exactly what is shared. You can delete them at any time."))
            }
            .frame(maxWidth: 560, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Diagnostics & Privacy")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func part(_ title: LocalizedStringKey, _ body: Text) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            body
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
