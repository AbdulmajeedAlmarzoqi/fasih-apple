import FasihNeuralText
import FasihTextSupport
import Foundation

/// What one text took.
public struct PhononSpeechResult: Equatable, Sendable {
    /// Samples given, pauses between pieces included.
    public var samples = 0
    public var pieces = 0
    /// The kind of each piece that failed (never its text); the other pieces are still spoken, as upstream.
    public var failures: [String] = []
    public var stopped = false
    /// From the call to the first sound.
    public var firstAudioSeconds: Double?
}

/// How a Phonon voice reads (upstream's Phonon settings, FasihSettings): with Fasih's own harakat or the writer's alone
/// (`ownDiacritics`, which the text pipeline applies), the final haraka of a sentence written out when Fasih keeps it
/// (`finalVowels`, on by default), the variation (-1: the model's own temperature; 0...100: temperature / 100; 30 by
/// default, as upstream 2.23), and whether a piece waits before speaking until this device can keep up with all of it,
/// so its speech never breaks (`waitBeforeSpeaking`, upstream's `smooth_start`; off by default: it starts at once).
/// `firstClauseApart` (3.0, upstream's `SHORT_FIRST`): the first clause of a long text is read on its own, so it starts as
/// soon as a short text would; a conversion to a file, which no one waits for, reads it with the rest.
public struct PhononReading: Equatable, Sendable {
    public var finalVowels = true
    public var variation = 30
    public var waitBeforeSpeaking = false
    public var firstClauseApart = true
    public init(finalVowels: Bool = true, variation: Int = 30, waitBeforeSpeaking: Bool = false, firstClauseApart: Bool = true) {
        self.finalVowels = finalVowels
        self.variation = variation
        self.waitBeforeSpeaking = waitBeforeSpeaking
        self.firstClauseApart = firstClauseApart
    }
}

/// One Phonon model and its sound chain, speaking: upstream's `Host` (one phonon_host process for a model: the voice,
/// the language, the variation and the hold sent only when they change, a word said unheard after a voice change) and
/// `Engine.speak` with the driver's `_neural_say` (the text in pieces of at most the user's limit, each given the text a
/// Phonon voice reads, with the pauses between them).
///
/// Calls are serialized; each runs on the caller's thread and returns when done or soon after `shouldStop` is true.
public final class PhononSpeaker: @unchecked Sendable {
    public let model: PhononModel
    public let chain = PhononChain()
    private let lock = NSLock()
    private(set) public var voice: String?
    private(set) public var language: String?
    /// The temperature set (nil: the model's own).
    private(set) public var temperature: Float?
    /// The model's own temperature (the bundle's `temperature`), set again when the variation goes back to -1.
    public let ownTemperature: Float?
    private let shortTexts = PhononShortTexts()
    /// The sound of short texts kept to be said again at once (3.0, `PhononShortTexts`), in bytes; 0 (the default) keeps none.
    public var shortTextBytes: Int {
        get { shortTexts.bytes }
        set { shortTexts.bytes = newValue }
    }
    /// How many short texts are kept (tests).
    var shortTextCount: Int { shortTexts.count }

    /// `WARM`: a word said unheard after a voice change, so the first sentence of a voice starts as fast as the rest.
    public static let warmText: [String: String] = [
        "ar": "نَعَمْ", "en": "Yes", "fr": "Oui", "de": "Ja", "es": "Sí", "pt": "Sim", "it": "Sì", "nl": "Ja", "pl": "Tak",
        "sv": "Ja", "no": "Ja", "fi": "Kyllä", "hi": "हाँ", "ja": "はい", "ko": "네",
    ]

    public init(model: PhononModel) {
        self.model = model
        ownTemperature = PhononBundle.manifest(at: model.folder)?.temperature
    }

    /// Opens the bundle in `folder` for a voice of `language` (see `PhononModel.init`).
    public convenience init(folder: URL, language: String, computeUnit: PhononComputeUnit, compile: Bool = false) throws {
        try self.init(model: PhononModel(folder: folder, language: language, computeUnit: computeUnit, compile: compile))
    }

    /// `Host.prepare`: the voice, the language and the temperature, each set only when it changes; a new voice says a
    /// word first, unheard (`warm`, by default the language's `warmText`; "" for none). `hold` (2.23, upstream's 'H';
    /// nil leaves it): whether the sound waits until this device can keep up with the rest of a piece
    /// (`PhononChain.hold`).
    public func prepare(voice: String, language: String, temperature: Float?, warm: String? = nil, hold: Bool? = nil) throws {
        lock.lock()
        defer { lock.unlock() }
        try prepareLocked(voice: voice, language: language, temperature: temperature, warm: warm)
        if let hold { chain.hold = hold }
    }

    private func prepareLocked(voice: String, language: String, temperature: Float?, warm: String?) throws {
        if language != self.language {
            try model.setLanguage(language)
            self.language = language
        }
        if voice != self.voice {
            guard model.voices.contains(voice) else { throw PhononError.notInstalled(voice) }
            try model.setVoice(voice)
            self.voice = voice
            let w = warm ?? Self.warmText[String(language.prefix(2))] ?? ""
            if !w.isEmpty && !Self.speaksAtAll(model, w) {
                // a model that makes only silence on this compute unit: said now, before a word of the text is given
                self.voice = nil
                throw PhononError.silent
            }
        }
        if let temperature {
            if temperature != self.temperature {
                try model.setTemperature(temperature)
                self.temperature = temperature
            }
        } else if self.temperature != nil {
            // upstream sends a temperature only when one is set, so going back to the model's own (-1) kept the last
            // one until its host restarted: here the model's own is set again
            if let own = ownTemperature { try model.setTemperature(own) }
            self.temperature = nil
        }
    }

    /// The warm-up word, its sound thrown away (upstream's 'W'), and whether there was any: a model that gives only
    /// silence for `PhononChain.silentFrames` frames is stopped there.
    static func speaksAtAll(_ model: PhononModel, _ word: String) -> Bool {
        var frames = 0, heard = false
        do {
            _ = try model.speak(word) { f in
                frames += 1
                if !heard {
                    var e = 0.0
                    for v in f { e += Double(v) * Double(v) }
                    heard = !f.isEmpty && (e / Double(f.count)).squareRoot() > 0.006
                }
                return heard || frames < PhononChain.silentFrames
            }
        } catch {
            return true          // a failure of the word is not silence (upstream ignores the warm-up's answer)
        }
        return heard || frames < PhononChain.silentFrames
    }

    /// Seeds the model's sampling (the same seed, the same take).
    public func setSeed(_ seed: UInt64) {
        lock.lock()
        model.setSeed(seed)
        lock.unlock()
    }

    /// One request through the chain (upstream's host 'S'), the text given as it is. `log` hears the timing log's lines
    /// (`PhononChain.run`).
    public func speakPiece(_ text: String, request: PhononRequest, shouldStop: () -> Bool = { false },
                           log: ((String) -> Void)? = nil,
                           audio: (UnsafeBufferPointer<Int16>) -> Bool) throws -> PhononChain.End {
        lock.lock()
        defer { lock.unlock() }
        return try chain.run(text, request: request, shouldStop: shouldStop, log: log,
                             frames: { t, frame in try model.speak(t, frame: frame) }, audio: audio)
    }

    /// `_measure`: a whole take of `text` (16-bit samples).
    func measureTake(_ text: String, request: PhononRequest) throws -> [Int16] {
        var out: [Int16] = []
        _ = try speakPiece(text, request: request) { out.append(contentsOf: $0); return true }
        return out
    }

    /// `Engine.text_for`: Arabic as `PhononArabic.prepare` gives it (`ends`: the text ends what is said); any other
    /// language with its spaces collapsed.
    public static func text(_ text: String, language: String, finalVowels: Bool, ends: Bool = true) -> String {
        if language == "ar" { return PhononArabic.prepare(text, finalVowels: finalVowels, ends: ends) }
        return PyRegex("\\s+").sub(" ", text).pyStrip
    }

    /// Speaks a text (what the driver gathers between two index marks) with `voice` of `language`: in pieces of at most
    /// `pieceLimit` characters (`_neural_pieces`; 0: whole sentences), with the driver's pauses between them (380 ms
    /// after a sentence, 160 ms after a comma, shorter as the rate goes up), each piece given the text a Phonon voice
    /// reads, at Fasih's 0...100 `rate`, `pitch` and `volume` with `rateBoost`, matched by `calibration`. A piece the
    /// voice cannot read is skipped (its kind in `failures`); the error is thrown only when no piece could be read.
    /// `ends` (3.0): the text ends what is said or a sentence of it; the last piece only is then read as an end.
    /// `log` hears each piece's lines of the timing log (upstream's: when its sound starts and why, what it took;
    /// numbers only, never the text).
    @discardableResult
    public func speak(_ text: String, voice: String, language: String, rate: Int = 50, pitch: Int = 50, volume: Int = 50,
                      rateBoost: Bool = false, reading: PhononReading = PhononReading(),
                      calibration: PhononCalibration = .neutral, pieceLimit: Int = 400, ends: Bool = true,
                      shouldStop: () -> Bool = { false },
                      log: ((String) -> Void)? = nil,
                      audio: (UnsafeBufferPointer<Int16>) -> Void) throws -> PhononSpeechResult {
        try withoutActuallyEscaping(shouldStop) { shouldStop in try withoutActuallyEscaping(audio) { audio in
            try speakPieces(text, voice: voice, language: language, rate: rate, pitch: pitch, volume: volume,
                            rateBoost: rateBoost, reading: reading, calibration: calibration, pieceLimit: pieceLimit,
                            ends: ends, shouldStop: shouldStop, log: log, audio: audio)
        } }
    }

    private func speakPieces(_ text: String, voice: String, language: String, rate: Int, pitch: Int, volume: Int,
                             rateBoost: Bool, reading: PhononReading, calibration: PhononCalibration, pieceLimit: Int,
                             ends: Bool, shouldStop: @escaping () -> Bool, log: ((String) -> Void)?,
                             audio: @escaping (UnsafeBufferPointer<Int16>) -> Void) throws -> PhononSpeechResult {
        let start = Date()
        var result = PhononSpeechResult()
        let t = text.pyStrip
        guard !t.isEmpty else { return result }
        let request = PhononProsody.request(rate: rate, pitch: pitch, volume: volume, rateBoost: rateBoost,
                                            calibration: calibration)
        try prepare(voice: voice, language: language, temperature: PhononProsody.temperature(variation: reading.variation),
                    hold: reading.waitBeforeSpeaking)
        var pieces = Self.pieces(t, limit: max(0, pieceLimit))
        if reading.firstClauseApart { pieces = Self.firstClauseApart(pieces) }
        var lastError: Error?
        for (k, piece) in pieces.enumerated() {
            if shouldStop() {
                result.stopped = true
                return result
            }
            if k > 0 {
                // the model's own pause is trimmed with its trailing silence: between sentences, a pause as long as
                // the other voices make (shorter after a piece cut at a comma), shorter as the rate goes up
                let ms = PhononProsody.pauseMilliseconds(
                    afterPieceMilliseconds: Self.pauseMilliseconds(afterPiece: pieces[k - 1]), rate: rate,
                    rateBoost: rateBoost)
                let zeros = [Int16](repeating: 0, count: PhononProsody.pauseSamples(milliseconds: ms))
                zeros.withUnsafeBufferPointer(audio)
                result.samples += zeros.count
            }
            let said = Self.text(piece, language: language, finalVowels: reading.finalVowels, ends: ends && k == pieces.count - 1)
            if said.isEmpty { continue }
            result.pieces += 1
            do {
                // 2.23: a letter or a short word, with the variation left as the model's, less of it (each piece, as
                // upstream's Engine.speak chooses it for each)
                let temperature = PhononProsody.temperature(variation: reading.variation, text: said, ownTemperature: ownTemperature)
                // 3.0: a short text said before with the same voice and settings is given as it was
                let short = shortTextBytes > 0
                    ? PhononShortTexts.Key(voice: voice, language: language, text: said, temperature: temperature, request: request) : nil
                if let sound = short.flatMap(shortTexts.sound(for:)) {
                    if result.firstAudioSeconds == nil { result.firstAudioSeconds = Date().timeIntervalSince(start) }
                    result.samples += sound.count
                    sound.withUnsafeBufferPointer(audio)
                    continue
                }
                try prepare(voice: voice, language: language, temperature: temperature)
                var take: [Int16] = []
                let end = try speakPiece(said, request: request, shouldStop: shouldStop, log: log) { block in
                    if result.firstAudioSeconds == nil { result.firstAudioSeconds = Date().timeIntervalSince(start) }
                    result.samples += block.count
                    if short != nil { take.append(contentsOf: block) }
                    audio(block)
                    return !shouldStop()
                }
                if let short, end == .done { shortTexts.keep(take, for: short) }
                if end == .stopped {
                    result.stopped = true
                    return result
                }
                if end == .silent {
                    // the model makes no sound on this compute unit: said at once while nothing was heard (its owner may
                    // open it on another), else this piece is left out as a failed one
                    if result.samples == 0 { throw PhononError.silent }
                    lastError = PhononError.silent
                    result.failures.append("silent")
                }
            } catch {
                lastError = error
                result.failures.append(Self.kind(of: error))
            }
        }
        if let lastError, result.pieces > 0, result.failures.count == result.pieces { throw lastError }
        return result
    }

    /// Sentence ends of scripts that write no space after them (Chinese and Japanese 。！？) or other marks (the
    /// Devanagari danda । ॥).
    static let otherSentenceEnds: Set<Unicode.Scalar> = ["\u{3002}", "\u{FF01}", "\u{FF1F}", "\u{0964}", "\u{0965}"]

    /// The driver's pieces (`_neural_pieces`: whole sentences, a long one cut at a comma or a space), with the sentences
    /// of Japanese and Hindi apart too, each with the driver's pause after it. Not upstream's: its pieces end only at
    /// . ! ? ؟ ۔ before a space, so a Japanese or Hindi text of two sentences is one piece (and until upstream's
    /// 46b2691 the host's early stop, then after 0.4 s of silence once 70% of the frames it expects from the letters were
    /// made, took the pause between them for the end: the second sentence was cut). An Arabic text has none of these
    /// marks, and is cut as upstream cuts it.
    public static func pieces(_ text: String, limit: Int) -> [String] {
        var parts: [String] = []
        var cur = String.UnicodeScalarView()
        for c in text.unicodeScalars {
            cur.append(c)
            if otherSentenceEnds.contains(c) {
                parts.append(String(cur))
                cur = String.UnicodeScalarView()
            }
        }
        if !cur.isEmpty { parts.append(String(cur)) }
        if parts.count == 1 { return NeuralArabic.pieces(text, limit: limit) }
        return parts.flatMap { NeuralArabic.pieces($0, limit: limit) }
    }

    static let firstClause = PyRegex("[\u{060C},\u{061B};:]\\s")

    /// `_short_first` (3.0): the first clause of a long first piece (`least` letters or more), up to its first comma, on
    /// its own, when it has 6 letters or more and 12 or more follow it.
    static func firstClauseApart(_ pieces: [String], least: Int = 60) -> [String] {
        guard let first = pieces.first, PhononProsody.letters(first) >= least, let m = firstClause.search(first) else { return pieces }
        let scalars = Array(first.unicodeScalars)
        func text(_ part: ArraySlice<Unicode.Scalar>) -> String { String(String.UnicodeScalarView(part)) }
        let rest = text(scalars[m.end()...])
        guard PhononProsody.letters(text(scalars[..<m.start()])) >= 6, PhononProsody.letters(rest) >= 12 else { return pieces }
        return [text(scalars[..<m.end()]).pyStrip, rest.pyStrip] + pieces.dropFirst()
    }

    /// The pause after a piece (`NeuralArabic.pauseMilliseconds`): 380 ms after a sentence, the sentence ends above
    /// included; 160 ms after a piece cut at a comma or a space.
    public static func pauseMilliseconds(afterPiece piece: String) -> Int {
        if let end = piece.unicodeScalars.reversed().first(where: { !$0.properties.isWhitespace }), otherSentenceEnds.contains(end) {
            return 380
        }
        return NeuralArabic.pauseMilliseconds(afterPiece: piece)
    }

    /// What failed, without the values a case may hold (a message could quote the text).
    static func kind(of error: Error) -> String {
        switch error {
        case PhononError.speak: return "speak"
        case PhononError.parameters: return "parameters"
        case PhononError.silent: return "silent"
        case let e as PhononError: return String(describing: e).prefix { $0 != ":" }.description
        default: return String(describing: type(of: error))
        }
    }
}
