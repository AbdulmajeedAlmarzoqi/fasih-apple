import Foundation
import XCTest
@testable import FasihPhonon

/// The Arabic text a Phonon voice is given, against upstream's own prep_arabic (Fasih 3.0's phonon.py), on
/// Fixtures/phonon_text.json (Tools/phonon/make_text_fixture.py): test_phonon.py's inputs, edge cases, the 2,715
/// diacritized sentences of the neural front end's fixture and 3,000 seeded random strings, with the final haraka said,
/// without it, and said in a text that goes on. Every output must be the same code point for code point (Swift's `==` on String is canonical
/// equivalence, which would hide a wrong order of marks).
final class PhononArabicTests: XCTestCase {
    static let fixture: [String: Any] = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/phonon_text.json")
        return try! JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
    }()

    static func same(_ a: String, _ b: String) -> Bool { a.unicodeScalars.elementsEqual(b.unicodeScalars) }

    static func show(_ s: String) -> String {
        s.debugDescription + " [" + s.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: " ") + "]"
    }

    func testMatchesUpstream() {
        let cases = Self.fixture["cases"] as! [[String]]
        XCTAssertEqual(cases.count, 5765)
        var failures = 0
        for c in cases {
            for (finalVowels, ends, want) in [(true, true, c[1]), (false, true, c[2]), (true, false, c[3])] {
                let got = PhononArabic.prepare(c[0], finalVowels: finalVowels, ends: ends)
                if !Self.same(got, want) {
                    failures += 1
                    if failures <= 10 {
                        XCTFail("final vowels \(finalVowels), ends \(ends): \(Self.show(c[0]))\n got  \(Self.show(got))\n want \(Self.show(want))")
                    }
                }
            }
        }
        XCTAssertEqual(failures, 0)
    }

    /// test_phonon.py's own checks, spelled out.
    func testUpstreamChecks() {
        // shadda first, as prep_arabic writes it
        let sh = { (t: String) in PhononArabic.vowelThenShadda.sub("\u{0651}\\1", t) }
        for (written, said) in [("فُتِحَ البَابُ.", "فُتِحَ البَابُو."), ("هَذَا كِتَابٌ.", "هَذَا كِتَابُنْ."),
                                ("ذَهَبْتُ إِلَى المَدْرَسَةِ.", "ذَهَبْتُ إِلَى المَدْرَسَتِي."), ("رَأَيْتُ رَجُلًا.", "رَأَيْتُ رَجُلَنْ."),
                                ("رَبِّ العَالَمِينَ.", "رَبِّ العَالَمِينَا."), ("هَذَا رَبُّ.", "هَذَا رَبُّو."),
                                ("هَذَا ذَهَبٌ؟ نَعَمْ.", "هَذَا ذَهَبُنْ؟ نَعَمْ."), ("ذَهَبَ الوَلَدُ، وَعَادَ", "ذَهَبَ الوَلَدُ، وَعَادَا")] {
            XCTAssertTrue(Self.same(PhononArabic.prepare(written), sh(said)), written)
        }
        for written in ["فُتِحَ البَابْ.", "عَلَى الكُرْسِي.", "هَذِهِ عَصَا.", "قَالَ نَعَمْ."] {
            XCTAssertTrue(Self.same(PhononArabic.prepare(written), written), "a pause form or a long vowel is left: " + written)
        }
        XCTAssertTrue(Self.same(PhononArabic.prepare("فُتِحَ البَابُ.", finalVowels: false), "فُتِحَ البَابُ."))
        XCTAssertTrue(Self.same(PhononArabic.prepare("ٱلْحَمْدُ لِلَّهِۖ رَبِّ ٱلْعَـٰلَمِينَ؛", finalVowels: false),
                                sh("الْحَمْدُ لِلَّهِ رَبِّ الْعَٰلَمِينَ،")))
        XCTAssertTrue(Self.same(PhononArabic.prepare("\u{0631}\u{0628}\u{0650}\u{0651}", finalVowels: false), "\u{0631}\u{0628}\u{0651}\u{0650}"))
        // 3.0: only the end of what is said is a sentence's end; a piece that goes on keeps its last word as written
        XCTAssertTrue(Self.same(PhononArabic.prepare("فَتَحَ وَدَخَلَ", ends: false), "فَتَحَ وَدَخَلَ"))
        XCTAssertTrue(Self.same(PhononArabic.prepare("فَتَحَ وَدَخَلَ", ends: true), "فَتَحَ وَدَخَلَا"))
        XCTAssertTrue(PhononArabic.prepare("البَابُ. ثُمَّ", ends: false).hasPrefix("البَابُو."), "a full stop still ends its sentence")
    }
}
