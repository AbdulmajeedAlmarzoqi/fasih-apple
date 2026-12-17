@testable import FasihEngine
@testable import FasihKit
import FasihText
import Foundation
import XCTest

/// From a request to its first sound at the sink, as VoiceOver waits for it (the text pipeline, the engine and the
/// player), and whether the sound then ever comes later than it is played (a stop). Fasih 2.21 and 2.22: a premium
/// voice's first sound of a long sentence comes as fast as a compact voice's, and the sound goes out as soon as it is
/// made instead of a block behind. Opt-in, as it times things:
///   FASIH_FIRST_SOUND     a file the results are written to
///   FASIH_PREMIUM_VOICE   optional: an installed premium voice's data folder (copied, never changed)
/// Run alone, in release: swift test -c release --filter FirstSoundTests
final class FirstSoundTests: XCTestCase {
    override class func setUp() { EngineTests.setUp() }

    static let texts = [
        "ذهب الطلاب المجتهدون مع معلمهم الكريم إلى المكتبة العامة في وسط المدينة القديمة ليقرؤوا الكتب النادرة التي "
            + "جمعها العلماء عبر القرون الطويلة من البحث والدراسة.",
        "كان الجو جميلا في ذلك الصباح، والشمس مشرقة في السماء الصافية. قرأ المعلم قصة قصيرة، واستمع الطلاب إليها "
            + "باهتمام كبير. هل فهمتم القصة؟ سألهم المعلم بعد أن انتهى من القراءة.",
        "زر موافق.",
    ]
    static let runs = 5

    /// The sound as the sink gets it: when each block came and how long it is.
    final class Timed: SpeechSink {
        let start = DispatchTime.now().uptimeNanoseconds
        var blocks: [(at: UInt64, count: Int)] = []
        var samples: [Int16] = []
        func write(_ s: [Int16]) {
            blocks.append((DispatchTime.now().uptimeNanoseconds, s.count))
            samples += s
        }
        func mark(_ name: String) {}

        /// Milliseconds to the first block.
        var firstMs: Double { blocks.first.map { Double($0.at - start) / 1e6 } ?? -1 }
        /// The longest a block came after the sound before it had been played, played from the first block on at
        /// 24 kHz (0: never a stop).
        var longestStopMs: Double {
            guard let first = blocks.first else { return 0 }
            var had = 0, worst = 0.0
            for b in blocks {
                let late = Double(b.at - first.at) / 1e6 - Double(had) / 24
                worst = max(worst, late)
                had += b.count
            }
            return worst
        }
    }

    func testFirstSound() throws {
        guard let out = ProcessInfo.processInfo.environment["FASIH_FIRST_SOUND"] else { throw XCTSkip("set FASIH_FIRST_SOUND") }
        let settings = FasihSettings()
        let pipeline = SynthesisHost.shared.textPipeline()
        pipeline.preload(options: settings.pipelineOptions)
        var paths = VoiceLibrary.shared.resourcePaths(quality: settings.engineQuality)
        var voices = ["Aseel"]
        var copy: URL?
        defer { if let copy { try? FileManager.default.removeItem(at: copy) } }
        if let p = ProcessInfo.processInfo.environment["FASIH_PREMIUM_VOICE"] {
            let c = FileManager.default.temporaryDirectory.appendingPathComponent("FirstSoundTests-\(UUID().uuidString)")
            try FileManager.default.copyItem(at: URL(fileURLWithPath: p), to: c)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: c.path)
            for f in ["units.map", "join.fasihnet", "join.on"] { try? FileManager.default.removeItem(at: c.appendingPathComponent(f)) }
            try UnitTable.writeMap(in: c)
            copy = c
            paths.append(c.path)
            let info = try String(contentsOf: c.appendingPathComponent("voice.info"), encoding: .utf8)
            voices.append(String(try XCTUnwrap(info.split(whereSeparator: \.isNewline).first { $0.hasPrefix("name=") }).dropFirst(5)))
        }
        let engine = try XCTUnwrap(SpeechEngine(dataPath: FasihPaths.shared.engineData.path, resourcePaths: paths, pipeline: pipeline))
        var lines: [String] = []
        for voice in voices {
            engine.warm([voice])
            var options = settings.speakOptions(forSystem: true)
            options.arabicVoice = voice
            for (k, text) in Self.texts.enumerated() {
                var first: [Double] = [], stops: [Double] = []
                var seconds = 0.0
                for _ in 0..<Self.runs {
                    let sink = Timed()
                    engine.speak(SpeechSequence(text: text), primary: voice, options: options, sink: sink, cancel: CancelToken())
                    XCTAssertGreaterThan(sink.samples.count, 2400, "\(voice): \(text)")
                    first.append(sink.firstMs)
                    stops.append(sink.longestStopMs)
                    seconds = Double(sink.samples.count) / 24000
                }
                let line = String(format: "%@\t%d\t%.1f\t%.1f\t%.2f", voice, k, first.sorted()[Self.runs / 2],
                                  stops.max() ?? 0, seconds)
                lines.append(line)
                print("[first sound] " + line)
            }
        }
        try (lines.joined(separator: "\n") + "\n").write(toFile: out, atomically: true, encoding: .utf8)
    }
}
