@testable import FasihEngine
import FasihKit
import FasihText
import Foundation
import XCTest

/// The volume the system asks for, heard as Apple's own voices are: `24 × (volume − 1)` dB down,
/// silent at 1% or less, with no floor (RHVoice's own volume stopped at a quarter, so below 25%
/// the voice got no softer).
final class VolumeTests: XCTestCase {
    override class func setUp() { EngineTests.setUp() }

    /// Apple's scale, as measured on Majed and Samantha.
    func testAppleScale() {
        func db(_ v: Double) -> Double { 20 * log10(Double(OutputVolume.gain(forVolume: v))) }
        XCTAssertEqual(OutputVolume.gain(forVolume: 1), 1)
        XCTAssertEqual(OutputVolume.gain(forVolume: 1.5), 1)
        XCTAssertEqual(db(0.9), -2.4, accuracy: 0.01)
        XCTAssertEqual(db(0.5), -12, accuracy: 0.01)
        XCTAssertEqual(db(0.2), -19.2, accuracy: 0.01)
        XCTAssertEqual(db(0.02), -23.52, accuracy: 0.01)
        XCTAssertEqual(OutputVolume.gain(forVolume: 0.01), 0)
        XCTAssertEqual(OutputVolume.gain(forVolume: 0), 0)
        XCTAssertEqual(OutputVolume.gain(forVolume: .nan), 1)
    }

    /// RMS in dB of a request's audio.
    func level(_ ssml: String) throws -> (db: Double, frames: Int) {
        let engine = try XCTUnwrap(SynthesisHost.shared.currentEngine(settings: FasihSettings()))
        let sink = EngineTests.Collect()
        engine.speak(SSMLReader.read(ssml), primary: "Aseel", options: FasihSettings().speakOptions(forSystem: true),
                     sink: sink, cancel: CancelToken())
        let rms = EngineTests.rms(sink.samples)
        return (rms > 0 ? 20 * log10(rms / 32768) : -200, sink.samples.count)
    }

    /// What VoiceOver and apps send (the utterance's volume as amplitude in dB) is heard on
    /// Apple's scale, all the way down: the same speech, softer by exactly as much.
    func testRequestedVolumeIsHeard() throws {
        let text = "مرحبا بكم في فصيح، هذا اختبار لمستوى الصوت."
        func ssml(_ v: Double) -> String {
            String(format: #"<speak><prosody volume="%+.2fdB">%@</prosody></speak>"#, 20 * log10(v), text)
        }
        let full = try level("<speak>\(text)</speak>")
        XCTAssertGreaterThan(full.db, -40)
        for (v, expected) in [(0.9, -2.4), (0.5, -12.0), (0.25, -18.0), (0.1, -21.6), (0.05, -22.8)] {
            let l = try level(ssml(v))
            XCTAssertEqual(l.db - full.db, expected, accuracy: 0.3, "volume \(v)")
            XCTAssertEqual(l.frames, full.frames, "volume \(v): the same speech")
        }
        // below a quarter it keeps getting softer (it stopped at a quarter)
        XCTAssertLessThan(try level(ssml(0.05)).db, try level(ssml(0.25)).db - 4)
        XCTAssertEqual(try level(ssml(0.01)).db, -200, "1% is silent, as with Apple's voices")
    }

    /// The app's own Volume slider: 50 is the voice's own volume, below it Apple's scale down to
    /// silence at 0, above it louder through RHVoice.
    func testAppVolumeSlider() {
        XCTAssertEqual(SynthParams.nvda(rate: 50, pitch: 50, volume: 50, rateBoost: false).outputVolume, 1)
        XCTAssertEqual(SynthParams.nvda(rate: 50, pitch: 50, volume: 50, rateBoost: false).absoluteVolume, 0)
        XCTAssertEqual(SynthParams.nvda(rate: 50, pitch: 50, volume: 25, rateBoost: false).outputVolume, 0.5)
        XCTAssertEqual(SynthParams.nvda(rate: 50, pitch: 50, volume: 25, rateBoost: false).absoluteVolume, 0)
        XCTAssertEqual(SynthParams.nvda(rate: 50, pitch: 50, volume: 0, rateBoost: false).outputVolume, 0)
        XCTAssertEqual(SynthParams.nvda(rate: 50, pitch: 50, volume: 75, rateBoost: false).absoluteVolume, 0.5)
        XCTAssertEqual(SynthParams.nvda(rate: 50, pitch: 50, volume: 75, rateBoost: false).outputVolume, 1)
    }
}
