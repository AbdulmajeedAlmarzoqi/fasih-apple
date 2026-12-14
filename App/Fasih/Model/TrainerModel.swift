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
    var message: String?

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
    var anyRunning: Bool { !runs.isEmpty }

    // ------------------------------------------------------------ a new voice

    func newVoice() {
        for u in draft.sources { u.stopAccessingSecurityScopedResource() }
        draft = Draft()
        page = .step(2)
    }

    /// The recordings chosen (folders, zips, files): looked at in the background (corpus_scan).
    func choose(_ urls: [URL]) {
        for u in urls where u.startAccessingSecurityScopedResource() { draft.sources.append(u) }
        rescan()
    }

    func clearRecordings() {
        for u in draft.sources { u.stopAccessingSecurityScopedResource() }
        draft.sources = []
        draft.scan = nil
        draft.scanError = nil
    }

    func rescan() {
        let paths = draft.sources
        guard !paths.isEmpty else { draft.scan = nil; return }
        draft.scanning = true
        draft.scanError = nil
        draft.scanStage = String(localized: "Looking at the recordings…")
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Result<CorpusScan, Error> in
                Result {
                    try CorpusScan.scan(paths, extractTo: TrainingJob.unpackFolder, progress: { stage, a, b in
                        let text: String
                        switch stage {
                        case "unzip": text = String(localized: "Unpacking the zip file")
                        case "read": text = String(localized: "Reading the text files")
                        default: text = String(localized: "Measuring the recordings")
                        }
                        Task { @MainActor in self.draft.scanStage = "\(text): \(a) / \(b)" }
                    })
                }
            }.value
            draft.scanning = false
            switch result {
            case .success(let s): draft.scan = s
            case .failure(let e): draft.scanError = String(localized: "The recordings could not be read: \(e.localizedDescription)")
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
        var lines = [String(localized: "Recordings found: \(sc.audio)")]
        let hows: [CorpusScan.Method: String] = [.table: String(localized: "a table of names and texts"), .json: String(localized: "a JSON file"),
                                                 .sidecar: String(localized: "a text file next to each recording"),
                                                 .lines: String(localized: "a list of sentences in the order of the numbered recordings")]
        if !sc.items.isEmpty {
            let file = sc.transcript.map { " (\($0.lastPathComponent))" } ?? ""
            lines.append(String(localized: "Recordings with their text: \(sc.items.count), found through \(hows[sc.method] ?? "")\(file)"))
            let hours = String(format: "%.1f", sc.seconds / 3600)
            lines.append(sc.estimated || sc.unknownLength > 0
                         ? String(localized: "Length: about \(hours) hours (measured exactly during the training)")
                         : String(localized: "Length: \(hours) hours"))
            let need = draft.quality == .compact ? 2 : 5
            if sc.seconds / 3600 < Double(need) && sc.unknownLength == 0 {
                lines.append(draft.quality == .compact
                             ? String(localized: "Warning: a compact voice needs at least 2 hours; with less, it can sound unclear.")
                             : String(localized: "Warning: a premium voice needs at least 5 hours; with less, it can sound unclear."))
            }
            lines.append(String(localized: "First recording: \(sc.items[0].audio.lastPathComponent)\nIts text: \(String(sc.items[0].text.prefix(200)))"))
        } else {
            lines.append(String(localized: "No texts were found for the recordings. Add the text file (for example metadata.csv) or the folder that holds it."))
        }
        if let f = sc.unmatchedAudio.first {
            lines.append(String(localized: "Recordings without a text (left out): \(sc.unmatchedAudio.count), for example \(f.lastPathComponent)"))
        }
        if sc.unmatchedText > 0 { lines.append(String(localized: "Lines of text without a recording (left out): \(sc.unmatchedText)")) }
        if sc.arabic && [.english, .french].contains(draft.language) {
            lines.append(String(localized: "Warning: the texts are in Arabic but the language chosen is \(Self.name(draft.language))."))
        }
        if let d = sc.diacritized, [.arabic, .arabicEnglish].contains(draft.language) {
            lines.append(String(localized: "Diacritized Arabic words: \(Int((100 * d).rounded()))%"))
        }
        if sc.latin && draft.language == .arabic {
            lines.append(String(localized: "Some texts contain Latin letters: for Arabic voices that also read English, choose the bilingual language."))
        }
        return lines
    }

    static func name(_ l: TrainingLanguage) -> String {
        switch l {
        case .arabic: String(localized: "Arabic")
        case .english: String(localized: "English")
        case .french: String(localized: "French")
        case .arabicEnglish: String(localized: "Arabic and English (one bilingual voice)")
        }
    }

    static func name(_ q: Trainer.Quality) -> String { q == .premium ? String(localized: "premium") : String(localized: "compact") }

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
    func problem(leaving step: Int) -> String? {
        switch step {
        case 3:
            if draft.scanning { return String(localized: "Wait until the recordings have been checked.") }
            if draft.scan?.items.isEmpty ?? true {
                return String(localized: "Choose the recordings first: a folder, a zip file, or the audio files with their text file.")
            }
        case 4:
            let name = draft.name.trimmingCharacters(in: .whitespaces)
            if name.range(of: #"^[A-Za-z][A-Za-z0-9 _-]{1,30}$"#, options: .regularExpression) == nil {
                return String(localized: "Write the voice's name in Latin letters (2 to 31 letters, digits, spaces or hyphens), for example Bassam.")
            }
            if jobs.contains(where: { $0.settings.name.lowercased() == name.lowercased() && $0.settings.quality == draft.quality && status($0.id).state != .done }) {
                return String(localized: "A voice named \(name) is already being trained. Continue it from the first step, or choose another name.")
            }
            if draft.official {
                var missing: [String] = []
                if draft.source.trimmingCharacters(in: .whitespaces).isEmpty { missing.append(String(localized: "where the recordings come from")) }
                if draft.author.trimmingCharacters(in: .whitespaces).isEmpty { missing.append(String(localized: "your name")) }
                if draft.descriptionEn.trimmingCharacters(in: .whitespaces).isEmpty { missing.append(String(localized: "the English description")) }
                if draft.license.trimmingCharacters(in: .whitespaces).isEmpty { missing.append(String(localized: "the licence")) }
                if !missing.isEmpty {
                    return String(localized: "To submit the voice as an official Fasih voice, also fill in: \(missing.joined(separator: ", ")).")
                }
            }
        default: break
        }
        return nil
    }

    /// The summary of step 5.
    var summary: [String] {
        let d = draft, hours = (d.scan?.seconds ?? 0) / 3600
        var lines = [
            String(localized: "Voice: \(d.name.trimmingCharacters(in: .whitespaces))\(d.nameAr.isEmpty ? "" : " (\(d.nameAr))")"),
            String(localized: "Language: \(Self.name(d.language))"),
            String(localized: "Quality: \(Self.name(d.quality))"),
            String(localized: "Speaker: \(d.gender == .male ? String(localized: "male") : String(localized: "female"))"),
            String(localized: "Recordings: \(d.scan?.items.count ?? 0), \(String(format: "%.1f", hours)) hours"),
        ]
        if needsDiacritizing && d.diacritize { lines.append(String(localized: "Texts without harakat are diacritized first (Rawi + Barq).")) }
        lines.append(String(localized: "Sample sentence: \(d.sample.trimmingCharacters(in: .whitespacesAndNewlines))"))
        if d.official {
            lines.append(String(localized: "To be submitted as an official voice. Made by \(d.author); source: \(d.source); licence: \(d.license)."))
        }
        let est = TrainingJob.estimate(hours: hours, quality: d.quality)
        lines.append(String(localized: "Rough estimate of the training time on this Mac (\(ProcessInfo.processInfo.activeProcessorCount) processor cores): \(Self.duration(est)). The real time is shown as the training goes."))
        return lines
    }

    /// _fmt_duration
    static func duration(_ seconds: Double) -> String {
        let s = Int(seconds), h = s / 3600, m = (s % 3600) / 60
        if h > 0 { return String(localized: "\(h) h \(String(format: "%02d", m)) min") }
        if m > 0 { return String(localized: "\(m) min") }
        return String(localized: "less than a minute")
    }

    /// onStart: the texts prepared (and diacritized where asked), the job written, the training started.
    func start() {
        let d = draft
        guard let scan = d.scan else { return }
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
        draft.preparing = String(localized: "Preparing the texts…")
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
                message = String(localized: "The training could not be started.") + "\n" + e.localizedDescription
            }
        }
    }

    // ------------------------------------------------------------ trainings

    func run(_ job: TrainingJob) {
        guard runs[job.id] == nil else { return }
        if !runs.isEmpty {
            message = String(localized: "Another voice is being trained. Wait until it has finished, or stop it, and continue this one then.")
            return
        }
        let r = TrainingRun(job)
        runs[job.id] = r
        var lastStage = statuses[job.id]?.stage
        r.onStatus = { [weak self] s in
            Task { @MainActor in
                guard let self else { return }
                self.statuses[job.id] = s
                if s.stage != lastStage, s.state == .running, !s.stage.isEmpty {
                    lastStage = s.stage
                    AccessibilityNotification.Announcement(Self.stageName(s.stage)).post()
                }
            }
        }
        Task.detached(priority: .userInitiated) { [weak self] in
            r.run()
            await MainActor.run {
                guard let self else { return }
                self.runs[job.id] = nil
                self.statuses[job.id] = job.status
                self.finished(job)
            }
        }
    }

    func stop(_ id: String) {
        runs[id]?.stop()
        AccessibilityNotification.Announcement(String(localized: "Stopping…")).post()
    }

    private func finished(_ job: TrainingJob) {
        let s = job.status
        let text: String
        switch s.state {
        case .done: text = String(localized: "The voice \(job.settings.voiceName) is ready.")
        case .failed: text = String(localized: "The training of \(job.settings.voiceName) failed.")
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
        case "prepare": String(localized: "preparing the recordings")
        case "labels": String(localized: "reading the texts (labels)")
        case "features": String(localized: "measuring pitch and spectrum")
        case "alignment": String(localized: "aligning the texts with the recordings")
        case "train1": String(localized: "training the models, first round")
        case "train2": String(localized: "training the models, second round")
        case "refine": String(localized: "refining duration and pitch")
        case "write": String(localized: "writing the voice and its quality settings")
        case "pack": String(localized: "packing the voice and recording its sample")
        case "units": String(localized: "building the unit database")
        case "marks": String(localized: "pitch marks")
        case "models": String(localized: "duration, pitch and spectrum models")
        case "audio": String(localized: "compressing the audio (Opus)")
        case "prune": String(localized: "removing the units the voice never uses")
        default: String(localized: "starting")
        }
    }

    /// A training's line in the list: "name (language, quality): state".
    func line(_ j: TrainingJob) -> String {
        let s = status(j.id)
        var state: String
        switch s.state {
        case .new: state = String(localized: "not started")
        case .running: state = String(localized: "training") + " \(Int(100 * s.progress))%"
        case .stopped: state = String(localized: "stopped")
        case .interrupted: state = String(localized: "interrupted")
        case .failed: state = String(localized: "failed")
        case .done: state = String(localized: "ready")
        }
        return "\(j.settings.name) (\(Self.name(j.settings.language)), \(Self.name(j.settings.quality))): \(state)"
    }

    /// The training's status text (the original's status box).
    func statusLines(_ j: TrainingJob) -> [String] {
        let s = status(j.id)
        switch s.state {
        case .running, .new:
            var lines = [String(localized: "Stage \(max(1, s.stageNumber)) of \(max(1, s.stageCount)): \(Self.stageName(s.stage))\(s.detail.isEmpty ? "" : " (\(s.detail))")"),
                         String(localized: "Done: \(Int(100 * s.progress))%"),
                         String(localized: "Time so far: \(Self.duration(s.elapsed))")]
            if let eta = s.eta { lines.append(String(localized: "Time left: about \(Self.duration(eta))")) }
            else { lines.append(String(localized: "Time left: being estimated…")) }
            if runs[j.id]?.stopping == true { lines.append(String(localized: "Stopping…")) }
            return lines
        case .done:
            var lines = [String(localized: "The voice is ready: \(s.pack) (\(String(format: "%.1f", Double(s.packSize) / 1e6)) MB)."),
                         String(localized: "Install it to use it in Fasih, keep the file, or submit it as an official voice.")]
            if s.sampleFailed { lines.append(String(localized: "The sample could not be recorded; the log says why.")) }
            lines.append(used(s))
            return lines
        case .failed:
            return [String(localized: "The training failed: \(s.error)"),
                    String(localized: "Continue tries again from where it stopped. Show the log for the details.")]
        case .stopped, .interrupted:
            return [String(localized: "The training is stopped at stage \(max(1, s.stageNumber)) of \(max(1, s.stageCount)) (\(Int(100 * s.progress))% done). Continue goes on from there.")]
        }
    }

    private func used(_ s: TrainingJob.Status) -> String {
        let skipped = s.skipped > 0 ? String(localized: "; left out: \(s.skipped) (see the log)") : ""
        return String(localized: "Recordings used: \(s.recordings), \(String(format: "%.2f", s.hours)) hours\(skipped)")
    }
}
#endif
