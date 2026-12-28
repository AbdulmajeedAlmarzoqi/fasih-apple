import FasihNeural
import FasihPhonon
import Foundation

/// What the app's Voice Details shows of a voice, and what a voice's row says of it: which facts apply to each kind of
/// voice (from its pack, RHVoice's catalogue, the neural catalogue or the Phonon catalogue), and a premium voice's network
/// in brief. These are
/// the facts only; the app says them in the interface's language.
public enum VoiceDetails {
    public enum Kind: Equatable, Sendable {
        /// A statistical voice (Fasih's own, or one from a file).
        case compact
        /// Real recordings joined unit by unit: it can learn a voice network.
        case premium
        /// One of Fasih 2.2's neural voices (a speaker of a downloaded model).
        case neural
        /// A voice of RHVoice's catalogue (other languages).
        case rhvoice
        /// One of Fasih 2.23's Phonon voices (a voice of a downloaded Phonon model).
        case phonon
        case tiny
    }

    /// Where the voice came from.
    public enum Source: Equatable, Sendable {
        /// With Fasih itself.
        case included
        /// Fasih's Voice Store.
        case voiceStore
        /// A voice pack installed from a file (or trained on a Mac).
        case file
        /// RHVoice's catalogue.
        case rhvoice
        /// Fasih's neural voices, downloaded from their authors' repositories.
        case neural
        /// Gradium's Phonon voices.
        case gradium
        case huggingFace
        /// The user: a Phonon voice they added from a file of their own.
        case user
    }

    public enum License: Equatable, Sendable {
        /// As the voice pack says it (fasih-voice.json).
        case stated(String)
        /// Not for commercial use: the neural models, with their licences.
        case noncommercial([NeuralLicense])
    }

    /// A row of the Information section, in the order shown.
    public enum Row: Equatable, Sendable {
        /// On this device, in bytes.
        case size(Int64)
        case version(String)
        /// A neural voice's model ("MixerTTS").
        case model(NeuralItem)
        /// A Phonon voice's model, by its own name ("Phonon 40m"), not the languages it reads: the voice's is said already.
        case phononModel(name: String)
        case tinyModel(name: String)
        case source(Source)
        case author(String)
        case license(License)
        /// When the user added the voice.
        case added(Date)
        /// The licence of the model a voice of the user's speaks with, which is not the voice's own.
        case modelLicense(String)
    }

    public struct Facts: Equatable, Sendable {
        public var kind: Kind
        /// An Arabic voice that also reads English (Fasih 2.1's ArabicEnglish).
        public var bilingual: Bool
        /// The language's code ("ar", "en", "de").
        public var language: String
        /// "male" or "female"; nil when not known (RHVoice's and the neural voices, and Gradium's character voices).
        public var gender: String?
        public var rows: [Row]
        /// Only premium voices learn a network: the Voice Network section.
        public var hasVoiceNetwork: Bool { kind == .premium }
        /// A downloaded voice can be deleted (one that came with the app cannot; a neural voice goes with its model).
        public var isDeletable: Bool
    }

    // MARK: - each kind of voice

    /// A Fasih voice: one that came with the app (`pack` nil), or one installed from a voice pack, with what the pack
    /// says of itself (`meta`: fasih-voice.json's author and license). `size`: its folder's, when known.
    public static func facts(voice: FasihVoice, pack: VoicePack?, bilingual: Bool, meta: [String: String] = [:],
                             size: Int64?) -> Facts {
        var rows: [Row] = []
        if let size { rows.append(.size(size)) }
        if let pack {
            if !pack.version.isEmpty { rows.append(.version(pack.version)) }
            rows.append(.source(pack.dataUrl.isEmpty ? .file : .voiceStore))
            if let author = nonEmpty(pack.author) ?? nonEmpty(meta["author"]) { rows.append(.author(author)) }
            if let license = nonEmpty(meta["license"]) { rows.append(.license(.stated(license))) }
        } else {
            if let version = nonEmpty(voice.version) { rows.append(.version(version)) }
            rows.append(.source(.included))
        }
        return Facts(kind: voice.isPremium ? .premium : .compact, bilingual: bilingual, language: voice.language,
                     gender: voice.gender, rows: rows, isDeletable: pack != nil)
    }

    /// A neural voice: a speaker of its model, which takes `size` on this device for all its speakers.
    public static func facts(neural voice: NeuralVoiceInfo, size: Int64?) -> Facts {
        var rows: [Row] = []
        if let size { rows.append(.size(size)) }
        rows.append(.model(voice.model))
        rows.append(.source(.neural))
        if let author = nonEmpty(voice.model.author) { rows.append(.author(author)) }
        if !voice.model.licenses.isEmpty { rows.append(.license(.noncommercial(voice.model.licenses))) }
        return Facts(kind: .neural, bilingual: false, language: voice.language, gender: voice.model.gender, rows: rows,
                     isDeletable: false)
    }

    /// The downloaded model is shared by all its speakers and is deleted as a unit in the store.
    public static func facts(tiny voice: TinyVoice) -> Facts {
        let model = voice.model
        var rows: [Row] = [.size(model.size), .tinyModel(name: model.displayTitle), .source(.huggingFace), .author(model.author)]
        if let license = nonEmpty(model.license) { rows.append(.modelLicense(license)) }
        return Facts(kind: .tiny, bilingual: model.bilingual, language: voice.language, gender: voice.gender,
                     rows: rows, isDeletable: false)
    }

    /// A Phonon voice: a voice of its model, which takes `size` on this device for all its voices. Its licence is its
    /// model's (CC BY-NC 4.0: not for commercial use); its gender is Gradium's catalogue's (none for a character voice).
    /// A voice the user added from a file is theirs: `size` is its own, no licence is claimed for it but its model's, which
    /// it speaks with, and it is deleted on its own.
    public static func facts(phonon voice: PhononVoiceInfo, size: Int64?) -> Facts {
        var rows: [Row] = []
        if let size { rows.append(.size(size)) }
        rows.append(.phononModel(name: PhononCatalog.model(voice.model)?.name ?? "Phonon"))
        if let added = voice.added {
            rows += [.source(.user), .added(added), .modelLicense(PhononCatalog.licenseName)]
            return Facts(kind: .phonon, bilingual: false, language: voice.language, gender: nil, rows: rows, isDeletable: true)
        }
        rows.append(.source(.gradium))
        rows.append(.license(.stated(PhononCatalog.licenseName)))
        return Facts(kind: .phonon, bilingual: false, language: voice.language, gender: voice.gender, rows: rows,
                     isDeletable: false)
    }

    /// A voice of RHVoice's catalogue, with its language's code when known.
    public static func facts(catalog voice: CatalogVoiceInfo, language: String, size: Int64?) -> Facts {
        var rows: [Row] = []
        if let size { rows.append(.size(size)) }
        if !voice.version.isEmpty { rows.append(.version(voice.version)) }
        rows.append(.source(.rhvoice))
        return Facts(kind: .rhvoice, bilingual: false, language: language, gender: nil, rows: rows, isDeletable: true)
    }

    // MARK: - files

    /// What a voice pack says of itself (its fasih-voice.json beside data/): its text fields.
    public static func meta(ofPack folder: URL) -> [String: String] {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("fasih-voice.json")),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        var out: [String: String] = [:]
        for (k, v) in json {
            if let s = v as? String { out[k] = s } else if let n = v as? NSNumber { out[k] = n.stringValue }
        }
        return out
    }

    /// What a folder takes on disk: its files' allocated sizes (links not followed). Reads the folder: call it off the
    /// main thread.
    public static func size(of folder: URL) -> Int64 {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isRegularFileKey]
        guard let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) else { return 0 }
        var total: Int64 = 0
        for case let u as URL in e {
            guard let v = try? u.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
            total += Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
        }
        return total
    }

    /// What one file takes on disk (0 when it is not there).
    public static func size(ofFile url: URL) -> Int64 {
        let v = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey])
        return Int64(v?.totalFileAllocatedSize ?? v?.fileAllocatedSize ?? 0)
    }

    private static func nonEmpty(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }

    // MARK: - a voice's row

    /// A premium voice's network in brief, for its row.
    public enum NetworkBadge: Equatable, Sendable {
        /// Learned and switched on.
        case on
        /// Learning, this far (0...100).
        case learning(percent: Int)
        /// Switched on, but learned by an earlier Fasih (or for other recordings): not used until it learns again.
        case outOfDate
    }

    /// Nothing is said of a network that is off or not learned: the row stays short. One that is on but out of date is
    /// said, as the voice no longer uses it.
    public static func networkBadge(_ status: JoinNetwork.Status, enabled: Bool) -> NetworkBadge? {
        switch status {
        case .learning(let f): .learning(percent: Int((min(1, max(0, f)) * 100).rounded(.down)))
        case .learned: enabled ? .on : nil
        case .outdated: enabled ? .outOfDate : nil
        case .notLearned, .notBetter, .failed: nil
        }
    }

    /// The parts of a Fasih voice's row under its name, in order ("Arabic · Male · Premium · Network On").
    public enum Tag: Equatable, Sendable {
        case language(String)
        case gender(String)
        case premium
        case network(NetworkBadge)
        case included
    }

    /// `language`: whether the row names the voice's language (in a list of several languages).
    public static func rowTags(voice: FasihVoice, language: Bool, network: NetworkBadge?) -> [Tag] {
        var tags: [Tag] = []
        if language { tags.append(.language(voice.language)) }
        tags.append(.gender(voice.gender))
        if voice.isPremium {
            tags.append(.premium)
            if let network { tags.append(.network(network)) }
        }
        if voice.bundled { tags.append(.included) }
        return tags
    }
}

extension TinyVoice {
    /// A model need not specify the gender of every speaker.
    public var gender: String? {
        switch speaker.gender?.uppercased() {
        case "M": "male"
        case "F": "female"
        default: nil
        }
    }
}
