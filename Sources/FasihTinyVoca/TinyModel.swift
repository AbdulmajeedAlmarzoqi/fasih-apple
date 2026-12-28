import Foundation
import FasihPhonon

public struct TinyModel: Codable, Identifiable, Sendable {
    public struct Voice: Codable, Identifiable, Sendable, Equatable {
        public let id: String
        public let n: Int64
        public let style, gender: String?
        public var cal: PhononCalibration?
    }
    public let key, title, language, author, repo, revision: String
    public let license: String?
    public let size: Int64
    public let sha256: String
    public var voices: [Voice]
    public let symbols: [String]
    public let dialect, file, url: String?
    public let no_pitch: Bool?
    public var untested: Bool { key.hasPrefix("x-") }
    public var id: String { key }
    public var code: String { String(language.prefix { $0 != "-" }) }
    public var main: Bool { ["ar", "fa", "ur"].contains(code) }
    public var bilingual: Bool { code == "ar" && ["ɹ", "æ", "ɪ", "p"].allSatisfy(symbols.contains) }
    public var source: URL? {
        if let url { return URL(string: url) }
        guard let file else { return nil }
        return URL(string: "https://huggingface.co/\(repo)/resolve/\(revision)/\(file)")
    }
    public func name(_ voice: Voice) -> String { "tinyvoca:\(key):\(voice.id)" }
    private struct Catalog: Decodable { let models: [TinyModel] }
    public static let all: [TinyModel] = {
        guard let data = try? Data(contentsOf: resource("catalog.json")),
            let catalog = try? JSONDecoder().decode(Catalog.self, from: data)
        else { return [] }
        return catalog.models
    }()
    static func resource(_ file: String) -> URL {
        (Bundle.module.resourceURL ?? Bundle.module.bundleURL).appendingPathComponent("Data/tinyvoca_" + file)
    }
}

extension TinyModel {
    private static let names =
        (try? JSONDecoder().decode([String: [String: String]].self, from: Data(contentsOf: resource("names.json")))) ?? [:]
    private static var languageCode: String {
        let preferred = Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en"
        return String(preferred.prefix(2))
    }
    public var displayTitle: String { localizedTitle(Self.languageCode) }
    public func localizedTitle(_ language: String) -> String {
        untested ? title : Self.names[language]?[title] ?? title
    }
    public func displayStyle(_ voice: Voice) -> String? {
        guard let style = voice.style, !style.isEmpty, style != voice.id else { return nil }
        return Self.names[Self.languageCode]?[style] ?? style
    }
    public func label(_ voice: Voice, language: String? = nil) -> String {
        let code = language ?? Self.languageCode
        let style = voice.style.flatMap { Self.names[code]?[$0] }
        return [localizedTitle(code), style, voice.id].compactMap { $0 }.joined(separator: " · ")
    }
}
