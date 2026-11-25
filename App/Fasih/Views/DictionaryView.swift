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
    @State private var editing: DictionaryEntry?
    @State private var adding = false
    @State private var search = ""
    @State private var importing = false
    @State private var exporting = false

    private var shown: [DictionaryEntry] {
        guard !search.isEmpty else { return model.dictionary }
        return model.dictionary.filter { $0.original.localizedCaseInsensitiveContains(search) || $0.replacement.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        List {
            if model.dictionary.isEmpty {
                VStack(spacing: 14) {
                    Image(systemName: "character.book.closed")
                        .font(.largeTitle)
                        .foregroundStyle(Color.fasihAccent)
                        .accessibilityHidden(true)
                    Text("No entries yet").font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text("Add a word as it is written and how it should be said, diacritized as much as needed.")
                        .font(.body)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.fasihSecondary)
                    Button("Add Entry") { adding = true }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 30)
                .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(shown) { entry in
                        EntryRow(entry: entry)
                            .accessibilityAction(named: Text("Listen")) { speaker.speak(entry.replacement) }
                            .accessibilityAction(named: Text("Edit")) { editing = entry }
                            .accessibilityAction(named: Text("Delete")) { delete(entry) }
                            .swipeActions(edge: .trailing) {
                                Button("Delete", systemImage: "trash", role: .destructive) { delete(entry) }
                                Button("Edit", systemImage: "pencil") { editing = entry }.tint(.fasihAccent)
                            }
                            .swipeActions(edge: .leading) {
                                Button("Listen", systemImage: "play.fill") { speaker.speak(entry.replacement) }.tint(.blue)
                            }
                            .contextMenu {
                                Button("Listen", systemImage: "play") { speaker.speak(entry.replacement) }
                                Button("Edit", systemImage: "pencil") { editing = entry }
                                Button("Delete", systemImage: "trash", role: .destructive) { delete(entry) }
                            }
                            .onTapGesture { editing = entry }
                    }
                } footer: {
                    Text("Entries match however the word is diacritized and with و ف ب ل ك attached, but never inside a longer word.")
                }
            }
        }
        .searchable(text: $search, prompt: Text("Search"))
        .navigationTitle("Pronunciation Dictionary")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Add Entry", systemImage: "plus") { adding = true }
                    .keyboardShortcut("n", modifiers: .command)
            }
            ToolbarItem(placement: .secondaryAction) {
                Menu("Import or Export", systemImage: "arrow.up.arrow.down.circle") {
                    Button("Import from NVDA (user-dic.json)…", systemImage: "square.and.arrow.down") { importing = true }
                    Button("Export (user-dic.json)…", systemImage: "square.and.arrow.up") { exporting = true }
                        .disabled(model.dictionary.isEmpty)
                }
            }
        }
        .sheet(isPresented: $adding) {
            EntryEditor(entry: nil) { save($0, replacing: nil) }
        }
        .sheet(item: $editing) { entry in
            EntryEditor(entry: entry) { save($0, replacing: entry) }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            guard case .success(let url) = result else { return }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let entries = PronunciationDictionary.decode((try? Data(contentsOf: url)) ?? Data())
            var list = model.dictionary
            for e in entries {
                list.removeAll { $0.original == e.original }
                list.append(e)
            }
            model.dictionary = list
            AccessibilityNotification.Announcement(String(localized: "\(entries.count) entries imported.")).post()
        }
        .fileExporter(isPresented: $exporting, document: DictionaryDocument(entries: model.dictionary), contentType: .json,
                      defaultFilename: "user-dic") { _ in }
    }

    private func delete(_ entry: DictionaryEntry) {
        model.dictionary.removeAll { $0 == entry }
        AccessibilityNotification.Announcement(String(localized: "Deleted \(entry.original).")).post()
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
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(entry.original), said as \(entry.replacement)"))
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Double-tap to edit. Swipe up or down for more actions.")
    }
}

/// Add or edit one entry, with Listen.
struct EntryEditor: View {
    let entry: DictionaryEntry?
    let onSave: (DictionaryEntry) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(Speaker.self) private var speaker
    @State private var original = ""
    @State private var replacement = ""
    @FocusState private var focus: Field?
    enum Field { case original, replacement }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Word or phrase as written", text: $original)
                        .focused($focus, equals: .original)
                        .font(.title3)
                } header: {
                    Text("Word or phrase as written")
                }
                Section {
                    TextField("Say it as", text: $replacement)
                        .focused($focus, equals: .replacement)
                        .font(.title3)
                    Button("Listen", systemImage: "play.fill") {
                        speaker.speak(replacement.isEmpty ? original : replacement)
                    }
                    .disabled(original.isEmpty && replacement.isEmpty)
                } header: {
                    Text("Say it as (add diacritics where needed)")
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
                    Button("Save") {
                        let o = original.trimmingCharacters(in: .whitespacesAndNewlines)
                        let r = replacement.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !o.isEmpty, !r.isEmpty else { return }
                        onSave(DictionaryEntry(original: o, replacement: r))
                        dismiss()
                    }
                    .disabled(original.trimmingCharacters(in: .whitespaces).isEmpty || replacement.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                original = entry?.original ?? ""
                replacement = entry?.replacement ?? ""
                focus = .original
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 300)
        #endif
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
