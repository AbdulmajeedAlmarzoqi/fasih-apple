import Foundation
import XCTest
@testable import FasihPBT
import FasihTextSupport

/// The goldens of FasihPBT's own corpora (Tests/Corpus/pbt_*.txt), aimed at each
/// function's branches, including the functions the pipeline does not call.
final class PBTCorpusTests: XCTestCase {
    let dm = Fixtures.dm

    /// Splits a "\t"-separated golden input into the Python call's arguments.
    func args(_ s: String) -> [String] { s.pySplit("\t") }

    // MARK: names

    func testSingleCharNames() throws {
        try Golden.check("pbt_textnorm.get_single_char_name.pbt_chars") { PBTTextNorm.singleCharName($0, self.dm) }
        try Golden.check("pbt_textnorm.get_single_char_name.pbt_emoji") { PBTTextNorm.singleCharName($0, self.dm) }
        // the public form: "" where the Python returns None
        try Golden.check("pbt_textnorm.get_single_char_name.pbt_chars") { s -> String? in
            let n = PBTTextNorm.getSingleCharName(s, dictionaries: self.dm)
            return n.isEmpty ? nil : n
        }
        try Golden.checkBool("pbt_textnorm.is_pre_diacritized_spelling.pbt_chars") { PBTTextNorm.isPreDiacritizedSpelling($0, dictionaries: self.dm) }
        try Golden.check("pbt_textnorm.name_lone_diacritics.pbt_chars") { PBTTextNorm.nameLoneDiacritics($0, dictionaries: self.dm) }
    }

    // MARK: presentation forms, normalize

    func testPresentationForms() throws {
        try Golden.check("pbt_textnorm.normalize_presentation_forms.pbt_forms") { PBTTextNorm.normalizePresentationForms($0) }
        try Golden.check("pbt_textnorm.normalize.pbt_forms") { PBTTextNorm.normalize($0, dictionaries: self.dm) }
    }

    func testNormalize() throws {
        try Golden.check("pbt_textnorm.normalize.pbt_norm") { PBTTextNorm.normalize($0, dictionaries: self.dm) }
        try Golden.check("pbt_textnorm.fold_digits.pbt_norm") { PBTTextNorm.foldDigits($0) }
        try Golden.check("pbt_textnorm.ArNorm.normalize.pbt_norm") { PBTTextNorm.ArNorm.normalize($0, dictionaries: self.dm) }
        try Golden.check("pbt_textnorm.LatinTransliterator.transliterate.pbt_norm") { PBTTextNorm.LatinTransliterator.transliterate($0) }
    }

    func testNumbers() throws {
        typealias N = PBTTextNorm.Num2WordsAr
        typealias A = PBTTextNorm.ArNorm
        try Golden.checkJSON("pbt_textnorm.Num2WordsAr.to_cardinal.pbt_numbers") { s -> Any? in
            PyInt(s).map { N.toCardinal($0) } ?? Golden.Raised()
        }
        try Golden.checkJSON("pbt_textnorm.Num2WordsAr.to_ordinal.pbt_numbers") { s -> Any? in
            PyInt(s).map { N.toOrdinal($0) } ?? Golden.Raised()
        }
        try Golden.checkJSON("pbt_textnorm.ArNorm.ordinal_definite.pbt_numbers") { s -> Any? in
            PyInt(s).map { A.ordinalDefinite($0) } ?? Golden.Raised()
        }
        try Golden.checkJSON("pbt_textnorm.ArNorm.get_diac_minute.pbt_numbers") { s -> Any? in
            PyInt(s).map { A.getDiacMinute($0) } ?? Golden.Raised()
        }
        try Golden.check("pbt_textnorm.ArNorm.cardinal.pbt_numbers") { A.cardinal($0) }
    }

    // MARK: vowelled text

    func testVowelledFixes() throws {
        try Golden.check("pbt_textnorm.dedupe_tanween.pbt_vowelled") { PBTTextNorm.dedupeTanween($0) }
        try Golden.check("pbt_textnorm.fix_bare_hamza_vowel.pbt_vowelled") { PBTTextNorm.fixBareHamzaVowel($0) }
        try Golden.check("pbt_textnorm.swap_tanween_fatha_alif.pbt_vowelled") { PBTTextNorm.swapTanweenFathaAlif($0) }
        try Golden.check("pbt_textnorm.swap_shadda_harakah.pbt_vowelled") { PBTTextNorm.swapShaddaHarakah($0) }
        try Golden.check("pbt_textnorm.shadda_before_harakah.pbt_vowelled") { PBTTextNorm.shaddaBeforeHarakah($0) }
        try Golden.check("pbt_textnorm.harakah_before_shadda.pbt_vowelled") { PBTTextNorm.harakahBeforeShadda($0) }
        try Golden.check("pbt_textnorm.sukoonize_end_of_sentence.pbt_vowelled") { PBTTextNorm.sukoonizeEndOfSentence($0) }
        try Golden.checkJSON("pbt_textnorm.parse_chars_with_diac.pbt_vowelled") { s -> Any? in
            PBTTextNorm.parseCharsWithDiac(s).map { [String($0.base), $0.diac] }
        }
    }

    func testNaaPronoun() throws {
        try Golden.checkJSON("pbt_textnorm.fix_naa_pronoun.pbt_naa") { s -> Any? in
            let a = self.args(s)
            return a.count == 2 ? PBTTextNorm.fixNaaPronoun(a[0], a[1]) : Golden.Raised()
        }
    }

    // MARK: emojis

    func testEmojis() throws {
        try Golden.check("dictionary_manager.replace_emojis.pbt_emoji") { self.dm.replaceEmojis($0) }
        try Golden.check("dictionary_manager.get_emoji_or_symbol_name.pbt_emoji") { self.dm.getEmojiOrSymbolName($0) }
        try Golden.checkBool("dictionary_manager.is_genuine_emoji_or_flag.pbt_emoji") { DictionaryManager.isGenuineEmojiOrFlag($0) }
    }

    // MARK: default rules and their patterns

    func testDefaultRules() throws {
        try Golden.check("dictionary_manager.apply_default_rules.pbt_rules") { self.dm.applyDefaultRules($0) }
    }

    func testFlexibleRegexPatterns() throws {
        // the pattern text and the IGNORECASE flag, exactly as Python's build_flexible_regex
        // (a second argument is caps_exact, 2.2: any non-empty string is true)
        for name in ["dictionary_manager.build_flexible_regex.pbt_flexible", "dictionary_manager.build_flexible_regex.pbt_flexible_v22"] {
            try Golden.checkJSON(name) { s -> Any? in
                let a = self.args(s)
                guard a.count == 1 || a.count == 2 else { return Golden.Raised() }
                return FlexibleRegex(a[0], capsExact: a.count == 2 && !a[1].isEmpty).map { [$0.pattern, $0.ignoreCase] as [Any] }
            }
        }
    }

    /// The Latin boundaries of 2.2 under IGNORECASE, as Python's `re` matches them (counted with Python 3.14 over
    /// every code point): `[a-zA-Z0-9_\u00C0-\u024F'\u2019]`, the same without the apostrophes, and `[a-zA-Z]`.
    func testLatinBoundaryClasses() {
        XCTAssertEqual(FlexibleRegex.latinWordApostropheIgnoreCase.count, 494)
        XCTAssertEqual(FlexibleRegex.latinWordIgnoreCase.count, 492)
        XCTAssertEqual(FlexibleRegex.asciiLettersIgnoreCase.count, 56)
        for extra: UInt32 in [0x253, 0x292, 0x1E9E, 0x212A, 0x212B, 0x2C65, 0xA7DC] {
            XCTAssertTrue(FlexibleRegex.latinWordIgnoreCase.contains(extra), String(extra, radix: 16))
        }
    }

    func testEntryAdaptations() throws {
        try Golden.checkJSON("dictionary_manager._fix_split.pbt_entries") { s -> Any? in
            let a = self.args(s)
            return a.count == 2 ? DictionaryManager.fixSplit(a[0], a[1]) : Golden.Raised()
        }
        try Golden.checkJSON("dictionary_manager._fasih_entry.pbt_entries") { s -> Any? in
            let a = self.args(s)
            return a.count == 2 ? DictionaryManager.fasihEntry(a[0], a[1]) : Golden.Raised()
        }
    }

    // MARK: user dictionary

    func testUserDictionary() throws {
        XCTAssertFalse(Fixtures.user.isEmpty)
        try Golden.check("dictionary_manager.apply_user_dictionary.pbt_userdic") { Fixtures.user.applyUserDictionary($0) }
        try Golden.check("dictionary_manager.apply_user_dictionary.pbt_userdic_all") { Fixtures.user.applyUserDictionary($0) }
    }
}
