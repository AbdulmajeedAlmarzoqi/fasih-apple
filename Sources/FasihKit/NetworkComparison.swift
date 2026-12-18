import FasihEngine
import Foundation

/// Voice Networks' comparison: one sentence said by a premium voice with its network and without it, so the person
/// hears what the network changes.
///
/// Each is said offline, into memory, by an engine of its own that reads the voice through a folder of links to the
/// voice's files: one folder with the switch (`join.on`), one without. The voice's own folder and switch, and the
/// engines that speak for the app and for VoiceOver, are left as they are: the person's choice does not change, and
/// nothing they hear meanwhile changes either. The voice's unit table, recordings and network are mapped from the same
/// files (each engine keeps its own copy of the voice, as the engine knows a voice by its folder), so an engine takes a
/// few megabytes; they are made one after the other and let go at once.
public enum NetworkComparison {
    public enum Failure: Error, Equatable {
        /// The folder is not a premium voice's, or it has no network to compare.
        case noNetwork
        /// The engine could not be started, or said nothing.
        case voiceUnavailable
    }

    /// The sentence compared, in the voice's language: many different sounds in a row, so the joins can be heard.
    public static func sentence(language: String) -> String {
        switch language.prefix(2) {
        case "ar": "خَرَجْنَا فِي الصَّبَاحِ الْبَاكِرِ نَمْشِي عَلَى شَاطِئِ الْبَحْرِ، وَكَانَ النَّسِيمُ عَلِيلًا."
        case "fr": "Ce matin, nous avons marché au bord de la mer, et le vent était doux."
        case "de": "Heute Morgen sind wir am Meer entlanggegangen, und der Wind war mild."
        case "nb", "no": "I morges gikk vi langs havet, og vinden var mild."
        case "tr": "Bu sabah deniz kenarında yürüdük ve rüzgâr çok hafifti."
        default: "This morning we walked along the shore, and the breeze was gentle."
        }
    }

    /// Presents the voice's data folder in two folders of links inside `folder` (made again each time): `with` has the
    /// network's switch on, `without` has none. The voice's own files are only linked to, never changed.
    public static func makeViews(of data: URL, in folder: URL) throws -> (with: URL, without: URL) {
        let fm = FileManager.default
        let with = folder.appendingPathComponent("with", isDirectory: true)
        let without = folder.appendingPathComponent("without", isDirectory: true)
        try? fm.removeItem(at: folder)
        for view in [with, without] {
            try fm.createDirectory(at: view, withIntermediateDirectories: true)
            for name in try fm.contentsOfDirectory(atPath: data.path) where !Self.leftOut(name) {
                try fm.createSymbolicLink(at: view.appendingPathComponent(name), withDestinationURL: data.appendingPathComponent(name))
            }
        }
        try JoinNetwork.setEnabled(true, in: with)
        return (with, without)
    }

    /// The switch (each view sets its own), files being written, and the system's.
    private static func leftOut(_ name: String) -> Bool {
        name == JoinNetwork.switchName || name.hasSuffix(".part") || name.hasSuffix(".tmp") || name.hasSuffix(".icloud")
            || name.hasPrefix(".")
    }

    /// The sentence said by the premium voice whose data folder is `data`, with its network and without it, with the
    /// app's own speech settings (rate, pitch, volume, reading). Blocks for a second or two: call it off the main thread.
    public static func render(data: URL, text: String, settings: FasihSettings, cancel: CancelToken = CancelToken(),
                              workFolder: URL? = nil) throws -> (with: [Int16], without: [Int16]) {
        guard JoinNetwork.isPresent(in: data),
              let info = try? String(contentsOf: data.appendingPathComponent("voice.info"), encoding: .utf8),
              let name = VoicePackFile.voiceInfo(info)["name"], !name.isEmpty else { throw Failure.noNetwork }
        let folder = workFolder ?? FasihPaths.shared.caches.appendingPathComponent("Network Comparison", isDirectory: true)
            .appendingPathComponent(data.deletingLastPathComponent().lastPathComponent, isDirectory: true)
        let views = try makeViews(of: data, in: folder)
        defer { try? FileManager.default.removeItem(at: folder) }
        let languages = VoiceLibrary.shared.languagePaths()
        let pipeline = SynthesisHost.shared.textPipeline()
        var options = settings.speakOptions(forSystem: false)
        options.secondaryVoice = nil
        func say(_ view: URL) throws -> [Int16] {
            guard let engine = SpeechEngine(dataPath: FasihPaths.shared.engineData.path, resourcePaths: languages + [view.path],
                                            pipeline: pipeline),
                  engine.voices.contains(where: { $0.name == name }) else { throw Failure.voiceUnavailable }
            var o = options
            o.arabicVoice = engine.isArabicVoice(name) ? name : nil
            let sink = Collect()
            engine.speak(SpeechSequence(text: text), primary: name, options: o, sink: sink, cancel: cancel)
            return sink.samples
        }
        let with = try say(views.with)
        guard !cancel.isCancelled else { return ([], []) }
        let without = try say(views.without)
        guard !cancel.isCancelled else { return ([], []) }
        guard !with.isEmpty, !without.isEmpty else { throw Failure.voiceUnavailable }
        return (with, without)
    }

    private final class Collect: SpeechSink {
        var samples: [Int16] = []
        func write(_ s: [Int16]) { samples += s }
        func mark(_ name: String) {}
    }
}
