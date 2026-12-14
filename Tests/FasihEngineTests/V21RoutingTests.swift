@testable import FasihEngine
import FasihKit
import FasihText
import Foundation
import XCTest

/// Fasih 2.1's routing of text to the voices (the driver's `speak`): English for an English
/// voice through `_en` (homographs for American English), French letter names when spelling,
/// `_engine_tidy` and a spoken wasl alif at the start of each message, pieces of text kept
/// apart, and bilingual voices (language ArabicEnglish, listed as ar_EN) reading English
/// themselves through `_en_bilingual`.
final class V21RoutingTests: XCTestCase {
    override class func setUp() { EngineTests.setUp() }

    func engine() throws -> SpeechEngine { try XCTUnwrap(SynthesisHost.shared.currentEngine(settings: FasihSettings())) }

    /// The engine messages for a sequence, as "voice: text" with the SSML wrapper removed.
    func messages(_ sequence: SpeechSequence, options: SpeakOptions = SpeakOptions()) throws -> [String] {
        var out: [String] = []
        SpeechEngine.messageObserver = { voice, message in
            let body = message.replacingOccurrences(of: #"<speak version="1.0" xmlns="http://www.w3.org/2001/10/synthesis">"#, with: "")
                .replacingOccurrences(of: "</speak>", with: "")
            out.append("\(voice): \(body)")
        }
        defer { SpeechEngine.messageObserver = nil }
        try engine().speak(sequence, primary: "Aseel", options: options, sink: EngineTests.Collect(), cancel: CancelToken())
        return out
    }

    func messages(_ ssml: String, options: SpeakOptions = SpeakOptions()) throws -> [String] {
        try messages(SSMLReader.read(ssml.hasPrefix("<speak") ? ssml : "<speak>" + ssml + "</speak>"), options: options)
    }

    /// The same with Aseel listed as a bilingual voice.
    func bilingualMessages(_ ssml: String) throws -> [String] {
        let e = try engine()
        let old = e.language(of: "Aseel")
        e.setLanguage("ar_EN", of: "Aseel")
        defer { e.setLanguage(old, of: "Aseel") }
        XCTAssertTrue(e.isBilingual("Aseel"))
        return try messages(ssml)
    }

    func testVoicesAreNotBilingual() throws {
        let e = try engine()
        for v in ["Aseel", "Riad", "Bdl", "Elise"] { XCTAssertFalse(e.isBilingual(v), v) }
    }

    /// English text for an English voice goes through en_prep, with homographs for American
    /// English (Bdl's language has no "gb").
    func testEnglishVoiceGetsEnglishFrontEnd() throws {
        let lang = try XCTUnwrap(try engine().language(of: "Bdl")).lowercased()
        XCTAssertFalse(lang.contains("gb"), lang)
        let keys = try messages(#"<speak xml:lang="en-US">Press Ctrl+Alt+Del to restart.</speak>"#)
        XCTAssertTrue(keys.contains { $0.hasPrefix("Bdl:") && $0.contains("Control Alt Delete") }, "\(keys)")
        let read = try messages(#"<speak xml:lang="en-US">Read more</speak>"#)
        XCTAssertTrue(read.contains { $0.hasPrefix("Bdl:") && $0.contains("readpresent more") }, "\(read)")
        let money = try messages(#"<speak xml:lang="en-US">It costs $12.50 today.</speak>"#)
        XCTAssertTrue(money.contains { $0.hasPrefix("Bdl:") && $0.contains("12 dollars and 50 cents") }, "\(money)")
    }

    /// French text for a French voice goes through fr_prep (liaison, homographs); a spelled
    /// letter is named in French and read as a word.
    func testFrenchVoice() throws {
        var o = SpeakOptions()
        o.secondaryVoice = "Elise"
        let text = try messages(#"<speak xml:lang="fr-FR">Les poules du couvent couvent.</speak>"#, options: o)
        XCTAssertTrue(text.contains { $0.hasPrefix("Elise:") && $0.contains("couventvb") }, "\(text)")
        let w = try messages(#"<speak xml:lang="fr-FR"><say-as interpret-as="characters">W</say-as></speak>"#, options: o)
        XCTAssertEqual(w.map { $0.trimmingCharacters(in: .whitespaces) }, ["Elise: double vé"])
        let a = try messages(#"<say-as interpret-as="characters">é</say-as>"#, options: o)
        XCTAssertFalse(a.joined().contains("say-as"), "\(a)")
    }

    /// No silent sentences: a punctuation run standing on its own at the start of a message is
    /// removed, elsewhere it joins the word before it.
    func testPunctuationRunsAreTidied() throws {
        for (ssml, bad) in [("... السلام عليكم", "..."), (": كان يا ما كان", ":"), ("». يا أخي", "»")] {
            let out = try messages(ssml)
            XCTAssertFalse(out.isEmpty, ssml)
            let body = out[0].split(separator: ":", maxSplits: 1).last.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            XCTAssertFalse(body.hasPrefix(bad), "\(ssml) -> \(out)")
        }
        let alone = try messages("وصلنا إلى البيت ، ثم نمنا").joined()
        XCTAssertFalse(alone.contains(" ،"), alone)
    }

    /// Each message starts speech anew: a wasl alif at its start is spoken (a plain alif).
    func testWaslAtTheStartOfAMessage() throws {
        // the pipeline gives "OK ٱللَّه أَكْبَر": the Arabic is a message of its own, after Bdl's OK
        let out = try messages("OK الله أكبر")
        let arabic = try XCTUnwrap(out.first { $0.hasPrefix("Aseel:") }, "\(out)")
        XCTAssertFalse(arabic.contains("\u{0671}للَّه"), arabic)
        XCTAssertTrue(arabic.contains("\u{0627}للَّه"), arabic)
        XCTAssertEqual(SpeechEngine.messageItems([.characterMode(false), .text("ٱللَّه أَكْبَر"), .text("ٱلْيَوْم")]),
                       [.characterMode(false), .text("اللَّه أَكْبَر"), .text("ٱلْيَوْم")])
    }

    /// Pieces of text one after the other are kept apart ("addonone of").
    func testPiecesAreKeptApart() throws {
        let seq = SpeechSequence(items: [.text("Fasih.nvda-addon"), .text("1 of 4249")], language: "en-US")
        let out = try messages(seq).joined(separator: " | ")
        XCTAssertTrue(out.contains("addon 1 of 4249"), out)
    }

    // MARK: - bilingual voices

    func testBilingualReadsEnglishItself() throws {
        let out = try bilingualMessages("تحديث iOS 18 متاح الآن، عندي 3 files")
        XCTAssertTrue(out.allSatisfy { $0.hasPrefix("Aseel:") }, "\(out)")
        let all = out.joined()
        XCTAssertTrue(all.contains("i O S eighteen"), all)
        XCTAssertTrue(all.contains("three files"), all)
        XCTAssertFalse(all.contains("xml:lang"), all)
    }

    /// Fasih 2.2: text marked with a language goes to that language's voice, also with a bilingual voice (an
    /// explicit tag wins over its own English); unmarked Latin text stays with the bilingual voice.
    func testBilingualEnglishMarkedText() throws {
        let out = try bilingualMessages(#"<speak xml:lang="en-US">Go to https://example.com now</speak>"#)
        XCTAssertTrue(out.allSatisfy { $0.hasPrefix("Bdl:") }, "\(out)")
        XCTAssertTrue(out.joined().contains("H T T P S colon slash slash"), "\(out)")
        let unmarked = try bilingualMessages("Go to https://example.com now")
        XCTAssertTrue(unmarked.allSatisfy { $0.hasPrefix("Aseel:") }, "\(unmarked)")
    }

    /// Spelling with a bilingual voice: Latin letters named in English and read as words,
    /// Arabic letters and punctuation by their Arabic names.
    func testBilingualSpelling() throws {
        let a = try bilingualMessages(#"<say-as interpret-as="characters">A</say-as>"#)
        XCTAssertEqual(a.map { $0.trimmingCharacters(in: .whitespaces) }, ["Aseel: ay"])
        let w = try bilingualMessages(#"<say-as interpret-as="characters">w</say-as>"#)
        XCTAssertEqual(w.map { $0.trimmingCharacters(in: .whitespaces) }, ["Aseel: double you"])
        // (2.2: marked English is spelled by the English voice, the tag winning over the bilingual voice)
        let marked = try bilingualMessages(#"<speak xml:lang="en-US"><say-as interpret-as="characters">w</say-as></speak>"#)
        XCTAssertTrue(marked.allSatisfy { $0.hasPrefix("Bdl:") }, "\(marked)")
        let comma = try bilingualMessages(#"<speak xml:lang="en-US"><say-as interpret-as="characters">,</say-as></speak>"#)
        XCTAssertTrue(comma.joined().contains("فَاصِلَة"), "\(comma)")
        let ba = try bilingualMessages(#"<say-as interpret-as="characters">ب</say-as>"#)
        XCTAssertTrue(ba.joined().contains("بَاء"), "\(ba)")
    }

    /// A bilingual voice gets a pause in long Arabic stretches without punctuation
    /// (`long_run_breaks`); the other voices do not.
    func testBilingualLongRunBreaks() throws {
        let list = "اشترينا من السوق التفاح والبرتقال والموز والعنب والفراولة والبطيخ والخوخ والمشمش والكرز والتين والرمان والليمون والجوز واللوز والفستق والبندق"
        let commas = { (s: String) in s.unicodeScalars.filter { $0 == "\u{060C}" }.count }
        let plain = try messages(list).joined()
        let bilingual = try bilingualMessages(list).joined()
        XCTAssertGreaterThan(commas(bilingual), commas(plain), "\(plain)\n\(bilingual)")
    }
}
