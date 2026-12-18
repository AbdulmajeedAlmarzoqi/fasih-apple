import FasihKit
import SwiftUI

/// What's New in Fasih: the notes of this version's release on GitHub, in the app's language (`WhatsNewModel`). Shown
/// once after an update with a Continue button, and at any time from Settings (iPhone and iPad) or the Help menu (Mac).
/// Without a connection it shows only that; it loads by itself when the connection is back.
struct WhatsNewView: View {
    let model: WhatsNewModel
    /// The sheet's Continue button; nil on the page opened from Settings.
    var onContinue: (() -> Void)?

    var body: some View {
        Group {
            switch model.state {
            case .loaded(let notes):
                OnboardingScaffold(isSheet: onContinue != nil) {
                    VStack(alignment: .leading, spacing: 32) {
                        OnboardingTitle(text: Text("What’s New in Fasih \(model.version)"))
                        ReleaseNotesView(notes: notes)
                    }
                } buttons: {
                    if let onContinue {
                        OnboardingButton(title: "Continue", action: onContinue)
                    }
                }
            case .unavailable(.offline):
                ContentUnavailableView("No Internet Connection", systemImage: "wifi.slash",
                                       description: Text("Connect to the internet to see what’s new."))
            case .unavailable(.failed):
                ContentUnavailableView("What’s New Isn’t Available", systemImage: "exclamationmark.circle",
                                       description: Text("Try again later."))
            case .unavailable(.notPublished):
                ContentUnavailableView("What’s New Isn’t Available", systemImage: "exclamationmark.circle")
            case .idle, .loading:
                ProgressView()
                    .controlSize(.large)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel(Text("Loading"))
            }
        }
        .task { await model.load() }
    }
}

/// What's New opened from Settings on iPhone and iPad.
struct WhatsNewPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        WhatsNewView(model: model.launch.whatsNew)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
    }
}

#if os(macOS)
/// Help > What's New in Fasih on Mac: a window of its own.
enum WhatsNewWindow {
    static let id = "whatsNew"
}

struct WhatsNewWindowView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        WhatsNewView(model: model.launch.whatsNew) { dismissWindow(id: WhatsNewWindow.id) }
            .frame(width: 560, height: 640)
    }
}
#endif

/// A release's notes: the introduction, then each section's heading and items, laid out in the notes' own direction
/// (right to left for Arabic).
struct ReleaseNotesView: View {
    let notes: ReleaseNotes

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            ForEach(Array(notes.intro.enumerated()), id: \.offset) { _, paragraph in
                Text(Self.markdown(paragraph))
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(notes.sections) { section in
                VStack(alignment: .leading, spacing: 12) {
                    if let title = section.title {
                        Text(Self.markdown(title))
                            .font(.title3.bold())
                            .accessibilityAddTraits(.isHeader)
                    }
                    ForEach(Array(section.paragraphs.enumerated()), id: \.offset) { _, paragraph in
                        Text(Self.markdown(paragraph))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(Array(section.items.enumerated()), id: \.offset) { _, item in
                        BulletRow(text: Self.markdown(item))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .environment(\.layoutDirection, notes.isRightToLeft ? .rightToLeft : .leftToRight)
    }

    /// Inline Markdown (**bold**, *italic*, `code`, links), else the text as written.
    static func markdown(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(s)
    }
}

/// An item of the notes: a bullet in the accent color and its text, read as the text alone.
private struct BulletRow: View {
    let text: AttributedString
    @ScaledMetric(relativeTo: .body) private var bullet: CGFloat = 6

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Circle()
                .fill(.tint)
                .frame(width: bullet, height: bullet)
                .alignmentGuide(.firstTextBaseline) { d in d[VerticalAlignment.center] + bullet * 0.6 }
                .accessibilityHidden(true)
            Text(text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
