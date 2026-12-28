import AVFAudio
import FasihEngine
import FasihNeural
import FasihPhonon
import Foundation

/// The voices Fasih offers to the system (VoiceOver, Spoken Content, AVSpeechSynthesizer): every
/// voice the user has, each filed under its own language, as Apple's voices are. The Arabic
/// voices are Arabic voices, Bdl and Evan English ones, Elise a French one, and a voice from
/// RHVoice's catalogue is one of its language, so VoiceOver offers each in its rotor for its
/// language.
///
/// Who reads a passage in another language is then the user's choice, through VoiceOver's
/// Detect Languages setting, as Apple intends (`primaryLanguages`: "the system may switch voices
/// to speak a phrase that contains other languages. Changing voices depends on user preferences").
/// With it on, VoiceOver gives each language to the voice chosen for it in the rotor (Apple's or
/// Fasih's). With it off, the whole text comes to the voice speaking, and Fasih reads the other
/// languages inside the same utterance with its secondary voice, as in NVDA (a bilingual voice
/// reads English itself).
public enum SystemVoices {
    /// Voice identifiers. The system puts the extension's bundle identifier before them,
    /// so they are matched by suffix.
    public static let prefix = "com.abdulmajeedalmarzoqi.fasih.voice."
    /// After `prefix`, for a voice of RHVoice's catalogue: its language and voice ids follow.
    static let catalogPrefix = "rhvoice."
    /// After `prefix`, for a neural voice (2.2): its model and speaker follow ("neural.mixer128.0").
    static let neuralPrefix = "neural."
    public static func identifier(for voice: TinyVoice) -> String {
        prefix + "tinyvoca." + voice.model.key + "." + voice.speaker.id
    }

    /// The model and name follow ("phonon.ar.Bilal").
    static let phononPrefix = "phonon."

    public static func identifier(for voice: FasihVoice) -> String { prefix + voice.id }
    public static func identifier(for voice: CatalogVoiceInfo) -> String { prefix + catalogPrefix + voice.key }
    public static func identifier(for voice: NeuralVoiceInfo) -> String {
        prefix + neuralPrefix + voice.model.id + "." + String(voice.speaker)
    }
    public static func identifier(for voice: PhononVoiceInfo) -> String { prefix + phononPrefix + voice.model + "." + voice.name }

    /// The engine's name for the voice an identifier from a request stands for (Aseel, Bdl,
    /// a catalogue voice's name), or nil for an identifier that is not one of the user's voices.
    public static func engineVoice(forIdentifier identifier: String) -> String? {
        guard let r = identifier.range(of: prefix, options: .backwards) else { return nil }
        let id = String(identifier[r.upperBound...])
        let library = VoiceLibrary.shared
        if id.hasPrefix(neuralPrefix) {
            // "neural.mixer128.0" -> "neural:mixer128:0", when it is installed (and can speak here)
            let rest = id.dropFirst(neuralPrefix.count)
            guard let dot = rest.lastIndex(of: "."), let speaker = Int(rest[rest.index(after: dot)...]) else { return nil }
            let voice = NeuralVoiceInfo.id(model: String(rest[..<dot]), speaker: speaker)
            let host = NeuralHost.shared
            if host.voice(voice) == nil { host.refresh() }   // installed a moment ago
            return host.voice(voice)?.id
        }
        if id.hasPrefix("tinyvoca.") {
            return TinyHost.shared.voices.first { Self.identifier(for: $0) == prefix + id }?.id
        }
        if id.hasPrefix(phononPrefix) {
            // "phonon.ar.Bilal" -> "phonon:ar:Bilal", when it is installed and compiled
            let rest = id.dropFirst(phononPrefix.count)
            guard let dot = rest.firstIndex(of: ".") else { return nil }
            let voice = PhononVoiceInfo.id(model: String(rest[..<dot]), name: String(rest[rest.index(after: dot)...]))
            let host = PhononHost.shared
            if host.voice(voice) == nil { host.refresh() }   // installed a moment ago
            return host.voice(voice)?.id
        }
        if id.hasPrefix(catalogPrefix) {
            let key = id.dropFirst(catalogPrefix.count)
            return library.availableCatalogVoices.first { $0.key == key }?.voiceName
        }
        return library.allVoices.first { $0.id == id && library.isAvailable($0) }?.name
    }

    /// The language Fasih's Arabic voices are filed under: Arabic (World), as Apple's own Arabic
    /// voices are (Maged, Laila, Mariam, Tarik).
    static let arabicPrimary = "ar-001"

    /// Arabic in every variety the system may ask for, read without switching voice.
    static let arabic = ["ar-001", "ar", "ar-SA", "ar-AE", "ar-EG", "ar-JO", "ar-KW", "ar-LB", "ar-MA", "ar-QA",
                         "ar-SY", "ar-IQ", "ar-BH", "ar-OM", "ar-YE", "ar-DZ", "ar-TN", "ar-LY", "ar-SD", "ar-PS"]

    /// English and French in the varieties the system may ask for: one English (or French) voice
    /// reads them all, as Apple's do.
    static let english = ["en", "en-US", "en-GB", "en-AU", "en-CA", "en-IE", "en-IN", "en-NZ", "en-ZA", "en-001"]
    static let french = ["fr", "fr-FR", "fr-CA", "fr-BE", "fr-CH"]
    /// Fasih 2.2's German and Norwegian: German in its countries; Norwegian is filed under Bokmål (nb-NO), as Apple's
    /// Norwegian voices are, and reads text marked no or nn too, as the add-on reads them with a Bokmål voice.
    static let german = ["de", "de-DE", "de-AT", "de-CH", "de-LI", "de-LU"]
    static let norwegian = ["nb", "nb-NO", "no", "no-NO", "nn", "nn-NO"]

    /// A voice's languages as the system takes them: the one it is filed under (`primaryLanguages`),
    /// and those it reads without the system switching voice (`supportedLanguages`): its own
    /// language in every variety, and no other. A language a voice listed besides its own would be
    /// one VoiceOver never switched away from, whatever Detect Languages says, so a bilingual voice
    /// lists Arabic alone too: English goes to the English rotor voice with Detect Languages on,
    /// and stays with the bilingual voice, which reads it itself, with it off.
    static func languages(code: String, region: String?) -> (primary: String, supported: [String]) {
        switch code {
        case "ar":
            return (arabicPrimary, arabic)
        case "en":
            let p = "en-" + (region ?? "US")
            return (p, english.contains(p) ? english : [p] + english)
        case "fr":
            let p = "fr-" + (region ?? "FR")
            return (p, french.contains(p) ? french : [p] + french)
        case "de":
            let p = "de-" + (region ?? "DE")
            return (p, german.contains(p) ? german : [p] + german)
        case "nb", "no", "nn":
            return ("nb-NO", norwegian)
        default:
            // the region the language is most used in when the voice does not say ("ru" → ru-RU, "pt" → pt-BR)
            let r = region ?? Locale.Language(identifier: code).maximalIdentifier
                .split(separator: "-").last.map(String.init).flatMap { $0.count == 2 || $0.count == 3 ? $0 : nil }
            let p = r.map { "\(code)-\($0)" } ?? code
            return (p, p == code ? [code] : [p, code])
        }
    }

    /// The voices offered to the system: Fasih's Arabic voices first, then its voices in other
    /// languages, then the voices of RHVoice's catalogue.
    public static func providerVoices() -> [AVSpeechSynthesisProviderVoice] {
        let ar = Locale.preferredLanguages.first?.hasPrefix("ar") ?? false
        let library = VoiceLibrary.shared
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        // 2.2: a voice whose language pack is missing cannot speak, and RHVoice's voices of a language an installed Fasih
        // voice has the name of are left out (VoiceLibrary.isShadowed)
        let fasih = (library.arabicVoices + library.allVoices.filter { !$0.isArabic }).filter(library.isAvailable)
        var out = fasih.map { v in
            let name = ar ? "\(v.nameArabic) (فصيح)" : "\(v.name) (Fasih)"
            let (primary, supported) = languages(code: v.language, region: library.region(of: v))
            let p = AVSpeechSynthesisProviderVoice(name: name, identifier: identifier(for: v), primaryLanguages: [primary],
                                                   supportedLanguages: supported)
            p.gender = v.isFemale ? .female : .male
            p.version = v.version ?? version
            p.voiceSize = Int64(library.size(of: v))
            return p
        }
        out += neuralVoices(arabicNames: ar, version: version)
        out += phononVoices(arabicNames: ar, version: version)
        TinyHost.shared.refresh()
        for v in TinyHost.shared.voices {
            let region = v.model.language == "pt-br" ? "BR" : v.model.language == "pt" ? "PT" : nil
            let (primary, supported) = languages(code: v.language, region: region)
            let label = v.model.label(v.speaker, language: ar ? "ar" : String((Locale.preferredLanguages.first ?? "en").prefix(2)))
            let name = label + (ar ? " Tiny-voca (فصيح)" : " Tiny-voca (Fasih)")
            let p = AVSpeechSynthesisProviderVoice(name: name, identifier: identifier(for: v),
                                                   primaryLanguages: [primary], supportedLanguages: supported)
            p.gender = v.speaker.gender == "M" ? .male : v.speaker.gender == "F" ? .female : .unspecified
            p.version = version
            p.voiceSize = v.model.size
            out.append(p)
        }
        for c in library.availableCatalogVoices {
            guard let code = c.languageCode else { continue }
            let info = library.voiceInfo(of: c)
            let (primary, supported) = languages(code: code, region: VoiceLibrary.region(fromCountry: info["country"]))
            let p = AVSpeechSynthesisProviderVoice(name: ar ? "\(c.voiceName) (فصيح)" : "\(c.voiceName) (Fasih)",
                                                   identifier: identifier(for: c), primaryLanguages: [primary],
                                                   supportedLanguages: supported)
            switch info["gender"]?.lowercased() {
            case "female": p.gender = .female
            case "male": p.gender = .male
            default: break
            }
            p.version = c.version
            p.voiceSize = Int64(library.size(of: c))
            out.append(p)
        }
        return out
    }

    /// The neural voices (2.2), each under its language: Arabic ones as Arabic voices, English ones as American English
    /// voices (their model is LJ Speech's).
    static func neuralVoices(arabicNames: Bool, version: String) -> [AVSpeechSynthesisProviderVoice] {
        let host = NeuralHost.shared
        // the system asks again right after the app installs or deletes one: the voices as they are now
        host.refresh()
        let vocoder = host.store.vocoder(preferring: SettingsStore.shared.current.neuralVocoder)
        let vocoderSize = vocoder.map { host.store.diskSize(of: $0) } ?? 0
        return host.voices.map { v in
            // a product's name stays as it is, a person's is written in Arabic ("خالد العصبي (فصيح)")
            let name = arabicNames ? "\(v.model.isOneVoice ? v.nameArabic : v.name) العصبي (فصيح)" : "\(v.name) Neural (Fasih)"
            let (primary, supported) = languages(code: v.language == "ar" ? "ar" : "en", region: v.language == "ar" ? nil : "US")
            let p = AVSpeechSynthesisProviderVoice(name: name, identifier: identifier(for: v), primaryLanguages: [primary],
                                                   supportedLanguages: supported)
            switch v.model.gender {
            case "female": p.gender = .female
            case "male": p.gender = .male
            default: break
            }
            p.version = version
            p.voiceSize = host.store.diskSize(of: v.model) + vocoderSize
            return p
        }
    }
}

/// The Phonon voices (2.23), each under its language: the Arabic ones as Arabic voices (Fasih voices), the others as
/// voices of their language, as the English neural voices are offered ("Bilal Phonon (Fasih)", "Giulia Phonon
/// (Fasih)"). Only those installed and compiled; none on an Intel Mac.
extension SystemVoices {
    static func phononVoices(arabicNames: Bool, version: String) -> [AVSpeechSynthesisProviderVoice] {
        let host = PhononHost.shared
        host.refresh()
        var sizes: [String: Int64] = [:]
        return host.voices.map { v in
            let name = arabicNames ? "\(v.nameArabic) Phonon (فصيح)" : "\(v.name) Phonon (Fasih)"
            let (primary, supported) = languages(code: v.language, region: v.region)
            let p = AVSpeechSynthesisProviderVoice(name: name, identifier: identifier(for: v), primaryLanguages: [primary],
                                                   supportedLanguages: supported)
            switch v.gender {
            case "female": p.gender = .female
            case "male": p.gender = .male
            default: break
            }
            p.version = version
            if sizes[v.model] == nil { sizes[v.model] = host.store.diskSize(ofModel: v.model) }
            p.voiceSize = sizes[v.model] ?? 0
            return p
        }
    }
}

extension VoiceLibrary {
    /// Bytes on disk for a voice (its model and patches).
    func size(of voice: FasihVoice) -> Int { Self.size(of: source(of: voice)) }

    /// Bytes on disk for a catalogue voice (its data and its language's).
    func size(of voice: CatalogVoiceInfo) -> Int { Self.size(of: paths.catalogVoices.appendingPathComponent(voice.key)) }

    static func size(of dir: URL) -> Int {
        guard let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total = 0
        for case let u as URL in e {
            total += (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        }
        return total
    }

    /// The fields of a voice's `voice.info`.
    func voiceInfo(of voice: FasihVoice) -> [String: String] {
        let file = voice.bundled ? source(of: voice).appendingPathComponent("voice.info")
                                 : source(of: voice).appendingPathComponent("data/voice.info")
        return (try? String(contentsOf: file, encoding: .utf8)).map(VoicePackFile.voiceInfo) ?? [:]
    }

    func voiceInfo(of voice: CatalogVoiceInfo) -> [String: String] {
        let file = paths.catalogVoices.appendingPathComponent(voice.key).appendingPathComponent("data/voice.info")
        return (try? String(contentsOf: file, encoding: .utf8)).map(VoicePackFile.voiceInfo) ?? [:]
    }

    /// The region of a Fasih voice's language, when it has one: GB for British English (Arthur,
    /// whose language is EnglishGB), or the country its voice.info names.
    func region(of voice: FasihVoice) -> String? {
        let info = voiceInfo(of: voice)
        if info["language"]?.lowercased() == "englishgb" { return "GB" }
        return Self.region(fromCountry: info["country"])
    }

    /// RHVoice's `country` of a voice.info ("US", "GB-GBR", "USA"), as a two-letter region.
    static func region(fromCountry country: String?) -> String? {
        guard let c = country?.uppercased(), c.count >= 2 else { return nil }
        if c.count == 2 { return c }
        if c.count == 6 { return String(c.prefix(2)) }
        // ISO 3166 alpha-3, as RHVoice may give it alone
        if c.count == 3 { return Self.alpha3.first { $0.value == c }?.key }
        return nil
    }

    /// Alpha-3 codes of the regions RHVoice's voices name.
    static let alpha3 = ["US": "USA", "GB": "GBR", "RU": "RUS", "UA": "UKR", "BR": "BRA", "PT": "PRT", "PL": "POL",
                         "CZ": "CZE", "SK": "SVK", "KG": "KGZ", "MK": "MKD", "GE": "GEO", "AL": "ALB", "UZ": "UZB",
                         "VN": "VNM", "ZA": "ZAF", "AZ": "AZE", "RS": "SRB", "FR": "FRA", "CA": "CAN", "AU": "AUS",
                         "IE": "IRL", "IN": "IND", "NZ": "NZL", "BY": "BLR", "KZ": "KAZ", "TR": "TUR", "DE": "DEU",
                         "ES": "ESP", "IT": "ITA", "NL": "NLD", "SE": "SWE", "FI": "FIN", "HU": "HUN", "RO": "ROU",
                         "BG": "BGR", "HR": "HRV", "SI": "SVN", "BA": "BIH", "ME": "MNE", "EE": "EST", "LV": "LVA",
                         "LT": "LTU", "AM": "ARM", "TJ": "TJK", "TM": "TKM", "MN": "MNG", "BW": "BWA"]
}

extension CatalogVoiceInfo {
    /// The folder name and the key of its download.
    public var key: String { "\(languageID)-\(voiceID)" }
    /// The language's ISO 639-1 code, from its English name.
    public var languageCode: String? { VoiceLibrary.code(forLanguageName: languageName) }
}
