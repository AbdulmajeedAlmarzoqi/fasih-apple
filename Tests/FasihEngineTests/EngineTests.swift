import FasihEngine
import FasihKit
import FasihText
import Foundation
import XCTest

/// End to end: SSML as VoiceOver sends it -> Fasih's driver logic -> text pipeline -> RHVoice
/// with the bundled voices -> output stage. WAV files land in .build-wav/ to be listened to.
final class EngineTests: XCTestCase {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let wavDir = root.appendingPathComponent(".build-wav")

    override class func setUp() {
        FasihPaths.overrideBundleData = root.appendingPathComponent("Resources")
        FasihPaths.overrideSupport = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-tests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: wavDir, withIntermediateDirectories: true)
    }

    final class Collect: SpeechSink {
        var samples: [Int16] = []
        var marks: [(Int, String)] = []
        var firstAudio: Date?
        func write(_ s: [Int16]) { if firstAudio == nil { firstAudio = Date() }; samples += s }
        func mark(_ name: String) { marks.append((samples.count, name)) }
    }

    func engine() throws -> SpeechEngine {
        try XCTUnwrap(SynthesisHost.shared.currentEngine(settings: FasihSettings()))
    }

    func speak(_ seq: SpeechSequence, voice: String = "Aseel", options: SpeakOptions = SpeakOptions(), name: String) throws -> Collect {
        let e = try engine()
        let sink = Collect()
        let start = Date()
        e.speak(seq, primary: voice, options: options, sink: sink, cancel: CancelToken())
        if let f = sink.firstAudio {
            print("[\(name)] first audio after \(Int(f.timeIntervalSince(start) * 1000)) ms, \(sink.samples.count) samples (\(Double(sink.samples.count) / 24000) s) in \(Int(Date().timeIntervalSince(start) * 1000)) ms")
        }
        try Self.writeWAV(sink.samples, to: Self.wavDir.appendingPathComponent(name + ".wav"))
        return sink
    }

    static func rms(_ s: [Int16]) -> Double {
        guard !s.isEmpty else { return 0 }
        return sqrt(s.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(s.count))
    }

    static func writeWAV(_ s: [Int16], to url: URL) throws {
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + s.count * 2)); d.append(contentsOf: Array("WAVEfmt ".utf8))
        u32(16); u16(1); u16(1); u32(24000); u32(48000); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(UInt32(s.count * 2))
        s.withUnsafeBytes { d.append(contentsOf: $0) }
        try d.write(to: url)
    }

    func testVoicesLoaded() throws {
        let e = try engine()
        let names = Set(e.voices.map(\.name))
        XCTAssertTrue(names.isSuperset(of: ["Aseel", "Riad", "Elise", "Bdl"]), "\(names)")
        XCTAssertEqual(e.secondaryVoice(SpeakOptions()), "Bdl")
    }

    func testArabicSentence() throws {
        let s = try speak(SpeechSequence(text: "السلام عليكم ورحمة الله وبركاته. مرحبا بكم في فصيح."), name: "aseel-greeting")
        XCTAssertGreaterThan(s.samples.count, 24000)
        XCTAssertGreaterThan(Self.rms(s.samples), 500)
    }

    func testVoiceOverSSML() throws {
        let ssml = #"<speak><prosody rate="189.99995%" volume="+0.0dB"><s><lang xml:lang="ar-SA">زر موافق</lang></s></prosody></speak>"#
        let seq = SSMLReader.read(ssml)
        XCTAssertEqual(seq.rate, 1.9, accuracy: 0.01)
        let s = try speak(seq, name: "voiceover-button")
        XCTAssertGreaterThan(s.samples.count, 4000)
    }

    func testMixedArabicEnglishAndFrench() throws {
        _ = try speak(SpeechSequence(text: "اضغط Ctrl+C لنسخ النص، ثم افتح ملف report.pdf"), name: "mixed-english")
        var o = SpeakOptions()
        o.secondaryVoice = "Elise"
        _ = try speak(SpeechSequence(text: "قال: Les amis sont arrivés à 21 heures."), options: o, name: "mixed-french")
    }

    func testRiadAndBarq() throws {
        var o = SpeakOptions()
        o.pipeline.diacritizer = .barq
        let s = try speak(SpeechSequence(text: "ذهب الولد إلى المدرسة في الساعة 7:30 صباحا"), voice: "Riad", options: o, name: "riad-barq")
        XCTAssertGreaterThan(Self.rms(s.samples), 500)
    }

    func testCharacterModeAndMarks() throws {
        let ssml = #"<speak>حرف <say-as interpret-as="characters">ب</say-as> ثم <mark name="m1"/>نهاية</speak>"#
        let s = try speak(SSMLReader.read(ssml), name: "chars-marks")
        XCTAssertEqual(s.marks.map(\.1), ["m1"])
    }

    func testCancelStopsQuickly() throws {
        let e = try engine()
        let sink = Collect()
        let token = CancelToken()
        let long = String(repeating: "هذه جملة طويلة تتكرر كثيرا لاختبار الإيقاف السريع للكلام. ", count: 40)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { token.cancel() }
        let start = Date()
        e.speak(SpeechSequence(text: long), primary: "Aseel", options: SpeakOptions(), sink: sink, cancel: token)
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.5)
    }
}
