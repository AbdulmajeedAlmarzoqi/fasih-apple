import AVFoundation
import FasihEngine
@testable import FasihConvert
import FasihKit
import FasihText
import Foundation
import XCTest

/// Pieces (against Fasih 2.2's own `book_text.pieces`), the conversion's order, pauses, progress, cancel and failures
/// (with a stand-in voice), and a conversion with Fasih's bundled voices from text to a WAV file.
final class ConversionTests: XCTestCase {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    override class func setUp() {
        FasihPaths.overrideBundleData = root.appendingPathComponent("Resources")
        FasihPaths.overrideSupport = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-tests-\(UUID().uuidString)")
    }

    // MARK: - pieces

    /// The pieces of texts made by Fasih 2.2's Python (`Fixtures/pieces.json`, written by running `book_text.pieces`).
    func testPiecesMatchFasihForNVDA() throws {
        struct Golden: Decodable {
            let inputs: [String: String]
            let pieces: [String: [[Piece]]]
            enum Piece: Decodable {
                case text(String), ends(Bool)
                init(from decoder: Decoder) throws {
                    let c = try decoder.singleValueContainer()
                    if let b = try? c.decode(Bool.self) { self = .ends(b) } else { self = .text(try c.decode(String.self)) }
                }
            }
        }
        let url = Self.root.appendingPathComponent("Tests/FasihConvertTests/Fixtures/pieces.json")
        let golden = try JSONDecoder().decode(Golden.self, from: Data(contentsOf: url))
        XCTAssertGreaterThanOrEqual(golden.inputs.count, 10)
        for (name, input) in golden.inputs.sorted(by: { $0.key < $1.key }) {
            let expected = try XCTUnwrap(golden.pieces[name]).map { pair -> TextPiece in
                guard case .text(let t) = pair[0], case .ends(let e) = pair[1] else { fatalError() }
                return TextPiece(t, endsParagraph: e)
            }
            XCTAssertEqual(TextPieces.split(input), expected, name)
        }
    }

    func testPiecesKeepEveryWordInOrder() {
        let text = (0..<400).map { i in i % 17 == 0 ? "كلمة\(i)،\n" : (i % 5 == 0 ? "كلمة\(i). " : "كلمة\(i) ") }.joined()
        let pieces = TextPieces.split(text)
        XCTAssertGreaterThan(pieces.count, 3)
        XCTAssertTrue(pieces.allSatisfy { $0.text.unicodeScalars.count <= TextPieces.longest + 1 })
        let words = pieces.flatMap { $0.text.split(separator: " ") }.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".،")) }
        XCTAssertEqual(words, (0..<400).map { "كلمة\($0)" })
        XCTAssertTrue(pieces.last?.endsParagraph == true)
    }

    /// A book in one sentence (no full stop in a megabyte, as some texts are written): cut quickly, nothing lost.
    func testAVeryLongSentence() {
        let words = (0..<120_000).map { "كلمة\($0)" }
        let start = Date()
        let pieces = TextPieces.split(words.joined(separator: " "))
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
        XCTAssertTrue(pieces.allSatisfy { $0.text.unicodeScalars.count <= TextPieces.longest })
        XCTAssertEqual(pieces.flatMap { $0.text.split(separator: " ").map(String.init) }, words)
        XCTAssertEqual(pieces.filter(\.endsParagraph).count, 1)
    }

    // MARK: - a stand-in voice

    /// Speaks piece `i` (its text is "i") as `length(i)` samples of value 1000 + i, in chunks, after `delay(i)`.
    final class StandInFactory: PieceRendererFactory, @unchecked Sendable {
        let sampleRate = 24000
        let maximumWorkers: Int
        var delay: (Int) -> TimeInterval = { _ in 0 }
        var length: (Int) -> Int = { 100 * ($0 % 7 + 1) }
        var failures = 0
        var stallPiece: Int?
        /// Called as a piece starts, with its index.
        var onStart: (Int) -> Void = { _ in }
        private let lock = NSLock()
        private var made = 0
        private(set) var concurrent = 0
        private(set) var maxConcurrent = 0

        init(workers: Int) { maximumWorkers = workers }

        func makeRenderer() throws -> PieceRenderer {
            lock.lock()
            made += 1
            let fail = made <= failures
            lock.unlock()
            if fail { throw ConversionError.voiceUnavailable }
            return StandIn(factory: self)
        }

        func began() { lock.lock(); concurrent += 1; maxConcurrent = max(maxConcurrent, concurrent); lock.unlock() }
        func ended() { lock.lock(); concurrent -= 1; lock.unlock() }
    }

    final class StandIn: PieceRenderer {
        let factory: StandInFactory
        init(factory: StandInFactory) { self.factory = factory }

        func render(_ text: String, cancel: CancelToken, output: (UnsafeBufferPointer<Int16>) -> Void) throws {
            let i = Int(text)!
            factory.onStart(i)
            factory.began()
            defer { factory.ended() }
            if i == factory.stallPiece {
                while !cancel.isCancelled { Thread.sleep(forTimeInterval: 0.01) }
                return
            }
            Thread.sleep(forTimeInterval: factory.delay(i))
            let samples = [Int16](repeating: Int16(1000 + i), count: factory.length(i))
            var k = 0
            while k < samples.count && !cancel.isCancelled {
                let n = min(64, samples.count - k)
                samples[k..<k + n].withUnsafeBufferPointer(output)
                k += n
            }
        }
    }

    /// Keeps what is written in memory.
    final class MemoryWriter: AudioFileWriter {
        let sampleRate = 24000
        var samples: [Int16] = []
        var failAfter: Int?
        var framesWritten: Int64 { Int64(samples.count) }
        func write(_ s: UnsafeBufferPointer<Int16>) throws {
            if let failAfter, samples.count + s.count > failAfter { throw CocoaError(.fileWriteOutOfSpace) }
            samples += s
        }
        func finish() throws {}
        func abandon() {}
    }

    static func pieces(_ n: Int) -> [TextPiece] {
        (0..<n).map { TextPiece(String($0), endsParagraph: $0 % 3 == 2) }
    }

    func testPiecesAreWrittenInOrderWithTheirPauses() throws {
        let factory = StandInFactory(workers: 4)
        // later pieces are often quicker: they finish out of order
        factory.delay = { i in Double((i * 7919) % 5) * 0.004 }
        let n = 40
        let conversion = AudioConversion(pieces: Self.pieces(n), factory: factory, workers: 4,
                                         pauses: .init(sentence: 120, paragraph: 450))
        XCTAssertEqual(conversion.workerCount, 4)
        let writer = MemoryWriter()
        var written = 0
        let lock = NSLock()
        var aheadMost = 0
        factory.onStart = { i in
            lock.lock()
            aheadMost = max(aheadMost, i - written)
            lock.unlock()
        }
        var reports: [AudioConversion.Progress] = []
        let summary = try conversion.run(into: writer) { p in
            lock.lock()
            written = p.piecesDone
            lock.unlock()
            reports.append(p)
        }
        // piece by piece: its samples, then 120 ms of silence, or 450 ms after a paragraph; none after the last
        var expected: [Int16] = []
        for i in 0..<n {
            expected += [Int16](repeating: Int16(1000 + i), count: factory.length(i))
            if i < n - 1 { expected += [Int16](repeating: 0, count: i % 3 == 2 ? 10800 : 2880) }
        }
        XCTAssertEqual(writer.samples, expected)
        XCTAssertEqual(summary.pieces, n)
        XCTAssertEqual(summary.workers, 4)
        XCTAssertEqual(summary.audioSeconds, Double(expected.count) / 24000, accuracy: 1e-9)
        XCTAssertGreaterThan(factory.maxConcurrent, 1, "several voices at once")
        // the workers never ran far ahead of what was written
        XCTAssertLessThanOrEqual(aheadMost, 4 * 2 + 2)
        // progress: every piece, rising to 1
        XCTAssertEqual(reports.map(\.piecesDone), Array(1...n))
        XCTAssertEqual(reports.last?.fraction, 1)
        XCTAssertEqual(reports.last?.remaining, 0)
        XCTAssertTrue(zip(reports, reports.dropFirst()).allSatisfy { $0.fraction < $1.fraction })
        XCTAssertNotNil(reports[n / 2].remaining)
    }

    func testOneWorkerGivesTheSameFile() throws {
        let factory = StandInFactory(workers: 1)
        let one = MemoryWriter()
        _ = try AudioConversion(pieces: Self.pieces(12), factory: factory).run(into: one)
        let many = MemoryWriter()
        _ = try AudioConversion(pieces: Self.pieces(12), factory: StandInFactory(workers: 6)).run(into: many)
        XCTAssertEqual(one.samples, many.samples)
        XCTAssertEqual(factory.maxConcurrent, 1)
    }

    func testWorkersAreLimited() {
        XCTAssertEqual(AudioConversion(pieces: Self.pieces(2), factory: StandInFactory(workers: 6)).workerCount, 2)
        XCTAssertEqual(AudioConversion(pieces: Self.pieces(20), factory: StandInFactory(workers: 3), workers: 8).workerCount, 3)
        XCTAssertEqual(AudioConversion(pieces: Self.pieces(20), factory: StandInFactory(workers: 3), workers: 0).workerCount, 1)
    }

    func testWorkersPerDevice() {
        XCTAssertEqual(ConversionWorkers.iOSWorkers(premium: false, cores: 6, available: 2 << 30), 2)
        XCTAssertEqual(ConversionWorkers.iOSWorkers(premium: true, cores: 6, available: 400 << 20), 2)
        XCTAssertEqual(ConversionWorkers.iOSWorkers(premium: false, cores: 6, available: 400 << 20), 1)
        XCTAssertEqual(ConversionWorkers.iOSWorkers(premium: false, cores: 2, available: 4 << 30), 1)
        #if os(macOS)
        XCTAssertEqual(ConversionWorkers.recommended(premium: false), max(1, min(6, ProcessInfo.processInfo.activeProcessorCount - 1)))
        #endif
    }

    func testCancel() throws {
        let factory = StandInFactory(workers: 3)
        factory.delay = { _ in 0.2 }
        let conversion = AudioConversion(pieces: Self.pieces(200), factory: factory)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { conversion.cancel() }
        let start = Date()
        XCTAssertThrowsError(try conversion.run(into: MemoryWriter())) { XCTAssertEqual($0 as? ConversionError, .cancelled) }
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
        XCTAssertTrue(conversion.isCancelled)
    }

    func testAVoiceThatStopsAnswering() throws {
        let factory = StandInFactory(workers: 2)
        factory.stallPiece = 3
        let conversion = AudioConversion(pieces: Self.pieces(10), factory: factory)
        conversion.stallTimeout = 0.5
        XCTAssertThrowsError(try conversion.run(into: MemoryWriter())) {
            XCTAssertEqual($0 as? ConversionError, .voiceStopped(piece: 4))
        }
    }

    func testVoicesThatDoNotStart() throws {
        let none = StandInFactory(workers: 3)
        none.failures = 3
        XCTAssertThrowsError(try AudioConversion(pieces: Self.pieces(10), factory: none).run(into: MemoryWriter())) {
            XCTAssertEqual($0 as? ConversionError, .voiceUnavailable)
        }
        // the voices that started do the work
        let some = StandInFactory(workers: 3)
        some.failures = 2
        let writer = MemoryWriter()
        let summary = try AudioConversion(pieces: Self.pieces(10), factory: some).run(into: writer)
        XCTAssertEqual(summary.workers, 1)
        XCTAssertEqual(writer.samples.filter { $0 != 0 }.count, (0..<10).reduce(0) { $0 + some.length($1) })
    }

    func testNothingToSay() throws {
        let factory = StandInFactory(workers: 2)
        factory.length = { _ in 0 }
        XCTAssertThrowsError(try AudioConversion(pieces: Self.pieces(4), factory: factory).run(into: MemoryWriter())) {
            XCTAssertEqual($0 as? ConversionError, .noSpeech)
        }
        XCTAssertThrowsError(try AudioConversion(text: " \n\n ", factory: factory).run(into: MemoryWriter())) {
            XCTAssertEqual($0 as? ConversionError, .noText)
        }
    }

    func testAWriteErrorStopsTheConversion() throws {
        let writer = MemoryWriter()
        writer.failAfter = 5000
        XCTAssertThrowsError(try AudioConversion(pieces: Self.pieces(30), factory: StandInFactory(workers: 3)).run(into: writer)) {
            XCTAssertEqual(($0 as? CocoaError)?.code, .fileWriteOutOfSpace)
        }
    }

    // MARK: - Fasih's voices, end to end

    static let bilingual = """
    بسم الله الرحمن الرحيم. هذا كتاب صغير لتجربة تحويل النص إلى ملف صوتي، بأصوات فصيح العربية.
    The second paragraph is in English, read by the voice for other languages.

    وفي الفقرة الثالثة أرقام وتواريخ: ولد في 15 كانون الثاني 1990، والسعر 40 دولارًا. ثم تعود العربية إلى آخر الكلام.
    """

    func testArabicAndEnglishToWAVWithAseel() throws {
        let settings = FasihSettings()
        let factory = EngineRendererFactory(voice: ConversionVoice(voice: "Aseel"), settings: settings)
        XCTAssertFalse(factory.isPremium)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-e2e-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        var files: [[Float]] = []
        for workers in [1, 3] {
            let url = dir.appendingPathComponent("book-\(workers).wav")
            let writer = try AudioFileWriters.make(AudioFileSettings(format: .wav), url: url, sampleRate: factory.sampleRate)
            let conversion = AudioConversion(text: Self.bilingual, factory: factory, workers: workers)
            XCTAssertEqual(conversion.pieces.count, 3)
            let start = Date()
            let summary = try conversion.run(into: writer)
            try writer.finish()
            print(String(format: "[convert] %d worker(s): %.1f s of speech in %.2f s", workers, summary.audioSeconds,
                         Date().timeIntervalSince(start)))
            // about 22 seconds of speech: a plausible length for the text at the normal rate
            XCTAssertGreaterThan(summary.audioSeconds, 10)
            XCTAssertLessThan(summary.audioSeconds, 45)
            let f = try AVAudioFile(forReading: url)
            XCTAssertEqual(f.fileFormat.sampleRate, 24000)
            XCTAssertEqual(Double(f.length) / 24000, summary.audioSeconds, accuracy: 1e-6)
            let buf = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)))
            try f.read(into: buf)
            let samples = Array(UnsafeBufferPointer(start: buf.floatChannelData![0], count: Int(buf.frameLength)))
            XCTAssertGreaterThan(EncoderTests.rms(samples), 0.02, "not silent")
            // every second of the file but the pauses has sound: speech all along, nothing dropped
            let seconds = stride(from: 0, to: samples.count - 24000, by: 24000).map { EncoderTests.rms(samples[$0..<$0 + 24000]) }
            XCTAssertGreaterThan(Double(seconds.filter { $0 > 0.01 }.count) / Double(seconds.count), 0.8)
            files.append(samples)
        }
        // the voices speak each piece alone: one voice or three give the same file
        XCTAssertEqual(files[0].count, files[1].count)
        XCTAssertEqual(files[0], files[1])
    }

    // MARK: - the pauses between sentences and paragraphs (Fasih 2.22)

    /// Speaks each text as 0.2 s of sound and 150 ms of silence, as the voices end a sentence (tests/test_convert.py's
    /// FakeSynth); records what it was given.
    final class SentenceVoice: PieceRendererFactory, PieceRenderer, @unchecked Sendable {
        let sampleRate = 24000
        let maximumWorkers = 2
        private let lock = NSLock()
        private(set) var said: [String] = []
        static let voiced = [Int16]((0..<4800).map { $0 % 2 == 0 ? 3000 : -3000 })
        static let tail = [Int16](repeating: 0, count: 3600)
        func makeRenderer() throws -> PieceRenderer { self }
        func render(_ text: String, cancel: CancelToken, output: (UnsafeBufferPointer<Int16>) -> Void) throws {
            lock.lock(); said.append(text); lock.unlock()
            Self.voiced.withUnsafeBufferPointer(output)
            Self.tail.withUnsafeBufferPointer(output)
        }
    }

    /// tests/test_convert.py (4445b1a): `trim_tail` and `by_sentence`.
    func testTrimTailAndSentences() {
        let quietTail = [Int16]((0..<3600).map { $0 % 2 == 0 ? 40 : -40 })   // a near-silent end counts as silence
        let v = SentenceVoice.voiced
        XCTAssertEqual(AudioConversion.trimTail(v + quietTail + SentenceVoice.tail, sampleRate: 24000).count, v.count + 480,
                       "the sound and 20 ms of the silence after it")
        XCTAssertEqual(AudioConversion.trimTail(v + SentenceVoice.tail, sampleRate: 24000), v + [Int16](repeating: 0, count: 480))
        XCTAssertEqual(AudioConversion.trimTail(SentenceVoice.tail, sampleRate: 24000), [], "silence alone: nothing")
        XCTAssertEqual(AudioConversion.trimTail(v, sampleRate: 24000), v)
        let split: (String) -> [String] = { $0.replacingOccurrences(of: ". ", with: ".|").components(separatedBy: "|") }
        XCTAssertEqual(AudioConversion.bySentence([TextPiece("أ. ب. ج.", endsParagraph: true), TextPiece("د.", endsParagraph: false)],
                                                  split: split),
                       [TextPiece("أ.", endsParagraph: false), TextPiece("ب.", endsParagraph: false), TextPiece("ج.", endsParagraph: true),
                        TextPiece("د.", endsParagraph: false)])
        // the default cut is the voice's own (`_sentences`), so each sentence is diacritized as when it is read aloud
        let two = "ذهب الطالب إلى المدرسة صباحا وقرأ ثلاثة كتب. ثم عاد إلى البيت بعد الظهر وتناول الغداء.\n"
            + "وفي المساء كتب رسالة طويلة إلى صديقه. وقبل أن ينام راجع دروس الغد كلها."
        XCTAssertEqual(AudioConversion.bySentence(TextPieces.split(two)).map(\.text),
                       two.components(separatedBy: "\n").flatMap { Segmentation.sentences($0) }.map { $0.trimmingCharacters(in: .whitespaces) })
        XCTAssertEqual(AudioConversion.bySentence(TextPieces.split(two)).count, 4)
        XCTAssertEqual(AudioConversion.Pauses(sentence: 7, paragraph: 3000).valid, .init(sentence: nil, paragraph: 3000))
        XCTAssertEqual(AudioConversion.Pauses.standard, .init(sentence: nil, paragraph: 600))
    }

    /// 2.23's "Longest piece of a sentence": with a pause between sentences, a sentence is cut as the voice cuts it when it
    /// reads, at the user's limit (`_sentences`; 0: whole); without one, the pieces are `book_text`'s, whatever the limit
    /// (each voice then cuts its piece at the limit itself: `EngineRendererFactory` and `NeuralRendererFactory` take it from
    /// the settings).
    func testThePieceLimitCutsLongSentences() throws {
        let clauses = ["ذهب الطالب إلى المكتبة في الصباح الباكر", "وقرأ كتابا طويلا عن تاريخ العلوم عند العرب",
                       "ثم كتب ملخصا لما تعلمه في دفتره الصغير"]
        let sentence = (clauses + clauses + clauses + clauses).joined(separator: "، ") + "."
        let text = sentence + " هذه جملة قصيرة بعدها تكفي للقراءة."
        let pauses = AudioConversion.Pauses(sentence: 300, paragraph: 600)
        let factory = StandInFactory(workers: 1)
        func pieces(_ limit: Int) -> [String] {
            AudioConversion(text: text, factory: factory, pauses: pauses, pieceLimit: limit).pieces.map(\.text)
        }
        XCTAssertEqual(pieces(0), [sentence, "هذه جملة قصيرة بعدها تكفي للقراءة."])
        XCTAssertEqual(pieces(400), AudioConversion(text: text, factory: factory, pauses: pauses).pieces.map(\.text), "the default")
        for limit in [100, 400] {
            let want = Segmentation.sentences(text, limit: limit).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            XCTAssertEqual(pieces(limit), want, "limit \(limit)")
            XCTAssertLessThanOrEqual(pieces(limit).map(\.unicodeScalars.count).max() ?? 0, limit)
        }
        XCTAssertGreaterThan(pieces(100).count, pieces(400).count)
        XCTAssertGreaterThan(pieces(400).count, 2)
        // without a pause between sentences: book_text's pieces (at most 600 characters), the same for every limit
        let plain = AudioConversion(text: text, factory: factory, pauses: .standard, pieceLimit: 0).pieces
        XCTAssertEqual(plain, AudioConversion(text: text, factory: factory, pauses: .standard, pieceLimit: 100).pieces)
        XCTAssertEqual(plain, TextPieces.split(text))
        // the settings carry the limit to every voice of a conversion
        var settings = FasihSettings()
        settings.pieceLimit = 150
        XCTAssertEqual(settings.speakOptions(forSystem: false).pieceLimit, 150)
    }

    /// tests/test_convert.py's `fake_run`: the silence between sentences and paragraphs, as chosen. (As before, none
    /// after the last piece.)
    func testPauses() throws {
        let text = "أ. ب. ج.\nد. هـ."
        let split: (String) -> [String] = { $0.replacingOccurrences(of: ". ", with: ".|").components(separatedBy: "|") }
        func run(_ pauses: AudioConversion.Pauses) throws -> (ms: Int, said: [String]) {
            let voice = SentenceVoice()
            var pieces = TextPieces.split(text)
            if pauses.sentence != nil { pieces = AudioConversion.bySentence(pieces, split: split) }
            let writer = MemoryWriter()
            _ = try AudioConversion(pieces: pieces, factory: voice, pauses: pauses).run(into: writer)
            return (writer.samples.count * 1000 / 24000, voice.said.sorted())
        }
        let own = try run(.voice)
        XCTAssertEqual(own.said, ["أ. ب. ج.", "د. هـ."], "the voice's own pauses: a paragraph in one piece")
        XCTAssertEqual(own.ms, 2 * 350, "nothing added")
        XCTAssertEqual(try run(.standard).ms, 2 * 220 + 600, "600 ms after a paragraph in place of the voice's own")
        let one = try run(.init(sentence: 1000, paragraph: 2000))
        XCTAssertEqual(one.said, ["أ.", "ب.", "ج.", "د.", "هـ."].sorted(), "each sentence alone")
        XCTAssertEqual(one.ms, 5 * 220 + 3 * 1000 + 2000)
        XCTAssertEqual(try run(.init(sentence: 100, paragraph: 100)).ms, 5 * 220 + 4 * 100, "the voice's own 150 ms replaced")
    }

    /// With Fasih's voice: 1.5 s between sentences and 3 s between paragraphs are the longest silences, and the
    /// voice's own pauses make the file shorter than the standard pauses.
    func testPausesWithAVoice() throws {
        let two = "ذهب الطالب إلى المدرسة صباحا وقرأ ثلاثة كتب. ثم عاد إلى البيت بعد الظهر وتناول الغداء.\n"
            + "وفي المساء كتب رسالة طويلة إلى صديقه. وقبل أن ينام راجع دروس الغد كلها."
        let factory = EngineRendererFactory(voice: ConversionVoice(voice: "Aseel"), settings: FasihSettings())
        func run(_ pauses: AudioConversion.Pauses) throws -> [Int16] {
            let writer = MemoryWriter()
            _ = try AudioConversion(text: two, factory: factory, workers: 2, pauses: pauses).run(into: writer)
            return writer.samples
        }
        let paused = try run(.init(sentence: 1500, paragraph: 3000))
        var runs: [Int] = [], cur = 0
        for x in paused {
            if x >= -96 && x <= 96 { cur += 1 } else { if cur > 0 { runs.append(cur * 1000 / 24000) }; cur = 0 }
        }
        let longest = runs.sorted(by: >).prefix(3)
        XCTAssertEqual(longest.filter { (3000...3060).contains($0) }.count, 1, "\(longest)")
        XCTAssertEqual(longest.filter { (1500...1560).contains($0) }.count, 2, "\(longest)")
        XCTAssertLessThan(try run(.voice).count, try run(.standard).count)
    }

    func testVoiceSettingsChangeTheSpeech() throws {
        let text = "هذه جملة قصيرة لتجربة سرعة الكلام."
        func seconds(_ voice: ConversionVoice) throws -> Double {
            let factory = EngineRendererFactory(voice: voice, settings: FasihSettings())
            return try AudioConversion(text: text, factory: factory, workers: 1).run(into: MemoryWriter()).audioSeconds
        }
        let normal = try seconds(ConversionVoice(voice: "Riad"))
        let fast = try seconds(ConversionVoice(voice: "Riad", rate: 80))
        let boosted = try seconds(ConversionVoice(voice: "Riad", rateBoost: true))
        XCTAssertLessThan(fast, normal * 0.85)
        XCTAssertLessThan(boosted, normal * 0.6)
        // a voice that is not installed: the add-on's fallback, Aseel
        XCTAssertGreaterThan(try seconds(ConversionVoice(voice: "Nobody")), 1)
    }
}
