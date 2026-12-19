import FasihESpeak
import FasihNeuralText
import FasihTextSupport
import Foundation

/// What one text took.
public struct NeuralSpeechResult: Equatable, Sendable {
    /// Samples given, pauses between pieces included.
    public var samples = 0
    public var pieces = 0
    /// Pieces the voice could not read (as upstream, the others are still spoken).
    public var failures: [String] = []
    public var stopped = false
    /// From the call to the first sound of the first piece.
    public var firstAudioSeconds: Double?
}

/// A neural voice's model and vocoder, speaking text: upstream's `Engine.speak` and the driver's `_neural_say` (the
/// text in pieces of at most the user's limit, 400 characters unless changed, 380 ms between sentences, 160 ms after a
/// piece cut at a comma).
///
/// Arabic text is Fasih's diacritized text, as the Arabic pipeline gives it (`ArabicPipeline.process`, then the
/// Arabic runs of `Segmentation.splitByScript`): upstream's driver gives the neural voice that, and its front end
/// (`NeuralArabic`) does the rest. English text goes as written: eSpeak NG reads numbers and abbreviations itself.
/// One request at a time (each worker its own speaker: they share the mapped weights).
public final class NeuralSpeaker: @unchecked Sendable {
    public let model: NeuralItem
    public let vocoder: NeuralItem
    public let voice: NeuralVoice
    /// The symbols of an English model (its config.json's phoneme_id_map) or of a model of the letters (its .json).
    private let symbolIDs: [Unicode.Scalar: Int64]
    private let lock = NSLock()

    /// The vocoder's sample rate (`outputRate` resamples).
    public var sampleRate: Int { voice.sampleRate }

    /// Opens an installed model with an installed vocoder.
    public convenience init(store: NeuralStore, model: NeuralItem, vocoder: NeuralItem) throws {
        guard model.kind == .model, store.isInstalled(model) else { throw NeuralError.notInstalled(model.id) }
        guard vocoder.kind == .vocoder, store.isInstalled(vocoder) else { throw NeuralError.notInstalled(vocoder.id) }
        let m = model.files.first { $0.isModel }!, v = vocoder.files.first { $0.isModel }!
        let config = model.files.first { $0.name.hasSuffix(".json") }.map { store.url(of: $0, in: model) }
        try self.init(model: model, modelFile: store.url(of: m, in: model), config: config, vocoder: vocoder,
                      vocoderFile: store.url(of: v, in: vocoder))
    }

    /// Opens model and vocoder files (prepared, or .onnx as downloaded) for catalogue items.
    public init(model: NeuralItem, modelFile: URL, config: URL?, vocoder: NeuralItem, vocoderFile: URL) throws {
        self.model = model
        self.vocoder = vocoder
        var ids: [Unicode.Scalar: Int64] = [:]
        if model.isEnglish || model.readsLetters {
            guard let config, let data = try? Data(contentsOf: config),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let map = model.readsLetters ? json : json["phoneme_id_map"] as? [String: Any] else {
                throw NeuralError.missingFile(model.id + ".json")
            }
            for (k, v) in map {
                let scalars = Array(k.unicodeScalars)
                // upstream looks up one character at a time; ids are numbers (or one-number lists)
                guard scalars.count == 1 else { continue }
                if let n = v as? NSNumber { ids[scalars[0]] = n.int64Value }
                else if let a = v as? [NSNumber], let n = a.first { ids[scalars[0]] = n.int64Value }
            }
        }
        symbolIDs = ids
        voice = try NeuralVoice(model: modelFile, vocoder: vocoderFile, hop: vocoder.hop ?? 256,
                                sampleRate: vocoder.sampleRate ?? 22050)
    }

    /// Throws when the voice cannot read text (2.21): an English model's text reader, eSpeak NG, does not start.
    public func checkReady() throws {
        if model.isEnglish && !ESpeak.start() { throw NeuralError.noPhonemizer }
    }

    /// The model's token ids for a piece of text (upstream's `token_ids`, `char_ids` or `ipa_ids`).
    public func tokenIDs(_ text: String) throws -> [Int64] {
        if model.readsLetters { return NeuralArabic.letterIDs(text, symbols: symbolIDs) }
        return model.isEnglish ? try englishIDs(text) : NeuralArabic.tokenIDs(text)
    }

    /// The request for a speaker at Fasih's 0...100 settings (upstream's `Engine.speak`): the model's pace scaled for its
    /// language, at most `sound`'s (Sonic does the rest), the speaker's measured gain, and the noise reduction with the
    /// gain that keeps the loudness.
    public func parameters(speaker: Int, rate: Int = 50, pitch: Int = 50, volume: Int = 50, rateBoost: Bool = false,
                           outputRate: Int? = nil, sound: NeuralSound = NeuralSound()) -> NeuralParameters {
        var (pace, tempo, pitchMul, gain) = NeuralProsody.parameters(rate: rate, pitch: pitch, volume: volume, rateBoost: rateBoost,
                                                                     paceScale: model.paceScale, maximumPace: sound.maximumPace)
        let db = speaker < model.gainDB.count ? model.gainDB[speaker] : NeuralProsody.defaultGainDB
        gain *= pow(10, db / 20) * sound.denoise.gain
        var p = NeuralParameters()
        p.pace = Float(pace)
        p.tempo = Float(tempo)
        p.speaker = Int32(speaker)
        p.pitchMultiplier = Float(pitchMul)
        p.pitchOffset = 0
        p.denoise = Float(sound.denoise.strength)
        p.gain = Float(gain)
        p.outputRate = outputRate
        p.waitsForTheWhole = sound.waitBeforeSpeaking
        return p
    }

    /// Speaks a text (what the driver gathers between two index marks): in pieces, with the pauses upstream puts
    /// between them, the sound given to `audio` as it is made, at `outputRate` or the vocoder's rate. A piece the
    /// voice cannot read is skipped, as upstream does; the error is thrown only when no piece could be read.
    /// `pieceLimit` (2.23): the longest piece of a sentence read at once, the user's (`NeuralArabic.pieces`); 0: every
    /// sentence whole. A model with a limit of its own (`NeuralItem.longestPiece`) is given no longer pieces than that.
    @discardableResult
    public func speak(_ text: String, speaker: Int, rate: Int = 50, pitch: Int = 50, volume: Int = 50,
                      rateBoost: Bool = false, outputRate: Int? = nil, sound: NeuralSound = NeuralSound(), pieceLimit: Int = 400,
                      shouldStop: () -> Bool = { false },
                      audio: (UnsafeBufferPointer<Int16>) -> Void) throws -> NeuralSpeechResult {
        guard speaker >= 0, speaker < max(1, model.speakers.count) else {
            throw NeuralError.notInstalled(NeuralVoiceInfo.id(model: model.id, speaker: speaker))
        }
        lock.lock()
        defer { lock.unlock() }
        let start = Date()
        var result = NeuralSpeechResult()
        let t = text.pyStrip
        guard !t.isEmpty else { return result }
        let params = parameters(speaker: speaker, rate: rate, pitch: pitch, volume: volume, rateBoost: rateBoost,
                                outputRate: outputRate, sound: sound)
        let rateOut = outputRate ?? voice.sampleRate
        var pieces = NeuralArabic.pieces(t, limit: model.pieceLimit(pieceLimit))
        if sound.waitBeforeSpeaking { pieces = NeuralArabic.clauses(pieces) }
        var lastError: Error?
        for (k, piece) in pieces.enumerated() {
            if shouldStop() {
                result.stopped = true
                return result
            }
            if k > 0 {
                // the model's own pause is trimmed with its trailing silence: between sentences, a pause as long as
                // the other voices make (shorter after a piece cut at a comma)
                let n = rateOut * NeuralArabic.pauseMilliseconds(afterPiece: pieces[k - 1]) / 1000
                let zeros = [Int16](repeating: 0, count: n)
                zeros.withUnsafeBufferPointer(audio)
                result.samples += n
            }
            result.pieces += 1
            do {
                let ids = try tokenIDs(piece)
                let pieceStart = Date().timeIntervalSince(start)
                let st = try voice.speak(ids: ids, parameters: params, shouldStop: shouldStop, audio: audio)
                if result.firstAudioSeconds == nil, let f = st.firstAudioSeconds { result.firstAudioSeconds = pieceStart + f }
                result.samples += st.samples
                if st.stopped {
                    result.stopped = true
                    return result
                }
            } catch NeuralError.noPhonemizer {
                throw NeuralError.noPhonemizer
            } catch {
                lastError = error
                result.failures.append("\(error)")
            }
        }
        if let lastError, result.failures.count == result.pieces { throw lastError }
        return result
    }

    // MARK: - English (upstream's ipa_ids)

    private static let punctuation: Set<Unicode.Scalar> = [".", ",", "!", "?", ";", ":"]

    /// Non-Arabic text to IPA with eSpeak NG, clause by clause so its punctuation (which eSpeak drops) is kept for
    /// the model's pauses and tunes, then to the model's ids, one IPA character at a time.
    func englishIDs(_ text: String) throws -> [Int64] {
        // re.split(r"([.,!?;:]+)", text): text and punctuation runs, in turn
        var parts: [(String, Bool)] = []
        var cur = String.UnicodeScalarView(), inPunct = false
        for c in text.unicodeScalars {
            let p = Self.punctuation.contains(c)
            if p != inPunct, !cur.isEmpty {
                parts.append((String(cur), inPunct))
                cur = String.UnicodeScalarView()
            }
            inPunct = p
            cur.append(c)
        }
        if !cur.isEmpty { parts.append((String(cur), inPunct)) }
        var out: [String] = []
        for (part, isPunct) in parts {
            if part.pyStrip.isEmpty { continue }
            if isPunct {
                if !out.isEmpty { out[out.count - 1] += String(part.unicodeScalars.first!) }
                continue
            }
            guard let ph = ESpeak.ipa(part.pyStrip, voice: "en-us") else { throw NeuralError.noPhonemizer }
            if !ph.isEmpty { out.append(ph) }
        }
        var s = out.joined(separator: " ").pyStrip
        if let last = s.unicodeScalars.last, !".!?".unicodeScalars.contains(last) { s += "." }
        return s.unicodeScalars.compactMap { symbolIDs[$0] }
    }
}
