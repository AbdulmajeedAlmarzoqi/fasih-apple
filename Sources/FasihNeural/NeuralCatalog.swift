import Foundation

/// What a neural voice needs, one download each: an acoustic model (the voices: text to a mel spectrogram) and a
/// vocoder (the sound). Neural voices are offered once one model and one vocoder are installed.
public enum NeuralItemKind: String, Codable, Sendable {
    case model
    case vocoder
}

/// One file of an item, pinned to upstream's revision and checked against its SHA-256.
public struct NeuralFile: Codable, Hashable, Sendable {
    public let url: URL
    public let sha256: String
    public let size: Int64
    /// Its name in the item's folder (`NeuralStore`). An `.onnx` model is kept as its prepared copy (`.fnm`).
    public let name: String

    public init(url: URL, sha256: String, size: Int64, name: String) {
        self.url = url
        self.sha256 = sha256
        self.size = size
        self.name = name
    }

    public var isModel: Bool { name.hasSuffix(".onnx") }
    /// The name of the prepared copy the store keeps for a model.
    public var installedName: String { isModel ? String(name.dropLast(5)) + ".fnm" : name }
}

/// A licence to show in About for an item.
public struct NeuralLicense: Codable, Hashable, Sendable {
    public let summary: String
    public let summaryArabic: String
    public let url: URL
}

/// One downloadable item: a model or a vocoder, as upstream's catalogue lists it (`NEURAL_CATALOGUE`, Fasih 2.2's
/// globalPlugins/fasihVoices.py), with the same files, sizes, gains and pace.
public struct NeuralItem: Codable, Hashable, Identifiable, Sendable {
    /// Upstream's key: "mixer128", "mixer80", "fastpitch", "en-mixer128"..., "vocos22", "vocos44".
    public let id: String
    public let kind: NeuralItemKind
    /// For the list: "MixerTTS (4 speakers, best quality)".
    public let name: String
    public let nameArabic: String
    /// The voices' name before their speaker: "Mixer" gives "Mixer 1"..."Mixer 4" (upstream's `short`). A product's name
    /// is shown as it is in every language; `shortArabic` is how an Arabic voice says it, and what a search in Arabic finds.
    public let short: String
    public let shortArabic: String
    /// "ar" or "en" for a model; nil for a vocoder. English voices are secondary voices (for Latin text).
    public let language: String?
    /// The speakers' names: "1" to "4" for the Arabic models (upstream has no names for them), "LJ" for English.
    public let speakers: [String]
    public let files: [NeuralFile]
    /// Each speaker's measured gain in dB (Fasih 2.2: as loud as its other voices, about -19.5 LUFS).
    public let gainDB: [Double]
    /// The model's speed at pace 1 against Fasih's voices of its language (the English ones are slower).
    public let paceScale: Double
    /// A vocoder's sample rate and hop.
    public let sampleRate: Int?
    public let hop: Int?
    /// The list's order (upstream's `order`).
    public let order: Int
    /// The longest piece of text, in characters, the model is given at once, whatever the user's limit; nil: any length.
    /// FastPitch looks at the whole piece at once, so its memory grows with the square of the length: about 100 MB for
    /// 400 characters, and more than the speech extension may use (the system ends it) well before 1,000. MixerTTS's
    /// grows with the length alone.
    public let longestPiece: Int?
    public let licenses: [NeuralLicense]

    /// The download, in bytes.
    public var size: Int64 { files.reduce(0) { $0 + $1.size } }
    public var isEnglish: Bool { language == "en" }

    /// The limit of a piece (0: none) for this model: the user's, or the model's own when that is shorter.
    public func pieceLimit(_ users: Int) -> Int {
        let limit = max(0, users)
        guard let longestPiece else { return limit }
        return limit == 0 ? longestPiece : min(limit, longestPiece)
    }
}

/// The catalogue: upstream's, pinned. The Arabic models and the vocoders come from nipponjo's Hugging Face repository
/// at the revision upstream pins. Upstream takes the English models from the phoonnx mirror (Phoonnx/phoonnx-mixertts),
/// which now answers 401; the same files (the same SHA-256 as upstream's pins) are published by the same project,
/// OpenVoiceOS, in its OpenVoiceOS-Model-Exports repositories, pinned here to their revisions. Their config.json
/// (eSpeak's IPA symbols to the model's ids) is that repository's.
public enum NeuralCatalog {
    public static let nipponjoRevision = "ab2743a274e5efbca8c2863dbe303ec18ee6593b"
    static let hf = "https://huggingface.co/nipponjo/tts-arabic-onnx/resolve/\(nipponjoRevision)/"

    /// The neural voices' text front end, credited in About with the models.
    public static let frontEndLicenses: [NeuralLicense] = [
        NeuralLicense(
            summary: "Arabic phonetiser by Nawar Halabi (CC BY-NC 4.0), as adapted in nipponjo's tts_arabic (MIT)",
            summaryArabic: "محوّل النطق العربي لنوار حلبي (CC BY-NC 4.0)، كما كيّفه nipponjo في tts_arabic (MIT)",
            url: URL(string: "https://github.com/nawarhalabi/Arabic-Phonetiser")!),
        NeuralLicense(
            summary: "eSpeak NG 1.52.0 (GPL-3.0-or-later): the English neural voices' phonemes",
            summaryArabic: "eSpeak NG 1.52.0 (GPL-3.0-or-later): أصوات الحروف للأصوات العصبية الإنجليزية",
            url: URL(string: "https://github.com/espeak-ng/espeak-ng")!),
    ]

    static let arabicModelLicenses = [
        NeuralLicense(
            summary: "nipponjo's Arabic TTS models: not for commercial use (one Arabic Speech Corpus voice, CC BY 4.0, and three voices made with XTTS-v2, Coqui Public Model License 1.0.0)",
            summaryArabic: "نماذج nipponjo العربية: لغير الاستخدام التجاري (صوت من مدوّنة الكلام العربي Arabic Speech Corpus بترخيص CC BY 4.0، وثلاثة أصوات صُنعت بـ XTTS-v2 بترخيص Coqui Public Model License 1.0.0)",
            url: URL(string: "https://huggingface.co/nipponjo/tts-arabic-onnx")!),
        NeuralLicense(
            summary: "Arabic Speech Corpus by Nawar Halabi (CC BY 4.0)",
            summaryArabic: "مدوّنة الكلام العربي لنوار حلبي (CC BY 4.0)",
            url: URL(string: "https://en.arabicspeechcorpus.com")!),
    ]

    static let vocos22Licenses = [
        NeuralLicense(
            summary: "Vocos (MIT, gemelo-ai/vocos), trained and published by nipponjo with his Arabic models (not for commercial use)",
            summaryArabic: "Vocos (MIT، gemelo-ai/vocos)، درّبه ونشره nipponjo مع نماذجه العربية (لغير الاستخدام التجاري)",
            url: URL(string: "https://github.com/gemelo-ai/vocos")!),
    ]

    static let vocos44Licenses = [
        NeuralLicense(
            summary: "Vocos 44.1 kHz by patriotyk (MIT), converted by nipponjo; Vocos (MIT, gemelo-ai/vocos)",
            summaryArabic: "Vocos ‏44.1 كيلوهرتز من patriotyk (MIT)، حوّله nipponjo؛ Vocos (MIT، gemelo-ai/vocos)",
            url: URL(string: "https://huggingface.co/patriotyk/vocos-mel-hifigan-compat-44100khz")!),
    ]

    static let englishLicenses = [
        NeuralLicense(
            summary: "nipponjo's MixerTTS (LJ Speech, public domain); no licence is recorded for the weights: not for commercial use, as the app shows",
            summaryArabic: "MixerTTS من nipponjo (LJ Speech، ملكية عامة)؛ لا ترخيص مسجّل للأوزان: لغير الاستخدام التجاري كما يذكر التطبيق",
            url: URL(string: "https://github.com/nipponjo/mixer-tts-pytorch")!),
    ]

    static func english(_ size: Int, revision: String, modelSize: Int64, sha: String, gain: Double, pace: Double,
                        order: Int, label: String, labelArabic: String, short: String, shortArabic: String) -> NeuralItem {
        let base = "https://huggingface.co/OpenVoiceOS-Model-Exports/mixertts-en_us-ljspeech-\(size)-espeak/resolve/\(revision)/"
        return NeuralItem(
            id: "en-mixer\(size)", kind: .model, name: label, nameArabic: labelArabic, short: short, shortArabic: shortArabic,
            language: "en", speakers: ["LJ"],
            files: [
                NeuralFile(url: URL(string: base + "model.onnx")!, sha256: sha, size: modelSize, name: "en-mixer\(size).onnx"),
                NeuralFile(url: URL(string: base + "config.json")!,
                           sha256: "feb441c5e15797c674a5af3603cdc8a2f1bfcc645b321e663f05ef0d61b6e3be", size: 3199,
                           name: "en-mixer\(size).json"),
            ],
            gainDB: [gain], paceScale: pace, sampleRate: nil, hop: nil, order: order,
            longestPiece: nil, licenses: englishLicenses)
    }

    public static let items: [NeuralItem] = [
        NeuralItem(
            id: "mixer128", kind: .model, name: "MixerTTS (4 speakers, best quality)",
            nameArabic: "MixerTTS (أربعة متحدثين، أفضل جودة)", short: "Mixer", shortArabic: "ميكسر", language: "ar",
            speakers: ["1", "2", "3", "4"],
            files: [NeuralFile(url: URL(string: hf + "mixer128.onnx")!,
                               sha256: "505bc5c944d9963dd65238563edda65126b4fc09005ff3b949a78e16fbe69097", size: 14_175_940,
                               name: "mixer128.onnx")],
            gainDB: [-11.7, -6.7, -6.5, -8.2], paceScale: 1, sampleRate: nil, hop: nil, order: 1, longestPiece: nil,
            licenses: arabicModelLicenses),
        NeuralItem(
            id: "mixer80", kind: .model, name: "MixerTTS Lite (4 speakers, smaller and faster)",
            nameArabic: "MixerTTS Lite (أربعة متحدثين، أصغر وأسرع)", short: "Mixer Lite", shortArabic: "ميكسر الخفيف",
            language: "ar", speakers: ["1", "2", "3", "4"],
            files: [NeuralFile(url: URL(string: hf + "mixer80.onnx")!,
                               sha256: "70d5789997f390b337ac78cf9763e085bc222e7431133e56206456b91c05314a", size: 8_889_013,
                               name: "mixer80.onnx")],
            gainDB: [-11.7, -6.9, -6.3, -8.0], paceScale: 1, sampleRate: nil, hop: nil, order: 2, longestPiece: nil,
            licenses: arabicModelLicenses),
        NeuralItem(
            id: "fastpitch", kind: .model, name: "FastPitch (4 speakers, large)",
            nameArabic: "FastPitch (أربعة متحدثين، كبير)", short: "FastPitch", shortArabic: "فاست بيتش", language: "ar",
            speakers: ["1", "2", "3", "4"],
            files: [NeuralFile(url: URL(string: hf + "fp_ms.onnx")!,
                               sha256: "0b39f82763dfc4c99a468e8d51ecc73e6fc02a70ef8dc0d5ed25bf18b917a1ce", size: 187_215_347,
                               name: "fastpitch.onnx")],
            gainDB: [-11.8, -7.1, -6.7, -7.7], paceScale: 1, sampleRate: nil, hop: nil, order: 3, longestPiece: 400,
            licenses: arabicModelLicenses),
        english(128, revision: "9a5412409dd87b71a1e187d085f962ed27238241", modelSize: 12_206_414,
                sha: "5d030f321369454374b325c8383823f2139115c2b723fd02f89b0191f3aa7686", gain: -1.1, pace: 1.14, order: 11,
                label: "English MixerTTS (1 speaker, secondary voice)", labelArabic: "\u{200F}MixerTTS الإنجليزي (متحدث واحد، صوت ثانوي)",
                short: "Mixer English", shortArabic: "ميكسر الإنجليزي"),
        english(80, revision: "4c335a2a1a97de56c7d0f7b2c08b9fa4f9e0eac9", modelSize: 6_765_500,
                sha: "862054dc265070b5b9c01760bb6f14c317bfdeec81341a54123c6cf8ea2b98f3", gain: -0.6, pace: 1.15, order: 12,
                label: "English MixerTTS Lite (1 speaker, secondary voice)",
                labelArabic: "\u{200F}MixerTTS Lite الإنجليزي (متحدث واحد، صوت ثانوي)", short: "Mixer English Lite",
                shortArabic: "ميكسر الإنجليزي الخفيف"),
        english(384, revision: "b5c49b372e76eb5bb92ef69f926be34e2fd6856f", modelSize: 78_579_146,
                sha: "29205fc6f8cca8f4e481b40acf992054bfb5c36d2df74042ae509fc4bc6036c7", gain: -0.1, pace: 1.15, order: 13,
                label: "English MixerTTS Large (1 speaker, secondary voice)",
                labelArabic: "\u{200F}MixerTTS Large الإنجليزي (متحدث واحد، صوت ثانوي)", short: "Mixer English Large",
                shortArabic: "ميكسر الإنجليزي الكبير"),
        NeuralItem(
            id: "vocos22", kind: .vocoder, name: "Vocos, 22 kHz (needed by every neural voice; this one or the next)",
            nameArabic: "Vocos بتردد 22 كيلوهرتز (تحتاجه كل الأصوات العصبية؛ هذا أو التالي)", short: "Vocos 22 kHz",
            shortArabic: "\u{200F}Vocos 22 كيلوهرتز", language: nil, speakers: [],
            files: [NeuralFile(url: URL(string: hf + "vocos22.onnx")!,
                               sha256: "c623ade03ef026870e2df1225e3865b3352af2feaa093bc7c941ad29f9aebe65", size: 58_783_147,
                               name: "vocos22.onnx")],
            gainDB: [], paceScale: 1, sampleRate: 22050, hop: 256, order: 1, longestPiece: nil, licenses: vocos22Licenses),
        NeuralItem(
            id: "vocos44", kind: .vocoder, name: "Vocos, 44 kHz (brighter, a little slower)",
            nameArabic: "Vocos بتردد 44 كيلوهرتز (أنصع، وأبطأ قليلًا)", short: "Vocos 44 kHz", shortArabic: "\u{200F}Vocos 44 كيلوهرتز",
            language: nil, speakers: [],
            files: [NeuralFile(url: URL(string: hf + "vocos44.onnx")!,
                               sha256: "17b1eca6df57f5fcd72faef3f3a22e03b7dd9291758a80a2a658e452ddf97c25", size: 73_485_606,
                               name: "vocos44.onnx")],
            gainDB: [], paceScale: 1, sampleRate: 44100, hop: 512, order: 2, longestPiece: nil, licenses: vocos44Licenses),
    ]

    public static func item(_ id: String) -> NeuralItem? { items.first { $0.id == id } }
    public static var models: [NeuralItem] { items.filter { $0.kind == .model } }
    public static var vocoders: [NeuralItem] { items.filter { $0.kind == .vocoder } }
}
