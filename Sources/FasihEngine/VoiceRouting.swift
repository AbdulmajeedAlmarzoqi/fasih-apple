import FasihText
import FasihTextSupport
import Foundation

extension SpeechEngine {
    /// _NUMBER_IN_LATIN: do not take a number out of a version, identifier or URL.
    static let numberInLatin = re(#"(?<![\w./@:=&?#-])([$€£¥]?[0-9٠-٩]+(?:[.,:/٫٬-][0-9٠-٩]+)*(?:[ ]?[%٪]|[$€£¥°])?)(?![\w/@=&#])"#)

    struct VoiceRun: Equatable {
        let isArabic: Bool
        var text: String
        let markedNumber: Bool
    }

    /// _split_by_voice: keep currency, brackets and following punctuation with a number
    /// marked by the text pipeline. Only the speech driver can request these boundaries.
    static func splitByVoice(_ text: String) -> [VoiceRun] {
        var runs: [VoiceRun] = []
        func add(_ piece: String) {
            for run in Segmentation.splitByScript(piece) {
                runs.append(.init(isArabic: run.isArabic, text: run.text, markedNumber: false))
            }
        }
        guard text.pyContains(ArabicPipeline.numOn) else {
            add(text)
            return runs
        }
        for (index, piece) in markedNumber.split(text).enumerated() where !piece.isEmpty {
            if index % 2 == 1 {
                var number = piece
                if let prev = runs.last, !prev.text.unicodeScalars.contains(where: \.pyIsAlnum) {
                    number = runs.removeLast().text + number
                }
                runs.append(.init(isArabic: false, text: number, markedNumber: true))
            } else if !runs.isEmpty && !piece.unicodeScalars.contains(where: \.pyIsAlnum) {
                runs[runs.count - 1].text += piece
            } else {
                add(piece)
            }
        }
        return runs
    }

    static let markedNumber = re(ArabicPipeline.numOn + "([^" + ArabicPipeline.numOff + "]*)" + ArabicPipeline.numOff)

    /// The script next to a spelled symbol. A Latin identifier such as a.com stays
    /// together even in an Arabic sentence. Ambiguous boundaries keep the system's choice.
    static func secondaryContext(_ letters: [String], at i: Int) -> Bool {
        func script(_ j: Int) -> Bool? {
            guard let c = letters[j].unicodeScalars.first, c.pyIsAlpha else { return nil }
            return !Segmentation.isArabic(c)
        }
        let left = stride(from: i - 1, through: max(i - 200, 0), by: -1).lazy.compactMap(script).first
        let right = ((i + 1)..<min(i + 201, letters.count)).lazy.compactMap(script).first
        return (left ?? right) == true && (right ?? left) == true
    }
}

/// Spoken punctuation and emoji names from CLDR. Used on the speech thread with
/// the engine lock held. Keep just the current language in memory.
final class SymbolNames {
    private let directory: URL?
    private var current: String?
    private var names: [String: String] = [:]

    init(directory: URL?) { self.directory = directory }

    func name(_ piece: String, language: String) -> String? {
        guard let c = piece.unicodeScalars.first, let fallback = SpeechEngine.symbolName(piece) else { return nil }
        // A sign specific to Arabic, such as a Qur'anic annotation, keeps its Arabic name.
        if (0x600...0x6ff).contains(c.value) && c.properties.generalCategory != .otherPunctuation { return nil }
        let code = SpeechEngine.languageCode(language)
        let key = code == "nb" ? "no" : code
        if current != key {
            names = [:]
            current = key
            if let directory, key.utf8.count == 2, key.utf8.allSatisfy({ (97...122).contains($0) }),
               let data = try? Data(contentsOf: directory.appendingPathComponent(key + ".json")),
               let read = try? JSONDecoder().decode([String: String].self, from: data) {
                names = read
            }
        }
        var id = piece.replacingOccurrences(of: "\u{FE0F}", with: "").replacingOccurrences(of: "\u{FE0E}", with: "")
        if !["ar", "fa", "ur", "ps", "sd", "ug", "ckb"].contains(code) {
            id = ["،": ",", "؛": ";", "؟": "?", "٪": "%"][id] ?? id
        }
        if code == "en", let simple = [".": "dot", "-": "dash", "@": "at", "/": "slash", "\\": "backslash"][id] {
            return simple
        }
        return names[id] ?? names[piece] ?? fallback
    }
}
