import XCTest
import FasihPBT
import FasihTextSupport
@testable import FasihText

/// Fasih 2.21 and 2.22's text changes against the original Python at upstream d849ae6 (Tests/Corpus/*_v222.txt): mixed
/// Arabic and Latin text (a long run of numbers, Arabic-Indic numbers before Latin text and their AM/PM, the Arabic
/// percent sign), light case on hamza, hamzat al-wasl after two prefixes, a number sent alone after English text, a
/// message of only punctuation, and English ordinals, clock times and short weekday and month names.
final class V222PipelineTests: XCTestCase {
    func run(_ golden: String, _ change: (inout ArabicPipeline.Options) -> Void = { _ in }) throws {
        var o = ArabicPipeline.Options()
        o.diacritizer = .rawi           // ref.py's default
        change(&o)
        let p = PipelineTests.pipeline
        try Golden.check(golden) { p.process($0, options: o) }
    }

    func testRawi() throws { try run("pipeline_v222_rawi") }
    func testRawiBarq() throws { try run("pipeline_v222_rawi_barq") { $0.diacritizer = .rawiBarq } }
    func testBarq() throws { try run("pipeline_v222_barq") { $0.diacritizer = .barq } }
    func testMixedArabic() throws { try run("pipeline_v222_mixed_arabic") { $0.mixedPriority = .arabic } }
    func testMixedSecondary() throws { try run("pipeline_v222_mixed_secondary") { $0.mixedPriority = .secondary } }

    /// tests/test_arabic.py (d3a5b66, audit H1): an 8 KB run of numbers joined by commas is read in well under a second;
    /// the island's number was tried again from every position of the run.
    func testLongRunOfNumbersIsFast() {
        for tail in [",x", ", x", " \u{0628}", ""] {
            let s = "\u{0628} " + Array(repeating: "1", count: 4000).joined(separator: ",") + tail
            let start = Date()
            _ = ArabicPipeline.protect(s, mode: .auto)
            _ = ArabicPipeline.protect(s, mode: .secondary)
            XCTAssertLessThan(Date().timeIntervalSince(start), 0.25, "then \(tail.debugDescription)")
        }
        // and through the whole pipeline
        var o = ArabicPipeline.Options()
        o.diacritizer = .barq
        let line = "القائمة: " + Array(repeating: "1", count: 4000).joined(separator: ",") + ",x"
        let start = Date()
        _ = PipelineTests.pipeline.process(line, options: o)
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }

    /// tests/test_arabic.py (d3a5b66, audit H3): the island's number is ASCII digits only.
    func testIslands() {
        for (src, want) in [("\u{0661}\u{0662}:\u{0663}\u{0660} PM", ["PM"]), ("\u{0665} PM", ["PM"]), ("\u{0663}.\u{0665} GB", ["GB"]),
                            ("5 PM", ["5 PM"]), ("12:30 PM", ["12:30 PM"]), ("iPhone 15 Pro", ["iPhone 15 Pro"]),
                            ("1,000 USD", ["1,000 USD"])] {
            XCTAssertEqual(ArabicPipeline.island.findall(src), want, src)
        }
        XCTAssertEqual(ArabicPipeline.protect("\u{0639}\u{0646}\u{062F}\u{064A} \u{0664}\u{0665}", mode: .secondary).1, [],
                       "secondary first: an Arabic-Indic number stays with the Arabic voice")
        XCTAssertEqual(ArabicPipeline.protect("\u{0639}\u{0646}\u{062F}\u{064A} 45", mode: .secondary).1, ["45"],
                       "secondary first: an ASCII number goes to the other voice")
        XCTAssertEqual(ArabicPipeline.arabicAttached("\u{0627}\u{0644}\u{0645}\u{0648}\u{0639}\u{062F} \u{0661}\u{0662}:\u{0663}\u{0660} PM"),
                       "\u{0627}\u{0644}\u{0645}\u{0648}\u{0639}\u{062F} \u{0661}\u{0662}:\u{0663}\u{0660} \u{0645}\u{0633}\u{0627}\u{0621}\u{064B}",
                       "a time in Arabic-Indic digits keeps its PM in Arabic")
        XCTAssertEqual(ArabicPipeline.arabicAttached("\u{0627}\u{0644}\u{0645}\u{0648}\u{0639}\u{062F} 5 PM"),
                       "\u{0627}\u{0644}\u{0645}\u{0648}\u{0639}\u{062F} 5 PM", "a bare ASCII 5 PM is left to the English voice")
    }

    /// The Arabic percent sign now has a reading of its own in ar_textnorm (98e13b4); the app's own rule for percentages
    /// (`percentSigns`) still reads a sign typed before the number after it in Arabic text, and leaves Latin text
    /// without Arabic as it is (Turkish says the sign first).
    func testPercentSigns() {
        var o = ArabicPipeline.Options()
        o.diacritizer = .barq
        let p = PipelineTests.pipeline
        func said(_ s: String) -> String { Tashkeel.strip(p.process(s, options: o)) }
        for text in ["نسبة 50٪ من الطلاب", "نسبة ٥٠٪ من الطلاب", "نسبة 50% من الطلاب", "بلغت النسبة ٪٥٠ تقريبا",
                     "بلغت النسبة %50 تقريبا", "بلغت النسبة ٥٠ ٪ تقريبا"] {
            XCTAssertTrue(said(text).contains("خمسون بالمئة"), "\(text): \(said(text))")
        }
        XCTAssertTrue(said("رمز ٪ وحده").contains("بالمئة"), said("رمز ٪ وحده"))
        XCTAssertEqual(ArabicPipeline.percentSigns("İndirim %50 bugün"), "İndirim %50 bugün")
        XCTAssertEqual(ArabicPipeline.percentSigns("İndirim ٪50 bugün"), "İndirim %50 bugün")
        XCTAssertEqual(ArabicPipeline.percentSigns("البطارية ٥٠٪"), "البطارية ٥٠%")
    }
}

final class V222DriverTests: XCTestCase {
    var homographs: EnHomographs { PipelineTests.pipeline.englishHomographs }

    /// `_attach_lone_numbers` (98e13b4): a number sent alone after English text stays with it.
    func testListNumbers() throws {
        typealias D = V22DriverTests
        try Golden.checkJSON("driver.attach_lone_numbers.sequences_v222") { D.plain(D.attach(D.pieces($0))) }
        try Golden.checkJSON("driver.attach_lone_numbers_arabic_first.sequences_v222") {
            D.plain(D.attach(D.pieces($0), arabicFirst: true))
        }
        // tests/test_arabic.py
        XCTAssertEqual(D.attach([.text("Page "), .text("5"), .text("افتح")]), [.text("Page 5"), .text("افتح")])
        XCTAssertEqual(D.attach([.text("الصفحة "), .text("5")]), [.text("الصفحة "), .text("5")])
        XCTAssertEqual(D.attach([.text("Page"), .text("5"), .text(" of 9")]), [.text("Page"), .text("5 of 9")])
    }

    /// `_engine_tidy` (d7bb154): a message that is only punctuation is no longer emptied.
    func testOnlyPunctuation() throws {
        try Golden.check("driver.engine_tidy.punct_v222", Segmentation.engineTidy)
        try Golden.check("driver.say.punct_v222") { Segmentation.messageTexts([$0])[0] }
        for (src, want) in [("...", "..."), ("؟", "؟"), (" - ", " - "), (": \"كان أمة", " \"كان أمة"), ("... السلام عليكم", " السلام عليكم")] {
            XCTAssertEqual(Segmentation.engineTidy(src), want, src)
        }
    }

    /// en_prep (68a1966): ordinals, clock times, short weekday and month names in dates.
    func testEnglish() throws {
        try Golden.checkJSON("en_prep.prepare.v222") { (try? EnPrep.prepareChecked($0)) ?? Golden.Raised() }
        try Golden.check("driver.en.english_v222") { Segmentation.en($0) }
        try Golden.check("driver.en_us.english_v222") { Segmentation.en($0, homographs: self.homographs, dayFirst: false) }
        try Golden.check("driver.en_bilingual.english_v222") { Segmentation.enBilingual($0, homographs: self.homographs) }
        // tests/test_arabic.py
        for (text, want) in [("21st", "twenty-first"), ("12th", "twelfth"), ("the 2st thing", "the 2st thing"),
                             ("at 10:45", "at ten forty-five"), ("3:05 pm", "three oh five P M"), ("9:00 a.m.", "nine A M."),   // 2.23: the stop stays
                             ("at 15:00", "at fifteen hundred"), ("10:45:30", "10:45:30"),
                             ("Mon, Dec 16, 2026", "Monday, December sixteenth, twenty twenty-six"),
                             ("Open Mon-Fri.", "Open Monday to Friday."), ("Fri, Sat and Sun", "Friday, Saturday and Sunday"),
                             ("See you Fri. Bring food.", "See you Friday. Bring food."), ("Due 5 Jan.", "Due the fifth of January."),
                             ("I sat in the sun", "I sat in the sun"), ("Jan Smith", "Jan Smith"), ("We wed in Jan.", "We wed in Jan.")] {
            XCTAssertEqual(EnPrep.prepare(text), want, text)
        }
    }
}

/// The diacritizer (1c5cbea): when Rawi does not answer, Barq vowels the text instead of it being read bare, and a
/// lasting failure is noted once; when Barq cannot load, Rawi is used and that is noted.
final class V222DiacritizerTests: XCTestCase {
    /// A stand-in for Barq, as upstream's test has one.
    final class FakeBarq: DiacritizerBackend, @unchecked Sendable {
        let id = "shams"
        var calls: [String] = []
        func diacritize(_ text: String) -> String {
            calls.append(text)
            return text.replacingOccurrences(of: "كتب", with: "كَتَبَ")
        }
    }

    static let models = PipelineTests.resources.appendingPathComponent("Models")

    func rawi() throws -> RawiDiacritizer {
        try XCTUnwrap(RawiDiacritizer(modelURL: Self.models.appendingPathComponent("rawi_fasih.rawn"),
                                      vocabURL: Self.models.appendingPathComponent("rawi_vocab.json")))
    }

    /// tests/test_arabic.py's cases.
    func testBarqStandsInForRawi() throws {
        let r = try rawi()
        let barq = FakeBarq()
        var noted = 0
        r.fallback = { barq }
        r.onLastingFailure = { noted += 1 }
        r.notAnswering = true
        XCTAssertEqual(r.diacritize("كتب"), "كَتَبَ", "Rawi not answering: Barq vowels the text")
        XCTAssertEqual(barq.calls, ["كتب"], "Barq is given the text without harakat")
        XCTAssertEqual(noted, 0, "one missed answer is not noted")
        for _ in 0..<6 { _ = r.diacritize("كتب") }
        XCTAssertEqual(noted, 1, "a lasting Rawi failure is noted once")
        // Rawi answers again: a later lasting failure is noted again
        r.notAnswering = false
        XCTAssertNotEqual(r.diacritize("ذهب الولد"), "ذهب الولد")
        r.notAnswering = true
        for _ in 0..<5 { _ = r.diacritize("كتب") }
        XCTAssertEqual(noted, 2)
        // no Barq installed: the text as it is
        r.fallback = { nil }
        XCTAssertEqual(r.diacritize("كتب"), "كتب")
        // Rawi + Barq: its partner stands in
        let hybrid = RawiDiacritizer(hybridOf: r, partner: barq)
        hybrid.notAnswering = true
        XCTAssertEqual(hybrid.diacritize("كتب"), "كَتَبَ")
    }

    /// The pipeline notes a change of diacritizer the user did not choose, once, for the app's log.
    func testNotices() throws {
        let empty = FileManager.default.temporaryDirectory.appendingPathComponent("V222DiacritizerTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: empty) }
        // Barq cannot load (no barq.tash): Rawi is used, and that is noted once
        try FileManager.default.copyItem(at: Self.models.appendingPathComponent("rawi_fasih.rawn"), to: empty.appendingPathComponent("rawi_fasih.rawn"))
        try FileManager.default.copyItem(at: Self.models.appendingPathComponent("rawi_vocab.json"), to: empty.appendingPathComponent("rawi_vocab.json"))
        let noBarq = ArabicPipeline(textResources: PipelineTests.resources.appendingPathComponent("Text"), models: empty)
        XCTAssertEqual(noBarq.backend(.barq)?.id, "rawi")
        XCTAssertEqual(noBarq.backend(.rawiBarq)?.id, "rawi")
        XCTAssertEqual(noBarq.takeNotice(), .barqUnavailable)
        XCTAssertNil(noBarq.takeNotice())
        // Rawi cannot load: Barq diacritizes for it rather than nothing
        let noRawi = FileManager.default.temporaryDirectory.appendingPathComponent("V222DiacritizerTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: noRawi, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: noRawi) }
        try FileManager.default.copyItem(at: Self.models.appendingPathComponent("barq.tash"), to: noRawi.appendingPathComponent("barq.tash"))
        let p = ArabicPipeline(textResources: PipelineTests.resources.appendingPathComponent("Text"), models: noRawi)
        XCTAssertEqual(p.backend(.rawi)?.id, "shams")
        XCTAssertEqual(p.takeNotice(), .rawiStandIn)
        var o = ArabicPipeline.Options()
        o.diacritizer = .rawi
        o.shortTextBarq = false
        let said = p.process("ذهب الولد إلى المدرسة في الصباح الباكر وكان الجو جميلا جدا", options: o)
        XCTAssertTrue(said.unicodeScalars.contains { (0x064B...0x0652).contains($0.value) }, said)
        // the pipeline's own Rawi gets Barq as its stand-in
        let full = ArabicPipeline(textResources: PipelineTests.resources.appendingPathComponent("Text"), models: Self.models)
        let r = try XCTUnwrap(full.backend(.rawi) as? RawiDiacritizer)
        r.notAnswering = true
        defer { r.notAnswering = false }
        let out = r.diacritize("ذهب الولد إلى المدرسة")
        XCTAssertNotEqual(out, "ذهب الولد إلى المدرسة", "Barq vowels it")
        for _ in 0..<5 { _ = r.diacritize("كتب الولد") }
        XCTAssertEqual(full.takeNotice(), .rawiStandIn)
        XCTAssertNil(full.takeNotice())
        XCTAssertEqual(DiacritizerNotice.rawiStandIn.logLine, "diacritizer: Rawi is not answering; Barq diacritizes instead")
    }
}
