import Foundation

/// What voices a file holds, however it came: shared from a messaging app, opened from Files or Finder, or chosen in the
/// app. It is told from the file's bytes, not its name, which messaging apps and people change: a voice pack or an NVDA
/// add-on (a ZIP archive with a voice.info), a Phonon voice (safetensors), an archive of several voices, or an archive
/// someone made around voice files to send them.
public enum VoiceFileContents {
    public enum Voice: Equatable, Sendable {
        /// A voice of Fasih's kinds, at this `voice.info` of the archive (nil: none was found; `VoicePackFile.inspect`
        /// says what is wrong with it).
        case pack(URL, voiceInfo: String?)
        /// A Phonon voice (`PhononVoiceFile`, which reads and checks it).
        case phonon(URL)
    }

    public enum Problem: Error, Equatable, Sendable {
        /// Nothing Fasih knows.
        case notAVoice
    }

    enum Kind { case zip, safetensors }

    /// The most voices taken from one file.
    static let mostVoices = 50
    /// A Phonon voice is a quarter of a megabyte; a larger file is a model, not a voice (`PhononVoiceFile.maxFileSize`).
    static let largestPhononVoice = 16 << 20
    /// A premium voice is at most some 300 MB.
    static let largestPack = 1 << 30

    /// The file's kind by its first bytes: an archive's signature, or a safetensors header (its length, little-endian,
    /// within the file, then JSON).
    static func kind(of file: URL) -> Kind? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 9), head.count >= 4 else { return nil }
        let bytes = [UInt8](head)
        if bytes.starts(with: [0x50, 0x4B, 0x03, 0x04]) || bytes.starts(with: [0x50, 0x4B, 0x05, 0x06]) { return .zip }
        guard bytes.count == 9, bytes[8] == UInt8(ascii: "{"), let size = try? handle.seekToEnd() else { return nil }
        let length = bytes[0..<8].enumerated().reduce(UInt64(0)) { $0 | UInt64($1.element) << (8 * UInt64($1.offset)) }
        return length >= 2 && size >= 8 && length <= size - 8 ? .safetensors : nil
    }

    /// The voices in `file`. What is unpacked to be read goes into `workspace` (the caller's, to delete when done).
    public static func voices(in file: URL, workspace: URL) throws -> [Voice] {
        try voices(in: file, workspace: workspace, depth: 0)
    }

    private static func voices(in file: URL, workspace: URL, depth: Int) throws -> [Voice] {
        switch kind(of: file) {
        case .safetensors:
            return [.phonon(file)]
        case .zip:
            // damaged (a download cut short): the pack's inspection says it
            guard let zip = try? ZipArchive(url: file) else { return [.pack(file, voiceInfo: nil)] }
            let infos = VoicePackFile.voiceInfoPaths(in: zip.entries.map(\.path))
            if !infos.isEmpty { return infos.prefix(mostVoices).map { .pack(file, voiceInfo: $0) } }
            // an archive around voice files: they are taken out of it, and an archive in it is looked into once
            guard depth < 2 else { return [] }
            var found: [Voice] = []
            for entry in zip.entries where found.count < mostVoices && isVoiceFile(entry) {
                guard let name = ZipArchive.safeComponents(of: entry.path)?.last else { continue }
                // each in a folder of its own: its name is the voice's, and two may have the same
                let folder = workspace.appendingPathComponent(UUID().uuidString)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let copy = folder.appendingPathComponent(name)
                try zip.extract(entry, to: copy)
                found += try voices(in: copy, workspace: workspace, depth: depth + 1).filter {
                    if case .pack(_, nil) = $0 { false } else { true }
                }
            }
            return found.isEmpty && depth == 0 ? [.pack(file, voiceInfo: nil)] : Array(found.prefix(mostVoices))
        case nil:
            // its name says what it was meant to be: what is wrong with it is said as that kind's
            switch file.pathExtension.lowercased() {
            case "zip", "nvda-addon": return [.pack(file, voiceInfo: nil)]
            case "safetensors": return [.phonon(file)]
            default: throw Problem.notAVoice
            }
        }
    }

    /// Whether an archive's entry can be a voice file: by its name, its size, and not one of the files a Mac adds.
    private static func isVoiceFile(_ entry: ZipArchive.Entry) -> Bool {
        guard !entry.isDirectory, !entry.path.hasPrefix("__MACOSX/"),
              let name = entry.path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last, !name.hasPrefix(".") else { return false }
        switch (String(name) as NSString).pathExtension.lowercased() {
        case "safetensors": return entry.size <= largestPhononVoice
        case "zip", "nvda-addon": return entry.size <= largestPack
        default: return false
        }
    }
}
