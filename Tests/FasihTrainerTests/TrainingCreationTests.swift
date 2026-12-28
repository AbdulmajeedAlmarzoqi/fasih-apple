import FasihTrainer
import Foundation
import XCTest

final class TrainingCreationTests: XCTestCase {
    func testConcurrentStartsOfTheSameVoiceKeepDistinctJobsAndTranscripts() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-trainer-\(UUID().uuidString)")
        let previous = TrainingJob.overrideHome
        TrainingJob.overrideHome = home
        defer {
            TrainingJob.overrideHome = previous
            try? FileManager.default.removeItem(at: home)
        }
        DispatchQueue.concurrentPerform(iterations: 8) { number in
            var settings = TrainingJob.Settings()
            settings.name = "Same"
            settings.author = String(number)
            let row = Recordings.Row(id: String(number), audio: home.appendingPathComponent("audio.wav"), text: "voice")
            do {
                _ = try TrainingJob.create(settings, rows: [row], sources: [])
            } catch { XCTFail("\(error)") }
        }
        let jobs = TrainingJob.all()
        XCTAssertEqual(jobs.count, 8)
        XCTAssertEqual(Set(jobs.map(\.id)).count, 8)
        XCTAssertEqual(Set(jobs.map(\.settings.author)), Set((0..<8).map(String.init)))
        for job in jobs {
            let rows = try String(contentsOf: job.folder.appendingPathComponent("corpus.tsv"), encoding: .utf8)
            XCTAssertTrue(rows.hasPrefix(job.settings.author + "\t"))
        }
    }
}
