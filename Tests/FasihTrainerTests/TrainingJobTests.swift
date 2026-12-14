import FasihKit
@testable import FasihTrainer
import Foundation
import XCTest

/// A whole training job, as the app runs it: from the recordings to the voice pack and its sample, stopped once on
/// the way and continued. Opt-in: FASIH_TRAIN_CORPUS (metadata.csv and wavs/).
final class TrainingJobTests: XCTestCase {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    override class func setUp() {
        FasihPaths.overrideBundleData = repo.appendingPathComponent("Resources")
        FasihPaths.overrideSupport = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-job-tests-\(UUID().uuidString)")
    }

    func job(_ quality: Trainer.Quality) throws -> TrainingJob {
        guard let corpus = ProcessInfo.processInfo.environment["FASIH_TRAIN_CORPUS"] else { throw XCTSkip("set FASIH_TRAIN_CORPUS") }
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-trainer-home-\(UUID().uuidString)", isDirectory: true)
        TrainingJob.overrideHome = home
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        let scan = try CorpusScan.scan([URL(fileURLWithPath: corpus)], extractTo: TrainingJob.unpackFolder)
        var s = TrainingJob.Settings()
        s.name = "Test"; s.nameAr = "تَجْرِبَة"; s.language = .arabic; s.quality = quality; s.gender = .female
        s.f0Min = 90; s.f0Max = 450; s.fasihVersion = "2.1.1"; s.author = "Tester"; s.license = "CC BY 4.0"
        s.sampleSource = TrainingJob.sampleText(.arabic, name: s.name, nameAr: s.nameAr)
        let rows = try Recordings.rows(scan, language: .arabic, diacritize: false)
        return try TrainingJob.create(s, rows: rows, sources: [URL(fileURLWithPath: corpus)])
    }

    func runStoppingOnce(_ job: TrainingJob, at stage: String) -> [String] {
        let stages = Locked([String]())
        let first = TrainingRun(job)
        first.onStatus = { s in
            stages.withLock { if $0.last != s.stage { $0.append(s.stage) } }
            if s.stage == stage { first.stop() }
        }
        first.run()
        XCTAssertEqual(job.status.state, .stopped, "the first run stops at \(stage)")
        let second = TrainingRun(job)
        second.onStatus = { s in stages.withLock { if $0.last != s.stage { $0.append(s.stage) } } }
        second.run()
        return stages.value
    }

    func check(_ job: TrainingJob) throws {
        let st = job.status
        XCTAssertEqual(st.state, .done, st.error)
        XCTAssertEqual(st.progress, 1)
        XCTAssertEqual(st.recordings, 300)
        let pack = try XCTUnwrap(job.packURL)
        let c = try VoicePackFile.inspect(pack)
        XCTAssertEqual(c.pack.name, job.settings.voiceName)
        XCTAssertTrue(FileManager.default.fileExists(atPath: job.sampleURL.path), "sample.wav")
        print("\(job.settings.quality.rawValue): \(String(format: "%.1f", st.elapsed)) s, pack \(st.pack) \(st.packSize / 1000) kB, stages \(st.stageCount)")
        let sub = job.submission()
        XCTAssertTrue(sub.body.contains("| Name | Test |"))
        XCTAssertTrue(sub.url.absoluteString.hasPrefix("https://github.com/riadassoum/Fasih/issues/new?title="))
    }

    func testPremiumJob() throws {
        let job = try job(.premium)
        let stages = runStoppingOnce(job, at: "features")
        print("premium stages seen: \(stages)")
        try check(job)
    }

    func testCompactJob() throws {
        let job = try job(.compact)
        let stages = runStoppingOnce(job, at: "train2")
        print("compact stages seen: \(stages)")
        try check(job)
        // the training's files are deleted once the voice is packed
        XCTAssertFalse(FileManager.default.fileExists(atPath: job.work.path), "training files left")
        // continued after a stop, the voice is the one an uninterrupted training makes
        if let ref = ProcessInfo.processInfo.environment["FASIH_TRAIN_COMPACT_REF"] {
            let unpacked = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-pack-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: unpacked) }
            try ZipArchive(url: try XCTUnwrap(job.packURL)).extract(to: unpacked)
            let ours = try Data(contentsOf: unpacked.appendingPathComponent("variants/base.data"))
            let theirs = try Data(contentsOf: URL(fileURLWithPath: ref).appendingPathComponent("voice/Test/variants/base.data"))
            XCTAssertEqual(ours, theirs, "base.data after a stop and continue")
        }
    }
}
