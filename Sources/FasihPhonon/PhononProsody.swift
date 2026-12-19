import Foundation

/// What one piece is spoken with: upstream's 'S' request to phonon_host (`fp_params`).
public struct PhononRequest: Hashable, Sendable {
    /// The speed (Sonic after the pitch's resampling), 0.4...7.5 from `PhononProsody`.
    public var tempo: Float = 1
    /// The pitch factor, 0.6...1.6.
    public var pitch: Float = 1
    /// Linear gain (the volume and the voice's measured level), at most 15.
    public var gain: Float = 1
    /// Tone corrections in dB: below 250 Hz, around 2.5 kHz, above 6 kHz.
    public var eq: [Float] = [0, 0, 0]
    /// The longest pause inside a sentence, in seconds.
    public var maxPause: Float = 0.3

    public init(tempo: Float = 1, pitch: Float = 1, gain: Float = 1, eq: [Float] = [0, 0, 0], maxPause: Float = 0.3) {
        self.tempo = tempo
        self.pitch = pitch
        self.gain = gain
        self.eq = eq
        self.maxPause = maxPause
    }
}

/// Upstream's `Engine.params` and the driver's pause between pieces (phonon.py, Fasih 2.23): Fasih's 0...100 rate,
/// pitch and volume (50: the voice's own) and rate boost, mapped as Fasih's other voices follow them, with the voice's
/// calibration (`PhononCalibration`).
public enum PhononProsody {
    /// Rate boost, as for Fasih's other voices (`Engine.BOOST`).
    public static let boost = 2.3
    /// The longest pause inside a sentence at rate 50, as Fasih's voices make it (`Engine.PAUSE`, seconds).
    public static let pause = 0.30

    /// `volume_gain`: the volume on the curve Fasih's voices follow (`neural.volume_gain`).
    public static func volumeGain(_ volume: Double) -> Double {
        let v = max(0, min(100, volume))
        return v < 50 ? 0.25 + 0.015 * v : v / 50
    }

    /// The speed of Fasih's other voices at this rate: 2^((rate − 50) / 50), times 2.3 with rate boost.
    public static func speed(rate: Int, rateBoost: Bool) -> Double {
        pow(2.0, Double(rate - 50) / 50.0) * (rateBoost ? boost : 1.0)
    }

    /// `Engine.params`: (tempo, pitch factor, gain, longest pause) for a piece.
    public static func request(rate: Int, pitch: Int, volume: Int, rateBoost: Bool,
                               calibration: PhononCalibration = .neutral) -> PhononRequest {
        let speed = Self.speed(rate: rate, rateBoost: rateBoost)
        let tempo = max(0.4, min(7.5, speed * calibration.pace))
        let pm = max(0.6, min(1.6, pow(2.0, Double(pitch - 50) / 120.0)))
        let gain = volumeGain(Double(volume)) * pow(10.0, calibration.gainDB / 20.0)
        return PhononRequest(tempo: Float(tempo), pitch: Float(pm), gain: Float(min(gain, 15.0)),
                             eq: calibration.eq.map(Float.init), maxPause: Float(max(0.06, pause / speed)))
    }

    /// The driver's pause between two pieces (`_neural_pieces`): 380 ms after a sentence, 160 ms after a piece cut at a
    /// comma, none after one cut between two words; for a Phonon voice it shortens with the rate, as Fasih's own voices' does
    /// (`PAUSE_FOLLOWS_RATE`): `int(ms / speed)`.
    public static func pauseMilliseconds(afterPieceMilliseconds ms: Int, rate: Int, rateBoost: Bool) -> Int {
        Int(Double(ms) / speed(rate: rate, rateBoost: rateBoost))
    }

    /// The pause as samples at `sampleRate`: `player_rate * ms // 1000`.
    public static func pauseSamples(milliseconds ms: Int, sampleRate: Int = PhononModel.sampleRate) -> Int {
        sampleRate * ms / 1000
    }

    /// `variation` (the setting, -1 or 0...100) as the model's temperature: nil leaves the model's own.
    public static func temperature(variation: Int) -> Float? {
        variation < 0 ? nil : Float(min(variation, 200)) / 100
    }

    /// `SHORT_LETTERS` (2.23): a text this short (letters, not marks or spaces) is a letter, a word or two.
    public static let shortLetters = 12
    /// `SHORT_VARIATION` (2.23): the temperature such a text is read with when the variation is left to the model.
    public static let shortVariation: Float = 0.3

    /// `_letters`: the letters and digits of a text, its marks (harakat, the dagger alif), spaces and punctuation not
    /// counted (Python's `str.isalnum`, character by character).
    public static func letters(_ text: String) -> Int {
        var n = 0
        for c in text.unicodeScalars {
            if (0x064B...0x065F).contains(c.value) || c.value == 0x0670 { continue }
            switch c.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: n += 1
            default: if c.properties.numericType != nil { n += 1 }
            }
        }
        return n
    }

    /// The temperature a piece is read with (upstream's `Engine.speak`, 2.23): the variation's; when the variation is
    /// left to the model (-1), a letter or a short word (`shortLetters` at most) is read with `shortVariation`, so it
    /// nearly always starts on the model's first frame instead of after a silence of chance, and a longer text with
    /// the model's own (nil). `ownTemperature`: the model's own, which is set back after a short text (upstream reads it
    /// from the model's config, 0.8 when it says none); when it is not known, the model's own is left throughout.
    public static func temperature(variation: Int, text: String, ownTemperature: Float?) -> Float? {
        if let t = temperature(variation: variation) { return t }
        guard ownTemperature != nil, letters(text) <= shortLetters else { return nil }
        return shortVariation
    }
}
