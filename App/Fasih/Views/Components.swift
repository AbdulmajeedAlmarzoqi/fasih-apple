import FasihEngine
import FasihKit
import FasihNeural
import FasihPhonon
import SwiftUI

extension Color {
    /// Fasih's colours: a deep green-teal, readable in light and dark mode and with
    /// Increase Contrast (the asset catalogue holds the variants).
    static let fasihAccent = Color("AccentColor")
    static let fasihDeep = Color("FasihDeep")
    #if os(iOS)
    static let fasihBackground = Color(uiColor: .systemGroupedBackground)
    static let fasihCard = Color(uiColor: .secondarySystemGroupedBackground)
    static let fasihField = Color(uiColor: .tertiarySystemGroupedBackground)
    #else
    static let fasihBackground = Color(nsColor: .windowBackgroundColor)
    static let fasihCard = Color(nsColor: .controlBackgroundColor)
    static let fasihField = Color(nsColor: .textBackgroundColor)
    #endif
}

extension View {
    /// Footnotes under a section, with more contrast than the system's grey (Arabic's thin
    /// strokes need it to reach 4.5:1).
    func footnoteStyle() -> some View { foregroundStyle(Color.fasihSecondary) }

    /// Section headers, in the footnotes' colour: the system's grey measures about 3:1 on
    /// the grouped background.
    func headerStyle() -> some View { foregroundStyle(Color.fasihSecondary) }
}

extension ShapeStyle where Self == Color {
    /// Secondary text with more contrast than `.secondary`: at least 4.5:1 on the cards, in
    /// light and dark mode, also for the thin strokes of Arabic-Indic digits and dotted
    /// abbreviations (م.ب.) at subheadline size.
    static var fasihSecondary: Color { Color.primary.opacity(0.8) }
}

/// The sections of a form or list, in two groups. Where the width is compact (iPhone, the
/// closed iPhone Duo), in portrait, and on Mac they make one form or list. Where the width is
/// regular and the space is wider than it is tall (the open iPhone Duo in landscape, iPad in
/// landscape) the two groups stand side by side, and the system divides them evenly at the
/// fold of a partially open iPhone Duo, so no line of text or button lies across it. In
/// portrait the fold runs across the screen and one form simply scrolls past it.
struct PairedSections<Primary: View, Secondary: View>: View {
    enum Kind { case form, list }

    var kind = Kind.form
    @ViewBuilder var primary: Primary
    @ViewBuilder var secondary: Secondary
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    var body: some View {
        #if os(iOS)
        if #available(iOS 27.1, *), sizeClass == .regular {
            // the reader takes all the space either way, so its size doesn't depend on the choice
            GeometryReader { proxy in
                if proxy.size.width > proxy.size.height {
                    ArrangementView {
                        container { primary }
                    } secondary: {
                        container { secondary }
                    }
                    .arrangementViewStyle(.split.axes(.horizontal))
                    // the space at the fold, between the two groups
                    .background(Color.fasihBackground)
                } else {
                    single
                }
            }
        } else {
            single
        }
        #else
        single
        #endif
    }

    private var single: some View {
        container {
            primary
            secondary
        }
    }

    @ViewBuilder
    private func container(@ViewBuilder _ content: () -> some View) -> some View {
        switch kind {
        case .form: Form { content() }.formStyle(.grouped)
        case .list: List { content() }
        }
    }
}

#if os(iOS)
extension View {
    /// Keeps a view that fills the screen, such as an empty state, on the leading side of the
    /// fold of a partially open iPhone Duo, so its centred content doesn't lie across it.
    func keepsClearOfFold() -> some View { modifier(FoldClearance()) }
}

private struct FoldClearance: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 27.1, *) {
            // the reader's own frame doesn't change with the padding inside it
            GeometryReader { proxy in
                let fold = proxy.reservedRegions(kind: .division).first(where: \.isActive)
                content.padding(.trailing, fold.map { max(0, proxy.size.width - $0.frame.minX) } ?? 0)
            }
        } else {
            content
        }
    }
}
#endif

/// The choice of Fasih voice for the app's own speech: Fasih's Arabic voices, then the Arabic neural voices (2.2), then
/// the Arabic Phonon voices (2.23).
struct VoicePicker: View {
    @Binding var selection: String
    @Environment(VoiceStore.self) private var store

    var body: some View {
        let voices = VoiceLibrary.shared.arabicVoices
        Picker(selection: $selection) {
            ForEach(voices) { v in
                Text(v.displayName).tag(v.name)
            }
            ForEach(store.neural.arabicVoices) { v in
                Text("\(v.displayName) (\(Format.neural))").tag(v.id)
            }
            ForEach(store.tiny.main) { v in
                Text(verbatim: v.fullName).tag(v.id)
            }
            ForEach(store.phonon.arabicVoices) { v in
                Text("\(v.displayName) (\(Format.phonon))").tag(v.id)
            }
        } label: {
            Text("Voice")
        }
        .id("\(store.revision)-\(store.neural.revision)-\(store.phonon.revision)-\(store.tiny.revision)")
    }
}

/// The choice of the voice for text in other languages: Automatic, the voices of other languages, then the English
/// neural voices (2.2), which are secondary voices only, as upstream offers them, then the Phonon voices of other
/// languages (2.23), by language.
struct SecondaryVoicePicker: View {
    @Binding var selection: String?
    @Environment(AppModel.self) private var model
    @Environment(VoiceStore.self) private var store

    var body: some View {
        Picker("Secondary Voice", selection: $selection) {
            Text("Automatic").tag(String?.none)
            ForEach(model.secondaryChoices, id: \.name) { v in
                Text("\(v.name) (\(Format.language(String(v.language.prefix(2)))))").tag(Optional(v.name))
            }
            ForEach(store.neural.englishVoices) { v in
                Text("\(v.displayName) (\(Format.neural))").tag(Optional(v.id))
            }
            if !store.tiny.other.isEmpty {
                Section("Tiny-voca Voices") {
                    ForEach(store.tiny.other) { v in
                        Text(verbatim: Format.spoken([v.label, Format.language(v.language), "Tiny-voca"])).tag(Optional(v.id))
                    }
                }
            }
            let phonon = phononVoices
            if !phonon.isEmpty {
                Section {
                    ForEach(phonon) { v in
                        Text("\(v.displayName) (\(Format.spoken([Format.language(v.language), Format.phonon])))").tag(Optional(v.id))
                    }
                } header: {
                    Text("Phonon Voices")
                }
            }
        }
    }

    /// The Phonon voices of other languages, by their language's name, then their own.
    private var phononVoices: [PhononVoiceInfo] {
        store.phonon.otherVoices.sorted { a, b in
            let la = Format.language(a.language), lb = Format.language(b.language)
            if la != lb { return la.localizedStandardCompare(lb) == .orderedAscending }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }
}

/// "12.3 MB", "Female", etc.
enum Format {
    static func bytes(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }

    static func duration(_ t: TimeInterval) -> String {
        let f = DateComponentsFormatter()
        f.allowedUnits = t >= 3600 ? [.hour, .minute, .second] : [.minute, .second]
        f.unitsStyle = .abbreviated
        return f.string(from: max(0, t)) ?? ""
    }

    static func gender(_ g: String) -> String {
        g == "female" ? String(localized: "Female") : String(localized: "Male")
    }

    /// A voice's kind, as Fasih names them: premium (real recordings joined unit by unit) or
    /// compact (statistical).
    static func voiceKind(premium: Bool) -> String {
        premium ? String(localized: "Premium", comment: "A voice made of real recordings") : String(localized: "Compact", comment: "A statistical voice")
    }

    static func language(_ code: String) -> String {
        Locale.current.localizedString(forLanguageCode: code) ?? code
    }

    /// Parts of a description as VoiceOver reads them, one after another, separated by the
    /// interface language's comma (the visible " · " is a symbol it may read aloud).
    static func spoken(_ parts: [String?]) -> String {
        parts.compactMap { $0 }.filter { !$0.isEmpty }
            .joined(separator: VoiceDescriptions.arabicInterface ? "، " : ", ")
    }
}

/// Text compared the way people search for a name: without case or diacritics (the harakat
/// included), and with the forms of alef, ة and ه, ى and ي taken as the same letter.
enum SearchText {
    static func normalize(_ s: String) -> String {
        // decomposed, a hamza or madda on alef is a mark of its own (أ is ا and U+0654)
        let folded = s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .decomposedStringWithCanonicalMapping
        var out = String.UnicodeScalarView()
        for c in folded.unicodeScalars {
            switch c.value {
            case 0x064B...0x065F, 0x0670, 0x06D6...0x06ED, 0x0640: continue   // marks, tatweel
            case 0x0671: out.append("\u{0627}")   // alef wasla
            case 0x0629: out.append("\u{0647}")   // ة
            case 0x0649: out.append("\u{064A}")   // ى
            default: out.append(c)
            }
        }
        return String(out).precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whether `query` (normalized) is found in any of `names`.
    static func matches(_ query: String, _ names: String...) -> Bool { matches(query, names) }

    static func matches(_ query: String, _ names: [String]) -> Bool {
        query.isEmpty || names.contains { normalize($0).contains(query) }
    }
}

extension View {
    /// Plain buttons inside a list row each take only their own touches (on iOS a touch on
    /// a row runs every button in it otherwise; VoiceOver activates one element either way).
    func rowButtons() -> some View {
        #if os(iOS)
        buttonStyle(.borderless)
        #else
        self
        #endif
    }
}

/// Whether the window of a long piece of work is the one in front, for its spoken progress (`SpokenProgress`, Fasih
/// 2.23): on Mac, Fasih is the active app and the work's window (the one its view is shown in) is its main window, with
/// a sheet of its own in front of it or not; on iPhone and iPad, Fasih is in the foreground. VoiceOver on Mac speaks an
/// app's announcements even while another app is in front, so this is asked before each progress line.
@MainActor
final class ProgressWindow {
    #if os(macOS)
    /// The window the work's view is in (`progressWindow(_:)`); nil while it is not shown.
    weak var window: NSWindow?
    #endif

    var isInFront: Bool {
        #if os(macOS)
        guard NSApp.isActive, let window, window.isVisible else { return false }
        return window.isMainWindow || window.isKeyWindow
        #else
        return UIApplication.shared.applicationState == .active
        #endif
    }
}

#if os(macOS)
extension View {
    /// Tells `progress` which window this view is shown in, as it moves between windows or leaves them.
    func progressWindow(_ progress: ProgressWindow) -> some View {
        background(WindowReader { progress.window = $0 })
    }
}

/// Finds the window a view is in, for what SwiftUI doesn't do itself (widening it for the inspector, knowing whether it
/// is in front).
struct WindowReader: NSViewRepresentable {
    let found: (NSWindow?) -> Void

    func makeNSView(context: Context) -> ReaderView { ReaderView(found: found) }
    func updateNSView(_ view: ReaderView, context: Context) {}

    final class ReaderView: NSView {
        let found: (NSWindow?) -> Void
        init(found: @escaping (NSWindow?) -> Void) { self.found = found; super.init(frame: .zero) }
        required init?(coder: NSCoder) { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let window = window
            DispatchQueue.main.async { [found] in found(window) }
        }
    }
}
#endif
