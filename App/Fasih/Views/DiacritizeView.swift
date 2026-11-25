import FasihText
import SwiftUI
import UniformTypeIdentifiers

/// Diacritize text: harakat for Arabic text of any length, with Rawi or Barq.
struct DiacritizeView: View {
    @State private var model = DiacritizeModel()
    @Environment(Speaker.self) private var speaker
    @State private var importing = false
    @State private var exporting = false
    @State private var readError: String?
    @AccessibilityFocusState private var resultFocused: Bool
    @FocusState private var inputFocused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Card {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Text to diacritize").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                        editor(text: $model.input, label: "Text to diacritize", minHeight: 160)
                            .focused($inputFocused)
                        HStack {
                            Button("Paste", systemImage: "doc.on.clipboard") { paste() }
                            Button("Open File…", systemImage: "folder") { importing = true }
                            Spacer()
                            if !model.input.isEmpty {
                                Button("Clear", systemImage: "xmark.circle", role: .destructive) { model.input = "" }
                                    .labelStyle(.iconOnly)
                                    .accessibilityLabel("Clear the text")
                            }
                        }
                        .buttonStyle(.bordered)
                    }
                }
                Card {
                    VStack(alignment: .leading, spacing: 14) {
                        Picker("Diacritizer", selection: $model.diacritizer) {
                            Text("Rawi (most accurate)").tag(DiacritizerKind.rawi)
                            Text("Barq (fastest)").tag(DiacritizerKind.barq)
                        }
                        Toggle("Keep the harakat already in the text", isOn: $model.keepMarks)
                        HStack(spacing: 12) {
                            Button {
                                inputFocused = false
                                model.start()
                            } label: {
                                Label("Diacritize the Text", systemImage: "wand.and.stars").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                            .disabled(model.running || model.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .keyboardShortcut(.return, modifiers: .command)
                            Button(role: .cancel) { model.stop() } label: {
                                Label("Stop", systemImage: "stop.fill").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.large)
                            .disabled(!model.running)
                        }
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
                }
                Card {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Result").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                        editor(text: $model.output, label: "Result", minHeight: 160)
                            .accessibilityFocused($resultFocused)
                        HStack {
                            Button("Copy", systemImage: "doc.on.doc") { copy() }
                            Button("Save…", systemImage: "square.and.arrow.down") { exporting = true }
                            ShareLink(item: model.output) { Label("Share", systemImage: "square.and.arrow.up") }
                            Spacer()
                            Button(speaker.isSpeaking ? "Stop" : "Listen",
                                   systemImage: speaker.isSpeaking ? "stop.fill" : "play.fill") {
                                if speaker.isSpeaking { speaker.stop() } else { speaker.speak(model.output) }
                            }
                        }
                        .buttonStyle(.bordered)
                        .disabled(model.output.isEmpty)
                    }
                }
            }
            .padding()
            .frame(maxWidth: 820)
            .frame(maxWidth: .infinity)
        }
        .background(Color.fasihBackground.ignoresSafeArea())
        .navigationTitle("Diacritize Text")
        .onChange(of: model.running) { _, running in
            if !running && !model.output.isEmpty { resultFocused = true }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText, .utf8PlainText, UTType("org.openxmlformats.wordprocessingml.document") ?? .data]) { result in
            open(result)
        }
        .fileExporter(isPresented: $exporting, document: PlainTextDocument(text: model.output), contentType: .plainText,
                      defaultFilename: String(localized: "Diacritized text")) { _ in }
        .alert("The file could not be read.", isPresented: Binding(get: { readError != nil }, set: { if !$0 { readError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(readError ?? "")
        }
    }

    private func editor(text: Binding<String>, label: LocalizedStringKey, minHeight: CGFloat) -> some View {
        TextEditor(text: text)
            .font(.title3)
            .scrollContentBackground(.hidden)
            .padding(10)
            .frame(minHeight: minHeight)
            .background(Color.fasihField, in: .rect(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.separator))
            .accessibilityLabel(label)
    }

    private func open(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            model.input = try DiacritizeModel.readText(from: url)
        } catch {
            readError = error.localizedDescription
        }
    }

    private func paste() {
        #if os(iOS) || os(visionOS)
        if let s = UIPasteboard.general.string { model.input = s }
        #else
        if let s = NSPasteboard.general.string(forType: .string) { model.input = s }
        #endif
    }

    private func copy() {
        #if os(iOS) || os(visionOS)
        UIPasteboard.general.string = model.output
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(model.output, forType: .string)
        #endif
        AccessibilityNotification.Announcement(String(localized: "Copied")).post()
    }
}

/// A UTF-8 text file for Save (with a byte-order mark, as the add-on writes it, so Windows
/// programs read the Arabic correctly).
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
