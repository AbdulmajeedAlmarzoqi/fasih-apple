import FasihNeural
import Foundation

/// Installs a neural item the app downloaded: its files as they are, or taken out of the zip that holds them (Khaled, 3.0).
/// `NeuralStore.install` then checks each file against its pinned SHA-256, prepares the models and puts the item in place.
public enum NeuralInstaller {
    /// `downloaded`: the local copies of `item.downloads`, in their order. Call it off the main thread.
    public static func install(_ item: NeuralItem, from downloaded: [URL], into store: NeuralStore) throws {
        guard let archive = item.archive else { return try store.install(item, from: downloaded) }
        guard let zip = downloaded.first, downloaded.count == 1 else { throw NeuralError.missingFile(item.id) }
        let digest = try NeuralStore.sha256(of: zip)
        guard digest == archive.sha256 else {
            throw NeuralError.checksumMismatch(file: archive.name, expected: archive.sha256, actual: digest)
        }
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("fasih-neural-unpacked-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        let opened = try ZipArchive(url: zip)
        // only the files listed are taken, each by its whole name and of its listed size
        let files = try item.files.map { file -> URL in
            guard let entry = opened.entries.first(where: { $0.path == file.name }), Int64(entry.size) == file.size else {
                throw NeuralError.missingFile(file.name)
            }
            let target = folder.appendingPathComponent(file.name)
            try opened.extract(entry, to: target)
            return target
        }
        try store.install(item, from: files)
    }
}
