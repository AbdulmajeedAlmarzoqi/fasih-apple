import FasihClarity
import FasihPBT
import FasihTextSupport
import Foundation

/// Port of Fasih's `arabic_pipeline.py`: everything done to a piece of text before RHVoice
/// sees it. It combines ClaritySynth's number/date/currency reading and diacritization that
/// keeps the writer's own harakat; PlanetBlindTech's user dictionary, default pronunciation
/// rules, emoji and symbol names, single-character names, presentation-form cleanup and
/// post-diacritization fixes; and Fasih's own connected-speech hamzat al-wasl marking, waqf
/// and everyday case endings. Any failure falls back to the text so far, so speech never stops.
public final class ArabicPipeline: @unchecked Sendable {
    /// `options` of the Python module (set by the driver from NVDA's settings).
    public struct Options: Equatable, Sendable {
        public var readEmojis = true
        public var pausalEnding = true
        public var fullCase = false
        public var mixedPriority: MixedPriority = .auto
        public var diacritizer: DiacritizerKind = .rawi
        public init() {}
    }

    /// Mixed Arabic and Latin text.
    public enum MixedPriority: String, Codable, CaseIterable, Sendable {
        /// Latin text goes to the secondary voice exactly as written, with a number just
        /// before a Latin word (5 PM).
        case auto
        /// Numbers, symbols and Roman numerals read in Arabic (1.0).
        case arabic
        /// The secondary voice reads numbers too.
        case secondary
    }

    let pbt: PBTAdapter
    private let models: URL
    private let backendLock = NSLock()
    private var rawi: RawiDiacritizer??
    private var barq: BarqDiacritizer??
    private var userStamp: AnyHashable?

    /// `textResources`: Default-dic.json and emojis.json; `models`: rawi_fasih.bin,
    /// rawi_vocab.json and barq.tash.
    public init(textResources: URL, models: URL) {
        pbt = PBTAdapter(resources: textResources)
        self.models = models
    }

    // MARK: - dictionaries and diacritizers

    /// `init_dictionaries`: the user's pronunciation dictionary.
    public func setUserDictionary(_ entries: [(original: String, replacement: String)]) {
        pbt.setUserEntries(entries)
    }

    /// Replaces the user dictionary when `stamp` differs from the last one given.
    public func setUserDictionary(_ entries: @autoclosure () -> [(original: String, replacement: String)], stamp: AnyHashable?) {
        backendLock.lock()
        let same = stamp == userStamp
        if !same { userStamp = stamp }
        backendLock.unlock()
        if !same { pbt.setUserEntries(entries()) }
    }

    /// The diacritizer for a choice, loaded on first use; Barq falls back to Rawi if it
    /// cannot load (`set_diacritizer`), and nil means none can (speech goes on without).
    public func backend(_ kind: DiacritizerKind) -> DiacritizerBackend? {
        backendLock.lock()
        defer { backendLock.unlock() }
        if kind == .barq {
            if barq == nil { barq = .some(BarqDiacritizer(modelURL: models.appendingPathComponent("barq.tash"))) }
            if case .some(.some(let b)) = barq { return b }
        }
        if rawi == nil {
            rawi = .some(RawiDiacritizer(modelURL: models.appendingPathComponent("rawi_fasih.bin"),
                                         vocabURL: models.appendingPathComponent("rawi_vocab.json")))
        }
        if case .some(.some(let r)) = rawi { return r }
        return nil
    }

    /// `preload`: loads the diacritizer so the first utterance is not slow.
    public func preload(options: Options) {
        if let b = backend(options.diacritizer) {
            _ = Tashkeel.diacritizeStrict("بسم", backend: b)
        }
        _ = pbt.ready
    }

    // MARK: - small rewrites

    static let tanAfterAlif = re("\u{0627}\u{064B}")                                  // اً -> ًا (standard spelling)
    static let fathaTan = re("\u{064E}+(?=[\u{0627}\u{0649}]?\u{064B})|(?<=\u{064B})\u{064E}+")  // fatha next to tanween
    static let dup = re("([\u{064B}-\u{0652}])\\1+")                                   // the same mark twice

    static func tanweenPre(_ text: String) -> String { tanAfterAlif.sub("\u{064B}\u{0627}", text) }

    static let alifFathaRx = re("([\u{0628}-\u{064A}])\u{0627}\u{064E}")
    /// A fatha written on the alif instead of the letter before it (لاَم) would read the alif
    /// as a hamza (لَآم): put the fatha back on the letter (لَام).
    static func alifFatha(_ text: String) -> String { alifFathaRx.sub("\\1\u{064E}\u{0627}", text) }

    /// Invisible format characters (ZWNJ, ZWJ, zero-width space, direction marks, BOM, soft
    /// hyphen): the voice read them as breaks inside a word.
    static let invisible = re("[\u{00AD}\u{061C}\u{200B}-\u{200F}\u{202A}-\u{202E}\u{2060}-\u{2064}\u{2066}-\u{2069}\u{FEFF}]")
    static let tatweel = "\u{0640}"

    /// Whether `c` is never seen, so never spoken: the `invisible` characters, and every
    /// other character Unicode marks as default ignorable (variation selectors, tags...).
    public static func isInvisible(_ c: Unicode.Scalar) -> Bool {
        switch c.value {
        case 0x00AD, 0x061C, 0x200B...0x200F, 0x202A...0x202E, 0x2060...0x2064, 0x2066...0x2069, 0xFEFF: return true
        default: return c.properties.isDefaultIgnorableCodePoint
        }
    }

    /// Whether `text` has nothing to say but invisible characters (spaces aside).
    public static func isInvisibleOnly(_ text: String) -> Bool {
        var any = false
        for c in text.unicodeScalars where !c.properties.isWhitespace {
            guard isInvisible(c) else { return false }
            any = true
        }
        return any
    }

    static let digitClass = "0-9\u{0660}-\u{0669}\u{06F0}-\u{06F9}"
    static let arabicPercentAfter = re("(?<=[\(digitClass)])(\\s*)\u{066A}")
    static let arabicPercentBefore = re("\u{066A}(?=\\s*[\(digitClass)])")
    static let percentFirst = re("(?<![\(digitClass).,\u{066B}\u{066C}%])%\\s?([\(digitClass)]+(?:[.\u{066B}][\(digitClass)]+)?)(?![\(digitClass).,\u{066B}\u{066C}]|\\s*%)")

    /// Percentages as Arabic text writes them: the Arabic percent sign (٥٠٪, as iOS shows a
    /// battery level in Arabic) is read like %, and a sign typed before the number (%50, as
    /// right-to-left typing often leaves it) is read after it: "خمسون بالمئة", never
    /// "بالمئة خمسون".
    static func percentSigns(_ text: String) -> String {
        guard text.pyContains("\u{066A}") || text.pyContains("%") else { return text }
        var out = arabicPercentAfter.sub("\\1%", text)
        out = arabicPercentBefore.sub("%", out)
        return percentFirst.sub("\\1%", out)
    }

    /// Names said when the cursor lands on one of them alone (sent raw, they hung the engine).
    static let invisibleNames: [String: String] = [
        "\u{200C}": "مَانِعُ ٱلْوَصْل", "\u{200D}": "وَاصِل", "\u{200B}": "مَسَافَةٌ صِفْرِيَّة",
        "\u{200E}": "عَلَامَةُ ٱلْيَسَار", "\u{200F}": "عَلَامَةُ ٱلْيَمِين", "\u{061C}": "عَلَامَةٌ عَرَبِيَّة",
        "\u{00AD}": "شَرْطَةٌ مَخْفِيَّة", "\u{FEFF}": "رَمْزٌ خَفِيّ", "\u{0640}": "تَطْوِيل",
    ]

    /// `_clean_invisible`.
    static func cleanInvisible(_ input: String) -> String {
        let s = input.pyStrip
        if s.pyLen == 1 && (invisibleNames[s] != nil || invisible.match(s) != nil) {
            return invisibleNames[s] ?? "رَمْزٌ خَفِيّ"
        }
        var text = invisible.sub("", input)
        if text.pyContains(tatweel) {
            let rest = text.pyReplace(tatweel, "")
            // inside or next to words the tatweel is only stretching: dropped; alone, named
            text = rest.pyStrip.isEmpty ? invisibleNames[tatweel]! : rest
        }
        return text.pyStrip.isEmpty ? " " : text
    }

    static let alifMarks1 = re("\u{0627}[\u{064C}-\u{0652}]+")
    static let alifMarks2 = re("\u{0622}[\u{064B}-\u{0652}]+")
    /// A haraka on a bare alif (اُ، اِ، اْ، اّ) or on آ was read as an extra vowel: dropped
    /// (the alif's fathatan, اً, stays).
    static func alifMarks(_ text: String) -> String {
        alifMarks2.sub("\u{0622}", alifMarks1.sub("\u{0627}", text))
    }

    static let hamzaBelow = re("\u{0625}[\u{064E}\u{064F}]")
    static let alaykum = re("(?<=\u{064A}\u{0652})\u{0643}\u{064E}(?=\u{0645})")
    static let alayhim = re("(?<=\u{064A}\u{0652})\u{0647}[\u{064E}\u{064F}](?=\u{0645})")

    /// `_tanween_post`.
    static func tanweenPost(_ input: String) -> String {
        var text = alifMarks(alifFatha(input))
        text = hamzaBelow.sub("\u{0625}\u{0650}", text)      // إ always takes kasra
        text = alaykum.sub("\u{0643}\u{064F}", text)          // عَلَيْكُم
        text = alayhim.sub("\u{0647}\u{0650}", text)          // عَلَيْهِم
        text = tanAfterAlif.sub("\u{064B}\u{0627}", text)
        text = fathaTan.sub("", text)
        return dup.sub("\\1", text)
    }

    static let marksRx = re("[\u{064B}-\u{0652}]")
    static let loneTanweenRx = re("([\u{064B}-\u{064D}])(\u{0627}|\u{0649})?([^\u{0621}-\u{064A}]*)$")
    static let restoreTanweenRx = re("[\u{064B}-\u{0650}]?(\u{0627}|\u{0649})?([^\u{0621}-\u{064A}\u{064B}-\u{0652}]*)$")

    /// `_strip_lone_tanween`: a word whose only mark is a final tanween (منبعًا) would be kept
    /// as "already diacritized" and left bare; drop it so the model vowels the word, and
    /// remember where it was.
    static func stripLoneTanween(_ text: String) -> (String, [(Int, String)]) {
        var words = text.pySplit(" ")
        var had: [(Int, String)] = []
        for i in words.indices {
            let w = words[i]
            if let m = loneTanweenRx.search(w), marksRx.findall(w).count == 1 {
                words[i] = w.py(nil, m.start()) + (m.group(2) ?? "") + (m.group(3) ?? "")
                had.append((i, m.group(1)!))
            }
        }
        return (words.joined(separator: " "), had)
    }

    /// `_restore_tanween`.
    static func restoreTanween(_ text: String, _ had: [(Int, String)]) -> String {
        if had.isEmpty { return text }
        var words = text.pySplit(" ")
        // the Python iterates a set: the order does not matter, each word is its own
        for (i, mark) in had where i < words.count {
            let w = words[i]
            if let m = restoreTanweenRx.search(w) {
                words[i] = w.py(nil, m.start()) + mark + (m.group(1) ?? "") + (m.group(2) ?? "")
            }
        }
        return words.joined(separator: " ")
    }

    // MARK: - mixed Arabic / Latin text

    static let latWord = "[A-Za-z][A-Za-z0-9@._+\\-/'\u{2019}&#%]*"
    static let island = re("(?:\\d+(?:[.,:]\\d+)*[ \\t]*)?" + latWord + "(?:[ \\t]*[.,:;!?]?[ \\t]+(?=[A-Za-z0-9])(?:\\d+(?:[.,:]\\d+)*|" + latWord + "))*")
    static let romanOK = re("(?:X{0,2})(?:IX|IV|V?I{0,3})")
    static let arabicChar = re("[\u{0600}-\u{06FF}]")
    static let pua: UInt32 = 0xE000
    static let numberRun = re("[0-9\u{0660}-\u{0669}]+(?:[.,:/][0-9\u{0660}-\u{0669}]+)*")
    static let puaRx = re("[\u{E000}-\u{F8FF}]")

    /// `_protect`: a Latin island (a run of Latin words with what is attached to them: Ctrl+C,
    /// e-mail addresses, 5 PM, v2.0) is hidden from the Arabic normalizer and diacritizer, so
    /// the secondary voice gets it exactly as written.
    static func protect(_ text: String, mode: MixedPriority) -> (String, [String]) {
        if mode == .arabic { return (text, []) }
        var keep: [String] = []
        let sc = text.scalars
        var out = island.sub(text) { m in
            let tok = m.value
            if mode == .auto && tok.pyLen >= 2 && romanOK.fullmatch(tok) != nil {
                // a Roman numeral right after an Arabic word (الفصل IV) is read in Arabic
                let before = String(scalars: sc[..<m.start()]).pyRStrip
                if let last = before.unicodeScalars.last, arabicChar.search(String(last)) != nil { return tok }
            }
            keep.append(tok)
            return String(Unicode.Scalar(pua + UInt32(keep.count - 1))!)
        }
        if mode == .secondary {
            out = numberRun.sub(out) { m in
                keep.append(m.value)
                return String(Unicode.Scalar(pua + UInt32(keep.count - 1))!)
            }
        }
        return (out, keep)
    }

    /// `_unprotect`.
    static func unprotect(_ text: String, _ keep: [String]) -> String {
        if keep.isEmpty { return text }
        return puaRx.sub(text) { m in
            let i = Int(m.value.unicodeScalars.first!.value - pua)
            return i < keep.count ? keep[i] : ""
        }
    }

    /// `_engine_punct`: the engine only knows Latin ? and ; as sentence ends (with ؟ and ؛ a
    /// question got a comma's pause and no question intonation).
    static func enginePunct(_ s: String) -> String {
        s.isEmpty ? s : engineSafe(s).pyTranslate(["\u{061F}": "?", "\u{061B}": ";", "\u{2026}": "..."])
    }

    /// `_RARE`, `_BAD_WASL`, `_BAD_ZH`: inputs the engine cannot pronounce, which make it drop
    /// the whole sentence, not just the word: alef wasla straight after a letter that has no
    /// vowel (پٱلجبوب), tatweel next to some letters, the rare letters U+063B-U+063F, and ژ or ڨ
    /// after an alef or under a shadda (read as the nearest letters the engine always reads).
    static let rareLetters: [Unicode.Scalar: String?] = [
        "\u{063B}": "\u{0643}", "\u{063C}": "\u{0643}", "\u{063D}": "\u{064A}",
        "\u{063E}": "\u{064A}", "\u{063F}": "\u{064A}", "\u{0640}": nil,
    ]
    static let badWasl = re("(?<=[\u{0621}-\u{064A}\u{0671}-\u{06D3}])\u{0671}")
    static let badZh = re("(?<=[\u{0627}\u{0671}])[\u{0698}\u{06A8}]|[\u{0698}\u{06A8}](?=\u{0651})")

    /// `_engine_safe`.
    static func engineSafe(_ s: String) -> String {
        if s.isEmpty { return s }
        let safe = badWasl.sub("\u{0627}", s.pyTranslate(rareLetters))
        return badZh.sub(safe) { $0.value == "\u{0698}" ? "\u{062C}" : "\u{06AF}" }
    }

    // MARK: - the pipeline

    static let latinOrDigitAlone = re(#"\s*[A-Za-z0-9]\s*"#)
    static let anyDigit = re("[0-9\u{0660}-\u{0669}]")
    static let anyLatin = re("[A-Za-z]")
    static let arabicAny = re("[\u{0600}-\u{06FF}]")

    /// `_step`: a stage's result, or the text unchanged when it produced nothing.
    @inline(__always)
    static func step(_ fn: (String) -> String, _ text: String) -> String {
        let out = fn(text)
        return out.pyStrip.isEmpty ? text : out
    }

    /// `process`: `diacritize` is false for character requests (spelling, moving by
    /// character); `isCancelled` is polled by the diacritizer between sentences.
    public func process(_ input: String, diacritize: Bool = true, options: Options,
                        isCancelled: (() -> Bool)? = nil) -> String {
        var text = input
        if text.isEmpty || text.pyStrip.isEmpty { return text }
        let charRequest = !diacritize
        if Self.invisible.search(text) != nil || text.pyContains(Self.tatweel) {
            let new = Self.cleanInvisible(text)
            if new != text && new.pyStrip.isEmpty { return new }
            if Self.invisibleNames.values.contains(new) { return Self.engineSafe(Self.step(ArPrep.markWasl, new)) }
            text = new
        }
        var out = Self.step(pbt.applyUserDictionary, text)
        out = Self.step(pbt.applyDefaultRules, out)
        out = Self.percentSigns(out)
        // single characters (cursor movement, spelling): name them
        if (charRequest || out.pyStrip.pyLen == 1) && Self.latinOrDigitAlone.fullmatch(out) == nil {
            // Arabic letters, harakat and symbols get spoken names; Latin letters stay for the English voice
            let name = out.pyStrip.isEmpty ? out : Self.step(pbt.getSingleCharName, out)
            if name != out {
                // a name is said on its own, so in its pausal form (شَدَّة, not شَدَّةٌ)
                return Self.engineSafe(Self.step(ArPrep.markWasl, Self.step(ArPrep.pausalEnding, Self.alifFatha(name))))
            }
        }
        if options.readEmojis { out = Self.step(pbt.replaceEmojis, out) }
        var diacritize = diacritize
        if Self.arabicAny.search(out) == nil {
            // numbers on their own (no Latin letters) are read as Arabic words
            // ("secondary voice first" leaves them to the secondary voice, as the setting says)
            if options.mixedPriority == .secondary { return out }
            if Self.anyDigit.search(out) != nil && Self.anyLatin.search(out) == nil {
                // a digit alone has the name of its Arabic-Indic form: "0" is صِفْر, never the
                // month صَفَر the diacritizer makes of a lone صفر
                let digit = out.pyStrip
                if digit.pyLen == 1, let v = digit.unicodeScalars.first?.value, (0x30...0x39).contains(v),
                   let indic = Unicode.Scalar(0x0660 + v - 0x30) {
                    let name = Self.step(pbt.getSingleCharName, String(indic))
                    if name != String(indic) {
                        return Self.engineSafe(Self.step(ArPrep.markWasl, Self.step(ArPrep.pausalEnding, Self.alifFatha(name))))
                    }
                }
                let num = ArabicTextNormalizer.normalize(out)
                if Self.arabicAny.search(num) == nil { return out }
                out = num  // continue: diacritize the number words like any Arabic text
                diacritize = true
            } else {
                return out  // pure Latin/other text: the secondary voice reads it
            }
        }
        let (protected, keep) = Self.protect(out, mode: options.mixedPriority)
        return Self.enginePunct(Self.unprotect(arabicCore(protected, diacritize: diacritize, options: options,
                                                          isCancelled: isCancelled), keep))
    }

    static let abd = re("(?<![\u{0621}-\u{064A}])(\u{0639}\u{0628}\u{062F})(?=\u{0627}\u{0644}[\u{0621}-\u{064A}]{2})")

    /// `_arabic_core`.
    func arabicCore(_ input: String, diacritize: Bool, options: Options, isCancelled: (() -> Bool)?) -> String {
        var out = Self.step(pbt.normalizePresentationForms, input)
        out = Self.abd.sub("\\1 ", out)        // names written joined: عبدالله -> عبد الله
        out = Self.step({ ArabicTextNormalizer.normalize($0) }, out)
        if pbt.isPreDiacritizedSpelling(out) {
            return Self.step(ArPrep.markWasl, Self.alifMarks(Self.alifFatha(out)))
        }
        out = Self.step(Self.tanweenPre, out)
        if diacritize, let backend = backend(options.diacritizer) {
            let (bare, had) = Self.stripLoneTanween(out)
            let d = Tashkeel.diacritizeStrict(bare, backend: backend, isCancelled: isCancelled)
            if !d.pyStrip.isEmpty { out = Self.restoreTanween(d, had) }
            out = Self.step(pbt.dedupeTanween, out)
            out = Self.step(pbt.fixBareHamzaVowel, out)
            out = Self.step(pbt.swapTanweenFathaAlif, out)
        }
        out = Self.step(Self.tanweenPost, out)
        if !options.fullCase {
            out = Self.step(ArPrep.lightCase, out)      // everyday reading: no case endings mid-phrase
        }
        if options.pausalEnding {
            out = Self.step(ArPrep.pausalEnding, out)   // our own waqf
            out = Self.step(Self.tanweenPost, out)
        }
        return Self.step(ArPrep.markWasl, out)
    }
}
