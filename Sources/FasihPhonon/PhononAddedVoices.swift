import Foundation

/// A voice the user added to a model from a file of their own (upstream 3.0's "Add voice file"): a voice of Gradium's
/// catalogue, or one designed or cloned in Gradium Studio.
public struct PhononAddedVoice: Codable, Hashable, Sendable {
    /// The model it was added to (its key).
    public let model: String
    /// Its name, as `PhononVoiceName.clean` leaves it: the voice's name in the model, and its files'.
    public let name: String
    /// The language it reads, one of its model's.
    public let language: String
    public let added: Date

    public init(model: String, name: String, language: String, added: Date) {
        self.model = model
        self.name = name
        self.language = language
        self.added = added
    }

    public var id: String { PhononVoiceInfo.id(model: model, name: name) }
}

/// The names of the voices a user adds.
public enum PhononVoiceName {
    /// The longest name: its file's name, decomposed, stays under the 255 bytes a file system takes.
    public static let maxLength = 60
    static let maxBytes = 200

    /// A name as upstream cleans a voice file's (onAddVoice): letters, digits, "_", "-" and spaces, with the marks that
    /// belong to letters (the harakat, the vowel signs of Hindi, which upstream's `\w` drops); nothing else, so it is
    /// safe as a file's name and inside a voice's id. "" and the model's own default voice's names become "Voice".
    /// Composed (NFC), as bundle.json writes names.
    public static func clean(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        var afterLetter = false
        for s in text.precomposedStringWithCanonicalMapping.unicodeScalars {
            switch s.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
                 .decimalNumber, .letterNumber, .otherNumber:
                scalars.append(s)
                afterLetter = true
            case .nonspacingMark, .spacingMark:
                if afterLetter { scalars.append(s) }
            default:
                afterLetter = false
                if s == " " || s == "-" || s == "_" { scalars.append(s) }
            }
        }
        var name = String(scalars).split(separator: " ").joined(separator: " ")
        while name.count > maxLength || name.decomposedStringWithCanonicalMapping.utf8.count > maxBytes { name.removeLast() }
        name = name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty || isDefault(name) ? "Voice" : name
    }

    /// The names Gradium gives a model's own unnamed voice, which is never offered.
    static func isDefault(_ name: String) -> Bool { ["default", "default-voice"].contains(name.lowercased()) }

    /// Whether two names are the same to a person, and to a file system that ignores case: without regard to case, to the
    /// width of letters, or to how accents are written (composed or not).
    public static func same(_ a: String, _ b: String) -> Bool { key(a) == key(b) }

    static func key(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .widthInsensitive], locale: nil).precomposedStringWithCanonicalMapping
    }
}

/// The voices the user added to the models, kept outside the models' folders, which an update replaces whole: in `.added`,
/// the voices' files as the user gave them (`.added/<model>/<name>.safetensors`) and their list (`voices.json`: model,
/// name, language, date). The voice a model speaks with is made from that file, for that model, in the model's own
/// `voices/` folder, where Gradium's core finds a voice by its file's name (FasihPhononImport, the app only).
///
/// The folder's name has no "-": `PhononInstaller.removeUnfinished` removes the hidden ones that do.
extension PhononStore {
    public var addedFolder: URL { folder.appendingPathComponent(".added", isDirectory: true) }
    public var addedListURL: URL { addedFolder.appendingPathComponent("voices.json") }

    /// The file the user gave for a voice.
    public func originalFile(of voice: PhononAddedVoice) -> URL {
        addedFolder.appendingPathComponent(voice.model, isDirectory: true).appendingPathComponent(voice.name + ".safetensors")
    }

    /// The voice made from it, in its model.
    public func voiceFile(model: String, name: String) -> URL {
        Self.voiceFile(in: directory(ofModel: model), name: name)
    }

    public static func voiceFile(in modelFolder: URL, name: String) -> URL {
        modelFolder.appendingPathComponent("voices", isDirectory: true).appendingPathComponent(name + ".safetensors")
    }

    /// The voices the user added, whatever is installed now. Only those whose names are names the app gives (the list
    /// names files).
    public func addedVoices() -> [PhononAddedVoice] {
        guard let data = try? Data(contentsOf: addedListURL),
              let list = try? JSONDecoder().decode([PhononAddedVoice].self, from: data) else { return [] }
        var seen: Set<String> = []
        return list.filter { v in
            !v.model.isEmpty && v.model.unicodeScalars.allSatisfy { ("a"..."z").contains($0) }
                && PhononVoiceName.clean(v.name) == v.name
                && seen.insert(v.model + ":" + PhononVoiceName.key(v.name)).inserted
        }
    }

    public func addedVoices(ofModel key: String) -> [PhononAddedVoice] { addedVoices().filter { $0.model == key } }

    /// Writes the list (the app only; `write`: the App Group's unprotected write, as the speech extension reads it).
    public func saveAddedVoices(_ list: [PhononAddedVoice], write: (Data, URL) -> Void) throws {
        try FileManager.default.createDirectory(at: addedFolder, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        write(try enc.encode(list.sorted { ($0.model, $0.name) < ($1.model, $1.name) }), addedListURL)
    }

    /// Which voice file a voice speaks with now (its node, date and size): another once it was replaced, nil once it is gone.
    public func voiceMark(_ voice: PhononVoiceInfo) -> String? {
        let mark = Self.mark(voiceFile(model: voice.model, name: voice.name).path)
        return mark == "-" ? nil : mark
    }

    static func mark(_ path: String) -> String {
        var st = stat()
        guard stat(path, &st) == 0 else { return "-" }
        return "\(st.st_ino) \(st.st_mtimespec.tv_sec).\(st.st_mtimespec.tv_nsec) \(st.st_size)"
    }
}
