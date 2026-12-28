@testable import FasihEngine
@testable import FasihKit
@testable import FasihNeural
import Foundation
import XCTest

/// Voice Details: the rows each kind of voice shows, a premium voice's row in brief, deleting what a voice learned, and
/// the comparison's folders. All in temporary folders, never the App Group.
final class VoiceDetailsTests: XCTestCase {
    func pack(_ id: String, premium: Bool = false, store: Bool = true, author: String? = nil) -> VoicePack {
        VoicePack(id: id, name: id.capitalized, name_ar: id, gender: "female", description: "", version: "2.1",
                  dataUrl: store ? "https://example.invalid/\(id).zip" : "", dataMd5: "", size: 1, language: "ar",
                  quality: premium ? "premium" : "compact", author: author)
    }

    func temporaryFolder(_ tag: String) throws -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceDetailsTests-\(tag)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    // MARK: - rows for each kind of voice

    func testAVoiceFromTheVoiceStore() {
        let p = pack("leen", premium: true, author: "Fasih")
        let f = VoiceDetails.facts(voice: p.voice, pack: p, bilingual: false, size: 180_000_000)
        XCTAssertEqual(f.kind, .premium)
        XCTAssertTrue(f.hasVoiceNetwork)
        XCTAssertTrue(f.isDeletable)
        XCTAssertEqual(f.language, "ar")
        XCTAssertEqual(f.gender, "female")
        XCTAssertEqual(f.rows, [.size(180_000_000), .version("2.1"), .source(.voiceStore), .author("Fasih")])
    }

    func testACompactVoiceFromAFileSaysWhatItsPackSays() {
        let p = pack("salem", store: false)
        let f = VoiceDetails.facts(voice: p.voice, pack: p, bilingual: true,
                                   meta: ["author": "  Salem  ", "license": "CC BY 4.0", "source": "recordings"], size: 20_000_000)
        XCTAssertEqual(f.kind, .compact)
        XCTAssertFalse(f.hasVoiceNetwork, "only premium voices learn a network")
        XCTAssertTrue(f.bilingual)
        XCTAssertEqual(f.rows, [.size(20_000_000), .version("2.1"), .source(.file), .author("Salem"),
                                .license(.stated("CC BY 4.0"))])
        // the catalogue's author comes first; empty fields are left out
        var q = p
        q.author = "Catalogue"
        let g = VoiceDetails.facts(voice: q.voice, pack: q, bilingual: false, meta: ["author": "File", "license": " "], size: nil)
        XCTAssertEqual(g.rows, [.version("2.1"), .source(.file), .author("Catalogue")])
    }

    func testAVoiceThatCameWithTheApp() {
        let aseel = FasihVoice(id: "aseel", name: "Aseel", nameArabic: "أصيل", gender: "male", language: "ar", description: "",
                               version: nil, bundled: true)
        let f = VoiceDetails.facts(voice: aseel, pack: nil, bilingual: false, size: 9_000_000)
        XCTAssertEqual(f.kind, .compact)
        XCTAssertFalse(f.isDeletable)
        XCTAssertEqual(f.rows, [.size(9_000_000), .source(.included)])
    }

    func testANeuralVoice() throws {
        let model = try XCTUnwrap(NeuralCatalog.item("mixer128"))
        let voice = NeuralVoiceInfo(id: NeuralVoiceInfo.id(model: model.id, speaker: 1), model: model, speaker: 1,
                                    name: "Mixer 2", nameArabic: "ميكسر 2", language: "ar")
        let f = VoiceDetails.facts(neural: voice, size: 120_000_000)
        XCTAssertEqual(f.kind, .neural)
        XCTAssertFalse(f.hasVoiceNetwork)
        XCTAssertFalse(f.isDeletable, "deleted with its model, in the Voice Store")
        XCTAssertNil(f.gender)
        XCTAssertEqual(f.rows, [.size(120_000_000), .model(model), .source(.neural), .license(.noncommercial(model.licenses))])
        XCTAssertFalse(model.licenses.isEmpty)
    }

    func testAnRHVoiceVoice() {
        let anna = CatalogVoiceInfo(languageID: "Russian", languageName: "Russian", voiceID: "Anna", voiceName: "Anna",
                                    version: "4.1", languageVersion: "4.3")
        let f = VoiceDetails.facts(catalog: anna, language: "ru", size: 30_000_000)
        XCTAssertEqual(f.kind, .rhvoice)
        XCTAssertTrue(f.isDeletable)
        XCTAssertEqual(f.language, "ru")
        XCTAssertEqual(f.rows, [.size(30_000_000), .version("4.1"), .source(.rhvoice)])
    }

    func testTinyVocaSpeakerBelongsToItsModel() throws {
        let model = try XCTUnwrap(TinyCatalogModel.all.first { $0.language == "ar" && $0.voices.count > 1 })
        let speaker = try XCTUnwrap(model.voices.first)
        let voice = TinyVoice(model: model, speaker: speaker)
        let facts = VoiceDetails.facts(tiny: voice)
        XCTAssertEqual(facts.kind, .tiny)
        XCTAssertTrue(voice.isMain)
        XCTAssertFalse(facts.isDeletable)
        XCTAssertFalse(facts.hasVoiceNetwork)
        XCTAssertEqual(facts.language, "ar")
        XCTAssertEqual(facts.bilingual, model.bilingual)
        XCTAssertTrue(facts.rows.contains(.size(model.size)))
        XCTAssertTrue(facts.rows.contains(.tinyModel(name: model.displayTitle)))
        XCTAssertTrue(facts.rows.contains(.source(.huggingFace)))
        XCTAssertTrue(facts.rows.contains(.author(model.author)))
        if let license = model.license, !license.isEmpty {
            XCTAssertTrue(facts.rows.contains(.modelLicense(license)))
        }
    }

    func testWhatAPackSaysOfItselfAndItsSize() throws {
        let folder = try temporaryFolder("meta")
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertEqual(VoiceDetails.meta(ofPack: folder), [:])
        try Data(#"{"author": "Riad", "license": "GPL-3.0", "version": 2, "tags": ["x"]}"#.utf8)
            .write(to: folder.appendingPathComponent("fasih-voice.json"))
        XCTAssertEqual(VoiceDetails.meta(ofPack: folder), ["author": "Riad", "license": "GPL-3.0", "version": "2"])
        let data = folder.appendingPathComponent("data")
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        try Data(count: 100_000).write(to: data.appendingPathComponent("units.bin"))
        let size = VoiceDetails.size(of: folder)
        XCTAssertGreaterThanOrEqual(size, 100_000)
        XCTAssertLessThan(size, 200_000)
    }

    // MARK: - the row in brief

    func testThePremiumRowSaysTheNetworkBriefly() {
        XCTAssertEqual(VoiceDetails.networkBadge(.learned, enabled: true), .on)
        XCTAssertNil(VoiceDetails.networkBadge(.learned, enabled: false), "learned but off: nothing said")
        XCTAssertEqual(VoiceDetails.networkBadge(.learning(0.404), enabled: true), .learning(percent: 40))
        XCTAssertEqual(VoiceDetails.networkBadge(.learning(1.2), enabled: false), .learning(percent: 100))
        XCTAssertNil(VoiceDetails.networkBadge(.notLearned, enabled: true))
        XCTAssertNil(VoiceDetails.networkBadge(.notBetter, enabled: false))
        XCTAssertNil(VoiceDetails.networkBadge(.failed("x"), enabled: true))
        // Fasih 2.23: a network learned before is out of date, not used: said while its switch is on
        XCTAssertEqual(VoiceDetails.networkBadge(.outdated, enabled: true), .outOfDate)
        XCTAssertNil(VoiceDetails.networkBadge(.outdated, enabled: false))

        let premium = pack("khaled-premium", premium: true).voice
        XCTAssertEqual(VoiceDetails.rowTags(voice: premium, language: true, network: .on),
                       [.language("ar"), .gender("female"), .premium, .network(.on)])
        XCTAssertEqual(VoiceDetails.rowTags(voice: premium, language: false, network: .learning(percent: 40)),
                       [.gender("female"), .premium, .network(.learning(percent: 40))])
        XCTAssertEqual(VoiceDetails.rowTags(voice: premium, language: false, network: nil), [.gender("female"), .premium])
        // a compact voice never says a network
        let compact = pack("leen").voice
        XCTAssertEqual(VoiceDetails.rowTags(voice: compact, language: false, network: .on), [.gender("female")])
        let aseel = FasihVoice(id: "aseel", name: "Aseel", nameArabic: "أصيل", gender: "male", language: "ar", description: "",
                               version: nil, bundled: true)
        XCTAssertEqual(VoiceDetails.rowTags(voice: aseel, language: true, network: nil), [.language("ar"), .gender("male"), .included])
    }

    // MARK: - deleting what a voice learned

    /// Delete Learned Network: the network, a half-written one and the switch go; the voice's own files stay, and the
    /// voice is back to Not Learned.
    func testDeletingANetworkFreesItsSpaceAndKeepsTheVoice() throws {
        let data = try temporaryFolder("delete")
        defer { try? FileManager.default.removeItem(at: data) }
        for f in ["voice.info", "units.bin", "audio.opa", "units.map"] { try Data("x".utf8).write(to: data.appendingPathComponent(f)) }
        try Data(count: 50_000).write(to: data.appendingPathComponent(JoinNetwork.fileName))
        try Data("part".utf8).write(to: data.appendingPathComponent(JoinNetwork.fileName + ".part"))
        try JoinNetwork.setEnabled(true, in: data)
        XCTAssertEqual(JoinNetwork.fileInfo(in: data)?.size, 50_000)
        let before = VoiceDetails.size(of: data)

        try JoinNetwork.remove(in: data)
        XCTAssertFalse(JoinNetwork.isPresent(in: data))
        XCTAssertFalse(JoinNetwork.isEnabled(in: data))
        XCTAssertNil(JoinNetwork.fileInfo(in: data))
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: data.path)), ["voice.info", "units.bin", "audio.opa", "units.map"])
        XCTAssertLessThanOrEqual(VoiceDetails.size(of: data), before - 50_000)
        try JoinNetwork.remove(in: data)   // nothing left to delete: no error
    }

    // MARK: - the comparison's folders

    /// Two folders of links to the voice's files, one with the switch: the voice's own folder is not changed (its
    /// switch stays off), and a file being written is not linked.
    func testTheComparisonLinksToTheVoiceWithoutChangingIt() throws {
        let root = try temporaryFolder("views")
        defer { try? FileManager.default.removeItem(at: root) }
        let data = root.appendingPathComponent("data")
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        for f in ["voice.info", "units.bin", "audio.opa", "units.map", JoinNetwork.fileName, JoinNetwork.fileName + ".part"] {
            try Data(f.utf8).write(to: data.appendingPathComponent(f))
        }
        let own = Set(try FileManager.default.contentsOfDirectory(atPath: data.path))
        let views = try NetworkComparison.makeViews(of: data, in: root.appendingPathComponent("work"))
        XCTAssertTrue(JoinNetwork.isEnabled(in: views.with))
        XCTAssertFalse(JoinNetwork.isEnabled(in: views.without))
        XCTAssertFalse(JoinNetwork.isEnabled(in: data), "the voice's own switch is untouched")
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: data.path)), own)
        for view in [views.with, views.without] {
            XCTAssertEqual(try String(contentsOf: view.appendingPathComponent("units.bin"), encoding: .utf8), "units.bin")
            XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: view.appendingPathComponent("audio.opa").path),
                           data.appendingPathComponent("audio.opa").path)
            XCTAssertFalse(FileManager.default.fileExists(atPath: view.appendingPathComponent(JoinNetwork.fileName + ".part").path))
            XCTAssertTrue(JoinNetwork.isPresent(in: view))
        }
        // made again from scratch each time
        _ = try NetworkComparison.makeViews(of: data, in: root.appendingPathComponent("work"))
        XCTAssertThrowsError(try NetworkComparison.render(data: root.appendingPathComponent("missing"), text: "x",
                                                          settings: FasihSettings())) {
            XCTAssertEqual($0 as? NetworkComparison.Failure, .noNetwork)
        }
        XCTAssertTrue(NetworkComparison.sentence(language: "ar").contains("الْبَحْرِ"))
        XCTAssertTrue(NetworkComparison.sentence(language: "en_US").hasPrefix("This morning"))
    }
}
