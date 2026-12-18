#if os(macOS)
import AppKit
import AVFoundation
import FasihKit
import FasihTrainer
import SwiftUI

/// The voice trainer (Mac): the original trainer's six steps. The voices trained on this Mac, the voice, the
/// recordings, the details, the review, and the training with its status and what to do with the voice. Each step
/// opens with a short description, which VoiceOver reads first.
struct TrainerView: View {
    @Environment(TrainerModel.self) private var trainer
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var trainer = trainer
        Group {
            switch trainer.page {
            case .start: TrainerStartPage()
            case .step(let n): TrainerStepPage(step: n)
            case .job(let id): TrainerJobPage(id: id)
            }
        }
        .navigationTitle("Voice Training")
        // a new stage is said only while this is in front
        .progressWindow(trainer.progressWindow)
        // Train New Voice… in the File menu: a new voice, unless one is being set up already
        .onChange(of: model.menuCommand, initial: true) { _, command in
            guard command == .trainVoice else { return }
            model.menuCommand = nil
            if case .step = trainer.page { return }
            trainer.newVoice()
        }
        .alert(trainer.notice?.title ?? "", isPresented: Binding(get: { trainer.notice != nil }, set: { if !$0 { trainer.notice = nil } })) {
            Button("OK") { trainer.notice = nil }
        } message: {
            Text(verbatim: trainer.notice?.message ?? "")
        }
    }
}

/// The description that opens a page, focused when the page appears.
private struct PageDescription: View {
    let text: LocalizedStringKey
    @AccessibilityFocusState private var focused: Bool

    var body: some View {
        // a layout priority, not a fixed size: a fixed size beside the start page's list leaves the window blank
        Text(text)
            .foregroundStyle(.secondary)
            .layoutPriority(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityFocused($focused)
            .onAppear { focused = true }
    }
}

/// A box of status or summary lines.
private struct InfoBox: View {
    let lines: [String]

    var body: some View {
        Text(lines.joined(separator: "\n"))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 6))
    }
}

// ---------------------------------------------------------------- 1. the voices trained on this Mac

private struct TrainerStartPage: View {
    @Environment(TrainerModel.self) private var trainer
    @State private var selection: String?
    @State private var deleting: TrainingJob?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageDescription(text: """
            Create a Fasih voice from recordings of a single speaker. Training runs on this Mac and takes from a few minutes \
            to about an hour.

            Requires recordings with transcripts, at least 2 hours for a compact voice or 5 hours for a premium voice, and free \
            space of about six times their size.
            """)
            Text("Voices").font(.headline)
            List(selection: $selection) {
                if trainer.jobs.isEmpty {
                    Text("No Voices").foregroundStyle(.secondary)
                }
                ForEach(trainer.jobs) { j in
                    Text(trainer.line(j)).tag(j.id)
                }
            }
            .frame(minHeight: 140)
            .contextMenu(forSelectionType: String.self) { _ in } primaryAction: { ids in
                if let id = ids.first { trainer.page = .job(id) }
            }
            HStack {
                Button("Train New Voice…") { trainer.newVoice() }
                    .keyboardShortcut(.defaultAction)
                Button("Open") { if let id = selection { trainer.page = .job(id) } }
                    .disabled(selection == nil)
                Button("Delete…") { deleting = selection.flatMap(trainer.job) }
                    // a training must be stopped before it is deleted
                    .disabled(selection == nil || selection.map(trainer.isRunning) == true)
            }
        }
        .padding(20)
        .onAppear { trainer.reload() }
        // a deleted training is no longer selected
        .onChange(of: trainer.jobs.map(\.id)) { _, ids in
            if let s = selection, !ids.contains(s) { selection = nil }
        }
        .confirmationDialog(deleting.map { Text("Delete “\($0.settings.voiceName)”?") } ?? Text(verbatim: ""),
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) { if let j = deleting { trainer.delete(j.id) }; deleting = nil }
        } message: {
            Text("Its training files, voice pack, and sample will be deleted.")
        }
    }
}

// ---------------------------------------------------------------- 2 to 5: a new voice

private struct TrainerStepPage: View {
    @Environment(TrainerModel.self) private var trainer
    let step: Int

    var title: LocalizedStringKey {
        switch step {
        case 2: "Voice"
        case 3: "Recordings"
        case 4: "Details"
        default: "Review"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Step \(step) of 6: \(Text(title))").font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    switch step {
                    case 2: VoicePage()
                    case 3: RecordingsPage()
                    case 4: DetailsPage()
                    default: ReviewPage()
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack {
                Button("Back") { trainer.page = step == 2 ? .start : .step(step - 1) }
                Spacer()
                if step < 5 {
                    Button("Next") {
                        if let p = trainer.problem(leaving: step) { trainer.notice = p; return }
                        if step == 4 { trainer.genderChanged() }
                        trainer.page = .step(step + 1)
                    }
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button("Start Training") { trainer.start() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(trainer.draft.preparing != nil)
                }
            }
            .padding(12)
        }
    }
}

private struct VoicePage: View {
    @Environment(TrainerModel.self) private var trainer

    var body: some View {
        @Bindable var trainer = trainer
        PageDescription(text: "Choose the language of the recordings, the voice quality, and the speaker’s gender.")
        Form {
            Section {
                Picker("Language", selection: $trainer.draft.language) {
                    ForEach(TrainingLanguage.allCases, id: \.self) { Text(TrainerModel.name($0)).tag($0) }
                }
                // 2.2: German, Norwegian and Turkish are read with a language pack, downloaded here when it is missing
                if trainer.draft.language.needsLanguagePack {
                    LanguagePackRow(language: trainer.draft.language)
                }
            } footer: {
                Text("Arabic and English creates one voice that reads both languages, from recordings that mix them.")
                    .footnoteStyle()
            }
            Section {
                Picker("Quality", selection: $trainer.draft.quality) {
                    Text("Compact").tag(Trainer.Quality.compact)
                    Text("Premium").tag(Trainer.Quality.premium)
                }
                .pickerStyle(.radioGroup)
            } footer: {
                Text("Compact voices are small and need at least 2 hours of recordings. Premium voices sound closest to the speaker, need at least 5 hours, and take about 20 MB per hour.")
                    .footnoteStyle()
            }
            Section {
                Picker("Speaker", selection: $trainer.draft.gender) {
                    Text("Male").tag(Trainer.Gender.male)
                    Text("Female").tag(Trainer.Gender.female)
                }
                .pickerStyle(.radioGroup)
            } footer: {
                Text("Sets the pitch range used to analyze the recordings.")
                    .footnoteStyle()
            }
        }
        .formStyle(.grouped)
        .onChange(of: trainer.draft.gender) { trainer.genderChanged() }
        .onChange(of: trainer.draft.language) { trainer.namesChanged() }
    }
}

/// The language pack a language needs (2.2: German, Norwegian, Turkish): its download, offered when it is missing.
private struct LanguagePackRow: View {
    let language: TrainingLanguage
    @Environment(AppModel.self) private var model
    @State private var failure: String?

    private var store: VoiceStore { model.voiceStore }
    private var name: String { TrainerModel.name(language) }

    var body: some View {
        let _ = store.revision   // follows installs
        if LanguagePacks.isInstalled(language.rawValue) {
            EmptyView()
        } else if let progress = store.languageProgress[language.rawValue] {
            HStack(spacing: 8) {
                ProgressView(value: progress.value.fraction ?? 0)
                    .accessibilityLabel(Text("Downloading \(name)"))
                Button("Cancel Download") { store.cancelLanguage(language.rawValue) }
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                LabeledContent {
                    if failure == nil {
                        Button("Download") { download() }
                    } else {
                        Button("Try Again") { download() }
                    }
                } label: {
                    Text("Download the \(name) language to train a voice in it.")
                }
                if let failure {
                    Text(failure).footnoteStyle()
                }
            }
        }
    }

    private func download() {
        failure = nil
        Task {
            do {
                try await store.installLanguage(language.rawValue)
                AccessibilityNotification.Announcement(String(localized: "\(name) is ready to use.")).post()
            } catch Downloader.DownloadError.cancelled {
                failure = nil
            } catch {
                failure = VoiceStore.reason(error)
                AccessibilityNotification.Announcement(failure ?? "").post()
            }
        }
    }
}

private struct RecordingsPage: View {
    @Environment(TrainerModel.self) private var trainer

    var body: some View {
        @Bindable var trainer = trainer
        PageDescription(text: "Choose a folder, a zip file, or audio files with a transcript.")
        HStack {
            Button("Choose Folder…") { choose(folders: true) }
            Button("Choose Files…") { choose(folders: false) }
            Button("Clear") { trainer.clearRecordings() }
                .disabled(trainer.draft.sources.isEmpty)
        }
        Text("Transcripts can be a table such as metadata.csv, a JSON file, a text file for each recording, or a list of sentences for numbered recordings. Audio can be WAV, FLAC, MP3, M4A, AIFF, or CAF. Recordings longer than 40 seconds are skipped.")
            .footnoteStyle()
            .fixedSize(horizontal: false, vertical: true)
        if trainer.draft.scanning {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(trainer.draft.scanStage)
            }
        }
        if !trainer.scanSummary.isEmpty {
            Text("Scan Results").font(.headline)
            InfoBox(lines: trainer.scanSummary)
        }
        if trainer.needsDiacritizing {
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Diacritize Transcripts (Recommended)", isOn: $trainer.draft.diacritize)
                Text("Adds missing diacritics with Rawi + Barq before training.")
                    .footnoteStyle()
            }
        }
    }

    private func choose(folders: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = folders
        panel.canChooseFiles = !folders
        panel.allowsMultipleSelection = true
        panel.message = folders ? String(localized: "Choose a folder with recordings and transcripts.")
                                : String(localized: "Choose a zip file, or audio files and a transcript.")
        panel.prompt = String(localized: "Choose")
        if panel.runModal() == .OK { trainer.choose(panel.urls) }
    }
}

private struct DetailsPage: View {
    @Environment(TrainerModel.self) private var trainer
    static let licenses = [String(localized: "My Recordings (CC BY 4.0)"), "CC BY 4.0", "CC BY-SA 4.0",
                           String(localized: "CC0 (Public Domain)"), String(localized: "Personal Use Only")]

    var body: some View {
        @Bindable var trainer = trainer
        PageDescription(text: "Enter the voice’s name and details. They appear in Voices when the voice is installed.")
        Form {
            Section {
                TextField("Name", text: $trainer.draft.name, prompt: Text("Latin Letters"))
                    .onChange(of: trainer.draft.name) { trainer.namesChanged() }
                TextField("Arabic Name", text: $trainer.draft.nameAr)
                    .onChange(of: trainer.draft.nameAr) { trainer.namesChanged() }
            } footer: {
                Text("The name is used for the voice’s files. Diacritize the Arabic name so the sample pronounces it correctly.")
                    .footnoteStyle()
            }
            Section {
                TextField("Creator", text: $trainer.draft.author)
                TextField("English Description", text: $trainer.draft.descriptionEn, axis: .vertical)
                TextField("Arabic Description", text: $trainer.draft.descriptionAr, axis: .vertical)
                TextField("Recording Source", text: $trainer.draft.source, axis: .vertical)
                HStack {
                    TextField("License", text: $trainer.draft.license)
                    Menu("Common Licenses") {
                        ForEach(Self.licenses, id: \.self) { l in Button(l) { trainer.draft.license = l } }
                    }
                    .fixedSize()
                }
            }
            Section {
                TextField("Sample Sentence", text: Binding(get: { trainer.draft.sample },
                                                           set: { trainer.draft.sample = $0; trainer.draft.sampleTouched = true }), axis: .vertical)
            } footer: {
                Text("The voice reads this sentence to introduce itself.")
                    .footnoteStyle()
            }
            Section {
                Toggle("Submit as Official Voice", isOn: $trainer.draft.official)
            } footer: {
                Text("After training, submit the voice for review and inclusion in the Voice Store. Requires the creator, English description, recording source, and license.")
                    .footnoteStyle()
            }
        }
        .formStyle(.grouped)
        .onAppear { trainer.namesChanged() }
    }
}

private struct ReviewPage: View {
    @Environment(TrainerModel.self) private var trainer

    var body: some View {
        @Bindable var trainer = trainer
        PageDescription(text: "Review the details, then start training. You can stop at any time and resume later.")
        Text("Summary").font(.headline)
        InfoBox(lines: trainer.summary)
        Form {
            Section {
                Stepper(value: Binding(get: { trainer.draft.f0Min }, set: { trainer.draft.f0Min = $0; trainer.draft.f0Touched = true }), in: 40...200, step: 5) {
                    Text("Lowest Pitch: \(Int(trainer.draft.f0Min)) Hz")
                }
                Stepper(value: Binding(get: { trainer.draft.f0Max }, set: { trainer.draft.f0Max = $0; trainer.draft.f0Touched = true }), in: 200...700, step: 10) {
                    Text("Highest Pitch: \(Int(trainer.draft.f0Max)) Hz")
                }
            } footer: {
                Text("Change only for an unusually low or high voice.")
                    .footnoteStyle()
            }
            Section {
                Toggle("Keep Mac Awake", isOn: $trainer.draft.awake)
            }
        }
        .formStyle(.grouped)
        if let p = trainer.draft.preparing {
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text(p) }
        }
    }
}

// ---------------------------------------------------------------- 6. the training

private struct TrainerJobPage: View {
    @Environment(TrainerModel.self) private var trainer
    @Environment(AppModel.self) private var model
    @Environment(VoiceStore.self) private var store
    let id: String
    @State private var confirmStop = false
    @State private var confirmSubmit = false
    @State private var showLog = false
    @State private var player: AVAudioPlayer?

    var body: some View {
        if let job = trainer.job(id) {
            let s = trainer.status(id)
            VStack(alignment: .leading, spacing: 14) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(job.settings.voiceName)
                                .font(.title2.bold())
                                .accessibilityAddTraits(.isHeader)
                            Text("\(TrainerModel.name(job.settings.language)), \(TrainerModel.name(job.settings.quality))")
                                .foregroundStyle(.secondary)
                        }
                        PageDescription(text: "Training continues while you use Fasih. Each stage is announced as it starts.")
                        Text("Status").font(.headline)
                        TimelineView(.periodic(from: .now, by: 2)) { _ in
                            InfoBox(lines: trainer.statusLines(job))
                        }
                        ProgressView(value: s.progress)
                            .accessibilityLabel(Text("Training"))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                actions(job, s)
            }
            .padding(20)
            .confirmationDialog("Stop Training?", isPresented: $confirmStop, titleVisibility: .visible) {
                Button("Stop Training", role: .destructive) { trainer.stop(id) }
            } message: {
                Text("Progress is saved. You can resume later.")
            }
            .confirmationDialog(Text("Submit “\(job.settings.voiceName)”?"), isPresented: $confirmSubmit, titleVisibility: .visible) {
                Button("Open GitHub") { submit(job) }
            } message: {
                Text(submitMessage(s))
            }
            .sheet(isPresented: $showLog) { LogSheet(url: job.logURL) }
        } else {
            Button("All Voices") { trainer.page = .start }.padding(20)
        }
    }

    /// What to do with the training (one row) and with its files (another), so no button is cut short.
    @ViewBuilder
    private func actions(_ job: TrainingJob, _ s: TrainingJob.Status) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if trainer.isRunning(job.id) {
                    Button("Stop") { confirmStop = true }
                } else if s.state == .done {
                    Button("Play Sample") { listen(job) }
                        .disabled(!FileManager.default.fileExists(atPath: job.sampleURL.path))
                    Button("Install Voice") { install(job) }
                        .keyboardShortcut(.defaultAction)
                    Button("Submit…") { confirmSubmit = true }
                } else {
                    Button("Resume") { trainer.run(job) }
                        .keyboardShortcut(.defaultAction)
                }
            }
            HStack {
                Button("Show Log") { showLog = true }
                if !trainer.isRunning(job.id) {
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([job.packURL ?? job.folder])
                    }
                }
                Spacer()
                Button("All Voices") { trainer.page = .start }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func listen(_ job: TrainingJob) {
        player = try? AVAudioPlayer(contentsOf: job.sampleURL)
        player?.play()
    }

    private func install(_ job: TrainingJob) {
        guard let pack = job.packURL else { return }
        Task {
            do {
                let c = try await Task.detached(priority: .userInitiated) { try VoicePackFile.inspect(pack) }.value
                if store.nameConflict(for: c.pack) {
                    trainer.notice = .init(title: String(localized: "Name in Use"),
                                           message: String(localized: "Another voice named “\(c.pack.name)” is installed. Delete it or rename this voice."))
                    return
                }
                try await store.install(file: c, quality: model.settings.engineQuality)
                trainer.notice = .init(title: String(localized: "Voice Installed"),
                                       message: String(localized: "“\(c.pack.displayName)” is now available in Voices."))
            } catch let problem as VoicePackFile.Problem {
                trainer.notice = .init(title: String(localized: "Couldn’t Install Voice"), message: problem.message)
            } catch {
                trainer.notice = .init(title: String(localized: "Couldn’t Install Voice"), message: VoiceStore.reason(error))
            }
        }
    }

    private func submitMessage(_ s: TrainingJob.Status) -> String {
        var text = String(localized: "A new GitHub issue opens with the voice’s details, and the voice pack and sample appear in Finder. Attach both files, confirm that you can share the recordings, then submit. The details are also copied to the clipboard.")
        if Double(s.packSize) / 1e6 > 24 {
            text += "\n\n" + String(localized: "The voice pack is larger than 25 MB. Upload it to a file-sharing service and include the link instead.")
        }
        return text
    }

    /// submit_dialog: the details copied, the issue opened in the browser, the pack and sample shown in the Finder.
    private func submit(_ job: TrainingJob) {
        let (url, body) = job.submission()
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(body, forType: .string)
        NSWorkspace.shared.open(url)
        NSWorkspace.shared.activateFileViewerSelecting([job.packURL ?? job.folder, job.sampleURL].filter { FileManager.default.fileExists(atPath: $0.path) })
    }
}

/// The training's log.
private struct LogSheet: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading) {
            Text("Log").font(.headline).accessibilityAddTraits(.isHeader)
            ScrollView {
                Text(verbatim: (try? String(contentsOf: url, encoding: .utf8)) ?? "")
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
        }
        .padding(16)
        .frame(minWidth: 600, minHeight: 420)
    }
}
#endif
