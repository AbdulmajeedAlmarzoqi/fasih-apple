import CRHVoice
import Darwin
import Foundation
import XCTest

/// How long Fasih's compact voices (the WORLD vocoder: Aseel, Riad, Elise) take to speak, to compare engines before
/// and after a change (Fasih 2.23's faster vocoder). Opt-in: FASIH_VOCODER_BENCH names the file the results are written
/// to: per voice, the median time over seven runs of the same texts, the seconds of speech and a fingerprint of the
/// samples (FNV-1a), which two engines that make the same sound share. Run alone, in release:
///   swift test -c release --filter VocoderBenchTests
final class VocoderBenchTests: XCTestCase {
    static let runs = 7

    func testSpeed() throws {
        guard let out = ProcessInfo.processInfo.environment["FASIH_VOCODER_BENCH"] else { throw XCTSkip("set FASIH_VOCODER_BENCH") }
        unsetenv("RHVOICE_DATA_PATH"); unsetenv("RHVOICE_CONFIG_PATH")
        let l: DataLayout
        do { l = try DataLayout() } catch { throw XCTSkip("Fasih's data not found at \(Paths.fasih.path) (set FASIH_REPO)") }
        defer { l.remove() }
        let e = try XCTUnwrap(Engine(dataPath: l.data.path, configPath: l.config.path))
        let texts = ["Aseel": [PremiumVoiceTests.paragraph, PremiumLatencyTests.texts[0], PremiumLatencyTests.texts[1]],
                     "Riad": [PremiumVoiceTests.paragraph, PremiumLatencyTests.texts[0], PremiumLatencyTests.texts[1]],
                     "Elise": ["Bonjour, je m'appelle Élise. Le week-end, je lis des podcasts sur YouTube et Google. "
                               + "Ils président la séance, les poules couvent, nous portions six livres pendant dix jours."]]
        var lines: [String] = []
        for voice in ["Aseel", "Riad", "Elise"] {
            let all = try XCTUnwrap(texts[voice])
            XCTAssertEqual(e.speak(all[0], voice: voice).ok, 1)   // loads the voice
            var times: [Double] = [], digest = "", seconds = 0.0
            for run in 0..<Self.runs {
                var samples: [Int16] = [], dur = 0.0
                let t0 = DispatchTime.now().uptimeNanoseconds
                for text in all {
                    let r = e.speak(text, voice: voice)
                    XCTAssertEqual(r.ok, 1)
                    samples += r.capture.samples
                    dur += r.capture.duration
                }
                times.append(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6)
                let d = PremiumLatencyTests.fnv(samples)
                if run == 0 { digest = d; seconds = dur } else { XCTAssertEqual(d, digest, voice) }
            }
            let line = String(format: "%@\t%.1f ms\t%.2f s\t%@", voice, PremiumLatencyTests.median(times), seconds, digest)
            lines.append(line)
            print("[vocoder] " + line)
        }
        try (lines.joined(separator: "\n") + "\n").write(toFile: out, atomically: true, encoding: .utf8)
    }
}
