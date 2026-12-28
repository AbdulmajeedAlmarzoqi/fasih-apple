import FasihEngine
import Foundation

/// A Fasih voice: bundled with the app or installed from Fasih's voice packs.
public struct FasihVoice: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var nameArabic: String
    public var gender: String
    /// "ar", "en" or "fr".
    public var language: String
    public var description: String
    public var version: String?
    public var bundled: Bool
    /// The Arabic description, when the voice list gives one (`description_ar`).
    public var descriptionArabic: String? = nil
    public var descriptionFrench: String? = nil
    /// "premium" for a voice of real recordings joined unit by unit (Fasih 2.0); nil for a
    /// compact (statistical) voice.
    public var quality: String? = nil

    public var isArabic: Bool { language == "ar" }
    public var isFemale: Bool { gender == "female" }
    public var isPremium: Bool { quality == "premium" }

    /// The name in the interface's language.
    public var displayName: String {
        (Locale.preferredLanguages.first ?? "").hasPrefix("ar") ? nameArabic : name
    }
}

/// An entry of Fasih's published voice packs (voices.json of its "voices" release).
public struct VoicePack: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var name_ar: String
    public var gender: String
    public var description: String
    public var version: String
    public var dataUrl: String
    public var dataMd5: String
    public var size: Int
    public var language: String?
    public var sample: Bool?
    /// The Arabic description, when the voice list gives one.
    public var description_ar: String?
    public var description_fr: String?
    /// "compact" or "premium" (Fasih 2.0); absent from older voice lists, where every voice is compact.
    public var quality: String?
    /// A sample of the voice on the internet (https), for voices the app has no recorded sample of.
    public var sampleUrl: String?
    /// What the entry is (Fasih 2.2): absent or "voice" for a voice, "language" for a language pack (German,
    /// Norwegian, Turkish: the reading rules of a language, installed with its voices).
    public var kind: String?
    /// The pack's SHA-256, in hexadecimal (Fasih 2.2's voice list; checked instead of the MD5 when present).
    public var dataSha256: String?
    /// Who made the voice (Fasih 2.2's voice list).
    public var author: String?
    /// The language's own name for a language pack ("Deutsch", "Norsk", "Türkçe").
    public var name_native: String?

    public init(id: String, name: String, name_ar: String, gender: String, description: String, version: String,
                dataUrl: String, dataMd5: String, size: Int, language: String? = nil, sample: Bool? = nil,
                description_ar: String? = nil, quality: String? = nil, sampleUrl: String? = nil, kind: String? = nil,
                dataSha256: String? = nil, author: String? = nil, name_native: String? = nil,
                description_fr: String? = nil) {
        self.id = id
        self.name = name
        self.name_ar = name_ar
        self.gender = gender
        self.description = description
        self.version = version
        self.dataUrl = dataUrl
        self.dataMd5 = dataMd5
        self.size = size
        self.language = language
        self.sample = sample
        self.description_ar = description_ar
        self.description_fr = description_fr
        self.quality = quality
        self.sampleUrl = sampleUrl
        self.kind = kind
        self.dataSha256 = dataSha256
        self.author = author
        self.name_native = name_native
    }

    /// Whether the entry's id and name can name its folders (as Fasih 2.22's `_safe_id` keeps a catalogue id from
    /// steering the install folder): the id names the folder a voice is installed in, the name the folder it is written
    /// to (`VoicePackFile.isSafeID`, `isSafeName`).
    public var hasSafeFolderNames: Bool { VoicePackFile.isSafeID(id) && VoicePackFile.isSafeName(name) }

    /// A language pack, not a voice.
    public var isLanguagePack: Bool { kind == "language" }
    /// A voice (an entry of an unknown kind, from a newer voice list, is neither).
    public var isVoice: Bool { kind == nil || kind == "voice" }

    /// The language of a pack the voice list does not say: Evan is English, the others Arabic.
    /// A pack's own `voice.info` says it for sure once it is downloaded
    /// (`VoiceLibrary.languageCode(ofPackAt:)`).
    /// The published list does not say a voice's language: English for the English voices (Evan, and Fasih
    /// 2.1's British Arthur), Arabic for the others, bilingual Arabic + English voices included. Once a voice is
    /// installed, its voice.info decides (`languageCode(ofPackAt:)`).
    ///
    /// Fasih 2.2's voice list names languages as RHVoice does ("English", "EnglishGB", "ArabicEnglish", "German"), while
    /// an installed pack's own entry holds a code ("ar", "en"): a name is turned into its code, so every voice lands in
    /// its language's group.
    public var assumedLanguage: String {
        guard let language else { return ["evan", "arthur", "arthur-premium"].contains(id) ? "en" : "ar" }
        let isCode = (2...3).contains(language.count) && language.allSatisfy { $0.isLowercase && $0.isASCII }
        return isCode ? language : (VoiceLibrary.code(forLanguageName: language) ?? language)
    }

    /// A voice of real recordings joined unit by unit, spoken by Fasih's unit-selection engine.
    public var isPremium: Bool { quality == "premium" }

    /// The Arabic name. A premium voice's list entry gives the name of the compact voice it shares
    /// its speaker with (هيثم), so it is called هيثم الممتاز, as Fasih's Arabic documentation does.
    public var arabicName: String { isPremium && !name_ar.contains("الممتاز") ? name_ar + " الممتاز" : name_ar }

    public var voice: FasihVoice {
        FasihVoice(id: id, name: name, nameArabic: arabicName, gender: gender, language: assumedLanguage,
                   description: description, version: version, bundled: false, descriptionArabic: description_ar,
                   descriptionFrench: description_fr, quality: quality)
    }
}

/// A voice of RHVoice's own catalogue (other languages), installed from the app.
public struct CatalogVoiceInfo: Codable, Hashable, Sendable {
    public var languageID: String
    public var languageName: String
    public var voiceID: String
    public var voiceName: String
    public var version: String
    public var languageVersion: String

    public init(languageID: String, languageName: String, voiceID: String, voiceName: String, version: String,
                languageVersion: String) {
        self.languageID = languageID
        self.languageName = languageName
        self.voiceID = voiceID
        self.voiceName = voiceName
        self.version = version
        self.languageVersion = languageVersion
    }
}

/// Everything installed, and the folders the engine is given for it.
public final class VoiceLibrary: @unchecked Sendable {
    public static let shared = VoiceLibrary()
    let paths = FasihPaths.shared
    private let lock = NSLock()
    private var writeLocks: [String: NSLock] = [:]

    /// The lock held while a voice is written for some quality settings.
    private func writeLock(for voice: String) -> NSLock {
        lock.lock()
        defer { lock.unlock() }
        if let l = writeLocks[voice] { return l }
        let l = NSLock()
        writeLocks[voice] = l
        return l
    }

    struct Catalog: Codable {
        struct Bundled: Codable { var id, name, name_ar, gender, language, description: String }
        var bundled: [Bundled]
        var packs: PackList
    }
    public struct PackList: Codable, Sendable { public var version: Int; public var voices: [VoicePack] }

    /// The bundled catalog, read once (under its own lock: the speech extension's threads read it at the same time
    /// right after it starts, and Swift's `lazy` is not safe for that).
    private var catalog: Catalog? {
        catalogLock.lock()
        defer { catalogLock.unlock() }
        if let c = catalogRead { return c }
        let d = try? Data(contentsOf: paths.data.appendingPathComponent("catalog.json"))
        let c = d.flatMap { try? JSONDecoder().decode(Catalog.self, from: $0) }
        catalogRead = .some(c)
        return c
    }
    private let catalogLock = NSLock()
    private var catalogRead: Catalog??

    /// The voice packs as bundled (used when the network is not available).
    public var bundledPackList: PackList { catalog?.packs ?? PackList(version: 1, voices: []) }

    /// The voices bundled with the app (Aseel, Riad, Elise and the English Bdl).
    public var bundledVoices: [FasihVoice] {
        (catalog?.bundled ?? []).map {
            FasihVoice(id: $0.id, name: $0.name, nameArabic: $0.name_ar, gender: $0.gender, language: $0.language,
                       description: $0.description, version: nil, bundled: true)
        }
    }

    /// The language a voice pack's `data/voice.info` names ("language=Arabic"), as an ISO
    /// 639-1 code, or nil when it cannot be read.
    public static func languageCode(ofPackAt folder: URL) -> String? {
        guard let info = try? String(contentsOf: folder.appendingPathComponent("data/voice.info"), encoding: .utf8)
        else { return nil }
        for line in info.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, parts[0].lowercased() == "language" { return code(forLanguageName: parts[1]) }
        }
        return nil
    }

    /// "Arabic" → "ar", "English" → "en", "Brazilian-Portuguese"... by the language's English name.
    public static func code(forLanguageName name: String) -> String? {
        // RHVoice's names that are not a language's plain English name
        // Fasih 2.1's languages: British English (Arthur) and the bilingual Arabic + English of bilingual voices
        // (Bassam), which are Arabic voices that also read English
        // Fasih 2.2's Norwegian is Bokmål (nb), which the system lists its voices under, not the macro-language "no"
        let known = ["arabic": "ar", "english": "en", "french": "fr", "englishgb": "en", "arabicenglish": "ar",
                     "brazilian-portuguese": "pt", "azerbaijan": "az", "setswana": "tn", "norwegian": "nb"]
        let lower = name.lowercased()
        if let code = known[lower] { return code }
        let english = Locale(identifier: "en")
        for code in Locale.LanguageCode.isoLanguageCodes.map(\.identifier) where code.count == 2 {
            if english.localizedString(forLanguageCode: code)?.lowercased() == lower { return code }
        }
        return nil
    }

    /// When a premium voice's units.map was written ("-": none).
    func unitMapStamp(of pack: VoicePack) -> String {
        let map = paths.packs.appendingPathComponent(pack.id).appendingPathComponent("data/units.map")
        guard let date = (try? FileManager.default.attributesOfItem(atPath: map.path))?[.modificationDate] as? Date else { return "-" }
        return String(Int(date.timeIntervalSince1970))
    }

    /// Writes units.map for every installed premium voice that has none, or an outdated one (voices installed
    /// before Fasih wrote it, or changed since): one after the other, in the app. Returns the voices written.
    @discardableResult
    public func prepareUnitMaps() -> [String] {
        guard !FasihPaths.isExtension else { return [] }
        var written: [String] = []
        for p in installedPacks where p.isPremium {
            let data = paths.packs.appendingPathComponent(p.id).appendingPathComponent("data")
            guard !UnitTable.mapIsCurrent(in: data) else { continue }
            let start = Date()
            do {
                try UnitTable.writeMap(in: data)
                written.append(p.id)
                Diagnostics.always(.voices, "units.map written for \(Diagnostics.voice(pack: p)) in \(String(format: "%.2f", Date().timeIntervalSince(start))) s")
            } catch {
                Diagnostics.error(.voices, "units.map for \(Diagnostics.voice(pack: p)): \(Diagnostics.describe(error))")
            }
        }
        return written
    }

    /// Fasih voice packs installed from the app.
    public var installedPacks: [VoicePack] {
        let fm = FileManager.default
        guard let dirs = try? fm.contentsOfDirectory(at: paths.packs, includingPropertiesForKeys: nil) else { return [] }
        return dirs.compactMap { d in
            guard let data = try? Data(contentsOf: d.appendingPathComponent("pack.json")),
                  let p = try? JSONDecoder().decode(VoicePack.self, from: data), p.hasSafeFolderNames else { return nil }
            // a compact voice's model, or a premium voice's rebuilt unit table
            let model = p.isPremium ? "data/units.bin" : "variants/base.data"
            return fm.fileExists(atPath: d.appendingPathComponent(model).path) ? p : nil
        }.sorted { $0.name < $1.name }
    }

    /// RHVoice catalogue voices installed from the app.
    public var installedCatalogVoices: [CatalogVoiceInfo] {
        guard let dirs = try? FileManager.default.contentsOfDirectory(at: paths.catalogVoices, includingPropertiesForKeys: nil)
        else { return [] }
        return dirs.compactMap { d in
            (try? Data(contentsOf: d.appendingPathComponent("info.json"))).flatMap { try? JSONDecoder().decode(CatalogVoiceInfo.self, from: $0) }
        }
    }

    /// A bilingual voice (Fasih 2.1: language ArabicEnglish, as its voice.info says): an Arabic voice that
    /// reads English itself, in the same breath.
    public func isBilingual(_ voice: FasihVoice) -> Bool {
        guard !voice.bundled,
              let text = try? String(contentsOf: source(of: voice).appendingPathComponent("data/voice.info"), encoding: .utf8)
        else { return false }
        return VoicePackFile.voiceInfo(text)["language"]?.lowercased() == "arabicenglish"
    }

    /// Every Fasih voice the user has, bundled first (Aseel, Riad), then the downloaded ones.
    public var allVoices: [FasihVoice] { bundledVoices + installedPacks.map(\.voice) }
    /// The voices offered to the system (VoiceOver, Spoken Content): the Arabic ones.
    public var arabicVoices: [FasihVoice] { allVoices.filter(\.isArabic) }

    // MARK: - engine folders

    /// The source of a Fasih voice: its folder in the bundle, or its unpacked pack.
    func source(of voice: FasihVoice) -> URL {
        voice.bundled ? paths.data.appendingPathComponent("voices/\(voice.name)")
                      : paths.packs.appendingPathComponent(voice.id)
    }

    /// The folder RHVoice reads a Fasih voice from, for these quality settings: the bundle
    /// itself for a bundled voice at the default settings, else a copy written for them.
    /// Writes the copy when it is missing or stale (`write: false` only looks).
    public func engineFolder(for voice: FasihVoice, quality: VoiceQuality, write: Bool = true) -> URL? {
        if voice.name == "Bdl" { return source(of: voice) }
        // a premium voice is read as it was unpacked: the quality settings change compact voices'
        // models only, and its engine reads its data folder (voice.info, units.bin, audio.opa...)
        if voice.isPremium { return source(of: voice).appendingPathComponent("data") }
        if voice.bundled && quality == VoiceQuality() { return source(of: voice) }
        let out = paths.builtVoices.appendingPathComponent(voice.name)
        if VoiceWriter.isCurrent(output: out, quality: quality, packVersion: voice.version) { return out }
        guard write else { return voice.bundled ? source(of: voice) : nil }
        // one writer per voice; voices are written side by side (`prepareAll`)
        let writing = writeLock(for: voice.name)
        writing.lock()
        defer { writing.unlock() }
        if VoiceWriter.isCurrent(output: out, quality: quality, packVersion: voice.version) { return out }
        do {
            let pack = voice.bundled ? Self.bundledAsPack(source(of: voice)) : source(of: voice)
            let leftOut = try VoiceWriter.write(pack: pack, output: out, quality: quality, packVersion: voice.version)
            // 2.22: a damaged patch is left out instead of corrupting the voice
            for name in leftOut { Diagnostics.error(.voices, "voice \(Diagnostics.voice(voice.name)): \(name) is damaged and was left out") }
            paths.unprotect(out, recursive: true)
            return out
        } catch {
            // a bundled voice can always speak from the bundle, as it was trained
            return voice.bundled ? source(of: voice) : nil
        }
    }

    /// A bundled voice keeps its base model as 24000/voice.data (not duplicated in variants);
    /// this presents it to VoiceWriter in a voice pack's layout through a folder of links.
    static func bundledAsPack(_ dir: URL) -> URL {
        let fm = FileManager.default
        let tmp = FasihPaths.shared.caches.appendingPathComponent("bundled-" + dir.lastPathComponent)
        try? fm.removeItem(at: tmp)
        try? fm.createDirectory(at: tmp.appendingPathComponent("data/24000"), withIntermediateDirectories: true)
        try? fm.createDirectory(at: tmp.appendingPathComponent("variants"), withIntermediateDirectories: true)
        try? fm.createSymbolicLink(at: tmp.appendingPathComponent("data/voice.info"), withDestinationURL: dir.appendingPathComponent("voice.info"))
        try? fm.createSymbolicLink(at: tmp.appendingPathComponent("data/24000/bpf.txt"), withDestinationURL: dir.appendingPathComponent("24000/bpf.txt"))
        try? fm.createSymbolicLink(at: tmp.appendingPathComponent("variants/base.data"), withDestinationURL: dir.appendingPathComponent("24000/voice.data"))
        if let files = try? fm.contentsOfDirectory(at: dir.appendingPathComponent("variants"), includingPropertiesForKeys: nil) {
            for f in files {
                try? fm.createSymbolicLink(at: tmp.appendingPathComponent("variants/" + f.lastPathComponent), withDestinationURL: f)
            }
        }
        return tmp
    }

    /// Writes every voice for these settings, side by side: tens of milliseconds, a little
    /// more when Breathiness, Sharpening or Consonant Repair changed.
    public func prepareAll(quality: VoiceQuality) {
        let voices = allVoices.filter { !$0.isPremium }
        DispatchQueue.concurrentPerform(iterations: voices.count) { i in
            _ = engineFolder(for: voices[i], quality: quality)
        }
    }

    /// Whether any voice can take Sharpening (its patch built in): the setting is shown only then.
    public var hasSharpening: Bool {
        allVoices.contains { !$0.isPremium && VoiceWriter.hasSharpening(pack: source(of: $0)) }
    }

    /// The languages Fasih bundles, as the add-on's build_release.sh lays them out (Fasih 2.1): British English
    /// for British voices, and the bilingual Arabic + English language of bilingual voices.
    public static let bundledLanguages = ["Arabic", "English", "French", "EnglishGB", "ArabicEnglish"]

    /// The languages Fasih has: the bundled ones, then those of the installed language packs (Fasih 2.2: German,
    /// Norwegian, Turkish).
    public static var languages: [String] { bundledLanguages + LanguagePacks.installedLanguages }

    /// Every language a Fasih voice may be in: the bundled ones, and those Fasih downloads as language packs (a voice of
    /// such a language is installed with its pack).
    public static let voiceLanguages = bundledLanguages + LanguagePacks.names

    /// The language packs the engine is given: those of the installed voices' languages, when they are installed. A
    /// pack no voice uses is left out: it would take memory for nothing, and its language could take the place of one
    /// of RHVoice's (`isShadowed`).
    public var languagePacksInUse: [String] {
        let used = Set(installedPacks.compactMap { LanguagePacks.language(of: $0) })
        return LanguagePacks.names.filter { used.contains($0) && LanguagePacks.isInstalled($0) }
    }

    /// The languages of the installed Fasih voices that Fasih reads with a language pack, lowercased: RHVoice's voices
    /// of these languages give way to Fasih's (`isShadowed`). Fasih 2.23: also while the pack itself is missing, so a
    /// Fasih Turkish voice is never read with RHVoice's Turkish, nor RHVoice's with Fasih's.
    var shadowingLanguages: Set<String> {
        Set(installedPacks.compactMap { LanguagePacks.language(of: $0)?.lowercased() })
    }

    /// Whether a catalogue voice is left out of the engine because a Fasih voice of a language with the same name is
    /// installed (`shadowingLanguages`). RHVoice's own catalogue has a Turkish (1.8: Ahmet, Emel...), and so does Fasih
    /// 2.2, with other phones: the engine keeps one language per name (the one of the highest version, RHVoice's), so
    /// the two cannot be read at once, and the voices of one would speak with the other's phones. While a Fasih voice of
    /// that language is installed, Fasih's language is the one given (once its pack is installed), and RHVoice's voices
    /// of that name are left out, as Fasih's own English, Arabic and French take the place of RHVoice's; once no Fasih
    /// voice needs it, they speak again. Names are compared in any case.
    public func isShadowed(_ voice: CatalogVoiceInfo) -> Bool {
        Self.isShadowed(voice, by: shadowingLanguages)
    }

    static func isShadowed(_ voice: CatalogVoiceInfo, by languages: Set<String>) -> Bool {
        languages.contains(voice.languageName.lowercased()) || languages.contains(voice.languageID.lowercased())
    }

    /// The catalogue voices the engine is given (`isShadowed`).
    public var availableCatalogVoices: [CatalogVoiceInfo] {
        let shadowed = shadowingLanguages
        return installedCatalogVoices.filter { !Self.isShadowed($0, by: shadowed) }
    }

    /// Whether the engine can speak a Fasih voice: a voice of a language Fasih reads with a language pack needs the
    /// pack (installed with it; a voice whose pack could not be installed is not offered to the system).
    public func isAvailable(_ voice: FasihVoice) -> Bool {
        guard let language = LanguagePacks.language(for: voice.language) else { return true }
        return LanguagePacks.isInstalled(language)
    }

    /// The languages given to RHVoice for Fasih's voices: the bundled ones, then the language packs in use (an engine
    /// for one voice of its own, as Voice Networks' comparison makes).
    public func languagePaths() -> [String] {
        Self.bundledLanguages.map { paths.data.appendingPathComponent("languages/" + $0).path }
            + languagePacksInUse.compactMap { LanguagePacks.dataFolder(for: $0)?.path }
    }

    /// The folders given to RHVoice: languages, then voices.
    public func resourcePaths(quality: VoiceQuality, write: Bool = true) -> [String] {
        var out: [String] = []
        for lang in Self.bundledLanguages {
            out.append(paths.data.appendingPathComponent("languages/" + lang).path)
        }
        // Fasih 2.2's language packs, for the voices of their languages
        out += languagePacksInUse.compactMap { LanguagePacks.dataFolder(for: $0)?.path }
        let shadowed = shadowingLanguages
        let languageCount = out.count
        for v in allVoices {
            if let f = engineFolder(for: v, quality: quality, write: write) { out.append(f.path) }
        }
        // RHVoice catalogue voices each come with their language; a language is given once
        // (the newest copy), and English keeps Fasih's own (with its larger lexicon)
        var languages: [String: (version: [Int], path: String)] = [:]
        for c in installedCatalogVoices where !Self.isShadowed(c, by: shadowed) {
            let d = paths.catalogVoices.appendingPathComponent("\(c.languageID)-\(c.voiceID)")
            out.append(d.appendingPathComponent("data").path)
            guard !["english", "arabic", "french"].contains(c.languageID.lowercased()) else { continue }
            let v = c.languageVersion.split(separator: ".").map { Int($0) ?? 0 }
            if let have = languages[c.languageID], !have.version.lexicographicallyPrecedes(v) { continue }
            languages[c.languageID] = (v, d.appendingPathComponent("langdata").path)
        }
        out.insert(contentsOf: languages.values.map(\.path).sorted(), at: languageCount)
        return out
    }

    /// Changes whenever the engine must be created again (voices installed or removed,
    /// quality settings changed).
    public func generation(quality: VoiceQuality) -> String {
        // a premium voice's units.map, when the app writes it, makes the engine load the voice again from it
        let packs = installedPacks.map { p in
            "\(p.id)@\(p.version)" + (p.isPremium ? ":" + unitMapStamp(of: p) : "")
        }.joined(separator: ",")
        let cat = installedCatalogVoices.map { "\($0.languageID)-\($0.voiceID)@\($0.version)" }.joined(separator: ",")
        // 2.2: a language pack installed, updated or deleted
        let languages = LanguagePacks.installed.map { "\($0.id)@\($0.version)" }.joined(separator: ",")
        return quality.stamp + "|" + packs + "|" + cat + "|" + languages
    }
}
