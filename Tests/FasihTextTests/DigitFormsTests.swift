@testable import FasihText
import FasihTextSupport
import Foundation
import XCTest

/// Fasih 2.1.1: digits written in other forms and fractions are read as numbers and words, never passed to the
/// engine as they are, and numbers kept for the other voice (inside Latin text, or for the secondary voice) stay
/// digits for it to read.
final class DigitFormsTests: XCTestCase {
    static let pipeline = PipelineTests.pipeline

    func process(_ s: String, mode: ArabicPipeline.MixedPriority = .auto) -> String {
        var o = ArabicPipeline.Options()
        o.mixedPriority = mode
        o.diacritizer = .barq
        return Self.pipeline.process(s, options: o)
    }

    func testFoldDigits() {
        // (2.2: a superscript number right after a letter is a footnote mark, set apart)
        XCTAssertEqual(ArabicPipeline.foldDigits("الصفحة ０ و𝟏𝟎 و⓪ وx₂ وم²"), "الصفحة 0 و10 و0 وx2 وم 2")
        XCTAssertEqual(ArabicPipeline.foldDigits("الكتاب¹ والمرجع.²³"), "الكتاب 1 والمرجع. 23")
        XCTAssertEqual(ArabicPipeline.foldDigits("الفصل Ⅻ و⅕"), "الفصل XII و1/5")
        XCTAssertEqual(ArabicPipeline.foldDigits("½"), "نصف")
        XCTAssertEqual(ArabicPipeline.foldDigits("3½"), "3½", "left to the number reader")
        XCTAssertEqual(ArabicPipeline.foldDigits("مرحبا ١٠ و۲"), "مرحبا ١٠ و۲", "Arabic-Indic digits are read already")
        XCTAssertEqual(ArabicPipeline.foldDigits("hello 10"), "hello 10")
    }

    func testNumbersToWords() {
        XCTAssertEqual(ArabicPipeline.numbersToWords("البند ⑩ و½"), "البند   و نصف ")
        XCTAssertEqual(ArabicPipeline.numbersToWords("رقم 0"), "رقم  صفر ")
        XCTAssertEqual(ArabicPipeline.numbersToWords("بلا أرقام"), "بلا أرقام")
    }

    /// Read as numbers and words now.
    func testOtherFormsAreRead() {
        for (input, word) in [("الصفحة ⓪", "صِفْر"), ("3½ ساعة", "نِصْف"), ("القيمة 𝟏𝟎", "عَشَرَة")] {
            let out = process(input)
            XCTAssertTrue(out.contains(word), "\(input) -> \(out)")
            XCTAssertFalse(out.unicodeScalars.contains { $0.properties.numericType != nil && !(0x0660...0x0669).contains($0.value) && !("0"..."9").contains($0) }, "\(input) -> \(out)")
        }
        XCTAssertTrue(process("3½ ساعة").contains("وَنِصْف"), process("3½ ساعة"))
    }

    /// What Fasih 2.1.1 itself got wrong: a number inside Latin text, or kept for the secondary voice, is not
    /// turned into Arabic digit words.
    func testNumbersKeptForTheOtherVoice() {
        XCTAssertTrue(process("نظام Windows 11 جديد").contains("Windows 11"), process("نظام Windows 11 جديد"))
        XCTAssertTrue(process("حمّل ملف mp3 الآن").contains("mp3"), process("حمّل ملف mp3 الآن"))
        XCTAssertTrue(process("افتح report2.pdf الآن").contains("report2.pdf"), process("افتح report2.pdf الآن"))
        XCTAssertTrue(process("الساعة 10:45 مساءً", mode: .secondary).contains("10:45"), process("الساعة 10:45 مساءً", mode: .secondary))
    }
}
