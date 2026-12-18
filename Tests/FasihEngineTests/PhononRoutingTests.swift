@testable import FasihEngine
@testable import FasihKit
import FasihText
import Foundation
import XCTest

/// Fasih 2.23's Phonon voices in the engine, with a stand-in for them (`NeuralRoutingTests.FakeNeural` as the Phonon
/// provider): routed as every downloaded voice is (upstream's `_EXT_PREFIXES`); an Arabic one is given the words as
/// written (`standard_spelling`) and, with the setting, only the writer's harakat (`skip_diacritizer`); one of another
/// language reads the Latin text as the secondary voice, and a passage marked as a language no voice of Fasih's reads;
/// one that cannot start is replaced (Aseel for the main voice, Fasih's English voice for a secondary one).
final class PhononRoutingTests: XCTestCase {
    override class func setUp() { EngineTests.setUp() }

    typealias Fake = NeuralRoutingTests.FakeNeural

    static func fake() -> Fake {
        let f = Fake()
        f.languages = ["phonon:ar:Bilal": "ar", "phonon:it:Giulia": "it", "phonon:base:Freya": "en", "phonon:ja:Yui": "ja",
                       "phonon:ar:Asma": "ar", "phonon:base:Zoey": "en"]
        return f
    }

    func speak(_ sequence: SpeechSequence, primary: String, options: SpeakOptions = SpeakOptions(), phonon: Fake,
               reported: ((String) -> Void)? = nil) -> NeuralRoutingTests.Spoken {
        let e = NeuralRoutingTests.engine
        e.phononVoices = phonon
        e.report = reported
        defer {
            e.phononVoices = nil
            e.report = nil
        }
        var out = NeuralRoutingTests.Spoken()
        SpeechEngine.messageObserver = { voice, message in
            let body = message.replacingOccurrences(of: #"<speak version="1.0" xmlns="http://www.w3.org/2001/10/synthesis">"#, with: "")
                .replacingOccurrences(of: "</speak>", with: "")
            out.messages.append("\(voice): \(body)")
        }
        defer { SpeechEngine.messageObserver = nil }
        e.speak(sequence, primary: primary, options: options, sink: out.sink, cancel: CancelToken())
        return out
    }

    /// A Phonon voice as the main voice reads the Arabic runs, the pipeline's text with the words as written before
    /// hamzat al-wasl (فِي ٱلْ, not فِ ٱلْ); Fasih's own voices still get the spoken short vowel.
    func testArabicPhononVoiceGetsStandardSpelling() {
        let f = Self.fake()
        let spoken = speak(SpeechSequence(text: "ذهبت إلى البيت. Press OK"), primary: "phonon:ar:Bilal", phonon: f)
        XCTAssertEqual(f.calls.count, 1, "\(f.calls)")
        XCTAssertEqual(f.calls.first?.voice, "phonon:ar:Bilal")
        XCTAssertTrue(f.calls.first?.text.contains("إِلَى ٱلْبَيْت") ?? false, f.calls.first?.text ?? "")
        XCTAssertTrue(spoken.messages.contains { $0.hasPrefix("Bdl:") && $0.contains("Press OK") }, "\(spoken.messages)")
        let aseel = speak(SpeechSequence(text: "ذهبت إلى البيت."), primary: "Aseel", phonon: f)
        XCTAssertTrue(aseel.messages.contains { $0.contains("إِلَ ٱلْبَيْت") }, "\(aseel.messages)")
    }

    /// With "own diacritics", the Arabic is not diacritized for it: only what the writer put reaches the voice.
    func testOwnDiacritics() {
        let f = Self.fake()
        var o = SpeakOptions()
        o.phononOwnDiacritics = true
        _ = speak(SpeechSequence(text: "ذهب الولد إلى المدرسة"), primary: "phonon:ar:Bilal", options: o, phonon: f)
        XCTAssertEqual(f.calls.first?.text.unicodeScalars.contains { (0x064B...0x0652).contains($0.value) }, false,
                       f.calls.first?.text ?? "")
        // the setting is for a Phonon voice only: Aseel's text is diacritized as ever
        let aseel = speak(SpeechSequence(text: "ذهب الولد إلى المدرسة"), primary: "Aseel", options: o, phonon: f)
        XCTAssertTrue(aseel.messages.first?.unicodeScalars.contains { (0x064B...0x0652).contains($0.value) } ?? false)
    }

    /// A Phonon voice of another language chosen as the secondary voice reads the Latin text, as written.
    func testSecondaryPhononVoice() {
        let f = Self.fake()
        var o = SpeakOptions()
        o.secondaryVoice = "phonon:base:Freya"
        let spoken = speak(SpeechSequence(text: "مرحبا. Press OK to continue 2 times."), primary: "Aseel", options: o, phonon: f)
        XCTAssertEqual(f.calls.map(\.voice), ["phonon:base:Freya"], "\(f.calls)")
        XCTAssertTrue(f.calls.first?.text.contains("Press OK to continue 2 times") ?? false, f.calls.first?.text ?? "")
        XCTAssertFalse(spoken.messages.contains { $0.hasPrefix("Bdl:") }, "\(spoken.messages)")
    }

    /// A passage marked as a language no voice of Fasih's reads (Japanese) goes to an installed Phonon voice of it
    /// (2.23's `_voice_for_language`); a language Fasih has a voice of (English) stays with Fasih's voice.
    func testLanguageOnlyAPhononVoiceReads() {
        let f = Self.fake()
        f.secondaries = [("phonon:it:Giulia", "it"), ("phonon:base:Freya", "en"), ("phonon:ja:Yui", "ja")]
        let ja = speak(ssml(#"<s xml:lang="ja-JP">Hello</s>"#), primary: "Aseel", phonon: f)
        XCTAssertEqual(f.calls.map(\.voice), ["phonon:ja:Yui"], "\(f.calls), \(ja.messages)")
        f.calls = []
        let en = speak(ssml(#"<s xml:lang="en-US">Hello</s>"#), primary: "Aseel", phonon: f)
        XCTAssertTrue(f.calls.isEmpty, "\(f.calls)")
        XCTAssertTrue(en.messages.contains { $0.hasPrefix("Bdl:") }, "\(en.messages)")
    }

    /// A main Phonon voice that cannot start: Aseel reads, said once in the log; a secondary one: Fasih's English voice.
    func testFallbacks() {
        let f = Self.fake()
        // (voices of their own: a voice that could not start is not tried again for a minute)
        f.cannotStart = ["phonon:ar:Asma", "phonon:base:Zoey"]
        var reported: [String] = []
        let spoken = speak(SpeechSequence(text: "مرحبا بكم"), primary: "phonon:ar:Asma", phonon: f) { reported.append($0) }
        XCTAssertTrue(spoken.messages.contains { $0.hasPrefix("Aseel:") }, "\(spoken.messages)")
        XCTAssertTrue(reported.contains { $0.contains("Phonon voice phonon:ar:Asma") && $0.contains("Aseel reads instead") }, "\(reported)")
        var o = SpeakOptions()
        o.secondaryVoice = "phonon:base:Zoey"
        let en = speak(SpeechSequence(text: "Press OK"), primary: "Aseel", options: o, phonon: f)
        XCTAssertTrue(en.messages.contains { $0.hasPrefix("Bdl:") && $0.contains("Press OK") }, "\(en.messages)")
    }

    func ssml(_ s: String) -> SpeechSequence { SSMLReader.read("<speak>" + s + "</speak>") }
}
