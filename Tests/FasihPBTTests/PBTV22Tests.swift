import Foundation
import XCTest
@testable import FasihPBT
import FasihTextSupport

/// Fasih 2.2's dictionaries (upstream 56237df, ffaaf9e, af63555): each entry applies once, to the text as written; a
/// Latin rule read in Arabic applies only next to Arabic; built-in capitals match capitals only; word boundaries leave
/// apostrophes and accented letters alone; keycaps are emojis and a variation selector after an emoji is not read.
final class PBTV22Tests: XCTestCase {
    let dm = Fixtures.dm
    /// Tests/Corpus/pbt_userdic_v22/user-dic.json: chained entries (foo -> bar, bar -> baz...).
    static let chained = UserDictionary(configDirectory: Fixtures.corpus.appendingPathComponent("pbt_userdic_v22"))

    func testGoldens() throws {
        try Golden.check("dictionary_manager.apply_user_dictionary.pbt_userdic_v22") { Self.chained.applyUserDictionary($0) }
        try Golden.check("dictionary_manager.apply_default_rules.pbt_rules_v22") { self.dm.applyDefaultRules($0) }
        try Golden.check("dictionary_manager.replace_emojis.pbt_emoji_v22") { self.dm.replaceEmojis($0) }
        try Golden.checkBool("dictionary_manager.is_genuine_emoji_or_flag.pbt_emoji_v22") { DictionaryManager.isGenuineEmojiOrFlag($0) }
    }

    /// After 3.0 (26ece60): a phrase's first word takes its case from the sentence, with the vowel it ends with when that
    /// is its own (the pronoun ه, the mim of كم), and من قبل is left to the diacritizer.
    func testPhrasesInTheirSentence() throws {
        try Golden.check("dictionary_manager.apply_default_rules.v302") { self.dm.applyDefaultRules($0) }
        for (src, want) in [("حَقٌّ مَعْلُوم", "حَقّ مَعْلُوم"), ("إِنَّ الْعِلْمَ نُورٌ", "إِنَّ الْعِلْمَ نُورٌ"), ("عَدَمُ الإِزْعَاج", "عَدَم الإِزْعَاج"),
                            ("رَحِمَهُ الله", "رَحِمَهُ الله"), ("عَلَيْكُمُ السَّلَامُ", "عَلَيْكُمُ السَّلَامُ"), ("حَيَّاكُمُ الله", "حَيَّاكُمُ الله")] {
            XCTAssertEqual(Array(DictionaryManager.freeFirstCase(src).unicodeScalars), Array(want.unicodeScalars), src)
        }
    }

    /// An entry's output is never rewritten by another entry (foo -> bar, bar -> baz said baz).
    func testEachEntryOnce() {
        let u = UserDictionary(entries: [UserDictionaryEntry(original: "foo", replacement: "bar"),
                                         UserDictionaryEntry(original: "bar", replacement: "baz")])
        XCTAssertEqual(u.applyUserDictionary("foo"), "bar")
        XCTAssertEqual(u.applyUserDictionary("foo bar"), "bar baz")
        // what is produced is frozen until thawed: U+F000 and on, one per replacement
        var frozen: [String] = []
        XCTAssertEqual(u.applyUserDictionary("foo bar", frozen: &frozen), "\u{F000} \u{F001}")
        XCTAssertEqual(frozen, ["bar", "baz"])
        XCTAssertEqual(DictionaryManager.thaw("\u{F001}\u{F000}\u{F005}", frozen), "bazbar")
        // nor by a default rule: "la" from the user's entry is not read as لَا
        var f2: [String] = []
        let x = UserDictionary(entries: [UserDictionaryEntry(original: "xyz", replacement: "la")])
        let out = DictionaryManager.thaw(dm.applyDefaultRules(x.applyUserDictionary("قال xyz ثم", frozen: &f2), frozen: &f2), f2)
        XCTAssertEqual(out, "قال la ثُمّ")     // (ثم is a default rule of its own)
    }

    /// The «la» rule: Latin words read in Arabic letters are left out of the default rules (la, boy, earth, USD...),
    /// capitals match capitals (AI is spelled, ai is a word), and j'ai keeps its ai.
    func testLatinRules() {
        XCTAssertTrue(DictionaryManager.isLatinWordReadInArabic("la", "لَا"))
        XCTAssertTrue(DictionaryManager.isLatinWordReadInArabic("USD", "دُولاَر"))
        XCTAssertFalse(DictionaryManager.isLatinWordReadInArabic("A", "إِيه"))
        XCTAssertFalse(DictionaryManager.isLatinWordReadInArabic("C++", "سي"))
        XCTAssertFalse(DictionaryManager.isLatinWordReadInArabic("AI", "A. I"))
        XCTAssertFalse(dm.defaultRules.contains { $0.original == "la" || $0.original == "boy" || $0.original == "USD" })
        XCTAssertEqual(dm.applyDefaultRules("à la livraison"), "à la livraison")
        XCTAssertEqual(dm.applyDefaultRules("LA"), "LA")
        XCTAssertEqual(dm.applyDefaultRules("the AI said"), "the A. I said")
        XCTAssertEqual(dm.applyDefaultRules("ai"), "ai")
        XCTAssertEqual(dm.applyDefaultRules("j'ai faim"), "j'ai faim")
        XCTAssertEqual(dm.applyDefaultRules("j\u{2019}ai faim"), "j\u{2019}ai faim")
        let ai = FlexibleRegex("AI", capsExact: true)!
        XCTAssertFalse(ai.ignoreCase)
        XCTAssertTrue(FlexibleRegex("AI")!.ignoreCase)
    }

    /// A Latin rule read in Arabic applies only next to Arabic (scope of the default rules).
    func testArabicAround() {
        let sc = Array("قال: «la» ثم".unicodeScalars)
        let start = Array("قال: «".unicodeScalars).count
        XCTAssertTrue(isArabicAround(sc, start, start + 2))
        let fr = Array("à la livraison".unicodeScalars)
        XCTAssertFalse(isArabicAround(fr, 2, 4))
        XCTAssertTrue(isLatinToArabic("la", "لَا"))
        XCTAssertFalse(isLatinToArabic("لا", "لَا"))
        XCTAssertFalse(isLatinToArabic("AI", "A. I"))
    }

    /// Keycaps are emojis, and FE0F after a match is swallowed; the space is checked after the match.
    func testKeycaps() {
        XCTAssertTrue(DictionaryManager.isGenuineEmojiOrFlag("1\u{FE0F}\u{20E3}"))
        XCTAssertFalse(dm.replaceEmojis("1\u{FE0F}\u{20E3}").unicodeScalars.contains("\u{20E3}"))
        XCTAssertFalse(dm.replaceEmojis("\u{1F600}\u{FE0F} ok").unicodeScalars.contains("\u{FE0F}"))
    }
}
