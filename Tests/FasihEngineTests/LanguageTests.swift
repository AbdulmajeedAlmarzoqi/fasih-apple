@testable import FasihEngine
@testable import FasihKit
import Foundation
import XCTest

/// Text in other languages: what VoiceOver marks with a language (what is typed on an English
/// keyboard) and what the engine recognizes itself, and the languages Fasih's voices declare.
final class LanguageTests: XCTestCase {
    override class func setUp() { EngineTests.setUp() }
    let input = VoiceOverInputTests()

    /// Typing on an English keyboard: letters, digits and words go to the English voice.
    func testEnglishMarkedTextIsReadInEnglish() throws {
        for ssml in [#"<speak xml:lang="en-US"><say-as interpret-as="characters">a</say-as></speak>"#,
                     #"<speak xml:lang="en-US"><say-as interpret-as="characters">2</say-as></speak>"#,
                     #"<speak xml:lang="en-US">2</speak>"#, #"<speak xml:lang="en-US">hello</speak>"#,
                     #"<speak><lang xml:lang="en-SA">25%</lang></speak>"#] {
            let messages = try input.messages(String(ssml.dropFirst(7).dropLast(8)), language: ssml)
            XCTAssertFalse(messages.isEmpty, ssml)
            XCTAssertTrue(messages.allSatisfy { $0.hasPrefix("Bdl:") }, "\(ssml) -> \(messages)")
        }
    }

    /// Punctuation typed on an English keyboard is named by the English voice; a symbol with
    /// no ASCII form by its Unicode name. In Arabic it keeps its Arabic name.
    func testEnglishMarkedPunctuation() throws {
        let comma = try input.messages("", language: #"<speak xml:lang="en-US"><say-as interpret-as="characters">,</say-as></speak>"#)
        XCTAssertEqual(comma, [#"Bdl: <say-as interpret-as="characters">,</say-as>"#])
        let check = try input.messages("", language: #"<speak xml:lang="en-US"><say-as interpret-as="characters">✓</say-as></speak>"#)
        XCTAssertTrue(check.allSatisfy { $0.hasPrefix("Bdl:") } && check.joined().contains("check mark"), "\(check)")
        XCTAssertTrue(try input.said(#"<lang xml:lang="ar-SA"><say-as interpret-as="characters">,</say-as></lang>"#).contains("فَاصِلَة"))
    }

    /// Arabic stays Arabic: digits marked as Arabic are read in Arabic.
    func testArabicMarkedDigitsStayArabic() throws {
        let out = try input.said(#"<lang xml:lang="ar-SA">2</lang>"#)
        XCTAssertTrue(out.hasPrefix("Aseel:") && out.contains("اثْنَان"), out)
    }

    /// An unmarked Latin sentence is read by the voice of its language.
    func testLanguageIsRecognized() throws {
        let french = try input.messages("قال: Les amis sont arrivés à la maison ce soir.")
        XCTAssertTrue(french.contains { $0.hasPrefix("Elise:") && $0.contains("amis") }, "\(french)")
        let english = try input.messages("اقرأ This is a simple English sentence for you.")
        XCTAssertTrue(english.contains { $0.hasPrefix("Bdl:") && $0.contains("English") }, "\(english)")
        // too short to tell: the secondary voice
        let short = try input.messages("زر OK")
        XCTAssertTrue(short.contains { $0.hasPrefix("Bdl:") }, "\(short)")
    }

    /// With Read Other Languages on, English and French (and installed catalog languages)
    /// are primary languages of every Fasih voice, Arabic first; off, only Arabic.
    func testDeclaredLanguages() throws {
        let langs = SystemVoices.otherLanguages(engineVoices: [EngineVoice(name: "Anna", language: "ru_RU", isFemale: true)])
        XCTAssertEqual(langs.primary, ["en-US", "fr-FR", "ru-RU"])
        XCTAssertTrue(langs.supported.contains("en") && langs.supported.contains("en-GB") && langs.supported.contains("ru"))
        let on = SystemVoices.providerVoices(readOtherLanguages: true)
        XCTAssertFalse(on.isEmpty)
        for v in on {
            XCTAssertEqual(v.primaryLanguages.first, "ar-001")
            XCTAssertTrue(v.primaryLanguages.contains("en-US") && v.primaryLanguages.contains("fr-FR"), "\(v.primaryLanguages)")
        }
        for v in SystemVoices.providerVoices(readOtherLanguages: false) {
            XCTAssertEqual(v.primaryLanguages, ["ar-001"])
            XCTAssertFalse(v.supportedLanguages.contains("en-US"))
        }
    }
}
