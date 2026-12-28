import FasihText
import SwiftUI
import UniformTypeIdentifiers

/// Diacritize text: harakat for Arabic text of any length, with Rawi or Barq.
struct DiacritizeView: View {
    @State private var model = DiacritizeModel()
    @Environment(AppModel.self) private var app
    @Environment(Speaker.self) private var speaker
    @State private var importing = false
    @State private var exporting = false
    @State private var fileError: String?
    @State private var savingFailed = false
    @State private var readID = UUID()
    @AccessibilityFocusState private var resultFocused: Bool
    @FocusState private var inputFocused: Bool

    private var canDiacritize: Bool {
        !model.running && model.input.contains { !$0.isWhitespace }
    }

    var body: some View {
        layout
            .navigationTitle("Diacritize")
            .onChange(of: model.running) { _, running in
                if !running && !model.output.isEmpty { resultFocused = true }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText, .utf8PlainText, UTType("org.openxmlformats.wordprocessingml.document") ?? .data]) { result in
                open(result)
            }
            .fileExporter(isPresented: $exporting, document: PlainTextDocument(text: model.output), contentType: .plainText,
                          defaultFilename: String(localized: "Diacritized Text")) { result in
                if case .failure(let error) = result { showFileError(error, saving: true) }
            }
            .alert(savingFailed ? Text("Couldn’t Save “\(String(localized: "Diacritized Text"))”") : Text("The File Couldn’t Be Opened"),
                   isPresented: Binding(get: { fileError != nil }, set: { if !$0 { fileError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(fileError ?? "")
            }
            .onChange(of: app.menuCommand, initial: true) { _, command in perform(command) }
    }

    /// A command from the menu bar (see MenuCommand).
    private func perform(_ command: MenuCommand?) {
        guard let command, command.section == .diacritize else { return }
        app.menuCommand = nil
        switch command {
        case .openText: importing = true
        case .saveResult:
            if model.output.isEmpty {
                AccessibilityNotification.Announcement(String(localized: "There is no result to save yet.")).post()
            } else {
                exporting = true
            }
        default: break
        }
    }

    // MARK: - layouts

    #if os(macOS)
    /// On Mac: the text above, the result below, the commands in the toolbar.
    private var layout: some View {
        VSplitView {
            VStack(spacing: 0) {
                editor(text: $model.input, label: "Text to Diacritize")
                    .focused($inputFocused)
                optionsBar
            }
            .frame(minHeight: 180)
            VStack(spacing: 0) {
                editor(text: $model.output, label: "Result")
                    .accessibilityFocused($resultFocused)
                resultBar
            }
            .frame(minHeight: 180)
        }
        .toolbar {
            ToolbarItemGroup {
                Button("Open…", systemImage: "folder") { importing = true }
                Button("Paste", systemImage: "doc.on.clipboard") { paste() }
                Button("Clear Text", systemImage: "xmark.circle") { model.input = "" }
                    .disabled(model.input.isEmpty)
            }
        }
    }

    private var optionsBar: some View {
        HStack(spacing: 16) {
            DiacritizerPicker(selection: $model.diacritizer)
                .frame(maxWidth: 260)
            Toggle("Keep Existing Diacritics", isOn: $model.keepMarks)
            Spacer()
            progress
                .frame(maxWidth: 220)
            if model.running {
                Button("Stop", systemImage: "stop.fill") { model.stop() }
            }
            Button("Diacritize", systemImage: "wand.and.stars") { inputFocused = false; model.start() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!canDiacritize)
        }
        .padding(12)
        .background(.bar)
    }

    private var resultBar: some View {
        HStack(spacing: 12) {
            Button("Copy", systemImage: "doc.on.doc") { copy() }
            Button("Save…", systemImage: "square.and.arrow.down") { exporting = true }
            ShareLink(item: model.output) { Label("Share", systemImage: "square.and.arrow.up") }
            Spacer()
            speakButton
        }
        .disabled(model.output.isEmpty)
        .padding(12)
        .background(.bar)
    }
    #else
    /// On iPhone and iPad: a grouped form with the text, the options and the result. Where
    /// there is room (the open iPhone Duo, iPad), the result stands beside the text.
    private var layout: some View {
        PairedSections {
            Section {
                editor(text: $model.input, label: "Text to Diacritize")
                    .focused($inputFocused)
                HStack {
                    Button("Paste", systemImage: "doc.on.clipboard") { paste() }
                    Button("Open…", systemImage: "folder") { importing = true }
                    Spacer()
                    if !model.input.isEmpty {
                        Button("Clear Text", systemImage: "xmark.circle", role: .destructive) { model.input = "" }
                            .labelStyle(.iconOnly)
                    }
                }
                .labelStyle(.titleAndIcon)
                .buttonStyle(.bordered)
            } header: {
                Text("Text").headerStyle()
            }
            Section {
                DiacritizerPicker(selection: $model.diacritizer)
                Toggle("Keep Existing Diacritics", isOn: $model.keepMarks)
                HStack(spacing: 12) {
                    Button {
                        inputFocused = false
                        model.start()
                    } label: {
                        Label("Diacritize", systemImage: "wand.and.stars").labelStyle(.titleAndIcon).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(!canDiacritize)
                    .keyboardShortcut(.return, modifiers: .command)
                    if model.running {
                        Button(role: .cancel) { model.stop() } label: {
                            Label("Stop", systemImage: "stop.fill").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                    }
                }
                progress
            } footer: {
                Text("Rawi + Barq makes the fewest mistakes, and Barq is the fastest. Diacritics that you type are always kept.")
                    .footnoteStyle()
            }
        } secondary: {
            Section {
                editor(text: $model.output, label: "Result")
                    .accessibilityFocused($resultFocused)
                HStack {
                    Button("Copy", systemImage: "doc.on.doc") { copy() }
                    Button("Save…", systemImage: "square.and.arrow.down") { exporting = true }
                    ShareLink(item: model.output) { Label("Share", systemImage: "square.and.arrow.up") }
                    Spacer()
                    speakButton
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.bordered)
                .disabled(model.output.isEmpty)
            } header: {
                Text("Result").headerStyle()
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }
    #endif

    // MARK: - parts

    @ViewBuilder
    private var progress: some View {
        if model.running || !model.status.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: model.progress)
                Text(model.status).font(.footnote).foregroundStyle(.fasihSecondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Progress")
            .accessibilityValue(Text(model.status))
            .accessibilityAddTraits(.updatesFrequently)
        }
    }

    private var speakButton: some View {
        Button(speaker.isSpeaking ? "Stop" : "Speak", systemImage: speaker.isSpeaking ? "stop.fill" : "play.fill") {
            if speaker.isSpeaking { speaker.stop() } else { speaker.speak(model.output) }
        }
    }

    private func editor(text: Binding<String>, label: LocalizedStringKey) -> some View {
        #if os(macOS)
        TextEditor(text: text)
            .font(.title3)
            .scrollContentBackground(.hidden)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color.fasihField)
            .accessibilityLabel(label)
        #else
        TextEditor(text: text)
            .font(.title3)
            // a long text scrolls in its box: grown to the text's height, the box put what follows it out of reach
            .frame(minHeight: 160, maxHeight: 320)
            .accessibilityLabel(label)
        #endif
    }

    private func showFileError(_ error: Error, saving: Bool) {
        if (error as? CocoaError)?.code == .userCancelled || error is CancellationError { return }
        savingFailed = saving
        fileError = error.localizedDescription
    }

    private func open(_ result: Result<URL, Error>) {
        if case .failure(let error) = result { showFileError(error, saving: false); return }
        guard case .success(let url) = result else { return }
        let request = UUID()
        readID = request
        let original = model.input
        // read off the main thread: a long book or a large Word file must not freeze the screen
        Task {
            let read = await Task.detached(priority: .userInitiated) { () -> Result<String, Error> in
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                return Result { try DiacritizeModel.readText(from: url) }
            }.value
            // A slow iCloud read must not overwrite a later selection or text just typed.
            guard request == readID, model.input == original else { return }
            switch read {
            case .success(let text): model.input = text
            case .failure(let error): showFileError(error, saving: false)
            }
        }
    }

    private func paste() {
        #if os(iOS)
        if let s = UIPasteboard.general.string { model.input = s }
        #else
        if let s = NSPasteboard.general.string(forType: .string) { model.input = s }
        #endif
    }

    private func copy() {
        #if os(iOS)
        UIPasteboard.general.string = model.output
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(model.output, forType: .string)
        #endif
        AccessibilityNotification.Announcement(String(localized: "Copied")).post()
    }
}

/// A UTF-8 text file for Save, with a byte-order mark so that Windows programs also read the
/// Arabic correctly.
struct PlainTextDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText] }
    var text: String

    init(text: String) { self.text = text }

    init(configuration: ReadConfiguration) throws {
        text = configuration.file.regularFileContents.map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data([0xEF, 0xBB, 0xBF]) + Data(text.utf8))
    }
}
