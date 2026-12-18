import FasihPhonon
import Foundation
import XCTest

/// Gradium's model through ptts's C interface, as upstream's phonon_host drives it (opt-in: `Bundles`).
final class ModelTests: XCTestCase {
    func arabic() throws -> PhononModel {
        let store = try Bundles.store(compiling: "ar")
        return try PhononModel(folder: store.directory(ofModel: "ar"), language: "ar", computeUnit: .cpu)
    }

    func testLoadsSpeaksAndStops() throws {
        let m = try arabic()
        XCTAssertEqual(m.voices, ["Ammar", "Asma", "Bilal", "Suhaib", "Tala", "Zainab"])
        XCTAssertEqual(m.languages, ["ar"])
        try m.setVoice("Bilal")
        try m.setTemperature(0)
        var sizes: [Int] = []
        var all: [Float] = []
        let end = try m.speak(PhononArabic.prepare("فُتِحَ البَابُ.", finalVowels: true)) { f in
            sizes.append(f.count)
            all += f
            return true
        }
        XCTAssertEqual(end, .done)
        XCTAssertTrue(sizes.allSatisfy { $0 == 1920 }, "\(Set(sizes))")
        XCTAssertGreaterThan(all.count, 24000 / 2)
        // stopped at the third frame: no frame after it
        var n = 0
        let stopped = try m.speak(PhononArabic.prepare(ChainTests.longText, finalVowels: true)) { _ in
            n += 1
            return n < 3
        }
        XCTAssertEqual(stopped, .stopped)
        XCTAssertEqual(n, 3)
        // the same seed and temperature 0: the same take
        var again: [Float] = []
        _ = try m.speak(PhononArabic.prepare("فُتِحَ البَابُ.", finalVowels: true)) { again += $0; return true }
        XCTAssertEqual(again, all)
        XCTAssertThrowsError(try m.setVoice("Nobody"))
    }

    func testRefusesAnUncompiledBundle() throws {
        let store = try Bundles.store()
        guard let src = Bundles.sources().first(where: { PhononModel.needsCompiling($0) }) else {
            throw XCTSkip("every bundle given is compiled")
        }
        XCTAssertThrowsError(try PhononModel(folder: src, language: "ar", computeUnit: .cpu)) { e in
            guard case PhononError.needsCompiling = e else { return XCTFail("\(e)") }
        }
        _ = store
    }
}
