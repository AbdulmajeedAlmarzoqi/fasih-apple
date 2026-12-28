import XCTest
@testable import FasihTinyVoca

/// Phone sequences and zero-based stress positions from Fasih 3.2's tinyvoca_text.dialect_word.
/// A nil stress leaves the choice to the ordinary Arabic stress rules.
final class TinyDialectTests: XCTestCase {
    private func check(
        _ word: String, saudi: String, egyptian: String, levantine: String, stress: Int?,
        initial: Bool = true, afterVowel: Bool = false,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        for (dialect, expected) in [("ars", saudi), ("arz", egyptian), ("apc", levantine)] {
            let (phones, index) = Dialect.read(word, dialect, initial: initial, after: afterVowel)
            XCTAssertEqual(phones.joined(), expected, "\(dialect) \(word)", file: file, line: line)
            XCTAssertEqual(index, dialect == "arz" ? stress : nil, "\(dialect) \(word)", file: file, line: line)
        }
    }

    func testSourcesAndPronouns() {
        check("جواله", saudi: "dʒawwaːlah", egyptian: "ɡawaːlih", levantine: "ʒawwaːlo", stress: 3)
        check("كتابكن", saudi: "ktaːbkun", egyptian: "kataːbkan", levantine: "ktaːbkon", stress: 3)
        check("مدرسه", saudi: "madrasa", egyptian: "madrasa", levantine: "mudarriso", stress: 4)
        check("سيارتهم", saudi: "sajjaːrathim", egyptian: "sajjaːrathim", levantine: "sajjaːrithon", stress: 6)
        check("عملكم", saudi: "ʕamalkum", egyptian: "ʕamalkum", levantine: "ʕamalkon", stress: 3)
        check("عندهم", saudi: "ʕandhum", egyptian: "ʕanduhum", levantine: "ʕindhon", stress: 4)
        check("الاحد", saudi: "ʔalʔaħad", egyptian: "ʔilʔaħad", levantine: "ʔalʔaħad", stress: 4)
        check("قلم", saudi: "ɡalam", egyptian: "ʔalam", levantine: "ʔalam", stress: 1)
    }

    func testArticleInContext() {
        check("الشمس", saudi: "ʔaʃʃams", egyptian: "ʔiʃʃams", levantine: "ʔaʃʃamis", stress: 4)
        check("الشمس", saudi: "iʃʃams", egyptian: "iʃʃams", levantine: "iʃʃamis", stress: 3, initial: false)
        check("الشمس", saudi: "ʃʃams", egyptian: "ʃʃams", levantine: "ʃʃamis", stress: 2, initial: false, afterVowel: true)
        check("البيت", saudi: "lbeːt", egyptian: "lbeːt", levantine: "lbeːt", stress: 2, initial: false, afterVowel: true)
        check("عالشغل", saudi: "ʕaʃʃuɣul", egyptian: "ʕaʃʃuɣl", levantine: "ʕaʃʃuɣul", stress: 4)
        check("للشغل", saudi: "liʃʃuɣl", egyptian: "liʃʃuɣl", levantine: "liʃʃuɣul", stress: 4)
    }

    func testTypedVowelsAndEnding() {
        check("تُكتب" + Arabic.typed, saudi: "tuktab", egyptian: "tuktib", levantine: "tuktub", stress: 1)
        check("كَسَّر" + Arabic.typed, saudi: "kassar", egyptian: "kassar", levantine: "kassar", stress: 1)
        check("مُتّصل" + Arabic.typed, saudi: "muttasˤil", egyptian: "muttɑsˤel", levantine: "muttasˤil", stress: 4)
        check("كُتُبُهُ" + Arabic.typed, saudi: "kutubah", egyptian: "kutubu", levantine: "kutubo", stress: 1)
        check(
            "كُتُبُهُ" + Arabic.typed + Arabic.typedEnd, saudi: "kutubuhu", egyptian: "kutubuhu", levantine: "kutubuhu",
            stress: 5)
    }

    func testIsolatedLettersAndMarks() {
        for word in [
            "ٱ", "ا", "ء", "ـه", "هُ", "كَ", "ـ", "ةٌ", "ٱلْ", "وَ", "ىً", "اً", "بِهِ", "لَكَ", "ٱللَّهُ",
            "لِلَّهِ", "ّ", "ًا", "وو", "فَٱ", "ال", "آ", "ي", "وال", "ببب", "ةة", "اااا", "ويوي",
        ] {
            for d in ["ars", "arz", "apc"] {
                for first in [false, true] {
                    for suffix in ["", Arabic.typed, Arabic.typed + Arabic.typedEnd] {
                        let (p, s) = Dialect.read(word + suffix, d, initial: first, after: first)
                        if let s { XCTAssertTrue(p.indices.contains(s), "\(d) \(word)") }
                    }
                }
            }
        }
    }
}
