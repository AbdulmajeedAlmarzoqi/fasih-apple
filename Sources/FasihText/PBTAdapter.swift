import FasihPBT
import FasihTextSupport
import Foundation

/// The pipeline's view of PlanetBlindTech's components (`pbt/dictionary_manager.py` and
/// `pbt/pbt_textnorm.py`, ported in FasihPBT): the default dictionary and emoji names,
/// loaded once, and the user's pronunciation dictionary, which can be replaced at any time.
final class PBTAdapter: @unchecked Sendable {
    private let resources: URL
    private let lock = NSLock()
    private var user = UserDictionary(entries: [])
    private lazy var dm: DictionaryManager = DictionaryManager(resourcesDirectory: resources)

    init(resources: URL) { self.resources = resources }

    /// Loads the default dictionaries (on first use otherwise).
    var ready: Bool {
        lock.lock(); defer { lock.unlock() }
        _ = dm
        return true
    }

    private var manager: DictionaryManager {
        lock.lock(); defer { lock.unlock() }
        return dm
    }

    func setUserEntries(_ entries: [(original: String, replacement: String)]) {
        let u = UserDictionary(entries: entries.map { UserDictionaryEntry(original: $0.original, replacement: $0.replacement) })
        lock.lock(); user = u; lock.unlock()
    }

    func applyUserDictionary(_ text: String) -> String {
        lock.lock(); let u = user; lock.unlock()
        return u.applyUserDictionary(text)
    }

    func hasUserPronunciation(_ text: String) -> Bool {
        lock.lock(); let u = user; lock.unlock()
        var frozen: [String] = []
        _ = u.applyUserDictionary(text, frozen: &frozen)
        return !frozen.isEmpty
    }

    func applyDefaultRules(_ text: String) -> String { manager.applyDefaultRules(text) }

    /// The user's entries, then the default rules, each on the text as written (2.2, `process`): what an entry
    /// produced is rewritten neither by another entry nor by a default rule.
    func applyDictionaries(_ text: String, beforeRules: (String) -> String = { $0 }) -> String {
        lock.lock(); let u = user; lock.unlock()
        var frozen: [String] = []
        let out = beforeRules(u.applyUserDictionary(text, frozen: &frozen))
        let users = frozen.count
        let ruled = manager.applyDefaultRules(out, frozen: &frozen)
        if ruled.unicodeScalars.elementsEqual(out.unicodeScalars) { return DictionaryManager.thaw(out, frozen) }
        // Fully vowelled words take precedence over default rules. Keep the user's own entries
        // frozen throughout this pass so the original word never overrides the user's replacement.
        var held = frozen
        for i in 0..<users { held[i] = String(Unicode.Scalar(0xF000 + i) ?? "\u{FFFD}") }
        let kept = QuranPrep.keepWritten(out, DictionaryManager.thaw(ruled, held))
        return DictionaryManager.thaw(kept, frozen)
    }
    func replaceEmojis(_ text: String) -> String { manager.replaceEmojis(text) }
    func getSingleCharName(_ text: String) -> String { PBTTextNorm.getSingleCharName(text, dictionaries: manager) }
    func normalizePresentationForms(_ text: String) -> String { PBTTextNorm.normalizePresentationForms(text) }
    func isPreDiacritizedSpelling(_ text: String) -> Bool { PBTTextNorm.isPreDiacritizedSpelling(text, dictionaries: manager) }
    func dedupeTanween(_ text: String) -> String { PBTTextNorm.dedupeTanween(text) }
    func fixBareHamzaVowel(_ text: String) -> String { PBTTextNorm.fixBareHamzaVowel(text) }
    func swapTanweenFathaAlif(_ text: String) -> String { PBTTextNorm.swapTanweenFathaAlif(text) }
}
