#if os(macOS)
import AppKit
import FasihKit
import FasihTrainer
import SwiftUI

/// The voice trainer's state in the app: the trainings on this Mac and the one running, its status as it goes,
/// and a new voice being set up (the original trainer's dialog and its background monitor).
@MainActor @Observable
final class TrainerModel {
    private(set) var jobs: [TrainingJob] = []
    private(set) var statuses: [String: TrainingJob.Status] = [:]
    private var runs: [String: TrainingRun] = [:]
    /// The draft of a new voice (the wizard's pages 2 to 5).
    var draft = Draft()
    /// The page shown: the start, a step of a new voice, or a training.
    var page: Page = .start
    /// An alert: what happened, and a short explanation.
    var notice: Notice?
    /// The scan started last: the result of an earlier one, for other recordings, is dropped (2.2, T-03).
    private var scanGeneration = 0
    /// The window the trainer is shown in: a new stage is said only while it is in front, as upstream's trainer says it.
    let progressWindow = ProgressWindow()

    struct Notice: Equatable {
        var title: String
        var message = ""
    }

    enum Page: Equatable { case start, step(Int), job(String) }

    struct Draft {
        var language: TrainingLanguage = .arabic
        var quality: Trainer.Quality = .compact
        var gender: Trainer.Gender = .male
        var sources: [URL] = []
        var scan: CorpusScan?
        var scanning = false
        var scanStage = ""
        var scanError: String?
        var diacritize = true
        var name = "", nameAr = "", author = UserDefaults.standard.string(forKey: "trainerAuthor") ?? ""
        var descriptionEn = "", descriptionAr = "", source = "", license = ""
        var sample = "", sampleTouched = false
        var official = false
        var f0Min = 60.0, f0Max = 300.0, f0Touched = false
        var awake = UserDefaults.standard.object(forKey: "trainerAwake") as? Bool ?? true
        var preparing: String?
    }

    init() { reload() }

    func reload() {
        jobs = TrainingJob.all()
        for j in jobs where runs[j.id] == nil { statuses[j.id] = j.status }
    }

    func job(_ id: String) -> TrainingJob? { jobs.first { $0.id == id } }
    func status(_ id: String) -> TrainingJob.Status { statuses[id] ?? TrainingJob.Status() }
    func isRunning(_ id: String) -> Bool { runs[id] != nil }

    // ------------------------------------------------------------ a new voice

    func newVoice() {
        clearRecordings()
        draft = Draft()
        page = .step(2)
    }

    /// The recordings chosen (folders, zips, files): looked at in the background (corpus_scan).
    func choose(_ urls: [URL]) {
        for u in urls where u.startAccessingSecurityScopedResource() { draft.sources.append(u) }
        rescan()
    }

    func clearRecordings() {
        scanGeneration += 1
        draft.scanning = false
        for u in draft.sources { u.stopAccessingSecurityScopedResource() }
        draft.sources = []
        draft.scan = nil
        draft.scanError = nil
    }

    func rescan() {
        let paths = draft.sources
        guard !paths.isEmpty else { draft.scan = nil; return }
        draft.scanning = true
        draft.scan = nil
        draft.scanError = nil
        draft.scanStage = String(localized: "Checking Recordings…")
        scanGeneration += 1
        let generation = scanGeneration
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Result<CorpusScan, Error> in
                Result {
                    try CorpusScan.scan(paths, extractTo: TrainingJob.unpackFolder, progress: { stage, a, b in
                        let text: String
                        switch stage {
                        case "unzip": text = String(localized: "Unpacking")
                        case "read": text = String(localized: "Reading Transcripts")
                        default: text = String(localized: "Measuring Recordings")
                        }
                        Task { @MainActor in
                            guard self.scanGeneration == generation, self.draft.scanning else { return }
                            self.draft.scanStage = "\(text) \(a)/\(b)"
                        }
                    })
                }
            }.value
            guard generation == scanGeneration else { return }
            draft.scanning = false
            switch result {
            case .success(let s): draft.scan = s
            case .failure(let e): draft.scanError = String(localized: "Couldn’t read the recordings. \(e.localizedDescription)")
            }
            AccessibilityNotification.Announcement(scanSummary.first ?? "").post()
        }
    }

    var needsDiacritizing: Bool {
        guard let d = draft.scan?.diacritized, [.arabic, .arabicEnglish].contains(draft.language) else { return false }
        return Int((100 * d).rounded()) < 90
    }

    /// What the trainer found (the original's scan report).
    var scanSummary: [String] {
        if let e = draft.scanError { return [e] }
        guard let sc = draft.scan else { return [] }
        var lines = [String(localized: "Recordings: \(sc.audio)")]
        let hows: [CorpusScan.Method: String] = [.table: String(localized: "table"), .json: String(localized: "JSON file"),
                                                 .sidecar: String(localized: "text file per recording"),
                                                 .lines: String(localized: "sentence list")]
        if !sc.items.isEmpty {
            let source = sc.transcript.map { "\(hows[sc.method] ?? ""): \($0.lastPathComponent)" } ?? (hows[sc.method] ?? "")
            lines.append(String(localized: "With Transcripts: \(sc.items.count) (\(source))"))
            let hours = String(format: "%.1f", sc.seconds / 3600)
            // 2.2 (T-10): a length that could not be measured is unknown, not 0.0 hours
            lines.append(sc.seconds <= 0 ? String(localized: "Duration: Unknown")
                         : sc.estimated || sc.unknownLength > 0 ? String(localized: "Duration: About \(hours) hours")
                         : String(localized: "Duration: \(hours) hours"))
            let need = draft.quality == .compact ? 2 : 5
            if sc.seconds / 3600 < Double(need) && sc.unknownLength == 0 {
                lines.append(draft.quality == .compact
                             ? String(localized: "Compact voices need at least 2 hours of recordings to sound clear.")
                             : String(localized: "Premium voices need at least 5 hours of recordings to sound clear."))
            }
            lines.append(String(localized: "First Recording: \(sc.items[0].audio.lastPathComponent) — \(String(sc.items[0].text.prefix(200)))"))
        } else {
            lines.append(String(localized: "No transcripts found. Add the transcript file, such as metadata.csv, or its folder."))
        }
        if let f = sc.unmatchedAudio.first {
            lines.append(String(localized: "Skipped, No Transcript: \(sc.unmatchedAudio.count), such as \(f.lastPathComponent)"))
        }
        if sc.unmatchedText > 0 { lines.append(String(localized: "Skipped, No Recording: \(sc.unmatchedText) lines")) }
        if sc.arabic && ![.arabic, .arabicEnglish].contains(draft.language) {
            lines.append(String(localized: "The transcripts are in Arabic, but \(Self.name(draft.language)) is selected."))
        }
        if let d = sc.diacritized, [.arabic, .arabicEnglish].contains(draft.language) {
            lines.append(String(localized: "Diacritized Words: \(Int((100 * d).rounded()))%"))
        }
        if sc.latin && draft.language == .arabic {
            lines.append(String(localized: "Some transcripts contain Latin letters. For a voice that also reads English, choose Arabic and English."))
        }
        return lines
    }

    static func name(_ l: TrainingLanguage) -> String {
        switch l {
        case .arabic: String(localized: "Arabic")
        case .english: String(localized: "English")
        case .french: String(localized: "French")
        case .arabicEnglish: String(localized: "Arabic and English")
        // 2.2: languages Fasih reads with a language pack, named as the system names them
        case .german, .norwegian, .turkish: VoiceStore.languageDisplayName(l.rawValue)
        }
    }

    /// A language whose pack must be downloaded before a voice can be trained in it (2.2: German, Norwegian, Turkish).
    func needsLanguagePack(_ l: TrainingLanguage) -> Bool { l.needsLanguagePack && !LanguagePacks.isInstalled(l.rawValue) }

    /// The notice when a language's pack is missing: training a voice in it needs it (the original refuses at Start).
    static func languageRequired(_ l: TrainingLanguage) -> Notice {
        Notice(title: String(localized: "\(name(l)) Language Required"),
               message: String(localized: "Download the \(name(l)) language to train a voice in it."))
    }

    static func name(_ q: Trainer.Quality) -> String { q == .premium ? String(localized: "Premium") : String(localized: "Compact") }

    /// The sample sentence follows the names until it is changed.
    func namesChanged() {
        if !draft.sampleTouched { draft.sample = TrainingJob.sampleText(draft.language, name: draft.name, nameAr: draft.nameAr) }
    }

    /// The pitch range from the gender, until it is changed.
    func genderChanged() {
        if !draft.f0Touched {
            let (lo, hi) = Trainer.pitchRange(draft.gender)
            draft.f0Min = lo; draft.f0Max = hi
        }
    }

    /// Why the step cannot be left yet, or nil (the original's checks on Next).
    func problem(leaving step: Int) -> Notice? {
        switch step {
        case 2:
            if needsLanguagePack(draft.language) { return Self.languageRequired(draft.language) }
        case 3:
            if draft.scanning { return Notice(title: String(localized: "Checking Recordings"), message: String(localized: "Wait until the check finishes.")) }
            if draft.scan?.items.isEmpty ?? true {
                return Notice(title: String(localized: "No Recordings"), message: String(localized: "Choose a folder, a zip file, or audio files with a transcript."))
            }
        case 4:
            let name = draft.name.trimmingCharacters(in: .whitespaces)
            if name.range(of: #"^[A-Za-z][A-Za-z0-9 _-]{1,30}$"#, options: .regularExpression) == nil {
                return Notice(title: String(localized: "Invalid Name"),
                              message: String(localized: "Use 2 to 31 Latin letters, digits, spaces, or hyphens."))
            }
            if jobs.contains(where: { $0.settings.name.lowercased() == name.lowercased() && $0.settings.quality == draft.quality && status($0.id).state != .done }) {
                return Notice(title: String(localized: "Name in Use"),
                              message: String(localized: "A voice named “\(name)” is already in training. Choose another name."))
            }
            if draft.official {
                var missing: [String] = []
                if draft.author.trimmingCharacters(in: .whitespaces).isEmpty { missing.append(String(localized: "Creator")) }
                if draft.descriptionEn.trimmingCharacters(in: .whitespaces).isEmpty { missing.append(String(localized: "English Description")) }
                if draft.source.trimmingCharacters(in: .whitespaces).isEmpty { missing.append(String(localized: "Recording Source")) }
                if draft.license.trimmingCharacters(in: .whitespaces).isEmpty { missing.append(String(localized: "License")) }
                if !missing.isEmpty {
                    return Notice(title: String(localized: "Missing Details"),
                                  message: String(localized: "To submit this voice, enter: \(missing.formatted(.list(type: .and)))."))
                }
            }
        default: break
        }
        return nil
    }

    /// The summary of step 5.
    var summary: [String] {
        let d = draft, hours = (d.scan?.seconds ?? 0) / 3600
        let name = d.name.trimmingCharacters(in: .whitespaces)
        var lines = [
            String(localized: "Name: \(d.nameAr.isEmpty ? name : "\(name) (\(d.nameAr))")"),
            String(localized: "Language: \(Self.name(d.language))"),
            String(localized: "Quality: \(Self.name(d.quality))"),
            String(localized: "Speaker: \(d.gender == .male ? String(localized: "Male") : String(localized: "Female"))"),
            hours > 0 ? String(localized: "Recordings: \(d.scan?.items.count ?? 0) (\(String(format: "%.1f", hours)) hours)")
                      : String(localized: "Recordings: \(d.scan?.items.count ?? 0) (duration unknown)"),
        ]
        if needsDiacritizing && d.diacritize { lines.append(String(localized: "Diacritization: Rawi + Barq")) }
        lines.append(String(localized: "Sample: \(d.sample.trimmingCharacters(in: .whitespacesAndNewlines))"))
        if d.official { lines.append(String(localized: "Submission: Official Voice")) }
        let est = TrainingJob.estimate(hours: hours, quality: d.quality)
        lines.append(String(localized: "Estimated Time: About \(Self.duration(est))"))
        return lines
    }

    /// _fmt_duration
    static func duration(_ seconds: Double) -> String {
        let s = Int(seconds), h = s / 3600, m = (s % 3600) / 60
        if h > 0 { return String(localized: "\(h) hr \(m) min") }
        if m > 0 { return String(localized: "\(m) min") }
        return String(localized: "1 min")
    }

    /// onStart: the texts prepared (and diacritized where asked), the job written, the training started.
    func start() {
        let d = draft
        guard !d.scanning, d.preparing == nil, let scan = d.scan else { return }
        // 2.2: German, Norwegian and Turkish need their language pack
        guard !needsLanguagePack(d.language) else {
            notice = Self.languageRequired(d.language)
            return
        }
        // 2.2 (T-10): an inverted pitch range is refused at Start too
        guard d.f0Min < d.f0Max else {
            notice = Notice(title: String(localized: "Invalid Pitch Range"),
                            message: String(localized: "The lowest pitch must be lower than the highest."))
            return
        }
        UserDefaults.standard.set(d.author, forKey: "trainerAuthor")
        UserDefaults.standard.set(d.awake, forKey: "trainerAwake")
        var s = TrainingJob.Settings()
        s.name = d.name.trimmingCharacters(in: .whitespaces)
        s.nameAr = d.nameAr.trimmingCharacters(in: .whitespaces)
        s.language = d.language; s.quality = d.quality; s.gender = d.gender
        s.author = d.author.trimmingCharacters(in: .whitespaces)
        s.description = d.descriptionEn.trimmingCharacters(in: .whitespacesAndNewlines)
        s.descriptionAr = d.descriptionAr.trimmingCharacters(in: .whitespacesAndNewlines)
        s.source = d.source.trimmingCharacters(in: .whitespacesAndNewlines)
        s.license = d.license.trimmingCharacters(in: .whitespaces)
        s.officialRequest = d.official
        s.f0Min = d.f0Min; s.f0Max = d.f0Max
        s.sampleSource = d.sample.trimmingCharacters(in: .whitespacesAndNewlines)
        s.awake = d.awake
        s.diacritize = needsDiacritizing && d.diacritize
        s.fasihVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let sources = d.sources
        draft.preparing = String(localized: "Preparing Transcripts…")
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Result<TrainingJob, Error> in
                Result {
                    let rows = try Recordings.rows(scan, language: s.language, diacritize: s.diacritize)
                    return try TrainingJob.create(s, rows: rows, sources: sources)
                }
            }.value
            draft.preparing = nil
            switch result {
            case .success(let job):
                reload()
                page = .job(job.id)
                run(job)
                AccessibilityNotification.Announcement(String(localized: "Training started")).post()
            case .failure(let e):
                notice = Notice(title: String(localized: "Couldn’t Start Training"), message: e.localizedDescription)
            }
        }
    }

    // ------------------------------------------------------------ trainings

    func run(_ job: TrainingJob) {
        guard runs[job.id] == nil else { return }
        if !runs.isEmpty {
            notice = Notice(title: String(localized: "Another Voice Is Training"),
                            message: String(localized: "Wait for it to finish, or stop it, then resume this voice."))
            return
        }
        let r = TrainingRun(job)
        runs[job.id] = r
        var lastStage = statuses[job.id]?.stage
        r.onStatus = { [weak self, weak r] s in
            Task { @MainActor in
                guard let self, let r, self.runs[job.id] === r else { return }
                self.statuses[job.id] = s
                if s.stage != lastStage, s.state == .running, !s.stage.isEmpty {
                    lastStage = s.stage
                    // only while the trainer is in front (upstream: `IsActive()`), so a training of hours does not
                    // interrupt work in another app or window; its end is said wherever you are
                    if self.progressWindow.isInFront {
                        AccessibilityNotification.Announcement(Self.stageName(s.stage)).post()
                    }
                }
            }
        }
        Task.detached(priority: .userInitiated) { [weak self] in
            r.run()
            let model = self
            await model?.runEnded(job)
        }
    }

    /// A run has returned (done, failed or stopped): its final status, then what follows.
    private func runEnded(_ job: TrainingJob) {
        runs[job.id] = nil
        statuses[job.id] = job.status
        finished(job)
    }

    func stop(_ id: String) {
        runs[id]?.stop()
        AccessibilityNotification.Announcement(String(localized: "Stopping…")).post()
    }

    private func finished(_ job: TrainingJob) {
        let s = job.status
        let text: String
        switch s.state {
        case .done: text = String(localized: "“\(job.settings.voiceName)” is ready.")
        case .failed: text = String(localized: "Training failed for “\(job.settings.voiceName)”.")
        default: return
        }
        AccessibilityNotification.Announcement(text).post()
        if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
    }

    func delete(_ id: String) {
        guard let j = job(id), runs[id] == nil else { return }
        try? j.delete()
        statuses[id] = nil
        reload()
        page = .start
    }

    static func stageName(_ key: String) -> String {
        switch key {
        case "prepare": String(localized: "Preparing Recordings")
        case "labels": String(localized: "Reading Transcripts")
        case "features": String(localized: "Analyzing Pitch and Spectrum")
        case "alignment": String(localized: "Aligning Transcripts")
        case "train1": String(localized: "Training Models, Pass 1")
        case "train2": String(localized: "Training Models, Pass 2")
        case "refine": String(localized: "Refining Duration and Pitch")
        case "write": String(localized: "Writing Voice")
        case "pack": String(localized: "Packaging Voice")
        case "units": String(localized: "Building Unit Database")
        case "marks": String(localized: "Finding Pitch Marks")
        case "models": String(localized: "Training Models")
        case "audio": String(localized: "Compressing Audio")
        case "prune": String(localized: "Removing Unused Units")
        default: String(localized: "Starting")
        }
    }

    /// A training's line in the list: "Name — Language, Quality — State".
    func line(_ j: TrainingJob) -> String {
        let s = status(j.id)
        let state: String
        switch s.state {
        case .new: state = String(localized: "Not Started")
        case .running: state = String(localized: "Training, \(Int(100 * s.progress))%")
        case .stopped, .interrupted: state = String(localized: "Stopped")
        case .failed: state = String(localized: "Failed")
        case .done: state = String(localized: "Ready")
        }
        return "\(j.settings.name) — \(Self.name(j.settings.language)), \(Self.name(j.settings.quality)) — \(state)"
    }

    /// The training's status text (the original's status box).
    func statusLines(_ j: TrainingJob) -> [String] {
        let s = status(j.id)
        switch s.state {
        case .running, .new:
            var lines = [String(localized: "Stage \(max(1, s.stageNumber)) of \(max(1, s.stageCount)): \(Self.stageName(s.stage))\(s.detail.isEmpty ? "" : " (\(s.detail))")"),
                         String(localized: "\(Int(100 * s.progress))% complete"),
                         String(localized: "Elapsed: \(Self.duration(s.elapsed))")]
            if let eta = s.eta { lines.append(String(localized: "About \(Self.duration(eta)) remaining")) }
            else { lines.append(String(localized: "Estimating time remaining…")) }
            if runs[j.id]?.stopping == true { lines.append(String(localized: "Stopping…")) }
            return lines
        case .done:
            var lines = [String(localized: "Voice Pack: \(s.pack) (\(String(format: "%.1f", Double(s.packSize) / 1e6)) MB)")]
            if s.sampleFailed { lines.append(String(localized: "Couldn’t create the sample. See the log for details.")) }
            lines.append(used(s))
            return lines
        case .failed:
            if s.error == TrainingRun.SampleError.noSound.errorDescription {
                return [String(localized: "The voice was built, but it makes no sound."),
                        String(localized: "Its voice pack is kept. See the log for details.")]
            }
            // 2.23: the free space is checked before the recordings are prepared
            if let need = s.spaceNeeded, let free = s.spaceAvailable {
                let needed = ByteCountFormatter.string(fromByteCount: need, countStyle: .file)
                let available = ByteCountFormatter.string(fromByteCount: free, countStyle: .file)
                return [String(localized: "There isn’t enough storage."),
                        String(localized: "Training needs about \(needed), and \(available) is available. Free up storage, then resume.")]
            }
            return [String(localized: "Training failed. \(s.error)"),
                    String(localized: "Resume to try again. See the log for details.")]
        case .stopped, .interrupted:
            return [String(localized: "Stopped at stage \(max(1, s.stageNumber)) of \(max(1, s.stageCount)), \(Int(100 * s.progress))% complete.")]
        }
    }

    private func used(_ s: TrainingJob.Status) -> String {
        let hours = String(format: "%.2f", s.hours)
        return s.skipped > 0
            ? String(localized: "Recordings: \(s.recordings) (\(hours) hours), \(s.skipped) skipped")
            : String(localized: "Recordings: \(s.recordings) (\(hours) hours)")
    }
}
#endif
