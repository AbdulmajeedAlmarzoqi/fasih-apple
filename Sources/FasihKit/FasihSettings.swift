import FasihEngine
import FasihNeural
import FasihTinyVoca
import FasihText
import Foundation

/// Every setting of Fasih's NVDA add-on that applies on Apple platforms, in one value.
/// Stored as JSON in the App Group container, so the app writes it and the speech
/// extension (which VoiceOver loads) reads it.
public struct FasihSettings: Codable, Equatable, Sendable {
    /// The voice the app itself speaks with (VoiceOver picks its own in Settings).
    public var voice: String = "Aseel"
    /// Secondary voice for non-Arabic text; nil is "Automatic (a voice in the app's language, else English)".
    public var secondaryVoice: String?
    /// The secondary voice's speed relative to the main voice (0: half, 50: unchanged, 100: twice).
    public var secondaryRate = 50
    public var numbersVoice: ArabicPipeline.ReadingVoice = .auto
    public var symbolsVoice: ArabicPipeline.ReadingVoice = .auto
    /// The neural voices' vocoder (Fasih 2.2), when both are installed: "vocos22" or "vocos44". Nil, or one that is not
    /// installed: Vocos 22 kHz, as upstream, else the one installed (`NeuralStore.vocoder(preferring:)`).
    public var neuralVocoder: String?
    /// The neural voices' noise reduction, 0...100, and the fastest their model itself speaks, in tenths (3.0.1, upstream's
    /// "Neural voice settings"), and whether they wait before speaking (`phononWaitBeforeSpeaking`'s; off, as the sound is
    /// never late on these devices: see `NeuralSound`): `neuralSound`, as the voices take them.
    public var neuralNoiseReduction = NeuralSound.defaultNoiseReduction
    public var neuralMaximumPaceTenths = NeuralSound.defaultMaximumPaceTenths
    public var neuralWaitBeforeSpeaking = false
    /// Rate, pitch, volume (0...100, 50 = the voice's default) and rate boost, for the app's
    /// own speech; VoiceOver brings its own rate, pitch and volume.
    public var rate: Int = 50
    public var pitch: Int = 50
    public var volume: Int = 50
    public var rateBoost = false
    /// Rate boost for the system's speech (VoiceOver, Spoken Content): VoiceOver's rate,
    /// whatever it is set to, times 2.5.
    public var voiceOverRateBoost = false
    /// Clarity, Breathiness, Sharpening, Consonant repair, Modulation postfilter.
    public var quality = VoiceQuality()
    /// The quality settings the voices on disk are written for. The app writes the voices a
    /// moment after `quality` changes; until it has, the engine (VoiceOver's too) keeps
    /// speaking with the voices as they were, instead of loading half-written ones or none.
    /// Nil in settings written by older versions: `quality` is used.
    public var preparedQuality: VoiceQuality?
    /// Read emojis and symbols by name.
    public var readEmojis = true
    /// Pausal ending (waqf) at the end of sentences.
    public var pausalEnding = true
    /// Full case endings (classical reading).
    public var fullCaseEndings = false
    /// Proofreading (Fasih 2.2): the harakat exactly as written, for checking a vowelled text (a lesson, a poem, the
    /// Qur'an in Uthmani script): no fixed words, light case or pausal ending; the mushaf's pause signs are pauses and
    /// a verse number is read apart.
    public var proofreading = false
    /// The Arabic reading switches (Fasih 2.2, `_TEXTNORM_SETTINGS`), with ar_textnorm's defaults: the number agrees
    /// with the counted noun (2 رسالة read رسالتان)...
    public var countedNouns = true
    /// ...dates in words...
    public var datesInWords = true
    /// ...the Hijri date added after a date (off)...
    public var hijriDates = false
    /// ...times in words (14:30 as the time of day)...
    public var timesInWords = true
    /// ...prices with their currency in words...
    public var currencyInWords = true
    /// ...abbreviations in full (د. as دكتور, ص 45 as صفحة)...
    public var expandAbbreviations = true
    /// ...honorific signs in full (ﷺ, (ص), (رض))...
    public var expandHonorifics = true
    /// ...and codes and phone numbers digit by digit.
    public var codesDigitByDigit = true
    /// Mixed Arabic and Latin text.
    public var mixedPriority: ArabicPipeline.MixedPriority = .auto
    /// Diacritizer: Rawi + Barq (the default since Fasih 2.1: the fewest mistakes), Rawi, or Barq (the fastest).
    public var diacritizer: DiacritizerKind = .rawiBarq
    /// Whether the move from Rawi, 2.0's default, to Rawi + Barq was made: it is made once, as in Fasih 2.1
    /// (`_migrate_diacritizer`), and whoever picks Rawi again afterwards keeps it.
    public var diacritizerMovedToRawiBarq = true
    /// Start speaking without leading silence.
    public var trimLeadingSilence = true
    /// The longest piece of a sentence given to a voice at once, in characters (Fasih 2.23's `pieceLimit`, "Longest
    /// piece of a sentence"): every voice, compact, premium and neural, in the app, in VoiceOver and in Convert to Audio.
    /// A longer sentence is cut at a sentence end, a comma or a space. 0: every sentence whole, however long (speech may
    /// then take longer to start). 0...4000, in steps of 50 in Settings.
    public var pieceLimit = FasihSettings.defaultPieceLimit
    /// Fasih 3.2 uses one set of dialect, code-switching and liveliness settings across Tiny-voca models.
    public var tinyReading = TinyReading()
    /// Phonon voices (Fasih 2.23, upstream's Phonon settings): a Phonon voice reads with its own diacritics, without
    /// Fasih's diacritizer (only the harakat the writer put or the dictionary gives reach it; off)...
    public var phononOwnDiacritics = false
    /// ...the final haraka of a sentence is said, when Fasih keeps it (Full case endings, or no pausal ending; on)...
    public var phononFinalVowels = true
    /// ...its variation: -1 for the model's own, else 0...100 (the sampling temperature × 100; 0: the same take of a text
    /// every time); 30 by default since 2.23, as upstream (Phonon's own add-on reads with it). Settings saved before keep
    /// their value, -1 included, as upstream's do...
    public var phononVariation = 30
    public static let phononVariations = -1...100
    /// ...and whether a Phonon voice waits before speaking, so its speech never breaks (2.23, upstream's "Wait before
    /// speaking so speech never breaks", `smooth_start`; 3.0: a long sentence goes clause by clause, each heard only once all
    /// of it is made); off: it starts as soon as its first sound is made, as Phonon's own add-on does.
    public var phononWaitBeforeSpeaking = false
    /// Check for updates automatically (once a day), and offer beta versions.
    public var checkForUpdatesAutomatically = true
    public var includeBetas = false
    /// Last automatic check, so it runs at most once a day.
    public var lastUpdateCheck: Date?
    /// A version the user chose to skip.
    public var skippedVersion: String?
    /// Diagnostics (Settings > Diagnostics, or Help Improve Fasih): the app and the speech extension keep a record of
    /// what they do, never what is read, in a file on the device (`Diagnostics`, `DiagnosticsFile`), until turned off.
    public var diagnosticsOn = false
    /// Fasih 2.1.1's detailed diagnostics, which logged the text read and turned off after a week: on until this date.
    /// Honoured until then (now without the text), and cleared when the setting is changed.
    public var diagnosticsUntil: Date?

    /// Whether diagnostics are on now.
    public var detailedDiagnostics: Bool {
        get { diagnosticsOn || (diagnosticsUntil ?? .distantPast) > Date() }
        set {
            diagnosticsOn = newValue
            diagnosticsUntil = nil
        }
    }

    public static let defaultPieceLimit = Segmentation.defaultPieceLimit
    public static let pieceLimits = 0...4000
    /// Settings change `pieceLimit` by this much (upstream's `minStep`).
    public static let pieceLimitStep = 50

    public init() {}

    // Decoding tolerates settings written by an older or newer version: unknown keys are
    // ignored and missing ones keep their defaults.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = FasihSettings()
        func v<T: Decodable>(_ k: CodingKeys, _ def: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? nil ?? def }
        voice = v(.voice, d.voice)
        secondaryVoice = (try? c.decodeIfPresent(String.self, forKey: .secondaryVoice)) ?? nil
        secondaryRate = min(100, max(0, v(.secondaryRate, d.secondaryRate)))
        numbersVoice = v(.numbersVoice, d.numbersVoice)
        symbolsVoice = v(.symbolsVoice, d.symbolsVoice)
        neuralVocoder = (try? c.decodeIfPresent(String.self, forKey: .neuralVocoder)) ?? nil
        // absent before 3.0.1: their defaults
        let sound = NeuralSound(noiseReduction: v(.neuralNoiseReduction, d.neuralNoiseReduction),
                                maximumPaceTenths: v(.neuralMaximumPaceTenths, d.neuralMaximumPaceTenths))
        neuralNoiseReduction = sound.noiseReduction
        neuralMaximumPaceTenths = sound.maximumPaceTenths
        neuralWaitBeforeSpeaking = v(.neuralWaitBeforeSpeaking, d.neuralWaitBeforeSpeaking)
        rate = v(.rate, d.rate)
        pitch = v(.pitch, d.pitch)
        volume = v(.volume, d.volume)
        rateBoost = v(.rateBoost, d.rateBoost)
        voiceOverRateBoost = v(.voiceOverRateBoost, d.voiceOverRateBoost)
        quality = v(.quality, d.quality)
        preparedQuality = (try? c.decodeIfPresent(VoiceQuality.self, forKey: .preparedQuality)) ?? nil
        readEmojis = v(.readEmojis, d.readEmojis)
        pausalEnding = v(.pausalEnding, d.pausalEnding)
        fullCaseEndings = v(.fullCaseEndings, d.fullCaseEndings)
        proofreading = v(.proofreading, d.proofreading)
        countedNouns = v(.countedNouns, d.countedNouns)
        datesInWords = v(.datesInWords, d.datesInWords)
        hijriDates = v(.hijriDates, d.hijriDates)
        timesInWords = v(.timesInWords, d.timesInWords)
        currencyInWords = v(.currencyInWords, d.currencyInWords)
        expandAbbreviations = v(.expandAbbreviations, d.expandAbbreviations)
        expandHonorifics = v(.expandHonorifics, d.expandHonorifics)
        codesDigitByDigit = v(.codesDigitByDigit, d.codesDigitByDigit)
        mixedPriority = v(.mixedPriority, d.mixedPriority)
        diacritizer = v(.diacritizer, d.diacritizer)
        diacritizerMovedToRawiBarq = v(.diacritizerMovedToRawiBarq, false)   // absent in settings before 2.1
        if !diacritizerMovedToRawiBarq {
            if diacritizer == .rawi { diacritizer = .rawiBarq }
            diacritizerMovedToRawiBarq = true
        }
        trimLeadingSilence = v(.trimLeadingSilence, d.trimLeadingSilence)
        // absent before 2.23: 400, as before
        pieceLimit = min(Self.pieceLimits.upperBound, max(Self.pieceLimits.lowerBound, v(.pieceLimit, d.pieceLimit)))
        tinyReading = v(.tinyReading, d.tinyReading)
        tinyReading.liveliness = min(200, max(0, tinyReading.liveliness))
        // absent before Phonon voices: their defaults
        phononOwnDiacritics = v(.phononOwnDiacritics, d.phononOwnDiacritics)
        phononFinalVowels = v(.phononFinalVowels, d.phononFinalVowels)
        phononVariation = min(Self.phononVariations.upperBound, max(Self.phononVariations.lowerBound,
                                                                   v(.phononVariation, d.phononVariation)))
        // absent before 2.23's wait: off, as upstream
        phononWaitBeforeSpeaking = v(.phononWaitBeforeSpeaking, d.phononWaitBeforeSpeaking)
        checkForUpdatesAutomatically = v(.checkForUpdatesAutomatically, d.checkForUpdatesAutomatically)
        includeBetas = v(.includeBetas, d.includeBetas)
        lastUpdateCheck = (try? c.decodeIfPresent(Date.self, forKey: .lastUpdateCheck)) ?? nil
        skippedVersion = (try? c.decodeIfPresent(String.self, forKey: .skippedVersion)) ?? nil
        diagnosticsOn = v(.diagnosticsOn, d.diagnosticsOn)
        diagnosticsUntil = (try? c.decodeIfPresent(Date.self, forKey: .diagnosticsUntil)) ?? nil
    }

    /// The text pipeline's options (`arabic_pipeline.options`).
    public var pipelineOptions: ArabicPipeline.Options {
        var o = ArabicPipeline.Options()
        o.readEmojis = readEmojis
        o.pausalEnding = pausalEnding
        o.fullCase = fullCaseEndings
        o.proofreading = proofreading
        o.mixedPriority = mixedPriority
        o.numbersVoice = numbersVoice
        o.symbolsVoice = symbolsVoice
        o.diacritizer = diacritizer
        // the reading switches, as the driver passes them (`options["textnorm"]`)
        o.textnorm.counted = countedNouns
        o.textnorm.dates = datesInWords
        o.textnorm.hijri = hijriDates
        o.textnorm.times = timesInWords
        o.textnorm.currency = currencyInWords
        o.textnorm.abbrev = expandAbbreviations
        o.textnorm.honorifics = expandHonorifics
        o.textnorm.phone = codesDigitByDigit
        return o
    }

    /// The neural voices' own settings, as they take them.
    public var neuralSound: NeuralSound {
        NeuralSound(noiseReduction: neuralNoiseReduction, maximumPaceTenths: neuralMaximumPaceTenths,
                    waitBeforeSpeaking: neuralWaitBeforeSpeaking)
    }

    /// The quality settings the engine speaks with: those the voices are written for.
    public var engineQuality: VoiceQuality { preparedQuality ?? quality }

    /// The engine's options for one utterance; `forSystem` requests carry their own prosody.
    public func speakOptions(forSystem: Bool) -> SpeakOptions {
        var o = SpeakOptions()
        o.secondaryVoice = secondaryVoice
        o.secondaryRate = secondaryRate
        o.pipeline = pipelineOptions
        o.trimLeadingSilence = trimLeadingSilence
        o.pieceLimit = pieceLimit
        o.phononOwnDiacritics = phononOwnDiacritics
        o.params = forSystem ? .system(rateBoost: voiceOverRateBoost)
                             : .nvda(rate: rate, pitch: pitch, volume: volume, rateBoost: rateBoost)
        return o
    }
}

/// The settings file, shared between the app and the extension.
public final class SettingsStore: @unchecked Sendable {
    public static let shared = SettingsStore()
    private let lock = NSLock()
    private var cached = FasihSettings()
    private var cachedStamp: Date?

    var url: URL { FasihPaths.shared.supportDirectory.appendingPathComponent("settings.json") }

    /// The current settings, re-read when the file changed (another process wrote it).
    public var current: FasihSettings {
        lock.lock()
        defer { lock.unlock() }
        let date = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
        if date != cachedStamp {
            cachedStamp = date
            if let data = try? Data(contentsOf: url), let s = try? JSONDecoder().decode(FasihSettings.self, from: data) {
                cached = s
            } else if date == nil {
                cached = FasihSettings()
            }
        }
        return cached
    }

    public func save(_ settings: FasihSettings) {
        lock.lock()
        defer { lock.unlock() }
        cached = settings
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(settings) else { return }
        FasihPaths.shared.writeUnprotected(data, to: url)
        cachedStamp = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
    }

    public func update(_ change: (inout FasihSettings) -> Void) {
        var s = current
        change(&s)
        save(s)
    }
}
