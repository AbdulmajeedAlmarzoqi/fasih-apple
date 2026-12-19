import Foundation

/// A Phonon Core ML bundle as Gradium's exporter writes it (`export_coreml`): `bundle.json` lists every file with its size
/// and SHA-256, and says the model's languages, voices and temperature.
public enum PhononBundle {
    public struct Manifest: Decodable, Sendable {
        public struct File: Decodable, Sendable {
            public let path: String
            public let size: Int
            public let sha256: String
        }
        /// The export's stamp: a new export of a model has another.
        public let built: Int
        public let files: [File]
        public let languages: [String]?
        public let voices: [String]?
        /// The model's own sampling temperature.
        public let temperature: Float?
    }

    public static func manifest(at folder: URL) -> Manifest? {
        (try? Data(contentsOf: folder.appendingPathComponent("bundle.json")))
            .flatMap { try? JSONDecoder().decode(Manifest.self, from: $0) }
    }

    /// Whether `folder` holds the whole bundle its `bundle.json` lists. A Core ML package may have been removed once
    /// compiled (its `.mlmodelc` beside it is what loads), so a package's files count as there when it is compiled.
    public static func isComplete(_ folder: URL) -> Bool {
        guard let m = manifest(at: folder) else { return false }
        let fm = FileManager.default
        return m.files.allSatisfy { f in
            if fm.fileExists(atPath: folder.appendingPathComponent(f.path).path) { return true }
            guard let package = f.path.split(separator: "/").first, package.hasSuffix(".mlpackage") else { return false }
            let compiled = String(package.dropLast(".mlpackage".count)) + ".mlmodelc"
            return fm.fileExists(atPath: folder.appendingPathComponent(compiled).path)
        }
    }

    /// Whether every Core ML model the bundle lists is compiled for this device (`.mlmodelc`): only then does the speech
    /// extension load it (it never writes the bundle).
    public static func isCompiled(_ folder: URL) -> Bool {
        guard let m = manifest(at: folder) else { return false }
        let packages = Set(m.files.compactMap { f -> String? in
            guard let p = f.path.split(separator: "/").first, p.hasSuffix(".mlpackage") else { return nil }
            return String(p.dropLast(".mlpackage".count))
        })
        let fm = FileManager.default
        return !PhononModel.needsCompiling(folder)
            && packages.allSatisfy { fm.fileExists(atPath: folder.appendingPathComponent($0 + ".mlmodelc").path) }
    }
}

/// One Phonon voice of an installed model. Its id is upstream's: "phonon:<model>:<voice>", where the model is the
/// folder it is installed in, named after its language ("phonon:ar:Bilal", "phonon:it:Giulia").
public struct PhononVoiceInfo: Hashable, Identifiable, Sendable {
    public static let prefix = "phonon:"
    public let id: String
    /// The model's key (its folder): its language for a language's model.
    public let model: String
    /// The voice's name in the model ("Bilal"): what the model is given.
    public let name: String
    /// Its name in Arabic, when Fasih knows it (the Arabic voices); else its name.
    public let nameArabic: String
    /// The language it reads ("ar": a Fasih voice, the main voice; any other: a secondary voice).
    public let language: String
    /// "male", "female", or nil when Gradium's catalogue does not say.
    public let gender: String?
    /// The region of its accent, from Gradium's catalogue ("US" for "en-us"), when it says.
    public let region: String?
    /// When the user added it, for a voice of theirs (`PhononAddedVoice`); nil for a voice of its model.
    public var added: Date?

    public var isArabic: Bool { language == "ar" }
    /// Whether the user added it from a file: it is theirs, not Gradium's, and is deleted on its own.
    public var isAdded: Bool { added != nil }

    public static func id(model: String, name: String) -> String { "\(prefix)\(model):\(name)" }

    /// "phonon:ar:Bilal" -> ("ar", "Bilal"); nil for any other voice.
    public static func parse(_ id: String) -> (model: String, name: String)? {
        guard id.hasPrefix(prefix) else { return nil }
        let rest = id.dropFirst(prefix.count)
        guard let colon = rest.firstIndex(of: ":") else { return nil }
        let model = String(rest[..<colon]), name = String(rest[rest.index(after: colon)...])
        return model.isEmpty || name.isEmpty ? nil : (model, name)
    }
}

/// What Gradium's voice catalogue says of a voice (`voices.jsonl`): its language, locale ("en-us", "fr"...) and gender.
public struct PhononVoiceDetails: Codable, Equatable, Sendable {
    public var language: String?
    public var locale: String?
    public var gender: String?
    public init(language: String? = nil, locale: String? = nil, gender: String? = nil) {
        self.language = language
        self.locale = locale
        self.gender = gender
    }
}

/// An installed model: its folder, languages and voices.
public struct PhononInstalledModel: Equatable, Sendable {
    public let key: String
    public let folder: URL
    public let languages: [String]
    /// Its voices, "default" left out (the model's own unnamed voice is not offered), and those the user added.
    public let voices: [String]
    /// The voices the user added to it, among `voices`.
    public let added: [PhononAddedVoice]
    public let built: Int
    /// Whether its Core ML models are compiled for this device: until then its voices are not offered.
    public let isCompiled: Bool
}

/// The Phonon models the user installed, in a folder of the App Group (`FasihPaths.shared.phononVoices`), so the speech
/// extension reads what the app installs: one Core ML bundle per model, in a folder named after it (its language for
/// a language's model: `ar`, `en`, `it`...), as Gradium's exporter writes it. Beside them, written only by the app:
/// `voices.json` (what Gradium's catalogue says of each voice: its language and gender; the Arabic voices' are known
/// here), `calibration.json` (`PhononCalibrationStore`) and `.added` (the voices the user added, `addedVoices`). The speech
/// extension only reads.
///
/// A model's voices are offered once its bundle is complete and compiled (the app compiles it: `compile`).
public final class PhononStore: @unchecked Sendable {
    public let folder: URL
    public let calibrations: PhononCalibrationStore

    public init(folder: URL) {
        self.folder = folder
        calibrations = PhononCalibrationStore(url: folder.appendingPathComponent("calibration.json"))
    }

    public var detailsURL: URL { folder.appendingPathComponent("voices.json") }

    public func directory(ofModel key: String) -> URL { folder.appendingPathComponent(key, isDirectory: true) }

    /// Gradium's catalogue entries of the six Arabic voices (gradium/phonon-voices), and their names in Arabic.
    public static let knownVoices: [String: (details: PhononVoiceDetails, arabic: String)] = [
        "Ammar": (PhononVoiceDetails(language: "ar", gender: "male"), "عمّار"),
        "Asma": (PhononVoiceDetails(language: "ar", gender: "female"), "أسماء"),
        "Bilal": (PhononVoiceDetails(language: "ar", gender: "male"), "بلال"),
        "Suhaib": (PhononVoiceDetails(language: "ar", gender: "male"), "صهيب"),
        "Tala": (PhononVoiceDetails(language: "ar", gender: "female"), "تالا"),
        "Zainab": (PhononVoiceDetails(language: "ar", gender: "female"), "زينب"),
    ]

    /// What the app saved of Gradium's catalogue (`voices.json`): voice name -> details.
    public func savedDetails() -> [String: PhononVoiceDetails] {
        guard let data = try? Data(contentsOf: detailsURL),
              let d = try? JSONDecoder().decode([String: PhononVoiceDetails].self, from: data) else { return [:] }
        return d
    }

    /// Saves Gradium's catalogue entries for voices (the app, at download), merged with those saved before.
    public func saveDetails(_ details: [String: PhononVoiceDetails],
                            write: (Data, URL) -> Void = { data, url in try? data.write(to: url, options: .atomic) }) {
        var all = savedDetails()
        for (k, v) in details { all[k] = v }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(all) { write(data, detailsURL) }
    }

    /// Gradium's voice catalogue (`voices.jsonl` of gradium/phonon-voices: one JSON object a line, with `name`,
    /// `language` and `gender`), as `saveDetails` takes it. Only the names in `voices` when given.
    public static func details(fromCatalog jsonl: Data, voices: Set<String>? = nil) -> [String: PhononVoiceDetails] {
        var out: [String: PhononVoiceDetails] = [:]
        for line in String(decoding: jsonl, as: UTF8.self).split(whereSeparator: \.isNewline) {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let name = obj["name"] as? String, voices?.contains(name) ?? true else { continue }
            out[name] = PhononVoiceDetails(language: obj["language"] as? String, locale: obj["locale"] as? String,
                                           gender: obj["gender"] as? String)
        }
        return out
    }

    /// The key a bundle is installed under: its language for a one-language model ("ar", "it"), "base" for Gradium's
    /// model of English, French, German, Spanish and Portuguese (upstream's name for it).
    public static func key(forBundle folder: URL) -> String? {
        guard let langs = PhononBundle.manifest(at: folder)?.languages, !langs.isEmpty else { return nil }
        return langs.count == 1 ? langs[0] : "base"
    }

    /// The models installed (complete bundles), the Arabic one first, then by key.
    public func installedModels() -> [PhononInstalledModel] {
        let fm = FileManager.default
        let keys = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
        var out: [PhononInstalledModel] = []
        let allAdded = addedVoices()
        for key in keys where !key.hasPrefix(".") && !key.contains(":") {
            let dir = directory(ofModel: key)
            guard let m = PhononBundle.manifest(at: dir), PhononBundle.isComplete(dir) else { continue }
            var added = allAdded.filter { $0.model == key && fm.fileExists(atPath: Self.voiceFile(in: dir, name: $0.name).path) }
            let own = (m.voices ?? Self.voiceFiles(dir).filter { v in !added.contains { PhononVoiceName.same($0.name, v) } })
                .filter { !PhononVoiceName.isDefault($0) }
            // an added voice never hides one of the model's
            added.removeAll { a in own.contains { PhononVoiceName.same($0, a.name) } }
            out.append(PhononInstalledModel(key: key, folder: dir, languages: m.languages ?? [],
                                            voices: (own + added.map(\.name)).sorted(), added: added,
                                            built: m.built, isCompiled: PhononBundle.isCompiled(dir)))
        }
        return out.sorted { a, b in a.key == "ar" || b.key == "ar" ? a.key == "ar" && b.key != "ar" : a.key < b.key }
    }

    static func voiceFiles(_ dir: URL) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("voices").path)) ?? []
        return names.filter { $0.hasSuffix(".safetensors") }.map { String($0.dropLast(".safetensors".count)) }
    }

    /// The voices that can speak: those of the installed models that are compiled, the Arabic ones first (upstream's
    /// `voices`). A voice's language is the catalogue's, else its model's first; an added voice's, the one the user chose
    /// (nothing is known of its gender or accent, and Gradium's voice of the same name in another model says nothing of it).
    public func voices(includingUncompiled: Bool = false) -> [PhononVoiceInfo] {
        let saved = savedDetails()
        var out: [PhononVoiceInfo] = []
        for m in installedModels() where m.isCompiled || includingUncompiled {
            let langs = m.languages.isEmpty ? ["en"] : m.languages
            for name in m.voices {
                if let a = m.added.first(where: { $0.name == name }) {
                    out.append(PhononVoiceInfo(id: a.id, model: m.key, name: name, nameArabic: name,
                                               language: langs.contains(a.language) ? a.language : langs[0],
                                               gender: nil, region: nil, added: a.added))
                    continue
                }
                let known = Self.knownVoices[name]
                let details = saved[name] ?? known?.details
                var lang = details?.language ?? langs[0]
                if !langs.contains(lang) && langs.count == 1 { lang = langs[0] }
                let locale = (details?.locale ?? "").lowercased().split(separator: "-")
                let region = locale.count == 2 && locale[0] == Substring(lang) && locale[1].count == 2 ? locale[1].uppercased() : nil
                out.append(PhononVoiceInfo(id: PhononVoiceInfo.id(model: m.key, name: name), model: m.key, name: name,
                                           nameArabic: lang == "ar" ? (known?.arabic ?? name) : name, language: lang,
                                           gender: details?.gender, region: region))
            }
        }
        return out
    }

    public func voice(_ id: String) -> PhononVoiceInfo? {
        guard PhononVoiceInfo.parse(id) != nil else { return nil }
        return voices().first { $0.id == id }
    }

    /// What `voices()` depends on, read cheaply: each model's folder and its bundle.json (which file it is, when it last
    /// changed, its size), its `voices` folder, the voices the user added (their list) and the catalogue entries saved
    /// (`voices.json`). An install or an update puts a new folder in place, a removal takes one away, compiling adds
    /// `.mlmodelc` folders to it, a voice added, replaced or deleted changes its `voices` folder: each changes this, and
    /// the last four its model's line, so that an open copy of the model is closed and read again. Calibrations do not
    /// (they are read on their own). Upstream 2.23 likewise reads its install state again only when its manifest
    /// changed: listing the models reads every bundle.json and looks at every file it lists.
    public func installStamp() -> [String] {
        func mark(_ path: String) -> String { Self.mark(path) }
        var out = ["voices.json " + mark(detailsURL.path), ".added " + mark(addedListURL.path)]
        let keys = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
        for key in keys where !key.hasPrefix(".") && !key.contains(":") {
            let dir = directory(ofModel: key)
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else { continue }
            out.append(key + " " + mark(dir.path) + " " + mark(dir.appendingPathComponent("bundle.json").path)
                + " " + mark(dir.appendingPathComponent("voices").path))
        }
        return out
    }

    /// Compiles a model's Core ML packages for this device (the app only: it writes `.mlmodelc` beside them), by
    /// loading it once. On the Neural Engine, the device's own compilation is done too (the first load's 7 s).
    public func compile(model key: String, computeUnit: PhononComputeUnit = .cpu) throws {
        let dir = directory(ofModel: key)
        let language = PhononBundle.manifest(at: dir)?.languages?.first ?? "none"
        _ = try PhononModel(folder: dir, language: language, computeUnit: computeUnit, compile: true)
    }

    /// Bytes on disk of a model.
    public func diskSize(ofModel key: String) -> Int64 {
        let dir = directory(ofModel: key)
        guard let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let u as URL in e { total += Int64((try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        return total
    }
}
