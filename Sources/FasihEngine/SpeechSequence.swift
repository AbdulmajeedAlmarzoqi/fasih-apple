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
    /// The boundary between two sentences or paragraphs (SSML `s`, `p`): what comes before is
    /// spoken on its own, and the engine keeps the two apart (`ClausePause`).
    case sentenceBreak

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
    /// The request's text, for finding the words, sentences and paragraphs it speaks: the
    /// SSML's character data, in order, with its entities read.
    public var sourceText = ""
    /// Where each UTF-16 unit of `sourceText` was written in the SSML: its start and end there
    /// (an entity such as `&amp;` is longer than the character it stands for).
    public var sourceStarts: [Int] = []
    public var sourceEnds: [Int] = []

    /// The range of the request's SSML a range of `sourceText` was written in. The system takes
    /// a marker's range as one of the SSML it sent (`ssmlRepresentation`), tags counted, and
    /// gives apps the text that range covers: the words themselves, not the tags before them.
    public func ssmlRange(of r: NSRange) -> NSRange {
        guard r.location >= 0, r.location < sourceStarts.count, r.length > 0, r.length <= sourceStarts.count - r.location,
              sourceEnds.count == sourceStarts.count
        else { return r }
        let start = sourceStarts[r.location]
        return NSRange(location: start, length: sourceEnds[NSMaxRange(r) - 1] - start)
    }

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
        var sequence = parse(ssml)
        (sequence.sourceText, sequence.sourceStarts, sequence.sourceEnds) = textContent(of: ssml)
        return sequence
    }

    private static func parse(_ ssml: String) -> SpeechSequence {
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

    /// The character data of an SSML document, in order, entities read, with where each UTF-16
    /// unit of it was written in the document (its start and end): tags, comments and
    /// processing instructions are left out, CDATA is kept as it is.
    static func textContent(of ssml: String) -> (text: String, starts: [Int], ends: [Int]) {
        let u = Array(ssml.utf16)
        var text: [UInt16] = [], starts: [Int] = [], ends: [Int] = []
        text.reserveCapacity(u.count); starts.reserveCapacity(u.count); ends.reserveCapacity(u.count)
        func at(_ i: Int, _ s: String) -> Bool {
            let p = Array(s.utf16)
            return i + p.count <= u.count && Array(u[i..<i + p.count]) == p
        }
        func skip(past end: String, from i: Int) -> Int {
            let p = Array(end.utf16)
            var j = i
            while j + p.count <= u.count {
                if Array(u[j..<j + p.count]) == p { return j + p.count }
                j += 1
            }
            return u.count
        }
        var i = 0
        while i < u.count {
            let c = u[i]
            if c == 0x3C {   // <
                if at(i, "<!--") { i = skip(past: "-->", from: i + 4); continue }
                if at(i, "<![CDATA[") {
                    let end = skip(past: "]]>", from: i + 9)
                    for j in (i + 9)..<max(i + 9, end - 3) { text.append(u[j]); starts.append(j); ends.append(j + 1) }
                    i = end
                    continue
                }
                // a tag: to its closing >, outside quoted attribute values
                var j = i + 1, quote: UInt16 = 0
                while j < u.count {
                    let d = u[j]
                    if quote != 0 { if d == quote { quote = 0 } } else if d == 0x22 || d == 0x27 { quote = d } else if d == 0x3E { break }
                    j += 1
                }
                i = j + 1
                continue
            }
            if c == 0x26, let semi = (i + 1..<min(u.count, i + 12)).first(where: { u[$0] == 0x3B }) {   // &...;
                let name = String(decoding: u[(i + 1)..<semi], as: UTF16.self)
                var scalar: Unicode.Scalar?
                switch name {
                case "amp": scalar = "&"
                case "lt": scalar = "<"
                case "gt": scalar = ">"
                case "quot": scalar = "\""
                case "apos": scalar = "'"
                default:
                    if name.hasPrefix("#x") || name.hasPrefix("#X") { scalar = UInt32(name.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init) }
                    else if name.hasPrefix("#") { scalar = UInt32(name.dropFirst()).flatMap(Unicode.Scalar.init) }
                }
                if let scalar {
                    for unit in String(scalar).utf16 { text.append(unit); starts.append(i); ends.append(semi + 1) }
                    i = semi + 1
                    continue
                }
            }
            text.append(c); starts.append(i); ends.append(i + 1)
            i += 1
        }
        return (String(decoding: text, as: UTF16.self), starts, ends)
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

    /// The longest pause a `<break>` makes: any app can send SSML to a system voice, and a pause of an hour (or "nan",
    /// "inf", 1e30 s) would have stopped the speech extension or filled its memory with silence. SSML 1.1 itself
    /// expects breaks of seconds; Apple's voices also keep them short.
    static let longestBreak = 10_000

    static func breakMilliseconds(_ attrs: [String: String]) -> Int {
        if let t = attrs["time"]?.trimmingCharacters(in: .whitespaces).lowercased() {
            func clamped(_ ms: Double) -> Int { ms.isFinite ? Int(min(max(ms, 0), Double(longestBreak))) : 0 }
            if t.hasSuffix("ms"), let v = Double(t.dropLast(2)) { return clamped(v) }
            if t.hasSuffix("s"), let v = Double(t.dropLast()) { return clamped(v * 1000) }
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
        private var items: [SpeechItem] = []

        func finish() -> SpeechSequence {
            // nothing follows the last sentence
            if let lastText = items.lastIndex(where: \.isText) {
                items = items.enumerated().filter { i, item in
                    if case .sentenceBreak = item { return i < lastText }
                    return true
                }.map(\.1)
            } else {
                items.removeAll { $0 == .sentenceBreak }
            }
            if emitted.chars { items.append(.characterMode(false)) }
            let b = base ?? prosody
            return SpeechSequence(items: items, rate: b.rate, pitch: b.pitch, volume: b.volume,
                                  language: requestLanguage)
        }

        /// The commands that changed since the last text, then nothing else (NVDA order).
        private func sync() {
            if base == nil {
                // A silent first span cannot be the denominator of a later volume
                // change. Keep a neutral base and emit the silent span explicitly.
                var first = prosody
                if first.volume < Double(OutputVolume.silentBelow) { first.volume = 1 }
                base = first
                emitted.prosody = first
            }
            let b = base!
            if prosody.pitch != emitted.prosody.pitch { items.append(.pitch(prosody.pitch / b.pitch)) }
            if prosody.rate != emitted.prosody.rate { items.append(.rate(prosody.rate / b.rate)) }
            if prosody.volume != emitted.prosody.volume { items.append(.volume(prosody.volume / b.volume)) }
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
            if s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                // spaces between two sentences are no text of either
                if case .sentenceBreak? = items.last { return }
            } else {
                sync()
            }
            if case .text(let prev)? = items.last {
                items[items.count - 1] = .text(prev + s)
            } else {
                items.append(.text(s))
            }
        }

        /// The start or end of a sentence or paragraph: what was said so far is a sentence of
        /// its own (only after text, once).
        private func sentenceBoundary() {
            guard case .text(let t)? = items.last, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            items.append(.sentenceBreak)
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
            case "s", "p", "sentence", "paragraph":
                sentenceBoundary()
                langStack.append(lang)
                if let l = attributes["xml:lang"] ?? attributes["lang"] {
                    lang = l
                    if requestLanguage == nil && items.allSatisfy({ !$0.isText }) { requestLanguage = l }
                }
            case "lang", "voice":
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
                // a pause VoiceOver asks for takes the place of the one between sentences
                if case .sentenceBreak? = items.last { items.removeLast() }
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
                // A sentence or paragraph ends as a sentence of its own.
                if ["s", "p", "sentence", "paragraph"].contains(name.lowercased()) {
                    sentenceBoundary()
                } else {
                    gap(" ")
                }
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
