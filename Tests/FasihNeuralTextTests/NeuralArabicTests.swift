import Foundation
import XCTest
@testable import FasihNeuralText
import FasihTextSupport

/// The neural voices' Arabic front end against upstream's Python, on Fixtures/neural_frontend.json: made by running
/// Fasih 2.2's own neural.py, nipponjo's text module (with Fasih's patch, as neural.py loads it) and the driver's
/// `_neural_pieces` and pause (taken from its source) on the corpus sentences, test_neural.py's inputs, edge cases
/// and 2000 seeded random strings. Every output must be the same code point for code point (Swift's `==` on String
/// is canonical equivalence, which would hide a wrong order of marks).
final class NeuralArabicFixtureTests: XCTestCase {
    static let fixture: [String: Any] = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/neural_frontend.json")
        // The fixture holds no U+FEFF, which JSONSerialization would drop at the start of a string.
        let data = try! Data(contentsOf: url)
        return try! JSONSerialization.jsonObject(with: data) as! [String: Any]
    }()

    static func same(_ a: String, _ b: String) -> Bool { a.unicodeScalars.elementsEqual(b.unicodeScalars) }

    static func show(_ s: String) -> String {
        s.debugDescription + " [" + s.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: " ") + "]"
    }

    func testSymbols() {
        let symbols = Self.fixture["symbols"] as! [String]
        XCTAssertEqual(symbols.count, 44)
        XCTAssertEqual(NeuralArabic.symbols.count, symbols.count)
        for (a, b) in zip(NeuralArabic.symbols, symbols) { XCTAssertTrue(Self.same(a, b), a + " " + b) }
    }

    /// `fix_text`, the kept symbols and `token_ids` for every entry.
    func testFrontEnd() {
        let entries = Self.fixture["front"] as! [[Any]]
        let counts = Self.fixture["counts"] as! [String: Int]
        XCTAssertEqual(entries.count, counts.values.reduce(0, +))
        XCTAssertGreaterThanOrEqual(counts["random"]!, 2000)
        // upstream's front end raised on no input of the fixture (token_ids would then give [])
        XCTAssertEqual((Self.fixture["raised"] as! [Any]).count, 0)
        var bad: [String] = []
        var withIDs = 0
        for e in entries {
            let text = e[0] as! String, fixed = e[1] as! String, symbols = e[2] as! String
            let ids = (e[3] as! [NSNumber]).map { $0.int64Value }
            let gotFixed = NeuralArabic.fixText(text)
            let gotTokens = NeuralArabic.tokens(text).joined(separator: " ")
            let gotIDs = NeuralArabic.tokenIDs(text)
            if !ids.isEmpty { withIDs += 1 }
            if !Self.same(gotFixed, fixed) || !Self.same(gotTokens, symbols) || gotIDs != ids {
                bad.append("\(Self.show(text))\n  fixed \(Self.show(gotFixed))\n   want \(Self.show(fixed))\n  tokens \(gotTokens)\n    want \(symbols)")
            }
        }
        print("NeuralArabic front end: \(entries.count) fixture entries (\(withIDs) with ids), \(bad.count) different")
        XCTAssert(bad.isEmpty, "\(bad.count) of \(entries.count) differ:\n" + bad.prefix(8).joined(separator: "\n"))
    }

    func testPhonetiser() {
        let entries = Self.fixture["phonetiser"] as! [[String]]
        var bad: [String] = []
        for e in entries {
            let phonemes = ArabicPhonetiser.processUtterance(e[0])
            let tokens = ArabicPhonetiser.phonemesToTokens(e[1]).joined(separator: " ")
            if !Self.same(phonemes, e[1]) || !Self.same(tokens, e[2]) {
                bad.append("\(Self.show(e[0]))\n  got  \(phonemes) | \(tokens)\n  want \(e[1]) | \(e[2])")
            }
        }
        print("ArabicPhonetiser: \(entries.count) Buckwalter fixture entries, \(bad.count) different")
        XCTAssertGreaterThanOrEqual(entries.count, 700)
        XCTAssert(bad.isEmpty, "\(bad.count) of \(entries.count) differ:\n" + bad.prefix(8).joined(separator: "\n"))
    }

    func testPhonemesToTokens() {
        for e in Self.fixture["phonemes_to_tokens"] as! [[String]] {
            let got = ArabicPhonetiser.phonemesToTokens(e[0]).joined(separator: "\u{1}")
            XCTAssertTrue(Self.same(got, e[1]), Self.show(e[0]) + ": " + Self.show(got) + " want " + Self.show(e[1]))
        }
    }

    func testBuckwalter() {
        for e in Self.fixture["from_arabic"] as! [[String]] {
            XCTAssertTrue(Self.same(Buckwalter.fromArabic(e[0]), e[1]), Self.show(e[0]))
        }
        for e in Self.fixture["to_arabic"] as! [[String]] {
            XCTAssertTrue(Self.same(Buckwalter.toArabic(e[0]), e[1]), Self.show(e[0]))
        }
    }

    /// `_neural_pieces` (pieces as code-point offsets into the text) and the pause after each piece. The fixture's
    /// limit 0 is 2.2's, which cut a sentence after every character; 2.23 reads it as no limit (upstream 7c0ef2f): those
    /// texts are read whole, sentence by sentence, as with a limit longer than they are (and `testPieceLimit`).
    func testPieces() {
        let entries = Self.fixture["pieces"] as! [[Any]]
        var long = 0
        for e in entries {
            let text = e[0] as! String, limit = e[1] as! Int
            let offsets = e[2] as! [Int], pauses = e[3] as! String
            let scalars = Array(text.unicodeScalars)
            if scalars.count > 400 { long += 1 }
            if limit == 0 {
                let whole = NeuralArabic.pieces(text, limit: scalars.count + 1)
                XCTAssertEqual(NeuralArabic.pieces(text, limit: 0).map { Array($0.unicodeScalars) }, whole.map { Array($0.unicodeScalars) })
                continue
            }
            let want = stride(from: 0, to: offsets.count, by: 2).map { String(scalars: scalars[offsets[$0]..<offsets[$0 + 1]]) }
            let got = NeuralArabic.pieces(text, limit: limit)
            XCTAssertEqual(got.count, want.count, "limit \(limit): " + Self.show(String(text.prefix(60))))
            for (g, w) in zip(got, want) where !Self.same(g, w) {
                XCTFail("limit \(limit): piece " + Self.show(g) + " want " + Self.show(w))
                break
            }
            let gotPauses = String(got.map { NeuralArabic.pauseMilliseconds(afterPiece: $0) == 380 ? "L" : "S" })
            XCTAssertEqual(gotPauses, pauses)
        }
        print("NeuralArabic.pieces: \(entries.count) fixture texts (\(long) over 400 characters)")
        XCTAssertGreaterThanOrEqual(long, 30)
        for e in Self.fixture["pause"] as! [[Any]] {
            XCTAssertEqual(NeuralArabic.pauseMilliseconds(afterPiece: e[0] as! String), e[1] as! Int, Self.show(e[0] as! String))
        }
    }

    /// 2.23's "Longest piece of a sentence" (upstream 7c0ef2f): `_neural_pieces(text, limit)` with the user's limit, 0 for
    /// whole sentences, against upstream's function on long sentences (Tests/Golden, Tools/golden/make_goldens.sh), and
    /// upstream's own checks (tests/test_phonon.py).
    func testPieceLimit() throws {
        let golden = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Golden")
        for limit in [0, 100, 400] {
            let data = try Data(contentsOf: golden.appendingPathComponent("driver.neural_pieces.limit\(limit).v223.jsonl"))
            var count = 0
            for line in data.split(separator: UInt8(ascii: "\n")) {
                let c = try JSONSerialization.jsonObject(with: Data(line)) as! [String: Any]
                let text = c["in"] as! String, want = c["out"] as! [String]
                let got = NeuralArabic.pieces(text, limit: limit)
                XCTAssertTrue(got.count == want.count && zip(got, want).allSatisfy { Self.same($0, $1) },
                              "limit \(limit): " + Self.show(String(text.prefix(60))) + " gives \(got.map(\.unicodeScalars.count)), want \(want.map(\.unicodeScalars.count))")
                count += 1
            }
            XCTAssertGreaterThan(count, 250)
        }
        let long = String(repeating: "\u{0643}\u{0644}\u{0645}\u{0629} ", count: 200) + "\u{0646}\u{0647}\u{0627}\u{064A}\u{0629}."
        let second = "\u{062C}\u{0645}\u{0644}\u{0629} \u{062B}\u{0627}\u{0646}\u{064A}\u{0629}."
        // a long sentence is cut at the limit the user set
        XCTAssertLessThanOrEqual(NeuralArabic.pieces(long, limit: 400).map(\.unicodeScalars.count).max() ?? 0, 401)
        // 0 leaves every sentence whole, however long
        XCTAssertEqual(NeuralArabic.pieces(long + " " + second, limit: 0), [long, second])
        XCTAssertLessThanOrEqual(NeuralArabic.pieces(long, limit: 100).map(\.unicodeScalars.count).max() ?? 0, 101)
    }

    func testLongFinalNaa() {
        for e in Self.fixture["long_final_naa"] as! [[String]] {
            let got = NeuralArabic.longFinalNaa(e[0].components(separatedBy: " ")).joined(separator: " ")
            XCTAssertEqual(got, e[1])
        }
    }

    /// Many threads at once give the same results as one.
    func testConcurrentUse() {
        let texts = (Self.fixture["front"] as! [[Any]]).prefix(400).map { $0[0] as! String }
        let want = texts.map { NeuralArabic.tokenIDs($0) }
        var got = [[Int64]](repeating: [], count: texts.count)
        got.withUnsafeMutableBufferPointer { buf in
            let out = buf
            DispatchQueue.concurrentPerform(iterations: texts.count) { i in
                out[i] = NeuralArabic.tokenIDs(texts[i])
            }
        }
        XCTAssertEqual(got, want)
    }
}

/// tests/test_neural.py's front-end checks (its token checks need FASIH_TEST_NEURAL there; here the front end is
/// part of the app).
final class NeuralArabicUpstreamTests: XCTestCase {
    func nfc(_ s: String) -> [Unicode.Scalar] { Array(s.nfc.unicodeScalars) }

    func testFixText() {
        let cases: [(String, String)] = [
            ("بِٱللَّهِ", "بِللَّاهِ"), ("وَٱللَّهِ", "وَللَّاهِ"), ("لِلَّهِ", "لِلَّاهِ"), ("ٱللَّهُ أَكْبَرُ", "أَللَّاهُ أَكْبَرُ"),
            ("سُبْحَانَ ٱللَّهِ", "سُبْحَانَ اللَّاهِ"), ("ذَهَبُوا.", "ذَهَبُو."), ("اذْهَبْ", "إِذْهَبْ"),
            ("قَالَ، ٱلْوَلَدُ", "قَالَ، أَلْوَلَدُ"), ("مُسْتَشْفًى", "مُسْتَشْفَى"), ("اللهو", "أَللهو"),
            ("رَأَيْتُ مُسْتَشْفًى كَبِيرًا", "رَأَيْتُ مُسْتَشْفً كَبِيرَا"), ("وَٱلرَّحْمَٰنُ", "وَالرَّحْمَانُ"),
            ("قَالَ هَذَا ٱلرَّجُلُ", "قَالَ هَاذَا الرَّجُلُ"), ("وَلِذَلِكَ نَجَحْنَا", "وَلِذَالِكَ نَجَحْنَا"),
            ("وَلَكِنَّهُ", "وَلَاكِنَّهُ"), ("جَاءَ عَمْرٌو", "جَاءَ عَمْر"), ("عَمْرٌو جَاءَ", "عَمْرٌ جَاءَ"), ("أُولَئِكَ هُمْ", "أُلَائِكَ هُمْ"),
            ("ذَهَبْنَا إِلَى ٱلسُّوقِ", "ذَهَبْنَا إِلَى السُّوقِ"),
        ]
        for (src, want) in cases {
            let got = NeuralArabic.fixText(src)
            // as test_neural.py: compared after NFC (the source's marks are typed in no fixed order)
            XCTAssertEqual(nfc(got), nfc(want), "front end fix: \(src) -> \(want), got \(got)")
        }
    }

    func testLongFinalNaa() {
        let t = NeuralArabic.longFinalNaa("l a n aa _+_ m u E a l _dbl_ i m _+_ < i n _dbl_ a n aa . _+_ _eos_".components(separatedBy: " "))
        XCTAssertEqual(t.joined(separator: " "), "l a n aa aa _+_ m u E a l _dbl_ i m _+_ < i n _dbl_ a n aa aa . _+_ _eos_")
    }

    func testTokenIDs() {
        XCTAssertGreaterThan(NeuralArabic.tokenIDs("مَرحَبًا بِكُم").count, 8)
        XCTAssertEqual(NeuralArabic.tokenIDs("Hello 123"), [])
        let sym = { (t: String) in NeuralArabic.tokenIDs(t).map { NeuralArabic.symbols[Int($0)] }.joined(separator: " ") }
        // نَشَرَتْ is not read from the irregular-word table (it was English "nit")
        XCTAssertTrue(sym("نَشَرَتْ").hasPrefix("n a $ a r a t"), sym("نَشَرَتْ"))
        // كَانَ and وَاحِدٌ keep their long a; وَٱسْتَمَعَ does not get one
        let s = sym("كَانَ وَاحِدٌ وَاسْتَمَعَ")
        XCTAssertTrue(s.hasPrefix("k aa n a _+_ w aa H i d u n _+_ w a s t"), s)
        XCTAssertEqual(NeuralArabic.tokens("كَانَ").joined(separator: " "), "k aa n a . _+_ _eos_")
    }
}

/// The front end of a model of the letters (Khaled Neural, 3.0) against upstream's Python, on Fixtures/neural_letters.json
/// (Tools/neural/make_letters_fixture.py): the pipeline's own texts, test_neural.py's cases, and words put together at
/// random from the pieces the rules look at.
final class NeuralLettersTests: XCTestCase {
    func testLetters() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/neural_letters.json")
        let fixture = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var symbols: [Unicode.Scalar: Int64] = [:]
        for (k, v) in fixture["symbols"] as! [String: NSNumber] {
            XCTAssertEqual(k.unicodeScalars.count, 1)
            symbols[k.unicodeScalars.first!] = v.int64Value
        }
        XCTAssertEqual(symbols.count, 80)
        let entries = fixture["letters"] as! [[Any]]
        XCTAssertGreaterThan(entries.count, 1500)
        var bad: [String] = []
        for e in entries {
            let text = e[0] as! String, fixed = e[1] as! String, ids = (e[2] as! [NSNumber]).map(\.int64Value)
            let got = String(scalars: NeuralArabic.fixLetters(Array(text.unicodeScalars)))
            if !NeuralArabicFixtureTests.same(got, fixed) || NeuralArabic.letterIDs(text, symbols: symbols) != ids {
                bad.append("\(NeuralArabicFixtureTests.show(text))\n  got \(NeuralArabicFixtureTests.show(got))\n want \(NeuralArabicFixtureTests.show(fixed))")
            }
        }
        XCTAssert(bad.isEmpty, "\(bad.count) of \(entries.count) differ:\n" + bad.prefix(8).joined(separator: "\n"))
    }

    /// `_clauses` (3.0, "Wait before speaking"): the driver's own, on pieces put together at random; nothing is lost but
    /// spaces, and a number or a time is never cut.
    func testClauses() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/neural_letters.json")
        let fixture = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let entries = fixture["clauses"] as! [[[String]]]
        XCTAssertGreaterThanOrEqual(entries.count, 400)
        for e in entries {
            let got = NeuralArabic.clauses(e[0])
            XCTAssertEqual(got.count, e[1].count)
            for (g, w) in zip(got, e[1]) where !NeuralArabicFixtureTests.same(g, w) {
                XCTFail("\(e[0]): \(NeuralArabicFixtureTests.show(g)) want \(NeuralArabicFixtureTests.show(w))")
            }
        }
        XCTAssertEqual(NeuralArabic.clauses(["ذَهَبَ، ثُمَّ عَادَ: ٱلسَّاعَةَ 3:30.", "نَعَمْ"]), ["ذَهَبَ،", "ثُمَّ عَادَ:", "ٱلسَّاعَةَ 3:30.", "نَعَمْ"])
    }
}

/// `tokenIDs` of a 400-character diacritized piece: well under 5 ms in a release build.
final class NeuralArabicSpeedTests: XCTestCase {
    func testSpeed() {
        let corpus = (NeuralArabicFixtureTests.fixture["front"] as! [[Any]]).prefix(309).map { $0[0] as! String }
        var text = ""
        for s in corpus where text.unicodeScalars.count < 400 { text += s + " " }
        let piece = String(String.UnicodeScalarView(text.unicodeScalars.prefix(400)))
        XCTAssertEqual(piece.unicodeScalars.count, 400)
        _ = NeuralArabic.tokenIDs(piece)
        let rounds = 200
        let start = DispatchTime.now().uptimeNanoseconds
        var n = 0
        for _ in 0..<rounds { n += NeuralArabic.tokenIDs(piece).count }
        let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6 / Double(rounds)
        print(String(format: "NeuralArabic.tokenIDs: %.3f ms for %d characters (%d ids)", ms, piece.unicodeScalars.count, n / rounds))
        XCTAssertGreaterThan(n, 0)
        #if !DEBUG
        XCTAssertLessThan(ms, 5)
        #endif
    }
}
