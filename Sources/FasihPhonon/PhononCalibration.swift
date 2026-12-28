import Foundation

/// What brings a Phonon voice to Fasih's own voices (upstream's `cal` entry, phonon.py): its gain, its pace (how much
/// faster or slower it speaks at rate 50) and three tone corrections (dB below 250 Hz, around 2.5 kHz, above 6 kHz).
/// Measured once per voice by the app (`PhononCalibrator`); the speech extension reads it.
public struct PhononCalibration: Codable, Equatable, Sendable {
    /// `CAL_VERSION`: a calibration of another version is measured again.
    public static let version = 1

    public var v: Int
    public var gainDB: Double
    public var pace: Double
    public var eq: [Double]

    enum CodingKeys: String, CodingKey {
        case v
        case gainDB = "gain_db"
        case pace
        case eq
    }

    public init(gainDB: Double, pace: Double, eq: [Double]) {
        v = Self.version
        self.gainDB = gainDB
        self.pace = pace
        self.eq = eq
    }

    /// Until a voice is measured: "values that are near for most voices".
    public static let neutral = PhononCalibration(gainDB: 0, pace: 1, eq: [0, 0, 0])
}

/// The calibrations of the installed voices, by voice id ("phonon:ar:Bilal"), in one JSON file of the Phonon folder,
/// written only by the app (atomically) and read by the speech extension, which looks at it again when it changes.
public final class PhononCalibrationStore: @unchecked Sendable {
    public let url: URL
    private let lock = NSLock()
    private var cached: [String: PhononCalibration] = [:]
    private var cachedStamp: Date?
    private var loaded = false

    public init(url: URL) {
        self.url = url
    }

    /// Every calibration saved (of the current version).
    public var all: [String: PhononCalibration] {
        lock.lock()
        defer { lock.unlock() }
        reloadIfChanged()
        return cached
    }

    /// A voice's calibration, or nil until it is measured.
    public func calibration(of voice: String) -> PhononCalibration? { all[voice] }

    /// Lock held.
    private func reloadIfChanged() {
        let stamp = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
        if loaded && stamp == cachedStamp { return }
        loaded = true
        cachedStamp = stamp
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: PhononCalibration].self, from: data) else {
            cached = [:]
            return
        }
        cached = decoded.filter { $0.value.v == PhononCalibration.version && $0.value.eq.count == 3 }
    }

    /// Saves a voice's calibration, or removes it (nil) (the app only). `write` puts the file in place (the App Group's
    /// unprotected write).
    public func save(_ calibration: PhononCalibration?, for voice: String,
                     write: (Data, URL) -> Void = { data, url in try? data.write(to: url, options: .atomic) }) {
        update(write: write) { $0[voice] = calibration }
    }

    /// Removes the calibrations of the voices `remove` names: every one ("Measure the voices again": each is measured
    /// again the next time it speaks in the app), or a removed model's (`PhononVoiceInfo.parse($0)?.model == key`).
    public func removeAll(where remove: (String) -> Bool = { _ in true },
                          write: (Data, URL) -> Void = { data, url in try? data.write(to: url, options: .atomic) }) {
        update(write: write) { all in all = all.filter { !remove($0.key) } }
    }

    private func update(write: (Data, URL) -> Void, _ change: (inout [String: PhononCalibration]) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        reloadIfChanged()
        var all = cached
        change(&all)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(all) else { return }
        write(data, url)
        cached = all
        cachedStamp = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
    }
}

/// Fasih's own voices, measured: what every Phonon voice is matched to (upstream's `REFERENCE`, phonon_reference.json,
/// written by tools/phonon_reference.py), per language: the voice measured, its gender, its loudness (LUFS, at volume
/// 50, as Fasih plays it), the time spent speaking the calibration text at rate 50 (pauses left out) and the share of
/// the sound in the three bands (dB).
public struct PhononReference: Equatable, Sendable {
    public var voice: String
    public var gender: String
    public var lufs: Double
    /// nil: a language Fasih has no voice of keeps its own pace.
    public var speakingSeconds: Double?
    public var bands: [Double]

    /// The calibration targets from phonon_reference.json remain unchanged through 3.2. The French duration tree
    /// affects Elise’s own sentence length, independently of the target used to calibrate downloaded voices.
    /// ReferenceTests checks the measured levels and the original French language data separately.
    public static let all: [String: PhononReference] = [
        "ar": PhononReference(voice: "Aseel+Riad", gender: "male", lufs: -19.54, speakingSeconds: 9.69, bands: [-6.02, -12.13, -24.38]),
        "en": PhononReference(voice: "Bdl", gender: "male", lufs: -23.06, speakingSeconds: 8.1, bands: [-4.51, -12.51, -19.58]),
        "fr": PhononReference(voice: "Elise", gender: "female", lufs: -19.11, speakingSeconds: 9.08, bands: [-5.13, -12.04, -13.87]),
    ]

    /// `CAL_TEXT`: the text measured, per language Fasih has a voice of.
    public static let calibrationText: [String: String] = [
        "ar": "ذَهَبَ الوَلَدُ إِلَى المَدْرَسَةِ صَبَاحًا، وَقَرَأَ كِتَابًا جَدِيدًا عَنْ تَارِيخِ المُدُنِ القَدِيمَةِ. "
            + "ثُمَّ عَادَ إِلَى البَيْتِ وَسَاعَدَ أُمَّهُ فِي تَرْتِيبِ الحَدِيقَةِ قَبْلَ غُرُوبِ الشَّمْسِ.",
        "en": "The boy walked to school this morning and read a new book about the history of old cities. "
            + "Then he came home and helped his mother tidy the garden before the sun went down.",
        "fr": "Le garçon est allé à l'école ce matin et a lu un nouveau livre sur l'histoire des villes anciennes. "
            + "Ensuite, il est rentré à la maison et a aidé sa mère à ranger le jardin avant le coucher du soleil.",
    ]

    /// The line measured for a language with no calibration text: its loudness and tone only.
    static let otherText: [String: String] = [
        "de": "Der Junge ging heute Morgen zur Schule und las ein neues Buch über die Geschichte alter Städte.",
        "es": "El niño fue a la escuela esta mañana y leyó un libro nuevo sobre la historia de las ciudades antiguas.",
        "pt": "O menino foi à escola hoje de manhã e leu um livro novo sobre a história das cidades antigas.",
        "it": "Il ragazzo è andato a scuola stamattina e ha letto un libro nuovo sulla storia delle città antiche.",
        "ja": "おはようございます。今日はとても良い天気です。",
        "ko": "안녕하세요. 오늘은 날씨가 아주 좋습니다.",
        "hi": "नमस्ते। आज मौसम बहुत अच्छा है।",
    ]

    /// The reference a voice of `language` is matched to, and the text it is measured on (`calibrate`): a language Fasih
    /// has a voice of, its own; another, the loudness and tone of Fasih's Arabic voices with its own pace, measured on a
    /// line of its own (English's text when there is none).
    public static func target(for language: String) -> (reference: PhononReference, text: String, sameText: Bool) {
        if let ref = all[language], let text = calibrationText[language] { return (ref, text, true) }
        var ref = all["ar"]!
        ref.speakingSeconds = nil
        return (ref, otherText[language] ?? calibrationText["en"]!, false)
    }
}

/// Upstream's `calibrate`: measures a voice on the calibration text of its language and works out what brings it to
/// Fasih's voices. Tone: only a voice clearly out of line with Fasih's is corrected (boomy, dull, harsh), and only by
/// what lies beyond the tolerance (3 dB for the reference's gender, 5 dB for the other), 0.8 of the excess a round, two
/// rounds, cuts of at most 4 dB and boosts of at most 2 dB (more brings out the model's hiss); gain: the reference's
/// loudness less the voice's, within ±18 dB; pace: its speaking time over the reference's, 0.7...1.45. Measured with no
/// variation (temperature 0), so it is the same take every time.
public enum PhononCalibrator {
    public static let toneTolerance = 3.0
    public static let toneToleranceOther = 5.0
    public static let toneMaxCut = 4.0
    public static let toneMaxBoost = 2.0

    /// Measures `voice` (a name of `speaker`'s model, of `language`; `gender` from Gradium's catalogue, when known) with
    /// `speaker`, which is left set to that voice with temperature 0 (upstream measures with a host of its own:
    /// give it a speaker of its own too).
    public static func calibrate(speaker: PhononSpeaker, voice: String, language: String, gender: String?) throws -> PhononCalibration {
        let (ref, baseText, sameText) = PhononReference.target(for: language)
        try speaker.prepare(voice: voice, language: language, temperature: 0)
        let text = language == "ar" ? PhononArabic.prepare(baseText, finalVowels: true) : baseText
        func measure(_ eq: [Double]) throws -> [Float] {
            let pcm = try speaker.measureTake(text, request: PhononRequest(tempo: 1, pitch: 1, gain: 1, eq: eq.map(Float.init), maxPause: 0.25))
            return PhononMeasure.floats(pcm)
        }
        var x = try measure([0, 0, 0])
        guard !x.isEmpty else { throw PhononError.speak("no sound") }
        let tol = gender == nil || gender == ref.gender ? toneTolerance : toneToleranceOther
        var eq = [0.0, 0.0, 0.0]
        for _ in 0..<2 {                                  // two rounds: a shelf moves the other bands a little
            let b = PhononMeasure.bands(x)
            var moved = false
            for i in 0..<3 {
                let d = ref.bands[i] - b[i]               // measured with the corrections so far
                let excess = d > tol ? d - tol : d < -tol ? d + tol : 0
                if excess != 0 {
                    eq[i] = max(-toneMaxCut, min(toneMaxBoost, eq[i] + 0.8 * excess))
                    moved = true
                }
            }
            if !moved { break }
            x = try measure(eq)
        }
        let loud = PhononMeasure.lufs(x)
        var pace = 1.0
        if sameText, let s = ref.speakingSeconds, s > 0 {
            pace = max(0.7, min(1.45, PhononMeasure.speakingSeconds(x) / s))
        }
        return PhononCalibration(gainDB: round2(max(-18, min(18, ref.lufs - loud))), pace: (pace * 1000).rounded() / 1000,
                                 eq: eq.map(round2))
    }

    static func round2(_ v: Double) -> Double { (v * 100).rounded() / 100 }
}
