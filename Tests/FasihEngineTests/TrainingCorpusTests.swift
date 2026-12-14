import FasihEngine
import FasihKit
import FasihText
import Foundation
import XCTest

/// Opt-in: makes a small corpus in the trainer's input layout (metadata.csv `id|text` and wavs/ID.wav) by
/// speaking lines of a recording script with a bundled voice. The voice trainer's checks against the original
/// Python trainer run on it, so they need no one's recordings. Skipped unless FASIH_MAKE_CORPUS names a folder:
///   FASIH_MAKE_CORPUS=/path/out FASIH_CORPUS_SCRIPT=…/Fasih-Arabic-Corpus.txt [FASIH_CORPUS_COUNT=300]
///   [FASIH_CORPUS_VOICE=Aseel] swift test --filter TrainingCorpusTests
final class TrainingCorpusTests: XCTestCase {
    override class func setUp() { EngineTests.setUp() }

    func testMakeSyntheticCorpus() throws {
        let env = ProcessInfo.processInfo.environment
        guard let out = env["FASIH_MAKE_CORPUS"], let script = env["FASIH_CORPUS_SCRIPT"] else {
            throw XCTSkip("set FASIH_MAKE_CORPUS and FASIH_CORPUS_SCRIPT")
        }
        let count = Int(env["FASIH_CORPUS_COUNT"] ?? "") ?? 300
        let voice = env["FASIH_CORPUS_VOICE"] ?? "Aseel"
        // Script lines are `00001|text`; take every n-th one so the sample spans the whole script
        let lines = try String(contentsOfFile: script, encoding: .utf8).split(separator: "\n").compactMap { line -> (String, String)? in
            let p = line.split(separator: "|", maxSplits: 1)
            guard p.count == 2, p[0].allSatisfy(\.isNumber) else { return nil }
            return (String(p[0]), String(p[1]).trimmingCharacters(in: .whitespaces))
        }
        let step = max(1, lines.count / count)
        let chosen = stride(from: 0, to: lines.count, by: step).prefix(count).map { lines[$0] }
        let wavs = URL(fileURLWithPath: out).appendingPathComponent("wavs")
        try FileManager.default.createDirectory(at: wavs, withIntermediateDirectories: true)
        let engine = try XCTUnwrap(SynthesisHost.shared.currentEngine(settings: FasihSettings()))
        var metadata = ""
        for (id, text) in chosen {
            let sink = EngineTests.Collect()
            engine.speak(SpeechSequence(text: text), primary: voice, options: SpeakOptions(), sink: sink, cancel: CancelToken())
            guard sink.samples.count > 24000 / 2 else { continue }
            try EngineTests.writeWAV(sink.samples, to: wavs.appendingPathComponent(id + ".wav"))
            metadata += "\(id)|\(text)\n"
        }
        try metadata.write(toFile: out + "/metadata.csv", atomically: true, encoding: .utf8)
        print("corpus: \(metadata.split(separator: "\n").count) recordings in \(out)")
    }
}
