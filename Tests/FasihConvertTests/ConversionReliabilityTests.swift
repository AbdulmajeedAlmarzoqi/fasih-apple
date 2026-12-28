import FasihEngine
import FasihKit
import FasihNeural
@testable import FasihConvert
import XCTest

final class ConversionReliabilityTests: XCTestCase {
    private func temporaryJournal() throws -> ConversionJournal {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-resume-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return ConversionJournal(key: "check", folder: folder)
    }

    func testCancelBeforeLastJournalPieceFinishesIsNotSuccess() throws {
        let journal = try temporaryJournal()
        let first = AudioConversion(pieces: ConversionTests.five, factory: ConversionTests.Reader())
        first.journal = journal
        _ = try first.run(into: ConversionTests.MemoryWriter())
        let reader = ConversionTests.Reader()
        let resumed = AudioConversion(pieces: ConversionTests.five, factory: reader)
        resumed.journal = journal
        XCTAssertThrowsError(try resumed.run(into: ConversionTests.MemoryWriter()) { p in
            if p.fraction == 1 { resumed.cancel() }
        }) { XCTAssertEqual($0 as? ConversionError, .cancelled) }
        XCTAssertEqual(journal.kept().pieces, 5)
        XCTAssertTrue(reader.said.isEmpty)
    }

    func testCancelDuringMissingTailRetriesIt() throws {
        let journal = try temporaryJournal()
        let broken = ConversionTests.Reader()
        broken.bad = ["ب.", "ج."]
        let first = AudioConversion(pieces: ConversionTests.five, factory: broken)
        first.journal = journal
        XCTAssertThrowsError(try first.run(into: ConversionTests.MemoryWriter()) { p in
            if p.piecesDone == 3 { first.cancel() }
        }) { XCTAssertEqual($0 as? ConversionError, .cancelled) }
        XCTAssertEqual(journal.kept().pieces, 1)
        let resumed = AudioConversion(pieces: ConversionTests.five, factory: ConversionTests.Reader())
        resumed.journal = journal
        let out = ConversionTests.MemoryWriter(), direct = ConversionTests.MemoryWriter()
        XCTAssertTrue(try resumed.run(into: out).missing.isEmpty)
        _ = try AudioConversion(pieces: ConversionTests.five, factory: ConversionTests.Reader()).run(into: direct)
        XCTAssertEqual(out.samples, direct.samples)
    }

    func testPauseOnlyFileIsNotOfferedAgain() throws {
        let journal = try temporaryJournal()
        journal.open(pieces: 2, weight: 2)
        journal.keep(.init(index: 0, weight: 1, sound: [], silence: 12000, missing: ["0"]))
        journal.keep(.init(index: 1, weight: 1, sound: [0, 0], silence: 0))
        journal.close()
        let resumed = AudioConversion(pieces: ConversionTests.pieces(2), factory: ConversionTests.Reader())
        resumed.journal = journal
        XCTAssertThrowsError(try resumed.run(into: ConversionTests.MemoryWriter())) {
            XCTAssertEqual($0 as? ConversionError, .noSpeech)
        }
        XCTAssertEqual(journal.kept().pieces, 0)
    }
}

extension NeuralConversionTests {
    /// The audio converter must pass marked numbers and speech settings through the live driver's
    /// routing, including when both the primary and secondary voices are neural.
    func testSecondaryNumbersAndRateReachNeuralConversion() throws {
        let store = try installed(["mixer80", "en-mixer80", "vocos22"])
        let ar = "neural:mixer80:0", en = "neural:en-mixer80:0"
        let voice = ConversionVoice(voice: ar, secondaryVoice: en)
        var settings = FasihSettings()
        settings.numbersVoice = .secondary
        var messages = [(String, String)]()
        SpeechEngine.messageObserver = { messages.append(($0, $1)) }
        defer { SpeechEngine.messageObserver = nil }
        func speak(_ text: String, rate: Int) throws -> Int {
            settings.secondaryRate = rate
            let renderer = try NeuralRendererFactory(voice: voice, settings: settings, store: store).makeRenderer()
            var n = 0
            try renderer.render(text, cancel: CancelToken()) { n += $0.count }
            return n
        }
        XCTAssertGreaterThan(try speak("الغرفة 5 والباب", rate: 50), 1000)
        XCTAssertTrue(messages.contains { $0.0 == en && ($0.1.contains("5") || $0.1.contains("five")) }, "\(messages)")
        XCTAssertTrue(messages.contains { $0.0 == ar })
        let slow = try speak("Hello, my friend. This is an English sentence.", rate: 20)
        let fast = try speak("Hello, my friend. This is an English sentence.", rate: 85)
        XCTAssertGreaterThan(slow, fast * 3 / 2)
    }
}
