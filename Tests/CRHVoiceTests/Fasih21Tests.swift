import CRHVoice
import Darwin
import Foundation
import XCTest

/// What Fasih 2.1 changed in the engine and its languages: question intonation (rhvoice-question-intonation.patch
/// and lang/Arabic/pitch-mod.dt), the bilingual Arabic + English language (rhvoice-bilingual.patch and
/// lang/ArabicEnglish), and British English (lang_en_gb/EnglishGB). Needs a Fasih checkout, as CRHVoiceTests.
final class Fasih21Tests: XCTestCase {
    override func setUp() {
        super.setUp()
        unsetenv("RHVOICE_DATA_PATH"); unsetenv("RHVOICE_CONFIG_PATH")
    }

    /// A release layout, with `change` applied before it is made read-only.
    private func layout(_ change: (DataLayout) throws -> Void = { _ in }) throws -> DataLayout {
        let l: DataLayout
        do { l = try DataLayout() } catch { throw XCTSkip("Fasih's data not found at \(Paths.fasih.path) (set FASIH_REPO)") }
        try DataLayout.setReadOnly(l.data, false)
        try change(l)
        try DataLayout.setReadOnly(l.data)
        return l
    }

    private func speak(_ engine: Engine, _ text: String, voice: String) throws -> [Int16] {
        let r = engine.speak(text, voice: voice)
        XCTAssertEqual(r.ok, 1, "RHVoice_speak")
        XCTAssertGreaterThan(Audio.rms(r.capture.samples), 300, "silent")
        return r.capture.samples
    }

    /// A question rises at its end (pitch-mod.dt, applied to voices without a pitch key around each utterance's
    /// own mean pitch); a statement is spoken exactly as without the file.
    func testQuestionIntonation() throws {
        let with = try layout()
        defer { with.remove() }
        let without = try layout { l in
            try FileManager.default.removeItem(at: l.languages.appendingPathComponent("Arabic/pitch-mod.dt"))
        }
        defer { without.remove() }
        let a = try XCTUnwrap(Engine(dataPath: with.data.path, configPath: with.config.path))
        let b = try XCTUnwrap(Engine(dataPath: without.data.path, configPath: without.config.path))
        // as the text pipeline hands them to the engine (؟ becomes ?)
        let question = "هَلْ أَنْتَ بِخَيْرٍ?", statement = "أَنَا بِخَيْرٍ وَٱلْحَمْدُ لِلَّهِ."
        for voice in ["Aseel", "Riad"] {
            let q1 = try speak(a, question, voice: voice), q2 = try speak(b, question, voice: voice)
            XCTAssertTrue(q1 != q2, "\(voice): the question's pitch is edited")
            XCTAssertTrue(try speak(a, statement, voice: voice) == speak(b, statement, voice: voice),
                          "\(voice): a statement is unchanged")
            try Audio.writeWAV(q1, sampleRate: 24000, to: Paths.wav.appendingPathComponent("question_\(voice).wav"))
        }
    }

    /// After 3.0 (bed14c8): an exclamation has its own tune, and the English voices a question's and an exclamation's, from
    /// one file for the three languages; a statement is spoken exactly as without it. (Bdl, a voice with a pitch key, is
    /// edited around it.)
    func testExclamationAndEnglishIntonation() throws {
        let file = { (l: String) in try Data(contentsOf: Paths.appLanguages.appendingPathComponent("\(l)/pitch-mod.dt")) }
        XCTAssertEqual(try file("Arabic"), try file("English"))
        XCTAssertEqual(try file("Arabic"), try file("ArabicEnglish"))
        let with = try DataLayout(languages: Paths.appLanguages)
        defer { with.remove() }
        let without = try DataLayout(languages: Paths.appLanguages)
        defer { without.remove() }
        try DataLayout.setReadOnly(without.data, false)
        for l in ["Arabic", "English"] {
            try FileManager.default.removeItem(at: without.languages.appendingPathComponent("\(l)/pitch-mod.dt"))
        }
        try DataLayout.setReadOnly(without.data)
        let a = try XCTUnwrap(Engine(dataPath: with.data.path, configPath: with.config.path))
        let b = try XCTUnwrap(Engine(dataPath: without.data.path, configPath: without.config.path))
        let arabic = ("مَا أَجْمَلَ هَذَا ٱلْمَكَانَ!", "أَنَا بِخَيْرٍ وَٱلْحَمْدُ لِلَّهِ.")
        for (voice, edited, plain) in [("Aseel", [arabic.0], arabic.1), ("Riad", [arabic.0], arabic.1),
                                       ("Bdl", ["What a beautiful place!", "Are you coming with us?"], "The meeting is tomorrow.")] {
            for text in edited {
                let one = try speak(a, text, voice: voice)
                XCTAssertTrue(one != (try speak(b, text, voice: voice)), "\(voice): \(text)")
                try Audio.writeWAV(one, sampleRate: 24000, to: Paths.wav.appendingPathComponent("intonation_\(voice)_\(text.hasSuffix("?") ? "question" : "exclamation").wav"))
            }
            XCTAssertTrue(try speak(a, plain, voice: voice) == speak(b, plain, voice: voice), "\(voice): a statement is unchanged")
        }
    }

    /// The bilingual language loads and reads Latin words with its English dictionary in one voice, without
    /// hanging or going silent. No bilingual voice is published yet: a voice of the language is made from
    /// Aseel's files (its English is not meant to sound right, only to be read).
    func testBilingualLanguage() throws {
        let l = try layout { l in
            let v = l.voices.appendingPathComponent("Bilingual")
            try DataLayout.copyFasihVoice(Paths.fasih.appendingPathComponent("voices/Aseel"), to: v)
            try DataLayout.setParam(v.appendingPathComponent("voice.info"), "name", "Bilingual")
            try DataLayout.setParam(v.appendingPathComponent("voice.info"), "language", "ArabicEnglish")
        }
        defer { l.remove() }
        let e = try XCTUnwrap(Engine(dataPath: l.data.path, configPath: l.config.path))
        let v = try XCTUnwrap(e.voices.first { $0.name == "Bilingual" })
        XCTAssertEqual(v.language, "ar")
        XCTAssertEqual(v.country, "EN")
        let start = Date()
        let r = e.speak("ٱلْحَاسُوبُ فِي ٱلْ English يَعْنِي Computer، وَNVDA قَارِئُ شَاشَةٍ.", voice: "Bilingual")
        XCTAssertEqual(r.ok, 1)
        XCTAssertLessThan(Date().timeIntervalSince(start), 10, "no hang")
        XCTAssertGreaterThan(Audio.rms(r.capture.samples), 300, "silent")
        XCTAssertGreaterThanOrEqual(r.capture.wordStarts, 7, "Latin words are read as words")
        try Audio.writeWAV(r.capture.samples, sampleRate: r.capture.sampleRate,
                           to: Paths.wav.appendingPathComponent("bilingual_language.wav"))
    }

    /// British English loads and gives its voices the language en-GB.
    func testBritishEnglishLanguage() throws {
        let l = try layout { l in
            let v = l.voices.appendingPathComponent("BdlGB")
            try FileManager.default.copyItem(at: l.voices.appendingPathComponent("Bdl"), to: v)
            try DataLayout.setParam(v.appendingPathComponent("voice.info"), "name", "BdlGB")
            try DataLayout.setParam(v.appendingPathComponent("voice.info"), "language", "EnglishGB")
        }
        defer { l.remove() }
        let e = try XCTUnwrap(Engine(dataPath: l.data.path, configPath: l.config.path))
        let v = try XCTUnwrap(e.voices.first { $0.name == "BdlGB" })
        XCTAssertEqual(v.language, "en")
        XCTAssertEqual(v.country, "GB")
        let r = e.speak("London, schedule and car, the British way.", voice: "BdlGB")
        XCTAssertEqual(r.ok, 1)
        XCTAssertGreaterThan(Audio.rms(r.capture.samples), 300, "silent")
    }
}

/// The memory the engine takes with Fasih 2.1's languages (French's dictionary grew from 31 to 75 MB, English's
/// from 2 to 14 MB): what the speech extension's limit depends on. Prints the footprint as each language is used.
final class Fasih21MemoryTests: XCTestCase {
    func testFootprintByLanguage() throws {
        unsetenv("RHVOICE_DATA_PATH"); unsetenv("RHVOICE_CONFIG_PATH")
        let l: DataLayout
        do { l = try DataLayout() } catch { throw XCTSkip("Fasih's data not found at \(Paths.fasih.path) (set FASIH_REPO)") }
        defer { l.remove() }
        var report = [String]()
        var t = Date()
        func note(_ what: String) {
            report.append(String(format: "%@ %.0f MB %.0f ms", what, PremiumVoiceTests.footprintMB(), Date().timeIntervalSince(t) * 1000))
            t = Date()
        }
        note("before")
        let e = try XCTUnwrap(Engine(dataPath: l.data.path, configPath: l.config.path))
        note("engine")
        _ = e.speak("مَرْحَبًا بِكُمْ.", voice: "Aseel"); note("arabic")
        _ = e.speak("Hello, this is English.", voice: "Bdl"); note("english")
        _ = e.speak("Bonjour, ceci est du français.", voice: "Elise"); note("french")
        print("[memory] " + report.joined(separator: ", "))
    }
}

/// A fingerprint of the audio for many sentences in every bundled language, written to FASIH_DIGEST_OUT: run before
/// and after an engine change that must not change the sound (fasih-apple-compact-fst.patch), and compare the files.
final class EngineDigestTests: XCTestCase {
    static let texts: [(voice: String, text: String)] = [
        ("Aseel", "السَّلَامُ عَلَيْكُمْ وَرَحْمَةُ ٱللَّهِ وَبَرَكَاتُهُ."),
        ("Aseel", "ذَهَبَ ٱلْوَلَدُ إِلَى ٱلْمَدْرَسَةِ فِي ٱلصَّبَاحِ ٱلْبَاكِرِ، وَكَانَ ٱلْجَوُّ جَمِيلًا."),
        ("Riad", "هَلْ قَرَأْتَ ٱلْكِتَابَ ٱلَّذِي أَعْطَيْتُكَ إِيَّاهُ أَمْسِ?"),
        ("Bdl", "Hello world. This is a test of the English lexicon: rhythm, schedule, colonel, Worcestershire, quinoa."),
        ("Bdl", "GitHub, readme, hotkey, emoji, NVDA, iPhone, Khaled, Haytham and Aseel read the release notes."),
        ("Bdl", "Supercalifragilisticexpialidocious xylophone zephyr, and words nobody knows: blorptastic frumious."),
        ("Elise", "Bonjour, je m'appelle Élise. Le week-end, je lis des podcasts sur YouTube et Google."),
        ("Elise", "Ils président la séance, les poules couvent, nous portions six livres pendant dix jours."),
        ("Elise", "Inférence, authentiquement, anticonstitutionnellement, et des mots inventés comme brouflard."),
        ("Bilingual", "ٱلْحَاسُوبُ فِي ٱلْ English يَعْنِي Computer، وَNVDA قَارِئُ شَاشَةٍ."),
        ("BdlGB", "London, schedule, car, tomato and aluminium, the British way."),
        // Fasih 2.21 and 2.22: hamzat al-wasl after two prefix letters, and weekday names
        ("Aseel", "وَبِٱلْكِتَابِ، فَبِٱللَّهِ، وَكَٱلْبَيْتِ، وَالِدٌ وَبَالِغٌ."),
        ("Bdl", "Open Monday to Friday, closed on Saturdays and Sundays."),
        ("Bilingual", "ٱلْمَوْعِدُ يَوْمَ Wednesday أَوْ Thursday."),
        // Fasih 2.23: Qur'anic spellings, the wasl alif after the article's lam, li- and a doubled lam before the article,
        // a sukun on a long vowel's letter, al-ilah, and the name of God (tallahi, allahumma at a pause)
        ("Aseel", "مُوسَىٰ وَٱلصَّلَوٰةُ وَٱلزَّكَوٰةُ، فِى ٱلَّذِى هِىَ لِلنَّبِىِّ، وَٱلرِّبَوٰا."),
        ("Aseel", "الِاسْتِخْدَامُ لِذَلِكَ لِّلنَّاسِ وَلِلرَّسُولِ، يَقُوْلُ فِيْهِ الْإِلَهُ."),
        ("Aseel", "تَاللَّهِ، اللَّهُمَّ."),
    ]

    /// The data with the voices the texts use: a bilingual voice (Aseel's model, language ArabicEnglish) and a
    /// British one (Bdl's, language EnglishGB). `languages`: as DataLayout's.
    static func layout(languages: URL? = nil) throws -> DataLayout {
        let l = try DataLayout(languages: languages)
        try DataLayout.setReadOnly(l.data, false)
        let bi = l.voices.appendingPathComponent("Bilingual")
        try DataLayout.copyFasihVoice(Paths.fasih.appendingPathComponent("voices/Aseel"), to: bi)
        try DataLayout.setParam(bi.appendingPathComponent("voice.info"), "name", "Bilingual")
        try DataLayout.setParam(bi.appendingPathComponent("voice.info"), "language", "ArabicEnglish")
        let gb = l.voices.appendingPathComponent("BdlGB")
        try FileManager.default.copyItem(at: l.voices.appendingPathComponent("Bdl"), to: gb)
        try DataLayout.setParam(gb.appendingPathComponent("voice.info"), "name", "BdlGB")
        try DataLayout.setParam(gb.appendingPathComponent("voice.info"), "language", "EnglishGB")
        try DataLayout.setReadOnly(l.data)
        return l
    }

    func testDigests() throws {
        guard let out = ProcessInfo.processInfo.environment["FASIH_DIGEST_OUT"] else { throw XCTSkip("set FASIH_DIGEST_OUT") }
        unsetenv("RHVOICE_DATA_PATH"); unsetenv("RHVOICE_CONFIG_PATH")
        let l = try Self.layout()
        defer { l.remove() }
        let e = try XCTUnwrap(Engine(dataPath: l.data.path, configPath: l.config.path))
        var lines = [String]()
        for (voice, text) in Self.texts {
            let r = e.speak(text, voice: voice)
            XCTAssertEqual(r.ok, 1)
            var h: UInt64 = 1469598103934665603   // FNV-1a over the samples
            for s in r.capture.samples { h = (h ^ UInt64(UInt16(bitPattern: s))) &* 1099511628211 }
            lines.append("\(voice)\t\(r.capture.samples.count)\t\(String(h, radix: 16))\t\(text)")
        }
        try (lines.joined(separator: "\n") + "\n").write(toFile: out, atomically: true, encoding: .utf8)
        print(String(format: "[digest] %d texts, footprint %.0f MB", lines.count, PremiumVoiceTests.footprintMB()))
    }
}

/// The app's languages, their FSTs converted by Tools/resources/fst_map.cpp and mapped by the engine (fst.cpp's
/// load_mapped), speak sample for sample as Fasih's own files read the usual way, and take no memory of the
/// process's own: the English and French dictionaries of 2.1 then fit in the iOS speech extension's limit beside
/// a premium voice.
final class MappedFSTTests: XCTestCase {
    func testSameSpeechAsFasihFiles() throws {
        unsetenv("RHVOICE_DATA_PATH"); unsetenv("RHVOICE_CONFIG_PATH")
        guard FileManager.default.fileExists(atPath: Paths.appLanguages.appendingPathComponent("French/g2p.fst").path) else {
            throw XCTSkip("no Resources/FasihData (Tools/resources/prepare_resources.sh)")
        }
        let head = try FileHandle(forReadingFrom: Paths.appLanguages.appendingPathComponent("French/g2p.fst")).read(upToCount: 8)
        XCTAssertEqual(head.map { String(decoding: $0, as: UTF8.self) }, "FASIHFST", "the app's FSTs are converted")
        let files = try EngineDigestTests.layout(), mapped = try EngineDigestTests.layout(languages: Paths.appLanguages)
        defer { files.remove(); mapped.remove() }
        let a = try XCTUnwrap(Engine(dataPath: files.data.path, configPath: files.config.path))
        let b = try XCTUnwrap(Engine(dataPath: mapped.data.path, configPath: mapped.config.path))
        for (voice, text) in EngineDigestTests.texts {
            let x = a.speak(text, voice: voice), y = b.speak(text, voice: voice)
            XCTAssertEqual(x.ok, 1); XCTAssertEqual(y.ok, 1)
            XCTAssertFalse(x.capture.samples.isEmpty, "\(voice): \(text)")
            XCTAssertEqual(x.capture.samples, y.capture.samples, "\(voice): \(text)")
        }
    }

    /// The footprint as each language is first used, with the app's languages (compare Fasih21MemoryTests).
    func testFootprintByLanguage() throws {
        unsetenv("RHVOICE_DATA_PATH"); unsetenv("RHVOICE_CONFIG_PATH")
        guard FileManager.default.fileExists(atPath: Paths.appLanguages.path) else { throw XCTSkip("no Resources/FasihData") }
        let l = try DataLayout(languages: Paths.appLanguages)
        defer { l.remove() }
        var report = [String]()
        var t = Date()
        func note(_ what: String) {
            report.append(String(format: "%@ %.0f MB %.0f ms", what, PremiumVoiceTests.footprintMB(), Date().timeIntervalSince(t) * 1000))
            t = Date()
        }
        note("before")
        let e = try XCTUnwrap(Engine(dataPath: l.data.path, configPath: l.config.path))
        note("engine")
        _ = e.speak("مَرْحَبًا بِكُمْ.", voice: "Aseel"); note("arabic")
        _ = e.speak("Hello, this is English.", voice: "Bdl"); note("english")
        _ = e.speak("Bonjour, ceci est du français.", voice: "Elise"); note("french")
        print("[memory, mapped] " + report.joined(separator: ", "))
    }
}
