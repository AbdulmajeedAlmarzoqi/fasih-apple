import FasihConvert
import FasihKit
import SwiftUI
import UniformTypeIdentifiers

/// Convert to Audio: the text (typed, pasted, or a book or document), the voice, the file's format, then the
/// conversion with its progress, and the file to save or share. A screen of Listen on iPhone and iPad, a window on Mac.
struct ConvertView: View {
    /// Text to convert, from Listen.
    var initialText: String?
    @Environment(AppModel.self) private var app
    @Environment(VoiceStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    private let model = ConvertModel.shared
    @State private var importing = false
    /// Whether Listen's text was taken (once: the screen appears again after a sheet or a pushed screen).
    @State private var tookInitialText = false
    @AccessibilityFocusState private var focus: Focus?
    #if os(iOS)
    @State private var exporting = false
    #else
    @State private var saved: URL?
    #endif

    enum Focus: Hashable { case progress, result, convert }

    var body: some View {
        @Bindable var model = model
        Form {
            sourceSection
            voiceSection
            pausesSection
            formatSection
            convertSection
            if let output = model.output { outputSection(output) }
        }
        .formStyle(.grouped)
        .navigationTitle("Convert to Audio")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        #endif
        .onAppear {
            model.prepare(settings: app.settings)
            if let initialText, !tookInitialText {
                tookInitialText = true
                model.use(text: initialText)
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: Self.readableTypes) { result in
            if case .success(let url) = result { model.open(url) }
        }
        #if os(iOS)
        .sheet(isPresented: $exporting) {
            if let output = model.output {
                FileExporter(url: output.url) { url in if let url { didSave(url) } }
                    .ignoresSafeArea()
            }
        }
        #endif
        .alert(model.problem?.title ?? "", isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } }),
               presenting: model.problem) { _ in
            Button("OK", role: .cancel) {}
        } message: { problem in
            Text(problem.message)
        }
        // 3.0: this text, with these settings, was partly converted when the conversion stopped
        .alert("Continue Converting?", isPresented: Binding(get: { model.unfinished != nil }, set: { if !$0 { model.unfinished = nil } }),
               presenting: model.unfinished) { _ in
            Button("Continue") { model.resume(settings: app.settings) }
                .keyboardShortcut(.defaultAction)
            Button("Start Over", role: .destructive) { model.startOver(settings: app.settings) }
            Button("Cancel", role: .cancel) {}
        } message: { unfinished in
            let percent = max(0.01, unfinished.fraction).formatted(.percent.precision(.fractionLength(0)))
            Text("\(percent) of this text has already been converted.")
        }
        .onChange(of: model.isConverting) { _, converting in
            focus = converting ? .progress : (model.output != nil ? .result : .convert)
        }
        // the converted file's player: loaded with the file; on Mac released when the window closes, on iPhone and iPad
        // it plays on when the screen is left (as converting does), with its controls in Control Center and on the
        // Lock Screen; its position is updated only while it is on screen with the app in front
        .task(id: model.output?.url) {
            if let output = model.output { model.preview.load(output.url, title: output.title) }
        }
        .onAppear { model.preview.isVisible = scenePhase == .active }
        .onDisappear {
            model.preview.isVisible = false
            #if os(macOS)
            model.preview.unload()
            #endif
        }
        .onChange(of: scenePhase) { _, phase in
            model.preview.isVisible = phase == .active
            // 2.23: Phonon voices installed or removed meanwhile
            if phase == .active { model.refreshVoices(settings: app.settings) }
        }
        .onChange(of: store.revision) { model.refreshVoices(settings: app.settings) }
        .onChange(of: store.tiny.revision) { model.refreshVoices(settings: app.settings) }
        .onChange(of: store.phonon.revision) { model.refreshVoices(settings: app.settings) }
        #if os(macOS)
        // its progress is said only while this window is in front
        .progressWindow(model.progressWindow)
        #endif
        #if os(iOS)
        // VoiceOver's two-finger double tap plays and pauses the converted file anywhere on the screen
        .accessibilityAction(.magicTap) {
            if model.preview.status == .ready { model.preview.togglePlayback() }
        }
        #endif
    }

    // MARK: - text

    private var sourceSection: some View {
        @Bindable var model = model
        return Section {
            Picker("Source", selection: $model.source) {
                Text("Text").tag(ConvertModel.Source.text)
                Text("File").tag(ConvertModel.Source.file)
            }
            .pickerStyle(.segmented)
            .disabled(model.isConverting)
            switch model.source {
            case .text:
                TextEditor(text: $model.text)
                    // a long text scrolls in its box: grown to the text's height, the box put what follows it out of reach
                    .frame(minHeight: 140, maxHeight: 300)
                    #if os(macOS)
                    .font(.title3)
                    .scrollContentBackground(.hidden)
                    #endif
                    .accessibilityLabel("Text")
                    .disabled(model.isConverting)
                HStack(spacing: 16) {
                    PasteButton(payloadType: String.self) { strings in
                        if let s = strings.first { Task { @MainActor in model.text = s } }
                    }
                    .labelStyle(.titleAndIcon)
                    Button("Clear", systemImage: "xmark.circle", role: .destructive) { model.text = "" }
                        .disabled(model.text.isEmpty)
                }
                .rowButtons()
                .disabled(model.isConverting)
            case .file:
                if let name = model.reading {
                    HStack(spacing: 10) {
                        ProgressView()
                            #if os(macOS)
                            .controlSize(.small)
                            #endif
                        Text("Reading “\(name)”…")
                    }
                    .accessibilityElement(children: .combine)
                } else if let document = model.document {
                    Label(document.name, systemImage: "doc.text")
                    LabeledContent("Words", value: document.words.formatted())
                }
                Button(model.document == nil ? "Choose File…" : "Choose Another File…", systemImage: "folder") { importing = true }
                    .disabled(model.isConverting || model.reading != nil)
            }
        } header: {
            Text("Text").headerStyle()
        } footer: {
            if model.source == .file {
                Text("Text, Word, OpenDocument, RTF, EPUB, FictionBook, HTML, Markdown and PDF files.")
                    .footnoteStyle()
            }
        }
    }

    // MARK: - voice

    private var voiceSection: some View {
        @Bindable var model = model
        return Section {
            // the app's pickers, with the Phonon voices (2.23) as everywhere else in the app
            VoicePicker(selection: $model.voice.voice)
            SecondaryVoicePicker(selection: $model.voice.secondaryVoice)
            PercentSlider(title: "Speaking Rate", value: $model.voice.rate)
            Toggle("Rate Boost", isOn: $model.voice.rateBoost)
            PercentSlider(title: "Pitch", value: $model.voice.pitch)
            PercentSlider(title: "Volume", value: $model.voice.volume)
        } header: {
            Text("Voice").headerStyle()
        } footer: {
            Text("These settings apply only to converted audio.").footnoteStyle()
        }
        .disabled(model.isConverting)
    }

    // MARK: - pauses

    /// Fasih 2.22: the silence between sentences and between paragraphs, from the voice's own pauses to 3 seconds.
    private var pausesSection: some View {
        @Bindable var model = model
        return Section {
            Picker("Between Sentences", selection: $model.pauses.sentence) {
                ForEach(AudioConversion.Pauses.choices, id: \.self) { ms in
                    Text(Self.pauseName(ms)).tag(ms)
                }
            }
            Picker("Between Paragraphs", selection: $model.pauses.paragraph) {
                ForEach(AudioConversion.Pauses.choices, id: \.self) { ms in
                    Text(Self.pauseName(ms)).tag(ms)
                }
            }
        } header: {
            Text("Pauses").headerStyle()
        } footer: {
            Text("Voice Default keeps the pauses the voice makes when it speaks. Other pauses get shorter at faster speaking rates.")
                .footnoteStyle()
        }
        .disabled(model.isConverting)
    }

    /// "Voice Default", or the silence in milliseconds or seconds, as the system writes durations.
    static func pauseName(_ ms: Int?) -> String {
        guard let ms else { return String(localized: "Voice Default") }
        let value = ms < 1000 ? Measurement(value: Double(ms), unit: UnitDuration.milliseconds)
                              : Measurement(value: Double(ms) / 1000, unit: UnitDuration.seconds)
        return value.formatted(.measurement(width: .abbreviated, numberFormatStyle: .number.precision(.fractionLength(0...1))))
    }

    // MARK: - format

    private var formatSection: some View {
        @Bindable var model = model
        return Section {
            Picker("Format", selection: $model.format) {
                ForEach(AudioFileFormat.allCases) { f in
                    Text(f.name).tag(f)
                }
            }
            if !model.format.bitrates.isEmpty {
                Picker("Quality", selection: Binding(get: { model.bitrate ?? 0 }, set: { model.bitrate = $0 })) {
                    ForEach(model.format.bitrates, id: \.self) { kbps in
                        Text("\(kbps) kbps").tag(kbps)
                    }
                }
            }
        } footer: {
            let size = Format.bytes(Int64(model.format.bytesPerSecond(bitrate: model.bitrate) * 3600))
            Text(model.format.summary + " " + String(localized: "About \(size) per hour of speech.")).footnoteStyle()
        }
        .disabled(model.isConverting)
    }

    // MARK: - converting

    private var convertSection: some View {
        Section {
            if model.isConverting {
                ProgressView(value: model.progress?.fraction ?? 0) {
                    Text("Converting…")
                } currentValueLabel: {
                    Text(model.progress.map(ConvertModel.status) ?? String(localized: "Starting…"))
                }
                .accessibilityFocused($focus, equals: .progress)
                Button("Cancel", role: .cancel) { model.cancel() }
                    .keyboardShortcut(.cancelAction)
            } else {
                Button {
                    model.convert(settings: app.settings)
                } label: {
                    Label("Convert", systemImage: "waveform.badge.plus")
                        #if os(iOS)
                        .frame(maxWidth: .infinity)
                        #endif
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!model.canConvert)
                .accessibilityFocused($focus, equals: .convert)
                #if os(iOS)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                #endif
            }
        } footer: {
            if model.canResume && !model.isConverting {
                Text(ConvertModel.resumeHint).footnoteStyle()
            } else if !model.isConverting && model.output == nil {
                #if os(macOS)
                Text("Converting continues if you close this window.").footnoteStyle()
                #else
                Text("Converting continues if you leave this screen.").footnoteStyle()
                #endif
            }
        }
    }

    private func outputSection(_ output: ConvertModel.Output) -> some View {
        Section {
            LabeledContent("Name", value: output.title)
                .accessibilityFocused($focus, equals: .result)
            LabeledContent("Duration", value: ConvertModel.duration(output.duration))
            LabeledContent("Size", value: Format.bytes(output.size))
            if !output.missing.isEmpty { MissingSentences(sentences: output.missing) }
            // listen before saving or sharing
            AudioPreviewView(preview: model.preview)
            Button("Save…", systemImage: "square.and.arrow.down") { save(output) }
            ShareLink(item: output.url) {
                Label("Share…", systemImage: "square.and.arrow.up")
            }
            #if os(macOS)
            if let saved {
                Button("Show in Finder", systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([saved]) }
            }
            #endif
        } header: {
            Text("Audio File").headerStyle()
        }
        .rowButtons()
    }

    /// Saves a copy of the file where the person chooses: the system's own pickers, which copy it from the app's
    /// temporary folder straight to its place (SwiftUI's file exporter first copies it to the app's caches, which
    /// for a book doubles the space it needs).
    private func save(_ output: ConvertModel.Output) {
        #if os(iOS)
        exporting = true
        #else
        let panel = NSSavePanel()
        panel.nameFieldStringValue = output.url.lastPathComponent
        panel.allowedContentTypes = [output.format.contentType]
        panel.canCreateDirectories = true
        panel.begin { response in
            guard response == .OK, let destination = panel.url else { return }
            Task { @MainActor in
                let copied = await Task.detached(priority: .userInitiated) { () -> Result<Void, Error> in
                    Result {
                        // the panel has asked whether to replace a file of that name
                        if FileManager.default.fileExists(atPath: destination.path) {
                            try FileManager.default.removeItem(at: destination)
                        }
                        try FileManager.default.copyItem(at: output.url, to: destination)
                    }
                }.value
                switch copied {
                case .success: didSave(destination)
                case .failure(let error):
                    model.problem = ConvertModel.Problem(title: String(localized: "Couldn’t Save “\(destination.lastPathComponent)”"),
                                                         message: error.localizedDescription)
                }
            }
        }
        #endif
    }

    private func didSave(_ url: URL) {
        #if os(macOS)
        saved = url
        #endif
        AccessibilityNotification.Announcement(String(localized: "Saved")).post()
    }

    /// The kinds of file the picker offers (`DocumentText.fileExtensions`).
    static var readableTypes: [UTType] {
        var types: [UTType] = [.plainText, .commaSeparatedText, .rtf, .html, .pdf, .epub]
        let ids = ["org.openxmlformats.wordprocessingml.document", "org.oasis-open.opendocument.text", "net.daringfireball.markdown",
                   "public.xhtml"]
        types += ids.compactMap { UTType($0) }
        types += ["fb2", "md", "markdown"].compactMap { UTType(filenameExtension: $0) }
        #if os(macOS)
        types += [UTType("com.microsoft.word.doc")].compactMap { $0 }
        #endif
        return types
    }
}

/// The sentences a conversion left out because the voice could not read them (3.0), to be read or copied.
private struct MissingSentences: View {
    let sentences: [String]

    var body: some View {
        DisclosureGroup {
            ForEach(Array(sentences.enumerated()), id: \.offset) { _, sentence in
                Text(sentence).textSelection(.enabled)
            }
            Button("Copy", systemImage: "doc.on.doc") {
                let text = sentences.joined(separator: "\n")
                #if os(macOS)
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                #else
                UIPasteboard.general.string = text
                #endif
                AccessibilityNotification.Announcement(String(localized: "Copied")).post()
            }
        } label: {
            LabeledContent("Sentences Left Out", value: sentences.count.formatted())
        }
    }
}

extension AudioFileFormat {
    /// Its name in the Format menu.
    var name: String {
        switch self {
        case .mp3: "MP3"
        case .m4a: String(localized: "M4A (AAC)")
        case .opus: "Opus"
        case .wav: "WAV"
        }
    }

    /// One sentence on what it is for, in the section's footer.
    var summary: String {
        switch self {
        case .mp3: String(localized: "MP3 plays on almost any device.")
        case .m4a: String(localized: "M4A sounds better than MP3 at the same size and plays on Apple devices.")
        case .opus: String(localized: "Opus makes the smallest files, but some players can’t play it.")
        case .wav: String(localized: "WAV isn’t compressed.")
        }
    }

    var contentType: UTType {
        switch self {
        case .mp3: .mp3
        case .m4a: .mpeg4Audio
        case .opus: .opusAudio
        case .wav: .wav
        }
    }
}

extension UTType {
    /// Opus in Ogg: the system's type for .opus files where it has one, else its type for Ogg audio.
    static let opusAudio = UTType("org.xiph.opus") ?? UTType(filenameExtension: "opus") ?? .audio
}

#if os(iOS)
/// The system's picker that saves a copy of a file where the person chooses (Files, iCloud Drive, another app's folder).
struct FileExporter: UIViewControllerRepresentable {
    let url: URL
    let done: (URL?) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let done: (URL?) -> Void
        init(done: @escaping (URL?) -> Void) { self.done = done }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { done(urls.first) }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { done(nil) }
    }
}
#endif

#if os(macOS)
/// The Convert to Audio window on Mac.
enum ConvertWindow {
    static let id = "convert"
}
#endif
