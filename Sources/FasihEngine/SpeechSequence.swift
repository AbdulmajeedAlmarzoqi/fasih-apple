import Foundation

/// One element of what is to be spoken, the way NVDA hands it to a synth driver: text and
/// commands in order. The system's SSML is turned into this, so Fasih's driver logic
/// (`patch_driver.py`) can run unchanged on it.
public enum SpeechItem: Equatable, Sendable {
    case text(String)
    /// NVDA's CharacterModeCommand: spell what follows (SSML `say-as characters`).
    case characterMode(Bool)
    /// NVDA's PitchCommand/RateCommand/VolumeCommand: a multiplier of the utterance's own
    /// value (1 = back to it).
    case pitch(Double)
    case rate(Double)
    case volume(Double)
    /// NVDA's LangChangeCommand: the language of what follows (nil: the voice's own).
    case language(String?)
    /// NVDA's IndexCommand: a bookmark reported when the audio reaches it (SSML `mark`).
    case mark(String)
    /// NVDA's BreakCommand: a pause in milliseconds (SSML `break`).
    case pause(Int)

    var isText: Bool { if case .text = self { return true } else { return false } }
}

/// A speech request in Fasih's terms: the items and the prosody of the whole utterance.
public struct SpeechSequence: Equatable, Sendable {
    public var items: [SpeechItem] = []
    /// The utterance's speaking rate, relative to the voice's normal rate (VoiceOver's rate).
    public var rate: Double = 1
    /// Pitch and volume, relative to the voice's own (1 = unchanged).
    public var pitch: Double = 1
    public var volume: Double = 1
    /// The language the request is marked with, if any (BCP 47).
    public var language: String?

    public init(items: [SpeechItem] = [], rate: Double = 1, pitch: Double = 1, volume: Double = 1, language: String? = nil) {
        self.items = items
        self.rate = rate
        self.pitch = pitch
        self.volume = volume
        self.language = language
    }

    /// Plain text: a single text item.
    public init(text: String) { self.init(items: [.text(text)]) }

    /// The text alone (for logs, previews and the plain-text fallback).
    public var plainText: String {
        items.compactMap { if case .text(let t) = $0 { return t } else { return nil } }.joined()
    }
}

/// Reads the SSML the system sends a speech-synthesis provider (VoiceOver, Spoken Content,
/// AVSpeechSynthesizer) into a `SpeechSequence`.
///
/// What VoiceOver sends looks like
/// `<speak><prosody rate="189.99995%" volume="+0.0dB"><s><lang xml:lang="ar-SA">…</lang></s></prosody></speak>`;
/// on macOS each item (a label, its role, a spelled letter) comes as its own `<voice>`
/// with no space between them. The prosody around the first text is the utterance's
/// own; later changes (VoiceOver lowers the pitch for a hint or a word) become commands.
public enum SSMLReader {
    public static func read(_ ssml: String) -> SpeechSequence {
        let parser = Parser()
        let xml = XMLParser(data: Data(ssml.utf8))
        xml.delegate = parser
        xml.shouldProcessNamespaces = false
        if xml.parse() {
            return parser.finish()
        }
        // Not well-formed: speak the text with anything tag-like removed.
        let plain = ssml.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
        return SpeechSequence(text: plain)
    }

    // MARK: - value scales

    /// "+12%" / "-40%" relative changes, as fractions of an octave: this is how VoiceOver's
    /// pitch changes sound with Apple's own voices (macOS sends -40%, -100%, +50%; iOS -15%).
    /// Absolute "120%", "1.2", semitones "+2st" and keywords are read as such.
    static func pitchFactor(_ raw: String, base: Double) -> Double {
        let s = raw.trimmingCharacters(in: .whitespaces).lowercased()
        let keywords: [String: Double] = ["x-low": 0.6, "low": 0.8, "medium": 1, "default": 1, "high": 1.2, "x-high": 1.4]
        if let k = keywords[s] { return k }
        var factor = 1.0
        if s.hasSuffix("%"), let n = Double(s.dropLast()) {
            factor = (s.hasPrefix("+") || s.hasPrefix("-")) ? pow(2, min(n, 300) / 100) : n / 100
            if !(s.hasPrefix("+") || s.hasPrefix("-")) { return clampPitch(factor) }
        } else if s.hasSuffix("st"), let n = Double(s.dropLast(2)) {
            factor = pow(2, min(max(n, -24), 24) / 12)
        } else if s.hasSuffix("hz") {
            return base  // absolute frequencies mean nothing to a voice with its own range
        } else if let n = Double(s) {
            return clampPitch(n)
        }
        return clampPitch(base * factor)
    }

    static func clampPitch(_ v: Double) -> Double { v.isFinite ? min(max(v, 0.25), 4) : 1 }

    /// "150%", "+20%", "-10%", "1.5", or a keyword.
    static func rateFactor(_ raw: String, base: Double) -> Double {
        let s = raw.trimmingCharacters(in: .whitespaces).lowercased()
        let keywords: [String: Double] = ["x-slow": 0.5, "slow": 0.75, "medium": 1, "default": 1, "fast": 1.5, "x-fast": 2]
        if let k = keywords[s] { return k }
        var v = base
        if s.hasSuffix("%"), let n = Double(s.dropLast()) {
            v = (s.hasPrefix("+") || s.hasPrefix("-")) ? base * (1 + n / 100) : n / 100
        } else if let n = Double(s) {
            v = n
        }
        return v.isFinite ? min(max(v, 0.1), 10) : base
    }

    /// "+0.0dB", "-6dB", "50%", "+10%", "0.5", or a keyword.
    static func volumeFactor(_ raw: String, base: Double) -> Double {
        let s = raw.trimmingCharacters(in: .whitespaces).lowercased()
        let keywords: [String: Double] = ["silent": 0, "x-soft": 0.25, "soft": 0.5, "medium": 0.75, "default": 1,
                                          "loud": 1.25, "x-loud": 1.5]
        if let k = keywords[s] { return k }
        var v = base
        if s.hasSuffix("db"), let n = Double(s.dropLast(2)) {
            v = base * pow(10, n / 20)
        } else if s.hasSuffix("%"), let n = Double(s.dropLast()) {
            v = (s.hasPrefix("+") || s.hasPrefix("-")) ? base * (1 + n / 100) : n / 100
        } else if let n = Double(s) {
            v = n
        }
        return v.isFinite ? min(max(v, 0), 4) : base
    }

    static func breakMilliseconds(_ attrs: [String: String]) -> Int {
        if let t = attrs["time"]?.trimmingCharacters(in: .whitespaces).lowercased() {
            if t.hasSuffix("ms"), let v = Double(t.dropLast(2)) { return max(0, Int(v)) }
            if t.hasSuffix("s"), let v = Double(t.dropLast()) { return max(0, Int(v * 1000)) }
        }
        switch attrs["strength"] ?? "medium" {
        case "none": return 0
        case "x-weak": return 100
        case "weak": return 200
        case "strong": return 700
        case "x-strong": return 1000
        default: return 400
        }
    }

    // MARK: - parser

    final class Parser: NSObject, XMLParserDelegate {
        struct Prosody: Equatable { var rate = 1.0, pitch = 1.0, volume = 1.0 }
        private var prosody = Prosody()
        private var prosodyStack: [Prosody] = []
        private var langStack: [String?] = []
        private var lang: String?
        private var sayAs: [Bool] = []
        private var subAlias: [String?] = []
        private var skipDepth = 0           // inside <audio> or <desc>: no text
        private var base: Prosody?
        private var requestLanguage: String?
        private var emitted = (prosody: Prosody(), lang: String?.none, chars: false, langSet: false)
        /// A sentence or paragraph ended: the next one is set apart by a phrase break (see
        /// `breakBetweenSentences`): nil, or whether the one that ended was spelled.
        private var sentenceEndedSpelled: Bool?
        private var items: [SpeechItem] = []

        func finish() -> SpeechSequence {
            if emitted.chars { items.append(.characterMode(false)) }
            let b = base ?? prosody
            return SpeechSequence(items: items, rate: b.rate, pitch: b.pitch, volume: b.volume,
                                  language: requestLanguage)
        }

        /// The commands that changed since the last text, then nothing else (NVDA order).
        private func sync() {
            if base == nil {
                base = prosody
                emitted.prosody = prosody
            }
            let b = base!
            if prosody.pitch != emitted.prosody.pitch { items.append(.pitch(prosody.pitch / b.pitch)) }
            if prosody.rate != emitted.prosody.rate { items.append(.rate(prosody.rate / b.rate)) }
            if prosody.volume != emitted.prosody.volume { items.append(.volume(b.volume > 0 ? prosody.volume / b.volume : 1)) }
            emitted.prosody = prosody
            if lang != emitted.lang || !emitted.langSet {
                if emitted.langSet || lang != requestLanguage { items.append(.language(lang)) }
                emitted.lang = lang
                emitted.langSet = true
            }
            let chars = sayAs.last ?? false
            if chars != emitted.chars {
                items.append(.characterMode(chars))
                emitted.chars = chars
            }
        }

        private func addText(_ s: String) {
            guard !s.isEmpty else { return }
            if !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if let spelled = sentenceEndedSpelled {
                    sentenceEndedSpelled = nil
                    breakBetweenSentences(spelled: spelled)
                }
                sync()
            }
            if case .text(let prev)? = items.last {
                items[items.count - 1] = .text(prev + s)
            } else {
                items.append(.text(s))
            }
        }

        /// Whether anything has been said yet.
        private var hasText: Bool {
            items.contains { item in
                if case .text(let t) = item { return !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                return false
            }
        }

        /// Punctuation after which RHVoice already makes a phrase break.
        static let pausing: Set<Character> = [".", ",", ";", ":", "!", "?", "…", "،", "؛", "؟", "۔", "。", "、"]

        /// A phrase break between two sentences or paragraphs, as Apple's voices make (about
        /// 260 ms with Majed at the normal rate; none at a `lang` or `voice` boundary). VoiceOver
        /// sends the parts of an announcement, such as a label and its trait, as sentences of
        /// their own, which were joined by a line break and read without one ("موافق زر",
        /// not "موافق، زر"). RHVoice pauses only at punctuation, so the sentence gets a comma
        /// ("،" after Arabic) and a short break, and the pause follows the speaking rate. A spelled sentence, where
        /// a comma would be spelled too, gets a pause instead. Nothing is added after the last
        /// sentence, nor where the text or an explicit break already makes a pause.
        private func breakBetweenSentences(spelled: Bool) {
            var i = items.count - 1
            while i >= 0 {
                switch items[i] {
                case .text(let t) where !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty:
                    let body = String(t.reversed().drop { $0.isWhitespace }.reversed())
                    let tail = String(t.dropFirst(body.count))
                    guard let last = body.last, !Self.pausing.contains(last) else { return }
                    if spelled {
                        items.append(.pause(Int(250 / max(prosody.rate, 1))))
                    } else {
                        let arabic = last.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) || (0x0750...0x077F).contains($0.value) || (0x08A0...0x08FF).contains($0.value) || (0xFB50...0xFDFF).contains($0.value) || (0xFE70...0xFEFF).contains($0.value) }
                        items[i] = .text(body + (arabic ? "،" : ",") + (tail.isEmpty ? " " : tail))
                        // RHVoice's comma pause is shorter than Apple's sentence break, the more
                        // so at VoiceOver's rates: a short break, shorter as the rate rises, makes
                        // up the rest (about 140 ms in all at 190%, 290 ms at the normal rate)
                        items.append(.pause(Int(150 / max(prosody.rate, 1))))
                    }
                    return
                case .pause:
                    return   // an explicit break is there already
                default:
                    i -= 1
                }
            }
        }

        /// A word break, unless the text already ends with one.
        private func gap(_ sep: String = " ") {
            guard case .text(let prev)? = items.last else { return }
            if let c = prev.unicodeScalars.last, c.properties.isWhitespace {
                if sep == "\n" && c != "\n" { items[items.count - 1] = .text(prev + "\n") }
                return
            }
            items[items.count - 1] = .text(prev + sep)
        }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String] = [:]) {
            let element = name.lowercased()
            if skipDepth > 0 { skipDepth += 1; return }
            switch element {
            case "speak":
                if let l = attributes["xml:lang"] ?? attributes["lang"] { lang = l; requestLanguage = l }
            case "prosody":
                prosodyStack.append(prosody)
                if let r = attributes["rate"] { prosody.rate = SSMLReader.rateFactor(r, base: prosody.rate) }
                if let p = attributes["pitch"] { prosody.pitch = SSMLReader.pitchFactor(p, base: prosody.pitch) }
                if let v = attributes["volume"] { prosody.volume = SSMLReader.volumeFactor(v, base: prosody.volume) }
            case "lang", "voice", "s", "p", "sentence", "paragraph":
                langStack.append(lang)
                if let l = attributes["xml:lang"] ?? attributes["lang"] {
                    lang = l
                    if requestLanguage == nil && items.allSatisfy({ !$0.isText }) { requestLanguage = l }
                }
            case "say-as":
                let kind = (attributes["interpret-as"] ?? "").lowercased()
                // spelled: letters, and digits read one by one (2026: two, zero, two, six)
                sayAs.append(["characters", "spell-out", "letters", "verbatim", "spell", "digits"].contains(kind))
            case "break":
                let ms = SSMLReader.breakMilliseconds(attributes)
                if ms > 0 { items.append(.pause(ms)) }
            case "mark":
                items.append(.mark(attributes["name"] ?? ""))
            case "sub":
                subAlias.append(attributes["alias"])
                if let a = attributes["alias"] { addText(a) }
            case "audio", "desc", "metadata", "lexicon":
                skipDepth = 1
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if skipDepth > 0 { skipDepth -= 1; return }
            switch name.lowercased() {
            case "prosody":
                if let p = prosodyStack.popLast() { prosody = p }
            case "lang", "voice", "s", "p", "sentence", "paragraph":
                if let l = langStack.popLast() { lang = l }
                // VoiceOver sends each item (a label, its role, a spelled letter) as its own
                // element with no space between: "In" + "list view" must not run together.
                // A sentence or paragraph also ends its utterance piece.
                let element = name.lowercased()
                let sentence = ["s", "p", "sentence", "paragraph"].contains(element)
                gap(sentence ? "\n" : " ")
                if sentence, hasText { sentenceEndedSpelled = emitted.chars }
            case "say-as":
                _ = sayAs.popLast()
            case "sub":
                _ = subAlias.popLast()
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if skipDepth > 0 { return }
            if let alias = subAlias.last, alias != nil { return }  // the alias was said instead
            addText(string)
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            if let s = String(data: CDATABlock, encoding: .utf8) { self.parser(parser, foundCharacters: s) }
        }
    }
}
