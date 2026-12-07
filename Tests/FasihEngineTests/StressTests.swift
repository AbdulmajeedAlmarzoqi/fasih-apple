@testable import FasihEngine
@testable import FasihKit
import FasihText
import Foundation
import XCTest

/// The engine under load, as VoiceOver puts it: long texts and long numbers read in one request,
/// and requests cancelled one after the other while moving fast. Each must finish, stay ahead of
/// playback (a request whose audio is late is heard as a cut in the speech), and stop at once
/// when cancelled. Timings are printed; run with `-c release` for the device's real figures.
final class StressTests: XCTestCase {
    override class func setUp() { EngineTests.setUp() }

    /// When each piece of audio arrived.
    final class Timeline: SpeechSink, @unchecked Sendable {
        let start = Date()
        private(set) var writes: [(time: Double, framesBefore: Int)] = []
        private(set) var frames = 0
        func write(_ s: [Int16]) {
            writes.append((Date().timeIntervalSince(start), frames))
            frames += s.count
        }
        func mark(_ name: String) {}

        var firstAudio: Double? { writes.first?.time }
        /// The longest playback would wait for audio, in milliseconds, had it started with the
        /// first audio and played in real time with nothing held in reserve.
        var worstStall: Double {
            guard let t0 = writes.first?.time else { return 0 }
            return writes.map { ($0.time - t0) * 1000 - Double($0.framesBefore) / 24 }.max() ?? 0
        }
    }

    static var corpus: URL { EngineTests.root.appendingPathComponent("Tests/Corpus") }

    /// Long texts and numbers: (name, text).
    static func longInputs() throws -> [(String, String)] {
        let docs = try String(contentsOf: corpus.appendingPathComponent("docs_ar.txt"), encoding: .utf8)
        let english = try String(contentsOf: corpus.appendingPathComponent("english.txt"), encoding: .utf8)
        let words = docs.split { !$0.isLetter }.filter { $0.unicodeScalars.allSatisfy { $0.value >= 0x600 && $0.value <= 0x6FF } }
        return [
            ("arabic-4000", String(docs.prefix(4000))),
            ("arabic-no-punctuation", words.prefix(450).joined(separator: " ")),
            ("arabic-one-word", String(repeating: "مرحبا", count: 300)),
            ("english-3000", String(english.prefix(3000))),
            ("digits-500", String(repeating: "1234567890", count: 50)),
            ("arabic-digits-300", String(repeating: "١٢٣٤٥٦٧٨٩٠", count: 30)),
            ("numbers-1-to-500", (1...500).map(String.init).joined(separator: " ")),
            ("grouped-number", (0..<40).map { _ in "123" }.joined(separator: ",")),
            ("decimals", (1...150).map { "\($0).\($0 * 7)%" }.joined(separator: " و")),
            ("phone-and-dates", (1...120).map { "0555\($0 * 1234) في \($0 % 28 + 1)/\($0 % 12 + 1)/20\($0 % 30 + 10)" }.joined(separator: "، ")),
            ("emojis", String(repeating: "😀👍🏽🇸🇦", count: 100)),
            ("symbols", String(repeating: "=-_*#.", count: 150)),
            ("latin-one-word", String(repeating: "abc", count: 700)),
            ("url", "https://example.com/" + (0..<200).map { "p\($0)" }.joined(separator: "/")),
        ]
    }

    /// RHVoice's Arabic language has no number rules, and a 0 given to it never finished (it held
    /// the engine and every request after it). Whatever the route — numbers left for the
    /// secondary voice, text marked with another language, a voice of another language chosen in
    /// the rotor — an Arabic voice is never given a digit, and every request ends.
    func testArabicVoiceNeverGetsDigits() throws {
        let settings = FasihSettings()
        let paths = VoiceLibrary.shared.resourcePaths(quality: settings.engineQuality)
        let texts = ["الساعة 10:45 مساءً", "عام 2020 كان صعبًا", "رقم 0 فقط", "بين 10 و20 و100", "نسبة 50% تقريبًا",
                     "الصفحة ١٠ من ٢٠", "سعر 3.50 دولار و1,000 ريال", "انقر 0 ثم 10"]
        var configs: [(String, SpeakOptions, String)] = []   // (name, options, primary)
        for mode in [ArabicPipeline.MixedPriority.auto, .arabic, .secondary] {
            var o = settings.speakOptions(forSystem: true)
            o.pipeline.mixedPriority = mode
            o.arabicVoice = "Aseel"
            configs.append(("Aseel \(mode)", o, "Aseel"))
            configs.append(("Bdl \(mode)", o, "Bdl"))
        }
        for (name, options, primary) in configs {
            for text in texts {
                for ssml in ["<speak>\(text)</speak>", #"<speak xml:lang="en-US">\#(text)</speak>"#] {
                    // an engine of its own, so a request that never ends cannot hold the next ones
                    let engine = try XCTUnwrap(SpeechEngine(dataPath: FasihPaths.shared.engineData.path, resourcePaths: paths,
                                                            pipeline: SynthesisHost.shared.textPipeline()))
                    let lock = NSLock()
                    var arabicWithDigits: [String] = []
                    SpeechEngine.messageObserver = { voice, message in
                        guard engine.isArabicVoice(voice) else { return }
                        // its text: without the <speak version="1.0"> around it, and what is spelled
                        let body = message.replacingOccurrences(of: #"<say-as interpret-as="characters">[^<]*</say-as>|<[^>]*>"#,
                                                                with: "", options: .regularExpression)
                        if body.unicodeScalars.contains(where: { ("0"..."9").contains($0) }) {
                            lock.lock(); arabicWithDigits.append("\(voice): \(message)"); lock.unlock()
                        }
                    }
                    let sink = Timeline()
                    let done = DispatchSemaphore(value: 0)
                    Thread.detachNewThread {
                        engine.speak(SSMLReader.read(ssml), primary: primary, options: options, sink: sink, cancel: CancelToken())
                        done.signal()
                    }
                    let ended = done.wait(timeout: .now() + 10) == .success
                    SpeechEngine.messageObserver = nil
                    XCTAssertTrue(ended, "\(name) \(ssml): never ended")
                    XCTAssertGreaterThan(sink.frames, 0, "\(name) \(ssml)")
                    lock.lock(); XCTAssertEqual(arabicWithDigits, [], "\(name) \(ssml)"); lock.unlock()
                }
            }
        }
    }

    /// Numbers apart from the text around them, as the pipeline keeps them.
    func testSplitNumbers() {
        let pieces = SpeechEngine.splitNumbers("الساعة 10:45 مساءً و3.5% و١٠، 1,000.")
        XCTAssertEqual(pieces.filter(\.isNumber).map(\.text), ["10:45", "3.5%", "١٠", "1,000"])
        XCTAssertEqual(pieces.map(\.text).joined(), "الساعة 10:45 مساءً و3.5% و١٠، 1,000.")
        XCTAssertEqual(SpeechEngine.asciiDigits("١٠:٤٥"), "10:45")
        XCTAssertEqual(SpeechEngine.arabicIndicDigits("10"), "١٠")
    }

    /// Every long text and number finishes, starts quickly, and its audio keeps ahead of playback.
    func testLongTextsAndNumbers() throws {
        #if DEBUG
        // minutes of speech: in release only, where it takes about a minute
        throw XCTSkip("run with swift test -c release --filter StressTests")
        #endif
        let engine = try XCTUnwrap(SynthesisHost.shared.currentEngine(settings: FasihSettings()))
        var options = FasihSettings().speakOptions(forSystem: true)
        options.arabicVoice = "Aseel"
        var report: [String] = []
        for (name, text) in try Self.longInputs() {
            let sink = Timeline()
            let done = expectation(description: name)
            DispatchQueue.global(qos: .userInteractive).async {
                engine.speak(SpeechSequence(text: text), primary: "Aseel", options: options, sink: sink, cancel: CancelToken())
                done.fulfill()
            }
            wait(for: [done], timeout: 300)
            let total = Date().timeIntervalSince(sink.start)
            let audio = Double(sink.frames) / 24000
            let line = String(format: "%-24@ %5d chars: first audio %4.0f ms, %6.1f s of audio in %5.1f s (%.0fx), worst stall %4.0f ms",
                              name as NSString, text.count, (sink.firstAudio ?? -1) * 1000, audio, total, audio / max(total, 0.001), sink.worstStall)
            report.append(line)
            // a run of symbols alone says nothing (the engine dropped such a run, so it is not sent),
            // but it ends like the others
            if name != "symbols" { XCTAssertGreaterThan(sink.frames, 0, name) }
        }
        print("\n" + report.joined(separator: "\n"))
    }

    /// Moving fast: each request is cancelled after a few milliseconds and the next one starts,
    /// as when swiping through a screen. Every request ends, a cancelled one at once, and the
    /// engine still speaks afterwards.
    func testFastNavigation() throws {
        let host = SynthesisHost.shared
        _ = try XCTUnwrap(host.currentEngine(settings: FasihSettings()))
        let items = ["زر موافق", "الإعدادات، زر", "مربع اختيار غير محدد", "رسائل، 3 رسائل غير مقروءة",
                     "البطارية 85 بالمئة", "Wi-Fi، متصل", "الساعة 10:45 مساءً", "تم نسخ 1234567 عنصرًا",
                     "اضغط Ctrl+C لنسخ النص", String(repeating: "نص طويل جدًا يقرأ في الصفحة. ", count: 40)]
        var stopLatencies: [Double] = []
        var firstAudio: [Double] = []
        let lock = NSLock()
        for i in 0..<300 {
            let text = items[i % items.count]
            let queue = AudioQueue(id: UInt64(i), request: SSMLReader.read("<speak>\(text)</speak>"))
            let ended = expectation(description: "request \(i)")
            let started = Date()
            host.speak(SSMLReader.read("<speak>\(text)</speak>"), voice: i % 7 == 6 ? "Bdl" : "Aseel", forSystem: true, sink: queue) { _ in
                queue.finish()
                ended.fulfill()
            }
            // the next swipe: 0 to 40 ms later, every tenth item heard for 300 ms
            let heard = i % 10 == 9 ? 300.0 : Double(i * 7 % 41)
            // wait for its first audio (the speech the user hears), then move on
            let deadline = Date().addingTimeInterval(heard / 1000)
            var buf = [Float](repeating: 0, count: 256)
            var gotAudio = false
            while Date() < deadline || (heard >= 300 && !gotAudio && Date().timeIntervalSince(started) < 2) {
                if !gotAudio, queue.read(into: &buf, count: 256).frames > 0 {
                    gotAudio = true
                    lock.lock(); firstAudio.append(Date().timeIntervalSince(started) * 1000); lock.unlock()
                }
                usleep(1000)
            }
            let cancelled = Date()
            host.cancel()
            wait(for: [ended], timeout: 10)
            stopLatencies.append(Date().timeIntervalSince(cancelled) * 1000)
        }
        // and it still speaks
        let after = Timeline()
        let done = expectation(description: "after")
        host.speak(SpeechSequence(text: "ما زلت أتكلم."), voice: "Aseel", forSystem: true, sink: after) { _ in done.fulfill() }
        wait(for: [done], timeout: 10)
        XCTAssertGreaterThan(after.frames, 0)
        stopLatencies.sort()
        firstAudio.sort()
        print(String(format: "\nfast navigation: stop after cancel median %.1f ms, worst %.1f ms; first audio median %.0f ms, worst %.0f ms (%d heard)",
                     stopLatencies[stopLatencies.count / 2], stopLatencies.last!, firstAudio.isEmpty ? -1 : firstAudio[firstAudio.count / 2],
                     firstAudio.last ?? -1, firstAudio.count))
        XCTAssertLessThan(stopLatencies.last!, 1000)
    }
}
