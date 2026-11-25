// TEMPORARY: stands in for FasihPBT.PBTTextNorm until its port lands; delete then.
import FasihPBT

enum PBTTextNorm {
    static func getSingleCharName(_ text: String, dictionaries: DictionaryManager) -> String { text }
    static func normalizePresentationForms(_ text: String) -> String { text }
    static func isPreDiacritizedSpelling(_ text: String) -> Bool { false }
    static func dedupeTanween(_ text: String) -> String { text }
    static func fixBareHamzaVowel(_ text: String) -> String { text }
    static func swapTanweenFathaAlif(_ text: String) -> String { text }
}
