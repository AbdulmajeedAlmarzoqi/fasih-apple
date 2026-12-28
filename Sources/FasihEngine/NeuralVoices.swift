import Foundation

/// Voices the engine does not speak with RHVoice: Fasih 2.2's optional neural voices, whose ids are upstream's
/// ("neural:<model>:<speaker>"), and Fasih 2.23's Phonon voices ("phonon:<model>:<voice>"). FasihKit gives the engine
/// their providers (`NeuralHost`, built on FasihNeural; `PhononHost`, built on FasihPhonon); the engine routes text to
/// them as upstream's driver does (`_neural_say`): the Arabic runs of the pipeline's text to an Arabic voice, the Latin
/// runs to one of another language when it is the secondary voice.
public protocol NeuralVoiceProvider: AnyObject {
    /// The language of one of its voices as RHVoice names languages ("ar"; "en_US" for the English models, trained on
    /// American speech), or nil when `voice` is not one of its voices (another voice, or one not installed).
    func language(of voice: String) -> String?

    /// Loads a voice before its first words (its model and vocoder read from storage).
    func warm(_ voice: String)

    /// Opens a voice before a word is given to it (2.21): throws when it cannot start (its model, vocoder or text
    /// reader missing or damaged), so another voice reads the text instead of it being left out.
    func start(_ voice: String) throws

    /// Speaks `text` (Fasih's diacritized Arabic for an Arabic voice; text as written for an English one) at
    /// `sampleRate`, with Fasih's 0...100 rate, pitch and volume (50: the voice's own) and rate boost, giving the sound
    /// to `audio` as it is made. Returns when it is done, or soon after `shouldStop` returns true. `pieceLimit` (2.23):
    /// the longest piece of a sentence the voice reads at once (`_neural_pieces`); 0: every sentence whole. `ends` (3.0):
    /// the text ends what is said or a sentence of it; otherwise more follows (another voice's text, a bookmark, the rest
    /// of a long sentence), and its last word is not a sentence's last unless a mark ends it.
    func speak(_ text: String, voice: String, rate: Int, pitch: Int, volume: Int, rateBoost: Bool, sampleRate: Int,
               pieceLimit: Int, ends: Bool, shouldStop: () -> Bool, audio: (UnsafeBufferPointer<Int16>) -> Void) throws

    /// Its installed voices of languages other than Arabic, the secondary voices (2.23: one reads a passage marked as a
    /// language no voice of Fasih's reads, upstream's `_voice_for_language`).
    func secondaryVoices() -> [(voice: String, language: String)]
}

/// How a Tiny-voca voice handles a prepared Arabic sentence and code switching.
public protocol TinyVoiceProvider: NeuralVoiceProvider {
    func ownDiacritics(_ voice: String) -> Bool
    func bilingual(_ voice: String) -> Bool
    func readsFrench(_ voice: String) -> Bool
    func fit(_ input: String, given: String, voice: String, pausal: Bool) -> String
}

public extension NeuralVoiceProvider {
    func start(_ voice: String) throws {}
    func secondaryVoices() -> [(voice: String, language: String)] { [] }
}

/// The prosody a neural voice is given for an utterance: the engine's (RHVoice's) values mapped to Fasih's 0...100
/// scale, which the neural voices take (upstream's `Engine.params`).
public struct NeuralProsodyRequest: Equatable, Sendable {
    public var rate = 50
    public var pitch = 50
    public var volume = 50
    public var rateBoost = false

    public init(rate: Int = 50, pitch: Int = 50, volume: Int = 50, rateBoost: Bool = false) {
        self.rate = rate
        self.pitch = pitch
        self.volume = volume
        self.rateBoost = rateBoost
    }

    /// The upper limit for the main voice, including Rate Boost. A secondary voice's
    /// offset is applied separately (up to twice as fast, subject to the engine's limit).
    static let maximumSpeed = 5.0
    static let minimumSpeed = 0.25
    /// The neural voices' own rate boost (upstream's `Engine.BOOST`): RHVoice's 2.5 is heard as 2.3x.
    static let neuralRateBoost = 2.3

    /// From the engine's prosody for an utterance (`SynthParams`, with the utterance's own rate and pitch already in the
    /// relative values). The speed is that of Fasih's other voices: 2^absolute × relative (RHVoice's), the app's
    /// sliders (0...100) as they are, the system's rate as its factor (190% is rate 96). Pitch: the app's slider, and
    /// the system's factor on upstream's scale (2^((pitch − 50) / 120)), within 0...100. Volume: only louder than the
    /// voice's own (the app's Volume above its middle); softer is applied to the finished sound on Apple's scale
    /// (`OutputVolume`), as for every voice.
    public init(_ p: SynthParams) {
        let boost = p.rateBoost
        var speed = pow(2, p.absoluteRate) * p.relativeRate / (boost ? SynthParams.rateBoostFactor : 1)
        speed = min(max(speed, Self.minimumSpeed), Self.maximumSpeed / (boost ? Self.neuralRateBoost : 1))
        rate = Int((50 + 50 * log2(speed)).rounded())
        let pitch = 50 * (1 + p.absolutePitch) + 120 * log2(max(p.relativePitch, 0.01))
        self.pitch = min(100, max(0, Int(pitch.rounded())))
        let volume = 50 * (1 + p.absoluteVolume) * p.relativeVolume
        self.volume = min(100, max(50, Int(volume.rounded())))
        rateBoost = boost
    }
}
