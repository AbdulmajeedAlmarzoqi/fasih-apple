import FasihKit
@testable import FasihTrainer
import Foundation
import XCTest

/// The trainer's pieces that need no reference run: names, transcripts, text preparation. The expected texts are the
/// original's (scripts/bi_prep.py, make_ssml.py, full_labels.py) for the same input.
final class TrainerUnitTests: XCTestCase {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    override class func setUp() {
        FasihPaths.overrideBundleData = repo.appendingPathComponent("Resources")
    }

    func folder() throws -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-trainer-unit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: u) }
        return u
    }

    func touch(_ u: URL, _ text: String = "") throws {
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: u, atomically: true, encoding: .utf8)
    }

    func testKeys() {
        XCTAssertEqual(CorpusScan.key("wavs/00012.WAV"), "12")
        XCTAssertEqual(CorpusScan.key("a\\b\\Clip_A.flac"), "clip_a")
        XCTAssertEqual(CorpusScan.key(" \"x.wav\" "), "x")
        XCTAssertEqual(CorpusScan.key("٠٠٧"), "7")
        XCTAssertEqual(CorpusScan.key("000"), "0")
    }

    func testCSV() {
        XCTAssertEqual(CSV.parse("file_name,text\n\"a.wav\",\"Hello, world\"\nb.wav,\"He said \"\"hi\"\"\""),
                       [["file_name", "text"], ["a.wav", "Hello, world"], ["b.wav", "He said \"hi\""]])
        XCTAssertEqual(CSV.parse("x,\"\""), [["x", ""]])
    }

    func testTableWithHeaderAndSidecars() throws {
        let d = try folder()
        for i in 1...4 { try touch(d.appendingPathComponent("wavs/\(String(format: "%05d", i)).wav")) }
        // LJSpeech style: id | as written | normalized (the last text column wins)
        try touch(d.appendingPathComponent("metadata.csv"), "00001|Dr. Smith|Doctor Smith\n00002|2 cats|two cats\n00003|Hi there|Hi there\n00009|lost|lost\n")
        var s = try CorpusScan.scan([d], extractTo: try folder())
        XCTAssertEqual(s.method, .table)
        XCTAssertEqual(s.items.map(\.text), ["Doctor Smith", "two cats", "Hi there"])
        XCTAssertEqual(s.unmatchedAudio.map(\.lastPathComponent), ["00004.wav"])
        XCTAssertEqual(s.unmatchedText, 1)
        // a text file per recording: more pairs than the table, so it wins
        for i in 1...4 { try touch(d.appendingPathComponent("wavs/\(String(format: "%05d", i)).txt"), "  line \n \(i) ") }
        s = try CorpusScan.scan([d], extractTo: try folder())
        XCTAssertEqual(s.method, .sidecar)
        XCTAssertEqual(s.items.map(\.text), ["line 1", "line 2", "line 3", "line 4"])
        XCTAssertEqual(s.unmatchedText, 0)
    }

    func testJSONLinesAndPlainLists() throws {
        let d = try folder()
        for n in ["a", "b", "c"] { try touch(d.appendingPathComponent("clips/\(n).mp3")) }
        try touch(d.appendingPathComponent("manifest.jsonl"),
                  "{\"audio_filepath\": \"clips/a.mp3\", \"text\": \"alpha\"}\n{\"audio\": {\"path\": \"b.mp3\"}, \"sentence\": \"beta\"}\n")
        var s = try CorpusScan.scan([d], extractTo: try folder())
        XCTAssertEqual(s.method, .json)
        XCTAssertEqual(s.items.map(\.text), ["alpha", "beta"])
        // numbered recordings with a plain list of sentences, from 1
        let e = try folder()
        for i in [1, 2, 10] { try touch(e.appendingPathComponent("\(i).wav")) }
        try touch(e.appendingPathComponent("script.txt"), (1...10).map { "sentence \($0)" }.joined(separator: "\n"))
        s = try CorpusScan.scan([e], extractTo: try folder())
        XCTAssertEqual(s.method, .lines)
        XCTAssertEqual(s.items.map(\.text), ["sentence 1", "sentence 2", "sentence 10"])
    }

    func testZipInsideFolder() throws {
        let d = try folder(), src = try folder()
        try touch(src.appendingPathComponent("rec/1.wav"))
        try touch(src.appendingPathComponent("rec/1.txt"), "zipped")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        p.currentDirectoryURL = src
        p.arguments = ["-qr", d.appendingPathComponent("corpus.zip").path, "rec"]
        try p.run(); p.waitUntilExit()
        let s = try CorpusScan.scan([d], extractTo: try folder())
        XCTAssertEqual(s.items.map(\.text), ["zipped"])
    }

    func testTrainingTextAsTheOriginal() {
        XCTAssertEqual(BiPrep.trainingText("افتح الWindows 11 الآن."), "افتح ٱلِ Windows eleven ٱلآن.")
        XCTAssertEqual(BiPrep.trainingText("وَNVDA قارئ شاشة؟"), "وَ NVDA قارئ شاشة؟")
        XCTAssertEqual(BiPrep.trainingText("بالـWindows وF10 وMP3"), "بِٱلْ Windows وَ F ten وَ MP three")
        XCTAssertEqual(BiPrep.trainingText("لِلْEnglish teachers"), "لِلْ English teachers")
        XCTAssertEqual(BiPrep.trainingText("كتبتُ الرسالةَ في Word ثم أرسلتها!"), "كتبتُ ٱلرسالةَ فِي Word ثم أرسلتها!")
        XCTAssertEqual(TrainingText.sentence("Hello there. How are you? Fine!", .english), "Hello there, How are you, Fine!")
        // 2.23 (sentence_ends.py): a stop before a lowercase word is not a sentence end
        XCTAssertEqual(TrainingText.sentence("One. Two... three", .english), "One, Two... three")
        XCTAssertEqual(TrainingText.sentence("Bonjour. Comment ça va ? Très bien.", .french), "Bonjour, Comment ça va , Très bien.")
        XCTAssertEqual(TrainingText.sentence("Il a 3 chats.", .french), "Il a trois chats.")
        XCTAssertEqual(TrainingText.sentence("ذَهَبَ الوَلَدُ إلى المَدرَسَةِ. ثُمَّ عادَ؟ نَعَم.", .arabic), "ذَهَبَ ٱلوَلَدُ إلى ٱلمَدرَسَةِ، ثُمَّ عادَ، نَعَم.")
        XCTAssertEqual(TrainingText.sentence("قالَ: اِسْتَمِعْ! هذا مُهِمٌّ", .arabic), "قالَ: اِسْتَمِعْ، هذا مُهِمٌّ")
        XCTAssertEqual(TrainingText.alignedSentence("ذَهَبَ الوَلَدُ إلى المَدرَسَةِ. ثُمَّ عادَ؟ نَعَم.", .arabic), "ذَهَبَ ٱلوَلَدُ إلى ٱلمَدرَسَةِ. ثُمَّ عادَ؟ نَعَم.")
    }

    /// scripts/sentence_ends.py (2.23), which make_ssml.py and full_labels.py share: the original's results for the same
    /// lines (abbreviations, initials, digits on both sides, what may start a sentence, and casefold's lengths).
    func testSentenceEndsAsTheOriginal() {
        func same(_ a: String, _ b: String, _ m: String) {
            XCTAssertTrue(a.unicodeScalars.elementsEqual(b.unicodeScalars), "\(m): got «\(a)», want «\(b)»")
        }
        for (line, want) in [
            ("Hello there. How are you? Fine!", "Hello there, How are you, Fine!"),
            ("Mr. Smith arrived at 5 p.m. today. He left.", "Mr. Smith arrived at 5 p.m. today, He left."),
            ("He met J. Smith. Then he left.", "He met J. Smith, Then he left."),
            ("See Fig. 3. It shows e.g. Data. Done.", "See Fig. 3, It shows e.g. Data, Done."),
            ("It was 5. 6 is next.", "It was 5. 6 is next."),
            ("Vol. II. The end.", "Vol. II, The end."),
            ("straße. Wir", "straße, Wir"), ("STRASSE. Das", "STRASSE, Das"), ("ß. A", "ß, A"), ("İ. A", "İ, A"),
            ("Hello. \"Quote\" here. (Bracket) too. «Guillemets» yes.", "Hello, \"Quote\" here, (Bracket) too, «Guillemets» yes."),
            ("He said: no. No way. Etc. And so on.", "He said: no. No way, Etc. And so on."),
            ("A.B.C. Next one.", "A.B.C. Next one."), ("Done.  Two spaces.", "Done,  Two spaces."), ("End!? Next.", "End, Next."),
        ] {
            same(SentenceEnds.endsToCommas(line), want, line)
            same(TrainingText.sentence(line, .english), want, line)
        }
        for (line, want) in [
            ("ذَهَبَ الوَلَدُ إلى المَدرَسَةِ. ثُمَّ عادَ؟ نَعَم.", "ذَهَبَ ٱلوَلَدُ إلى ٱلمَدرَسَةِ، ثُمَّ عادَ، نَعَم."),
            ("قالَ: اِسْتَمِعْ! هذا مُهِمٌّ", "قالَ: اِسْتَمِعْ، هذا مُهِمٌّ"),
            ("قال د. أحمد. ثم ذهب.", "قال د. أحمد، ثم ذهب."),
            ("العدد ٣. ٤ بعده.", "العدد ٣. ٤ بعده."),
            ("اقرأ الفقرة 5. 6 بعدها.", "اقرأ ٱلفقرة 5. 6 بعدها."),
            ("انتهى. Hello there.", "انتهى، Hello there."),
            ("انتهى۔ بعد", "انتهى، بعد"), ("سؤال؟ «جواب»", "سؤال، «جواب»"), ("جملة. ،ثم", "جملة، ،ثم"),
        ] {
            same(TrainingText.sentence(line, .arabic), want, line)
        }
        same(TrainingText.sentence("M. Dupont est là. Il parle.", .french), "Monsieur Dupont est là, Il parle.", "French")
    }

    func testNpyHeaderAsNumpy() {
        // np.save of an int32 array of shape (675, 4): a 118-byte header, data at byte 128
        let h = Npy.header(descr: "<i4", shape: [675, 4])
        XCTAssertEqual(h.count, 128)
        XCTAssertEqual(Array(h.suffix(1)), [0x0A])
    }
}
