import FasihEngine
import FasihKit
import FasihNeural
import FasihPhonon
import SwiftUI
import TipKit

// Voice Details: a voice's page, as Settings shows a Wi-Fi network's or an app's storage. Every installed voice's row has
// an info button (ⓘ) that opens it (pushed on iPhone and iPad; the inspector on Mac); tapping the row itself still plays
// the voice's sample. A premium voice's page is the one place for its voice network: the switch, learning, a
// comparison, and deleting what it learned.

/// An installed voice, as its details are opened: the page finds it again in the store (it follows changes, and closes
/// when the voice is deleted).
enum VoiceRef: Hashable, Identifiable {
    /// A Fasih voice (`FasihVoice.id`): one that came with the app, or one from a voice pack.
    case fasih(String)
    /// A neural voice (`NeuralVoiceInfo.id`).
    case neural(String)
    /// A Phonon voice (`PhononVoiceInfo.id`).
    case phonon(String)
    case tiny(String)
    /// A voice of RHVoice's catalogue (`CatalogVoiceInfo.key`).
    case catalog(String)

    var id: String {
        switch self {
        case .fasih(let id): "fasih-" + id
        case .neural(let id): "neural-" + id
        case .phonon(let id): "phonon-" + id
        case .tiny(let id): "tiny-" + id
        case .catalog(let key): "rhvoice-" + key
        }
    }
}

/// The tip that points to a premium voice's info button once one is installed: shown once, and not again once the person
/// has opened a voice's details or switched a network on.
struct VoiceNetworkTip: Tip {
    @Parameter static var premiumVoiceInstalled: Bool = false

    var title: Text { Text("Make Premium Voices More Natural") }
    var message: Text? { Text("A premium voice can learn from its own recordings to join its sounds more smoothly.") }
    var image: Image? { Image(systemName: "waveform") }

    var rules: [Rule] {
        #Rule(Self.$premiumVoiceInstalled) { $0 == true }
    }

    var options: [any TipOption] { MaxDisplayCount(1) }

    /// TipKit, once at launch. UI tests, screenshots and the development checks (no launch sheets) never show tips,
    /// unless `-FasihShowTips YES`; `-FasihResetTips YES` shows them again.
    static func configure() {
        let defaults = UserDefaults.standard
        let args = ProcessInfo.processInfo.arguments
        let automated = defaults.bool(forKey: "FasihSkipLaunchSheets") || args.contains("-FasihSelfTest") || args.contains("-FasihAXDump")
        if defaults.bool(forKey: "FasihResetTips") { try? Tips.resetDatastore() }
        if automated && !defaults.bool(forKey: "FasihShowTips") { Tips.hideAllTipsForTesting() }
        do {
            try Tips.configure([.displayFrequency(.immediate)])
        } catch {
            Diagnostics.error(.app, "tips: \(Diagnostics.describe(error))")
        }
    }
}

// MARK: - the info button

/// A voice row's ⓘ: its own button, after the row (VoiceOver reads it as "More Info" on iPhone and iPad, "Get Info" and
/// the voice's name on Mac, where each row's buttons are named).
struct VoiceInfoButton: View {
    let name: String
    var tip: VoiceNetworkTip?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "info.circle")
                #if os(iOS)
                .font(.title3)
                .frame(minWidth: 44, minHeight: 44)
                #else
                .imageScale(.large)
                .frame(minWidth: 24, minHeight: 24)
                #endif
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier("VoiceInfo")
        #if os(iOS)
        .foregroundStyle(Color.fasihAccent)
        .accessibilityLabel(Text("More Info"))
        #else
        // follows the row's selection (white on the accent), as the list's other symbols do
        .foregroundStyle(.secondary)
        .accessibilityLabel(Text(verbatim: Format.spoken([String(localized: "Get Info"), name])))
        .help(Text("Get Info"))
        #endif
        .modifier(TipPopover(tip: tip))
    }
}

/// The tip above or below the info button, so the voice's row stays readable (iOS 26 lets the arrow be kept to those
/// edges; before, and on Mac, the system chooses).
private struct TipPopover: ViewModifier {
    let tip: VoiceNetworkTip?

    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 26, *) {
            content.popoverTip(tip, arrowEdges: .vertical)
        } else {
            content.popoverTip(tip, arrowEdge: .bottom)
        }
        #else
        content.popoverTip(tip, arrowEdge: .bottom)
        #endif
    }
}

// MARK: - the page

/// A voice's details (iPhone and iPad: pushed, titled with the voice's name; Mac: the inspector of Voices).
struct VoiceDetailsView: View {
    let voice: VoiceRef
    @Environment(VoiceStore.self) private var store
    #if os(iOS)
    @Environment(\.dismiss) private var dismiss
    #endif

    /// The voice as the store has it now.
    enum Resolved: Sendable {
        case fasih(FasihVoice, VoicePack?)
        case neural(NeuralVoiceInfo)
        case phonon(PhononVoiceInfo)
        case tiny(TinyVoice)
        case catalog(CatalogVoiceInfo)
    }

    private var resolved: Resolved? {
        switch voice {
        case .fasih(let id): store.voices.first { $0.id == id }.map { .fasih($0, store.installed[id]) }
        case .neural(let id): store.neural.voices.first { $0.id == id }.map { .neural($0) }
        case .phonon(let id): store.phonon.voices.first { $0.id == id }.map { .phonon($0) }
        case .tiny(let id): store.tiny.voices.first { $0.id == id }.map { .tiny($0) }
        case .catalog(let key): store.catalogVoices.first { $0.key == key }.map { .catalog($0) }
        }
    }

    var body: some View {
        Group {
            if let resolved {
                VoiceDetailsForm(voice: resolved)
            } else {
                ContentUnavailableView("No Voice Selected", systemImage: "waveform")
            }
        }
        .onAppear { VoiceNetworkTip().invalidate(reason: .actionPerformed) }
        #if os(iOS)
        // deleted (here, or from another device): back to the list
        .onChange(of: resolved == nil) { _, gone in if gone { dismiss() } }
        #endif
    }
}

private struct VoiceDetailsForm: View {
    let voice: VoiceDetailsView.Resolved
    @Environment(AppModel.self) private var model
    @Environment(VoiceStore.self) private var store
    @Environment(VoiceNetworks.self) private var networks
    @Environment(\.saveVoices) private var saveVoices
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var facts: VoiceDetails.Facts?
    @State private var confirmRemove: RemovableVoice?

    private var name: String {
        switch voice {
        case .fasih(let v, _): v.displayName
        case .neural(let v): v.displayName
        case .phonon(let v): v.displayName
        case .tiny(let v): v.label
        case .catalog(let c): c.voiceName
        }
    }

    private var pack: VoicePack? { if case .fasih(_, let p) = voice { p } else { nil } }
    private var premiumPack: VoicePack? { pack.flatMap { $0.isPremium ? $0 : nil } }

    /// What the page reads from disk (sizes, the pack's own file), made again when the voice changes.
    private var factsKey: String {
        switch voice {
        // a premium voice's size counts its network: learned or deleted, it is read again
        case .fasih(let v, let p): "fasih-\(v.id)-\(p?.version ?? "")-\(store.revision)-\(p.flatMap { networks.file($0)?.size } ?? 0)"
        case .neural(let v): "neural-\(v.id)-\(store.neural.revision)"
        case .phonon(let v): "phonon-\(v.id)-\(store.phonon.revision)"
        case .tiny(let v): "tiny-\(v.id)-\(store.tiny.revision)"
        case .catalog(let c): "rhvoice-\(c.key)-\(c.version)"
        }
    }

    var body: some View {
        Form {
            header
            if let facts { information(facts) }
            if let premiumPack { VoiceNetworkSection(pack: premiumPack) }
            actions
        }
        .formStyle(.grouped)
        #if os(iOS)
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task(id: factsKey) { facts = await Self.facts(for: voice) }
        .removeVoiceDialog($confirmRemove)
    }

    // MARK: header

    private var kindTags: [String] {
        var tags: [String] = []
        switch voice {
        case .fasih(let v, _):
            tags.append(Format.voiceKind(premium: v.isPremium))
            if facts?.bilingual == true { tags.append(String(localized: "Bilingual", comment: "An Arabic voice that also reads English")) }
            tags += [Format.language(v.language), Format.gender(v.gender)]
        case .neural(let v):
            tags += [Format.neural, Format.language(v.language)] + [v.model.gender.map(Format.gender)].compactMap { $0 }
            if v.language != "ar" { tags.append(String(localized: "Secondary Voice")) }
        case .phonon(let v):
            // a character voice has no gender in Gradium's catalogue: none is said
            tags += [Format.phonon, v.languageName(among: store.phonon.voices), v.genderName].compactMap { $0 }
            if !v.isArabic { tags.append(String(localized: "Secondary Voice")) }
        case .tiny(let v): tags += v.installedDetails
        case .catalog(let c):
            tags += ["RHVoice", c.languageDisplayName]
            if let note = store.unavailableNote(c) { tags.append(note) }
        }
        return tags
    }

    private var isAppVoice: Bool {
        switch voice {
        case .fasih(let v, _): model.settings.voice == v.name
        case .neural(let v): model.settings.voice == v.id
        case .phonon(let v): model.settings.voice == v.id
        case .tiny(let v): model.settings.voice == v.id
        case .catalog: false
        }
    }

    private var descriptionText: String {
        if case .fasih(let v, _) = voice { return v.localizedDescription }
        return ""
    }

    private var header: some View {
        Section {
            HStack(spacing: 14) {
                if !typeSize.isAccessibilitySize { avatar }
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(.title3.weight(.semibold))
                    Text(kindTags.joined(separator: " · ")).font(.subheadline).foregroundStyle(.fasihSecondary)
                    if isAppVoice {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Image(systemName: "checkmark.circle.fill")
                            Text("Used in This App").fixedSize(horizontal: false, vertical: true)
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.fasihAccent)
                    }
                }
            }
            .padding(.vertical, 4)
            // one heading: the name, then what kind of voice it is
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(name))
            .accessibilityValue(Text(Format.spoken(kindTags + [isAppVoice ? String(localized: "used in this app") : nil])))
            .accessibilityAddTraits(.isHeader)
        } footer: {
            if !descriptionText.isEmpty { Text(descriptionText).footnoteStyle() }
        }
    }

    @ViewBuilder
    private var avatar: some View {
        switch voice {
        case .fasih(let v, _): VoiceAvatar(name: v.displayName, female: v.isFemale, size: 56)
        case .neural(let v): VoiceAvatar(name: v.displayName, female: false, size: 56)
        case .phonon(let v): VoiceAvatar(name: v.displayName, female: v.gender == "female", size: 56)
        case .tiny(let v): VoiceAvatar(name: v.label, female: v.gender == "female", size: 56)
        case .catalog:
            Image(systemName: "globe")
                .font(.title2.bold())
                .foregroundStyle(.white)
                .frame(width: 56, height: 56)
                .background(Color.fasihDeep, in: .circle)
                .accessibilityHidden(true)
        }
    }

    // MARK: information

    private func information(_ facts: VoiceDetails.Facts) -> some View {
        Section {
            ForEach(facts.rows.indices, id: \.self) { i in
                let row = Self.row(facts.rows[i])
                LabeledContent {
                    Text(row.value).foregroundStyle(.fasihSecondary)
                } label: {
                    Text(row.label)
                }
                // one element, as Settings' rows: "Size, 305 MB"
                .accessibilityElement(children: .combine)
            }
        } footer: {
            if let licenses = facts.rows.compactMap({ r -> [NeuralLicense]? in
                if case .license(.noncommercial(let l)) = r { l } else { nil }
            }).first {
                Text(licenses.map { VoiceDescriptions.arabicInterface ? $0.summaryArabic : $0.summary }.joined(separator: "\n"))
                    .footnoteStyle()
            } else if facts.kind == .phonon {
                // the model's licence (not for commercial use), then the voice's, unless the voice is the user's: read one
                // after the other
                VStack(alignment: .leading, spacing: 2) {
                    ForEach([PhononCatalog.modelLicense] + (facts.isDeletable ? [] : [PhononCatalog.voicesLicense]), id: \.self) { l in
                        Text(VoiceDescriptions.arabicInterface ? l.summaryArabic : l.summary)
                    }
                }
                .footnoteStyle()
            }
        }
    }

    private static func row(_ row: VoiceDetails.Row) -> (label: LocalizedStringResource, value: String) {
        switch row {
        // written out as resources: a bare literal in a tuple isn't extracted into the string catalog
        case .size(let n): (LocalizedStringResource("Size"), Format.bytes(n))
        case .version(let v): (LocalizedStringResource("Version", comment: "Voice Details: the voice's version"), v)
        case .model(let item): (LocalizedStringResource("Model", comment: "Voice Details: the neural model a voice belongs to"), item.modelTitle)
        case .phononModel(let name), .tinyModel(let name): (LocalizedStringResource("Model", comment: "Voice Details: the neural model a voice belongs to"), name)
        case .author(let a): (LocalizedStringResource("Author", comment: "Voice Details: who made the voice"), a)
        case .source(let s): (LocalizedStringResource("Source"), Format.source(s))
        case .license(.stated(let l)): (LocalizedStringResource("License"), l)
        case .added(let date): (LocalizedStringResource("Date Added", comment: "Voice Details: when the user added the voice"),
                                date.formatted(date: .abbreviated, time: .omitted))
        case .modelLicense(let l): (LocalizedStringResource("Model License", comment: "Voice Details: the license of the model a voice of the user’s speaks with"), l)
        case .license(.noncommercial): (LocalizedStringResource("License"), String(localized: "Noncommercial", comment: "A licence: not for commercial use"))
        }
    }

    /// Reads the voice's files off the main thread: its size, and what its pack says of itself.
    private static func facts(for voice: VoiceDetailsView.Resolved) async -> VoiceDetails.Facts {
        await Task.detached(priority: .userInitiated) {
            let paths = FasihPaths.shared, library = VoiceLibrary.shared
            switch voice {
            case .fasih(let v, let pack?):
                let folder = paths.packs.appendingPathComponent(pack.id)
                return VoiceDetails.facts(voice: v, pack: pack, bilingual: library.isBilingual(v),
                                          meta: VoiceDetails.meta(ofPack: folder), size: VoiceDetails.size(of: folder))
            case .fasih(let v, nil):
                let folder = paths.data.appendingPathComponent("voices/\(v.name)")
                return VoiceDetails.facts(voice: v, pack: nil, bilingual: false, size: VoiceDetails.size(of: folder))
            case .neural(let v):
                let folder = paths.neuralVoices.appendingPathComponent(v.model.id)
                return VoiceDetails.facts(neural: v, size: VoiceDetails.size(of: folder))
            case .phonon(let v):
                let store = PhononHost.shared.store
                if v.isAdded, let added = store.addedVoices(ofModel: v.model).first(where: { $0.id == v.id }) {
                    // the user's voice: its own, and the file it was made from
                    return VoiceDetails.facts(phonon: v, size: [store.voiceFile(model: v.model, name: v.name), store.originalFile(of: added)]
                        .reduce(0) { $0 + VoiceDetails.size(ofFile: $1) })
                }
                // the size of its model, which holds all its voices
                return VoiceDetails.facts(phonon: v, size: VoiceDetails.size(of: paths.phononVoices.appendingPathComponent(v.model)))
            case .tiny(let v): return VoiceDetails.facts(tiny: v)
            case .catalog(let c):
                let folder = paths.catalogVoices.appendingPathComponent(c.key)
                let language = c.languageCode ?? c.languageID.lowercased()
                return VoiceDetails.facts(catalog: c, language: language, size: VoiceDetails.size(of: folder))
            }
        }.value
    }

    // MARK: actions

    private var removable: RemovableVoice? {
        switch voice {
        case .fasih(_, let p?): .pack(p)
        case .catalog(let c): .catalog(c)
        case .phonon(let v) where v.isAdded: .phonon(v)
        default: nil
        }
    }

    private var canUse: Bool {
        switch voice {
        case .fasih(let v, _): v.isArabic && !isAppVoice
        case .neural(let v): v.language == "ar" && !isAppVoice
        case .phonon(let v): v.isArabic && !isAppVoice
        case .tiny(let v): v.isMain && !isAppVoice
        case .catalog: false
        }
    }

    private var voiceID: String? {
        switch voice {
        case .fasih(let v, _): v.id
        case .catalog(let c): c.key
        case .neural, .phonon, .tiny: nil
        }
    }

    private var update: VoicePack? { if case .fasih(let v, _) = voice { store.update(forVoice: v.id) } else { nil } }
    private var phase: VoiceStore.Phase { voiceID.flatMap { store.phases[$0] } ?? .idle }

    @ViewBuilder
    private var actions: some View {
        let busy = voiceID.map(store.isBusy) ?? false
        Section {
            if canUse {
                Button("Use in This App") { use() }
            }
            switch phase {
            case .queued, .downloading:
                Button("Cancel Update") { if let voiceID { store.cancel(voiceID) } }
            default:
                if let update, !busy {
                    Button("Update") { store.install(update, quality: model.settings.engineQuality) }
                }
            }
            DownloadProgressView(phase: phase, name: name)
            if case .fasih(let v, _) = voice, let pack = store.exportable(v), let saveVoices {
                Button("Save Voice…") { saveVoices([pack]) }
            }
            if let removable {
                Button("Delete Voice", role: .destructive) { confirmRemove = removable }
                    .disabled(busy)
            }
        } footer: {
            if case .neural = voice {
                Text("Neural voices are deleted with their model in the Voice Store.").footnoteStyle()
            } else if case .phonon(let v) = voice, !v.isAdded {
                Text("Phonon voices are deleted with their model in the Voice Store.").footnoteStyle()
            } else if case .tiny = voice {
                Text("Tiny-voca voices are deleted with their model in the Voice Store.").footnoteStyle()
            }
        }
    }

    private func use() {
        switch voice {
        case .fasih(let v, _) where v.isArabic:
            model.settings.voice = v.name
            AccessibilityNotification.Announcement(String(localized: "Fasih now speaks with \(v.displayName) in this app.")).post()
        case .neural(let v) where v.language == "ar":
            model.settings.voice = v.id
            AccessibilityNotification.Announcement(String(localized: "Fasih now speaks with \(v.displayName) in this app.")).post()
        case .tiny(let v) where v.isMain:
            model.settings.voice = v.id
            AccessibilityNotification.Announcement(String(localized: "Fasih now speaks with \(v.label) in this app.")).post()
        case .phonon(let v) where v.isArabic:
            model.settings.voice = v.id
            AccessibilityNotification.Announcement(String(localized: "Fasih now speaks with \(v.displayName) in this app.")).post()
        default:
            break
        }
    }
}

// MARK: - the voice network

/// A premium voice's network: the switch (on learns it the first time), where it stands, a comparison with and without
/// it, learning it again, and deleting it.
struct VoiceNetworkSection: View {
    let pack: VoicePack
    @Environment(VoiceNetworks.self) private var networks
    @Environment(VoiceSyncModel.self) private var sync
    @State private var confirmDelete = false

    private var state: VoiceNetworks.State { networks.state(pack) }
    private var comparison: VoiceNetworks.Comparison? { networks.comparison.flatMap { $0.id == pack.id ? $0 : nil } }

    var body: some View {
        Section {
            Toggle("Use Voice Network", isOn: Binding(get: { networks.isEnabled(pack) }, set: { networks.setEnabled($0, for: pack) }))
            LabeledContent("Status") { Text(status).foregroundStyle(.fasihSecondary) }
            if case .learning(let fraction) = state {
                HStack(spacing: 12) {
                    ProgressView(value: fraction)
                        .accessibilityLabel(Text("Learning \(pack.displayName)"))
                    Button("Cancel") { networks.cancel(pack) }
                        .buttonStyle(.borderless)
                }
            }
            if case .failed(let reason) = state {
                Text(reason).font(.footnote).foregroundStyle(.fasihSecondary)
            }
            if case .outdated = state {
                Text(outdatedNote).font(.footnote).foregroundStyle(.fasihSecondary)
            }
            if case .learned = state {
                if let accuracy = networks.file(pack)?.accuracy {
                    // how often it picks the recording that really follows, against the plain comparison (as learned)
                    LabeledContent("Accuracy") { Text(Format.accuracy(accuracy)).foregroundStyle(.fasihSecondary) }
                        .accessibilityElement(children: .combine)
                }
                if let file = networks.file(pack) {
                    LabeledContent("Size") { Text(Format.bytes(file.size)).foregroundStyle(.fasihSecondary) }
                }
                compareButton
            }
            switch state {
            case .learned, .notBetter, .failed, .outdated:
                Button("Learn Again") { networks.learn(pack) }
            default:
                EmptyView()
            }
            if networks.file(pack) != nil && !networks.isLearning(pack) {
                Button("Delete Learned Network", role: .destructive) { confirmDelete = true }
                    // the question points to the button that asked it
                    .confirmationDialog(Text("Delete Learned Network?"), isPresented: $confirmDelete, titleVisibility: .visible) {
                        if sync.isNetworkSynced(pack) {
                            // with iCloud: on this device only, or on all the user's devices, as voices are deleted
                            Button("Remove from This Device", role: .destructive) { delete(everywhere: false) }
                            Button("Delete from All Devices", role: .destructive) { delete(everywhere: true) }
                        } else {
                            Button("Delete Network", role: .destructive) { delete(everywhere: false) }
                        }
                    } message: {
                        if sync.isNetworkSynced(pack) {
                            Text("This network is in iCloud. Remove it from this device only, or delete it from all your devices.")
                        } else {
                            Text("“\(pack.displayName)” goes back to its usual joins. You can learn the network again at any time.")
                        }
                    }
            }
        } header: {
            Text("Voice Network").headerStyle()
        } footer: {
            Text("A premium voice learns once from its own recordings how its sounds follow one another, so its joins sound more natural. Learning takes a few minutes and uses 25–50 MB.")
                .footnoteStyle()
        }
        .onDisappear { if comparison != nil { networks.stopComparison() } }
    }

    private var status: String {
        switch state {
        case .notLearned: String(localized: "Not Learned")
        case .learning(let f): String(localized: "Learning… \(Format.percent(f))", comment: "A voice network's status: how much it has learned")
        case .learned:
            if let file = networks.file(pack) {
                String(localized: "Learned on \(file.date.formatted(date: .abbreviated, time: .omitted))")
            } else {
                String(localized: "Learned")
            }
        case .notBetter: String(localized: "Doesn’t Improve This Voice")
        case .failed: String(localized: "Couldn’t Learn")
        case .outdated: String(localized: "Out of Date", comment: "A voice network's status: learned by an earlier version of Fasih, or for an earlier version of the voice, and not used")
        }
    }

    /// Why the network is out of date, and what to do.
    private var outdatedNote: String {
        switch networks.outdatedReason(pack) {
        case .otherRecordings: String(localized: "Learned for an earlier version of this voice. Learn it again to use it.")
        case .earlierFasih, nil: String(localized: "Learned by an earlier version of Fasih. Learn it again to use it.")
        }
    }

    /// Play Comparison: with the network, then without it; again (Stop Comparison) stops it. The half being heard is
    /// shown beside it, and is its VoiceOver value.
    private var compareButton: some View {
        Button {
            networks.toggleComparison(pack)
        } label: {
            HStack {
                Text(comparison == nil ? "Play Comparison" : "Stop Comparison")
                Spacer(minLength: 8)
                switch comparison?.phase {
                case .preparing: ProgressView().controlSize(.small)
                case .withNetwork: Text("With Network").foregroundStyle(.fasihSecondary)
                case .withoutNetwork: Text("Without Network").foregroundStyle(.fasihSecondary)
                case nil: EmptyView()
                }
            }
            .contentShape(.rect)
        }
        .accessibilityLabel(Text(comparison == nil ? "Play Comparison" : "Stop Comparison"))
        .accessibilityValue(Text(comparisonValue))
        .accessibilityHint(comparison == nil ? Text("Plays a sentence with the network, then without it.") : Text(verbatim: ""))
    }

    private var comparisonValue: String {
        switch comparison?.phase {
        case .preparing: String(localized: "Preparing…")
        case .withNetwork: String(localized: "With Network")
        case .withoutNetwork: String(localized: "Without Network")
        case nil: ""
        }
    }

    private func delete(everywhere: Bool) {
        if sync.isNetworkSynced(pack) {
            if everywhere { sync.networkDeletedEverywhere(pack) } else { sync.networkDeletedHere(pack) }
        }
        networks.delete(pack)
    }
}

// MARK: - words

extension Format {
    /// A fraction as the locale writes a percentage ("40%", "٪٤٠"), as the settings' sliders show theirs.
    static func percent(_ fraction: Double) -> String { fraction.formatted(.percent.precision(.fractionLength(0))) }

    /// A voice network's accuracy, against the plain comparison: "95% (58% without network)".
    static func accuracy(_ a: JoinNetwork.Accuracy) -> String {
        String(localized: "\(percent(a.network)) (\(percent(a.plain)) without network)",
               comment: "Voice Details: how often a voice network picks the recording that really follows, and how often the plain comparison does")
    }

    /// Where a voice came from, in the Information section.
    static func source(_ s: VoiceDetails.Source) -> String {
        switch s {
        case .included: String(localized: "Included with Fasih")
        case .voiceStore: String(localized: "Voice Store")
        case .file: String(localized: "From a File")
        case .rhvoice: "RHVoice"
        case .neural: String(localized: "Neural Voices")
        case .gradium: "Gradium"
        case .huggingFace: "Hugging Face"
        case .user: String(localized: "Added by You", comment: "Voice Details: a voice’s source, a file of the user’s")
        }
    }

    /// A premium voice's network in brief, for its row.
    static func network(_ badge: VoiceDetails.NetworkBadge) -> String {
        switch badge {
        case .on: String(localized: "Network On", comment: "A premium voice's row: its voice network is on")
        case .learning(let percent): String(localized: "Learning… \(Format.percent(Double(percent) / 100))", comment: "A voice network's status: how much it has learned")
        case .outOfDate: String(localized: "Network Out of Date", comment: "A premium voice's row: its voice network is on, but out of date and not used until it learns again")
        }
    }

    /// A Fasih voice's row under its name: "Arabic · Male · Premium · Network On".
    static func tags(_ tags: [VoiceDetails.Tag]) -> [String] {
        tags.map {
            switch $0 {
            case .language(let code): language(code)
            case .gender(let g): gender(g)
            case .premium: voiceKind(premium: true)
            case .network(let badge): network(badge)
            case .included: String(localized: "Included")
            }
        }
    }
}
