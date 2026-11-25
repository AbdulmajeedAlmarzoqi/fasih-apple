import Foundation
import XCTest
@testable import FasihPBT
import FasihTextSupport

/// The user dictionary's API: reading and writing user-dic.json as the NVDA add-on does,
/// editing, and matching.
final class UserDictionaryTests: XCTestCase {
    let fileURL = Fixtures.userConfig.appendingPathComponent(UserDictionary.fileName)

    func tmp(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("pbt-\(UUID().uuidString)-\(name)")
    }

    func testFileRoundTripIsByteIdentical() throws {
        // Tests/Corpus/pbt_userdic/user-dic.json was written by Python's
        // json.dump(entries, f, ensure_ascii=False, indent=1), as the NVDA dialog saves it
        let entries = try UserDictionary.readEntries(contentsOf: fileURL)
        XCTAssertEqual(entries.count, 27)
        let doc = UserDictionaryDocument(entries: entries)
        XCTAssertEqual(doc.jsonData(), try Data(contentsOf: fileURL))
    }

    func testJSONEscapesLikePython() {
        let doc = UserDictionaryDocument(entries: [
            UserDictionaryEntry(original: "a\"b\\c/d", replacement: "x\ny\tz\u{01}\u{1F}\u{7F}\u{2028}é"),
            UserDictionaryEntry(original: "ب", replacement: "ب\u{064E}"),
        ])
        // json.dumps(..., ensure_ascii=False, indent=1)
        let want = "[\n {\n  \"original\": \"a\\\"b\\\\c/d\",\n  \"replacement\": \"x\\ny\\tz\\u0001\\u001f\u{7F}\u{2028}é\"\n },\n {\n  \"original\": \"ب\",\n  \"replacement\": \"ب\u{064E}\"\n }\n]"
        XCTAssertTrue(String(decoding: doc.jsonData(), as: UTF8.self).unicodeScalars.elementsEqual(want.unicodeScalars))
        XCTAssertEqual(String(decoding: UserDictionaryDocument().jsonData(), as: UTF8.self), "[]")
        // and it reads back
        XCTAssertEqual(try UserDictionary.parseEntries(doc.jsonData()), doc.entries)
    }

    func testEditingLikeTheNVDADialog() throws {
        var doc = UserDictionaryDocument()
        XCTAssertEqual(doc.add(original: " جبران ", replacement: " جُبْرَان "), 0)
        XCTAssertEqual(doc.entries, [UserDictionaryEntry(original: "جبران", replacement: "جُبْرَان")])
        XCTAssertNil(doc.add(original: "  ", replacement: "x"))
        XCTAssertNil(doc.add(original: "x", replacement: ""))
        XCTAssertEqual(doc.add(original: "NVDA", replacement: "إِنْ فِي دِي إِيه"), 1)
        // the same original replaces the old entry, and goes last
        XCTAssertEqual(doc.add(original: "جبران", replacement: "جِبْرَان"), 1)
        XCTAssertEqual(doc.entries.map(\.original), ["NVDA", "جبران"])
        XCTAssertEqual(doc.entries[1].replacement, "جِبْرَان")
        XCTAssertTrue(doc.edit(at: 0, original: "nvda ", replacement: "x"))
        XCTAssertEqual(doc.entries[0], UserDictionaryEntry(original: "nvda", replacement: "x"))
        XCTAssertFalse(doc.edit(at: 5, original: "a", replacement: "b"))
        XCTAssertFalse(doc.edit(at: 0, original: "", replacement: "b"))
        doc.remove(at: 0)
        doc.remove(at: 7)
        XCTAssertEqual(doc.entries.map(\.original), ["جبران"])

        let url = tmp("user-dic.json")
        defer { try? FileManager.default.removeItem(at: url) }
        try doc.write(to: url)
        XCTAssertEqual(UserDictionaryDocument(contentsOf: url), doc)
        XCTAssertEqual(UserDictionary(contentsOf: url).applyUserDictionary("قرأت لجبران"), "قرأت لجِبْرَان")
        XCTAssertEqual(doc.compiled().applyUserDictionary("وجبران"), "وجِبْرَان")
    }

    func testReadingMalformedFiles() throws {
        func load(_ json: String) -> (pipeline: [UserDictionaryEntry]?, dialog: [UserDictionaryEntry]) {
            let data = Data(json.utf8)
            return ((try? UserDictionary.parseEntries(data)), UserDictionaryDocument(data: data).entries)
        }
        let ok = UserDictionaryEntry(original: "a", replacement: "b")
        XCTAssertEqual(load(#"[{"original": "a", "replacement": "b"}]"#).pipeline, [ok])
        // a missing key is "" for the pipeline (then skipped), and the dialog leaves the entry out
        let missing = load(#"[{"original": "a"}, {"original": "a", "replacement": "b", "x": 1}]"#)
        XCTAssertEqual(missing.pipeline, [UserDictionaryEntry(original: "a", replacement: ""), ok])
        XCTAssertEqual(missing.dialog, [ok])
        // a non-string original makes Python's load_user_dictionary fail as a whole
        XCTAssertNil(load(#"[{"original": 5, "replacement": "b"}, {"original": "a", "replacement": "b"}]"#).pipeline)
        XCTAssertNil(load(#"{"original": "a", "replacement": "b"}"#).pipeline)
        XCTAssertNil(load(#"[["a", "b"]]"#).pipeline)
        XCTAssertEqual(load(#"[["a", "b"]]"#).dialog, [])
        XCTAssertNil(load("\u{FEFF}[]").pipeline)  // json.loads: Unexpected UTF-8 BOM
        XCTAssertNil(load("[] x").pipeline)
        XCTAssertNil(load("[{\"original\": \"a\u{01}\", \"replacement\": \"b\"}]").pipeline)  // control character
        // duplicate keys: the last one wins, as in a Python dict
        XCTAssertEqual(load(#"[{"original": "x", "replacement": "b", "original": "a"}]"#).pipeline, [ok])
        XCTAssertEqual(load("[{\"original\": \"\\u0628\\ud83d\\ude00\", \"replacement\": \"b\"}]").pipeline?.first?.original, "\u{0628}\u{1F600}")
        // a missing file is an empty dictionary
        XCTAssertTrue(UserDictionary(configDirectory: tmp("none")).isEmpty)
        XCTAssertEqual(try UserDictionary.readEntries(contentsOf: tmp("none.json")), [])
    }

    func testOrderAndMatching() {
        // longer originals first (by the raw length, before stripping), ties in file order
        let u = UserDictionary(entries: [
            UserDictionaryEntry(original: "جبران", replacement: "١"),
            UserDictionaryEntry(original: "جبران خليل جبران", replacement: "٢"),
            UserDictionaryEntry(original: "  ", replacement: "x"),
            UserDictionaryEntry(original: "\u{064E}", replacement: "x"),
            UserDictionaryEntry(original: "C++", replacement: "سي"),
        ])
        XCTAssertEqual(u.rules.map(\.original), ["جبران خليل جبران", "جبران", "C++"])
        XCTAssertEqual(u.applyUserDictionary("جبران خليل جبران وجبران"), "٢ و١")
        XCTAssertEqual(u.applyUserDictionary("c++ aC++"), "سي aC++")
        XCTAssertTrue(u.rules[1].pattern.hasPrefixGroup)
        XCTAssertFalse(u.rules[2].pattern.hasPrefixGroup)
        XCTAssertEqual(UserDictionary.empty.applyUserDictionary("نص"), "نص")
    }

    func testIgnoreCaseIsPythons() {
        // Python's re.IGNORECASE: simple lowercase plus re._casefix, not ICU's full folding
        let u = UserDictionary(entries: [
            UserDictionaryEntry(original: "strasse", replacement: "S"),
            UserDictionaryEntry(original: "kilo", replacement: "K"),
            UserDictionaryEntry(original: "σοφία", replacement: "G"),
        ])
        XCTAssertEqual(u.applyUserDictionary("STRASSE straße"), "S straße")
        XCTAssertEqual(u.applyUserDictionary("\u{212A}ILO \u{017F}"), "K \u{017F}")
        XCTAssertEqual(u.applyUserDictionary("ΣΟΦΊΑ ςοφία"), "G G")
    }
}
