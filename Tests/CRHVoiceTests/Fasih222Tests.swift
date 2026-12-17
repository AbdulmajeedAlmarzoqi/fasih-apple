import CRHVoice
import Foundation
import XCTest

/// What Fasih 2.21 and 2.22 changed in the languages, through RHVoice's C API, with the languages the app carries (their
/// FSTs mapped) and with Fasih's own files (FASIH_REPO at 2.22 or later): hamzat al-wasl after two prefix letters
/// (lang/Arabic's g2p, 048ebbe; tests/test_language_data.py's cases), and weekday names in the English and bilingual
/// voices (the English lexicon's stress, 0387208, and the bilingual engine patch, 00c7db1).
final class Fasih222Tests: XCTestCase {
    override func setUp() {
        super.setUp()
        unsetenv("RHVOICE_DATA_PATH"); unsetenv("RHVOICE_CONFIG_PATH")
    }

    /// upstream's G2P_CASES: a wasla after two prefixes (وَبِٱلْكِتَابِ), or after a prefix left without its vowel
    /// (ووَٱللَّه), was left in the pronunciation; the engine could not say the word and dropped it, and with a comma after
    /// it the whole sentence. وَالِد and بَالِغ keep their long a.
    static let waslWords = ["وَبِٱلْكِتَابِ", "وَبِالْكِتَابِ", "فَبِٱللَّهِ", "وَبِٱلشَّمْسِ", "وَبِالتَّالِي", "وَكَٱلْبَيْتِ", "ووَٱللَّه",
                            "وَالِدٌ", "بَالِغٌ", "وَالْكِتَابُ", "بِالشَّمْسِ", "بِالَّتِي"]
    static let weekdays = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday", "Fridays"]

    func layouts() throws -> [(String, DataLayout)] {
        do {
            return [("app", try EngineDigestTests.layout(languages: Paths.appLanguages)), ("Fasih", try EngineDigestTests.layout())]
        } catch { throw XCTSkip("Fasih's data not found at \(Paths.fasih.path) (set FASIH_REPO)") }
    }

    /// Each word is read, and the sentence after it and a comma is kept.
    func testWaslAfterTwoPrefixes() throws {
        for (what, l) in try layouts() {
            defer { l.remove() }
            let e = try XCTUnwrap(Engine(dataPath: l.data.path, configPath: l.config.path))
            let rest = "ذَهَبَ ٱلْوَلَدُ إِلَى ٱلْمَدْرَسَةِ."
            let alone = e.speak(rest, voice: "Aseel").capture.duration
            for word in Self.waslWords {
                let w = e.speak(word, voice: "Aseel")
                XCTAssertEqual(w.ok, 1)
                XCTAssertGreaterThan(w.capture.duration, 0.35, "\(what): \(word) is read")
                XCTAssertGreaterThan(Audio.rms(w.capture.samples), 300, "\(what): \(word) is read")
                let line = e.speak(word + "، " + rest, voice: "Aseel").capture.duration
                XCTAssertGreaterThan(line, alone + 0.3, "\(what): \(word), then the rest of its line")
            }
        }
    }

    /// Monday to Sunday are said whole by the English voice and a bilingual voice (which left them out).
    func testWeekdays() throws {
        for (what, l) in try layouts() {
            defer { l.remove() }
            let e = try XCTUnwrap(Engine(dataPath: l.data.path, configPath: l.config.path))
            for voice in ["Bdl", "Bilingual"] {
                for day in Self.weekdays {
                    let r = e.speak(day, voice: voice)
                    XCTAssertEqual(r.ok, 1)
                    XCTAssertGreaterThan(r.capture.duration, 0.3, "\(what) \(voice): \(day) is said")
                    XCTAssertGreaterThan(Audio.rms(r.capture.samples), 300, "\(what) \(voice): \(day) is said")
                }
                // in a sentence, a weekday adds what a word adds
                let base = e.speak("We meet on the first.", voice: voice).capture.duration
                let with = e.speak("We meet on Friday, the first.", voice: voice).capture.duration
                XCTAssertGreaterThan(with, base + 0.3, "\(what) \(voice): Friday in a sentence")
            }
        }
    }
}
