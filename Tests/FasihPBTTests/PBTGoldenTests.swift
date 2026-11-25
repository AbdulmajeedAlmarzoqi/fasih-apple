import Foundation
import XCTest
@testable import FasihPBT
import FasihTextSupport

/// The package root and the shared, loaded dictionaries.
enum Fixtures {
    static let packageRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let resources = packageRoot.appendingPathComponent("Resources/Text")
    static let corpus = packageRoot.appendingPathComponent("Tests/Corpus")
    static let dm = DictionaryManager(resourcesDirectory: resources)
    /// The user dictionary the new goldens were made with (FASIH_REF_CONFIG).
    static let userConfig = corpus.appendingPathComponent("pbt_userdic")
    static let user = UserDictionary(configDirectory: userConfig)
}

/// Every golden case of pbt_textnorm and dictionary_manager.
final class PBTGoldenTests: XCTestCase {
    let dm = Fixtures.dm

    // MARK: pbt_textnorm (existing goldens)

    func testNormalizePresentationForms() throws {
        try Golden.check("pbt_textnorm.normalize_presentation_forms") { PBTTextNorm.normalizePresentationForms($0) }
    }

    func testGetSingleCharName() throws {
        try Golden.check("pbt_textnorm.get_single_char_name") { PBTTextNorm.singleCharName($0, self.dm) }
        try Golden.check("pbt_textnorm.get_single_char_name.chars") { PBTTextNorm.singleCharName($0, self.dm) }
    }

    func testIsPreDiacritizedSpelling() throws {
        try Golden.checkBool("pbt_textnorm.is_pre_diacritized_spelling") { PBTTextNorm.isPreDiacritizedSpelling($0, dictionaries: self.dm) }
    }

    func testDedupeTanween() throws {
        try Golden.check("pbt_textnorm.dedupe_tanween") { PBTTextNorm.dedupeTanween($0) }
        try Golden.check("pbt_textnorm.dedupe_tanween.vowelled") { PBTTextNorm.dedupeTanween($0) }
    }

    func testFixBareHamzaVowel() throws {
        try Golden.check("pbt_textnorm.fix_bare_hamza_vowel") { PBTTextNorm.fixBareHamzaVowel($0) }
        try Golden.check("pbt_textnorm.fix_bare_hamza_vowel.vowelled") { PBTTextNorm.fixBareHamzaVowel($0) }
    }

    func testSwapTanweenFathaAlif() throws {
        try Golden.check("pbt_textnorm.swap_tanween_fatha_alif") { PBTTextNorm.swapTanweenFathaAlif($0) }
        try Golden.check("pbt_textnorm.swap_tanween_fatha_alif.vowelled") { PBTTextNorm.swapTanweenFathaAlif($0) }
    }

    // MARK: dictionary_manager (existing goldens)

    func testApplyUserDictionaryEmpty() throws {
        // made with an empty configuration folder
        try Golden.check("dictionary_manager.apply_user_dictionary") { UserDictionary.empty.applyUserDictionary($0) }
    }

    func testApplyDefaultRules() throws {
        try Golden.check("dictionary_manager.apply_default_rules") { self.dm.applyDefaultRules($0) }
    }

    func testReplaceEmojis() throws {
        try Golden.check("dictionary_manager.replace_emojis") { self.dm.replaceEmojis($0) }
    }
}
