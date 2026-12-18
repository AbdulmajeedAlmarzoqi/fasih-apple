import Darwin
import XCTest
import FasihPBT
import FasihTextSupport
@testable import FasihText

/// Fasih 2.23's text changes against the original Python at upstream 8216663 (Tests/Corpus/*_v223.txt): the name of God
/// joining the word before it (also when written with the wasla) and its fixed vowels before a punctuation mark,
/// اللهم keeping its long a at a pause, English AM. and p.m. ending a sentence, and no sentence cut at a dot after a
/// digit.
final class V223PipelineTests: XCTestCase {
    func run(_ golden: String, _ change: (inout ArabicPipeline.Options) -> Void = { _ in }) throws {
        var o = ArabicPipeline.Options()
        o.diacritizer = .rawi           // ref.py's default
        change(&o)
        let p = PipelineTests.pipeline
        try Golden.check(golden) { p.process($0, options: o) }
    }

    func testRawi() throws { try run("pipeline_v223_rawi") }
    func testRawiBarq() throws { try run("pipeline_v223_rawi_barq") { $0.diacritizer = .rawiBarq } }
    func testBarq() throws { try run("pipeline_v223_barq") { $0.diacritizer = .barq } }
    func testFullCase() throws { try run("pipeline_v223_fullcase") { $0.fullCase = true } }
    func testNoPause() throws { try run("pipeline_v223_nowaqf") { $0.pausalEnding = false } }
    func testProofreading() throws { try run("pipeline_v223_proofing") { $0.proofreading = true } }

    /// ar_prep (9aba726): مِنَ ٱللَّه with its helping vowel, عَلَى ٱللَّه with a short vowel, اللَّهُمَّ keeps its fatha at a pause.
    func testArPrep() throws {
        try Golden.check("ar_prep.mark_wasl.v223", ArPrep.markWasl)
        try Golden.check("ar_prep.pausal_ending.v223", ArPrep.pausalEnding)
        try Golden.check("ar_prep.light_case.v223", ArPrep.lightCase)
        XCTAssertEqual(ArPrep.markWasl("مِنْ ٱللَّهِ"), "مِنَ ٱللَّهِ")
        XCTAssertEqual(ArPrep.markWasl("عَلَى ٱللَّهِ"), "عَلَ ٱللَّهِ")
        XCTAssertEqual(ArPrep.markWasl("فِي ٱللَّهِ"), "فِ ٱللَّهِ")
        XCTAssertEqual(ArPrep.pausalEnding("اللَّهُمَّ."), "اللَّهُمَّ.")
        XCTAssertEqual(ArPrep.pausalEnding("رَبُّنَا."), "رَبُّنَا.")
    }

    /// Standard spelling (395b082, test_phonon.py): for a Phonon voice a long vowel before hamzat al-wasl keeps its written
    /// letter, and the helping vowel is given all the same; Fasih's own voices still get the spoken short vowel.
    func testStandardSpelling() {
        XCTAssertEqual(ArPrep.markWasl("فِي الْبَيْتِ"), "فِ ٱلْبَيْتِ")
        XCTAssertEqual(ArPrep.markWasl("فِي الْبَيْتِ", shorten: false), "فِي ٱلْبَيْتِ")
        XCTAssertEqual(ArPrep.markWasl("مِنْ الْبَيْتِ", shorten: false), "مِنَ ٱلْبَيْتِ")
        XCTAssertEqual(ArPrep.markWasl("عَلَى ٱللَّهِ", shorten: false), "عَلَى ٱللَّهِ")
        var o = ArabicPipeline.Options()
        let p = PipelineTests.pipeline
        XCTAssertTrue(p.process("ذَهَبْتُ إِلَى الْبَيْتِ.", options: o).contains("إِلَ ٱلْبَيْت"))
        o.standardSpelling = true
        XCTAssertTrue(p.process("ذَهَبْتُ إِلَى الْبَيْتِ.", options: o).contains("إِلَى ٱلْبَيْت"))
    }

    /// A Phonon voice set to read with its own diacritics (`skip_diacritizer`, 2.23): no diacritizer and no fixed words;
    /// the writer's harakat, numbers in words, the pausal ending and the written spelling before hamzat al-wasl stay. The
    /// outputs are upstream's (ref.py process --opt skip_diacritizer=true --opt standard_spelling=true, at bfc7d59).
    func testOwnDiacritics() {
        var o = ArabicPipeline.Options()
        o.diacritizer = .rawi
        o.standardSpelling = true
        o.skipDiacritizer = true
        let p = PipelineTests.pipeline
        let upstream = [
            ("ذهب الولد إلى المدرسة", "ذهب ٱلولد إلى ٱلمدرسة"),
            ("هذا كتاب", "هذا كتاب"),
            ("كَتَبَ الوَلَدُ الدَّرْسَ.", "كَتَبَ ٱلوَلَدُ ٱلدَّرْس."),
            ("عندي 3 كتب", "عندِي ثلاثة كتب"),
            ("قال الله تعالى في كتابه", "قال ٱلله تعالى فِي كتابه"),
            ("في البيت كتاب جميل.", "فِي ٱلبيت كتاب جميل."),
        ]
        for (input, want) in upstream {
            XCTAssertEqual(p.process(input, options: o), want)
        }
        // without the setting, Fasih's harakat
        o.skipDiacritizer = false
        XCTAssertNotEqual(p.process("ذهب الولد إلى المدرسة", options: o), "ذهب ٱلولد إلى ٱلمدرسة")
    }

    /// ar_g2p (4e17712): the name of God before a punctuation mark (اللهم. الله،) gets its fixed vowels too.
    func testFixedVowelsOfTheName() throws {
        try Golden.check("ar_g2p._fix_allah_diacritics.v223", G2P.fixAllahDiacritics)
        XCTAssertEqual(G2P.fixAllahDiacritics("اللهم."), "اللَّهُمَّ.")
        // (since bf60fdb, 954851b: after a prefix the alif is a wasla)
        XCTAssertEqual(G2P.fixAllahDiacritics("الله، والله"), "اللَّه، وَ\u{0671}للَّه")
        XCTAssertEqual(G2P.fixAllahDiacritics("(لله)"), "(لِلَّه)")
        XCTAssertEqual(G2P.fixAllahDiacritics("الإله"), "الإله", "a word merely holding the letters is left alone")
    }
}

/// Rawi's int8 weights (5cb16f2).
final class V223RawiTests: XCTestCase {
    /// Fasih 2.23 ships Rawi's weights as int8 with one scale per row (RAWN version 3, 2.5 MB instead of 9.7): the file
    /// is upstream's own, and the goldens above and in every Rawi test come from its answers. Worked out into floats at
    /// load, the weights stay in purgeable memory that is volatile between runs, so loading the model adds next to
    /// nothing to the process's footprint (about 9.4 MB if they were kept as ordinary memory).
    func testRawiInt8() throws {
        let url = TashkeelTests.models.appendingPathComponent("rawi_fasih.rawn")
        let head = try XCTUnwrap(FileHandle(forReadingFrom: url).read(upToCount: 8))
        XCTAssertEqual(Array(head), Array("RAWN".utf8) + [3, 0, 0, 0], "RAWN version 3")
        XCTAssertLessThan(try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int), 2_600_000)
        let before = Self.footprintMB()
        let rawi = try XCTUnwrap(RawiDiacritizer(modelURL: url, vocabURL: TashkeelTests.models.appendingPathComponent("rawi_vocab.json")))
        XCTAssertLessThan(Self.footprintMB() - before, 3, "the weights are volatile while no run is in progress")
        XCTAssertEqual(Tashkeel.strip(rawi.diacritize("ذهب الولد إلى المدرسة")), "ذهب الولد إلى المدرسة")
        XCTAssertNotEqual(rawi.diacritize("ذهب الولد إلى المدرسة"), "ذهب الولد إلى المدرسة")
    }

    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let r = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return r == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
    }
}

final class V223DriverTests: XCTestCase {
    var homographs: EnHomographs { PipelineTests.pipeline.englishHomographs }

    /// en_prep (c6e764b, issue 16): a clock time's AM. or p.m. that ends a sentence keeps the full stop.
    func testClockAtTheEndOfASentence() throws {
        try Golden.checkJSON("en_prep.prepare.v223") { (try? EnPrep.prepareChecked($0)) ?? Golden.Raised() }
        try Golden.check("driver.en.english_v223") { Segmentation.en($0) }
        try Golden.check("driver.en_us.english_v223") { Segmentation.en($0, homographs: self.homographs, dayFirst: false) }
        try Golden.check("driver.en_bilingual.english_v223") { Segmentation.enBilingual($0, homographs: self.homographs) }
        // tests/test_arabic.py
        XCTAssertEqual(EnPrep.prepare("It's 9:30 AM. See you then."), "It's nine thirty A M. See you then.")
        XCTAssertEqual(EnPrep.prepare("The meeting is at 3:05 p.m. We will start."), "The meeting is at three oh five P M. We will start.")
        XCTAssertEqual(EnPrep.prepare("At 9:30 a.m. sharp."), "At nine thirty A M sharp.")
        XCTAssertEqual(EnPrep.prepare("9:00 a.m."), "nine A M.")
    }

    /// The driver's `_sentences` (00d337c, issue 15): no cut at a dot after a digit, so an ordinal keeps its reading.
    func testNoCutAfterADigit() throws {
        for (golden, fn) in [("driver.sentences.v223", { Segmentation.sentences($0) }), ("driver.sentence_groups.v223", { Segmentation.sentenceGroups($0) })]
            as [(String, (String) -> [String])] {
            for c in try Golden.load(golden) {
                XCTAssertEqual(fn(c.input), c.output as? [String], "\(golden): \(c.input)")
            }
        }
        // tests/test_arabic.py
        XCTAssertEqual(Segmentation.sentences("Bu bina Osmanlı döneminde yapıldı ve 21. yüzyılın başında onarıldı.").count, 1)
        XCTAssertEqual(Segmentation.sentences("هذه جملة أولى طويلة بما يكفي. وهذه جملة ثانية طويلة أيضا.").count, 2)
    }
}
