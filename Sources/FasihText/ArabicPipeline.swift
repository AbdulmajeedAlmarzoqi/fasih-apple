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
        public var numbersVoice: ReadingVoice = .auto
        public var symbolsVoice: ReadingVoice = .auto
        public var effectiveNumbersVoice: ReadingVoice {
            numbersVoice == .auto && mixedPriority == .secondary ? .secondary : numbersVoice
        }
        public var mixedPriority: MixedPriority = .auto
        /// 2.1: Rawi + Barq is the default (`options.get("diacritizer", "rawi_barq")`).
        public var diacritizer: DiacritizerKind = .rawiBarq
        /// `lone_alif_tanween` (2.1): set by the driver when the Arabic voice is Khaled, who
        /// holds the l of a lone أَلِف so long that it is heard as «اللف»; a lone alif is then
        /// named «أَلِفٌ».
        public var loneAlifTanween = false
        /// `long_run_breaks` (2.1): a stretch of more than 14 words without punctuation gets a
        /// pause at the gap the pause model finds likeliest, until none is that long. Set by the
        /// driver for bilingual voices only, whose phrasing was learned on less Arabic and rushed
        /// the end of such a stretch.
        public var longRunBreaks = false
        /// `proofing` (2.2, "Proofreading: read the harakat exactly as written"): for checking a vowelled text (a
        /// lesson, a poem, the Qur'an in Uthmani script). No fixed words, no light case endings and no pausal
        /// ending change the harakat written; the mushaf's pause signs are pauses and a verse number is read apart.
        public var proofreading = false
        /// `textnorm` (2.2): ar_textnorm's options, the driver's Arabic reading switches (counted nouns, dates, the
        /// Hijri date, times, currency, abbreviations, honorifics, codes digit by digit).
        public var textnorm = ArabicTextNormalizer.Options()
        /// The short-text rule (2.2): fewer than 8 Arabic words are diacritized by Barq when Rawi or Rawi + Barq is
        /// chosen (Rawi reads a word from the sentence around it). Off only to test Rawi on short text
        /// (`FASIH_SHORT_TEXT_BARQ=0` in the add-on).
        public var shortTextBarq = true
        /// `standard_spelling` (2.23): set by the driver when the Arabic voice is a Phonon voice, whose model was trained
        /// on ordinary spelling and reads فِي ٱلْ as said: a long vowel before hamzat al-wasl keeps its written letter,
        /// where Fasih's own voices are given the spoken short vowel (`ArPrep.markWasl(_:shorten:)`).
        public var standardSpelling = false
        /// `skip_diacritizer` (2.23): set by the driver when the Arabic voice is a Phonon voice set to read with its own
        /// diacritics: no diacritizer (Rawi, Barq) and none of the words it would vowel (`_fixed_words`); the harakat the
        /// writer put, the user's dictionary, numbers, light case, the pausal ending and the phrase breaks stay.
        public var skipDiacritizer = false
        public init() {}
    }

    /// Which voice reads numbers or symbol names in mixed text.
    public enum ReadingVoice: String, Codable, CaseIterable, Sendable { case auto, primary, secondary }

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
    /// The folder of Default-dic.json, emojis.json, ar_fixed.tsv, ar_pauses.json and
    /// en_homographs.tsv.
    public let textResources: URL
    private let backendLock = NSLock()
    private var rawi: RawiDiacritizer??
    private var barq: BarqDiacritizer??
    private var rawiBarq: RawiDiacritizer??
    private var notices: [DiacritizerNotice] = []
    private var userStamp: AnyHashable?
    private let dataLock = NSLock()
    private var fixedStorage: [String: FixedWord]?
    private var pausesStorage: PauseModel??
    private var homographsStorage: EnHomographs?

    /// `textResources`: Default-dic.json, emojis.json, ar_fixed.tsv, ar_pauses.json and
    /// en_homographs.tsv; `models`: rawi_fasih.rawn, rawi_vocab.json and barq.tash.
    public init(textResources: URL, models: URL) {
        pbt = PBTAdapter(resources: textResources)
        self.models = models
        self.textResources = textResources
        FrPrep.setResources(textResources)   // 2.2: fr_h_aspire.txt, for the French voice's liaison
    }

    // MARK: - dictionaries and diacritizers

    /// `init_dictionaries`: the user's pronunciation dictionary.
    public func setUserDictionary(_ entries: [(original: String, replacement: String)]) {
        pbt.setUserEntries(entries)
    }

    /// A user entry takes priority over the system spelling of an isolated symbol.
    public func hasUserPronunciation(_ text: String) -> Bool {
        pbt.hasUserPronunciation(text)
    }

    /// Replaces the user dictionary when `stamp` differs from the last one given.
    public func setUserDictionary(_ entries: @autoclosure () -> [(original: String, replacement: String)], stamp: AnyHashable?) {
        backendLock.lock()
        let same = stamp == userStamp
        if !same { userStamp = stamp }
        backendLock.unlock()
        if !same { pbt.setUserEntries(entries()) }
    }

    /// The diacritizer for a choice, loaded on first use; Barq, and Rawi + Barq, fall back to
    /// Rawi if they cannot load (`set_diacritizer`; 2.22: noted, `takeNotice`), and nil means none can (speech goes on
    /// without). 2.22: when Rawi does not answer, Barq diacritizes in its place (`RawiDiacritizer.standIn`); when it
    /// cannot load at all, Barq is used for it.
    public func backend(_ kind: DiacritizerKind) -> DiacritizerBackend? {
        backendLock.lock()
        defer { backendLock.unlock() }
        if kind == .barq || kind == .rawiBarq {
            if barq == nil {
                barq = .some(BarqDiacritizer(modelURL: models.appendingPathComponent("barq.tash")))
                if case .some(nil) = barq { noteLocked(.barqUnavailable) }
            }
            if kind == .barq, case .some(.some(let b)) = barq { return b }
        }
        if rawi == nil {
            let r = RawiDiacritizer(modelURL: models.appendingPathComponent("rawi_fasih.rawn"),
                                    vocabURL: models.appendingPathComponent("rawi_vocab.json"))
            r?.fallback = { [weak self] in self?.barqLoaded() }
            r?.onLastingFailure = { [weak self] in self?.note(.rawiStandIn) }
            rawi = .some(r)
        }
        if kind == .rawiBarq {
            // `_load("rawi_barq")`: Rawi, with Barq as its partner; the same Rawi model as the
            // "rawi" choice (loaded once), with a cache of its own
            if rawiBarq == nil {
                if case .some(.some(let r)) = rawi, case .some(.some(let b)) = barq {
                    rawiBarq = .some(RawiDiacritizer(hybridOf: r, partner: b))
                } else {
                    rawiBarq = .some(nil)
                }
            }
            if case .some(.some(let h)) = rawiBarq { return h }
        }
        if case .some(.some(let r)) = rawi { return r }
        // Rawi could not load: Barq diacritizes for it rather than nothing (it did not answer, as 2.22 puts it)
        if let b = barqLoadedLocked() {
            noteLocked(.rawiStandIn)
            return b
        }
        return nil
    }

    /// Barq, loaded if it was not (for Rawi's stand-in).
    func barqLoaded() -> DiacritizerBackend? {
        backendLock.lock()
        defer { backendLock.unlock() }
        return barqLoadedLocked()
    }

    private func barqLoadedLocked() -> DiacritizerBackend? {
        if barq == nil { barq = .some(BarqDiacritizer(modelURL: models.appendingPathComponent("barq.tash"))) }
        if case .some(.some(let b)) = barq { return b }
        return nil
    }

    /// `ar_tashkeel.note` (2.22): a change of diacritizer the user did not choose, kept until it is taken.
    func note(_ what: DiacritizerNotice) {
        backendLock.lock()
        noteLocked(what)
        backendLock.unlock()
    }

    private func noteLocked(_ what: DiacritizerNotice) {
        if !notices.contains(what) { notices.append(what) }
    }

    /// `take_notice` (2.22): the change of diacritizer to report once (the add-on says it before the next Arabic
    /// speech; the app writes it to its log), or nil.
    public func takeNotice() -> DiacritizerNotice? {
        backendLock.lock()
        defer { backendLock.unlock() }
        return notices.isEmpty ? nil : notices.removeFirst()
    }

    /// `preload`: loads the diacritizer so the first utterance is not slow (and the pause
    /// model and fixed words). Not the diacritizer when it is left out (`skipDiacritizer`).
    public func preload(options: Options) {
        _ = pauseModel()
        _ = fixedTable()
        if !options.skipDiacritizer, let b = backend(options.diacritizer) {
            _ = Tashkeel.diacritizeStrict("بسم", backend: b)
        }
        _ = pbt.ready
    }

    /// The English homograph keys (`en_homographs._keys`), loaded on first use, for
    /// `EnPrep.prepare(_:homographs:)`.
    public var englishHomographs: EnHomographs {
        dataLock.lock()
        defer { dataLock.unlock() }
        if let h = homographsStorage { return h }
        let h = EnHomographs(resources: textResources)
        homographsStorage = h
        return h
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
    /// A tatweel that does not carry a hamza (2.2).
    static let tatweelStretch = re("\u{0640}(?![\u{064B}-\u{0653}\u{0656}\u{0657}\u{065E}\u{0670}\u{06E2}\u{06ED}\u{08F0}-\u{08F2}]*[\u{0654}\u{0655}])")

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
    ///
    /// Not in Latin text without Arabic: in Turkish the sign comes first by rule (%50 is "yüzde elli", Fasih 2.2's
    /// Turkish front end reads it so). A number alone ("%50") is still read as Arabic writes it.
    static func percentSigns(_ text: String) -> String {
        guard text.pyContains("\u{066A}") || text.pyContains("%") else { return text }
        var out = arabicPercentAfter.sub("\\1%", text)
        out = arabicPercentBefore.sub("%", out)
        let scalars = out.unicodeScalars
        let arabic = scalars.contains { (0x0621...0x064A).contains($0.value) }
        let latin = scalars.contains { ("a"..."z").contains($0) || ("A"..."Z").contains($0) || (0xC0...0x24F).contains($0.value) }
        if latin && !arabic { return out }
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
            // 2.2: a tatweel that carries a hamza (سُـِٔلَ, ٱلۡـَٔاخِرَة, in Qur'anic script) is kept for `uthmani`, which
            // reads it as a hamza; it used to be deleted first, and سُـِٔلَ came out سِءَل
            let rest = tatweelStretch.sub("", text)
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

    /// `_LAT_WORD` (2.2: accented letters too, café, à).
    static let latWord = "[A-Za-z\u{00C0}-\u{024F}][A-Za-z\u{00C0}-\u{024F}0-9@._+\\-/'\u{2019}&#%]*"
    /// `_URL` (2.2): a web address or an e-mail is one island with everything in it (? = # : and the rest), not cut at
    /// "=" with the rest read in Arabic; trailing sentence punctuation stays outside.
    static let url = "(?:[A-Za-z][A-Za-z0-9+.\\-]*://|www\\.)[^\\s<>\"'\u{0600}-\u{06FF}]*[^\\s<>\"'.,;:!?)\\]\u{0600}-\u{06FF}\u{060C}\u{061F}]"
    /// 2.22: the number in front of an island is ASCII digits only (an Arabic-Indic number before Latin text is read in
    /// Arabic: the English voice has no rule for ١٢٣ and said nothing), and it only starts where a number starts: inside
    /// a run such as 1,2,3,... every position was tried again, which took time growing with the square of the run.
    static let island = re(url + "|" + "(?:(?<![0-9])(?<![0-9][.,:])[0-9]+(?:[.,:][0-9]+)*[ \\t]*)?" + latWord
                           + "(?:[ \\t]*[.,:;!?]?[ \\t]+(?=[A-Za-z\u{00C0}-\u{024F}0-9])(?:[0-9]+(?:[.,:][0-9]+)*|" + latWord + "))*")
    static let romanOK = re("(?:X{0,2})(?:IX|IV|V?I{0,3})")
    static let arabicChar = re("[\u{0600}-\u{06FF}]")
    static let pua: UInt32 = 0xE000
    /// The numbers "secondary voice first" gives the other voice: ASCII digits only (2.22: Arabic-Indic numbers stay with
    /// the Arabic voice).
    static let numberRun = re("[0-9]+(?:[.,:/][0-9]+)*")
    static let puaRx = re("[\u{E000}-\u{F8FF}]")

    /// Driver-only boundaries for numbers read by the secondary voice. Never kept in the
    /// dictionary or returned to text-only callers (diacritization, training).
    public static let numOn = "\u{F8FE}", numOff = "\u{F8FF}"
    static let signedNumber = re(#"(?<![0-9٠-٩A-Za-z_À-ɏ.,:/٫٬-])[-−]?[$€£¥]?[0-9٠-٩]+(?:[.,:/٫٬-][0-9٠-٩]+)*(?:[ ]?[%٪]|[$€£¥°])?(?![0-9٠-٩])"#)
    static let unitAfterNumber = re("(" + signedNumber.pattern + #")(\s*)((?:[ء-ي]\.){1,3}[ء-ي]?|كغم|كجم|ملم|ملغ|هـ|م[²³]|[ء-ي]{1,2})(?![ء-ْ])"#)
    static let clockArabic = re(#"([0-9٠-٩]{1,2}:[0-9٠-٩]{2})\s*([صم])(?![ء-ْ])"#)
    static let arabicNumerals = re("[٠-٩]")
    static let foldArabicNumber: [Unicode.Scalar: String?] = Dictionary(uniqueKeysWithValues:
        zip("٠١٢٣٤٥٦٧٨٩٫٬٪−".unicodeScalars, "0123456789.,%-".unicodeScalars.map { String($0) as String? }))

    /// _marked: the automatic secondary-first setting keeps Arabic-Indic numbers in Arabic.
    static func marked(_ number: String, voice: ReadingVoice) -> String {
        if voice == .auto && arabicNumerals.search(number) != nil { return number }
        return numOn + number.pyTranslate(foldArabicNumber) + numOff
    }

    /// _units_said: expand Arabic units before removing their numbers from the Arabic reader.
    static func unitsSaid(_ text: String, options: Options) -> String {
        let times = clockArabic.sub(text) { m in m.group(1)! + (m.group(2) == "ص" ? " صباحًا" : " مساءً") }
        return unitAfterNumber.sub(times) { m in
            let number = m.group(1)!
            let words = ArabicTextNormalizer.normalize(number + " " + m.group(3)!, options: options.textnorm).pySplit
            let alone = ArabicTextNormalizer.normalize(number, options: options.textnorm).pySplit
            guard !words.isEmpty, words != alone,
                  !words.contains(where: { $0.pyLen == 1 || $0.unicodeScalars.contains(where: \.pyIsDigit) }) else { return m.value }
            var k = 0
            while k < min(alone.count, words.count) && words[k].py(nil, 3) == alone[k].py(nil, 3) { k += 1 }
            return number + " " + words[min(k, words.count - 1)...].joined(separator: " ")
        }
    }

    /// `_protect`: a Latin island (a run of Latin words with what is attached to them: Ctrl+C,
    /// e-mail addresses, 5 PM, v2.0) is hidden from the Arabic normalizer and diacritizer, so
    /// the secondary voice gets it exactly as written.
    static func protect(_ text: String, mode: MixedPriority, markNumbers: Bool = false,
                        voice: ReadingVoice = .auto) -> (String, [String]) {
        var keep: [String] = []
        func hold(_ value: String) -> String {
            guard keep.count < 0xF8FE - Int(pua) else { return value }
            keep.append(value)
            return u(pua + UInt32(keep.count - 1))
        }
        func number(_ m: PyMatch) -> String {
            let n = marked(m.value, voice: voice)
            return n.pyContains(numOn) ? hold(n) : n
        }
        if mode == .arabic {
            let out = markNumbers ? signedNumber.sub(text, number) : text
            return (out, keep)
        }
        let sc = text.scalars
        var out = island.sub(text) { m in
            let tok = m.value
            if mode == .auto && tok.pyLen >= 2 && romanOK.fullmatch(tok) != nil {
                // a Roman numeral right after an Arabic word (الفصل IV) is read in Arabic
                // Python's text[:m.start()].rstrip()[-1] only needs the preceding
                // nonspace scalar. Copying the prefix for each numeral made an
                // Arabic table of contents take quadratic time.
                var i = m.start()
                while i > 0 && sc[i - 1].pyIsSpace { i -= 1 }
                if i > 0 && arabicChar.search(String(sc[i - 1])) != nil { return tok }
            }
            return hold(tok)
        }
        if markNumbers {
            out = signedNumber.sub(out, number)
        } else if mode == .secondary {
            out = numberRun.sub(out) { hold($0.value) }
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

    /// `_CLOCK_AMPM`, `_CODES`, `_AMOUNT_CODE` (2.2): in Arabic text, a time with AM/PM after «الساعة» and an amount
    /// with a currency code (20 USD) belong to the Arabic sentence: «الساعة 5 PM» was read «خمسة» then an English
    /// "PM", and «الرسم 20 USD.» read the number in Arabic and the code in English. They are put in Arabic words
    /// before the Latin islands are taken out.
    static let clockAmPm = re("((?:\u{0627}\u{0644})?\u{0633}\u{0627}\u{0639}\u{0629}\\s*\\d{1,2}(?:[:.]\\d{2})?)\\s*([AaPp])\\.?\\s?[Mm]\\.?(?![A-Za-z])")
    /// `_CLOCK_AMPM_AR` (2.22): a time in Arabic-Indic digits is Arabic text: its AM/PM is read in Arabic too (١٢:٣٠ PM),
    /// with or without «الساعة».
    static let clockAmPmArabicDigits = re("((?<![\u{0660}-\u{0669}])[\u{0660}-\u{0669}]{1,2}(?:[:.][\u{0660}-\u{0669}]{2})?)\\s*([AaPp])\\.?\\s?[Mm]\\.?(?![A-Za-z])")
    static let currencyCodes: [(String, String)] = [
        ("USD", "دولار"), ("EUR", "يورو"), ("GBP", "جنيه إسترليني"), ("SAR", "ريال"), ("AED", "درهم"), ("EGP", "جنيه مصري"),
        ("KWD", "دينار كويتي"), ("QAR", "ريال قطري"), ("JOD", "دينار أردني"), ("LBP", "ليرة لبنانية"), ("BHD", "دينار بحريني"),
        ("OMR", "ريال عماني"), ("IQD", "دينار عراقي"), ("SYP", "ليرة سورية"), ("MAD", "درهم مغربي"), ("TND", "دينار تونسي"),
        ("DZD", "دينار جزائري"), ("JPY", "ين"), ("CHF", "فرنك سويسري"), ("TRY", "ليرة تركية"),
    ]
    static let currencyCodeNames = Dictionary(uniqueKeysWithValues: currencyCodes)
    static let amountCode = re("(?<=[\u{0621}-\u{064A}\u{064B}-\u{0652}]\\s)(\\d[\\d,]*(?:\\.\\d+)?)\\s*("
                               + currencyCodes.map(\.0).joined(separator: "|") + ")(?![A-Za-z])")

    /// `_TIME_AMPM_AFTER_AR`, `_TEMP_LATIN` (7255e18): a clock time with AM/PM right after an Arabic word, without «الساعة»
    /// (موعدنا 3:30 PM), and a temperature in Latin letters (12°C): both were cut off as English (the C taken before the
    /// unit rule could see it).
    static let timeAmPmAfterArabic = re("(?<=[\u{0621}-\u{064A}\u{064B}-\u{0652}]\\s)(\\d{1,2}:\\d{2})\\s*([AaPp])\\.?\\s?[Mm]\\.?(?![A-Za-z])")
    static let latinTemperature = re("(\\d)\\s*\u{00B0}\\s*([CF])(?![A-Za-z])")

    /// `_ISO_STAMP` (21039dd): an ISO time stamp, with its seconds and time zone (2026-12-19T10:30:00+03:00), is put as a
    /// date and a time whole: its T was cut off as a Latin island, and what was left of it read as bare numbers.
    static let isoStamp = re(#"(?<![\d./-])(\d{4})-(\d{1,2})-(\d{1,2})T(\d{1,2}:\d{2})(?::\d{2}(?:\.\d+)?)?(?:Z|[+-]\d{2}:?\d{2})?(?![\dA-Za-z])"#)

    /// `_arabic_attached` (2.2).
    static func arabicAttached(_ text: String) -> String {
        let ampm: (PyMatch) -> String = { m in
            m.group(1)! + ("Aa".unicodeScalars.contains(m.group(2)!.unicodeScalars.first!)
                           ? " \u{0635}\u{0628}\u{0627}\u{062D}\u{064B}\u{0627}" : " \u{0645}\u{0633}\u{0627}\u{0621}\u{064B}")
        }
        var t = clockAmPmArabicDigits.sub(clockAmPm.sub(text, ampm), ampm)
        t = timeAmPmAfterArabic.sub(t, ampm)
        if t.unicodeScalars.contains("T") { t = isoStamp.sub("\\3/\\2/\\1 الساعة \\4", t) }
        t = latinTemperature.sub(t) { m in m.group(1)! + (m.group(2) == "C" ? " درجة مئوية" : " درجة فهرنهايت") }
        return amountCode.sub(t) { m in m.group(1)! + " " + currencyCodeNames[m.group(2)!]! }
    }

    /// `_OTHER_SCRIPT` (2.2): letters of scripts no Fasih voice reads (Cyrillic, Greek, Hebrew, Chinese, Japanese,
    /// Korean, Hindi, Thai...) were dropped by the engine, or silenced the whole sentence; a short phrase now says that
    /// something was skipped there.
    static let otherScriptClass = "[\u{0370}-\u{03FF}\u{0400}-\u{052F}\u{0530}-\u{058F}\u{0590}-\u{05FF}\u{0900}-\u{0DFF}\u{0E00}-\u{0EFF}"
        + "\u{10A0}-\u{10FF}\u{1100}-\u{11FF}\u{3040}-\u{30FF}\u{3400}-\u{4DBF}\u{4E00}-\u{9FFF}\u{AC00}-\u{D7AF}]"
    static let otherScriptRx = re(otherScriptClass + "+(?:[ \\t\\n\u{0300}-\u{036F}]*" + otherScriptClass + "+)*")
    /// `_OTHER_SAID`: نَصٌّ بِلُغَةٍ أُخْرَى
    static let otherSaid = " \u{0646}\u{064E}\u{0635}\u{0651}\u{064C} \u{0628}\u{0650}\u{0644}\u{064F}\u{063A}\u{064E}\u{0629}\u{064D} \u{0623}\u{064F}\u{062E}\u{0652}\u{0631}\u{064E}\u{0649} "

    /// `other_script`: runs of letters no voice reads, as the phrase نَصٌّ بِلُغَةٍ أُخْرَى.
    public static func otherScript(_ text: String) -> String {
        text.isEmpty ? text : otherScriptRx.sub(otherSaid, text)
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

    /// `_WASL_AFTER_PAUSE` (2.1): a wasl alif is silent only when a word before it carries the
    /// voice on; at the start of speech or after a pause (punctuation, a line break, brackets,
    /// quotes) it is spoken with its vowel, so it gets back a plain alif there (the engine drops
    /// ٱ: "ٱللَّه أَكبر" alone was heard "llah").
    static let waslAfterPause = re("(^|[.!?\u{061F}:\u{061B}\u{060C},;\n\"'\u{00AB}\u{00BB}()\\[\\]{}\u{2013}\u{2014}\u{2026}-])(\\s*)\u{0671}")

    /// `_engine_safe`.
    // MARK: - 2.1.1: digits in other forms

    /// `_DIGIT_WORDS` and `_FRACTION_WORDS`.
    static let digitWords = ["صفر", "واحد", "اثنان", "ثلاثة", "أربعة", "خمسة", "ستة", "سبعة", "ثمانية", "تسعة"]
    static let fractionWords: [Unicode.Scalar: String] = ["½": "نصف", "¼": "ربع", "¾": "ثلاثة أرباع", "⅓": "ثلث", "⅔": "ثلثان",
                                                          "⅛": "ثمن"]

    static let footnoteDigits = Set("\u{00B9}\u{00B2}\u{00B3}\u{2070}\u{2074}\u{2075}\u{2076}\u{2077}\u{2078}\u{2079}".unicodeScalars)
    static let footnoteAfter = Set(".,:;)»\"'".unicodeScalars)

    /// `_fold_digits` (Fasih 2.1.1): digits written in other forms (fullwidth ０, superscript ⁰, subscript ₀,
    /// mathematical 𝟎, circled ⓪) become ordinary digits, the other number forms their plain spelling (Ⅻ → XII,
    /// ⅕ → 1/5), and a fraction that is the whole text a word (½ → نصف). They reached the engine as they were.
    static func foldDigits(_ text: String) -> String {
        if text.unicodeScalars.allSatisfy(\.isASCII) { return text }
        let whole = text.pyStrip
        var out: [String] = []
        for ch in text.unicodeScalars {
            let s = String(ch)
            if (0x2150...0x218B).contains(ch.value) && fractionWords[ch] == nil {
                out.append(s.nfkc.replacingOccurrences(of: "\u{2044}", with: "/"))
            } else if let word = fractionWords[ch], !(out.last.map { $0.pyIsDigit || $0 == " " } ?? false), whole == s {
                out.append(word)
            } else if ch.pyIsDigit && !(("0"..."9").contains(ch) || (0x0660...0x0669).contains(ch.value) || (0x06F0...0x06F9).contains(ch.value)) {
                let d = ch.properties.numericValue
                // 2.2: a superscript number right after a word is a footnote mark: it stays a number of its own, set apart
                // (كتاب¹ read «كتاب واحد», not glued to the word), instead of becoming part of the word
                if d != nil && footnoteDigits.contains(ch), let last = out.last?.unicodeScalars.last,
                   last.pyIsAlpha || footnoteAfter.contains(last) {
                    out.append(" ")
                }
                out.append(d.map { String(Int($0)) } ?? s)
            } else {
                out.append(s)
            }
        }
        return out.joined()
    }

    /// `_numbers_to_words` (Fasih 2.1.1): a digit or number sign still in the Arabic text is said as a word, never
    /// passed to the engine, whose Arabic language has no rules for them (a 0 could freeze it). Applied to the
    /// Arabic text only (`_engine_safe`, which 2.2 runs before what was kept for the other voice is put back; 2.1.1
    /// said «Windows 11» as «Windows واحد واحد» and «mp3» as «mp ثلاثة»).
    static func numbersToWords(_ s: String) -> String {
        guard s.unicodeScalars.contains(where: \.pyIsNumeric) else { return s }
        var out = String.UnicodeScalarView()
        for ch in s.unicodeScalars {
            guard ch.pyIsNumeric else { out.append(ch); continue }
            if let word = fractionWords[ch] {
                out.append(contentsOf: " \(word) ".unicodeScalars)
            } else if ch.pyIsDigit, let v = ch.properties.numericValue, let d = Int(exactly: v), digitWords.indices.contains(d) {
                out.append(contentsOf: " \(digitWords[d]) ".unicodeScalars)
            } else {
                out.append(" ")
            }
        }
        return String(out)
    }

    /// `_engine_safe`: letters of other scripts named (2.2), numbers in words (2.1.1), a wasl alif after a pause
    /// spoken, and what the engine cannot pronounce made safe.
    static func engineSafe(_ input: String) -> String {
        if input.isEmpty { return input }
        var s = otherScript(input)
        s = numbersToWords(s)
        s = waslAfterPause.sub(s) { m in (m.group(1) ?? "") + (m.group(2) ?? "") + "\u{0627}" }
        let safe = badWasl.sub("\u{0627}", s.pyTranslate(rareLetters))
        return badZh.sub(safe) { $0.value == "\u{0698}" ? "\u{062C}" : "\u{06AF}" }
    }

    // MARK: - the pipeline

    static let drawn = re("[\u{FB50}-\u{FBB1}\u{FBD3}-\u{FD3D}\u{FD50}-\u{FDF2}\u{FE80}-\u{FEFC}]")
    static let latinOrDigitAlone = re(#"\s*[A-Za-z0-9]\s*"#)
    static let anyDigit = re("[0-9\u{0660}-\u{0669}]")
    static let anyLatin = re("[A-Za-z]")
    static let anyLatinOrAccented = re("[A-Za-z\u{00C0}-\u{024F}]")
    static let latinWithAccents = re("[A-Za-z][\u{0300}-\u{036F}]+")
    static let arabicAny = re("[\u{0600}-\u{06FF}]")

    /// `_mark_wasl` (2.23): hamzat al-wasl, a long vowel before it kept as written for a Phonon voice
    /// (`Options.standardSpelling`).
    static func markWasl(_ options: Options) -> (String) -> String {
        { ArPrep.markWasl($0, shorten: !options.standardSpelling) }
    }

    /// `_step`: a stage's result, or the text unchanged when it produced nothing.
    @inline(__always)
    static func step(_ fn: (String) -> String, _ text: String) -> String {
        let out = fn(text)
        return out.pyStrip.isEmpty ? text : out
    }

    /// `process`: `diacritize` is false for character requests (spelling, moving by
    /// character); `isCancelled` is polled between sentences and by Rawi during inference.
    public func process(_ input: String, diacritize: Bool = true, options: Options,
                        markNumbers: Bool = false, isCancelled: (() -> Bool)? = nil) -> String {
        var text = input
        if text.isEmpty || text.pyStrip.isEmpty { return text }
        let charRequest = !diacritize
        var diacritize = diacritize
        let markNumbers = markNumbers && options.effectiveNumbersVoice == .secondary
        // icon-font characters (Private Use Area) would collide with the placeholders used below
        if text.unicodeScalars.contains(where: { (0xE000...0xF8FF).contains($0.value) }) {
            text = Self.puaRx.sub("", text)
            if text.pyStrip.isEmpty { return text }
        }
        text = Self.foldDigits(text)
        if markNumbers && Self.anyDigit.fullmatch(text.pyStrip) != nil {
            let number = Self.marked(text.pyStrip, voice: options.numbersVoice)
            if number.pyContains(Self.numOn) { return number }
        }
        // Presentation forms, e.g. a line copied from a PDF, must count as Arabic immediately.
        if Self.drawn.search(text) != nil {
            text = Self.drawn.sub(text) { $0.value.nfkc.pyReplace(Self.tatweel, "").pyStrip }.nfc
        }
        // 2.2: a Latin letter followed by separate accents (e + ◌́, as some programs send é) is composed first, so the
        // word is not cut in two (l’école read "l'e" then "cole"); Arabic is left exactly as written
        if text.unicodeScalars.contains(where: { (0x0300...0x036F).contains($0.value) }) {
            text = Self.latinWithAccents.sub(text) { m in m.value.nfc }
        }
        if Self.invisible.search(text) != nil || text.pyContains(Self.tatweel) {
            let new = Self.cleanInvisible(text)
            if new != text && new.pyStrip.isEmpty { return new }
            if Self.invisibleNames.values.contains(new) { return Self.engineSafe(Self.step(Self.markWasl(options), new)) }
            text = new
        }
        // 2.2: the user's entries first, then the default rules, each on the text as written: what an entry produced is
        // not rewritten by another entry or by a default rule (it still goes through the diacritizer and the rest)
        var typed = text        // 7255e18: as the writer sent it, before any dictionary entry
        var out = pbt.applyDictionaries(text) { value in
            if charRequest || value.pyStrip.pyLen <= 1 { return value }
            return Self.step({ Self.uthmani($0, options: options) }, value)
        }
        out = Self.percentSigns(out)
        // single characters (cursor movement, spelling): name them
        if (charRequest || out.pyStrip.pyLen == 1) && Self.latinOrDigitAlone.fullmatch(out) == nil {
            // Arabic letters, harakat and symbols get spoken names; Latin letters stay for the English voice
            let name = out.pyStrip.isEmpty ? out : Self.step(pbt.getSingleCharName, out)
            if name != out && out.pyStrip == "\u{0627}" && options.loneAlifTanween {
                // 2.1: Khaled holds the l of a lone أَلِف so long that it is heard as «اللف»; only «أَلِفٌ» comes out right
                return "\u{0623}\u{064E}\u{0644}\u{0650}\u{0641}\u{064C}"
            }
            if name != out && name.pyLen > 2 && Self.marksRx.search(name) == nil && Self.arabicAny.search(name) != nil {
                // A lone emoji's name also needs its own harakat.
                out = name
                typed = name
                diacritize = true
            } else if name != out {
                // a name is said on its own, so in its pausal form (شَدَّة, not شَدَّةٌ)
                return Self.engineSafe(Self.step(Self.markWasl(options), Self.step(ArPrep.pausalEnding, Self.alifFatha(name))))
            }
        }
        if options.readEmojis { out = Self.step(pbt.replaceEmojis, out) }
        if Self.arabicAny.search(out) == nil {
            // numbers on their own (no Latin letters) are read as Arabic words
            // ("secondary voice first" leaves them to the secondary voice, as the setting says)
            if options.effectiveNumbersVoice == .secondary {
                if markNumbers && !out.unicodeScalars.contains(where: { $0.pyIsAlpha || ($0.pyIsNumeric && !$0.pyIsDecimal) }) {
                    return Self.signedNumber.sub(out) { Self.marked($0.value, voice: options.numbersVoice) }
                }
                return out
            }
            if Self.anyDigit.search(out) != nil && Self.anyLatin.search(out) == nil {
                // a digit alone has the name of its Arabic-Indic form: "0" is صِفْر, never the
                // month صَفَر the diacritizer makes of a lone صفر
                let digit = out.pyStrip
                if digit.pyLen == 1, let v = digit.unicodeScalars.first?.value, (0x30...0x39).contains(v),
                   let indic = Unicode.Scalar(0x0660 + v - 0x30) {
                    let name = Self.step(pbt.getSingleCharName, String(indic))
                    if name != String(indic) {
                        return Self.engineSafe(Self.step(Self.markWasl(options), Self.step(ArPrep.pausalEnding, Self.alifFatha(name))))
                    }
                }
                let num = ArabicTextNormalizer.normalize(out, options: options.textnorm)
                if Self.arabicAny.search(num) == nil { return out }
                out = num  // continue: diacritize the number words like any Arabic text
                diacritize = true
            } else if Self.otherScriptRx.search(out) != nil && Self.anyLatinOrAccented.search(out) == nil {
                // 2.2: letters no voice reads
                let one = out.pyStrip
                if charRequest && one.pyLen == 1, let name = one.unicodeScalars.first!.properties.name {
                    // one such character, being spelled: its Unicode name, in English, for the secondary voice
                    return name.pyLower
                }
                let said = Self.engineSafe(out).pyStrip
                return said.isEmpty ? out : said
            } else {
                return out  // pure Latin/other text: the secondary voice reads it
            }
        }
        if options.mixedPriority == .auto {
            out = Self.arabicAttached(out)
        }
        if markNumbers { out = Self.step({ Self.unitsSaid($0, options: options) }, out) }
        let mode: MixedPriority = options.mixedPriority == .secondary && (markNumbers || options.numbersVoice == .primary)
            ? .auto : options.mixedPriority
        let (protected, keep) = Self.protect(out, mode: mode, markNumbers: markNumbers, voice: options.numbersVoice)
        // 2.2: the Arabic engine's safety pass (digits to words, letters it cannot read) runs on the Arabic text before
        // the Latin islands are put back, not on them: "iPhone 15 Pro" stays one English island instead of "iPhone",
        // Arabic digit names, "Pro"; a number kept for the secondary voice stays for that voice to read
        return Self.unprotect(Self.enginePunct(arabicCore(protected, typed: typed, diacritize: diacritize, options: options,
                                                          isCancelled: isCancelled)), keep)
    }

    /// `_ABD`: a name written joined (عبدالله). 2.23: also after a joined و، ف، ب or ل (وعبدالرحمن), which the
    /// lookbehind used to block.
    static let abd = re("(?:(?<![\u{0621}-\u{064A}])|(?<=(?<![\u{0621}-\u{064A}])[\u{0648}\u{0641}\u{0628}\u{0644}]))(\u{0639}\u{0628}\u{062F})(?=\u{0627}\u{0644}[\u{0621}-\u{064A}]{2})")

    // MARK: - letters standing alone (26ece60)

    /// A letter standing alone inside text, such as a braille abbreviation (ش.ق.ز) or an axis name (المحور ص), reached the
    /// engine as a bare letter and was heard as its sound, not its name: only a piece that is a single character was
    /// named. Such letters are named, and the dots of an abbreviation become spaces, so its names are not read as
    /// sentences. The one-letter words و ف ب ك ل keep their sound when a word follows, typed apart (و الله، ب 50 ريال)
    /// or joined to what is not an Arabic letter (وNVDA، و«لا»، و/أو). It runs after the number reader, which has
    /// already read list labels (أ) صواب), years (1445 هـ) and ق.م. (The add-on also names a one-letter word before a
    /// punctuation name NVDA says, "b colon"; the system gives a speech synthesizer no such names.)
    private static let arabicLetter = "[\u{0621}-\u{063A}\u{0641}-\u{064A}\u{066E}-\u{066F}\u{0671}-\u{06D3}]"
    private static let notWordEdge = "[\u{0621}-\u{063A}\u{0640}\u{0641}-\u{064A}\u{066E}-\u{06D3}\u{064B}-\u{0652}\u{0670}A-Za-z0-9]"
    static let loneAbbreviation = re("(?<!\(notWordEdge))\(arabicLetter)(?:\\.\(arabicLetter))+\\.?(?!\(notWordEdge))")
    static let loneLetterInText = re("(?<!\(notWordEdge))(\(arabicLetter))[\u{064B}-\u{0652}\u{0670}]*(?!\(notWordEdge))")
    /// `_LABEL_NAMES`: a lone أ inside text is nearly always a label, read as its abjad name; the spelling name, which
    /// also gives the hamza, stays for a character read on its own.
    static let labelNames: [String: String] = ["\u{0623}": "\u{0623}\u{064E}\u{0644}\u{0650}\u{0641}"]
    /// `_JOINED_TO_NEXT`: what a one-letter word is joined to: a Latin word (a placeholder by now), an opening quotation
    /// mark or bracket.
    static func opensNext(_ c: Unicode.Scalar) -> Bool {
        (0xE000...0xF8FF).contains(c.value) || "\u{00AB}\u{201C}\u{2018}([{".unicodeScalars.contains(c)
    }

    /// `_name_lone_letters`.
    static func nameLoneLetters(_ text: String, nameOf: (String) -> String) -> String {
        func name(_ letter: String) -> String {
            if let label = labelNames[letter] { return label }
            let name = nameOf(letter)
            return name.isEmpty ? letter : name
        }
        var t = text
        if t.unicodeScalars.contains(".") {
            t = loneAbbreviation.sub(t) { m in
                m.value.unicodeScalars.filter { $0 != "." }.map { name(String($0)) }.joined(separator: " ")
            }
        }
        let sc = t.scalars
        return loneLetterInText.sub(t) { m in
            let letter = m.group(1)!, end = m.end(), next = end < sc.count ? sc[end] : nil
            if let next, fixedPrefixLetters.contains(letter.unicodeScalars.first!) {
                if next.pyIsSpace, sc[end...].contains(where: { !$0.pyIsSpace }) { return m.value }
                if opensNext(next) || (letter == "\u{0648}" && next == "/") { return m.value }
                // a straight quotation mark opens after the letter (و"لا") unless one opened before it ("ب")
                if next == "\"" || next == "'", m.start() == 0 || sc[m.start() - 1] != next { return m.value }
            }
            return name(letter)
        }
    }

    // MARK: - fixed words (2.1)

    /// One line of ar_fixed.tsv: the vowelled word, and whether it is used exactly as written.
    struct FixedWord: Sendable {
        let vowelled: String
        let exact: Bool
    }

    /// `_fixed_table`: names, places, brands and dialect words the diacritizers misread (they
    /// learnt Modern Standard Arabic), with their vowels fixed in ar_fixed.tsv. A name keeps the
    /// diacritizer's case ending; a line marked = is used as written. Loaded once.
    func fixedTable() -> [String: FixedWord] {
        dataLock.lock()
        defer { dataLock.unlock() }
        if let t = fixedStorage { return t }
        var table: [String: FixedWord] = [:]
        if let data = try? Data(contentsOf: textResources.appendingPathComponent("ar_fixed.tsv")) {
            let text = String(decoding: data, as: UTF8.self)
            for line in text.pySplit("\n") where !line.pyStartsWith("#") && line.pyContains("\t") {
                let parts = line.pySplit("\t")
                table[parts[0]] = FixedWord(vowelled: parts[1], exact: parts.count > 2 && parts[2] == "=")
            }
        }
        fixedStorage = table
        return table
    }

    static let wordRx = re("[\u{0621}-\u{064A}\u{0671}][\u{0621}-\u{0652}\u{0670}\u{0671}]*")
    static let trailingMarksRx = re("[\u{064B}-\u{0652}]+$")
    static let fixedPrefixLetters = Set("\u{0648}\u{0641}\u{0628}\u{0644}\u{0643}".unicodeScalars)
    static func isMark(_ c: Unicode.Scalar) -> Bool { (0x064B...0x0652).contains(c.value) }

    /// The bare form of a word for the fixed-word table and `_authored`: no harakat, no dagger alif, ٱ as ا.
    static func fixedBare(_ t: [Unicode.Scalar]) -> String.UnicodeScalarView {
        var bareScalars = String.UnicodeScalarView()
        for c in t where !isMark(c) && c != "\u{0670}" {
            bareScalars.append(c == "\u{0671}" ? "\u{0627}" : c)
        }
        return bareScalars
    }

    /// `_authored` (2.2): the words the writer vowelled (bare form). A fixed-word entry never replaces vowels the
    /// writer typed (عُمَان stayed عُمَان, not عَمَّان; حَسُنَ, أَسْلِمْ likewise).
    static func authored(_ text: String) -> Set<String> {
        var out = Set<String>()
        for m in wordRx.finditer(text) {
            let t = m.value.scalars
            if t.contains(where: { (0x064B...0x0651).contains($0.value) }) {
                out.insert(String(fixedBare(t)))
            }
        }
        return out
    }

    /// `_fixed_words(text, authored)`.
    func fixedWords(_ text: String, authored: Set<String> = []) -> String {
        let table = fixedTable()
        if table.isEmpty { return text }
        return Self.wordRx.sub(text) { m in
            let tok = m.value
            let t = tok.scalars
            let bareScalars = Self.fixedBare(t)
            if !authored.isEmpty && authored.contains(String(bareScalars)) {
                return tok
            }
            let bare = Array(bareScalars)
            for cut in 0...2 {
                let pre = bare[..<min(cut, bare.count)]
                let core = String(scalars: bare[min(cut, bare.count)...])
                if cut > 0 && (pre.contains(where: { !Self.fixedPrefixLetters.contains($0) }) || core.pyLen < 3) {
                    break
                }
                guard let hit = table[core] else { continue }
                if cut > 0 && hit.exact && String(scalars: pre) != "\u{0648}" {
                    continue         // an exact entry (= in ar_fixed.tsv) never stands for part of a longer word
                }
                // the prefix letters with the diacritizer's own marks
                var i = 0, seen = 0
                while seen < cut && i < t.count {
                    if !Self.isMark(t[i]) { seen += 1 }
                    i += 1
                }
                while i < t.count && Self.isMark(t[i]) { i += 1 }
                let head = String(scalars: t[..<i])
                if hit.exact { return head + hit.vowelled }
                var e = t.count
                while e > 0 && Self.isMark(t[e - 1]) { e -= 1 }
                let ending = String(scalars: t[e...])
                return head + Self.trailingMarksRx.sub("", hit.vowelled) + ending
            }
            return tok
        }
    }

    // MARK: - pauses in long sentences (2.1)

    /// `_pause_model`: a small learned model of where a writer puts a comma or a full stop
    /// (logistic regression on the words around each gap, trained with tools/train_pauses.py on
    /// asas-ai/arabic_punctuation, CC BY 4.0, and the punctuated Arabic MSA 25K transcripts).
    /// Loaded once from ar_pauses.json; nil when it cannot be (then the hand rules are used).
    final class PauseModel: Sendable {
        let bias: Double
        let w: [String: Double]
        init(bias: Double, w: [String: Double]) { self.bias = bias; self.w = w }
    }

    func pauseModel() -> PauseModel? {
        dataLock.lock()
        defer { dataLock.unlock() }
        if let m = pausesStorage { return m }
        let m = (try? Data(contentsOf: textResources.appendingPathComponent("ar_pauses.json"))).flatMap(Self.parsePauseModel)
        pausesStorage = .some(m)
        return m
    }

    /// Reads ar_pauses.json, `{"bias": number, "w": {"feature": number, ...}}`, with numbers
    /// read as Python's `float()` reads them (correctly rounded). A small reader of its own: the
    /// file has 64,000 weights and this runs between a key press and the first sound.
    static func parsePauseModel(_ data: Data) -> PauseModel? {
        let b = [UInt8](data)
        var i = 0
        func ws() { while i < b.count, b[i] == 0x20 || b[i] == 0x0A || b[i] == 0x0D || b[i] == 0x09 { i += 1 } }
        func expect(_ c: UInt8) -> Bool { ws(); guard i < b.count, b[i] == c else { return false }; i += 1; return true }
        func string() -> String? {
            guard expect(0x22) else { return nil }
            // no escape (every key of the file): the bytes as they are
            let start = i
            while i < b.count, b[i] != 0x22, b[i] != 0x5C { i += 1 }
            if i < b.count, b[i] == 0x22 {
                i += 1
                return String(decoding: b[start..<(i - 1)], as: UTF8.self)
            }
            var bytes = Array(b[start..<i])
            while i < b.count, b[i] != 0x22 {
                if b[i] == 0x5C {   // an escape: the few JSON has
                    i += 1
                    guard i < b.count else { return nil }
                    switch b[i] {
                    case 0x6E: bytes.append(0x0A)
                    case 0x74: bytes.append(0x09)
                    case 0x72: bytes.append(0x0D)
                    case 0x62: bytes.append(0x08)
                    case 0x66: bytes.append(0x0C)
                    case 0x75:
                        guard i + 4 < b.count, let v = UInt32(String(decoding: b[(i + 1)...(i + 4)], as: UTF8.self), radix: 16)
                        else { return nil }
                        i += 4
                        var scalar = Unicode.Scalar(v)
                        if (0xD800...0xDBFF).contains(v), i + 6 < b.count, b[i + 1] == 0x5C, b[i + 2] == 0x75,
                           let lo = UInt32(String(decoding: b[(i + 3)...(i + 6)], as: UTF8.self), radix: 16) {
                            scalar = Unicode.Scalar(0x10000 + ((v - 0xD800) << 10) + (lo - 0xDC00))
                            i += 6
                        }
                        bytes += Array(String(scalar ?? "\u{FFFD}").utf8)
                    default: bytes.append(b[i])
                    }
                    i += 1
                } else {
                    bytes.append(b[i])
                    i += 1
                }
            }
            guard i < b.count else { return nil }
            i += 1
            return String(decoding: bytes, as: UTF8.self)
        }
        func number() -> Double? {
            ws()
            let start = i
            while i < b.count, (0x30...0x39).contains(b[i]) || b[i] == 0x2D || b[i] == 0x2B || b[i] == 0x2E || b[i] == 0x65 || b[i] == 0x45 {
                i += 1
            }
            return Double(String(decoding: b[start..<i], as: UTF8.self))
        }
        guard expect(0x7B) else { return nil }
        var bias: Double?
        var w: [String: Double]?
        while true {
            guard let key = string(), expect(0x3A) else { return nil }
            if key == "w" {
                guard expect(0x7B) else { return nil }
                var table: [String: Double] = [:]
                table.reserveCapacity(70_000)
                ws()
                if i < b.count, b[i] == 0x7D { i += 1 } else {
                    while true {
                        guard let k = string(), expect(0x3A), let v = number() else { return nil }
                        table[k] = v
                        if expect(0x2C) { continue }
                        guard expect(0x7D) else { return nil }
                        break
                    }
                }
                w = table
            } else {
                guard let v = number() else { return nil }
                if key == "bias" { bias = v }
            }
            if expect(0x2C) { continue }
            guard expect(0x7D) else { return nil }
            break
        }
        guard let bias, let w else { return nil }
        return PauseModel(bias: bias, w: w)
    }

    /// `_pause_norm`.
    static func pauseNorm(_ w: String) -> String {
        var out = String.UnicodeScalarView()
        for c in w.unicodeScalars {
            switch c.value {
            case 0x064B...0x0652, 0x0670, 0x0640: continue
            case 0x0625, 0x0623, 0x0622, 0x0671: out.append("\u{0627}")
            case 0x0621...0x064A, 0x30...0x39: out.append(c)
            default: continue
            }
        }
        return String(out)
    }

    /// Python's `sum()` of floats (3.12 and later): Neumaier's compensated summation, the
    /// first term added to the int 0.
    static func pySum(_ xs: [Double]) -> Double {
        guard let first = xs.first else { return 0 }
        var f = 0 + first, c = 0.0
        for x in xs.dropFirst() {
            let t = f + x
            if abs(f) >= abs(x) { c += (f - t) + x } else { c += (x - t) + f }
            f = t
        }
        if c != 0 && c.isFinite { f += c }
        return f
    }

    static let pauseThreshold = 0.7, pauseMinWords = 3, maxRun = 14
    static let pauseLogit = log(pauseThreshold / (1 - pauseThreshold))
    static let spaceSplitRx = re(#"(\s+)"#)
    static let endsWithStopRx = re("[\u{060C},.;:!?\u{061F}\u{061B}]$")
    static let endsWithStopOrDashRx = re("[\u{060C},.;:!?\u{061F}\u{061B}\\-]$")

    /// `_phrase_breaks`: a long stretch without punctuation was read in one breath. A short pause
    /// (،) is put where the pause model expects a writer's comma or full stop, after at least
    /// three words since the last pause and never in the last two words. With `longRunBreaks`
    /// (`options["long_run_breaks"]`), a stretch still longer than 14 words also gets one.
    func phraseBreaks(_ text: String, longRunBreaks: Bool = false) -> String {
        var tokens = Self.spaceSplitRx.split(text)
        let idx = tokens.indices.filter { !tokens[$0].pyStrip.isEmpty }
        guard let model = pauseModel() else { return Self.phraseBreaksRules(text) }
        let words = idx.map { k -> String in
            let w = Self.pauseNorm(tokens[k])
            return w.isEmpty ? "_" : w
        }
        var since = 0
        var zs: [Int: Double] = [:]
        for i in 0..<max(0, idx.count - 1) {
            let tok = tokens[idx[i]]
            if Self.endsWithStopRx.search(tok) != nil {
                since = 0
                continue
            }
            let w = words[i], n = words[i + 1]
            let p = i > 0 ? words[i - 1] : "<s>"
            let n2 = i + 2 < words.count ? words[i + 2] : "</s>"
            let feats = ["w=" + w, "n=" + n, "p=" + p, "wn=" + w + "|" + n, "ws=" + w.py(-2), "np=" + n.py(nil, 2),
                         "np1=" + n.py(nil, 1), "n2p=" + n2.py(nil, 2), "s=\(min(since, 15))",
                         "r=\(min(words.count - 1 - i, 6))", "nlen=\(min(n.pyLen, 8))"]
            let z = model.bias + Self.pySum(feats.map { model.w[$0] ?? 0.0 })
            zs[i] = z
            if z > Self.pauseLogit && since >= Self.pauseMinWords && words.count - 1 - i >= 2 {
                tokens[idx[i]] = tok + "\u{060C}"
                since = 0
            } else {
                since += 1
            }
        }
        // 2.1: a stretch still longer than _MAX_RUN words (a list of nouns joined by و, where a writer puts no comma) got
        // no breath at all and its end was rushed: a pause goes at the gap the model finds likeliest, not in its first or
        // last three words, until no stretch is that long (only for the bilingual voices)
        func runEnds(_ i: Int) -> Bool { Self.endsWithStopRx.search(tokens[idx[i]]) != nil }
        var changed = longRunBreaks
        while changed {
            changed = false
            var start = 0
            for end in 0..<idx.count where end == idx.count - 1 || runEnds(end) {
                if end - start + 1 > Self.maxRun {
                    // max(cands, key=zs): the first of the likeliest
                    var best: Int?
                    for i in stride(from: start + 3, to: end - 2, by: 1) {
                        guard let z = zs[i] else { continue }
                        if best == nil || z > zs[best!]! { best = i }
                    }
                    if let best {
                        tokens[idx[best]] += "\u{060C}"
                        changed = true
                        break
                    }
                }
                start = end + 1
            }
        }
        return tokens.joined()
    }

    /// `_BREAK_WORDS`, `_WAW_CLAUSE`, `_BREAK_EVERY`: the hand rules the model replaced (used only
    /// when ar_pauses.json cannot be read): before a word that opens a clause (لكن، حيث، لأن،
    /// عندما، ثم...; not before الذي, which binds to its noun), or a clause opened by و (وقال،
    /// وفي، وكان...), once the stretch is long, and never in the last two words.
    static let breakWords = Set(("لكن لكنّ ولكن ولكنّ لكنه لكنها لكنهم ولكنه ولكنها بل ثم حيث لأن لان لأنه لأنها كما حتى إذ إذا "
        + "عندما بينما حينما أما إلا كي لكي مما بعدما كلما وذلك فإن وإن وإذا ولكن وبينما وحيث وعندما إنما وهو وهي وهم "
        + "فهو فهي فهم وقد فقد ولذلك لذلك لذا ولذا وأما").pySplit)
    static let wawClause = Set(("قال كان كانت أكد أضاف أشار أوضح يقول تقول يعتبر تعتبر في من على إن أن قد لم لا ما يمكن تم سيتم بعد قبل خلال "
        + "منذ هذا هذه ذلك تلك يجب").pySplit)
    static let breakEvery = 8

    /// `_phrase_breaks_rules`.
    static func phraseBreaksRules(_ text: String) -> String {
        let tokens = spaceSplitRx.split(text)
        var since = 0
        var wordsLeft = tokens.filter { !$0.pyStrip.isEmpty }.count
        var out: [String] = []
        for t in tokens {
            if t.pyStrip.isEmpty {
                out.append(t)
                continue
            }
            let bare = marksRx.sub("", t).pyReplace("\u{0671}", "\u{0627}")
            wordsLeft -= 1
            let opens = breakWords.contains(bare) || (bare.py(nil, 1) == "\u{0648}" && wawClause.contains(bare.py(1)))
            if opens && since >= breakEvery && wordsLeft >= 2 && !out.isEmpty {
                var k = out.count - 1
                while k >= 0 && out[k].pyStrip.isEmpty { k -= 1 }
                if k >= 0 && endsWithStopOrDashRx.search(out[k]) == nil {
                    out[k] += "\u{060C}"
                    since = 0
                }
            }
            since = endsWithStopRx.search(t) != nil ? 0 : since + 1
            out.append(t)
        }
        return out.joined()
    }

    // MARK: - Qur'an (Uthmani script, 2.1)

    static let uthVerseNumber = re("\u{06DD}\\s*([0-9\u{0660}-\u{0669}\u{06F0}-\u{06F9}]+)")
    static let uthOtherPauses = re("[\u{06D6}\u{06D9}\u{06DB}\u{06DC}]")

    static func uthmani(_ text: String) -> String { uthmani(text, options: Options()) }

    static func uthmani(_ text: String, proofing: Bool) -> String {
        var options = Options()
        options.proofreading = proofing
        return uthmani(text, options: options)
    }

    /// _uthmani: all pause signs are pauses in proofreading, with verse numbers spoken apart.
    static func uthmani(_ input: String, options: Options) -> String {
        var text = input
        if options.proofreading && QuranPrep.signs.search(text) != nil {
            text = uthVerseNumber.sub(text) { "، " + $0.group(1)! + "،" }
            text = uthOtherPauses.sub("،", text)
        }
        return QuranPrep.toPlain(text, waqf: options.pausalEnding && !options.fullCase && !options.proofreading,
                                 assimilate: !options.proofreading && !options.standardSpelling)
    }

    private static let question = "((?<![ء-ْٰٱ])[وف]?َ?أَ(?:[وفك]َ|[بل]ِ)*)"
    private static let hiddenARules: [(PyRegex, String)] = [
        (re(question + "هَ(?=ذ|ؤُلَ|كَذَ)"), "\\1هَا"), (re(question + "ذَ(?=لِك)"), "\\1ذَا"),
        (re("(?<![ء-يٱ])((?:[وفك]َ|[بل]ِ)*)هَ(?=هُنَا)"), "\\1هَا"),
        (re("(?<![ء-يٱ])((?:[وفك]َ|[بل]ِ|أَ)*)هَ(?=أَنَ?ذَا)"), "\\1هَا"),
        (re("(?<![ء-يٱ])((?:[وفك]َ|[بل]ِ)*رَحْمَ)(?=ن[ً-ِْ]*(?![ء-ْ]))"), "\\1ا"),
    ]

    /// _hidden_a: supply the long vowel when the language's per-word rules do not see it.
    static func hiddenA(_ text: String) -> String {
        hiddenARules.reduce(text) { $1.0.sub($1.1, $0) }
    }

    static let arabicLetterRx = re("[\u{0621}-\u{064A}]")

    /// `_arabic_core`.
    func arabicCore(_ input: String, typed: String? = nil, diacritize: Bool, options: Options, isCancelled: (() -> Bool)?) -> String {
        var out = Self.step({ Self.uthmani($0, options: options) }, input)
        out = Self.step(pbt.normalizePresentationForms, out)
        out = Self.abd.sub("\\1 ", out)        // names written joined: عبدالله -> عبد الله
        out = Self.step({ ArabicTextNormalizer.normalize($0, options: options.textnorm) }, out)
        // (a grapheme being inspected, بَّ, is not named: it is kept as written below)
        if Self.loneLetter.fullmatch(out) == nil {
            out = Self.step({ Self.nameLoneLetters($0, nameOf: pbt.getSingleCharName) }, out)
        }
        if pbt.isPreDiacritizedSpelling(out) {
            return Self.step(Self.markWasl(options), Self.step(Self.hiddenA, Self.alifMarks(Self.alifFatha(out))))
        }
        out = Self.step(Self.tanweenPre, out)
        let authored = Self.authored(out)
        // 2.1: a fully vowelled text (the Qur'an, poetry, hadith, school books) keeps the case endings its author wrote.
        // 7255e18: judged on the text as the writer sent it. A dictionary phrase is fully vowelled (السلام عليكم ورحمة الله
        // وبركاته, بسم الله الرحمن الرحيم): judged after it, a sentence holding a greeting counted as vowelled, and lost the
        // fixed words, the phrase breaks and the light case endings (يا خالد left unfixed, السلامُ kept its -u)
        var letters = 0, marks = 0
        for c in (typed.map { Self.uthmani($0, options: options) } ?? out).unicodeScalars {
            if (0x0621...0x064A).contains(c.value) { letters += 1 } else if Self.isMark(c) { marks += 1 }
        }
        let vowelled = letters > 3 && Double(marks) >= 0.6 * Double(letters)
        // 2.23: a Phonon voice that reads with its own diacritics: no diacritizer, and none of the words it would vowel
        let own = options.skipDiacritizer
        if diacritize, !own, let backend = backend(options.diacritizer) {
            let (bare, had) = Self.stripLoneTanween(out)
            // 2.2 (O-09): fewer than 8 Arabic words go to Barq when Rawi or Rawi + Barq is chosen
            let short: (() -> DiacritizerBackend?)? = options.shortTextBarq && options.diacritizer != .barq
                ? { self.backend(.barq) } : nil
            let d = Tashkeel.diacritizeStrict(bare, backend: backend, shortTextBackend: short, isCancelled: isCancelled)
            if !d.pyStrip.isEmpty { out = QuranPrep.keepWritten(out, Self.restoreTanween(d, had)) }
            out = Self.step(pbt.dedupeTanween, out)
            out = Self.step(pbt.fixBareHamzaVowel, out)
            out = Self.step(pbt.swapTanweenFathaAlif, out)
        }
        out = Self.step(Self.tanweenPost, out)
        let proofing = options.proofreading     // 2.2: the writer's harakat exactly as written
        if diacritize && !vowelled && !proofing {
            if !own {
                out = Self.step({ self.fixedWords($0, authored: authored) }, out)
            }
            out = Self.step({ self.phraseBreaks($0, longRunBreaks: options.longRunBreaks) }, out)
        }
        if !options.fullCase && !vowelled && !proofing {
            out = Self.step(ArPrep.lightCase, out)      // everyday reading: no case endings mid-phrase
        }
        // 2.2 (L-23): one letter with its marks, said on its own (a grapheme the user is inspecting, بَّ), keeps the
        // marks the writer gave it; the pause would take its vowel away
        let lone = Self.loneLetter.fullmatch(out) != nil
        if options.pausalEnding && !options.fullCase && !proofing && !lone {
            // our own waqf. 2.2: not with Full case endings, which is chosen to hear every final vowel, the last
            // word's included
            out = Self.step(ArPrep.pausalEnding, out)
            out = Self.step(Self.tanweenPost, out)
        }
        return Self.step(Self.markWasl(options), Self.step(Self.hiddenA, out))
    }

    static let loneLetter = re("\\s*[\u{0621}-\u{064A}][\u{064B}-\u{0652}\u{0670}]+\\s*")
}
