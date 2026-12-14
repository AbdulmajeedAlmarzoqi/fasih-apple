@testable import FasihEngine
@testable import FasihKit
import FasihText
import Foundation
import XCTest

/// Fasih 2.2's routing and engine changes (the driver's `speak`, `_voice_for_language`, `SpeakText.__call__`), the
/// settings that reach the pipeline, the pronunciation dictionary file and Word documents.
final class V22RoutingTests: XCTestCase {
    override class func setUp() { EngineTests.setUp() }

    let routing = V21RoutingTests()

    func engine() throws -> SpeechEngine { try XCTUnwrap(SynthesisHost.shared.currentEngine(settings: FasihSettings())) }

    /// An English list item's number is read in English with its item (a67b1f5, issue #3), unless Arabic is chosen
    /// first for mixed text.
    func testListNumberJoinsItsItem() throws {
        let out = try routing.messages(SpeechSequence(items: [.text("1. "), .text("Open the file menu.")]))
        XCTAssertTrue(out.contains { $0.hasPrefix("Bdl:") && $0.contains("1. Open the file menu.") }, "\(out)")
        XCTAssertFalse(out.contains { $0.hasPrefix("Aseel:") }, "\(out)")
        var arabicFirst = SpeakOptions()
        arabicFirst.pipeline.mixedPriority = .arabic
        let apart = try routing.messages(SpeechSequence(items: [.text("1. "), .text("Open the file menu.")]), options: arabicFirst)
        XCTAssertTrue(apart.contains { $0.hasPrefix("Aseel:") }, "\(apart)")
    }

    /// Slash dates follow the voice's English (db5df14): the American voice reads month first.
    func testAmericanDates() throws {
        let lang = try XCTUnwrap(try engine().language(of: "Bdl")).lowercased()
        XCTAssertFalse(lang.contains("gb") || lang.hasPrefix("ar"), lang)
        let out = try routing.messages(#"<speak xml:lang="en-US">Due 04/12/2026 at noon.</speak>"#)
        XCTAssertTrue(out.contains { $0.hasPrefix("Bdl:") && $0.contains("April twelfth") }, "\(out)")
    }

    /// A region is matched first (fdb0628): en-GB finds a British voice before an American one.
    func testRegionIsMatchedFirst() throws {
        let e = try engine()
        let old = e.language(of: "Elise")
        e.setLanguage("en_GB", of: "Elise")
        defer { e.setLanguage(old, of: "Elise") }
        XCTAssertEqual(e.voiceForLanguage("en-GB", options: SpeakOptions()), "Elise")
        XCTAssertEqual(e.voiceForLanguage("en-US", options: SpeakOptions()), "Bdl")
        XCTAssertNotNil(e.voiceForLanguage("en", options: SpeakOptions()))
        XCTAssertNil(e.voiceForLanguage("ar-SA", options: SpeakOptions()))
    }

    /// Bilingual voices: NASA and headings in capitals read as words (b82e95c), the homograph keys (27ac367).
    func testBilingualEnglish() throws {
        let out = try routing.bilingualMessages("قال NASA ثم read it yesterday")
        XCTAssertTrue(out.allSatisfy { $0.hasPrefix("Aseel:") }, "\(out)")
        XCTAssertTrue(out.joined().contains("Nasa"), "\(out)")
    }

    /// `_fallback_ssml`: the SSML tried again when the engine refuses a message (22e7ec9).
    func testFallbackSSML() throws {
        let golden = EngineTests.root.appendingPathComponent("Tests/Golden/driver.fallback_ssml.v22.jsonl")
        let lines = try String(contentsOf: golden, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.count, 3)
        for line in lines {
            let obj = try JSONSerialization.jsonObject(with: Data(line.utf8)) as! [String: String]
            XCTAssertEqual(SpeechEngine.fallbackSSML(obj["in"]!).unicodeScalars.map(\.value),
                           obj["out"]!.unicodeScalars.map(\.value), obj["in"]!)
        }
    }

    /// The new settings decode with their defaults from settings written before them, and reach the pipeline
    /// (`options["proofing"]`, `options["textnorm"]`).
    func testSettings() throws {
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(FasihSettings())) as! [String: Any]
        for k in ["proofreading", "countedNouns", "datesInWords", "hijriDates", "timesInWords", "currencyInWords",
                  "expandAbbreviations", "expandHonorifics", "codesDigitByDigit"] {
            XCTAssertNotNil(json.removeValue(forKey: k), k)
        }
        let s = try JSONDecoder().decode(FasihSettings.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(s, FasihSettings())
        XCTAssertFalse(s.proofreading)
        XCTAssertFalse(s.hijriDates)
        XCTAssertTrue(s.countedNouns && s.datesInWords && s.timesInWords && s.currencyInWords && s.expandAbbreviations
                      && s.expandHonorifics && s.codesDigitByDigit)
        XCTAssertEqual(s.pipelineOptions, ArabicPipeline.Options())
        var t = FasihSettings()
        t.proofreading = true
        t.countedNouns = false
        t.hijriDates = true
        t.codesDigitByDigit = false
        let o = t.pipelineOptions
        XCTAssertTrue(o.proofreading)
        XCTAssertFalse(o.textnorm.counted)
        XCTAssertTrue(o.textnorm.hijri)
        XCTAssertFalse(o.textnorm.phone)
        XCTAssertTrue(o.textnorm.dates)
    }

    /// A dictionary file that cannot be read is kept aside, not replaced by an empty list (56237df).
    func testDamagedDictionaryIsKept() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-dic-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("user-dic.json")
        try Data("[{\"original\": \"x\", ".utf8).write(to: url)
        let d = PronunciationDictionary(url: url)
        XCTAssertTrue(d.isDamaged)
        XCTAssertEqual(d.entries, [])
        XCTAssertNil(PronunciationDictionary.decodeChecked(Data("{}".utf8)))
        XCTAssertEqual(PronunciationDictionary.decodeChecked(Data("[]".utf8)), [])
        d.add(DictionaryEntry(original: "جبران", replacement: "جُبْرَان"))
        XCTAssertEqual(try String(contentsOf: d.damagedURL, encoding: .utf8), "[{\"original\": \"x\", ")
        XCTAssertFalse(d.isDamaged)
        XCTAssertEqual(d.entries.map(\.original), ["جبران"])
    }

    /// tests/test_arabic.py (7079e59): a .docx without its field codes or deleted text.
    func testWordDocumentText() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-docx-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("f.docx")
        let xml = #"<w:document><w:body><w:p><w:r><w:t>صفحة </w:t></w:r><w:r><w:fldChar w:fldCharType="begin"/></w:r>"#
            + #"<w:r><w:instrText xml:space="preserve"> PAGE </w:instrText></w:r><w:r><w:fldChar w:fldCharType="separate"/></w:r>"#
            + #"<w:r><w:t>7</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r><w:del><w:r><w:delText>محذوف</w:delText></w:r></w:del></w:p></w:body></w:document>"#
        let zip = try ZipWriter(url: url)
        try zip.addData(Data(xml.utf8), as: "word/document.xml")
        try zip.finish()
        XCTAssertEqual(try WordDocument.text(contentsOf: url), "صفحة 7\n")
        XCTAssertEqual(WordDocument.text(ofDocumentXML: "<w:p><w:r><w:t>a</w:t></w:r><w:r><w:tab/></w:r><w:r><w:t>&amp;b</w:t></w:r></w:p>"),
                       "a\t&b\n")
    }
}
