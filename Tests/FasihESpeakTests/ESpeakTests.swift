import CESpeakNG
import CryptoKit
import Foundation
import XCTest
import FasihESpeak

/// eSpeak NG (Sources/CESpeakNG, Sources/FasihESpeak) against a stock eSpeak NG 1.52.0 called as upstream Fasih 2.2's
/// neural host calls it (ReferenceIPA.swift, Tools/espeak/reference.sh).
final class ESpeakTests: XCTestCase {
    /// LC_CTYPE before and after eSpeak NG started (it sets the process's; fasih_espeak_init puts it back).
    static var localeBefore = "", localeAfter = ""

    override class func setUp() {
        super.setUp()
        localeBefore = String(cString: setlocale(LC_CTYPE, nil))
        ESpeak.start()
        localeAfter = String(cString: setlocale(LC_CTYPE, nil))
    }

    /// Exact comparison (String's == takes canonically equivalent strings as equal).
    private func assertIPA(_ text: String, _ expected: String, voice: String = "en-us",
                           file: StaticString = #filePath, line: UInt = #line) {
        let ipa = ESpeak.ipa(text, voice: voice)
        XCTAssertTrue(ipa.map { Array($0.utf8) } == Array(expected.utf8),
                      "\(voice) \(text.debugDescription): \(ipa?.debugDescription ?? "nil") instead of \(expected.debugDescription)",
                      file: file, line: line)
    }

    func testStartsWithTheModuleData() throws {
        XCTAssertTrue(ESpeak.start())
        let data = try XCTUnwrap(ESpeak.dataDirectory)
        XCTAssertEqual(data.lastPathComponent, "espeak-ng-data")
        XCTAssertEqual(data.pathComponents.last { $0.hasSuffix(".bundle") }, "FasihKit_FasihESpeak.bundle")
        XCTAssertEqual(ESpeak.version, "1.52.0")
    }

    /// The English data is upstream's: the files of espeakng_loader 0.2.4 (fasihVoices.py's pinned wheel).
    func testDataIsUpstreams() throws {
        let data = try XCTUnwrap(ESpeak.dataDirectory)
        let sums = [
            "phontab": "1b40690667e1e9aa1ba5e5234773c799e7e72ea751426e5150423d53c3f24fa2",
            "phonindex": "384e5fa6f714ba5356c58008249b78699c31c1ad044b243068d263fb806b7d73",
            "phondata": "a0b643b155cb6b12628d9e7865b57d9fca0d35844614f2594a5e009c80c80bb4",
            "intonations": "031a105bf6bb2ebcd73a2c579ccfb42469b27266db0078af65ae298fd3588b21",
            "en_dict": "1053f74a34af38abb6fbd64b7838dacbc655a687c48ce1bb663d364a127b05de",
        ]
        for (name, sum) in sums {
            let bytes = try Data(contentsOf: data.appendingPathComponent(name))
            XCTAssertEqual(SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(), sum, name)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: data.appendingPathComponent("lang/gmw/en-US").path))
    }

    func testMatchesStockESpeakNG() {
        for (text, ipa) in ReferenceIPA.enUS { assertIPA(text, ipa) }
    }

    func testDefaultVoiceIsUpstreams() {
        let (text, ipa) = ReferenceIPA.enUS[2]
        XCTAssertEqual(ESpeak.ipa(text), ipa)
        XCTAssertEqual(ESpeak.ipa(text, voice: ""), ipa)   // fasih_espeak_ipa: en-us when empty
        let c = fasih_espeak_ipa(text, nil)
        XCTAssertEqual(c.map { String(cString: $0) }, ipa)
        free(c)
    }

    /// eSpeak's other English voices (reference.sh VOICE), and a voice name in other letter case.
    func testEnglishVoices() {
        let texts = ["The quick brown fox jumps over the lazy dog.",
                     "I can't park the car in Harvard Yard, it's 1,234 metres away."]
        let expected: [(String, [String])] = [
            ("en", ["ðə kwˈɪk bɹˈaʊn fˈɒks dʒˈʌmps ˌəʊvə ðə lˈeɪzi dˈɒɡ",
                    "aɪ kˈɑːnt pˈɑːk ðə kˈɑːɹ ɪn hˈɑːvəd jˈɑːd ɪts wˈɒn θˈaʊzənd tˈuːhˈʌndɹɪdən θˈɜːti fˈɔː mˈiːtəz ɐwˈeɪ"]),
            ("en-029", ["də kwˈɪk bɹˈaʊn fˈɒks dʒˈʌmps ˌoʊva də lˈeɪzi dˈɒɡ",
                        "aɪ kˈɑːnt pˈɑək də kˈɑəɹ ɪn hˈɑəvəd jˈɑəd ɪts wˈɒn t̪ˈaʊzənd tˈuːhˈʌndɹɪdən t̪ˈɜːti fˈoə mˈiːtəz awˈeɪ"]),
            ("en-gb-scotland", ["ðə kwˈɪk brˈʌʉn fˈɒks dʒˈʌmps ˌoːvɜ ðə lˈeːze dˈɒɡ",
                                "aɪ kˈa:nt pˈaːrk ðə kˈaːr ɪn hˈaːrvɜd jˈaːrd ɪts wˈʌn θˈʌʉzənd tˈʉːhˈʌndrɪdən θˈəɹte fˈor mˈiːtɜz ɐwˈeː"]),
            ("en-gb-x-gbclan", ["ðə kwˈɪk bɹˈæʊn fˈɒks dʒˈʊmps ˌoːvə ðə lˈeːzɪ dˈɒɡ",
                                "aɪ kˈɑːnt pˈɑːk ðə kˈɑːɹ ɪn hˈɑːvəd jˈɑːd ɪts wˈɒn θˈæʊzənd tˈuːhˈʊndɹɪdən θˈɜːtɪ fˈɔː mˈiːtəz ɐwˈeː"]),
            ("en-gb-x-gbcwmd", ["ðə kwˈɪk bɹˈæʊn fˈɒks dʒˈʊmps ˌʌʊvə ðə lˈeːzi dˈɒɡ",
                                "ɔɪ kˈɑːnt pˈɑːk ðə kˈɑːɹ ɪn ˈɑːvəd jˈɑːd ɪts wˈʊn θˈæʊzənd tˈəuˈʊndɹɪdən θˈɜːti fˈɔː mˈeitəz ɐwˈeː"]),
            ("en-gb-x-rp", ["ðə kwˈɪk bɹˈaʊn fˈɒks dʒˈʌmps ˌəʊvɐ ðə lˈeɪzɪ dˈɒɡ",
                            "aɪ kˈɑːnt pˈɑːk ðə kˈɑːɹ ɪn hˈɑːvəd jˈɑːd ɪts wˈɒn θˈaʊzənd tˈuːhˈʌndɹɪdən θˈɜːtɪ fˈɔː mˈiːtəz ɐwˈeɪ"]),
            ("en-us-nyc", ["ðə kwˈɪk bɹˈaʊn fˈɒks dʒˈʌmps ˌoʊvə ðə lˈeɪzi dˈɒɡ",
                           "aɪ kˈɛənt pˈɑːk ðə kˈɑːɹ ɪn hˈɑːvəd jˈɑːd ɪts wˈʌn θˈaʊzənd tˈuːhˈʌndɹɪd θˈəɪɾi fˈɔː mˈiːɾəz ɐwˈeɪ"]),
            ("EN-US", ["ðə kwˈɪk bɹˈaʊn fˈɑːks dʒˈʌmps ˌoʊvɚ ðə lˈeɪzi dˈɑːɡ",
                       "aɪ kˈænt pˈɑːɹk ðə kˈɑːɹ ɪn hˈɑːɹvɚd jˈɑːɹd ɪts wˈʌn θˈaʊzənd tˈuːhˈʌndɹɪd θˈɜːɾi fˈɔːɹ mˈiːɾɚz ɐwˈeɪ"]),
        ]
        for (voice, ipas) in expected {
            for (text, ipa) in zip(texts, ipas) { assertIPA(text, ipa, voice: voice) }
        }
        assertIPA(ReferenceIPA.enUS[1].text, ReferenceIPA.enUS[1].ipa)   // back to en-us
    }

    /// Voices eSpeak's English data does not have give nil (as upstream, by name only: "en-gb" is not a voice name), and
    /// leave eSpeak usable.
    func testUnknownVoices() {
        for voice in ["en-gb", "de", "fr", "xx", "../../etc", String(repeating: "e", count: 100)] {
            XCTAssertNil(ESpeak.ipa("Hello world.", voice: voice), voice)
        }
        assertIPA("Hello world.", "həlˈoʊ wˈɜːld")
    }

    /// The same text gives the same IPA whatever came before it.
    func testRepeatable() {
        let cases = ReferenceIPA.enUS
        var order = Array(cases.indices) + cases.indices.reversed()
        var rng = SplitMix64(seed: 7)
        order += cases.indices.shuffled(using: &rng)
        for i in order { assertIPA(cases[i].text, cases[i].ipa) }
        _ = ESpeak.ipa("Hello world.", voice: "en-gb-x-rp")
        for (text, ipa) in cases { assertIPA(text, ipa) }
    }

    /// A text's IPA is the one it has alone, whatever eSpeak read before: a stock eSpeak NG carries a character read
    /// ahead at the end of a text into the next (fasih_espeak_ipa starts each text afresh).
    func testIndependentOfThePreviousText() {
        for c in ReferenceIPA.afterOtherTexts {
            assertIPA(c.previous, c.previousIPA)
            assertIPA(c.text, c.ipa)
        }
        let cases = ReferenceIPA.enUS
        for before in cases {
            for (text, ipa) in cases {
                _ = ESpeak.ipa(before.text)
                assertIPA(text, ipa)
            }
        }
    }

    /// Several threads at once, some switching voices: every result is the one a single thread gets.
    func testConcurrentCalls() {
        let cases = ReferenceIPA.enUS
        let rp = ("The quick brown fox jumps over the lazy dog.", "ðə kwˈɪk bɹˈaʊn fˈɒks dʒˈʌmps ˌəʊvɐ ðə lˈeɪzɪ dˈɒɡ")
        let failures = Failures()
        DispatchQueue.concurrentPerform(iterations: 8) { thread in
            for round in 0..<4 {
                for k in cases.indices {
                    let (text, ipa) = cases[(k + thread * 3 + round) % cases.count]
                    if ESpeak.ipa(text).map({ Array($0.utf8) }) != Array(ipa.utf8) { failures.add("en-us \(text.debugDescription)") }
                    if thread % 3 == 0, k % 5 == 0, ESpeak.ipa(rp.0, voice: "en-gb-x-rp") != rp.1 { failures.add("en-gb-x-rp") }
                }
            }
        }
        XCTAssertEqual(failures.all, [])
    }

    /// A long text (about 20,000 characters, 150 clauses) is read to its end.
    func testLongText() {
        let (text, ipa) = ReferenceIPA.paragraph
        assertIPA(Array(repeating: text, count: 50).joined(separator: " "),
                  Array(repeating: ipa, count: 50).joined(separator: " "))
    }

    /// eSpeak NG sets the process's LC_CTYPE when it starts; the app's is kept.
    func testLocaleKept() {
        XCTAssertEqual(Self.localeAfter, Self.localeBefore)
    }

    /// Speed: a 400-character text (3 sentences) in a few milliseconds in a release build.
    func testSpeed() {
        let (text, ipa) = ReferenceIPA.paragraph
        XCTAssertGreaterThanOrEqual(text.count, 400)
        XCTAssertEqual(ESpeak.ipa(text), ipa)
        let runs = 50
        let clock = ContinuousClock()
        let time = clock.measure { for _ in 0..<runs { _ = ESpeak.ipa(text) } }
        let ms = time / .milliseconds(1) / Double(runs)
        print(String(format: "eSpeak NG: %d characters to IPA in %.2f ms", text.count, ms))
        XCTAssertLessThan(ms, 50)
    }
}

private final class Failures: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [String] = []
    func add(_ s: String) { lock.lock(); list.append(s); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return list }
}

/// A seeded generator, so the shuffled order is the same on every run.
private struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
