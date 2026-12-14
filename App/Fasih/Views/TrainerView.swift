#if os(macOS)
import AppKit
import AVFoundation
import FasihKit
import FasihTrainer
import SwiftUI

/// The voice trainer (Mac): the original trainer's six steps. The start (the trainings on this Mac), the voice,
/// the recordings, the name and details, the summary, and the training with its status and what to do with the
/// voice. Each step opens with what it is about, which VoiceOver reads first.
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
        .navigationTitle("Train a Voice")
        // Train a Voice… in the File menu: a new voice, unless one is being set up already
        .onChange(of: model.menuCommand, initial: true) { _, command in
            guard command == .trainVoice else { return }
            model.menuCommand = nil
            if case .step = trainer.page { return }
            trainer.newVoice()
        }
        .alert("Fasih Voice Trainer", isPresented: Binding(get: { trainer.message != nil }, set: { if !$0 { trainer.message = nil } })) {
            Button("OK") { trainer.message = nil }
        } message: {
            Text(verbatim: trainer.message ?? "")
        }
    }
}

/// "About this step": the explanation that opens a step, focused when the step appears.
private struct Explanation: View {
    let text: LocalizedStringKey
    @AccessibilityFocusState private var focused: Bool

    var body: some View {
        Text(text)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityFocused($focused)
            .onAppear { focused = true }
    }
}

// ---------------------------------------------------------------- 1. the start

private struct TrainerStartPage: View {
    @Environment(TrainerModel.self) private var trainer
    @State private var selection: String?
    @State private var deleting: TrainingJob?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ScrollView {
            Explanation(text: """
            The trainer makes a new Fasih voice from recordings of one speaker, on this Mac, exactly the way Fasih's own voices are made. \
            You choose the language, the quality and the recordings, give the voice a name, and the trainer does the rest: it prepares the \
            recordings, trains the voice, packs it and records a sample of it saying its name. Then you can install it in Fasih, keep the \
            voice pack, or submit it to become an official Fasih voice.

            What it needs:
            - Free disk space: about six times the size of the recordings while it trains; the training's files are deleted when \
            the voice is ready.
            - Time: from a few minutes to about an hour, depending on the recordings and the quality. The Mac must stay on; the trainer \
            can keep it awake. You can use the rest of Fasih meanwhile; if Fasih quits, Continue goes on from where the training stopped.
            - Recordings of one speaker: at least two hours for a compact voice, five or more for a premium one. Each recording needs its text.
            """)
            }
            .frame(minHeight: 120, maxHeight: 300)
            Text("Voices trained or in training:").font(.headline)
            List(selection: $selection) {
                if trainer.jobs.isEmpty {
                    Text("(none yet)").foregroundStyle(.secondary)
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
                Button("Train a New Voice…") { trainer.newVoice() }
                    .keyboardShortcut(.defaultAction)
                Button("Open the Selected Voice") { if let id = selection { trainer.page = .job(id) } }
                    .disabled(selection == nil)
                Button("Delete the Selected Voice…") {
                    guard let id = selection, let j = trainer.job(id) else { return }
                    if trainer.isRunning(id) { trainer.message = String(localized: "Stop the training first.") } else { deleting = j }
                }
                .disabled(selection == nil)
            }
        }
        .padding(20)
        .onAppear { trainer.reload() }
        // a deleted training is no longer selected
        .onChange(of: trainer.jobs.map(\.id)) { _, ids in
            if let s = selection, !ids.contains(s) { selection = nil }
        }
        .confirmationDialog(deleting.map { Text("Delete \($0.settings.voiceName): its training work and its files (the voice pack and sample too, unless you have kept a copy)?") } ?? Text(verbatim: ""),
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete", role: .destructive) { if let j = deleting { trainer.delete(j.id) }; deleting = nil }
        }
    }
}

// ---------------------------------------------------------------- 2 to 5: a new voice

private struct TrainerStepPage: View {
    @Environment(TrainerModel.self) private var trainer
    let step: Int

    var title: LocalizedStringKey {
        switch step {
        case 2: "The Voice"
        case 3: "Recordings"
        case 4: "Name and Details"
        default: "Summary"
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
                    case 4: NamesPage()
                    default: SummaryPage()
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
                        if let p = trainer.problem(leaving: step) { trainer.message = p; return }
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
        Explanation(text: """
        Choose the voice's language, its quality and the speaker's gender.

        Language: the language of the recordings. A bilingual voice is one Arabic voice that also reads English itself, in the same breath, \
        from recordings that mix both languages (Fasih's bilingual recording script).

        Quality: a compact voice is a statistical voice (like most of Fasih's voices): small, smooth and steady, and fine with two hours of \
        recordings. A premium voice is made of pieces of the real recordings: it sounds exactly like the speaker, but needs more recordings \
        (five hours or more) and is larger. You can train both from the same recordings, one after the other.

        Gender sets the pitch range the trainer looks for.
        """)
        Form {
            Picker("Language", selection: $trainer.draft.language) {
                ForEach(TrainingLanguage.allCases, id: \.self) { Text(TrainerModel.name($0)).tag($0) }
            }
            Picker("Quality", selection: $trainer.draft.quality) {
                Text("Compact (statistical voice, a few megabytes; two hours of recordings or more)").tag(Trainer.Quality.compact)
                Text("Premium (made of the real recordings, about 20 MB per hour; five hours or more, ten is better)").tag(Trainer.Quality.premium)
            }
            .pickerStyle(.radioGroup)
            Picker("Speaker's Gender", selection: $trainer.draft.gender) {
                Text("Male").tag(Trainer.Gender.male)
                Text("Female").tag(Trainer.Gender.female)
            }
            .pickerStyle(.radioGroup)
        }
        .formStyle(.grouped)
        .onChange(of: trainer.draft.gender) { trainer.genderChanged() }
        .onChange(of: trainer.draft.language) { trainer.namesChanged() }
    }
}

private struct RecordingsPage: View {
    @Environment(TrainerModel.self) private var trainer

    var body: some View {
        @Bindable var trainer = trainer
        Explanation(text: """
        Choose the recordings and their texts. You can pick a whole folder, a zip file, or the audio files together with their text file; \
        the trainer finds out by itself how they belong together:
        - a table of file names and texts, such as metadata.csv ("name|text" or "name,text", with or without a header; LJSpeech, \
        Fasih's numbered recording script "00001|text", Hugging Face audio folders), a .tsv or .txt file;
        - a JSON or JSON Lines file with an audio path and a text for each recording;
        - a text file next to each recording, with the same name (name.wav and name.txt);
        - a plain list of sentences, one per line, with recordings numbered in the same order (1.wav is the first line).
        Audio can be WAV, FLAC, MP3, M4A (Voice Memos), AIFF or CAF, at any sample rate, mono or stereo. Recordings longer than 40 \
        seconds are left out.
        Arabic text should be fully diacritized. If it is not, the trainer can diacritize it with Rawi and Barq, as Fasih does when it reads.
        """)
        HStack {
            Button("Choose a Folder…") { choose(folders: true) }
            Button("Choose a Zip File or Files…") { choose(folders: false) }
            Button("Clear") { trainer.clearRecordings() }
                .disabled(trainer.draft.sources.isEmpty)
        }
        if trainer.draft.scanning {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(trainer.draft.scanStage)
            }
        }
        if !trainer.scanSummary.isEmpty {
            Text("What the trainer found:").font(.headline)
            Text(trainer.scanSummary.joined(separator: "\n"))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 6))
        }
        if trainer.needsDiacritizing {
            Toggle("Diacritize the texts that are not diacritized (Rawi + Barq), recommended", isOn: $trainer.draft.diacritize)
        }
    }

    private func choose(folders: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = folders
        panel.canChooseFiles = !folders
        panel.allowsMultipleSelection = true
        panel.message = folders ? String(localized: "Folder with the recordings and their texts")
                                : String(localized: "Zip file, or recordings with their text file")
        panel.prompt = String(localized: "Choose")
        if panel.runModal() == .OK { trainer.choose(panel.urls) }
    }
}

private struct NamesPage: View {
    @Environment(TrainerModel.self) private var trainer
    static let licences = [String(localized: "My own recordings, shared under CC BY 4.0"), "CC BY 4.0", "CC BY-SA 4.0",
                           String(localized: "CC0 (public domain)"), String(localized: "Personal, non-commercial use only")]

    var body: some View {
        @Bindable var trainer = trainer
        Explanation(text: """
        Give the voice a name in Latin letters (it names its files and appears in the list of voices) and, for Arabic voices, in Arabic; \
        diacritize the Arabic name if you can, so the sample says it right. The sample is a short sentence in which the voice introduces \
        itself by its name.

        The details are kept with the voice and shown when it is installed. If you want the voice to become an official Fasih voice \
        (offered to everyone in Fasih's Voice Store), turn on the last option: then say who made it, where the recordings come from and \
        under which licence they may be shared. You will be able to send it when the training has finished; Riad Assoum reviews every \
        voice before it is published.
        """)
        Form {
            TextField("Name in Latin Letters", text: $trainer.draft.name)
                .onChange(of: trainer.draft.name) { trainer.namesChanged() }
            TextField("Name in Arabic", text: $trainer.draft.nameAr)
                .onChange(of: trainer.draft.nameAr) { trainer.namesChanged() }
            TextField("Made By", text: $trainer.draft.author)
            TextField("Description in English", text: $trainer.draft.descriptionEn, axis: .vertical)
            TextField("Description in Arabic", text: $trainer.draft.descriptionAr, axis: .vertical)
            TextField("Source of the Recordings", text: $trainer.draft.source, axis: .vertical)
            HStack {
                TextField("Licence", text: $trainer.draft.license)
                Menu("Licences") {
                    ForEach(Self.licences, id: \.self) { l in Button(l) { trainer.draft.license = l } }
                }
                .fixedSize()
            }
            TextField("Sample Sentence", text: Binding(get: { trainer.draft.sample },
                                                       set: { trainer.draft.sample = $0; trainer.draft.sampleTouched = true }), axis: .vertical)
            Toggle("I want to submit this voice to become an official Fasih voice", isOn: $trainer.draft.official)
        }
        .formStyle(.grouped)
        .onAppear { trainer.namesChanged() }
    }
}

private struct SummaryPage: View {
    @Environment(TrainerModel.self) private var trainer

    var body: some View {
        @Bindable var trainer = trainer
        Explanation(text: """
        Check everything, then start the training. You can stop it at any time with Stop: what is done is kept, and Continue goes on \
        from there, even days later. The pitch range is found from the gender; change it only if the speaker's voice is unusually low or high.
        """)
        Text("Summary:").font(.headline)
        Text(trainer.summary.joined(separator: "\n"))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 6))
        Form {
            Stepper(value: Binding(get: { trainer.draft.f0Min }, set: { trainer.draft.f0Min = $0; trainer.draft.f0Touched = true }), in: 40...200, step: 5) {
                Text("Lowest Pitch: \(Int(trainer.draft.f0Min)) Hz")
            }
            Stepper(value: Binding(get: { trainer.draft.f0Max }, set: { trainer.draft.f0Max = $0; trainer.draft.f0Touched = true }), in: 200...700, step: 10) {
                Text("Highest Pitch: \(Int(trainer.draft.f0Max)) Hz")
            }
            Toggle("Keep the Mac awake while training", isOn: $trainer.draft.awake)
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
                Text("\(job.settings.voiceName): \(TrainerModel.name(job.settings.language)), \(TrainerModel.name(job.settings.quality)) voice")
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                Explanation(text: """
                The progress of the training. The status below is updated as it goes; the stage is also spoken when it changes. You can use \
                the rest of Fasih meanwhile, and come back here to follow it.
                """)
                Text("Status:").font(.headline)
                TimelineView(.periodic(from: .now, by: 2)) { _ in
                    Text(trainer.statusLines(job).joined(separator: "\n"))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 6))
                }
                ProgressView(value: s.progress)
                    .accessibilityLabel(Text("Training"))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                }
                actions(job, s)
            }
            .padding(20)
            .confirmationDialog("Stop the training? What is done is kept; Continue goes on from there.", isPresented: $confirmStop) {
                Button("Stop", role: .destructive) { trainer.stop(id) }
            }
            .confirmationDialog("Submit as an Official Voice", isPresented: $confirmSubmit) {
                Button("Open the Page") { submit(job) }
            } message: {
                Text(submitMessage(s))
            }
            .sheet(isPresented: $showLog) { LogSheet(url: job.logURL) }
        } else {
            Button("Back to the Start") { trainer.page = .start }.padding(20)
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
                    Button("Listen to the Sample") { listen(job) }
                        .disabled(!FileManager.default.fileExists(atPath: job.sampleURL.path))
                    Button("Install the Voice") { install(job) }
                        .keyboardShortcut(.defaultAction)
                    Button("Submit as an Official Voice…") { confirmSubmit = true }
                } else {
                    Button("Continue") { trainer.run(job) }
                        .keyboardShortcut(.defaultAction)
                }
            }
            HStack {
                Button("Show the Log") { showLog = true }
                if !trainer.isRunning(job.id) {
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([job.packURL ?? job.folder])
                    }
                }
                Spacer()
                Button("Back to the Start") { trainer.page = .start }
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
                    trainer.message = String(localized: "Another voice named \(c.pack.name) is already on this device. Delete it first, or rename this voice.")
                    return
                }
                try await store.install(file: c, quality: model.settings.engineQuality)
                trainer.message = String(localized: "\(c.pack.displayName) is installed: it is in Voices, ready to use.")
            } catch let problem as VoicePackFile.Problem {
                trainer.message = problem.message
            } catch {
                trainer.message = error.localizedDescription
            }
        }
    }

    private func submitMessage(_ s: TrainingJob.Status) -> String {
        let big = Double(s.packSize) / 1e6 > 24
            ? "\n" + String(localized: "The pack is larger than GitHub accepts (25 MB): upload it to iCloud Drive, Google Drive, Dropbox or similar and paste its link instead.")
            : ""
        return String(localized: """
        Your browser opens a new report on Fasih's GitHub page, with the voice's details already written. Then:
        1. Sign in to GitHub (a free account) if asked.
        2. Attach the voice pack (\(s.pack)) and sample.wav by dragging them into the text box or with "Paste, drop, or click to add files". \
        The folder with both files opens too.\(big)
        3. Tick the box saying you have the right to share the recordings, and submit.

        The text is also copied to the clipboard, in case you prefer to send it another way.
        """)
    }

    /// submit_dialog: the details copied, the report opened in the browser, the pack shown in the Finder.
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
            HStack { Spacer(); Button("Close") { dismiss() }.keyboardShortcut(.cancelAction) }
        }
        .padding(16)
        .frame(minWidth: 600, minHeight: 420)
    }
}
#endif
