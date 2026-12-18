import CryptoKit
import FasihKit
@testable import FasihTrainer
import Foundation
import XCTest

/// Fasih 2.2's German, Norwegian and Turkish in the trainer: the text of each recording as make_ssml.py and
/// full_labels.py prepare it, the SSML language, the voiceless phones, the sample sentences, the language folder from
/// the installed pack; and, opt-in with the published packs (FASIH_LANGUAGE_PACKS: a folder with
/// Fasih-language-{German,Norwegian,Turkish}.zip), the engine's readings of tests/test_more_langs.py through the
/// labeller, with each pack installed as the app installs it.
final class OtherLanguagesTrainerTests: XCTestCase {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    override class func setUp() {
        FasihPaths.overrideBundleData = repo.appendingPathComponent("Resources")
        FasihPaths.overrideSupport = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-trainer-langs-\(UUID().uuidString)")
    }

    /// make_ssml.py's text, made from the original with Tools/golden/make_goldens.sh (training mode, 2.23: the stripped
    /// line through the language's prepare, then a sentence end inside it a comma, by sentence_ends.py), with 2.23's
    /// ordinals, thousands, decimals and abbreviations beside sentence ends (*.v223).
    func testTrainingTextAsTheOriginal() throws {
        for (code, language) in [("de", TrainingLanguage.german), ("nb", .norwegian), ("tr", .turkish)] {
            for golden in ["", ".v223"] {
                let url = Self.repo.appendingPathComponent("Tests/Golden/\(code)_prep.prepare.training\(golden).jsonl")
                let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
                XCTAssertGreaterThan(lines.count, golden.isEmpty ? 20 : 3)
                for line in lines {
                    let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: String])
                    let input = try XCTUnwrap(obj["in"]), want = try XCTUnwrap(obj["out"])
                    let got = TrainingText.sentence(input, language)
                    XCTAssertTrue(got.unicodeScalars.elementsEqual(want.unicodeScalars), "\(code) \(input): got «\(got)», want «\(want)»")
                    // full_labels.py: the same text for the aligned labels
                    XCTAssertEqual(TrainingText.alignedSentence(input, language), got)
                }
            }
        }
        // 2.23 (issue 14): the language's own front end first, then only sentence ends become commas, so an ordinal or a
        // thousands dot is labelled as the reader says it (tests/test_more_langs.py)
        XCTAssertEqual(TrainingText.sentence("Am 3. Oktober. Um 14:30 Uhr!", .german), "Am dritten Oktober, Um vierzehn Uhr dreißig!")
        XCTAssertEqual(TrainingText.sentence("Um 14:30 Uhr.", .german), "Um vierzehn Uhr dreißig.")
        XCTAssertEqual(TrainingText.sentence("Am 3. Oktober kommt er.", .german), "Am dritten Oktober kommt er.")
        XCTAssertEqual(TrainingText.sentence("Das kostet 1.250 Euro. Wirklich.", .german),
                       "Das kostet ein tausend zwei hundert fünfzig Euro, Wirklich.")
        // 2.23 (932ab75): a decimal with a point is read, a thousands dot stays one, and an abbreviation is no sentence end
        XCTAssertEqual(TrainingText.sentence("Das wiegt 1.5 kg.", .german), "Das wiegt eins Komma fünf Kilogramm.")
        XCTAssertEqual(TrainingText.sentence("Das kostet 1.250 Euro.", .german), "Das kostet ein tausend zwei hundert fünfzig Euro.")
        XCTAssertEqual(TrainingText.sentence("Mr. Smith arrived at 5 p.m. today. He left.", .english),
                       "Mr. Smith arrived at 5 p.m. today, He left.")
    }

    func testLanguagesAsTheOriginal() {
        XCTAssertEqual(TrainingText.ssml(["a"], .german), "<speak xml:lang=\"de\">\n<s>a</s>\n</speak>\n")
        XCTAssertEqual(TrainingLanguage.norwegian.ssmlCode, "nb")
        XCTAssertEqual(TrainingLanguage.turkish.ssmlCode, "tr")
        // the languages that were there keep their codes
        XCTAssertEqual(TrainingLanguage.allCases.map(\.ssmlCode), ["ar", "en", "fr", "ar", "de", "nb", "tr"])
        XCTAssertEqual(TrainingLanguage.allCases.filter(\.needsLanguagePack), [.german, .norwegian, .turkish])
        // train.py VOICELESS
        XCTAssertEqual(CompactStats.voiceless(.german, voicedOK: []), ["P", "T", "K", "F", "S", "SH", "C", "X", "H", "Q", "PF", "TS", "TSH"])
        XCTAssertEqual(CompactStats.voiceless(.norwegian, voicedOK: []), ["P", "T", "K", "F", "S", "SJ", "RS", "KJ", "H", "RT"])
        XCTAssertEqual(CompactStats.voiceless(.turkish, voicedOK: ["h", "Q"]), ["P", "T", "K", "KY", "F", "S", "SH", "H", "TSH"])
        XCTAssertEqual(CompactStats.voiceless(.german, voicedOK: ["h", "Q"]), ["P", "T", "K", "F", "S", "SH", "C", "X", "H", "PF", "TS", "TSH"])
        // fasih_trainer.py sample_text
        XCTAssertEqual(TrainingJob.sampleText(.german, name: "Hans", nameAr: ""),
                       "Hallo, ich bin Hans, eine neue Stimme von Fasih. Ich lese Ihnen gern alles vor, was Sie möchten.")
        XCTAssertEqual(TrainingJob.sampleText(.norwegian, name: "Nora", nameAr: "نورا"),
                       "Hei, jeg heter Nora, en ny stemme fra Fasih. Jeg leser gjerne alt du vil for deg.")
        XCTAssertEqual(TrainingJob.sampleText(.turkish, name: "Ayla", nameAr: ""),
                       "Merhaba, ben Ayla, Fasih'in yeni sesiyim. İstediğiniz her şeyi seve seve okurum.")
    }

    /// The trainer refuses a language whose pack is not installed, as the original does; once installed, the
    /// language folder is the pack's.
    func testTheLanguageComesFromItsPack() throws {
        XCTAssertNoThrow(try TrainingData.checkLanguage(.arabic))
        XCTAssertTrue(TrainingData.languageFolder(.arabic).path.hasSuffix("FasihData/languages/Arabic"))
        LanguagePacks.remove("Norwegian")
        XCTAssertThrowsError(try TrainingData.checkLanguage(.norwegian)) {
            XCTAssertEqual(($0 as? TrainingData.LanguageMissing)?.language, .norwegian)
        }
        let zip = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-nb-\(UUID().uuidString).zip")
        defer { try? FileManager.default.removeItem(at: zip); LanguagePacks.remove("Norwegian") }
        let w = try ZipWriter(url: zip)
        try w.addData(Data("name=Norwegian\ndata_only=true\nformat=1\nrevision=1\n".utf8), as: "data/language.info")
        try w.finish()
        try LanguagePacks.install(VoicePack(id: "norwegian", name: "Norwegian", name_ar: "", gender: "", description: "", version: "1.0",
                                            dataUrl: "", dataMd5: "", size: 1, language: "Norwegian", kind: "language"), zip: zip)
        XCTAssertNoThrow(try TrainingData.checkLanguage(.norwegian))
        XCTAssertEqual(TrainingData.languageFolder(.norwegian), LanguagePacks.dataFolder(for: "Norwegian"))
    }

    // MARK: - the published packs (opt-in)

    /// tests/test_more_langs.py CASES: words as the engine reads them with each language.
    static let readings: [TrainingLanguage: [(String, String)]] = [
        .german: [("die", "D II"), ("Bundesverfassungsgericht", "B U N D AX S F EH RV F A S U NG S G AX R I C T"),
                  ("Haustür", "H AU S T YY RV"), ("schön", "SH OE N")],
        .norwegian: [("jeg", "J AEJ"), ("og", "OA"), ("Oslo", "OH SJ L OH")],
        .turkish: [("dağlara", "D AA L A R A"), ("Ankara'da", "A N K A R A D A"), ("çiçek", "TSH I TSH E K")],
    ]

    /// The phones the labeller gives a word (`-(.+?)\+` of each label, pauses aside), as test_more_langs.py reads them.
    func phones(_ word: String, _ language: TrainingLanguage) throws -> String {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-readings-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let root = TrainingRoot(dir)
        try Labels.prepare(root, language)
        let ssml = dir.appendingPathComponent("w.ssml"), out = dir.appendingPathComponent("o", isDirectory: true)
        try TrainingRoot.makeDirectory(out)
        try TrainingText.ssml([word], language).write(to: ssml, atomically: true, encoding: .utf8)
        _ = try Labels.run(root, language, ssml: ssml, out: out, prefix: "u")
        let rx = try NSRegularExpression(pattern: #"-(.+?)\+"#)
        var phones: [String] = []
        for f in try FileManager.default.contentsOfDirectory(atPath: out.path).sorted() where f.hasSuffix(".lab") {
            for line in try String(contentsOf: out.appendingPathComponent(f), encoding: .utf8).split(separator: "\n") {
                let s = String(line)
                if let m = rx.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)), let r = Range(m.range(at: 1), in: s), s[r] != "pau" {
                    phones.append(String(s[r]))
                }
            }
        }
        return phones.joined(separator: " ")
    }

    func testPublishedPacksReadAsTheOriginal() throws {
        guard let dir = ProcessInfo.processInfo.environment["FASIH_LANGUAGE_PACKS"] else { throw XCTSkip("set FASIH_LANGUAGE_PACKS") }
        let list = VoiceLibrary.shared.bundledPackList.voices.filter(\.isLanguagePack)
        for language in [TrainingLanguage.german, .norwegian, .turkish] {
            let entry = try XCTUnwrap(list.first { LanguagePacks.language(of: $0) == language.rawValue })
            let zip = URL(fileURLWithPath: dir).appendingPathComponent("Fasih-language-\(language.rawValue).zip")
            // the download as the list describes it
            let bytes = try Data(contentsOf: zip)
            XCTAssertEqual(SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(), entry.dataSha256, language.rawValue)
            XCTAssertEqual(bytes.count, entry.size)
            try LanguagePacks.install(entry, zip: zip)
            let data = try XCTUnwrap(LanguagePacks.dataFolder(for: language.rawValue))
            // every FST mapped; byte for byte the tool's, when its output is given (FASIH_FST_MAP_REF/<Language>/*.fst)
            let fsts = try FileManager.default.contentsOfDirectory(atPath: data.path).filter { $0.hasSuffix(".fst") }
            XCTAssertGreaterThan(fsts.count, 8)
            for f in fsts {
                let mine = try Data(contentsOf: data.appendingPathComponent(f))
                XCTAssertTrue(FSTMap.isMapped(mine), f)
                if let ref = ProcessInfo.processInfo.environment["FASIH_FST_MAP_REF"] {
                    let theirs = try Data(contentsOf: URL(fileURLWithPath: ref).appendingPathComponent("\(language.rawValue)/\(f)"))
                    XCTAssertEqual(mine, theirs, "\(language.rawValue)/\(f)")
                }
            }
            for (word, want) in Self.readings[language] ?? [] {
                XCTAssertEqual(try phones(word, language), want, "\(language.rawValue) \(word)")
            }
        }
    }
}
