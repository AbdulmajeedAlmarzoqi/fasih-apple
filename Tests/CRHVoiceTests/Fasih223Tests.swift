import CRHVoice
import Darwin
import Foundation
import XCTest

/// What Fasih 2.23 changed in the engine and its Arabic language: the grammar of lang/Arabic's g2p (dff3c90: Qur'anic
/// spellings, the wasl alif after the article's lam, li- before a dagger-alif word, the article after a doubled lam, a
/// sukun on a long vowel's letter, al-ilah, tallahi, allahumma at a pause, glides), with the languages the app carries
/// (their FSTs mapped) and with Fasih's own files (FASIH_REPO at 2.23 or later); the premium voices' name of God
/// (34274c1), its lam and long a only from the voice's own recordings of it; and the English dictionary carried once.
final class Fasih223Tests: XCTestCase {
    override func setUp() {
        super.setUp()
        unsetenv("RHVOICE_DATA_PATH"); unsetenv("RHVOICE_CONFIG_PATH")
    }

    /// Each word and its phones, as upstream's tests/fst.py reads them from lang/Arabic/g2p.fst at 2.23 (the 2.22 reading
    /// in the comment).
    static let g2pCases: [(String, String)] = [
        ("مُوسَىٰ", "m uu s aa"),                          // m uu s aa aa
        ("أَدْرَىٰكَ", "Q a d r aa k a"),                   // Q a d r aa aa k a
        ("الصَّلَوٰةُ", "Q a S S a l aa t u"),               // ... l a w aa t u
        ("الزَّكَوٰةَ", "Q a z z a k aa t a"),
        ("الْحَيَوٰةُ", "Q a l H a y aa t u"),
        ("الرِّبَوٰا", "Q a r r i b aa"),                    // ... b a w aa aa
        ("فِى", "f ii"),                                  // f i aa
        ("ٱلَّذِى", "l l a dh ii"),
        ("هِىَ", "h i y a"),                              // h i aa a
        ("ٱلنَّبِىِّ", "n n a b i y y i"),
        ("يُحْىِ", "y u H y i"),
        ("الِاسْتِخْدَامُ", "Q a l i s t i x d aa m u"),     // Q a l i aa s t ...
        ("بِالِاجْتِمَاعِ", "b i l i j t i m aa E i"),
        ("لِاتِّحَادِ", "l i t t i H aa d i"),
        ("لِذَلِكَ", "l i dh aa l i k a"),                  // l i dh a l i k a
        ("لِهَذَا", "l i h aa dh aa"),
        ("لِّلنَّاسِ", "l l i n n aa s i"),                  // l l i l n n aa s i
        ("وَلِلرَّسُولِ", "w a l i r r a s uu l i"),          // w a l i l r r ...
        ("يَقُوْلُ", "y a q uu l u"),                        // y a q u w l u
        ("فِيْهِ", "f ii h i"),                              // f i y h i
        ("الْإِلَهُ", "Q a l Q i l aa h u"),                  // ... l a h u
        ("تَاللَّهِ", "t a l l aa h i"),                      // t aa l l l aa h i
        ("اللَّهُمّ", "Q a l l aa h u m m"),                  // Q a l l a h u m m
        ("اللَّهُمَّ", "Q a l l aa h u m m a"),
        ("سِيَاسَةٌ", "s i y aa s a t u n"),                 // s ii aa s a t u n
        ("يُوَافِقُ", "y u w aa f i q u"),                   // y uu aa f i q u
        ("سُورِيَا", "s uu r i y aa"),                       // s uu r ii aa
        // as before
        ("وَالِدٌ", "w aa l i d u n"), ("وَالْكِتَابُ", "w a l k i t aa b u"), ("مُوسَى", "m uu s aa"), ("ٱللَّهِ", "l l aa h i"),
    ]

    func layouts() throws -> [(String, DataLayout)] {
        do {
            return [("app", try EngineDigestTests.layout(languages: Paths.appLanguages)), ("Fasih", try EngineDigestTests.layout())]
        } catch { throw XCTSkip("Fasih's data not found at \(Paths.fasih.path) (set FASIH_REPO)") }
    }

    /// The phones of each sentence, as the labeller (the trainer's, the engine's own language) gives them, pauses left out.
    static func phones(_ sentences: [String], language: URL, voice: URL) throws -> [[String]] {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("Fasih223Tests-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: dir) }
        let out = dir.appendingPathComponent("lab"), config = dir.appendingPathComponent("config")
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        try fm.createDirectory(at: config, withIntermediateDirectories: true)
        let ssml = dir.appendingPathComponent("input.ssml")
        try ("<speak xml:lang=\"ar\">\n" + sentences.map { "<s>\($0)</s>\n" }.joined() + "</speak>\n")
            .write(to: ssml, atomically: true, encoding: .utf8)
        var error = [CChar](repeating: 0, count: 1024)
        let n = fasih_labels_write(language.path, voice.path, config.path, ssml.path, out.path, "w", nil, &error, UInt(error.count))
        guard n == Int32(sentences.count) else { throw NSError(domain: "labels", code: Int(n), userInfo: [NSLocalizedDescriptionKey: String(cString: error)]) }
        return try (1...sentences.count).map { i in
            try String(contentsOf: out.appendingPathComponent("w_\(i).lab"), encoding: .utf8).split(separator: "\n").compactMap { line in
                // x^x-PHONE+x=x...: the phone between '-' and '+'
                guard let a = line.firstIndex(of: "-"), let b = line[a...].firstIndex(of: "+") else { return nil }
                let p = String(line[line.index(after: a)..<b])
                return p == "pau" ? nil : p
            }
        }
    }

    /// Every word is read as 2.23's grammar reads it, by the Arabic and the bilingual language.
    func testGrammarOf223() throws {
        for (what, l) in try layouts() {
            defer { l.remove() }
            for (language, voice) in [("Arabic", "Aseel"), ("ArabicEnglish", "Bilingual")] {
                let got = try Self.phones(Self.g2pCases.map(\.0), language: l.languages.appendingPathComponent(language),
                                          voice: l.voices.appendingPathComponent(voice))
                for ((word, want), phones) in zip(Self.g2pCases, got) {
                    XCTAssertEqual(phones.joined(separator: " "), want, "\(what) \(language): \(word)")
                }
            }
        }
    }

    /// The bilingual language's English dictionary is carried once (80992c4): the app's ArabicEnglish has none of its own
    /// and reads the English language's (fasih-apple-shared-english.patch), with the same sound as Fasih's own copy.
    func testBilingualEnglishDictionaryCarriedOnce() throws {
        let fm = FileManager.default
        for f in ["cmulex.fst", "cmulex.lts"] {
            XCTAssertFalse(fm.fileExists(atPath: Paths.appLanguages.appendingPathComponent("ArabicEnglish/en/\(f)").path), f)
            XCTAssertTrue(fm.fileExists(atPath: Paths.appLanguages.appendingPathComponent("English/\(f)").path), f)
        }
        let all = try layouts()
        defer { all.forEach { $0.1.remove() } }
        let engines = try all.map { try XCTUnwrap(Engine(dataPath: $0.1.data.path, configPath: $0.1.config.path)) }
        for text in ["ٱلْحَاسُوبُ فِي ٱلْ English يَعْنِي Computer.", "ٱلْمَوْعِدُ يَوْمَ Wednesday أَوْ Thursday.", "قَرَأْتُ ٱلرِّسَالَةَ عَلَى iPhone."] {
            let app = engines[0].speak(text, voice: "Bilingual"), fasih = engines[1].speak(text, voice: "Bilingual")
            XCTAssertEqual(app.ok, 1)
            XCTAssertGreaterThan(app.capture.duration, 1, text)
            XCTAssertEqual(app.capture.samples, fasih.capture.samples, "the same dictionary, the same sound: \(text)")
        }
    }

    /// The name of God in a premium voice: the engine finds the voice's own recordings of it through its index of units
    /// (fasih-apple-mapped-units.patch) instead of reading every unit, which upstream does and FASIH_NAME_UNITS_SCAN=1
    /// asks for: the same units are found, so the audio is the same, sample for sample. Opt-in: FASIH_PREMIUM_VOICE.
    func testNameOfGodUnitsAsUpstream() throws {
        guard let path = ProcessInfo.processInfo.environment["FASIH_PREMIUM_VOICE"] else { throw XCTSkip("set FASIH_PREMIUM_VOICE") }
        let layout: DataLayout
        do { layout = try DataLayout() } catch { throw XCTSkip("Fasih's data not found at \(Paths.fasih.path) (set FASIH_REPO)") }
        defer { layout.remove() }
        let source = URL(fileURLWithPath: path)
        let name = try Fasih22Tests.voiceName(source)
        let folder = try PremiumLatencyTests.voiceCopy(source, tag: "name")
        defer { try? FileManager.default.removeItem(at: folder) }
        let texts = ["ٱللَّهُ أَكْبَرُ.", "وَٱللَّهُ أَعْلَمُ، رَسُولُ ٱللَّهِ.", "بِسْمِ ٱللَّهِ وَٱلْحَمْدُ لِلَّهِ.", "ذَهَبَ ٱلْوَلَدُ إِلَى ٱلْمَدْرَسَةِ."]
        var audio: [[[Int16]]] = []
        for scan in [false, true] {
            if scan { setenv("FASIH_NAME_UNITS_SCAN", "1", 1) } else { unsetenv("FASIH_NAME_UNITS_SCAN") }
            defer { unsetenv("FASIH_NAME_UNITS_SCAN") }
            let e = try XCTUnwrap(Engine(dataPath: layout.data.path, configPath: layout.config.path, resourcePaths: [folder.path]))
            let resident = Self.residentMB()
            let t0 = now()
            let first = e.speak(texts[0], voice: name)   // loads the voice and finds the name's recordings
            let t1 = now()
            XCTAssertEqual(first.ok, 1)
            print(String(format: "[name units] %@: first sentence %.0f ms, %.0f MB more resident", scan ? "every unit read" : "by the index",
                         ms(t0, t1), Self.residentMB() - resident))
            audio.append([first.capture.samples] + texts.dropFirst().map { e.speak($0, voice: name).capture.samples })
        }
        for (k, text) in texts.enumerated() {
            XCTAssertFalse(audio[0][k].isEmpty, text)
            XCTAssertEqual(audio[0][k], audio[1][k], "the same units, so the same audio: \(text)")
        }
    }

    static func residentMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let r = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return r == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : -1
    }
}
