import FasihKit
import FasihPhonon
import FasihPhononImport
import SwiftUI

// Upstream 3.0's "Add voice file": a Phonon voice from the user's own file (one designed or cloned in Gradium Studio, or of
// Gradium's catalogue). It is chosen with the app's one importer (VoiceFilesUI.swift), then this sheet shows what the file
// holds, to name it, to choose the language it will read, and to add it or not.

/// A Phonon voice file the user chose or was sent, and where it goes.
struct PhononVoiceCandidate: Identifiable {
    let id = UUID()
    let file: PhononVoiceFile
    /// The file's name, which the voice's is made from as upstream makes it.
    let fileName: String
    let place: PhononVoiceStore.VoicePlace
}

extension PhononVoiceFile.Problem {
    var message: String {
        switch self {
        case .notAVoice: String(localized: "This file isn’t a Phonon voice.")
        case .damaged: String(localized: "This voice file is damaged.")
        case .tooLong: String(localized: "This voice is longer than 10 seconds, the most a Phonon voice can have.")
        case .otherModel: String(localized: "This voice was made for another Phonon model and can’t be used here.")
        }
    }
}

extension PhononVoiceStore.PlaceProblem {
    var message: String {
        switch self {
        case .unsupported: PhononNotes.unsupported
        case .otherModel: PhononVoiceFile.Problem.otherModel.message
        }
    }
}

extension PhononVoiceStore {
    /// Why a voice could not be added.
    static func addingProblem(_ error: Error) -> String {
        switch error {
        case let p as PhononVoiceFile.Problem: p.message
        case PhononVoiceAdder.Failure.needsUpdate: String(localized: "First, update your Phonon voices in the Voice Store.")
        case PhononVoiceAdder.Failure.nameTaken: PhononVoiceFileSheet.nameTaken
        case is PhononVoiceAdder.Failure:
            String(localized: "First, download the Phonon voices of the language this voice will read. They’re in the Voice Store.")
        case is PhononProjection.Failure: String(localized: "A part of Fasih is missing. Install the app again.")
        default: VoiceStore.reason(error)
        }
    }
}

/// What a Phonon voice file holds, before it is added: its name, the language it will read (asked only when the installed
/// models read more than one), its length and size. The model it needs is downloaded or updated with it, if it is not here
/// yet: the sheet says so, shows how far it is, then adds the voice.
struct PhononVoiceFileSheet: View {
    let candidate: PhononVoiceCandidate
    /// A new Arabic voice was added: offered for Fasih to speak with.
    let onAdded: (OfferedVoice) -> Void
    @Environment(VoiceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var choice: Choice
    @State private var adding: Task<Void, Never>?
    @State private var error: String?
    @FocusState private var nameFocused: Bool
    private let choices: [Choice]

    /// A language an installed model reads.
    struct Choice: Hashable, Identifiable {
        let model: String
        let language: String
        var id: String { model + ":" + language }
    }

    init(candidate: PhononVoiceCandidate, onAdded: @escaping (OfferedVoice) -> Void) {
        self.candidate = candidate
        self.onAdded = onAdded
        let given = PhononVoiceName.clean((candidate.fileName as NSString).deletingPathExtension)
        switch candidate.place {
        case .models(let models):
            choices = models.flatMap { m in m.languages.map { Choice(model: m.key, language: $0) } }.sorted {
                VoiceLanguage.ordered(VoiceLanguage(code: $0.language, name: $0.language), VoiceLanguage(code: $1.language, name: $1.language))
            }
            let model = models.first { [first = choices[0].model] in $0.key == first }!
            // a name taken by one of the model's own voices gets a number; one the user added is offered to be replaced
            _name = State(initialValue: PhononVoiceAdder.use(of: given, in: model) == .taken ? PhononVoiceAdder.freeName(given, in: model) : given)
        case .after(let model):
            choices = model.languages.map { Choice(model: model.key, language: $0) }
            _name = State(initialValue: given)
        }
        _choice = State(initialValue: choices[0])
    }

    /// The model to download or update before the voice can be added.
    private var needed: PhononCatalogModel? {
        guard case .after(let model) = candidate.place,
              !store.phonon.isInstalled(model) || store.phonon.hasUpdate(model) || store.phonon.isBusy(model) else { return nil }
        return model
    }

    /// What is said of that model, with its size.
    private func neededNote(_ model: PhononCatalogModel) -> String {
        store.phonon.isInstalled(model)
            ? String(localized: "Your Phonon voices for \(model.languagesTitle) will be updated first (\(Format.bytes(model.size))).")
            : String(localized: "The Phonon voices for \(model.languagesTitle) will be downloaded first (\(Format.bytes(model.size))).")
    }

    static var nameTaken: String {
        String(localized: "One of this language’s Phonon voices already has this name. Choose another name.")
    }

    private var isEmpty: Bool { name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var cleaned: String { PhononVoiceName.clean(name) }

    private var use: PhononVoiceAdder.NameUse {
        guard !isEmpty, let model = store.phonon.installed[choice.model] else { return .free }
        return PhononVoiceAdder.use(of: cleaned, in: model)
    }

    /// What there is to say of the name, under it.
    private var note: String? {
        switch use {
        case .taken: return Self.nameTaken
        case .added(let v): return String(localized: "You already added a voice named “\(v.name)”. The new one will replace it.")
        case .free:
            let typed = name.precomposedStringWithCanonicalMapping.split(separator: " ").joined(separator: " ")
            return isEmpty || typed == cleaned ? nil : String(localized: "Names can have letters, numbers, spaces, and hyphens. This voice will be named “\(cleaned)”.")
        }
    }

    private var replaces: Bool { if case .added = use { true } else { false } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    // the label in its own column, and said as the field's
                    LabeledContent {
                        TextField("Name", text: $name)
                            .labelsHidden()
                            .multilineTextAlignment(.trailing)
                            .focused($nameFocused)
                            .autocorrectionDisabled()
                            // a hidden label is not read on iPhone and iPad
                            .accessibilityLabel(Text("Name"))
                            .onSubmit { if canAdd { add() } }
                    } label: {
                        Text("Name").accessibilityHidden(true)
                    }
                    if choices.count > 1 {
                        Picker("Language", selection: $choice) {
                            ForEach(choices) { Text(Format.language($0.language)).tag($0) }
                        }
                    } else {
                        LabeledContent("Language") { Text(Format.language(choice.language)) }
                            .accessibilityElement(children: .combine)
                    }
                } footer: {
                    if let note { Text(note).footnoteStyle() }
                }
                Section {
                    LabeledContent("Duration") { Text(Format.duration(candidate.file.seconds)) }
                        .accessibilityElement(children: .combine)
                    LabeledContent("Size") { Text(Format.bytes(Int64(candidate.file.size))) }
                        .accessibilityElement(children: .combine)
                } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        if let needed, adding == nil { Text(neededNote(needed)) }
                        // Gradium's own condition for a cloned voice
                        Text("Add only voices you have permission to use.")
                        Text("The voice stays on this device. Phonon models are for noncommercial use only.")
                    }
                    .footnoteStyle()
                }
                if let needed, adding != nil {
                    Section {
                        DownloadProgressView(phase: store.phonon.phase(needed), name: needed.languagesTitle)
                    }
                }
            }
            .formStyle(.grouped)
            .disabled(adding != nil)
            // what the note under the name says is heard too, once the typing pauses: it may be why Add is dimmed
            .task(id: note) {
                guard let note else { return }
                try? await Task.sleep(for: .milliseconds(900))
                guard !Task.isCancelled else { return }
                var text = AttributedString(note)
                text.accessibilitySpeechAnnouncementPriority = .low
                AccessibilityNotification.Announcement(text).post()
            }
            .navigationTitle("Add Voice")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) {
                        adding?.cancel()
                        dismiss()
                    }
                    .disabled(adding != nil && !canStop)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if adding != nil {
                        ProgressView().controlSize(.small).accessibilityLabel(Text("Adding Voice…"))
                    } else {
                        Button(needed != nil ? "Download and Add" : replaces ? "Replace" : "Add") { add() }.disabled(!canAdd)
                    }
                }
            }
            .alert("The Voice Couldn’t Be Added", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) { error = nil }
            } message: {
                Text(error ?? "")
            }
        }
        .interactiveDismissDisabled(adding != nil)
        #if os(macOS)
        .frame(width: 440, height: 380)
        .onAppear { nameFocused = true }
        #else
        .presentationSizing(.form)
        #endif
    }

    private var canAdd: Bool { adding == nil && !isEmpty && use != .taken }

    /// Whether what is under way can be stopped: the download, but not the install after it.
    private var canStop: Bool {
        guard let needed else { return false }
        switch store.phonon.phase(needed) {
        case .queued, .downloading: return true
        default: return false
        }
    }

    private func add() {
        let replacing = replaces
        adding = Task {
            do {
                if let needed {
                    if let problem = await store.phonon.downloadAndWait(needed) {
                        adding = nil
                        error = problem
                        return
                    }
                    guard !Task.isCancelled else { return }
                    // one of the model's own voices, known only now, may have the name
                    if case .taken = use, let model = store.phonon.installed[choice.model] {
                        name = PhononVoiceAdder.freeName(cleaned, in: model)
                    }
                }
                let voice = try await store.phonon.add(candidate.file, name: cleaned, language: choice.language, toModel: choice.model)
                if !replacing && voice.language == "ar" { onAdded(OfferedVoice(name: voice.id, displayName: voice.name)) }
                dismiss()
            } catch {
                adding = nil
                self.error = PhononVoiceStore.addingProblem(error)
            }
        }
    }
}
