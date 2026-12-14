import CTrainer
import Foundation

/// Fasih's voice trainer: the stages of the original trainer (addon_src/trainer/job.py and pipeline_py.py), run
/// natively. Each stage keeps its results in the training folder and is skipped when they are there, so a stopped
/// training goes on where it was.
public enum Trainer {
    public enum Quality: String, Codable, Sendable { case compact, premium }
    public enum Gender: String, Codable, Sendable { case male, female }

    /// The pitch range Harvest looks in: the trainer's defaults for a gender (job.py f0_range), or the user's.
    public static func pitchRange(_ gender: Gender, floor: Double? = nil, ceiling: Double? = nil) -> (Double, Double) {
        let (lo, hi): (Double, Double) = gender == .male ? (60, 300) : (90, 450)
        return (floor ?? lo, ceiling ?? hi)
    }

    /// The stages both kinds of voice share: the recordings at 24 kHz, labels, acoustic features (D4C's aperiodicity
    /// and the 40-coefficient spectrum only for compact voices), the alignment and the aligned labels.
    public static func sharedStages(_ rows: [Recordings.Row], root: TrainingRoot, language: TrainingLanguage, quality: Quality,
                                    pitch: (Double, Double), log: @escaping @Sendable (String) -> Void = { _ in },
                                    progress: @escaping @Sendable (String, Int, Int) -> Void = { _, _, _ in },
                                    cancelled: @escaping @Sendable () -> Bool = { false }) throws {
        let summary = try Recordings.run(rows, into: root, progress: { progress("prepare", $0, $1) }, cancelled: cancelled)
        for s in summary.skipped { log("skipped \(s.file.lastPathComponent): \(s.reason)") }
        log("\(summary.recordings) recordings (\(String(format: "%.2f", summary.seconds / 3600)) hours), \(summary.skipped.count) skipped")
        if cancelled() { throw CancellationError() }
        progress("labels", 0, 1)
        try Labels.make(root, language, log: log)
        if cancelled() { throw CancellationError() }
        try Features.run(root, f0Floor: pitch.0, f0Ceil: pitch.1, aperiodicity: quality == .compact, spectrum40: quality == .compact,
                         progress: { progress("features", $0, $1) }, cancelled: cancelled)
        if cancelled() { throw CancellationError() }
        if !TrainingRoot.ok(root.monoSSML) {
            progress("alignment", 0, 1)
            try Alignment.run(root, language, log: log)
            try Labels.makeAligned(root, language)
        }
    }

    /// pipeline_py.compact after the shared stages, and write_compact: the training (with its calibration), the voice
    /// and its variants, and the modulation-spectrum postfilter. The voice folder is root/voice/NAME (24000/bpf.txt,
    /// voice.info, voice.params, variants/). Returns it.
    @discardableResult
    public static func compactStages(_ root: TrainingRoot, name: String, language: TrainingLanguage, gender: Gender,
                                     log: @escaping @Sendable (String) -> Void = { _ in },
                                     progress: @escaping @Sendable (String, Int, Int) -> Void = { _, _, _ in },
                                     cancelled: @escaping @Sendable () -> Bool = { false }) throws -> URL {
        try CompactVoice.train(root, language: language, calibrate: { try CompactCalibration.calibrate($0, language: language) },
                               log: log, progress: progress, cancelled: cancelled)
        // the features are not needed any more (the original deletes them here too)
        for d in ["feat", "feat2", "lab0"] { try? FileManager.default.removeItem(at: root.work.appendingPathComponent(d)) }
        let voice = voiceFolder(root, name: name)
        let gains = voice.appendingPathComponent("variants/ms_gain.txt")
        if TrainingRoot.ok(gains) { return voice }
        if cancelled() { throw CancellationError() }
        progress("voice", 0, 1)
        try CompactVoice.writeVoice(root, name: name, language: language, gender: gender, voice: voice)
        progress("postfilter", 0, 1)
        let g = try CompactCalibration.modulationGains(root, voiceData: voice.appendingPathComponent("variants/base.data"), name: name, language: language)
        try g.write(to: gains, atomically: true, encoding: .utf8)
        return voice
    }

    /// The folder of the voice being trained (the original's R/voice/NAME).
    public static func voiceFolder(_ root: TrainingRoot, name: String) -> URL {
        root.url.appendingPathComponent("voice/\(name)", isDirectory: true)
    }

    /// pipeline_py.premium and prune, then job.py's match_level: the unit database, pitch marks, models, Opus audio,
    /// compaction, weights and voice.info, pruning, and the speech level. Each stage is skipped when its result is
    /// there. Returns the voice folder.
    @discardableResult
    public static func premiumStages(_ root: TrainingRoot, name: String, language: TrainingLanguage, gender: Gender,
                                     log: @escaping @Sendable (String) -> Void = { _ in },
                                     progress: @escaping @Sendable (String, Int, Int) -> Void = { _, _, _ in },
                                     cancelled: @escaping @Sendable () -> Bool = { false }) throws -> URL {
        let voice = voiceFolder(root, name: name)
        func step(_ stage: String, done: Bool, _ work: () throws -> Void) throws {
            if cancelled() { throw CancellationError() }
            if done { return }
            progress(stage, 0, 1)
            try work()
        }
        try step("units", done: TrainingRoot.ok(voice.appendingPathComponent("units.bin"))) {
            let (u, r) = try UnitDatabase.build(root, language: language, voice: voice)
            log("\(u) units of \(r) recordings")
        }
        try step("marks", done: TrainingRoot.ok(voice.appendingPathComponent("marks.bin"))) {
            log("\(try UnitDatabase.buildMarks(root, voice: voice)) pitch marks")
        }
        try step("models", done: TrainingRoot.ok(voice.appendingPathComponent("models.bin"))) {
            try Models.build(voice: voice, language: language, log: log)
        }
        try step("audio", done: TrainingRoot.ok(voice.appendingPathComponent("audio.opa"))) {
            try PremiumVoice.encode(voice)
        }
        try PremiumVoice.compact(voice)
        try PremiumVoice.writeVoiceFiles(voice, name: name, language: language, gender: gender)
        let pruned = voice.appendingPathComponent(".pruned")
        try step("prune", done: FileManager.default.fileExists(atPath: pruned.path)) {
            let (kept, units) = try PremiumVoice.prune(root, voice: voice)
            log("kept \(kept) of \(units) units")
            FileManager.default.createFile(atPath: pruned.path, contents: Data())
        }
        try step("level", done: false) {
            if let db = try Level.match(root, voice: voice, name: name, language: language) { log("level_db \(db)") }
        }
        return voice
    }
}
