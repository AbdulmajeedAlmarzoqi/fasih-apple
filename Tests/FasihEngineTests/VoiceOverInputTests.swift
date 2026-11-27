import FasihEngine
import FasihKit
import FasihText
import Foundation
import XCTest

/// What reaches RHVoice for the SSML VoiceOver sends, in the forms different iOS and macOS
/// releases use.
final class VoiceOverInputTests: XCTestCase {
    override class func setUp() { EngineTests.setUp() }

    /// The engine messages for `ssml`, as "voice: text" with the SSML wrapper removed.
    func messages(_ ssml: String) throws -> [String] {
        var out: [String] = []
        SpeechEngine.messageObserver = { voice, message in
            let body = message.replacingOccurrences(of: #"<speak version="1.0" xmlns="http://www.w3.org/2001/10/synthesis">"#, with: "")
                .replacingOccurrences(of: "</speak>", with: "")
            out.append("\(voice): \(body)")
        }
        defer { SpeechEngine.messageObserver = nil }
        let engine = try XCTUnwrap(SynthesisHost.shared.currentEngine(settings: FasihSettings()))
        engine.speak(SSMLReader.read("<speak>" + ssml + "</speak>"), primary: "Aseel", options: SpeakOptions(),
                     sink: EngineTests.Collect(), cancel: CancelToken())
        return out
    }

    func said(_ ssml: String) throws -> String { try messages(ssml).joined(separator: " | ") }

    static let hidden = "خَفِيّ"

    /// iOS 26 and earlier: a spelled letter between direction isolates sent as pieces of their
    /// own was spelled "hidden symbol, B, hidden symbol".
    func testSpelledLetterBetweenIsolates() throws {
        for ssml in [
            #"<say-as interpret-as="characters"><lang xml:lang="ar">&#x2068;</lang><lang xml:lang="ar-SA">ب</lang>&#x2069;</say-as>"#,
            #"<voice>&#x200F;</voice><voice><say-as interpret-as="characters">ب</say-as></voice><voice>&#x200F;</voice>"#,
            #"<say-as interpret-as="characters">&#x2068;ب&#x2069;</say-as>"#,
            #"<say-as interpret-as="characters">ب</say-as>"#,
        ] {
            let out = try said(ssml)
            XCTAssertTrue(out.contains("بَاء"), "\(ssml) -> \(out)")
            XCTAssertFalse(out.contains(Self.hidden), "\(ssml) -> \(out)")
            XCTAssertFalse(out.contains("عَلَامَة"), "\(ssml) -> \(out)")
        }
    }

    func testLabelBetweenIsolates() throws {
        let out = try said(#"<lang xml:lang="ar">&#x2068;</lang><lang xml:lang="ar-SA">زر موافق</lang>&#x2069;"#)
        XCTAssertTrue(out.contains("مُوَافِق"), out)
        XCTAssertFalse(out.contains(Self.hidden), out)
    }

    func testInvisibleCharacterAloneIsNamed() throws {
        XCTAssertTrue(try said("&#x2068;").contains(Self.hidden))
        XCTAssertTrue(try said("&#x200F;").contains("ٱلْيَمِين"))
        // a direction mark between isolates: the mark is named, the isolates are not
        let out = try said(#"<say-as interpret-as="characters"><lang xml:lang="ar">&#x2068;</lang><lang xml:lang="ar-SA">&#x200F;</lang>&#x2069;</say-as>"#)
        XCTAssertTrue(out.contains("ٱلْيَمِين"), out)
        XCTAssertFalse(out.contains(Self.hidden), out)
    }

    func testSpelledLatinLetterBetweenIsolates() throws {
        let out = try said(#"<say-as interpret-as="characters"><lang xml:lang="ar">&#x2068;</lang><lang xml:lang="en-US">A</lang>&#x2069;</say-as>"#)
        XCTAssertEqual(out, #"Bdl: <say-as interpret-as="characters">A</say-as>"#)
    }

    /// Each letter of a spelled word is named, and names never run together.
    func testSpelledWord() throws {
        XCTAssertTrue(try said(#"<say-as interpret-as="characters">بت</say-as>"#).contains("بَاء تَاء"))
        XCTAssertTrue(try said(#"<say-as interpret-as="characters">ب</say-as><say-as interpret-as="characters">ت</say-as>"#)
            .contains("بَاء تَاء"))
    }

    func testDigitsAreSpelled() throws {
        for ssml in [#"<say-as interpret-as="digits">2026</say-as>"#, #"<say-as interpret-as="characters">٢٠٢٦</say-as>"#] {
            let out = try said(ssml)
            XCTAssertTrue(out.contains("اثْنَان صِفْر اثْنَان سِتَّة"), "\(ssml) -> \(out)")
        }
        XCTAssertTrue(try said("0").contains("صِفْر"))
    }

    func testPercentages() throws {
        for ssml in ["٥٠٪", "50%", "%50", "50&#x066A;"] {
            let out = try said(ssml)
            XCTAssertTrue(out.contains("خَمْسُونَ بِالْمِئَة"), "\(ssml) -> \(out)")
            XCTAssertFalse(out.contains("٪"), "\(ssml) -> \(out)")
        }
        let battery = try said("البطارية ٨٥٪")
        XCTAssertTrue(battery.contains("وَثَمَانُونَ بِالْمِئَة"), battery)
        XCTAssertTrue(try said(#"<say-as interpret-as="characters">٪</say-as>"#).contains("بِالْمِئَة"))
    }

    func testNumbers() throws {
        XCTAssertTrue(try said("١٢٫٥").contains("فَاصِلَة"))
        for ssml in ["1,234", "١٬٢٣٤"] {
            XCTAssertTrue(try said(ssml).contains("أَلْف وَمِئَتَان وَأَرْبَعَةٌ وَثَلَاثُون"), ssml)
        }
    }
}
