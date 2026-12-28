@testable import FasihEngine
@testable import FasihKit
import FasihText
import Foundation
import XCTest

/// Fasih 3.1–3.2 in the app and in system speech.
final class V32RoutingTests: XCTestCase {
    override class func setUp() { EngineTests.setUp() }

    func testDefaultsAndPersistence() throws {
        let old = try JSONDecoder().decode(FasihSettings.self, from: Data("{}".utf8))
        XCTAssertEqual(old.secondaryRate, 50)
        XCTAssertEqual(old.numbersVoice, .auto)
        XCTAssertEqual(old.symbolsVoice, .auto)
        var changed = old
        changed.secondaryRate = 22
        changed.numbersVoice = .primary
        changed.symbolsVoice = .secondary
        let saved = try JSONDecoder().decode(FasihSettings.self, from: JSONEncoder().encode(changed))
        for system in [true, false] {
            let options = saved.speakOptions(forSystem: system)
            XCTAssertEqual(options.pipeline.numbersVoice, .primary)
            XCTAssertEqual(options.pipeline.symbolsVoice, .secondary)
            XCTAssertEqual(options.secondaryRate, 22)
        }
        let bad = try JSONDecoder().decode(FasihSettings.self, from: Data(#"{"numbersVoice":42,"symbolsVoice":"future","secondaryRate":150}"#.utf8))
        XCTAssertEqual(bad.secondaryRate, 100)
        XCTAssertEqual(bad.pipelineOptions.numbersVoice, .auto)
        XCTAssertEqual(bad.pipelineOptions.symbolsVoice, .auto)
    }

    func testNumberBoundariesAndLatinWords() {
        let number = ArabicPipeline.numOn + "5" + ArabicPipeline.numOff
        XCTAssertEqual(SpeechEngine.splitByVoice("(\(number))."), [.init(isArabic: false, text: "(5).", markedNumber: true)])
        XCTAssertEqual(SpeechEngine.numberInLatin.findall("v2.5 mp3 www.a.com/23 UTC 15 25% $12.50"), ["15", "25%", "$12.50"])
    }

    func testNumbersInMixedTextReachOnlyTheirChosenVoice() throws {
        var o = SpeakOptions()
        o.secondaryVoice = "Bdl"
        let routing = V21RoutingTests()
        o.pipeline.numbersVoice = .secondary
        for text in ["الغرفة 5 والباب", "عنده و٥ كتب", "٥", "5"] {
            let out = try routing.messages(text, options: o)
            XCTAssertTrue(out.contains(where: { $0.hasPrefix("Bdl:") && ($0.contains("5") || $0.contains("five")) }), "\(out)")
            XCTAssertFalse(out.joined().contains(ArabicPipeline.numOn) || out.joined().contains(ArabicPipeline.numOff))
        }
        o.pipeline.numbersVoice = .primary
        o.pipeline.mixedPriority = .secondary
        let out = try routing.messages("room 35 please", options: o)
        XCTAssertEqual(out.map { $0.components(separatedBy: ":").first! }, ["Bdl", "Aseel", "Bdl"], "\(out)")
        XCTAssertFalse(out.joined().contains("35"), "\(out)")
        let same = try routing.messages("v2.5 mp3", options: o)
        XCTAssertFalse(same.contains(where: { $0.hasPrefix("Aseel:") }), "\(same)")
    }

    func testPunctuationFollowsTheVoiceLanguage() throws {
        let routing = V21RoutingTests()
        var o = SpeakOptions()
        o.secondaryVoice = "Elise"
        o.pipeline.symbolsVoice = .secondary
        for text in [",", "،", #"<say-as interpret-as="characters">,</say-as>"#] {
            let out = try routing.messages(text, options: o)
            XCTAssertTrue(out.contains(where: { $0.hasPrefix("Elise:") && $0.contains("virgule") }), "\(out)")
        }
        o.pipeline.symbolsVoice = .primary
        let arabic = try routing.messages(#"<speak xml:lang="fr"><say-as interpret-as="characters">,</say-as></speak>"#, options: o)
        XCTAssertTrue(arabic.contains(where: { $0.hasPrefix("Aseel:") && $0.contains("فَاصِلَة") }), "\(arabic)")
        let symbols = SymbolNames(directory: FasihPaths.shared.data.appendingPathComponent("symbols"))
        XCTAssertEqual(symbols.name("؟", language: "de-DE"), "Fragezeichen")
        XCTAssertEqual(symbols.name(",", language: "en_US"), "comma")
        XCTAssertEqual(symbols.name("،", language: "fr"), "virgule")
        XCTAssertTrue(SpeechEngine.secondaryContext(["a", ".", "b"], at: 1))
        XCTAssertFalse(SpeechEngine.secondaryContext(["ب", ".", "b"], at: 1))
    }

    func testSecondaryRateAppliesToTheVoiceAndPreservesBoost() throws {
        for rate in [0, 25, 50, 80, 100] {
            for boost in [true, false] {
                let p = SynthParams.nvda(rate: rate, pitch: 47, volume: 81, rateBoost: boost)
                XCTAssertEqual(p.secondary(at: 50), p)
                for setting in [0, 25, 75, 100] {
                    let second = p.secondary(at: setting)
                    let factor = exp2(second.absoluteRate - p.absoluteRate) * second.relativeRate / p.relativeRate
                    XCTAssertEqual(factor, exp2(Double(setting - 50) / 50), accuracy: 1e-12)
                    XCTAssertEqual(second.absolutePitch, p.absolutePitch)
                    XCTAssertEqual(second.absoluteVolume, p.absoluteVolume)
                    XCTAssertEqual(second.rateBoost, p.rateBoost)
                }
            }
        }
        let fake = NeuralRoutingTests.FakeNeural()
        var o = SpeakOptions()
        o.params = .nvda(rate: 60, pitch: 50, volume: 50, rateBoost: false)
        o.secondaryRate = 40
        o.secondaryVoice = "neural:en-fake:0"
        _ = NeuralRoutingTests().speak(SpeechSequence(text: "Hello"), primary: "Aseel", options: o, neural: fake)
        XCTAssertEqual(fake.calls.first?.rate, 50)
        o.params = .nvda(rate: 100, pitch: 50, volume: 50, rateBoost: true)
        o.secondaryRate = 100
        _ = NeuralRoutingTests().speak(SpeechSequence(text: "Hello"), primary: "Aseel", options: o, neural: fake)
        XCTAssertEqual(fake.calls.last?.rate, 150)
        XCTAssertEqual(fake.calls.last?.rateBoost, true)
    }

    func testOnlyCatalogueVoicesAreLevelled() throws {
        let data = try Data(contentsOf: FasihPaths.shared.data.appendingPathComponent("rhvoice_loudness.json"))
        let levels = try JSONDecoder().decode(VoiceLibrary.Levels.self, from: data)
        let gains = levels.gains(catalog: ["Jenny", "New", "Bdl"], fasih: ["Bdl"])
        XCTAssertNil(gains["Bdl"])
        XCTAssertEqual(try XCTUnwrap(gains["Jenny"]), pow(10, -4.3 / 20), accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(gains["New"]), pow(10, -3.7 / 20), accuracy: 1e-9)
        let stage = OutputStage(gainDB: 0)
        let samples = [Int16](repeating: 11_000, count: 200)
        stage.reset(voiceGain: 0.5)
        let quiet = stage.process(samples)
        stage.reset()
        let full = stage.process(samples)
        XCTAssertEqual(Int(try XCTUnwrap(full.first)), 2 * Int(try XCTUnwrap(quiet.first)), accuracy: 1)
    }

    func testIdleVoiceIsReleasedAndCanSpeakAgain() throws {
        let e = try XCTUnwrap(SynthesisHost.shared.currentEngine(settings: FasihSettings()))
        e.warm(["Elise"])
        e.warm(["Aseel", "Bdl"])
        XCTAssertTrue(e.releaseUnused().isEmpty)
        let names = e.releaseUnused(now: .now.advanced(by: .seconds(61)))
        XCTAssertTrue(names.contains("Elise"))
        XCTAssertFalse(names.contains("Aseel") || names.contains("Bdl"))
        let sink = EngineTests.Collect()
        e.speak(SpeechSequence(text: "Bonjour"), primary: "Elise", options: SpeakOptions(), sink: sink, cancel: CancelToken())
        XCTAssertGreaterThan(sink.samples.count, 1000)
    }
}
