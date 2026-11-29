import FasihEngine
@testable import FasihKit
import Foundation
import XCTest

/// Word, sentence and paragraph markers: the words the engine speaks found in the request's
/// text, as Speak Screen's highlighting and `willSpeakRangeOfSpeechString` need them.
final class WordMarkerTests: XCTestCase {
    override class func setUp() {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        FasihPaths.overrideBundleData = root.appendingPathComponent("Resources")
        FasihPaths.overrideSupport = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-tests-\(UUID().uuidString)")
    }

    private func words(_ events: [WordAligner.Event], in text: String) -> [String] {
        events.compactMap { if case .word(let r) = $0 { return (text as NSString).substring(with: r) } else { return nil } }
    }

    func testDiacritizedWordsAreFound() {
        let text = "ذهب الولد إلى المدرسة."
        let a = WordAligner(text: text)
        var found: [String] = []
        for spoken in ["ذَهَبَ", "ٱلْوَلَدُ", "إِلَى", "ٱلْمَدْرَسَةِ."] { found += words(a.events(forSpoken: spoken), in: text) }
        XCTAssertEqual(found, ["ذهب", "الولد", "إلى", "المدرسة"])
    }

    func testNumbersAndReplacedWordsAreMarkedOnce() {
        let text = "في عام 2026 زارت NASA القمر"
        let a = WordAligner(text: text)
        var found: [String] = []
        // the number said in words, the name replaced by the dictionary
        for spoken in ["فِي", "عَامِ", "أَلْفَيْنِ", "وَسِتَّةٍ", "وَعِشْرِينَ", "زَارَتْ", "نَاسَا", "ٱلْقَمَرَ"] {
            found += words(a.events(forSpoken: spoken), in: text)
        }
        XCTAssertEqual(found, ["في", "عام", "2026", "زارت", "NASA", "القمر"])
    }

    func testLatinWordsAndPunctuation() {
        let text = "اضغط Ctrl+C لنسخ النص، ثم Hello world!"
        let a = WordAligner(text: text)
        var found: [String] = []
        for spoken in ["اِضْغَطْ", "Ctrl", "+", "C", "لِنَسْخِ", "ٱلنَّصِّ،", "ثُمَّ", "Hello", "world!"] {
            found += words(a.events(forSpoken: spoken), in: text)
        }
        XCTAssertEqual(found, ["اضغط", "Ctrl", "C", "لنسخ", "النص", "ثم", "Hello", "world"])
    }

    /// RHVoice's English voice reads Ctrl+C and report.pdf as one word each (testPrintSpokenWords).
    func testOneSpokenWordForSeveralWritten() {
        let text = "اضغط Ctrl+C لنسخ النص، ثم افتح ملف report.pdf"
        let a = WordAligner(text: text)
        var found: [String] = []
        for spoken in ["اضْغِطْ", "Ctrl+C", "لِنُسْخِ", "ٱلنَّصّ،", "ثُمَّ", "ٱفْتَحْ", "مِلَفَّ", "report.pdf"] {
            found += words(a.events(forSpoken: spoken), in: text)
        }
        XCTAssertEqual(found, ["اضغط", "Ctrl+C", "لنسخ", "النص", "ثم", "افتح", "ملف", "report.pdf"])
    }

    func testSentencesAndParagraphsStartWithTheirFirstWord() {
        let text = "السلام عليكم. مرحبا بكم.\nفقرة ثانية."
        let a = WordAligner(text: text)
        var kinds: [String] = []
        for spoken in ["اَلسَّلَامُ", "عَلَيْكُمْ", "مَرْحَبًا", "بِكُمْ", "فِقْرَةٌ", "ثَانِيَةٌ"] {
            for e in a.events(forSpoken: spoken) {
                switch e {
                case .paragraph: kinds.append("P")
                case .sentence: kinds.append("S")
                case .word: kinds.append("w")
                }
            }
        }
        XCTAssertEqual(kinds.joined(), "PSwwSwwPSww")
    }

    func testLongVowelShortenedBeforeWasl() {
        let text = "ذهبوا إلى المدرسة في الصباح"
        let a = WordAligner(text: text)
        var found: [String] = []
        for spoken in ["ذَهَبُ", "إِلَ", "ٱلْمَدْرَسَةِ", "فِ", "ٱلصَّبَاحِ"] { found += words(a.events(forSpoken: spoken), in: text) }
        XCTAssertEqual(found, ["ذهبوا", "إلى", "المدرسة", "في", "الصباح"])
    }

    /// What the pipeline makes of these, as the engine says them (testPrintSpokenWords).
    func testPipelineForms() {
        let text = "كتبوا الدرس. يا أبا الحسن. يوم 12 من شهر 3 عام 2026م."
        let a = WordAligner(text: text)
        var found: [String] = []
        for spoken in ["كَتَبُ", "ٱلدَّرْس.", "يَا", "أَبَ", "ٱلْحَسَن.", "يَوْمَ", "ٱثْنَا", "عَشَرَ", "مِنْ", "شَهْر", "ثَلَاثَةِ",
                       "عَام", "أَلْفَيْن", "وَسِتَّةٍ", "وَعِشْرِينَ", "مِيلَادِي."] {
            found += words(a.events(forSpoken: spoken), in: text)
        }
        XCTAssertEqual(found, ["كتبوا", "الدرس", "يا", "أبا", "الحسن", "يوم", "12", "من", "شهر", "3", "عام", "2026م"])
    }

    /// The system takes a marker's range as one of the SSML it sent: a range of the text is
    /// moved past the tags before it and over the entities in it.
    func testRangesInTheSSML() {
        let ssml = #"<speak><prosody rate="120%">أول <mark name="m"/>ثاني &amp; ثالث</prosody></speak>"#
        let seq = SSMLReader.read(ssml)
        XCTAssertEqual(seq.sourceText, "أول ثاني & ثالث")
        let ns = ssml as NSString, text = seq.sourceText as NSString
        for word in ["أول", "ثاني", "&", "ثالث"] {
            XCTAssertEqual(ns.substring(with: seq.ssmlRange(of: text.range(of: word))),
                           word == "&" ? "&amp;" : word)
        }
        XCTAssertEqual(ns.substring(with: seq.ssmlRange(of: NSRange(location: 0, length: text.length))),
                       #"أول <mark name="m"/>ثاني &amp; ثالث"#)
        // CDATA as it is, comments left out
        let other = SSMLReader.read("<speak><!-- x -->a<![CDATA[<b>]]>c</speak>")
        XCTAssertEqual(other.sourceText, "a<b>c")
    }

    /// Finding words must not delay speech: VoiceOver sends a request for every move.
    func testAlignerIsQuick() {
        let text = "زر موافق، مفعّل، اضغط مرتين للتفعيل"
        let start = Date()
        for _ in 0..<200 {
            let a = WordAligner(text: text)
            _ = a.events(forSpoken: "زِرّ")
        }
        let ms = Date().timeIntervalSince(start) * 1000 / 200
        print("[aligner] \(String(format: "%.3f", ms)) ms per request")
        XCTAssertLessThan(ms, 2)
    }

    func testAWordThatMatchesNothingMovesNothingOn() {
        let text = "كتب الطالب الدرس"
        let a = WordAligner(text: text)
        XCTAssertEqual(words(a.events(forSpoken: "شيء"), in: text), [])
        XCTAssertEqual(words(a.events(forSpoken: "كَتَبَ"), in: text), ["كتب"])
    }

    final class SpokenWords: SpeechSink {
        var words: [String] = []
        func write(_ samples: [Int16]) {}
        func mark(_ name: String) {}
        func word(_ text: String, atFrame frame: Int) { words.append(text) }
    }

    func testPrintSpokenWords() throws {
        let engine = try XCTUnwrap(SynthesisHost.shared.currentEngine(settings: FasihSettings()))
        let sink = SpokenWords()
        engine.speak(SpeechSequence(text: "اضغط Ctrl+C لنسخ النص، ثم افتح ملف report.pdf"), primary: "Aseel",
                     options: SpeakOptions(), sink: sink, cancel: CancelToken())
        print("[spoken]", sink.words.joined(separator: " | "))
        XCTAssertFalse(sink.words.isEmpty)
    }

    /// The whole way: SSML as AVSpeechSynthesizer sends it, Fasih's engine, the audio queue.
    /// Every word of the text gets a marker, in order, at a frame inside the audio, and the
    /// sentences start where their first word does.
    func testMarkersFromTheEngine() throws {
        let text = "ذهب الولد إلى المدرسة في الساعة 7:30 صباحا. Hello world! ثم عاد إلى البيت."
        let ssml = "<speak><s>" + text + "</s></speak>"
        let sequence = SSMLReader.read(ssml)
        XCTAssertEqual(sequence.sourceText, text)
        let engine = try XCTUnwrap(SynthesisHost.shared.currentEngine(settings: FasihSettings()))
        let queue = AudioQueue(id: 1, request: sequence)
        engine.speak(sequence, primary: "Aseel", options: SpeakOptions(), sink: queue, cancel: CancelToken())
        queue.finish()
        var frames = 0
        let buffer = UnsafeMutablePointer<Float>.allocate(capacity: 4096)
        defer { buffer.deallocate() }
        while true {
            let r = queue.read(into: buffer, count: 4096)
            frames += r.frames
            if r.complete { break }
        }
        let markers = queue.takeMarkers()
        // the ranges are of the SSML, as the system takes them
        let ns = ssml as NSString
        let spoken = markers.compactMap { m -> String? in if case .word(let r) = m.kind { return ns.substring(with: r) } else { return nil } }
        print("[markers]", markers.map { m -> String in
            switch m.kind {
            case .word(let r): return "\(ns.substring(with: r))@\(m.frame)"
            case .sentence: return "S@\(m.frame)"
            case .paragraph: return "P@\(m.frame)"
            case .bookmark(let n): return "#\(n)@\(m.frame)"
            }
        }.joined(separator: " "))
        // 7:30 is two words to the tokenizer, and said as two (السابعة والنصف)
        XCTAssertEqual(spoken, ["ذهب", "الولد", "إلى", "المدرسة", "في", "الساعة", "7", "30", "صباحا", "Hello", "world", "ثم", "عاد", "إلى", "البيت"])
        XCTAssertEqual(markers.map(\.frame), markers.map(\.frame).sorted(), "markers in the order of the audio")
        XCTAssertTrue(markers.allSatisfy { $0.frame <= frames }, "every marker inside the audio (\(frames) frames)")
        let sentences = markers.filter { if case .sentence = $0.kind { return true } else { return false } }
        XCTAssertEqual(sentences.count, 3)
    }
}
