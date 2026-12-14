import FasihEngine
import FasihKit
import SwiftUI
import UniformTypeIdentifiers

/// The pronunciation dictionary: words to be said differently. A word matches however it
/// is diacritized and also with و ف ب ل ك attached (an entry for جبران also fixes لجبران),
/// but never inside a longer word. Changes apply at once, to VoiceOver too.
struct DictionaryView: View {
    @Environment(AppModel.self) private var model
    @Environment(Speaker.self) private var speaker
    /// The entry editor's sheet: a new entry, or one being edited. One sheet for both: a view
    /// with two `.sheet` modifiers presents only one of them on Mac (Add Entry did nothing).
    @State private var editor: EditorSheet?
    @State private var search = ""
    @State private var importing = false
    @State private var exporting = false
    @State private var importResult: String?
    #if os(macOS)
    @State private var selection = Set<DictionaryEntry.ID>()
    #endif

    private var shown: [DictionaryEntry] {
        guard !search.isEmpty else { return model.dictionary }
        return model.dictionary.filter { $0.original.localizedCaseInsensitiveContains(search) || $0.replacement.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        content
            #if os(iOS)
            // the search field under the title, not a button in the bar: on iPad with iPadOS 27
            // the floating tab bar leaves room for two buttons there, and Add Entry must be one
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Search"))
            #else
            .searchable(text: $search, prompt: Text("Search"))
            #endif
            .navigationTitle("Pronunciation Dictionary")
            .toolbar { toolbar }
            .sheet(item: $editor) { sheet in
                EntryEditor(entry: sheet.entry) { save($0, replacing: sheet.entry) }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { importFile($0) }
            .fileExporter(isPresented: $exporting, document: DictionaryDocument(entries: model.dictionary), contentType: .json,
                          defaultFilename: String(localized: "Pronunciation Dictionary")) { _ in }
            .alert(importResult ?? "", isPresented: Binding(get: { importResult != nil }, set: { if !$0 { importResult = nil } })) {
                Button("OK", role: .cancel) {}
            }
            .onChange(of: model.menuCommand, initial: true) { _, command in perform(command) }
            // a dictionary file that can't be read (Fasih 2.2 says so instead of emptying it): said once per launch
            .onAppear {
                if !Self.damageReported && PronunciationDictionary.shared.isDamaged {
                    Self.damageReported = true
                    damaged = true
                }
            }
            .alert("Couldn’t Read Dictionary", isPresented: $damaged) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("The dictionary file is damaged. A copy of it is kept the next time you change the dictionary.")
            }
    }

    @State private var damaged = false
    private static var damageReported = false

    /// A command from the menu bar (see MenuCommand).
    private func perform(_ command: MenuCommand?) {
        guard let command, command.section == .dictionary else { return }
        model.menuCommand = nil
        switch command {
        case .newEntry: editor = .new
        case .importDictionary: importing = true
        case .exportDictionary:
            if model.dictionary.isEmpty {
                AccessibilityNotification.Announcement(String(localized: "The dictionary has no entries to export.")).post()
            } else {
                exporting = true
            }
        default: break
        }
    }

    @ViewBuilder
    private var content: some View {
        if model.dictionary.isEmpty {
            #if os(macOS)
            // the Mac's empty view, which VoiceOver reads as it is (not as a scroll area)
            ContentUnavailableView {
                Label("No Entries", systemImage: "character.book.closed")
            } description: {
                Text("Add a word or phrase as it is written, and how Fasih should say it.")
            } actions: {
                Button("Add Entry") { editor = .new }
                    .buttonStyle(.borderedProminent)
            }
            #else
            ScrollView {
                VStack(spacing: 14) {
                    Image(systemName: "character.book.closed")
                        .font(.system(size: 48))
                        .foregroundStyle(Color.fasihAccent)
                        .accessibilityHidden(true)
                    Text("No Entries")
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text("Add a word or phrase as it is written, and how Fasih should say it.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Color.fasihSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Add Entry") { editor = .new }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                }
                .padding(32)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
            .keepsClearOfFold()
            .background(Color.fasihBackground)
            #endif
        } else {
            #if os(macOS)
            macTable
            #else
            list
            #endif
        }
    }

    #if os(macOS)
    /// A Mac table: select rows, Delete removes them, double-click or Return edits.
    private var macTable: some View {
        Table(shown, selection: $selection) {
            TableColumn("Word or Phrase", value: \.original)
            TableColumn("Pronunciation", value: \.replacement)
        }
        .accessibilityLabel(Text("Dictionary"))
        .contextMenu(forSelectionType: DictionaryEntry.ID.self) { ids in
            if ids.count == 1, let entry = entry(ids.first) {
                Button("Play") { speaker.speak(entry.replacement) }
                Button("Edit…") { editor = .edit(entry) }
                Divider()
            }
            if !ids.isEmpty {
                Button("Delete") { delete(ids) }
            }
        } primaryAction: { ids in
            if ids.count == 1, let entry = entry(ids.first) { editor = .edit(entry) }
        }
        .onDeleteCommand { delete(selection) }
        .safeAreaInset(edge: .bottom) {
            Text("Entries match the word with or without diacritics, and with و ف ب ل ك attached, but never inside a longer word.")
                .font(.footnote)
                .footnoteStyle()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.bar)
        }
    }

    private func entry(_ id: DictionaryEntry.ID?) -> DictionaryEntry? {
        model.dictionary.first { $0.id == id }
    }

    private func delete(_ ids: Set<DictionaryEntry.ID>) {
        guard !ids.isEmpty else { return }
        model.dictionary.removeAll { ids.contains($0.id) }
        selection.subtract(ids)
    }
    #else
    /// The list on iPhone and iPad. Each row edits its entry; the swipe actions (which
    /// VoiceOver offers as the row's actions) play, edit and delete it.
    private var list: some View {
        List {
            Section {
                ForEach(shown) { entry in
                    Button { editor = .edit(entry) } label: { EntryRow(entry: entry) }
                        .tint(.primary)
                        .accessibilityHint("Edits the entry.")
                        .swipeActions(edge: .trailing) {
                            Button("Delete", systemImage: "trash", role: .destructive) { delete(entry) }
                            Button("Edit", systemImage: "pencil") { editor = .edit(entry) }.tint(.fasihAccent)
                        }
                        .swipeActions(edge: .leading) {
                            Button("Play", systemImage: "play.fill") { speaker.speak(entry.replacement) }.tint(.blue)
                        }
                        .contextMenu {
                            Button("Play", systemImage: "play") { speaker.speak(entry.replacement) }
                            Button("Edit", systemImage: "pencil") { editor = .edit(entry) }
                            Button("Delete", systemImage: "trash", role: .destructive) { delete(entry) }
                        }
                }
            } footer: {
                Text("Entries match the word with or without diacritics, and with و ف ب ل ك attached, but never inside a longer word.")
                    .footnoteStyle()
            }
        }
    }

    private func delete(_ entry: DictionaryEntry) {
        model.dictionary.removeAll { $0 == entry }
        AccessibilityNotification.Announcement(String(localized: "Entry deleted.")).post()
    }
    #endif

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            #if os(macOS)
            // ⌘N is the menu bar's New Entry… on Mac
            Button("Add Entry", systemImage: "plus") { editor = .new }
            #else
            Button("Add Entry", systemImage: "plus") { editor = .new }
                .keyboardShortcut("n", modifiers: .command)
            #endif
        }
        #if os(macOS)
        ToolbarItem {
            Button("Delete", systemImage: "trash") { delete(selection) }
                .disabled(selection.isEmpty)
        }
        #endif
        ToolbarItem(placement: .secondaryAction) {
            Menu("Import or Export", systemImage: "square.and.arrow.up.on.square") {
                Button("Import Dictionary…", systemImage: "square.and.arrow.down") { importing = true }
                Button("Export Dictionary…", systemImage: "square.and.arrow.up") { exporting = true }
                    .disabled(model.dictionary.isEmpty)
            }
        }
    }

    private func importFile(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let entries = PronunciationDictionary.decode((try? Data(contentsOf: url)) ?? Data())
        guard !entries.isEmpty else {
            importResult = String(localized: "The file does not contain any dictionary entries.")
            return
        }
        var list = model.dictionary
        for e in entries {
            list.removeAll { $0.original == e.original }
            list.append(e)
        }
        model.dictionary = list
        importResult = String(localized: "Imported \(entries.count) entries.")
    }

    private func save(_ entry: DictionaryEntry, replacing old: DictionaryEntry?) {
        var list = model.dictionary
        if let old, let i = list.firstIndex(of: old) {
            list[i] = entry
            list.removeAll { $0.original == entry.original && $0 != entry }
            if !list.contains(entry) { list.insert(entry, at: min(i, list.count)) }
        } else {
            list.removeAll { $0.original == entry.original }
            list.append(entry)
        }
        model.dictionary = list
    }
}

/// What the entry editor's sheet shows.
enum EditorSheet: Identifiable {
    case new
    case edit(DictionaryEntry)

    var id: String {
        switch self {
        case .new: "new"
        case .edit(let entry): "edit-" + entry.id
        }
    }

    /// The entry being edited, or nil for a new one.
    var entry: DictionaryEntry? {
        if case .edit(let entry) = self { return entry }
        return nil
    }
}

struct EntryRow: View {
    let entry: DictionaryEntry

    var body: some View {
        HStack(spacing: 10) {
            Text(entry.original).font(.headline)
            Image(systemName: "arrow.left").foregroundStyle(.fasihSecondary).flipsForRightToLeftLayoutDirection(true)
                .accessibilityHidden(true)
            Text(entry.replacement).foregroundStyle(.fasihSecondary)
            Spacer()
        }
        .padding(.vertical, 2)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(entry.original), pronounced \(entry.replacement)"))
    }
}

/// Add or edit one entry, and hear it.
struct EntryEditor: View {
    let entry: DictionaryEntry?
    let onSave: (DictionaryEntry) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(Speaker.self) private var speaker
    @State private var original = ""
    @State private var replacement = ""
    @FocusState private var focus: Field?
    enum Field { case original, replacement }

    private var canSave: Bool {
        !original.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !replacement.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                #if os(macOS)
                // the label in its own column, and given to the field, so VoiceOver says which
                // field it is (a plain TextField in a Mac form has no accessibility label)
                Section {
                    LabeledContent {
                        TextField("Word or Phrase", text: $original, prompt: Text("As written"))
                            .labelsHidden()
                            .focused($focus, equals: .original)
                            .onSubmit(submit)
                    } label: {
                        Text("Word or Phrase")
                    }
                    LabeledContent {
                        TextField("Pronunciation", text: $replacement, prompt: Text("As it should be spoken"))
                            .labelsHidden()
                            .focused($focus, equals: .replacement)
                            .onSubmit(submit)
                    } label: {
                        Text("Pronunciation")
                    }
                } footer: {
                    footer
                }
                #else
                Section {
                    TextField("Word or Phrase", text: $original, prompt: Text("As written"))
                        .focused($focus, equals: .original)
                        .font(.title3)
                        .accessibilityLabel("Word or Phrase")
                        .submitLabel(.next)
                        .onSubmit(submit)
                } header: {
                    Text("Word or Phrase").headerStyle()
                }
                Section {
                    TextField("Pronunciation", text: $replacement, prompt: Text("As it should be spoken"))
                        .focused($focus, equals: .replacement)
                        .font(.title3)
                        .accessibilityLabel("Pronunciation")
                        .submitLabel(.done)
                        .onSubmit(submit)
                } header: {
                    Text("Pronunciation").headerStyle()
                } footer: {
                    footer
                }
                #endif
                Section {
                    Button("Play", systemImage: "play.fill") {
                        speaker.speak(replacement.isEmpty ? original : replacement)
                    }
                    .disabled(original.isEmpty && replacement.isEmpty)
                }
            }
            .formStyle(.grouped)
            .navigationTitle(entry == nil ? Text("Add Entry") : Text("Edit Entry"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(entry == nil ? "Add" : "Done", action: save)
                        .disabled(!canSave)
                }
            }
            .onAppear {
                original = entry?.original ?? ""
                replacement = entry?.replacement ?? ""
                focus = .original
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 260)
        #endif
    }

    private var footer: some View {
        Text("Add diacritics to the pronunciation wherever they change how the word is read.")
    }

    private func save() {
        let o = original.trimmingCharacters(in: .whitespacesAndNewlines)
        let r = replacement.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !o.isEmpty, !r.isEmpty else { return }
        onSave(DictionaryEntry(original: o, replacement: r))
        dismiss()
    }

    /// Return in a field: saves once both are filled, otherwise goes to the empty one. (On
    /// Mac, Return in a text field of a sheet does not reach the sheet's default button.)
    private func submit() {
        if canSave {
            save()
        } else {
            focus = original.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .original : .replacement
        }
    }
}

struct DictionaryDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var entries: [DictionaryEntry]
    init(entries: [DictionaryEntry]) { self.entries = entries }
    init(configuration: ReadConfiguration) throws {
        entries = PronunciationDictionary.decode(configuration.file.regularFileContents ?? Data())
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: PronunciationDictionary.encode(entries))
    }
}

