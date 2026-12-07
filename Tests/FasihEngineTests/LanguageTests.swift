@testable import FasihEngine
@testable import FasihKit
import AVFAudio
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

    /// Each voice is filed under its own language, as Apple's are, and reads no other without
    /// the system switching voice: VoiceOver's Detect Languages then decides who reads other
    /// languages (a language a voice listed would be one VoiceOver never switched away from).
    func testDeclaredLanguages() throws {
        let voices = SystemVoices.providerVoices()
        let library = VoiceLibrary.shared
        XCTAssertEqual(voices.count, library.allVoices.count + library.installedCatalogVoices.filter { $0.languageCode != nil }.count)
        func voice(_ id: String) throws -> AVSpeechSynthesisProviderVoice {
            try XCTUnwrap(voices.first { $0.identifier == SystemVoices.prefix + id }, id)
        }
        for id in ["aseel", "riad"] {
            // listed under Arabic (World), as Apple's Arabic voices, and reading every variety
            let v = try voice(id)
            XCTAssertEqual(v.primaryLanguages, ["ar-001"])
            XCTAssertTrue(v.supportedLanguages.contains("ar-SA"))
            XCTAssertTrue(v.supportedLanguages.allSatisfy { $0.hasPrefix("ar") }, "\(v.supportedLanguages)")
        }
        let bdl = try voice("bdl")
        XCTAssertEqual(bdl.primaryLanguages, ["en-US"])
        XCTAssertTrue(bdl.supportedLanguages.contains("en-GB") && bdl.supportedLanguages.allSatisfy { $0.hasPrefix("en") })
        let elise = try voice("elise")
        XCTAssertEqual(elise.primaryLanguages, ["fr-FR"])
        XCTAssertTrue(elise.supportedLanguages.allSatisfy { $0.hasPrefix("fr") })
        XCTAssertEqual(elise.gender, .female)
        // the engine finds the voice a request names
        XCTAssertEqual(SystemVoices.engineVoice(forIdentifier: "com.abdulmajeedalmarzoqi.fasih.synth." + bdl.identifier), "Bdl")
        XCTAssertEqual(SystemVoices.engineVoice(forIdentifier: "com.abdulmajeedalmarzoqi.fasih.synth." + SystemVoices.prefix + "aseel"), "Aseel")
        XCTAssertNil(SystemVoices.engineVoice(forIdentifier: "com.apple.voice.compact.en-US.Samantha"))
    }

    /// The languages of RHVoice's catalogue voices and of British English: the region the voice
    /// names, else the one the language is most used in.
    func testLanguagesOfOtherVoices() {
        XCTAssertEqual(SystemVoices.languages(code: "ru", region: nil).primary, "ru-RU")
        XCTAssertEqual(SystemVoices.languages(code: "pt", region: nil).primary, "pt-BR")
        XCTAssertEqual(SystemVoices.languages(code: "uk", region: nil).primary, "uk-UA")
        XCTAssertEqual(SystemVoices.languages(code: "en", region: "GB").primary, "en-GB")
        XCTAssertEqual(SystemVoices.languages(code: "ru", region: nil).supported, ["ru-RU", "ru"])
        XCTAssertEqual(VoiceLibrary.region(fromCountry: "GB-GBR"), "GB")
        XCTAssertEqual(VoiceLibrary.region(fromCountry: "USA"), "US")
        XCTAssertEqual(VoiceLibrary.region(fromCountry: "RU"), "RU")
        XCTAssertNil(VoiceLibrary.region(fromCountry: nil))
    }

    /// Detect Languages on, and Bdl (Fasih) chosen for English in the rotor: VoiceOver sends Bdl
    /// the English, which it reads all of, its numbers and symbols too; Arabic that still reaches
    /// it goes to the user's Arabic voice.
    func testEnglishVoiceChosenInTheRotor() throws {
        let english = try input.messages("Battery 25%, Wi-Fi on", primary: "Bdl")
        XCTAssertFalse(english.isEmpty)
        XCTAssertTrue(english.allSatisfy { $0.hasPrefix("Bdl:") }, "\(english)")
        let tagged = try input.messages("", language: #"<speak xml:lang="en-US">Page 3 of 10</speak>"#, primary: "Bdl")
        XCTAssertTrue(tagged.allSatisfy { $0.hasPrefix("Bdl:") }, "\(tagged)")
        let spelled = try input.messages(#"<say-as interpret-as="characters">a</say-as>"#, primary: "Bdl")
        XCTAssertTrue(spelled.allSatisfy { $0.hasPrefix("Bdl:") }, "\(spelled)")
        let mixed = try input.messages("Open مرحبا بكم now", primary: "Bdl")
        XCTAssertTrue(mixed.contains { $0.hasPrefix("Aseel:") && $0.contains("مَرْحَبًا") }, "\(mixed)")
        XCTAssertTrue(mixed.contains { $0.hasPrefix("Bdl:") && $0.contains("Open") }, "\(mixed)")
        // Arabic marked as Arabic: its digits are Arabic too
        let arabic = try input.messages("", language: #"<speak xml:lang="en-US"><lang xml:lang="ar-SA">2</lang></speak>"#, primary: "Bdl")
        XCTAssertTrue(arabic.contains { $0.hasPrefix("Aseel:") && $0.contains("اثْنَان") }, "\(arabic)")
        // spelling an Arabic letter
        let letter = try input.messages(#"<say-as interpret-as="characters">ب</say-as>"#, primary: "Bdl")
        XCTAssertTrue(letter.contains { $0.hasPrefix("Aseel:") && $0.contains("بَاء") }, "\(letter)")
    }

    /// Elise chosen for French: French text, an English word in it included, stays with her
    /// (the voice the system chose reads the Latin text), and her letter names are French.
    func testFrenchVoiceChosenInTheRotor() throws {
        let french = try input.messages("Les amis sont arrivés à 8 heures.", primary: "Elise")
        XCTAssertFalse(french.isEmpty)
        XCTAssertTrue(french.allSatisfy { $0.hasPrefix("Elise:") }, "\(french)")
        let spelled = try input.messages(#"<say-as interpret-as="characters">e</say-as>"#, primary: "Elise")
        XCTAssertTrue(spelled.allSatisfy { $0.hasPrefix("Elise:") }, "\(spelled)")
    }

    /// A voice the engine does not have (removed after VoiceOver chose it) is read by the
    /// Arabic voice, as before.
    func testUnknownVoiceFallsBackToArabic() throws {
        let engine = try XCTUnwrap(SynthesisHost.shared.currentEngine(settings: FasihSettings()))
        XCTAssertEqual(SynthesisHost.resolve("Nobody", in: engine), "Aseel")
        XCTAssertEqual(SynthesisHost.resolve("Bdl", in: engine), "Bdl")
        XCTAssertEqual(SynthesisHost.resolve("Riad", in: engine), "Riad")
    }
}
