import Foundation
import NaturalLanguage

/// Finds, in a request's text, each word the engine is about to speak, for the word, sentence
/// and paragraph markers the system uses to highlight what is being read (Speak Screen, Speak
/// Selection) and to tell apps where speech is (`willSpeakRangeOfSpeechString`).
///
/// The engine speaks the text as Fasih's pipeline wrote it: diacritized, numbers and symbols
/// in words, Latin text by another voice, entries of the pronunciation dictionary replaced.
/// So each spoken word is compared with the next words of the request without diacritics and
/// with the forms of a letter taken as one, and also as it is said before a hamzat al-wasl,
/// its final long vowel shortened (إلى المدرسة is spoken إِلَ ٱلْمَدْرَسَةِ); a word written in a way that cannot be said as it
/// is (a number, a symbol, a word of another script, such as one the dictionary replaced) is
/// matched by the first word spoken in its place. A spoken word that matches nothing (the rest
/// of a number said in words) moves nothing on.
public final class WordAligner {
    public enum Event: Equatable, Sendable {
        case paragraph(NSRange)
        case sentence(NSRange)
        case word(NSRange)
    }

    enum Script: Equatable { case arabic, latin, other }

    struct Word {
        let range: NSRange
        let key: String
        let script: Script
    }

    let words: [Word]
    private let sentences: [NSRange]
    private let paragraphs: [NSRange]
    private var cursor = 0
    private var sentence = -1
    private var paragraph = -1
    /// How far ahead of the next word a spoken word is looked for.
    static let window = 8

    public init(text: String) {
        func ranges(_ unit: NLTokenUnit) -> [NSRange] {
            let tokenizer = NLTokenizer(unit: unit)
            tokenizer.string = text
            return tokenizer.tokens(for: text.startIndex..<text.endIndex).map { NSRange($0, in: text) }
        }
        let ns = text as NSString
        words = ranges(.word).compactMap { r in
            let key = Self.key(ns.substring(with: r))
            return key.isEmpty ? nil : Word(range: r, key: key, script: Self.script(of: key))
        }
        sentences = ranges(.sentence)
        paragraphs = ranges(.paragraph)
    }

    /// What to report as the engine reaches a spoken word: the paragraph and the sentence it
    /// begins, if it begins one, then the word; nothing if it is not found.
    public func events(forSpoken token: String) -> [Event] {
        let key = Self.key(token)
        guard !key.isEmpty, cursor < words.count else { return [] }
        let end = min(words.count, cursor + Self.window)
        if let i = (cursor..<end).first(where: { words[$0].key == key })
            ?? (cursor..<end).first(where: { Self.isShortened(words[$0].key, as: key) }) {
            return reach(i)
        }
        // one word spoken for several written ones (Ctrl+C, report.pdf)
        for i in cursor..<end {
            var joined = ""
            for j in i..<min(words.count, i + 4) {
                joined += words[j].key
                if j > i && joined == key { return reach(i, through: j) }
                if !key.hasPrefix(joined) { break }
            }
        }
        // the next word cannot be said as it is written: this is the first word said for it
        let next = words[cursor]
        if next.script == .other || next.script != Self.script(of: key) {
            return reach(cursor)
        }
        return []
    }

    private func reach(_ i: Int, through last: Int? = nil) -> [Event] {
        let j = last ?? i
        cursor = j + 1
        let r = NSRange(location: words[i].range.location, length: NSMaxRange(words[j].range) - words[i].range.location)
        var out: [Event] = []
        if let p = paragraphs.lastIndex(where: { $0.location <= r.location }), p > paragraph {
            paragraph = p
            out.append(.paragraph(paragraphs[p]))
        }
        if let s = sentences.lastIndex(where: { $0.location <= r.location }), s > sentence {
            sentence = s
            out.append(.sentence(sentences[s]))
        }
        out.append(.word(r))
        return out
    }

    // MARK: - comparing words

    /// A word as it is compared: lowercase, without diacritics, tatweel or punctuation, the
    /// forms of alef, ة and ه, ى and ي, ک and ك, ی and ي, ؤ and و, ئ and ي taken as one,
    /// Arabic-Indic digits as Western ones.
    static func key(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for c in s.lowercased().decomposedStringWithCanonicalMapping.unicodeScalars {
            switch c.value {
            case 0x064B...0x065F, 0x0670, 0x06D6...0x06ED, 0x0640: continue   // marks, tatweel
            case 0x0622, 0x0623, 0x0625, 0x0671: out.append("\u{0627}")
            case 0x0629: out.append("\u{0647}")
            case 0x0649, 0x06CC, 0x0626: out.append("\u{064A}")
            case 0x06A9: out.append("\u{0643}")
            case 0x0624: out.append("\u{0648}")
            case 0x0660...0x0669: out.unicodeScalars(append: 0x30 + c.value - 0x0660)
            case 0x06F0...0x06F9: out.unicodeScalars(append: 0x30 + c.value - 0x06F0)
            default:
                if c.properties.isAlphabetic || c.properties.numericType != nil {
                    if c.properties.generalCategory == .nonspacingMark { continue }
                    out.append(c)
                }
            }
        }
        return String(out)
    }

    /// Whether `spoken` is `written` said with its final long vowel shortened, as before a
    /// hamzat al-wasl (في → فِ, إلى → إِلَ, أبا → أَبَ), the silent alef after a plural's waw
    /// going with it (كتبوا → كَتَبُ).
    static func isShortened(_ written: String, as spoken: String) -> Bool {
        let w = Array(written.unicodeScalars)
        guard let last = w.last, ["\u{0627}", "\u{0648}", "\u{064A}"].contains(last), !spoken.isEmpty else { return false }
        if String(String.UnicodeScalarView(w.dropLast())) == spoken { return true }
        return w.count > 2 && w.suffix(2) == ["\u{0648}", "\u{0627}"] && String(String.UnicodeScalarView(w.dropLast(2))) == spoken
    }

    /// A word's script; `.other` for one that cannot be said as it is written (it has a digit
    /// in it, such as 2026م, or no letter).
    static func script(of key: String) -> Script {
        if key.unicodeScalars.contains(where: { $0.properties.numericType != nil }) { return .other }
        var latin = false
        for c in key.unicodeScalars {
            if (0x0600...0x06FF).contains(c.value) || (0x0750...0x077F).contains(c.value) || (0x08A0...0x08FF).contains(c.value),
               c.properties.isAlphabetic {
                return .arabic
            }
            if c.properties.isAlphabetic { latin = true }
        }
        return latin ? .latin : .other
    }
}

private extension String.UnicodeScalarView {
    mutating func unicodeScalars(append value: UInt32) {
        if let s = Unicode.Scalar(value) { append(s) }
    }
}
