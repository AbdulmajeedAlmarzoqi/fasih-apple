import FasihKit
import FasihText
import Foundation

/// A voice being trained, as the original trainer keeps it (addon_src/trainer/job.py and fasih_trainer.py): its
/// settings (job.json), its recordings (sources and corpus rows), its status (status.json) and log (log.txt) in a job
/// folder, and its training work in a work folder. The trainer's files live in the app's own container:
/// Application Support/Trainer/jobs/ID and Application Support/Trainer/work/ID.
public final class TrainingJob: @unchecked Sendable, Identifiable {
    public let id: String
    public let folder: URL
    public var settings: Settings

    /// What the user chose (the original's job.json).
    public struct Settings: Codable, Sendable, Equatable {
        public var name = ""
        public var nameAr = ""
        public var language: TrainingLanguage = .arabic
        public var quality: Trainer.Quality = .compact
        public var gender: Trainer.Gender = .male
        public var author = ""
        public var description = ""
        public var descriptionAr = ""
        public var source = ""
        public var license = ""
        public var officialRequest = false
        public var f0Min = 60.0
        public var f0Max = 300.0
        public var sampleSource = ""
        public var awake = true
        public var diacritize = false
        public var created = Date()
        public var fasihVersion = ""
        public var version = "1.0"
        public init() {}

        /// The name Fasih lists: "Name Premium" for a premium voice, so it can sit next to a compact one of the same name.
        public var voiceName: String { quality == .premium ? name + " Premium" : name }
    }

    /// Where the training stands (the original's status.json).
    public struct Status: Codable, Sendable, Equatable {
        public enum State: String, Codable, Sendable { case new, running, stopped, interrupted, failed, done }
        public var state: State = .new
        public var stage = ""
        public var stageNumber = 0
        public var stageCount = 0
        public var detail = ""
        public var progress = 0.0
        /// Seconds of training so far, over every run.
        public var elapsed = 0.0
        public var eta: Double?
        public var recordings = 0
        public var hours = 0.0
        public var skipped = 0
        public var error = ""
        public var pack = ""
        public var packSize = 0
        public var sampleFailed = false
        /// 2.23: a training that stopped before its recordings were prepared, for want of space: the bytes it needs and
        /// the bytes free (nil otherwise).
        public var spaceNeeded: Int64?
        public var spaceAvailable: Int64?
        public var heartbeat = Date()
        public init() {}
    }

    init(id: String, folder: URL, settings: Settings) {
        self.id = id; self.folder = folder; self.settings = settings
    }

    // ------------------------------------------------------------ folders

    /// For tests: the folder to use instead of Application Support/Trainer.
    nonisolated(unsafe) public static var overrideHome: URL?

    /// Application Support/Trainer in the app's container.
    public static var home: URL {
        if let o = overrideHome { return o }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Trainer", isDirectory: true)
    }
    public static var jobsFolder: URL { home.appendingPathComponent("jobs", isDirectory: true) }
    public static var unpackFolder: URL { home.appendingPathComponent("unpacked", isDirectory: true) }

    /// The training work (recordings at 24 kHz, labels, features, models): large, and made again from the recordings,
    /// so kept out of backups.
    public var work: URL { Self.home.appendingPathComponent("work/\(id)", isDirectory: true) }
    public var root: TrainingRoot { TrainingRoot(work.appendingPathComponent(settings.quality.rawValue, isDirectory: true)) }
    var settingsURL: URL { folder.appendingPathComponent("job.json") }
    var statusURL: URL { folder.appendingPathComponent("status.json") }
    public var logURL: URL { folder.appendingPathComponent("log.txt") }
    var rowsURL: URL { folder.appendingPathComponent("corpus.tsv") }
    var sourcesURL: URL { folder.appendingPathComponent("sources.plist") }
    public var sampleURL: URL { folder.appendingPathComponent("sample.wav") }
    public var packURL: URL? {
        let s = status
        return s.pack.isEmpty ? nil : folder.appendingPathComponent(s.pack)
    }

    // ------------------------------------------------------------ the jobs

    /// Every job, the most recently changed first (list_jobs).
    public static func all() -> [TrainingJob] {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: jobsFolder.path)) ?? []
        return names.compactMap { n -> (TrainingJob, Date)? in
            let f = jobsFolder.appendingPathComponent(n, isDirectory: true)
            guard let d = try? Data(contentsOf: f.appendingPathComponent("job.json")),
                  let s = try? JSONDecoder().decode(Settings.self, from: d) else { return nil }
            let date = (try? f.appendingPathComponent("job.json").resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            return (TrainingJob(id: n, folder: f, settings: s), date)
        }.sorted { $0.1 > $1.1 }.map(\.0)
    }

    /// The start of a job's id from the voice's name (fasih_trainer.py): its Latin letters and digits, lowercase, a hyphen
    /// for each run of anything else. 2.23: at most 20 characters, and "voice" for a name with no Latin letters or digits,
    /// which gave an id starting with "-" (long names gave long, deep work paths).
    static func slug(_ name: String) -> String {
        let latin = name.unicodeScalars.map { c in
            c.isASCII && (c.properties.isAlphabetic || c.properties.numericType == .decimal) ? String(c).lowercased() : "-"
        }.joined()
        let short = String(latin.split(separator: "-").joined(separator: "-").prefix(20))
            .split(separator: "-").joined(separator: "-")
        return short.isEmpty ? "voice" : short
    }

    /// A new job: its id from the name, the quality and the time ("bassam-premium-20261214-101500").
    public static func create(_ settings: Settings, rows: [Recordings.Row], sources: [URL]) throws -> TrainingJob {
        let slug = slug(settings.name)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss"
        // 2.2 (T-09): unique even for two starts in the same second
        let base = "\(slug)-\(settings.quality.rawValue)-\(f.string(from: Date()))"
        let parent = jobsFolder
        try TrainingRoot.makeDirectory(parent)
        var n = 1
        while true {
            let id = n == 1 ? base : "\(base)-\(n)"
            let folder = parent.appendingPathComponent(id, isDirectory: true)
            do {
                // Reserve the name, rather than checking then opening another start's directory.
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            } catch CocoaError.fileWriteFileExists {
                n += 1
                continue
            }
            let job = TrainingJob(id: id, folder: folder, settings: settings)
            do {
                try job.saveRows(rows)
                job.saveSources(sources)
                try job.save(Status())
                // all() discovers jobs by job.json. Publish it only once the job can run.
                try job.saveSettings()
                return job
            } catch {
                try? FileManager.default.removeItem(at: folder)
                throw error
            }
        }
    }

    func saveSettings() throws {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(settings).write(to: settingsURL, options: .atomic)
    }

    /// corpus.tsv: id, recording and text per line, as the original's trainer writes it.
    func saveRows(_ rows: [Recordings.Row]) throws {
        try rows.map { "\($0.id)\t\($0.audio.path)\t\($0.text)\n" }.joined().write(to: rowsURL, atomically: true, encoding: .utf8)
    }

    func rows() throws -> [Recordings.Row] {
        try String(contentsOf: rowsURL, encoding: .utf8).split(separator: "\n").compactMap { line in
            let p = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard p.count == 3 else { return nil }
            return Recordings.Row(id: String(p[0]), audio: URL(fileURLWithPath: String(p[1])), text: String(p[2]))
        }
    }

    /// The folders and files the user chose, as security-scoped bookmarks: a training stopped before its recordings
    /// were prepared reads them again when it goes on, even after the app was quit.
    func saveSources(_ urls: [URL]) {
        let marks = urls.compactMap { try? $0.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) }
        try? PropertyListEncoder().encode(marks).write(to: sourcesURL, options: .atomic)
    }

    func openSources() -> [URL] {
        guard let d = try? Data(contentsOf: sourcesURL), let marks = try? PropertyListDecoder().decode([Data].self, from: d) else { return [] }
        return marks.compactMap { m -> URL? in
            var stale = false
            guard let u = try? URL(resolvingBookmarkData: m, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
            return u.startAccessingSecurityScopedResource() ? u : nil
        }
    }

    public var status: Status {
        guard let d = try? Data(contentsOf: statusURL), var s = try? JSONDecoder().decode(Status.self, from: d) else { return Status() }
        // a training that stopped telling how it goes was interrupted (the app quit, the Mac restarted)
        if s.state == .running && Date().timeIntervalSince(s.heartbeat) > 90 { s.state = .interrupted }
        return s
    }

    func save(_ s: Status) throws {
        try JSONEncoder().encode(s).write(to: statusURL, options: .atomic)
    }

    /// Deletes the job's files and its training work (not a copy of the voice kept elsewhere).
    public func delete() throws {
        try? FileManager.default.removeItem(at: work)
        try FileManager.default.removeItem(at: folder)
    }

    // ------------------------------------------------------------ the log

    private let logLock = NSLock()

    func log(_ line: String) {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let text = "\(f.string(from: Date())) \(line)\n"
        logLock.lock()
        defer { logLock.unlock() }
        if let h = try? FileHandle(forWritingTo: logURL) {
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: Data(text.utf8))
            try? h.close()
        } else {
            try? Data(text.utf8).write(to: logURL)
        }
    }

    // ------------------------------------------------------------ stages

    /// The stages of a training and their share of its time (the original's STAGES and weights, for this trainer's
    /// own timings): progress and the time left are measured on them.
    public static func stages(_ q: Trainer.Quality) -> [(key: String, weight: Double)] {
        switch q {
        case .compact:
            return [("prepare", 3), ("labels", 2), ("features", 30), ("alignment", 5), ("train1", 14), ("train2", 22), ("refine", 6), ("write", 12), ("pack", 6)]
        case .premium:
            return [("prepare", 4), ("labels", 2), ("features", 34), ("alignment", 6), ("units", 5), ("marks", 2), ("models", 16), ("audio", 6), ("prune", 8), ("pack", 17)]
        }
    }

    /// The fine stages the training functions report, in the stages above.
    static func group(_ fine: String, _ q: Trainer.Quality) -> String {
        switch fine {
        case "prepare", "labels", "features", "alignment", "units", "marks", "models", "audio", "prune": return fine
        case "stats 1", "trees 1": return "train1"
        case "context realign", "stats 2", "trees 2", "spectrum trees": return "train2"
        case "calibration", "duration", "pitch statistics", "pitch trees": return "refine"
        case "voice", "postfilter": return "write"
        default: return q == .premium && fine == "level" ? "pack" : fine
        }
    }

    /// A rough estimate of a training's time on this Mac, in seconds (the summary's estimate).
    public static func estimate(hours: Double, quality: Trainer.Quality) -> Double {
        // measured: about 60 s (compact) and 30 s (premium) per hour of recordings on 18 cores; doubled, as larger
        // corpora grow larger trees, and at least two minutes
        let perHour = quality == .compact ? 120.0 : 60.0
        let cores = Double(max(2, ProcessInfo.processInfo.activeProcessorCount))
        return max(120, hours * perHour * 18 / cores)
    }
}

/// Runs a training job: its stages one after another in the background, its status written as it goes; Stop
/// keeps what is done, and running the job again goes on from there.
public final class TrainingRun: @unchecked Sendable {
    public let job: TrainingJob
    private let stopFlag = Locked(false)
    private let statusLock = NSLock()
    private var current = TrainingJob.Status()
    private var stageStart = Date(), runStart = Date(), elapsedBefore = 0.0, lastSave = Date.distantPast
    /// Told of every status change (on a background thread).
    public var onStatus: (@Sendable (TrainingJob.Status) -> Void)?
    /// The free space of a folder's volume (tests give their own).
    var availableSpace: (URL) -> Int64? = TrainingRun.availableSpace

    public init(_ job: TrainingJob) { self.job = job }

    public func stop() { stopFlag.withLock { $0 = true } }
    public var stopping: Bool { stopFlag.value }

    func update(_ change: (inout TrainingJob.Status) -> Void, save force: Bool = false) {
        statusLock.lock()
        change(&current)
        current.heartbeat = Date()
        current.elapsed = elapsedBefore + Date().timeIntervalSince(runStart)
        if current.progress > 0.02 && current.elapsed > 30 && current.state == .running {
            current.eta = max(0, current.elapsed / current.progress * (1 - current.progress))
        }
        let s = current
        let write = force || Date().timeIntervalSince(lastSave) > 2
        if write { lastSave = Date() }
        statusLock.unlock()
        if write { try? job.save(s) }
        onStatus?(s)
    }

    /// The stage's place and the overall progress, from the stages' weights.
    func enter(_ fine: String, _ done: Int = 0, _ total: Int = 1) {
        let q = job.settings.quality
        let stages = TrainingJob.stages(q), key = TrainingJob.group(fine, q)
        guard let n = stages.firstIndex(where: { $0.key == key }) else { return }
        let all = stages.map(\.weight).reduce(0, +)
        let before = stages.prefix(n).map(\.weight).reduce(0, +)
        let fraction = total > 0 ? Double(done) / Double(total) : 0
        update { s in
            if s.stage != key { self.stageStart = Date() }
            s.stage = key; s.stageNumber = n + 1; s.stageCount = stages.count
            s.detail = total > 1 ? "\(done) / \(total)" : ""
            s.progress = max(s.progress, (before + stages[n].weight * fraction) / all)
        }
    }

    /// The whole training (job.py main): recordings, training, the speech level, the pack and its sample.
    public func run() {
        let s0 = job.status
        statusLock.lock()
        current = s0
        current.state = .running; current.error = ""; current.eta = nil
        current.spaceNeeded = nil; current.spaceAvailable = nil
        elapsedBefore = s0.elapsed; runStart = Date()
        statusLock.unlock()
        update({ _ in }, save: true)
        let activity = ProcessInfo.processInfo.beginActivity(
            options: job.settings.awake ? [.userInitiated, .idleSystemSleepDisabled] : [.userInitiated], reason: "Training a voice")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        let settings = job.settings
        job.log("training \(settings.name): \(settings.language.rawValue), \(settings.quality.rawValue), \(settings.gender.rawValue), "
                + "\(ProcessInfo.processInfo.activeProcessorCount) cores")
        do {
            // 2.2: German, Norwegian and Turkish are read with their language pack, which must be installed
            try TrainingData.checkLanguage(settings.language)
            let root = job.root
            try TrainingRoot.makeDirectory(root.url)
            var exclude = URLResourceValues()
            exclude.isExcludedFromBackup = true
            var work = job.work
            try? work.setResourceValues(exclude)
            let rows = try job.rows()
            // 2.23 (job.py check_space): a full disk used to show as a stage failing with an obscure message, hours in
            if !TrainingRoot.ok(root.textTSV) { try Self.checkSpace(rows, in: job.work, available: availableSpace) }
            let log: @Sendable (String) -> Void = { [job] in job.log($0) }
            let progress: @Sendable (String, Int, Int) -> Void = { [weak self] stage, a, b in self?.enter(stage, a, b) }
            let cancelled: @Sendable () -> Bool = { [stopFlag] in stopFlag.value }
            // the recordings the user chose, open again for a training that goes on after the app was quit
            let sources = TrainingRoot.ok(root.textTSV) ? [] : job.openSources()
            defer { sources.forEach { $0.stopAccessingSecurityScopedResource() } }
            try Trainer.sharedStages(rows, root: root, language: settings.language, quality: settings.quality,
                                     pitch: (settings.f0Min, settings.f0Max), log: log, progress: progress, cancelled: cancelled)
            if let lines = try? CorpusLine.read(root.textTSV) {
                update { s in s.recordings = lines.count; s.hours = lines.map(\.seconds).reduce(0, +) / 3600; s.skipped = rows.count - lines.count }
            }
            let voice: URL
            switch settings.quality {
            case .premium:
                voice = try Trainer.premiumStages(root, name: settings.name, language: settings.language, gender: settings.gender,
                                                  log: log, progress: progress, cancelled: cancelled)
            case .compact:
                voice = try Trainer.compactStages(root, name: settings.name, language: settings.language, gender: settings.gender,
                                                  log: log, progress: progress, cancelled: cancelled)
            }
            if cancelled() { throw CancellationError() }
            enter("pack")
            let pack = try writePack(voice)
            update { s in s.pack = pack.lastPathComponent; s.packSize = ((try? pack.resourceValues(forKeys: [.fileSizeKey]))?.fileSize) ?? 0 }
            job.log("voice pack: \(pack.lastPathComponent)")
            do { try makeSample(voice) } catch SampleError.noSound {
                // 2.2 (T-05): a voice that says nothing is not a finished voice; its pack is kept, to look into
                throw SampleError.noSound
            } catch {
                job.log("the sample could not be made: \(error.localizedDescription)")
                update { $0.sampleFailed = true }
            }
            update({ s in s.state = .done; s.progress = 1; s.eta = 0; s.detail = "" }, save: true)
            job.log(String(format: "finished in %.1f minutes", current.elapsed / 60))
            // the training's files (the recordings at 24 kHz, features, models: several times the recordings) are not
            // needed once the voice is packed; training again from the same recordings makes them again
            let size = Self.size(of: job.work)
            if (try? FileManager.default.removeItem(at: job.work)) != nil {
                job.log(String(format: "training files deleted (%.0f MB)", Double(size) / 1e6))
            }
        } catch is CancellationError {
            update({ s in s.state = .stopped; s.eta = nil }, save: true)
            job.log("stopped")
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            let space = error as? NotEnoughSpace
            update({ s in
                s.state = .failed; s.error = message; s.eta = nil
                s.spaceNeeded = space?.needed; s.spaceAvailable = space?.available
            }, save: true)
            job.log("failed: \(message)")
        }
    }

    /// job.py check_space: not enough free space for the training (about 2 GB and three times the recordings).
    public struct NotEnoughSpace: LocalizedError, Equatable {
        public let needed: Int64
        public let available: Int64
        public let folder: String
        public var errorDescription: String? {
            let gb = Double(1 << 30)
            return String(format: "not enough free space: training needs about %.1f GB in %@ and %.1f GB is free",
                          Double(needed) / gb, folder, Double(available) / gb)
        }
    }

    /// job.py check_space: training needs about 2 GB plus three times the recordings, checked before they are
    /// prepared. The space is what the system can make free for a task the user asked for (purgeable files included);
    /// nothing is checked where the recordings or the volume cannot be measured.
    static func checkSpace(_ rows: [Recordings.Row], in folder: URL, available: (URL) -> Int64?) throws {
        var total: Int64 = 0
        for r in rows {
            if let n = (try? FileManager.default.attributesOfItem(atPath: r.audio.path))?[.size] as? NSNumber { total += n.int64Value }
        }
        let need = 2 * (1 << 30) + 3 * total
        guard let free = available(folder) else { return }
        if free < need { throw NotEnoughSpace(needed: need, available: free, folder: folder.path) }
    }

    static func availableSpace(_ folder: URL) -> Int64? {
        guard let v = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]) else {
            return nil
        }
        return v.volumeAvailableCapacityForImportantUsage ?? v.volumeAvailableCapacity.map(Int64.init)
    }

    static func size(of folder: URL) -> Int {
        guard let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) else { return 0 }
        var total = 0
        for case let u as URL in e { total += (try? u.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0 }
        return total
    }

    /// job.py pack: the voice pack, in the job folder.
    func writePack(_ voice: URL) throws -> URL {
        let s = job.settings, st = current
        let manifest = VoicePack.Manifest(name: s.name, nameAr: s.nameAr, gender: s.gender, language: s.language, quality: s.quality,
                                          author: s.author, description: s.description, descriptionAr: s.descriptionAr, source: s.source,
                                          license: s.license, officialRequest: s.officialRequest, hours: (st.hours * 100).rounded() / 100,
                                          recordings: st.recordings, fasihVersion: s.fasihVersion)
        var readme = "\(s.name)\n\n\(s.description)\n\nSource of the recordings: \(s.source)\nLicence: \(s.license)\nAuthor: \(s.author)\n"
            + "Trained with Fasih's voice trainer (Fasih \(s.fasihVersion)), compact HTS voice\n"
        if s.quality == .premium {
            readme = readme.replacingOccurrences(of: "compact HTS voice", with: "premium unit-selection voice")
            return try VoicePack.writePremium(voice: voice, manifest: manifest, readme: readme, to: job.folder)
        }
        return try VoicePack.writeCompact(voice: voice, manifest: manifest, readme: readme, to: job.folder)
    }

    /// job.py sample: the voice saying its sample sentence, prepared as Fasih prepares text when it speaks.
    func makeSample(_ voice: URL) throws {
        let s = job.settings
        var text = s.sampleSource.isEmpty ? s.voiceName : s.sampleSource
        switch s.language {
        case .arabic, .arabicEnglish:
            text = ArabicPipeline(textResources: FasihPaths.shared.text, models: FasihPaths.shared.models)
                .process(text, diacritize: true, options: ArabicPipeline.Options())
        case .english: text = EnPrep.prepare(text)
        case .french: text = FrPrep.prepare(text)
        case .german, .norwegian, .turkish: text = s.language.prepareOther(text)
        }
        // the engine's layout of the voice (a compact voice: its base model and postfilter in 24000/)
        let dir = job.work.appendingPathComponent("sampledata/\(s.name)", isDirectory: true)
        try? FileManager.default.removeItem(at: dir.deletingLastPathComponent())
        try TrainingRoot.makeDirectory(dir.deletingLastPathComponent())
        try FileManager.default.copyItem(at: voice, to: dir)
        if s.quality == .compact {
            try FileManager.default.copyItem(at: dir.appendingPathComponent("variants/base.data"), to: dir.appendingPathComponent("24000/voice.data"))
            try? FileManager.default.copyItem(at: dir.appendingPathComponent("variants/ms_gain.txt"), to: dir.appendingPathComponent("24000/ms_gain.txt"))
        }
        defer { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent()) }
        guard let spoken = Level.speak([text], voice: dir, name: s.name, language: s.language,
                                       config: job.work.appendingPathComponent("samplecfg")),
              let samples = spoken.first ?? nil else { throw CompactCalibration.Failure.engine }
        // 2.2 (T-05): less than a quarter of a second, or nothing louder than a whisper, is no sound
        let peak = samples.reduce(0) { max($0, abs(Int($1))) }
        guard samples.count >= 24000 / 4, peak >= 300 else {
            job.log("NO SOUND: the voice said nothing for the sample text")
            throw SampleError.noSound
        }
        try WAV.write(samples, rate: 24000, to: job.sampleURL)
    }

    public enum SampleError: LocalizedError, Equatable {
        case noSound
        public var errorDescription: String? { "the voice was built, but it makes no sound (see log.txt)" }
    }
}

extension TrainingJob {
    /// sample_text: the sentence in which the voice introduces itself by its name.
    public static func sampleText(_ language: TrainingLanguage, name: String, nameAr: String) -> String {
        let ar = nameAr.isEmpty ? name : nameAr
        switch language {
        case .arabic: return "مَرْحَبًا، أَنَا \(ar)، صَوْتٌ جَدِيدٌ مِنْ أَصْوَاتِ فَصِيحٍ. يُسْعِدُنِي أَنْ أَقْرَأَ لَكَ مَا تَشَاءُ."
        case .english: return "Hello, I'm \(name), a new Fasih voice. I'm happy to read anything you like."
        case .french: return "Bonjour, je m'appelle \(name), une nouvelle voix de Fasih. Je lis volontiers tout ce que vous voulez."
        case .german: return "Hallo, ich bin \(name), eine neue Stimme von Fasih. Ich lese Ihnen gern alles vor, was Sie möchten."
        case .norwegian: return "Hei, jeg heter \(name), en ny stemme fra Fasih. Jeg leser gjerne alt du vil for deg."
        case .turkish: return "Merhaba, ben \(name), Fasih'in yeni sesiyim. İstediğiniz her şeyi seve seve okurum."
        case .arabicEnglish:
            return "مَرْحَبًا، أَنَا \(ar)، صَوْتٌ جَدِيدٌ مِنْ أَصْوَاتِ فَصِيحٍ، أَقْرَأُ العَرَبِيَّةَ وَالEnglish مَعًا. "
                + "Hello, I'm \(name), وَأَنْتَقِلُ بَيْنَ اللُّغَتَيْنِ in the same sentence دُونَ أَيِّ تَوَقُّفٍ."
        }
    }

    /// The issue the original opens on Fasih's GitHub page to submit a voice, and its text.
    public static let issueURL = URL(string: "https://github.com/riadassoum/Fasih/issues/new")!

    public func submission() -> (url: URL, body: String) {
        let c = settings, st = status
        let size = Double(st.packSize) / 1e6
        let body = [
            "## Voice submission", "",
            "| | |", "|---|---|",
            "| Name | \(c.name) |", "| Arabic name | \(c.nameAr) |",
            "| Language | \(c.language.rawValue) |", "| Quality | \(c.quality.rawValue) |", "| Gender | \(c.gender.rawValue) |",
            "| Made by | \(c.author) |", "| Source of the recordings | \(c.source.replacingOccurrences(of: "\n", with: " ")) |",
            "| Licence | \(c.license) |", "| Recordings | \(st.recordings), \((st.hours * 100).rounded() / 100) hours |",
            "| Trained with | Fasih \(c.fasihVersion) voice trainer |", "",
            "**Description (English):** \(c.description)", "",
            "**الوصف:** \(c.descriptionAr)", "",
            String(format: "Voice pack: %@ (%.1f MB). %@", st.pack, size, size <= 24 ? "Attached below." : "Link (Google Drive, Dropbox...): "),
            "Sample: sample.wav, attached below.", "",
            "- [ ] I have the right to share these recordings under the licence above.",
        ].joined(separator: "\n")
        var comps = URLComponents(url: Self.issueURL, resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: "title", value: "Voice submission: \(c.name) (\(c.language.rawValue), \(c.quality.rawValue))"),
                            URLQueryItem(name: "body", value: body)]
        return (comps.url ?? Self.issueURL, body)
    }
}
