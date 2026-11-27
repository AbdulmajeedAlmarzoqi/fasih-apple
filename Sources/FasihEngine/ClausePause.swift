import Foundation

/// The pauses that keep the parts of what VoiceOver says apart, as a listener hears them.
///
/// A voice divides its pause at a comma by the speaking rate, so at VoiceOver's top rates a
/// comma is no longer than the gaps inside a word and a list runs together. And a voice cannot pause after the last thing it is given: a mark
/// that ends one message (the voice changes after it, or a sentence ends there) is a pause
/// the engine has to make. Each kind of mark gets a pause that follows the rate but never
/// falls below what is still heard. Two sentences (VoiceOver's `<s>`: an element's name, its
/// value and its role) are kept apart the same way.
public enum ClausePause {
    public enum Kind: Sendable {
        /// , ، and the comma of East Asian text.
        case comma
        /// ; ؛ : and their fullwidth forms.
        case semicolonOrColon
        /// . ! ? ؟ … and their fullwidth forms.
        case sentenceEnd
    }

    /// Added between two sentences, at the normal rate and at the least. Kept short, so moving
    /// through items stays brisk: each sentence ends as a message of its own, and its natural
    /// ending already parts it from the next (about 110 ms at the normal rate, 145 ms at
    /// VoiceOver's usual 190%, 65 ms at 400%).
    static let sentenceMilliseconds = 50.0
    static let sentenceFloorMilliseconds = 10.0

    public static func kind(of scalar: Unicode.Scalar) -> Kind? {
        switch scalar {
        case ",", "،", "、", "，": return .comma
        case ";", "؛", ":", "；", "：": return .semicolonOrColon
        case ".", "!", "?", "؟", "…", "。", "！", "？", "．": return .sentenceEnd
        default: return nil
        }
    }

    /// The pause at the normal rate, and the shortest pause still heard at any rate: short
    /// enough to keep reading fluent, long enough to keep the parts apart.
    static func timing(of kind: Kind) -> (normal: Double, floor: Double) {
        switch kind {
        case .comma: return (120, 40)
        case .semicolonOrColon: return (150, 50)
        case .sentenceEnd: return (200, 70)
        }
    }

    /// How long the pause after a mark is heard at `rate` (1 = normal): what a voice does,
    /// but never shorter than the floor.
    public static func heardMilliseconds(_ kind: Kind, rate: Double) -> Int {
        let t = timing(of: kind)
        return Int(max(t.normal / max(0.25, rate), t.floor).rounded())
    }

    /// The pause between two sentences at `rate`.
    public static func sentenceMilliseconds(rate: Double) -> Double {
        max(sentenceMilliseconds / max(0.25, rate), sentenceFloorMilliseconds)
    }

    /// The break to ask RHVoice for after a comma, semicolon or colon inside its text, or nil
    /// where its own pause is long enough at this rate. RHVoice's break replaces its pause at
    /// the mark and is not divided by the rate (measured: a 100 ms break after a comma is heard
    /// as 90 to 120 ms from the normal rate to 400%, while the comma alone falls from 160 ms
    /// to 30 ms), so the break asked for is the pause to be heard.
    public static func breakMilliseconds(_ kind: Kind, rate: Double) -> Int? {
        guard kind != .sentenceEnd else { return nil }
        let t = timing(of: kind)
        guard t.normal / max(0.25, rate) < t.floor else { return nil }
        return Int(t.floor.rounded())
    }

    /// The mark that ends `text`, looking past spaces and closing brackets or quotes.
    public static func trailingKind(of text: String) -> Kind? {
        for scalar in text.unicodeScalars.reversed() {
            if scalar.properties.isWhitespace { continue }
            if let kind = kind(of: scalar) { return kind }
            switch scalar.properties.generalCategory {
            case .closePunctuation, .finalPunctuation: continue
            default:
                if scalar == "\"" || scalar == "'" { continue }
                return nil
            }
        }
        return nil
    }

    /// Whether the mark at `index` separates parts of the text: a space follows, then more
    /// text. A comma or colon inside a number, a time or an address does not.
    static func isClauseBoundary(_ scalars: [Unicode.Scalar], at index: Int) -> Bool {
        guard index + 1 < scalars.count, scalars[index + 1].properties.isWhitespace else { return false }
        return scalars[(index + 1)...].contains { !$0.properties.isWhitespace }
    }

    /// `text` with the breaks RHVoice needs after its clause marks at `rate`, as SSML pieces:
    /// the escaped text, then `<break>` tags where they belong.
    static func withBreaks(_ text: String, rate: Double, escape: (String) -> String) -> String {
        let scalars = Array(text.unicodeScalars)
        var out = ""
        var piece = String.UnicodeScalarView()
        for (i, scalar) in scalars.enumerated() {
            piece.append(scalar)
            if let kind = kind(of: scalar), isClauseBoundary(scalars, at: i), let ms = breakMilliseconds(kind, rate: rate) {
                out += escape(String(piece)) + #"<break time="\#(ms)ms"/>"#
                piece = String.UnicodeScalarView()
            }
        }
        return out + escape(String(piece))
    }
}
