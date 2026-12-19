@testable import FasihPhonon
import Foundation
import XCTest

/// What a Phonon voice is given and spoken with, without a model: upstream's `Engine.params`, `text_for`, the driver's
/// pieces and pauses, and the settings' defaults (test_phonon.py's checks).
final class SpeakerTests: XCTestCase {
    func testParams() {
        let cal = PhononCalibration.neutral
        func p(_ rate: Int, _ pitch: Int = 50, _ volume: Int = 50, _ boost: Bool = false, _ c: PhononCalibration = cal) -> PhononRequest {
            PhononProsody.request(rate: rate, pitch: pitch, volume: volume, rateBoost: boost, calibration: c)
        }
        // at 50 a voice speaks at its measured pace and level
        XCTAssertEqual(p(50).tempo, 1)
        XCTAssertEqual(p(50).pitch, 1)
        XCTAssertEqual(p(50).gain, 1)
        // rate follows Fasih's voices: twice as fast at 100, half at 0; Rate boost 2.3 times again, within 7.5
        XCTAssertEqual(p(100).tempo, 2, accuracy: 1e-6)
        XCTAssertEqual(p(0).tempo, 0.5, accuracy: 1e-6)
        XCTAssertEqual(p(100, 50, 50, true).tempo, 4.6, accuracy: 1e-5)
        XCTAssertLessThanOrEqual(p(100, 50, 50, true, PhononCalibration(gainDB: 0, pace: 2, eq: [0, 0, 0])).tempo, 7.5)
        XCTAssertEqual(p(-100).tempo, 0.4, accuracy: 1e-6)
        // a voice measured as slower is sped up at every rate
        XCTAssertEqual(p(50, 50, 50, false, PhononCalibration(gainDB: 0, pace: 1.1, eq: [0, 0, 0])).tempo, 1.1, accuracy: 1e-6)
        // volume follows Fasih's curve; the gain is capped at 15
        XCTAssertEqual(p(50, 50, 100).gain, 2, accuracy: 1e-6)
        XCTAssertEqual(p(50, 50, 0).gain, 0.25, accuracy: 1e-6)
        XCTAssertEqual(p(50, 50, 100, false, PhononCalibration(gainDB: 18, pace: 1, eq: [0, 0, 0])).gain, 15)
        // pitch: 2^((p - 50) / 120), within 0.6...1.6
        XCTAssertEqual(p(50, 100).pitch, Float(pow(2, 50.0 / 120)), accuracy: 1e-6)
        XCTAssertEqual(p(50, -200).pitch, 0.6, accuracy: 1e-6)
        // pauses inside a sentence get shorter as the rate goes up, never under 60 ms
        XCTAssertEqual(p(50).maxPause, 0.3, accuracy: 1e-6)
        XCTAssertLessThan(p(100).maxPause, p(50).maxPause)
        XCTAssertEqual(p(100, 50, 50, true).maxPause, Float(0.3 / 4.6), accuracy: 1e-6)
        XCTAssertEqual(p(150, 50, 50, true).maxPause, 0.06, accuracy: 1e-6)
        XCTAssertEqual(p(50, 50, 50, false, PhononCalibration(gainDB: 0, pace: 1, eq: [-1, 0.5, 2])).eq, [-1, 0.5, 2])
        // the variation: -1 the model's own, else / 100
        XCTAssertNil(PhononProsody.temperature(variation: -1))
        XCTAssertEqual(PhononProsody.temperature(variation: 30), 0.3)
        XCTAssertEqual(PhononProsody.temperature(variation: 0), 0)
    }

    /// 2.23: a letter or a short word is read with less variation when the variation is left to the model (upstream's
    /// `_letters`, `SHORT_LETTERS` and `SHORT_VARIATION`); a longer text, or a variation that is set, as before; and the
    /// settings' defaults, upstream's: variation 30, starting at once.
    func testShortTextVariation() {
        // upstream's `_letters` (Python's isalnum, harakat and the dagger alif left out), on the same texts
        let counts: [(String, Int)] = [
            ("بَ", 1), ("نَعَمْ", 3), ("مَدْرَسَةٌ", 5), ("ٱلرَّحْمَٰنِ", 6), ("Hello, world! 2024", 14), ("はい。", 2), ("é", 1),
            ("e\u{301}", 1), ("abcdefghijkl", 12), ("abcdefghijklm", 13), ("١٢٣", 3), ("नमस्ते", 4), ("½ ⅔", 2), ("٫", 0),
            ("ـ", 1), ("«نعم»", 3),
        ]
        for (text, n) in counts { XCTAssertEqual(PhononProsody.letters(text), n, text) }
        XCTAssertEqual(PhononProsody.shortLetters, 12)
        XCTAssertEqual(PhononProsody.shortVariation, 0.3)
        func t(_ variation: Int, _ text: String, own: Float? = 0.8) -> Float? {
            PhononProsody.temperature(variation: variation, text: text, ownTemperature: own)
        }
        XCTAssertEqual(t(-1, "نَعَمْ"), 0.3)
        XCTAssertEqual(t(-1, "abcdefghijkl"), 0.3)
        XCTAssertNil(t(-1, "abcdefghijklm"), "a longer text: the model's own")
        XCTAssertNil(t(-1, ChainTests.longText))
        XCTAssertNil(t(-1, "نَعَمْ", own: nil), "the model's own unknown: it could not be set back")
        XCTAssertEqual(t(50, "نَعَمْ"), 0.5, "a variation that is set is kept")
        XCTAssertEqual(t(0, ChainTests.longText), 0)
        XCTAssertEqual(t(30, ChainTests.longText), 0.3)
        XCTAssertEqual(PhononReading().variation, 30)
        XCTAssertTrue(PhononReading().finalVowels)
        XCTAssertFalse(PhononReading().waitBeforeSpeaking)
    }

    /// The driver's pause between pieces, shorter as the rate goes up (`PAUSE_FOLLOWS_RATE`: int(ms / speed)).
    func testPauses() {
        XCTAssertEqual(PhononProsody.pauseMilliseconds(afterPieceMilliseconds: 380, rate: 50, rateBoost: false), 380)
        XCTAssertEqual(PhononProsody.pauseMilliseconds(afterPieceMilliseconds: 380, rate: 100, rateBoost: false), 190)
        XCTAssertEqual(PhononProsody.pauseMilliseconds(afterPieceMilliseconds: 160, rate: 100, rateBoost: true), 34)
        XCTAssertEqual(PhononProsody.pauseSamples(milliseconds: 380), 9120)
        XCTAssertEqual(PhononSpeaker.pauseMilliseconds(afterPiece: "ذهب."), 380)
        XCTAssertEqual(PhononSpeaker.pauseMilliseconds(afterPiece: "ذهب،"), 160)
        XCTAssertEqual(PhononSpeaker.pauseMilliseconds(afterPiece: "おはようございます。"), 380)
    }

    func testTextFor() {
        XCTAssertEqual(PhononSpeaker.text("فُتِحَ البَابُ.", language: "ar", finalVowels: true), "فُتِحَ البَابُو.")
        XCTAssertEqual(PhononSpeaker.text("فُتِحَ البَابُ.", language: "ar", finalVowels: false), "فُتِحَ البَابُ.")
        XCTAssertEqual(PhononSpeaker.text("  Hello,\n  my   friend. ", language: "en", finalVowels: true), "Hello, my friend.")
    }

    /// The pieces: an Arabic text as upstream's `_neural_pieces` cuts it; Japanese and Hindi sentences apart too.
    func testPieces() {
        let long = String(repeating: "كلمة ", count: 200) + "نهاية."
        XCTAssertLessThanOrEqual(PhononSpeaker.pieces(long, limit: 400).map { $0.unicodeScalars.count }.max() ?? 0, 401)
        XCTAssertEqual(PhononSpeaker.pieces("ذهب الولد. ثم عاد، وجلس.", limit: 400), ["ذهب الولد.", "ثم عاد، وجلس."])
        XCTAssertEqual(PhononSpeaker.pieces("おはようございます。今日はとても良い天気です。", limit: 400),
                       ["おはようございます。", "今日はとても良い天気です。"])
        XCTAssertEqual(PhononSpeaker.pieces("नमस्ते। आज मौसम बहुत अच्छा है।", limit: 0), ["नमस्ते।", " आज मौसम बहुत अच्छा है।"])
    }

    /// 3.0, `_short_first`: the first clause of a long first piece goes on its own, up to its first comma, when there is
    /// enough before it and after it.
    func testFirstClauseApart() {
        let rest = "وَكَانَ الطَّرِيقُ طَوِيلًا بَيْنَ الجِبَالِ وَالأَوْدِيَةِ حَتَّى وَصَلُوا إِلَى القَرْيَةِ البَعِيدَةِ قَبْلَ الغُرُوبِ."
        XCTAssertGreaterThanOrEqual(PhononProsody.letters(rest), 60)
        XCTAssertEqual(PhononSpeaker.firstClauseApart(["خَرَجَ الرِّجَالُ، " + rest, "ثُمَّ عَادُوا."]),
                       ["خَرَجَ الرِّجَالُ،", rest, "ثُمَّ عَادُوا."])
        // fewer than 6 letters before it, a comma with no space after it, a short piece, none at all: as it was
        for pieces in [["قَالَ: " + rest], ["١٠،٥ " + rest], ["خَرَجَ الرِّجَالُ، ثُمَّ عَادُوا إِلَى البَيْتِ."], [rest], []] {
            XCTAssertEqual(PhononSpeaker.firstClauseApart(pieces), pieces)
        }
        // fewer than 12 letters after it
        let late = rest.dropLast() + "، ثُمَّ نَامُوا."
        XCTAssertEqual(PhononSpeaker.firstClauseApart([String(late)]), [String(late)])
        XCTAssertTrue(PhononReading().firstClauseApart)
    }

    /// 3.0: the short texts kept: only those of 20 letters or fewer, each with everything that changes its sound, the
    /// ones used longest ago let go first.
    func testShortTextsKept() throws {
        func key(_ text: String, voice: String = "Bilal", tempo: Float = 1) -> PhononShortTexts.Key? {
            PhononShortTexts.Key(voice: voice, language: "ar", text: text, temperature: 0.3, request: PhononRequest(tempo: tempo))
        }
        XCTAssertNotNil(key(String(repeating: "ب", count: 20)))
        XCTAssertNil(key(String(repeating: "ب", count: 21)))
        let kept = PhononShortTexts()
        let button = try XCTUnwrap(key("زِرّ")), link = try XCTUnwrap(key("رَابِط")), list = try XCTUnwrap(key("قَائِمَة"))
        kept.keep([1, 2, 3], for: button)
        XCTAssertNil(kept.sound(for: button), "none are kept until a size is given")
        kept.bytes = 2000
        kept.keep([Int16](repeating: 1, count: 400), for: button)
        kept.keep([Int16](repeating: 2, count: 400), for: link)
        kept.keep([], for: list)
        XCTAssertEqual(kept.count, 2)
        XCTAssertEqual(kept.sound(for: button)?.first, 1)
        XCTAssertNil(kept.sound(for: try XCTUnwrap(key("زِرّ", tempo: 2))), "another rate is another sound")
        XCTAssertNil(kept.sound(for: try XCTUnwrap(key("زِرّ", voice: "Nour"))))
        kept.keep([Int16](repeating: 3, count: 400), for: list)         // 2,400 bytes: the one used longest ago goes
        XCTAssertNil(kept.sound(for: link))
        XCTAssertEqual(kept.sound(for: button)?.count, 400)
        XCTAssertEqual(kept.sound(for: list)?.first, 3)
        XCTAssertEqual(kept.size, 1600)
        kept.bytes = 0
        XCTAssertEqual(kept.count, 0)
    }

    /// Voice ids, as upstream's (`parse`), with names of several words.
    func testVoiceIDs() {
        XCTAssertEqual(PhononVoiceInfo.id(model: "ar", name: "Bilal"), "phonon:ar:Bilal")
        XCTAssertEqual(PhononVoiceInfo.parse("phonon:base:Captain Silas Blackwater")?.name, "Captain Silas Blackwater")
        XCTAssertEqual(PhononVoiceInfo.parse("phonon:pl:Paweł")?.model, "pl")
        XCTAssertNil(PhononVoiceInfo.parse("neural:mixer128:0"))
        XCTAssertNil(PhononVoiceInfo.parse("phonon:ar"))
    }

    /// A store lists nothing until a bundle is complete, and a model's voices only once it is compiled; its default
    /// voice is not offered; the catalogue gives languages and genders.
    func testStore() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-phonon-store-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = PhononStore(folder: dir)
        XCTAssertTrue(store.voices().isEmpty)
        let fm = FileManager.default
        func bundle(_ key: String, languages: [String], voices: [String], compiled: Bool) throws {
            let d = store.directory(ofModel: key)
            try fm.createDirectory(at: d.appendingPathComponent("flow.mlpackage"), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: d.appendingPathComponent("flow.mlpackage/model.mlmodel"))
            try Data("{}".utf8).write(to: d.appendingPathComponent("tokenizer.json"))
            if compiled { try fm.createDirectory(at: d.appendingPathComponent("flow.mlmodelc"), withIntermediateDirectories: true) }
            let manifest: [String: Any] = ["built": 1, "languages": languages, "voices": voices, "temperature": 0.3,
                                           "files": [["path": "flow.mlpackage/model.mlmodel", "size": 1, "sha256": ""],
                                                     ["path": "tokenizer.json", "size": 2, "sha256": ""]]]
            try JSONSerialization.data(withJSONObject: manifest).write(to: d.appendingPathComponent("bundle.json"))
        }
        try bundle("it", languages: ["it"], voices: ["Giulia", "Luca"], compiled: false)
        try bundle("ar", languages: ["ar"], voices: ["Bilal", "Asma"], compiled: true)
        try bundle("base", languages: ["en", "fr"], voices: ["Freya", "Coralie", "default"], compiled: true)
        XCTAssertEqual(store.installedModels().map(\.key), ["ar", "base", "it"])
        XCTAssertEqual(store.voices().map(\.id), ["phonon:ar:Asma", "phonon:ar:Bilal", "phonon:base:Coralie", "phonon:base:Freya"])
        XCTAssertEqual(store.voices(includingUncompiled: true).count, 6)
        // the catalogue: Coralie is French, Freya British English
        let jsonl = """
        {"name": "Freya", "language": "en", "locale": "en-gb", "gender": "female"}
        {"name": "Coralie", "language": "fr", "locale": "fr", "gender": "female"}
        """
        store.saveDetails(PhononStore.details(fromCatalog: Data(jsonl.utf8)))
        XCTAssertEqual(store.voice("phonon:base:Coralie")?.language, "fr")
        XCTAssertEqual(store.voice("phonon:base:Freya")?.region, "GB")
        XCTAssertEqual(store.voice("phonon:ar:Asma")?.gender, "female")
        XCTAssertEqual(store.voice("phonon:ar:Asma")?.nameArabic, "أسماء")
        // a package removed once compiled still counts as there
        try fm.removeItem(at: store.directory(ofModel: "ar").appendingPathComponent("flow.mlpackage"))
        XCTAssertTrue(store.voices().contains { $0.id == "phonon:ar:Bilal" })
        // an incomplete bundle is not installed
        try fm.removeItem(at: store.directory(ofModel: "base").appendingPathComponent("tokenizer.json"))
        XCTAssertFalse(store.installedModels().contains { $0.key == "base" })
        XCTAssertEqual(PhononModel.needsCompiling(store.directory(ofModel: "it")), true)
        XCTAssertThrowsError(try PhononModel(folder: store.directory(ofModel: "it"), language: "it", computeUnit: .cpu))
        // calibrations: saved by the app, read back; another version is ignored
        store.calibrations.save(PhononCalibration(gainDB: 1.5, pace: 0.9, eq: [-1, 0, 0]), for: "phonon:ar:Bilal")
        XCTAssertEqual(PhononCalibrationStore(url: store.calibrations.url).calibration(of: "phonon:ar:Bilal")?.pace, 0.9)
        store.calibrations.save(PhononCalibration(gainDB: 0, pace: 1, eq: [0, 0, 0]), for: "phonon:it:Giulia")
        store.calibrations.removeAll { PhononVoiceInfo.parse($0)?.model == "it" }
        XCTAssertEqual(Array(store.calibrations.all.keys), ["phonon:ar:Bilal"])
        store.calibrations.removeAll()
        XCTAssertTrue(store.calibrations.all.isEmpty)
        try Data(#"{"phonon:ar:Asma": {"v": 2, "gain_db": 1, "pace": 1, "eq": [0, 0, 0]}}"#.utf8).write(to: store.calibrations.url)
        XCTAssertNil(PhononCalibrationStore(url: store.calibrations.url).calibration(of: "phonon:ar:Asma"))
    }
}
