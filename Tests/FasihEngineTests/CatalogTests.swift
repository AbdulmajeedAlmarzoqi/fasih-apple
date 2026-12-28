@testable import FasihKit
import Foundation
import XCTest

/// Fasih 2.2's voice list and pack checks: language names turned into codes, language packs kept apart from the
/// voices, damaged members refused by their CRC, and only a voice's files allowed in a pack.
final class CatalogTests: XCTestCase {
    func pack(_ id: String, language: String?, kind: String? = nil) -> VoicePack {
        VoicePack(id: id, name: id, name_ar: id, gender: "", description: "", version: "1.0", dataUrl: "", dataMd5: "",
                  size: 1, language: language, kind: kind)
    }

    func testReleaseMetadataMatchesAssetsAndOrdersTiesByName() throws {
        let release = """
        {"assets":[
          {"name":"Fasih-voice-Alpha.zip","download_count":0,"created_at":"2026-01-01T12:15:30Z"},
          {"name":"Fasih-voice-Bravo.zip","download_count":10,"created_at":"2026-01-02T00:00:00Z"},
          {"name":"fasih-voice-charlie.zip","download_count":10,"created_at":"2026-01-03T00:00:00Z"},
          {"name":"Fasih-voice-Delta.zip","download_count":-1},
          {"name":"Fasih-sample-Alpha.wav","download_count":100}
        ]}
        """
        let stats = try VoiceCatalogStatistics(release: Data(release.utf8))
        let packs = [("Charlie", 3), ("Delta", 0), ("Bravo", 3), ("Alpha", 4)].map { name, size in
            var p = pack(name.lowercased(), language: "ar")
            p.name = name
            p.dataUrl = "https://example.org/Fasih-voice-\(name).zip"
            p.size = size
            return p
        }
        func sorted(_ order: VoiceCatalogStatistics.Order) -> [String] {
            stats.sorted(packs, by: order, name: \.name).map(\.name)
        }
        XCTAssertEqual(stats[packs[0]]?.downloads, 10)
        XCTAssertNil(stats[packs[1]])
        XCTAssertEqual(sorted(.name), ["Alpha", "Bravo", "Charlie", "Delta"])
        XCTAssertEqual(sorted(.downloads), ["Bravo", "Charlie", "Alpha", "Delta"])
        XCTAssertEqual(sorted(.newest), ["Charlie", "Bravo", "Alpha", "Delta"])
        XCTAssertEqual(sorted(.smallest), ["Bravo", "Charlie", "Alpha", "Delta"])
    }

    func testLanguageNamesBecomeCodes() {
        XCTAssertEqual(pack("bassam", language: nil).assumedLanguage, "ar")
        XCTAssertEqual(pack("evan", language: nil).assumedLanguage, "en")
        XCTAssertEqual(pack("amy", language: "English").assumedLanguage, "en")
        XCTAssertEqual(pack("arthur", language: "EnglishGB").assumedLanguage, "en")
        XCTAssertEqual(pack("riad-premium", language: "ArabicEnglish").assumedLanguage, "ar")
        XCTAssertEqual(pack("gilles-premium", language: "French").assumedLanguage, "fr")
        XCTAssertEqual(pack("german", language: "German").assumedLanguage, "de")
        XCTAssertEqual(pack("norwegian", language: "Norwegian").assumedLanguage, "nb")
        XCTAssertEqual(pack("turkish", language: "Turkish").assumedLanguage, "tr")
        // an installed pack's own entry already holds a code
        XCTAssertEqual(pack("x", language: "fr").assumedLanguage, "fr")
        XCTAssertEqual(pack("x", language: "ar").assumedLanguage, "ar")
    }

    /// Fasih 2.22 (0fa80a8, `_safe_id`): a voice list cannot steer where a voice is installed. Every published entry of
    /// the bundled list (offline) has a SHA-256 and names its folders safely; an id or name with a path in it is refused.
    func testIdsCannotSteerTheInstallFolder() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources/FasihData/catalog.json")
        struct Catalog: Decodable { var packs: VoiceLibrary.PackList }
        let packs = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url)).packs.voices
        XCTAssertEqual(packs.count, 61)
        let voices = packs.filter(\.isVoice)
        XCTAssertTrue(voices.allSatisfy { $0.description_fr?.isEmpty == false && $0.sampleUrl?.hasPrefix("https://") == true })
        XCTAssertEqual(voices.first { $0.id == "tameem-premium" }?.quality, "premium")
        XCTAssertEqual(voices.first { $0.id == "nadine" }?.assumedLanguage, "fr")
        XCTAssertEqual(voices.first { $0.id == "saleh" }?.version, "1.0.1")
        XCTAssertEqual(voices.first { $0.id == "elise-premium" }?.assumedLanguage, "fr")
        XCTAssertTrue(packs.allSatisfy(\.hasSafeFolderNames), "\(packs.filter { !$0.hasSafeFolderNames }.map(\.id))")
        XCTAssertTrue(packs.allSatisfy { ($0.dataSha256 ?? "").range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil })
        for id in ["nour", "gilles-premium", "rawan-premium", "german", "voice-2"] {
            XCTAssertTrue(pack(id, language: nil).hasSafeFolderNames, id)
        }
        for id in ["../../x", "a/b", "a\\b", "..", ".hidden", "", "a..b", "nour\u{0}", "ü", "Nour"] {
            XCTAssertFalse(pack(id, language: nil).hasSafeFolderNames, id)
        }
        var named = pack("nour", language: nil)
        for name in ["../Nour", "Nour/x", "..", ".Nour", " ", "a:b"] {
            named.name = name
            XCTAssertFalse(named.hasSafeFolderNames, name)
        }
        named.name = "Gilles Premium"
        XCTAssertTrue(named.hasSafeFolderNames)
    }

    /// The live list as Fasih 2.2 publishes it: voices, and language packs with an empty gender and their own kind.
    /// The bundled list (offline) keeps each voice's published language: English and French voices are not Arabic.
    func testTheBundledListKeepsEachVoicesLanguage() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources/FasihData/catalog.json")
        struct Catalog: Decodable { var packs: VoiceLibrary.PackList }
        let packs = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url)).packs.voices
        let language = Dictionary(uniqueKeysWithValues: packs.map { ($0.id, $0.assumedLanguage) })
        XCTAssertEqual(language["amy"], "en")
        XCTAssertEqual(language["amy-premium"], "en")
        XCTAssertEqual(language["arthur"], "en")
        XCTAssertEqual(language["gilles-premium"], "fr")
        XCTAssertEqual(language["riad-premium"], "ar")
        XCTAssertEqual(language["khaled"], "ar")
        XCTAssertEqual(Set(packs.filter(\.isLanguagePack).map(\.id)), ["german", "norwegian", "turkish"])
    }

    func testTheVoiceListDecodesWithLanguagePacksApart() throws {
        let json = """
        {"version": 1, "voices": [
          {"id": "amy", "name": "Amy", "name_ar": "إيمي", "gender": "female", "quality": "compact", "language": "English",
           "version": "1.0", "author": "PlanetBlindTech", "description": "d", "dataUrl": "https://x/a.zip",
           "dataMd5": "oLl3lI0qkiYbAF8gdMhttw==", "dataSha256": "3790b70327d8cb3972e5c46bdb17d53d3cd147c3fe8402fa08d6eef22ff7c5e7",
           "size": 18326387, "sampleUrl": "https://x/a.wav"},
          {"id": "german", "name": "German", "name_ar": "الألمانية", "name_native": "Deutsch", "gender": "",
           "kind": "language", "language": "German", "quality": "compact", "version": "1.0", "author": "Riad Assoum",
           "description": "d", "dataUrl": "https://x/g.zip", "dataMd5": "VvCZjjFRDSGlY41N9KmmYQ==", "size": 2154155},
          {"id": "future", "name": "F", "name_ar": "F", "gender": "", "kind": "something-new", "version": "1",
           "description": "d", "dataUrl": "https://x/f.zip", "dataMd5": "", "size": 1}
        ]}
        """
        let list = try JSONDecoder().decode(VoiceLibrary.PackList.self, from: Data(json.utf8))
        XCTAssertEqual(list.voices.filter(\.isVoice).map(\.id), ["amy"])
        XCTAssertEqual(list.voices.filter(\.isLanguagePack).map(\.id), ["german"])
        let amy = list.voices[0]
        XCTAssertEqual(amy.dataSha256?.count, 64)
        XCTAssertEqual(amy.author, "PlanetBlindTech")
        XCTAssertEqual(list.voices[1].name_native, "Deutsch")
        // a pack's entry, saved with the new fields, reads back
        let again = try JSONDecoder().decode(VoicePack.self, from: JSONEncoder().encode(list.voices[1]))
        XCTAssertEqual(again.kind, "language")
    }

    func zip(_ entries: [(String, Data, Bool)]) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-crc-\(UUID().uuidString).zip")
        let w = try ZipWriter(url: url)
        for (path, data, compress) in entries { try w.addData(data, as: path, compress: compress) }
        try w.finish()
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    /// Flips one byte of an entry's stored bytes: the archive still opens, but the entry no longer matches its CRC.
    func corrupt(_ url: URL, find marker: Data) throws {
        var bytes = try Data(contentsOf: url)
        let r = try XCTUnwrap(bytes.range(of: marker))
        bytes[r.lowerBound] ^= 0x01
        try bytes.write(to: url)
    }

    func testAnEntryThatDoesNotMatchItsCRCIsDamaged() throws {
        let stored = Data("stored-recordings-0123456789".utf8)
        let url = try zip([("data/audio.opa", stored, false), ("data/voice.info", Data("name=X\n".utf8), true)])
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-crc-out-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: out) }
        XCTAssertNoThrow(try ZipArchive(url: url).extract(to: out), "an intact archive unpacks")
        try corrupt(url, find: Data("recordings".utf8))
        XCTAssertThrowsError(try ZipArchive(url: url).extract(to: out.appendingPathComponent("again"))) { e in
            guard case ZipArchive.ZipError.damaged(let p) = e else { return XCTFail("\(e)") }
            XCTAssertEqual(p, "data/audio.opa")
        }
        let archive = try ZipArchive(url: url)
        XCTAssertThrowsError(try archive.contents(ofPath: "data/audio.opa"))
        XCTAssertEqual(try archive.contents(ofPath: "data/voice.info"), Data("name=X\n".utf8))
    }

    func testOnlyAVoicesFilesMayBeInAPack() {
        for ok in ["data/voice.info", "data/24000/voice.data", "variants/base.data", "data/", "NOTICE.md", "README.md",
                   "LICENSE", "LICENSE.txt", "fasih-voice.json"] {
            XCTAssertNil(VoicePackMembers.problem(with: ok), ok)
        }
        XCTAssertEqual(VoicePackMembers.problem(with: "install.exe"), "not a voice file")
        XCTAssertEqual(VoicePackMembers.problem(with: "Name/data/voice.info"), "not a voice file")
        XCTAssertEqual(VoicePackMembers.problem(with: "../data/x"), "leaves the voice folder")
        XCTAssertEqual(VoicePackMembers.problem(with: "data/../../x"), "leaves the voice folder")
        XCTAssertEqual(VoicePackMembers.problem(with: "/etc/passwd"), "not a relative path")
        XCTAssertEqual(VoicePackMembers.problem(with: "C:/x"), "not a relative path")
        XCTAssertEqual(VoicePackMembers.problem(with: "data\\x"), "not a relative path")
        XCTAssertNoThrow(try VoicePackMembers.check(["data/voice.info", "variants/base.data", "NOTICE.md"]))
        XCTAssertThrowsError(try VoicePackMembers.check(["data/voice.info", "setup.sh"]))
        XCTAssertThrowsError(try VoicePackMembers.check((0...VoicePackMembers.maxMembers).map { "data/\($0)" }))
    }
}

/// How long unpacking a large premium pack takes with every member's CRC checked. Opt-in: FASIH_CRC_BENCH_ZIP.
final class CatalogBenchmarks: XCTestCase {
    func testUnpackingAPremiumPackWithCRCs() throws {
        guard let path = ProcessInfo.processInfo.environment["FASIH_CRC_BENCH_ZIP"] else { throw XCTSkip("set FASIH_CRC_BENCH_ZIP") }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-crc-bench-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        let start = Date()
        let archive = try ZipArchive(url: URL(fileURLWithPath: path))
        try VoicePackMembers.check(archive.entries.map(\.path))
        try archive.extract(to: out)
        print("unpacked \(archive.entries.count) members in \(String(format: "%.2f", Date().timeIntervalSince(start))) s")
    }
}
