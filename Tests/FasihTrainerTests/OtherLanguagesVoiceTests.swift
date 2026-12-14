import FasihEngine
import FasihKit
@testable import FasihTrainer
import Foundation
import XCTest

/// End to end for Fasih 2.2's German, Norwegian and Turkish: a compact voice trained with the native trainer from
/// recordings, installed with its language pack as the app installs them, then speaking through the engine, with
/// numbers, dates and times read by its language's front end. Opt-in:
///   FASIH_TRAIN_LANG_CORPORA: a folder with de/, nb/ and tr/, each metadata.csv (`id|text`) and wavs/ (for example
///     recorded with macOS voices); FASIH_TRAIN_LANGS picks some of them ("de,tr"; all by default)
///   FASIH_LANGUAGE_PACKS: the published Fasih-language-{German,Norwegian,Turkish}.zip
///   FASIH_TRAIN_LANG_OUT: optional, a folder for the voice packs and what the voices said (WAV)
final class OtherLanguagesVoiceTests: XCTestCase {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    override class func setUp() {
        FasihPaths.overrideBundleData = repo.appendingPathComponent("Resources")
        FasihPaths.overrideSupport = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-lang-voices-\(UUID().uuidString)")
    }

    struct Case {
        let code: String
        let language: TrainingLanguage
        let name: String
        /// Text with numbers, dates and times, and what the voice is given for it.
        let text: String
        let said: String
    }

    static let cases = [
        Case(code: "de", language: .german, name: "Greta",
             text: "Am 3. Oktober 2026 um 14:30 Uhr kostet das Ticket 12,50 € und 21 Personen kommen.",
             said: "Am dritten Oktober zwei tausend sechs und zwanzig um vierzehn Uhr dreißig kostet das Ticket zwölf Euro fünfzig und ein und zwanzig Personen kommen."),
        Case(code: "nb", language: .norwegian, name: "Solveig",
             text: "Den 17.05.2026 kl. 14.30 koster billetten 1 250 kr, og 21 personer kommer.",
             said: "Den syttende mai to tusen og tjueseks klokka fjorten tretti koster billetten tusen to hundre og femti kroner, og tjueen personer kommer."),
        Case(code: "tr", language: .turkish, name: "Ayla",
             text: "21. yüzyılın 3. kitabı 12.10.2026 tarihinde saat 14:30'da 1.250 TL ile 2023'te basıldı.",
             said: "yirmi birinci yüzyılın üçüncü kitabı on iki Ekim iki bin yirmi altı tarihinde saat on dört otuz'da bin iki yüz elli lira ile iki bin yirmi üçte basıldı."),
    ]

    /// What VoiceStore.installUnpacked does with a voice from a file: unpacked beside the voices, its language from its
    /// voice.info, its model written for the quality settings.
    func install(_ c: VoicePackFile.Candidate) throws -> FasihVoice {
        let paths = FasihPaths.shared
        let dest = paths.packs.appendingPathComponent(c.pack.id)
        try? FileManager.default.removeItem(at: dest)
        try VoicePackFile.unpack(c, into: dest)
        var p = c.pack
        p.language = VoiceLibrary.languageCode(ofPackAt: dest) ?? p.language
        try JSONEncoder().encode(p).write(to: dest.appendingPathComponent("pack.json"))
        _ = VoiceLibrary.shared.engineFolder(for: p.voice, quality: VoiceQuality())
        return p.voice
    }

    func testTrainInstallAndSpeak() throws {
        let env = ProcessInfo.processInfo.environment
        guard let corpora = env["FASIH_TRAIN_LANG_CORPORA"], let packs = env["FASIH_LANGUAGE_PACKS"] else {
            throw XCTSkip("set FASIH_TRAIN_LANG_CORPORA and FASIH_LANGUAGE_PACKS")
        }
        let wanted = Set((env["FASIH_TRAIN_LANGS"] ?? "de,nb,tr").split(separator: ",").map(String.init))
        let out = env["FASIH_TRAIN_LANG_OUT"].map { URL(fileURLWithPath: $0) }
        if let out { try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true) }
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-lang-trainer-\(UUID().uuidString)", isDirectory: true)
        TrainingJob.overrideHome = home
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        let list = VoiceLibrary.shared.bundledPackList.voices.filter(\.isLanguagePack)

        for c in Self.cases where wanted.contains(c.code) {
            // the trainer refuses the language until its pack is installed
            LanguagePacks.remove(c.language.rawValue)
            XCTAssertThrowsError(try TrainingData.checkLanguage(c.language))
            let entry = try XCTUnwrap(list.first { LanguagePacks.language(of: $0) == c.language.rawValue })
            try LanguagePacks.install(entry, zip: URL(fileURLWithPath: packs).appendingPathComponent("Fasih-language-\(c.language.rawValue).zip"))

            // training, as the Mac app runs it
            let corpus = URL(fileURLWithPath: corpora).appendingPathComponent(c.code)
            let scan = try CorpusScan.scan([corpus], extractTo: TrainingJob.unpackFolder)
            var s = TrainingJob.Settings()
            s.name = c.name; s.nameAr = c.name; s.language = c.language; s.quality = .compact; s.gender = .female
            s.f0Min = 90; s.f0Max = 450; s.fasihVersion = "2.2"; s.author = "Tester"; s.license = "CC BY 4.0"
            s.sampleSource = TrainingJob.sampleText(c.language, name: c.name, nameAr: c.name)
            let rows = try Recordings.rows(scan, language: c.language, diacritize: false)
            let job = try TrainingJob.create(s, rows: rows, sources: [corpus])
            let start = Date()
            TrainingRun(job).run()
            let st = job.status
            XCTAssertEqual(st.state, .done, "\(c.code): \(st.error)")
            guard st.state == .done else { continue }
            print("\(c.code): trained in \(Int(Date().timeIntervalSince(start))) s, \(st.recordings) recordings, \(String(format: "%.2f", st.hours)) h, pack \(st.packSize / 1000) kB")
            XCTAssertTrue(FileManager.default.fileExists(atPath: job.sampleURL.path), "sample.wav")
            let pack = try XCTUnwrap(job.packURL)
            if let out {
                try? FileManager.default.removeItem(at: out.appendingPathComponent(pack.lastPathComponent))
                try FileManager.default.copyItem(at: pack, to: out.appendingPathComponent(pack.lastPathComponent))
                try? FileManager.default.removeItem(at: out.appendingPathComponent("\(c.name)-sample.wav"))
                try FileManager.default.copyItem(at: job.sampleURL, to: out.appendingPathComponent("\(c.name)-sample.wav"))
            }

            // installed as a voice from a file: its language from voice.info, its pack in use
            let candidate = try VoicePackFile.inspect(pack)
            XCTAssertEqual(candidate.languageName, c.language.rawValue)
            let voice = try install(candidate)
            XCTAssertEqual(voice.language, c.code)
            XCTAssertTrue(VoiceLibrary.shared.isAvailable(voice))
            XCTAssertEqual(VoiceLibrary.shared.languagePacksInUse.contains(c.language.rawValue), true)
            // offered to the system under its language
            let system = try XCTUnwrap(SystemVoices.providerVoices().first { $0.identifier == SystemVoices.identifier(for: voice) })
            XCTAssertEqual(system.primaryLanguages.first, c.code == "nb" ? "nb-NO" : c.code == "de" ? "de-DE" : "tr-TR")

            // speaking, through the engine, with the language's front end
            let engine = try XCTUnwrap(SynthesisHost.shared.currentEngine(settings: FasihSettings()))
            XCTAssertEqual(engine.language(of: c.name).map { String($0.prefix(2)) }, c.code)
            var messages: [String] = []
            SpeechEngine.messageObserver = { v, ssml in messages.append("\(v): \(ssml)") }
            defer { SpeechEngine.messageObserver = nil }
            let sink = Collect()
            engine.speak(SpeechSequence(text: c.text), primary: c.name, options: SpeakOptions(), sink: sink, cancel: CancelToken())
            XCTAssertTrue(messages.contains { $0.hasPrefix("\(c.name):") && $0.contains(c.said) }, "\(c.code): \(messages)")
            let seconds = Double(sink.samples.count) / 24000
            let rms = sqrt(sink.samples.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(max(1, sink.samples.count)))
            print("\(c.code): said \(String(format: "%.1f", seconds)) s, RMS \(Int(rms))")
            // about two words a second at least, and loud enough to be speech
            XCTAssertGreaterThan(seconds, Double(c.said.split(separator: " ").count) / 4, c.code)
            XCTAssertGreaterThan(rms, 300, c.code)
            if let out { try WAV.write(sink.samples, rate: 24000, to: out.appendingPathComponent("\(c.name)-numbers.wav")) }
        }
    }

    final class Collect: SpeechSink {
        var samples: [Int16] = []
        func write(_ s: [Int16]) { samples += s }
        func mark(_ name: String) {}
    }
}
