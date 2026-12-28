import Foundation

/// Fasih 3.2's _find_rhvoice_gains. Only voices installed from the RHVoice catalogue
/// are matched. Bundled voices and Fasih packs already carry their own level.
extension VoiceLibrary {
    struct Levels: Decodable {
        let `default`: Double
        let voices: [String: Double]

        func gains(catalog: [String], fasih: Set<String>) -> [String: Double] {
            var gains: [String: Double] = [:]
            for name in catalog where !fasih.contains(name) {
                gains[name] = pow(10, (voices[name] ?? self.default) / 20)
            }
            return gains
        }
    }

    public var rhVoiceGains: [String: Double] {
        let names = installedCatalogVoices.map(\.voiceName)
        guard !names.isEmpty,
              let data = try? Data(contentsOf: paths.data.appendingPathComponent("rhvoice_loudness.json")),
              let levels = try? JSONDecoder().decode(Levels.self, from: data) else { return [:] }
        return levels.gains(catalog: names, fasih: Set(allVoices.map(\.name)))
    }
}
