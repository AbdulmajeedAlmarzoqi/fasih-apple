import FasihEngine
@testable import FasihKit
import FasihPhonon
import Foundation
import XCTest

/// What the settings change in the system's speech (VoiceOver, Spoken Content): rate boost,
/// and the quality settings the engine speaks with.
final class SystemSettingsTests: XCTestCase {
    override class func setUp() {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        FasihPaths.overrideBundleData = root.appendingPathComponent("Resources")
        FasihPaths.overrideSupport = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-tests-\(UUID().uuidString)")
    }

    /// Settings written by an older version keep working: no VoiceOver rate boost, and the
    /// quality they chose is the one spoken with.
    func testOlderSettingsDecode() throws {
        var old = FasihSettings()
        old.quality.clarity = 70
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as! [String: Any]
        json.removeValue(forKey: "voiceOverRateBoost")
        json.removeValue(forKey: "preparedQuality")
        let s = try JSONDecoder().decode(FasihSettings.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertFalse(s.voiceOverRateBoost)
        XCTAssertNil(s.preparedQuality)
        XCTAssertEqual(s.engineQuality.clarity, 70)
    }

    /// 2.23's "Longest piece of a sentence": settings written before it get 400, as the voices were given before; a value out
    /// of range is brought within 0...4000; the app's speech and the system's (VoiceOver, read by the speech extension
    /// from the same file) both carry it to the engine.
    func testPieceLimitSetting() throws {
        XCTAssertEqual(FasihSettings().pieceLimit, 400)
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(FasihSettings())) as! [String: Any]
        XCTAssertEqual(json["pieceLimit"] as? Int, 400)
        json.removeValue(forKey: "pieceLimit")
        func decode(_ json: [String: Any]) throws -> FasihSettings {
            try JSONDecoder().decode(FasihSettings.self, from: JSONSerialization.data(withJSONObject: json))
        }
        XCTAssertEqual(try decode(json).pieceLimit, 400)
        for (stored, read) in [(0, 0), (150, 150), (4000, 4000), (9000, 4000), (-50, 0)] {
            json["pieceLimit"] = stored
            XCTAssertEqual(try decode(json).pieceLimit, read, "\(stored)")
        }
        json["pieceLimit"] = "long"
        XCTAssertEqual(try decode(json).pieceLimit, 400)
        var s = FasihSettings()
        s.pieceLimit = 0
        XCTAssertEqual(try JSONDecoder().decode(FasihSettings.self, from: JSONEncoder().encode(s)).pieceLimit, 0)
        XCTAssertEqual(s.speakOptions(forSystem: true).pieceLimit, 0)
        XCTAssertEqual(s.speakOptions(forSystem: false).pieceLimit, 0)
        XCTAssertEqual(SpeakOptions().pieceLimit, 400)
    }

    /// 2.23's Phonon settings: absent in older settings, their defaults (Fasih's diacritizer, the final haraka said,
    /// variation 30 and starting at once, as upstream); the variation kept within -1...100, and the model's own (-1)
    /// kept where it was saved; own diacritics carried to the engine; the rest to the Phonon voices.
    func testPhononSettings() throws {
        let d = FasihSettings()
        XCTAssertFalse(d.phononOwnDiacritics)
        XCTAssertTrue(d.phononFinalVowels)
        XCTAssertEqual(d.phononVariation, 30)
        XCTAssertFalse(d.phononWaitBeforeSpeaking)
        XCTAssertEqual(PhononReading(settings: d), PhononReading())
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(d)) as! [String: Any]
        for k in ["phononOwnDiacritics", "phononFinalVowels", "phononVariation", "phononWaitBeforeSpeaking"] {
            XCTAssertNotNil(json[k], k)
            json.removeValue(forKey: k)
        }
        func decode(_ json: [String: Any]) throws -> FasihSettings {
            try JSONDecoder().decode(FasihSettings.self, from: JSONSerialization.data(withJSONObject: json))
        }
        XCTAssertEqual(try decode(json), d)
        json["phononVariation"] = 250
        json["phononOwnDiacritics"] = true
        json["phononFinalVowels"] = false
        let s = try decode(json)
        XCTAssertEqual(s.phononVariation, 100)
        XCTAssertTrue(s.speakOptions(forSystem: true).phononOwnDiacritics)
        XCTAssertFalse(s.phononFinalVowels)
        json["phononVariation"] = -7
        XCTAssertEqual(try decode(json).phononVariation, -1)
        XCTAssertFalse(SpeakOptions().phononOwnDiacritics)
        // settings saved before 2.23's wait, with the model's own variation: kept, and the wait off
        json["phononVariation"] = -1
        XCTAssertEqual(try decode(json).phononVariation, -1)
        XCTAssertFalse(try decode(json).phononWaitBeforeSpeaking)
        json["phononWaitBeforeSpeaking"] = true
        json["phononVariation"] = 60
        let waits = try decode(json)
        XCTAssertTrue(waits.phononWaitBeforeSpeaking)
        XCTAssertEqual(PhononReading(settings: waits), PhononReading(finalVowels: false, variation: 60, waitBeforeSpeaking: true))
        json["phononWaitBeforeSpeaking"] = "yes"
        XCTAssertFalse(try decode(json).phononWaitBeforeSpeaking, "a value of another type: the default")
    }

    /// Until the voices are written for new quality settings, the engine keeps the old ones.
    func testEngineQualityIsThePreparedOne() {
        var s = FasihSettings()
        s.preparedQuality = VoiceQuality()
        s.quality.breathiness = .low
        XCTAssertEqual(s.engineQuality, VoiceQuality())
        s.preparedQuality = s.quality
        XCTAssertEqual(s.engineQuality.breathiness, .low)
    }

    /// The engine (VoiceOver's included) speaks with the voices written for `engineQuality`:
    /// a new Clarity does not reach it until the voices are written for it, then does.
    func testEngineUsesTheVoicesWrittenForItsQuality() throws {
        let built = FasihPaths.shared.builtVoices.appendingPathComponent("Aseel")
        try? FileManager.default.removeItem(at: built)
        var s = FasihSettings()
        s.quality.clarity = 80
        s.preparedQuality = VoiceQuality()
        _ = try XCTUnwrap(SynthesisHost.shared.currentEngine(settings: s))
        XCTAssertFalse(FileManager.default.fileExists(atPath: built.path), "the default voices, from the bundle")
        s.preparedQuality = s.quality
        _ = try XCTUnwrap(SynthesisHost.shared.currentEngine(settings: s))
        XCTAssertTrue(VoiceWriter.isCurrent(output: built, quality: s.quality), "the voice written for Clarity 80")
    }

    /// A change of Clarity or the modulation postfilter rewrites small files only, so it is
    /// applied at once; Breathiness rewrites the model. All voices are written in milliseconds.
    func testQualityChangesAreQuick() throws {
        let lib = VoiceLibrary.shared
        let aseel = try XCTUnwrap(lib.allVoices.first { $0.name == "Aseel" })
        let model = FasihPaths.shared.builtVoices.appendingPathComponent("Aseel/24000/voice.data")
        func inode() -> Int? { (try? FileManager.default.attributesOfItem(atPath: model.path)[.systemFileNumber]) as? Int }
        var q = VoiceQuality()
        q.clarity = 30
        lib.prepareAll(quality: q)
        let first = try XCTUnwrap(inode())
        q.clarity = 90
        q.modulationPostfilter = false
        let start = Date()
        lib.prepareAll(quality: q)
        let ms = Date().timeIntervalSince(start) * 1000
        print("[quality] clarity change: \(String(format: "%.1f", ms)) ms for every voice")
        XCTAssertEqual(inode(), first, "the model is kept")
        XCTAssertTrue(VoiceWriter.isCurrent(output: model.deletingLastPathComponent().deletingLastPathComponent(), quality: q, packVersion: aseel.version))
        let params = try String(contentsOf: model.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("voice.params"), encoding: .utf8)
        XCTAssertTrue(params.contains("beta=0.540"), params)
        XCTAssertLessThan(ms, 100)
        q.breathiness = .low
        lib.prepareAll(quality: q)
        XCTAssertNotEqual(inode(), first, "a new model for Breathiness")
    }

    func testRateBoostParams() {
        var s = FasihSettings()
        XCTAssertEqual(s.speakOptions(forSystem: true).params, SynthParams())
        s.voiceOverRateBoost = true
        let p = s.speakOptions(forSystem: true).params
        XCTAssertEqual(p.relativeRate, SynthParams.rateBoostFactor)
        XCTAssertTrue(p.dontClipRate)
        // the app's own rate boost is a setting of its own
        XCTAssertFalse(s.speakOptions(forSystem: false).params.dontClipRate)
    }

    final class Samples: SpeechSink {
        var count = 0
        func write(_ samples: [Int16]) { count += samples.count }
        func mark(_ name: String) {}
    }

    /// With rate boost, VoiceOver's request at its own rate is spoken in well under half the time.
    func testRateBoostSpeaksFaster() throws {
        let ssml = #"<speak><prosody rate="150%">ذهب الطالب إلى المكتبة ليقرأ كتابًا جديدًا عن تاريخ العلوم.</prosody></speak>"#
        func samples(boost: Bool) throws -> Int {
            var s = FasihSettings()
            s.voiceOverRateBoost = boost
            let engine = try XCTUnwrap(SynthesisHost.shared.currentEngine(settings: s))
            let sink = Samples()
            engine.speak(SSMLReader.read(ssml), primary: "Aseel", options: s.speakOptions(forSystem: true), sink: sink, cancel: CancelToken())
            return sink.count
        }
        let normal = try samples(boost: false), boosted = try samples(boost: true)
        print("[rate boost] \(normal) -> \(boosted) samples")
        XCTAssertGreaterThan(boosted, 0)
        XCTAssertLessThan(Double(boosted) / Double(normal), 0.6)
    }
}
