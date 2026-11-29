import XCTest
import FasihTextSupport
@testable import FasihText

/// Port of Fasih 2.0's `tests/test_engine_safe.py`: inputs that make the engine drop a whole
/// sentence (alef wasla straight after a letter without a vowel, tatweel, the rare letters
/// U+063B-U+063F, ژ or ڨ after an alef or under a shadda) must never leave the text pipeline.
final class EngineSafeTests: XCTestCase {
    static let bad = re("(?<=[\u{0621}-\u{064A}\u{0671}-\u{06D3}])\u{0671}|[\u{0640}\u{063B}-\u{063F}]"
                        + "|(?<=[\u{0627}\u{0671}])[\u{0698}\u{06A8}]|[\u{0698}\u{06A8}](?=\u{0651})")

    func testNothingUnsafeReachesTheEngine() {
        let arabic = (0x0621..<0x064B).compactMap(Unicode.Scalar.init).map(Character.init).filter(\.isLetter)
        let letters = arabic + Array("ٱپچژڤڨگکیىـ")
        let marks = Array("ًٌٍَُِّْٰ")
        var cases: [String] = []
        for a in letters { for b in letters { cases.append(String([a, b])) } }
        for a in letters { for m in marks { cases.append(String([a, m])) } }
        for a in letters { for m in ["", "ِ", "َ"] { cases.append(String(a) + m + "ال") } }
        cases.append("وَعُتبَةَ قَد تَرَكنا پِالجَبوبِ")
        let p = PipelineTests.pipeline
        let o = ArabicPipeline.Options()
        let fails = cases.filter { c in
            Self.bad.search(p.process("كَتَبَ " + c + " الدَّرْسَ", diacritize: false, options: o)) != nil
        }
        XCTAssertEqual(fails, [], "\(cases.count) cases, \(fails.count) unsafe for the engine")
    }

    /// `tests/test_arabic.py`: `_engine_punct`.
    func testEnginePunct() {
        XCTAssertEqual(ArabicPipeline.enginePunct("هل ذهبت؟ نعم؛ ثم"), "هل ذهبت? نعم; ثم")
        XCTAssertEqual(ArabicPipeline.enginePunct("تركنا پٱلجبوب"), "تركنا پالجبوب")
        XCTAssertEqual(ArabicPipeline.engineSafe("ژّ اژ ػؽـ"), "جّ اج كي")
    }
}
