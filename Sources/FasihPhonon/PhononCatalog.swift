import Foundation

/// A licence of the Phonon voices, as About and Voice Details give it.
public struct PhononLicense: Hashable, Sendable {
    public let summary: String
    public let summaryArabic: String
    public let url: URL
}

/// One Phonon model the app offers: a Core ML bundle (Gradium's export, `PhononBundle`) published as one zip, a release
/// asset of this project's `phonon-voices` release, pinned here to its size and SHA-256. Its bundle.json is pinned too
/// (its SHA-256 and export stamp): it lists every file's SHA-256, so the installed model is known to be this one, and an
/// installed model whose bundle.json is another is an earlier export (an update is offered).
public struct PhononCatalogModel: Hashable, Identifiable, Sendable {
    /// What it is installed under (`PhononStore.directory(ofModel:)`): its language, or "base" for the model of English,
    /// French, German, Portuguese and Spanish.
    public let key: String
    /// The bundle's folder, and the zip's name without ".zip": "phonon-40m-ar-coreml".
    public let bundleName: String
    /// The languages it reads ("ar"; "en", "fr", "de", "pt", "es").
    public let languages: [String]
    /// Its voices, in the order they are listed (the Arabic ones as upstream lists them: the men, then the women).
    public let voices: [String]
    /// The download (the zip), in bytes.
    public let size: Int64
    /// The zip's SHA-256 (lowercase hexadecimal).
    public let sha256: String
    /// The SHA-256 of its bundle.json.
    public let bundleSHA256: String
    /// bundle.json's export stamp.
    public let built: Int
    /// Its files, unpacked (bundle.json included).
    public let unpackedSize: Int64
    /// About what it takes on the device once compiled, its Core ML packages removed.
    public let installedSize: Int64

    public init(key: String, bundleName: String, languages: [String], voices: [String], size: Int64, sha256: String,
                bundleSHA256: String, built: Int, unpackedSize: Int64, installedSize: Int64) {
        self.key = key
        self.bundleName = bundleName
        self.languages = languages
        self.voices = voices
        self.size = size
        self.sha256 = sha256
        self.bundleSHA256 = bundleSHA256
        self.built = built
        self.unpackedSize = unpackedSize
        self.installedSize = installedSize
    }

    public var id: String { key }
    /// Gradium's name for the model, the same in every language: "Phonon 40m", "Phonon 40m multilingual". What it reads is
    /// said apart (the app's `languagesTitle`).
    public var name: String {
        let parts = bundleName.split(separator: "-").map(String.init)       // phonon-40m-<language or multilingual>-coreml
        return (["Phonon"] + parts.dropFirst().filter { $0 != "coreml" && !languages.contains($0) }).joined(separator: " ")
    }
    public var isArabic: Bool { key == "ar" }
    /// The release asset's name: "phonon-40m-ar-coreml.zip".
    public var zipName: String { bundleName + ".zip" }

    /// Where it is downloaded from: the release's folder (`PhononCatalog.releaseURL`), or another one with the same
    /// asset names (a development build's local copy).
    public func url(in folder: URL = PhononCatalog.releaseURL) -> URL {
        folder.appendingPathComponent(zipName, isDirectory: false)
    }

    /// Gradium's catalogue entries of its voices (language, locale, gender), as the app saves them (`saveDetails`).
    public var voiceDetails: [String: PhononVoiceDetails] {
        PhononStore.details(fromCatalog: Data(PhononCatalog.voiceCatalogue.utf8), voices: Set(voices))
    }
}

/// The Phonon voices the app offers (upstream's Phonon voices window lists what OnjLouis and Gradium publish that day;
/// here the models are pinned, as the neural voices are): Gradium's Phonon models, as OnjLouis's Phonon packs for NVDA
/// hold them, converted to Core ML with Gradium's exporter and published as assets of this project's `phonon-voices`
/// release, one zip per model (`PhononCatalogData.swift`, made by Tools/phonon/make_catalog.py).
public enum PhononCatalog {
    /// The release that holds the models: `https://github.com/AbdulmajeedAlmarzoqi/fasih-apple/releases/tag/phonon-voices`.
    public static let releaseTag = "phonon-voices"
    public static let releaseURL =
        URL(string: "https://github.com/AbdulmajeedAlmarzoqi/fasih-apple/releases/download/\(releaseTag)/")!

    public static func model(_ key: String) -> PhononCatalogModel? { models.first { $0.key == key } }

    /// The model of the Arabic voices (main voices).
    public static var arabic: PhononCatalogModel { model("ar")! }

    /// The models of other languages (secondary voices).
    public static var otherModels: [PhononCatalogModel] { models.filter { !$0.isArabic } }

    /// The licences: Gradium's models (not for commercial use), its voices and voice catalogue, and its runtime.
    public static let modelLicense = PhononLicense(
        summary: "Phonon models by Gradium: CC BY-NC 4.0, not for commercial use",
        summaryArabic: "نماذج Phonon من Gradium: ‏CC BY-NC 4.0، لغير الاستخدام التجاري",
        url: URL(string: "https://creativecommons.org/licenses/by-nc/4.0/")!)
    public static let voicesLicense = PhononLicense(
        summary: "Phonon voices and their catalog by Gradium: Apache License 2.0",
        summaryArabic: "أصوات Phonon وفهرسها من Gradium: رخصة Apache 2.0",
        url: URL(string: "https://huggingface.co/gradium/phonon-voices")!)
    public static let runtimeLicense = PhononLicense(
        summary: "Phonon runtime (xn-ptts) by Gradium: MIT or Apache License 2.0",
        summaryArabic: "مشغّل Phonon (xn-ptts) من Gradium: رخصة MIT أو Apache 2.0",
        url: URL(string: "https://github.com/gradium-ai/xn-ptts")!)

    public static var licenses: [PhononLicense] { [modelLicense, voicesLicense, runtimeLicense] }

    /// A voice's licence in brief, as Voice Details gives it: its model's (which binds its use).
    public static let licenseName = "CC BY-NC 4.0"
}
