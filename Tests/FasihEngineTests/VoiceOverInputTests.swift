@testable import FasihEngine
import FasihKit
import FasihText
import Foundation
import XCTest

/// What reaches RHVoice for the SSML VoiceOver sends, in the forms different iOS and macOS
/// releases use.
final class VoiceOverInputTests: XCTestCase {
    override class func setUp() { EngineTests.setUp() }

    /// The engine messages for `ssml` (the inside of `<speak>`, or `language`: a whole
    /// document), as "voice: text" with the SSML wrapper removed.
    func messages(_ ssml: String, language document: String? = nil, primary: String = "Aseel") throws -> [String] {
        var out: [String] = []
        SpeechEngine.messageObserver = { voice, message in
            let body = message.replacingOccurrences(of: #"<speak version="1.0" xmlns="http://www.w3.org/2001/10/synthesis">"#, with: "")
                .replacingOccurrences(of: "</speak>", with: "")
            out.append("\(voice): \(body)")
        }
        defer { SpeechEngine.messageObserver = nil }
        let engine = try XCTUnwrap(SynthesisHost.shared.currentEngine(settings: FasihSettings()))
        var options = SpeakOptions()
        options.arabicVoice = "Aseel"
        engine.speak(SSMLReader.read(document ?? ("<speak>" + ssml + "</speak>")), primary: primary, options: options,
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

    /// The names the text pipeline has for invisible characters, none of which may be said.
    static let invisibleNames = ["خَفِيّ", "عَلَامَة", "مَانِع", "وَاصِل", "صِفْرِيَّة", "شَرْطَة"]

    /// The text RHVoice is given for `ssml`, without its markup.
    func spokenText(_ ssml: String) throws -> String {
        try messages(ssml).map { m in
            let body = m.split(separator: ":", maxSplits: 1).last.map(String.init) ?? ""
            return body.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        }.joined(separator: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Invisible characters are never spoken: alone, spelled, between isolates, after a sentence.
    func testInvisibleCharactersAreNeverSpoken() throws {
        let invisible = ["&#x2068;", "&#x2069;", "&#x200F;", "&#x200E;", "&#x061C;", "&#xFEFF;", "&#x200B;",
                         "&#x200C;", "&#x200D;", "&#x00AD;", "&#x2060;", "&#xFE0F;", "&#x202B;"]
        for c in invisible {
            for ssml in [c, " \(c) ", #"<say-as interpret-as="characters">\#(c)</say-as>"#,
                         #"<say-as interpret-as="characters"><lang xml:lang="ar">&#x2068;</lang><lang xml:lang="ar-SA">\#(c)</lang>&#x2069;</say-as>"#,
                         "<voice>\(c)</voice><voice>\(c)</voice>"] {
                let out = try spokenText(ssml)
                XCTAssertEqual(out, "", "\(ssml) -> \(out)")
            }
        }
        // after a sentence, and around a label: only the visible text
        for ssml in ["مرحبا بكم في فصيح. &#x200F;", "&#x200F;مرحبا بكم في فصيح.&#x200F; &#x2069;"] {
            let out = try spokenText(ssml)
            XCTAssertTrue(out.contains("فَصِيح"), "\(ssml) -> \(out)")
            for name in Self.invisibleNames { XCTAssertFalse(out.contains(name), "\(ssml) -> \(out)") }
            XCTAssertFalse(out.unicodeScalars.contains(where: ArabicPipeline.isInvisible), "\(ssml) -> \(out)")
        }
    }

    /// RHVoice hung spelling some symbols (✓ ✗ №) and private-use characters (icon fonts,
    /// SF Symbols): such a symbol is said by its Unicode name, a private-use character not at all.
    func testSpelledSymbolsAndPrivateUseCharacters() throws {
        let spell = { (c: String) in #"<say-as interpret-as="characters">\#(c)</say-as>"# }
        XCTAssertEqual(try spokenText(spell("✓")), "check mark")
        XCTAssertEqual(try spokenText(spell("✗")), "ballot x")
        XCTAssertEqual(try spokenText(spell("№")), "numero sign")
        XCTAssertTrue(try spokenText(spell("تم ✓")).hasSuffix("check mark"))
        for c in ["&#x100002;", "&#xE000;", "&#xF8FF;", "&#xFFFD;"] {
            XCTAssertEqual(try spokenText(spell(c)), "", c)
            XCTAssertEqual(try spokenText(c), "", c)
        }
        let label = try spokenText("زر &#x100002;")
        XCTAssertTrue(label.contains("زِرّ"), label)
        XCTAssertFalse(label.unicodeScalars.contains { $0.properties.generalCategory == .privateUse }, label)
        // punctuation keeps its Arabic name
        XCTAssertEqual(try spokenText(spell(",")), "فَاصِلَة")
        XCTAssertEqual(try spokenText(spell("؟")), "عَلَامَةُ ٱسْتِفْهَام")
    }

    /// VoiceOver sends the parts of an announcement (a label, its trait) as sentences of their
    /// own: each is spoken as a message of its own, with nothing added to its text.
    func testSentencesAreSpokenOnTheirOwn() throws {
        for ssml in ["<s>موافق</s><s>زر</s>",
                     #"<s><lang xml:lang="ar-SA">موافق</lang></s><s><lang xml:lang="ar-SA">زر</lang></s>"#,
                     #"<prosody rate="190%"><s><lang xml:lang="ar-SA">موافق</lang></s> <s><lang xml:lang="ar-SA">زر</lang></s></prosody>"#,
                     "<p>موافق</p><p>زر</p>", "موافق<s>زر</s>"] {
            let m = try messages(ssml).map { $0.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces) }
            XCTAssertEqual(m, ["Aseel: مُوَافِق", "Aseel: زِرّ"], ssml)
        }
        XCTAssertEqual(try messages("<s>OK</s><s>button</s>").map { $0.trimmingCharacters(in: .whitespaces) }, ["Bdl: OK", "Bdl: button"])
        // one sentence, a lang or voice boundary, or a pause VoiceOver asked for: one message
        XCTAssertEqual(try messages("<s>زر موافق</s>").count, 1)
        XCTAssertEqual(try messages(#"<lang xml:lang="ar-SA">موافق</lang><lang xml:lang="ar-SA">زر</lang>"#).count, 1)
        let paused = try messages(#"<s>موافق</s><break time="300ms"/><s>زر</s>"#)
        XCTAssertEqual(paused.count, 1, "\(paused)")
        XCTAssertTrue(paused[0].contains(#"<break time="300ms"/>"#), "\(paused)")
        // nothing is added to the text
        XCTAssertFalse(try said("<s>موافق</s><s>زر</s>").contains("،"))
        // spelled sentences are kept apart the same way, and no mark is spelled
        let spelled = try messages(#"<s><say-as interpret-as="characters">ب</say-as></s><s><say-as interpret-as="characters">ت</say-as></s>"#)
        XCTAssertEqual(spelled.count, 2, "\(spelled)")
        XCTAssertFalse(spelled.joined().contains("فَاصِلَة"))
    }

    /// The longest silence inside what `ssml` sounds like, in ms.
    func gapMs(_ ssml: String) throws -> Int {
        let engine = try XCTUnwrap(SynthesisHost.shared.currentEngine(settings: FasihSettings()))
        let sink = EngineTests.Collect()
        engine.speak(SSMLReader.read("<speak>" + ssml + "</speak>"), primary: "Aseel", options: SpeakOptions(),
                     sink: sink, cancel: CancelToken())
        let frame = 240
        var loud: [Bool] = []
        var i = 0
        while i + frame <= sink.samples.count {
            var sum = 0.0
            for j in i..<(i + frame) { sum += Double(sink.samples[j]) * Double(sink.samples[j]) }
            loud.append((sum / Double(frame)).squareRoot() > 300)
            i += frame
        }
        guard let first = loud.firstIndex(of: true), let last = loud.lastIndex(of: true) else { return 0 }
        var best = 0, run = 0
        for k in first...last { if loud[k] { run = 0 } else { run += 1; best = max(best, run) } }
        return best * 10
    }

    /// Between two sentences: the sentence's own ending and 50 ms divided by the rate (at least
    /// 10 ms); a mark that ends the first adds its own pause (a question mark: 200 ms divided by
    /// the rate, at least 70 ms).
    func testPauseBetweenSentencesIsHeard() throws {
        XCTAssertGreaterThanOrEqual(try gapMs("<s>موافق</s><s>زر</s>"), 120)
        XCTAssertGreaterThanOrEqual(try gapMs(#"<prosody rate="190%"><s>موافق</s><s>زر</s></prosody>"#), 100)
        XCTAssertGreaterThanOrEqual(try gapMs(#"<prosody rate="400%"><s>موافق</s><s>زر</s></prosody>"#), 55)
        XCTAssertGreaterThanOrEqual(try gapMs(#"<prosody rate="400%"><s>موافق؟</s><s>زر</s></prosody>"#), 90)
        XCTAssertLessThan(try gapMs(#"<lang xml:lang="ar-SA">موافق</lang><lang xml:lang="ar-SA">زر</lang>"#), 100)
    }

    /// At high rates a comma, semicolon or colon that separates parts of the text gets a break
    /// that keeps it heard; not inside a number, a time or an address, not at the end.
    func testClauseMarksStayHeardAtHighRates() throws {
        let fast = try messages(#"<prosody rate="400%">واتساب، الآن، أحمد</prosody>"#).joined()
        XCTAssertEqual(fast.components(separatedBy: #"<break time="40ms"/>"#).count - 1, 2, fast)
        XCTAssertTrue(try messages(#"<prosody rate="400%">الموعد: غدا</prosody>"#).joined().contains(#"<break time="50ms"/>"#))
        XCTAssertFalse(try messages("واتساب، الآن، أحمد").joined().contains("<break"))
        for text in ["1,000.50", "12:30", "https://example.com", "مرحبا،"] {
            XCTAssertFalse(try messages(#"<prosody rate="400%">\#(text)</prosody>"#).joined().contains("<break"), text)
        }
        XCTAssertGreaterThanOrEqual(try gapMs(#"<prosody rate="400%">واتساب، الآن</prosody>"#), 30)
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
        // (2.1: Rawi + Barq, the default diacritizer, says فَاصِلَةً, which contains no Character فَاصِلَة)
        XCTAssertTrue(try said("١٢٫٥").contains("فَاصِلَ"))
        for ssml in ["1,234", "١٬٢٣٤"] {
            XCTAssertTrue(try said(ssml).contains("أَلْف وَمِئَتَان وَأَرْبَعَةٌ وَثَلَاثُون"), ssml)
        }
    }
}

/// Any app can send SSML to a system voice: a `<break>` time that isn't a sensible length never stops the extension.
final class SSMLBreakLimitTests: XCTestCase {
    func testBreakTimesAreFiniteAndBounded() {
        func ms(_ t: String) -> Int { SSMLReader.breakMilliseconds(["time": t]) }
        XCTAssertEqual(ms("250ms"), 250)
        XCTAssertEqual(ms("1.5s"), 1500)
        XCTAssertEqual(ms("-3s"), 0)
        XCTAssertEqual(ms("nanms"), 0)
        XCTAssertEqual(ms("infs"), 0)
        XCTAssertEqual(ms("99999999999999999999s"), SSMLReader.longestBreak)
        XCTAssertEqual(ms("3600s"), SSMLReader.longestBreak)
        XCTAssertEqual(SSMLReader.breakMilliseconds(["strength": "strong"]), 700)
    }
}
