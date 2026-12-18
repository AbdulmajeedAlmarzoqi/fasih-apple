import FasihPhonon
import Foundation
import XCTest

/// Phonon models for the tests that speak: opt-in, as they are downloads (about 130 MB each) and run Core ML.
/// FASIH_PHONON_BUNDLE: an Arabic Core ML bundle (Gradium's export, with bundle.json); FASIH_PHONON_BUNDLES: a folder
/// of bundles (each in a folder of its own, at most two levels down), every language. They are cloned (APFS: no copy)
/// into a temporary store, each under its key (`PhononStore.key(forBundle:)`), and compiled there for the CPU once: the
/// folders given are never written. A `voices.jsonl` beside the bundles (Gradium's catalogue) gives the voices'
/// languages and genders, as the app saves them.
enum Bundles {
    nonisolated(unsafe) private static var made: PhononStore?
    nonisolated(unsafe) private static var compiled: Set<String> = []

    static func sources() -> [URL] {
        let env = ProcessInfo.processInfo.environment
        var out: [URL] = []
        if let one = env["FASIH_PHONON_BUNDLE"], !one.isEmpty { out.append(URL(fileURLWithPath: one)) }
        if let dir = env["FASIH_PHONON_BUNDLES"], !dir.isEmpty {
            let fm = FileManager.default
            let base = URL(fileURLWithPath: dir)
            for a in (try? fm.contentsOfDirectory(atPath: base.path)) ?? [] {
                let u = base.appendingPathComponent(a)
                if fm.fileExists(atPath: u.appendingPathComponent("bundle.json").path) { out.append(u); continue }
                for b in (try? fm.contentsOfDirectory(atPath: u.path)) ?? [] {
                    let v = u.appendingPathComponent(b)
                    if fm.fileExists(atPath: v.appendingPathComponent("bundle.json").path) { out.append(v) }
                }
            }
        }
        return out
    }

    /// The store holding every bundle given; skips the test when none is.
    static func store() throws -> PhononStore {
        if let made { return made }
        let sources = sources()
        guard !sources.isEmpty else { throw XCTSkip("FASIH_PHONON_BUNDLE or FASIH_PHONON_BUNDLES is not set") }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-phonon-\(getpid())")
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = PhononStore(folder: dir)
        var catalog: [String: PhononVoiceDetails] = [:]
        for src in sources {
            guard let key = PhononStore.key(forBundle: src), !FileManager.default.fileExists(atPath: store.directory(ofModel: key).path)
            else { continue }
            try FileManager.default.copyItem(at: src, to: store.directory(ofModel: key))
            for c in [src.deletingLastPathComponent().appendingPathComponent("voices.jsonl"),
                      src.appendingPathComponent("voices.jsonl")] {
                if let data = try? Data(contentsOf: c) { catalog.merge(PhononStore.details(fromCatalog: data)) { a, _ in a } }
            }
        }
        if !catalog.isEmpty { store.saveDetails(catalog) }
        made = store
        atexit { Bundles.cleanUp() }
        return store
    }

    /// The store with `key`'s model compiled (for the CPU, as the app would); skips the test when it is not given.
    static func store(compiling key: String) throws -> PhononStore {
        let s = try store()
        guard s.installedModels().contains(where: { $0.key == key }) else { throw XCTSkip("no \(key) bundle given") }
        if !compiled.contains(key) {
            try s.compile(model: key)
            compiled.insert(key)
        }
        return s
    }

    static func cleanUp() {
        if let made { try? FileManager.default.removeItem(at: made.folder) }
        made = nil
        compiled = []
    }
}
