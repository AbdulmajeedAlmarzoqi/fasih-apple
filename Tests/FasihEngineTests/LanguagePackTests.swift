@testable import FasihKit
import FasihEngine
import Foundation
import XCTest

/// Fasih 2.2's language packs (German, Norwegian, Turkish) in the app: their FSTs converted for the engine to map,
/// what a pack may hold, the install and its checks, which packs the engine is given, the Turkish of RHVoice's
/// catalogue left out while a Fasih Turkish voice is installed, and how the system lists the voices.
final class LanguagePackTests: XCTestCase {
    override class func setUp() { EngineTests.setUp() }

    var paths: FasihPaths { .shared }
    let fm = FileManager.default

    override func tearDown() {
        // the support folder is the whole test run's: what a test installs goes
        for n in LanguagePacks.names { LanguagePacks.remove(n) }
        for id in ["test-german", "test-turkish", "test-arabic"] { try? fm.removeItem(at: paths.packs.appendingPathComponent(id)) }
        try? fm.removeItem(at: paths.catalogVoices.appendingPathComponent("turkish-emel"))
    }

    // MARK: - FSTs in the mapped layout (Tools/resources/fst_map.cpp)

    /// Two parts, as RHVoice's format allows, and the layout fst_map.cpp writes for them (its output, byte for byte).
    static let tinyFST = "0003016101620261620000000300000000020000000100020003000000020004000001000000000100000001000000000003000301000101780000000101000000010000000000020002"
    static let tinyMapped = "46415349484653540100000004030201020000000000000068000000000000000900000000000000030000000000000078000000000000008800000000000000a00000000000000004000000000000000100000000000000a800000000000000b0000000000000000003016101620261620000000000000000000000020000800200008003000000010000000200030002000000040000000000000003000300000101780000000000000080010000000000000002000200"

    static func data(hex: String) -> Data {
        var d = Data()
        var i = hex.startIndex
        while i < hex.endIndex {
            let j = hex.index(i, offsetBy: 2)
            d.append(UInt8(hex[i..<j], radix: 16)!)
            i = j
        }
        return d
    }

    func testFSTMappedAsTheToolWritesIt() throws {
        let mapped = try FSTMap.convert(Self.data(hex: Self.tinyFST))
        XCTAssertEqual(mapped, Self.data(hex: Self.tinyMapped))
        XCTAssertTrue(FSTMap.isMapped(mapped))
        XCTAssertFalse(FSTMap.isMapped(Self.data(hex: Self.tinyFST)))
        // a file is converted once; a converted one is left as it is
        let f = fm.temporaryDirectory.appendingPathComponent("fasih-fst-\(UUID().uuidString).fst")
        defer { try? fm.removeItem(at: f) }
        try Self.data(hex: Self.tinyFST).write(to: f)
        try FSTMap.convertFile(at: f)
        try FSTMap.convertFile(at: f)
        XCTAssertEqual(try Data(contentsOf: f), Self.data(hex: Self.tinyMapped))
    }

    func testDamagedFSTsAreRefused() {
        let good = Self.data(hex: Self.tinyFST)
        XCTAssertThrowsError(try FSTMap.convert(good.prefix(good.count - 3))) { XCTAssertTrue("\($0)".hasPrefix("truncated")) }
        XCTAssertThrowsError(try FSTMap.convert(good + Data([0]))) { XCTAssertEqual($0 as? FSTMap.Failure, .trailingBytes) }
        // an arc to state 9 of three
        var bad = good
        bad[21] = 9
        XCTAssertThrowsError(try FSTMap.convert(bad)) { XCTAssertEqual($0 as? FSTMap.Failure, .arcToNowhere) }
        XCTAssertThrowsError(try FSTMap.convert(Data()))
    }

    // MARK: - what a pack may hold

    func testLanguagePackMembers() throws {
        XCTAssertNoThrow(try VoicePackMembers.checkLanguage(["data/language.info", "data/lex.fst", "data/userdict/src/dict.txt", "NOTICE.md", "data/"]))
        for bad in ["variants/base.data", "fasih-voice.json", "README.md", "lex.fst", "../data/x", "/data/x", "data/../../x", "C:/x"] {
            XCTAssertThrowsError(try VoicePackMembers.checkLanguage(["data/language.info", bad]), bad)
        }
        XCTAssertThrowsError(try VoicePackMembers.checkLanguage((0...5000).map { "data/\($0).txt" }))
    }

    func testLanguageNamesAndCodes() {
        XCTAssertEqual(LanguagePacks.language(for: "German"), "German")
        XCTAssertEqual(LanguagePacks.language(for: "german"), "German")
        XCTAssertEqual(LanguagePacks.language(for: "de"), "German")
        XCTAssertEqual(LanguagePacks.language(for: "nb"), "Norwegian")
        XCTAssertEqual(LanguagePacks.language(for: "no"), "Norwegian")
        XCTAssertEqual(LanguagePacks.language(for: "nn"), "Norwegian")
        XCTAssertEqual(LanguagePacks.language(for: "tr"), "Turkish")
        for other in ["ar", "Arabic", "en", "EnglishGB", "fr", "ru", "ArabicEnglish", ""] { XCTAssertNil(LanguagePacks.language(for: other), other) }
        XCTAssertEqual(VoiceLibrary.voiceLanguages, ["Arabic", "English", "French", "EnglishGB", "ArabicEnglish", "German", "Norwegian", "Turkish"])
    }

    /// The bundled voice list knows the three packs (for a voice installed offline from a file, the list says where its
    /// language is); none of them is listed as a voice.
    func testTheBundledListHasTheLanguagePacks() {
        let packs = VoiceLibrary.shared.bundledPackList.voices.filter(\.isLanguagePack)
        XCTAssertEqual(packs.compactMap(LanguagePacks.language(of:)).sorted(), ["German", "Norwegian", "Turkish"])
        for p in packs {
            XCTAssertEqual(p.dataSha256?.count, 64, p.id)
            XCTAssertTrue(p.dataUrl.hasPrefix("https://github.com/riadassoum/Fasih/releases/download/voices/Fasih-language-"), p.id)
        }
    }

    // MARK: - installing a pack

    func entry(_ language: String) -> VoicePack {
        VoicePack(id: language.lowercased(), name: language, name_ar: language, gender: "", description: "", version: "1.0",
                  dataUrl: "", dataMd5: "", size: 1, language: language, quality: "compact", kind: "language")
    }

    func packZip(_ members: [(String, Data)]) throws -> URL {
        let url = fm.temporaryDirectory.appendingPathComponent("fasih-language-\(UUID().uuidString).zip")
        let w = try ZipWriter(url: url)
        for (p, d) in members { try w.addData(d, as: p) }
        try w.finish()
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func languageInfo(_ name: String, dataOnly: Bool = true) -> Data {
        Data("name=\(name)\n\(dataOnly ? "data_only=true\n" : "")format=1\nrevision=1\n".utf8)
    }

    func testInstallChecksTheLanguageAndMapsItsFSTs() throws {
        let zip = try packZip([("data/language.info", languageInfo("German")), ("data/lex.fst", Self.data(hex: Self.tinyFST)),
                               ("data/compound.txt", Data("min 4\n".utf8)), ("NOTICE.md", Data("# Fasih German language\n".utf8))])
        XCTAssertFalse(LanguagePacks.isInstalled("German"))
        try LanguagePacks.install(entry("German"), zip: zip)
        let data = try XCTUnwrap(LanguagePacks.dataFolder(for: "de"))
        XCTAssertEqual(data.lastPathComponent, "data")
        XCTAssertEqual(data.deletingLastPathComponent().lastPathComponent, "German")
        XCTAssertEqual(try Data(contentsOf: data.appendingPathComponent("lex.fst")), Self.data(hex: Self.tinyMapped))
        XCTAssertTrue(fm.fileExists(atPath: data.deletingLastPathComponent().appendingPathComponent("NOTICE.md").path))
        XCTAssertEqual(LanguagePacks.installed.map(\.id), ["german"])
        XCTAssertEqual(LanguagePacks.installedVersion(of: "German"), "1.0")
        XCTAssertEqual(VoiceLibrary.languages, VoiceLibrary.bundledLanguages + ["German"])
        // an update replaces it
        var newer = entry("German")
        newer.version = "1.1"
        try LanguagePacks.install(newer, zip: zip)
        XCTAssertEqual(LanguagePacks.installedVersion(of: "de"), "1.1")
        XCTAssertFalse(try fm.contentsOfDirectory(atPath: paths.languagePacks.path).contains { $0.hasSuffix(".new") })
        LanguagePacks.remove("German")
        XCTAssertFalse(LanguagePacks.isInstalled("German"))
        XCTAssertEqual(VoiceLibrary.languages, VoiceLibrary.bundledLanguages)
    }

    func testInstallRefusesWhatIsNotTheLanguage() throws {
        // another language under its name: Fasih's own Arabic must never be replaced by a download
        let arabic = try packZip([("data/language.info", languageInfo("Arabic"))])
        XCTAssertThrowsError(try LanguagePacks.install(entry("German"), zip: arabic)) {
            XCTAssertEqual($0 as? LanguagePacks.Failure, .notTheLanguage("German"))
        }
        XCTAssertThrowsError(try LanguagePacks.install(entry("Arabic"), zip: arabic)) {
            XCTAssertEqual($0 as? LanguagePacks.Failure, .unknownLanguage("Arabic"))
        }
        // a language that is not data only
        let code = try packZip([("data/language.info", languageInfo("Turkish", dataOnly: false))])
        XCTAssertThrowsError(try LanguagePacks.install(entry("Turkish"), zip: code))
        // a member that is not a language's: nothing is unpacked
        let extra = try packZip([("data/language.info", languageInfo("Turkish")), ("variants/base.data", Data([1]))])
        XCTAssertThrowsError(try LanguagePacks.install(entry("Turkish"), zip: extra)) {
            guard case ZipArchive.ZipError.unsafePath = $0 else { return XCTFail("\($0)") }
        }
        // a damaged FST
        let damaged = try packZip([("data/language.info", languageInfo("Turkish")), ("data/g2p.fst", Data([0, 1, 2]))])
        XCTAssertThrowsError(try LanguagePacks.install(entry("Turkish"), zip: damaged))
        XCTAssertTrue(LanguagePacks.installed.isEmpty)
        XCTAssertFalse(try fm.contentsOfDirectory(atPath: paths.languagePacks.path).contains { $0.hasSuffix(".new") })
    }

    // MARK: - the engine's languages

    /// A downloaded voice as VoiceStore leaves it (pack.json with the language's code, its model).
    func installVoice(_ id: String, language: String) throws {
        let d = paths.packs.appendingPathComponent(id)
        try fm.createDirectory(at: d.appendingPathComponent("variants"), withIntermediateDirectories: true)
        try fm.createDirectory(at: d.appendingPathComponent("data"), withIntermediateDirectories: true)
        try Data([0]).write(to: d.appendingPathComponent("variants/base.data"))
        try Data("name=\(id)\nlanguage=\(language)\n".utf8).write(to: d.appendingPathComponent("data/voice.info"))
        var p = entry(id)
        p.kind = nil
        p.language = VoiceLibrary.code(forLanguageName: language)
        try JSONEncoder().encode(p).write(to: d.appendingPathComponent("pack.json"))
    }

    /// An RHVoice catalogue voice, as VoiceStore leaves it.
    func installCatalogVoice(language: String, voice: String) throws {
        let d = paths.catalogVoices.appendingPathComponent("\(language.lowercased())-\(voice.lowercased())")
        try fm.createDirectory(at: d.appendingPathComponent("data"), withIntermediateDirectories: true)
        try fm.createDirectory(at: d.appendingPathComponent("langdata"), withIntermediateDirectories: true)
        let info = CatalogVoiceInfo(languageID: language.lowercased(), languageName: language, voiceID: voice.lowercased(),
                                    voiceName: voice, version: "4.0", languageVersion: "1.8")
        try JSONEncoder().encode(info).write(to: d.appendingPathComponent("info.json"))
    }

    func installPack(_ language: String) throws {
        try LanguagePacks.install(entry(language), zip: try packZip([("data/language.info", languageInfo(language))]))
    }

    /// A pack is given to the engine only while a voice of its language is installed, and only once it is installed.
    func testThePackOfTheVoicesLanguagesIsGiven() throws {
        let library = VoiceLibrary.shared
        let quality = VoiceQuality()
        let before = library.generation(quality: quality)
        try installPack("German")
        XCTAssertNotEqual(library.generation(quality: quality), before, "a pack installed makes the engine again")
        XCTAssertEqual(library.languagePacksInUse, [], "no German voice yet")
        XCTAssertFalse(library.resourcePaths(quality: quality, write: false).contains { $0.contains("/Languages/") })
        try installVoice("test-german", language: "German")
        XCTAssertEqual(library.languagePacksInUse, ["German"])
        let given = library.resourcePaths(quality: quality, write: false)
        let german = try XCTUnwrap(LanguagePacks.dataFolder(for: "German")).path
        XCTAssertEqual(given.firstIndex(of: german), VoiceLibrary.bundledLanguages.count, "after the bundled languages, before the voices")
        XCTAssertTrue(library.isAvailable(try XCTUnwrap(library.allVoices.first { $0.id == "test-german" })))
        // a voice whose pack is missing is not offered to the system
        LanguagePacks.remove("German")
        XCTAssertEqual(library.languagePacksInUse, [])
        XCTAssertFalse(library.isAvailable(try XCTUnwrap(library.allVoices.first { $0.id == "test-german" })))
        XCTAssertNil(SystemVoices.engineVoice(forIdentifier: SystemVoices.prefix + "test-german"))
        XCTAssertFalse(SystemVoices.providerVoices().contains { $0.identifier.hasSuffix(".test-german") })
    }

    /// Fasih's Turkish and RHVoice's Turkish share a name: while a Fasih Turkish voice is installed, Fasih's is given and
    /// RHVoice's voices of that language are left out; without one, RHVoice's speak as before.
    func testRHVoicesTurkishGivesWayToFasihsWhileAFasihTurkishVoiceIsInstalled() throws {
        let library = VoiceLibrary.shared
        let quality = VoiceQuality()
        try installCatalogVoice(language: "Turkish", voice: "Emel")
        let emel = try XCTUnwrap(library.installedCatalogVoices.first { $0.voiceName == "Emel" })
        let emelData = paths.catalogVoices.appendingPathComponent("turkish-emel/data").path
        let emelLanguage = paths.catalogVoices.appendingPathComponent("turkish-emel/langdata").path
        func given() -> [String] { library.resourcePaths(quality: quality, write: false) }
        // the pack alone (for the trainer, or left by a deleted voice): RHVoice's Turkish speaks
        try installPack("Turkish")
        XCTAssertFalse(library.isShadowed(emel))
        XCTAssertTrue(given().contains(emelData) && given().contains(emelLanguage))
        XCTAssertFalse(given().contains { $0.hasSuffix("/Languages/Turkish/data") })
        // a Fasih Turkish voice: its language, and RHVoice's Turkish voices left out
        try installVoice("test-turkish", language: "Turkish")
        XCTAssertTrue(library.isShadowed(emel))
        XCTAssertTrue(given().contains { $0.hasSuffix("/Languages/Turkish/data") })
        XCTAssertFalse(given().contains(emelData) || given().contains(emelLanguage))
        XCTAssertEqual(library.availableCatalogVoices.map(\.voiceName), [])
        XCTAssertNil(SystemVoices.engineVoice(forIdentifier: SystemVoices.identifier(for: emel)))
        XCTAssertFalse(SystemVoices.providerVoices().contains { $0.identifier == SystemVoices.identifier(for: emel) })
        // the Fasih voice deleted: Emel speaks again
        try fm.removeItem(at: paths.packs.appendingPathComponent("test-turkish"))
        XCTAssertFalse(library.isShadowed(emel))
        XCTAssertTrue(given().contains(emelData))
        XCTAssertEqual(SystemVoices.engineVoice(forIdentifier: SystemVoices.identifier(for: emel)), "Emel")
    }

    /// Fasih 2.23's four cases (tests/test_more_langs.py, issue 13), each with a Fasih Arabic voice beside them: both
    /// Turkish voices (RHVoice's language and voice left out), only Fasih's pack (RHVoice's as before), no Fasih pack
    /// (unchanged), only Fasih's.
    func testTurkishCasesOfFasih223() throws {
        let library = VoiceLibrary.shared
        let quality = VoiceQuality()
        func given() -> [String] { library.resourcePaths(quality: quality, write: false) }
        let emelData = paths.catalogVoices.appendingPathComponent("turkish-emel/data").path
        let emelLanguage = paths.catalogVoices.appendingPathComponent("turkish-emel/langdata").path
        func check(fasih: Bool, rhvoice: Bool, _ what: String) {
            let g = given()
            XCTAssertEqual(g.contains { $0.hasSuffix("/Languages/Turkish/data") }, fasih, "\(what): Fasih's Turkish")
            XCTAssertEqual(g.contains(emelData), rhvoice, "\(what): RHVoice's Turkish voice")
            XCTAssertEqual(g.contains(emelLanguage), rhvoice, "\(what): RHVoice's Turkish language")
            XCTAssertEqual(Array(g.prefix(VoiceLibrary.bundledLanguages.count)).map { URL(fileURLWithPath: $0).lastPathComponent },
                           VoiceLibrary.bundledLanguages, "\(what): Fasih's own languages")
            XCTAssertTrue(library.allVoices.contains { $0.id == "test-arabic" }, "\(what): the Arabic voice")
        }
        try installVoice("test-arabic", language: "Arabic")
        try installCatalogVoice(language: "Turkish", voice: "Emel")
        check(fasih: false, rhvoice: true, "no Fasih pack")
        try installPack("Turkish")
        check(fasih: false, rhvoice: true, "only Fasih's pack")
        try installVoice("test-turkish", language: "Turkish")
        check(fasih: true, rhvoice: false, "both voices")
        try fm.removeItem(at: paths.catalogVoices.appendingPathComponent("turkish-emel"))
        check(fasih: true, rhvoice: false, "only Fasih's")
        XCTAssertTrue(library.isAvailable(try XCTUnwrap(library.allVoices.first { $0.id == "test-turkish" })))
    }

    /// Fasih 2.23 (1a7d557, tests/test_more_langs.py): a Fasih Turkish voice keeps RHVoice's Turkish language and voices
    /// out even without Fasih's language pack (the two Turkish languages share a name, and one side's voices read with
    /// the other's language cannot be understood); the Fasih voice itself speaks once its pack is installed.
    func testAFasihTurkishVoiceWithoutItsPackStillKeepsRHVoicesTurkishOut() throws {
        let library = VoiceLibrary.shared
        let quality = VoiceQuality()
        func given() -> [String] { library.resourcePaths(quality: quality, write: false) }
        let emelData = paths.catalogVoices.appendingPathComponent("turkish-emel/data").path
        let emelLanguage = paths.catalogVoices.appendingPathComponent("turkish-emel/langdata").path
        try installVoice("test-arabic", language: "Arabic")
        try installCatalogVoice(language: "Turkish", voice: "Emel")
        try installVoice("test-turkish", language: "Turkish")
        XCTAssertFalse(LanguagePacks.isInstalled("Turkish"))
        let emel = try XCTUnwrap(library.installedCatalogVoices.first { $0.voiceName == "Emel" })
        XCTAssertTrue(library.isShadowed(emel))
        XCTAssertEqual(library.availableCatalogVoices.map(\.voiceName), [])
        XCTAssertFalse(given().contains(emelData) || given().contains(emelLanguage), "RHVoice's language and voice left out")
        XCTAssertFalse(given().contains { $0.hasSuffix("/Languages/Turkish/data") }, "Fasih's language is not installed")
        XCTAssertEqual(library.languagePacksInUse, [])
        XCTAssertTrue(library.allVoices.contains { $0.id == "test-arabic" })
        XCTAssertFalse(library.isAvailable(try XCTUnwrap(library.allVoices.first { $0.id == "test-turkish" })))
        XCTAssertFalse(SystemVoices.providerVoices().contains { $0.identifier == SystemVoices.identifier(for: emel) })
        // its pack installed: Fasih's Turkish is given, RHVoice's stays out
        try installPack("Turkish")
        XCTAssertTrue(given().contains { $0.hasSuffix("/Languages/Turkish/data") })
        XCTAssertFalse(given().contains(emelData) || given().contains(emelLanguage))
        // the Fasih voice deleted, the pack left: RHVoice's Turkish speaks again
        try fm.removeItem(at: paths.packs.appendingPathComponent("test-turkish"))
        XCTAssertFalse(library.isShadowed(emel))
        XCTAssertTrue(given().contains(emelData) && given().contains(emelLanguage))
        XCTAssertFalse(given().contains { $0.hasSuffix("/Languages/Turkish/data") })
    }

    /// Fasih 2.23: a language's name is compared in any case, the catalogue's and the Fasih voice's alike.
    func testLanguageNamesAreComparedInAnyCase() throws {
        let library = VoiceLibrary.shared
        try installCatalogVoice(language: "Turkish", voice: "Emel")
        let upper = CatalogVoiceInfo(languageID: "TURKISH", languageName: "TURKISH", voiceID: "emel", voiceName: "Emel",
                                     version: "4.0", languageVersion: "1.8")
        XCTAssertFalse(library.isShadowed(upper))
        // a Fasih voice whose list entry gives its language in another case ("turkish", "TR")
        for language in ["turkish", "TR"] {
            let d = paths.packs.appendingPathComponent("test-turkish")
            try installVoice("test-turkish", language: "Turkish")
            var p = try JSONDecoder().decode(VoicePack.self, from: Data(contentsOf: d.appendingPathComponent("pack.json")))
            p.language = language
            try JSONEncoder().encode(p).write(to: d.appendingPathComponent("pack.json"))
            XCTAssertTrue(library.isShadowed(upper), language)
            XCTAssertEqual(library.availableCatalogVoices.map(\.voiceName), [], language)
            try fm.removeItem(at: d)
        }
        XCTAssertFalse(library.isShadowed(upper))
    }

    // MARK: - voices from files, and the system's languages

    /// A German voice from a file is accepted (its pack is installed with it); a language Fasih has no data for is not.
    func testVoiceFilesOfPackLanguages() throws {
        func candidate(_ language: String) throws -> VoicePackFile.Candidate {
            let zip = try packZip([("data/voice.info", Data("name=Hans\nlanguage=\(language)\ngender=male\n".utf8)),
                                   ("variants/base.data", Data([1, 2, 3]))])
            return try VoicePackFile.inspect(zip)
        }
        XCTAssertEqual(try candidate("German").pack.language, "de")
        XCTAssertEqual(try candidate("Norwegian").pack.language, "nb")
        XCTAssertEqual(try candidate("Turkish").pack.language, "tr")
        XCTAssertEqual(try candidate("Turkish").languageName, "Turkish")
        XCTAssertThrowsError(try candidate("Russian")) { XCTAssertEqual($0 as? VoicePackFile.Problem, .unknownLanguage("Russian")) }
    }

    /// German in its countries, Norwegian filed under Bokmål (nb-NO, as Apple's Norwegian voices are) and reading text
    /// marked no or nn, Turkish in Turkey.
    func testSystemLanguages() {
        XCTAssertEqual(SystemVoices.languages(code: "de", region: nil).primary, "de-DE")
        XCTAssertTrue(SystemVoices.languages(code: "de", region: nil).supported.contains("de-AT"))
        XCTAssertEqual(SystemVoices.languages(code: "nb", region: nil).primary, "nb-NO")
        XCTAssertEqual(Set(SystemVoices.languages(code: "nb", region: nil).supported), ["nb", "nb-NO", "no", "no-NO", "nn", "nn-NO"])
        XCTAssertEqual(SystemVoices.languages(code: "tr", region: nil).primary, "tr-TR")
        XCTAssertEqual(SystemVoices.languages(code: "tr", region: "TR").supported, ["tr-TR", "tr"])
    }
}
