@testable import FasihEngine
@testable import FasihKit
import FasihText
import Foundation
import XCTest

/// Fasih 2.2's `_other_prep` in the engine: text for a German, Norwegian or Turkish voice goes through its language's
/// front end (numbers, dates, times and abbreviations in words); a voice of another language gets the text as it is.
/// A bundled voice is listed with another language for the test, as no voice of these languages is bundled.
final class OtherLanguagesRoutingTests: XCTestCase {
    override class func setUp() { EngineTests.setUp() }

    let routing = V21RoutingTests()

    func messages(as language: String, _ ssml: String) throws -> [String] {
        let e = try XCTUnwrap(SynthesisHost.shared.currentEngine(settings: FasihSettings()))
        let old = e.language(of: "Elise")
        e.setLanguage(language, of: "Elise")
        defer { e.setLanguage(old, of: "Elise") }
        return try routing.messages(ssml)
    }

    func testGermanVoice() throws {
        let out = try messages(as: "de", #"<speak xml:lang="de">Am 3. Oktober um 14:30 Uhr kostet es 3,50 €.</speak>"#)
        XCTAssertTrue(out.contains { $0.hasPrefix("Elise:") && $0.contains("Am dritten Oktober um vierzehn Uhr dreißig kostet es drei Euro fünfzig.") },
                      "\(out)")
    }

    /// Norwegian voices are Bokmål (nb); the add-on reads a voice listed as no or nn with Bokmål's front end too.
    func testNorwegianVoice() throws {
        for lang in ["nb_NO", "no"] {
            let out = try messages(as: lang, #"<speak xml:lang="\#(lang.prefix(2))">Vi møtes kl. 14.30 den 17. mai.</speak>"#)
            XCTAssertTrue(out.contains { $0.hasPrefix("Elise:") && $0.contains("Vi møtes klokka fjorten tretti den syttende mai.") },
                          "\(lang): \(out)")
        }
    }

    func testTurkishVoice() throws {
        let out = try messages(as: "tr_TR", #"<speak xml:lang="tr">2023'te 3. sınıf 1.250 TL indirim aldı.</speak>"#)
        XCTAssertTrue(out.contains { $0.hasPrefix("Elise:") && $0.contains("iki bin yirmi üçte üçüncü sınıf bin iki yüz elli lira indirim aldı.") },
                      "\(out)")
    }

    /// Whole sentences as a screen reader sends them, with dates, ordinals and amounts (the trained voices' check, in
    /// OtherLanguagesVoiceTests, speaks the same).
    func testSentences() throws {
        let cases = [
            ("de", "Am 3. Oktober 2026 um 14:30 Uhr kostet das Ticket 12,50 € und 21 Personen kommen.",
             "Am dritten Oktober zwei tausend sechs und zwanzig um vierzehn Uhr dreißig kostet das Ticket zwölf Euro fünfzig und ein und zwanzig Personen kommen."),
            ("nb_NO", "Den 17.05.2026 kl. 14.30 koster billetten 1 250 kr, og 21 personer kommer.",
             "Den syttende mai to tusen og tjueseks klokka fjorten tretti koster billetten tusen to hundre og femti kroner, og tjueen personer kommer."),
            ("tr_TR", "21. yüzyılın 3. kitabı 12.10.2026 tarihinde saat 14:30'da 1.250 TL ile 2023'te basıldı.",
             "yirmi birinci yüzyılın üçüncü kitabı on iki Ekim iki bin yirmi altı tarihinde saat on dört otuz'da bin iki yüz elli lira ile iki bin yirmi üçte basıldı."),
        ]
        for (lang, text, said) in cases {
            let out = try messages(as: lang, "<speak xml:lang=\"\(lang.prefix(2))\">\(text)</speak>")
            XCTAssertTrue(out.contains { $0.hasPrefix("Elise:") && $0.contains(said) }, "\(lang): \(out)")
        }
    }

    /// A voice of a language without a front end of its own reads the text as written.
    func testOtherLanguagesUnchanged() throws {
        let out = try messages(as: "ru_RU", #"<speak xml:lang="ru">Am 3. Oktober</speak>"#)
        XCTAssertTrue(out.contains { $0.hasPrefix("Elise:") && $0.contains("Am 3. Oktober") }, "\(out)")
    }
}
