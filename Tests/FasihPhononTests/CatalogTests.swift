import CryptoKit
import FasihKit
@testable import FasihPhonon
import Foundation
import XCTest

/// The pinned catalogue of Phonon models (`PhononCatalog`): the release's addresses, the pins, the voices and what
/// Gradium's catalogue says of each; and, opt-in, the pins against the bundles and zips themselves (FASIH_PHONON_BUNDLES:
/// the folder of the bundles, with voices.jsonl; FASIH_PHONON_ZIPS, or the `export` folder beside it: the zips).
final class CatalogTests: XCTestCase {
    func testModels() throws {
        let models = PhononCatalog.models
        XCTAssertEqual(models.map(\.key), ["ar", "base", "fi", "hi", "it", "ja", "ko", "nl", "no", "pl", "sv"])
        XCTAssertEqual(Set(models.map(\.key)).count, models.count)
        XCTAssertEqual(PhononCatalog.arabic.key, "ar")
        XCTAssertEqual(PhononCatalog.otherModels.count, 10)
        XCTAssertNil(PhononCatalog.model("en"))

        // the Arabic model, as published
        let ar = PhononCatalog.arabic
        XCTAssertEqual(ar.zipName, "phonon-40m-ar-coreml.zip")
        XCTAssertEqual(ar.size, 101_714_820)
        XCTAssertEqual(ar.sha256, "1782f3d25d1b3982c8a0d994fbb909bfa38d3935b102a387511aae0ac14fed29")
        XCTAssertEqual(ar.bundleSHA256, "c05f25b8f6361742203c5aefb3add309898e32a9ed7895e174ea25e7cbf9a46c")
        XCTAssertEqual(ar.built, 1_797_616_044)
        XCTAssertEqual(ar.languages, ["ar"])
        XCTAssertEqual(ar.voices, ["Bilal", "Ammar", "Suhaib", "Asma", "Zainab", "Tala"])
        XCTAssertEqual(PhononCatalog.model("base")?.languages, ["en", "fr", "de", "pt", "es"])
        XCTAssertEqual(PhononCatalog.model("base")?.zipName, "phonon-40m-multilingual-coreml.zip")

        let hex = CharacterSet(charactersIn: "0123456789abcdef")
        for m in models {
            // one language a model, named after it; the base model's five
            XCTAssertEqual(m.languages.count == 1 ? m.languages[0] : "base", m.key)
            XCTAssertEqual(m.bundleName, "phonon-40m-\(m.key == "base" ? "multilingual" : m.key)-coreml")
            for h in [m.sha256, m.bundleSHA256] {
                XCTAssertEqual(h.count, 64, m.key)
                XCTAssertTrue(h.unicodeScalars.allSatisfy(hex.contains), m.key)
            }
            XCTAssertGreaterThan(m.size, 100_000_000, m.key)
            XCTAssertLessThan(m.size, DownloadSafety.maxDownload, m.key)
            XCTAssertGreaterThan(m.unpackedSize, m.size, m.key)
            XCTAssertGreaterThan(m.installedSize, m.unpackedSize, m.key)
            XCTAssertLessThan(m.installedSize, 200_000_000, m.key)
            XCTAssertGreaterThan(m.built, 1_797_000_000, m.key)
            XCTAssertFalse(m.voices.isEmpty, m.key)
            XCTAssertFalse(m.voices.contains { $0.lowercased().hasPrefix("default") }, m.key)
        }
        XCTAssertEqual(models.reduce(0) { $0 + $1.voices.count }, 165)
        // a voice's name says which voice it is across every model (voices.json is by name)
        let names = models.flatMap(\.voices)
        XCTAssertEqual(Set(names).count, names.count)
    }

    /// A model's name is Gradium's, never the languages it reads (Voice Details once said "Arabic" for the model).
    func testModelNamesAreNotLanguages() {
        XCTAssertEqual(PhononCatalog.arabic.name, "Phonon 40m")
        XCTAssertEqual(PhononCatalog.model("base")?.name, "Phonon 40m multilingual")
        for m in PhononCatalog.models {
            XCTAssertTrue(m.name.hasPrefix("Phonon 40m"), "\(m.key): \(m.name)")
            let languages = m.languages + m.languages.flatMap { code in
                ["en", "ar"].compactMap { Locale(identifier: $0).localizedString(forLanguageCode: code) }
            }
            XCTAssertTrue(Set(m.name.split(separator: " ").map(String.init)).isDisjoint(with: languages), "\(m.key): \(m.name)")
            // and Voice Details gives that name for each of its voices
            let voice = PhononVoiceInfo(id: PhononVoiceInfo.id(model: m.key, name: m.voices[0]), model: m.key, name: m.voices[0],
                                        nameArabic: m.voices[0], language: m.languages[0], gender: nil, region: nil)
            XCTAssertTrue(VoiceDetails.facts(phonon: voice, size: nil).rows.contains(.phononModel(name: m.name)), m.key)
        }
    }

    /// Each model is a release asset of this project's `phonon-voices` release, on a secure address.
    func testAddresses() {
        XCTAssertEqual(PhononCatalog.releaseURL.absoluteString,
                       "https://github.com/AbdulmajeedAlmarzoqi/fasih-apple/releases/download/phonon-voices/")
        for m in PhononCatalog.models {
            let url = m.url()
            XCTAssertEqual(url.scheme, "https")
            XCTAssertEqual(url.host, "github.com")
            XCTAssertEqual(url.absoluteString,
                           "https://github.com/AbdulmajeedAlmarzoqi/fasih-apple/releases/download/phonon-voices/\(m.zipName)")
        }
        // a development build's local copy: the same names in another folder
        let local = URL(fileURLWithPath: "/tmp/phonon export/", isDirectory: true)
        XCTAssertEqual(PhononCatalog.arabic.url(in: local).path, "/tmp/phonon export/phonon-40m-ar-coreml.zip")
    }

    /// Gradium's catalogue, as kept for the models' voices: every voice has its entry, of its model's languages; a
    /// gender for every voice but the base model's twelve character voices; the regions of English and Spanish.
    func testVoiceCatalogue() throws {
        var characters: [String] = []
        for m in PhononCatalog.models {
            let details = m.voiceDetails
            XCTAssertEqual(Set(details.keys), Set(m.voices), m.key)
            for (name, d) in details {
                let language = try XCTUnwrap(d.language, name)
                XCTAssertTrue(m.languages.contains(language), "\(name): \(language)")
                if let g = d.gender {
                    XCTAssertTrue(["male", "female"].contains(g), name)
                } else {
                    characters.append(name)
                    XCTAssertEqual(m.key, "base")
                    XCTAssertEqual(d.locale, "characters")
                }
            }
        }
        XCTAssertEqual(characters.count, 12)
        XCTAssertTrue(characters.contains("Captain Silas Blackwater"))
        let base = try XCTUnwrap(PhononCatalog.model("base")).voiceDetails
        XCTAssertEqual(base["Freya"], PhononVoiceDetails(language: "en", locale: "en-gb", gender: "female"))
        XCTAssertEqual(base["Noémie"]?.language, "fr")
        XCTAssertEqual(PhononCatalog.arabic.voiceDetails["Bilal"], PhononVoiceDetails(language: "ar", locale: "ar", gender: "male"))
        // the Arabic voices' genders agree with those Fasih knew before
        for (name, known) in PhononStore.knownVoices {
            XCTAssertEqual(PhononCatalog.arabic.voiceDetails[name]?.gender, known.details.gender, name)
        }
    }

    func testLicenses() {
        XCTAssertEqual(PhononCatalog.licenses.count, 3)
        XCTAssertTrue(PhononCatalog.modelLicense.summary.contains("CC BY-NC 4.0"))
        XCTAssertTrue(PhononCatalog.modelLicense.summaryArabic.contains("لغير الاستخدام التجاري"))
        XCTAssertTrue(PhononCatalog.voicesLicense.summary.contains("Apache"))
        XCTAssertTrue(PhononCatalog.runtimeLicense.summary.contains("MIT or Apache"))
        XCTAssertEqual(PhononCatalog.licenseName, "CC BY-NC 4.0")
    }

    /// The pins against the bundles and their zips, when they are given: bundle.json's SHA-256, stamp, languages and
    /// voices, the files' total, and each zip's size and SHA-256.
    func testPinsMatchTheBundles() throws {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["FASIH_PHONON_BUNDLES"], !dir.isEmpty else { throw XCTSkip("FASIH_PHONON_BUNDLES is not set") }
        let bundles = URL(fileURLWithPath: dir)
        let zips = env["FASIH_PHONON_ZIPS"].map { URL(fileURLWithPath: $0) }
            ?? bundles.deletingLastPathComponent().appendingPathComponent("export")
        var checkedZips = 0
        for m in PhononCatalog.models {
            let folder = bundles.appendingPathComponent(m.bundleName)
            guard FileManager.default.fileExists(atPath: folder.appendingPathComponent("bundle.json").path) else { continue }
            let raw = try Data(contentsOf: folder.appendingPathComponent("bundle.json"))
            XCTAssertEqual(Self.sha256(raw), m.bundleSHA256, m.key)
            let manifest = try XCTUnwrap(PhononBundle.manifest(at: folder))
            XCTAssertEqual(manifest.built, m.built, m.key)
            XCTAssertEqual(manifest.languages, m.languages, m.key)
            XCTAssertEqual(Set(manifest.voices ?? []), Set(m.voices), m.key)
            XCTAssertEqual(Int64(manifest.files.reduce(0) { $0 + $1.size } + raw.count), m.unpackedSize, m.key)
            XCTAssertEqual(PhononStore.key(forBundle: folder), m.key)
            let zip = zips.appendingPathComponent(m.zipName)
            if FileManager.default.fileExists(atPath: zip.path) {
                let size = try XCTUnwrap(try FileManager.default.attributesOfItem(atPath: zip.path)[.size] as? Int)
                XCTAssertEqual(Int64(size), m.size, m.key)
                XCTAssertEqual(try Self.sha256(ofFile: zip), m.sha256, m.key)
                checkedZips += 1
            }
        }
        print("PHONON-CATALOG pins checked against the bundles, and \(checkedZips) zips")
    }

    static func sha256(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    static func sha256(ofFile url: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        var sha = SHA256()
        while let chunk = try h.read(upToCount: 8 << 20), !chunk.isEmpty { sha.update(data: chunk) }
        return sha.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
