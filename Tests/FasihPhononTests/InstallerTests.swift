import CryptoKit
@testable import FasihKit
import FasihPhonon
import Foundation
import XCTest

/// Installing a Phonon model from its zip (`PhononInstaller`), as the app does after the download: with small bundles
/// made here (their Core ML compiled by a stand-in), every check of the zip, an update, a removal, and the voices and
/// details that follow; and, opt-in (FASIH_PHONON_BUNDLES), Gradium's Arabic bundle installed for real: compiled on the
/// CPU, its packages removed, prepared on the Neural Engine, its voices measured. Every store is a temporary folder.
final class InstallerTests: XCTestCase {
    var dir: URL!
    var store: PhononStore!

    override class func setUp() {
        // never the App Group: FasihPaths' small files go to a folder of the tests' own
        FasihPaths.overrideSupport = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-tests-\(UUID().uuidString)")
    }

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-phonon-install-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = PhononStore(folder: dir.appendingPathComponent("Phonon"))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    // MARK: - a small bundle

    /// A bundle as Gradium's exporter lays one out (two Core ML packages, the tokenizer, the voices, bundle.json listing
    /// every file with its size and SHA-256), zipped in a folder of its own name, as the release's zips are; and the
    /// catalogue entry that pins it. `change` alters the zip's entries (path -> bytes) after bundle.json is written.
    func makeBundle(key: String, languages: [String], voices: [String], built: Int = 1_797_000_001,
                    change: (inout [(String, Data)]) -> Void = { _ in }) throws -> (model: PhononCatalogModel, zip: URL) {
        try Self.makeBundle(in: dir, key: key, languages: languages, voices: voices, built: built, change: change)
    }

    static func makeBundle(in dir: URL, key: String, languages: [String], voices: [String], built: Int = 1_797_000_001,
                           change: (inout [(String, Data)]) -> Void = { _ in }) throws -> (model: PhononCatalogModel, zip: URL) {
        let name = "phonon-40m-\(key)-coreml"
        var files: [(String, Data)] = [
            ("NOTICE.txt", Data("Phonon by Gradium, a test bundle \(built).\n".utf8)),
            ("tokenizer.json", Data("{}".utf8)),
            ("host.safetensors", Data((0..<4096).map { UInt8(truncatingIfNeeded: $0 &* 7 &+ built) })),
            ("flow-c1200.mlpackage/Manifest.json", Data("{\"flow\": \(built)}".utf8)),
            ("flow-c1200.mlpackage/Data/com.apple.CoreML/model.mlmodel", Data(repeating: 1, count: 2048)),
            ("mimi-c266.mlpackage/Manifest.json", Data("{\"mimi\": true}".utf8)),
            ("mimi-c266.mlpackage/Data/com.apple.CoreML/model.mlmodel", Data(repeating: 2, count: 1024)),
        ]
        for v in voices { files.append(("voices/\(v).safetensors", Data("voice \(v)".utf8))) }
        let manifest: [String: Any] = [
            "built": built, "languages": languages, "voices": voices, "temperature": 0.3,
            "files": files.map { ["path": $0.0, "size": $0.1.count, "sha256": Self.sha256($0.1)] },
        ]
        let manifestData = try JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys])
        var entries = files.map { ("\(name)/\($0.0)", $0.1) } + [("\(name)/bundle.json", manifestData)]
        change(&entries)
        let zip = dir.appendingPathComponent("\(name)-\(built)-\(UUID().uuidString).zip")
        let writer = try ZipWriter(url: zip)
        for (path, data) in entries { try writer.addData(data, as: path) }
        try writer.finish()
        let zipData = try Data(contentsOf: zip)
        let unpacked = Int64(files.reduce(0) { $0 + $1.1.count } + manifestData.count)
        let model = PhononCatalogModel(key: key, bundleName: name, languages: languages, voices: voices,
                                       size: Int64(zipData.count), sha256: Self.sha256(zipData),
                                       bundleSHA256: Self.sha256(manifestData), built: built, unpackedSize: unpacked,
                                       installedSize: unpacked)
        return (model, zip)
    }

    /// Core ML's compiling, stood in for: a `.mlmodelc` beside each package, then the packages removed.
    static func fakeCompile(_ folder: URL, _ language: String) throws {
        let fm = FileManager.default
        for name in try fm.contentsOfDirectory(atPath: folder.path) where name.hasSuffix(".mlpackage") {
            let compiled = folder.appendingPathComponent(String(name.dropLast(".mlpackage".count)) + ".mlmodelc")
            try fm.createDirectory(at: compiled, withIntermediateDirectories: true)
            try Data("compiled".utf8).write(to: compiled.appendingPathComponent("model.mil"))
        }
        try PhononInstaller.removePackages(in: folder)
    }

    func install(_ model: PhononCatalogModel, _ zip: URL) throws {
        try PhononInstaller.install(model, zip: zip, into: store, write: { data, url in try? data.write(to: url, options: .atomic) },
                                    compile: Self.fakeCompile)
    }

    /// Nothing is left in the store but installed models and its two files (no folder of an install in progress).
    func assertNoStaging(file: StaticString = #filePath, line: UInt = #line) {
        let items = (try? FileManager.default.contentsOfDirectory(atPath: store.folder.path)) ?? []
        XCTAssertEqual(items.filter { $0.hasPrefix(".") }, [], file: file, line: line)
    }

    // MARK: - tests

    func testInstallUpdateAndRemove() throws {
        let (model, zip) = try makeBundle(key: "fi", languages: ["fi"], voices: ["Aino", "Sami"])
        // calibrations: the model's go when it is installed (a model that changed is measured again), others stay
        let write: PhononInstaller.Writer = { data, url in try? data.write(to: url, options: .atomic) }
        try FileManager.default.createDirectory(at: store.folder, withIntermediateDirectories: true)
        store.calibrations.save(PhononCalibration(gainDB: 1, pace: 1, eq: [0, 0, 0]), for: "phonon:fi:Aino", write: write)
        store.calibrations.save(PhononCalibration(gainDB: 2, pace: 1, eq: [0, 0, 0]), for: "phonon:ar:Bilal", write: write)
        XCTAssertNil(PhononInstaller.installedBundleSHA256("fi", store: store))
        XCTAssertFalse(PhononInstaller.needsUpdate(model, store: store), "not installed: nothing to update")

        var compiling = false
        try PhononInstaller.install(model, zip: zip, into: store, write: write, compiling: { compiling = true },
                                    compile: Self.fakeCompile)
        XCTAssertTrue(compiling)
        assertNoStaging()
        let installed = try XCTUnwrap(store.installedModels().first)
        XCTAssertEqual(installed.key, "fi")
        XCTAssertEqual(installed.languages, ["fi"])
        XCTAssertEqual(installed.voices, ["Aino", "Sami"])
        XCTAssertEqual(installed.built, model.built)
        XCTAssertTrue(installed.isCompiled)
        let folder = store.directory(ofModel: "fi")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("flow-c1200.mlpackage").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("flow-c1200.mlmodelc").path))
        XCTAssertTrue(PhononBundle.isComplete(folder))
        XCTAssertEqual(PhononInstaller.installedBundleSHA256("fi", store: store), model.bundleSHA256)
        XCTAssertFalse(PhononInstaller.needsUpdate(model, store: store))
        XCTAssertNil(store.calibrations.calibration(of: "phonon:fi:Aino"))
        XCTAssertNotNil(store.calibrations.calibration(of: "phonon:ar:Bilal"))
        // the voices, with Gradium's catalogue (saved at install)
        let voices = store.voices()
        XCTAssertEqual(voices.map(\.id), ["phonon:fi:Aino", "phonon:fi:Sami"])
        XCTAssertEqual(voices.map(\.gender), ["female", "male"])
        XCTAssertEqual(voices.map(\.language), ["fi", "fi"])
        XCTAssertEqual(store.savedDetails()["Aino"]?.locale, "fi-fi")

        // a newer export: an update, which replaces the model in one step
        let (newer, newerZip) = try makeBundle(key: "fi", languages: ["fi"], voices: ["Aino", "Sami"], built: 1_797_000_002)
        XCTAssertTrue(PhononInstaller.needsUpdate(newer, store: store))
        store.calibrations.save(PhononCalibration(gainDB: 1, pace: 1, eq: [0, 0, 0]), for: "phonon:fi:Sami", write: write)
        try install(newer, newerZip)
        assertNoStaging()
        XCTAssertEqual(store.installedModels().map(\.built), [newer.built])
        XCTAssertFalse(PhononInstaller.needsUpdate(newer, store: store))
        XCTAssertTrue(PhononInstaller.needsUpdate(model, store: store), "the earlier pin is now another export")
        XCTAssertNil(store.calibrations.calibration(of: "phonon:fi:Sami"))
        XCTAssertEqual(try String(contentsOf: store.directory(ofModel: "fi").appendingPathComponent("NOTICE.txt"), encoding: .utf8),
                       "Phonon by Gradium, a test bundle \(newer.built).\n")

        // removed: its folder and its calibrations; the other model's calibration and the details stay
        store.calibrations.save(PhononCalibration(gainDB: 1, pace: 1, eq: [0, 0, 0]), for: "phonon:fi:Aino", write: write)
        try PhononInstaller.remove("fi", store: store, write: write)
        XCTAssertTrue(store.installedModels().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertNil(store.calibrations.calibration(of: "phonon:fi:Aino"))
        XCTAssertNotNil(store.calibrations.calibration(of: "phonon:ar:Bilal"))
        XCTAssertTrue(store.voices().isEmpty)
        XCTAssertNoThrow(try PhononInstaller.remove("fi", store: store, write: write), "removing what is not there")
    }

    /// 2.23: the host lists the installed voices again only when what is installed changed (an install, an update, a
    /// removal, the voices' details), not each time it looks: listing reads every bundle.json and looks at every file
    /// it lists. A calibration saved is no such change.
    func testTheHostListsAgainOnlyWhenTheInstallChanges() throws {
        let write: PhononInstaller.Writer = { data, url in try? data.write(to: url, options: .atomic) }
        let host = PhononHost(store: store, computeUnit: .cpu, calibrates: false, reading: { PhononReading() })
        host.listLifetime = 0
        XCTAssertEqual(host.voices, [])
        XCTAssertEqual(host.listings, 1)
        let stamp = store.installStamp()
        XCTAssertEqual(store.installStamp(), stamp)
        let (model, zip) = try makeBundle(key: "fi", languages: ["fi"], voices: ["Aino", "Sami"])
        try install(model, zip)
        XCTAssertNotEqual(store.installStamp(), stamp)
        XCTAssertEqual(host.voices.map(\.id), ["phonon:fi:Aino", "phonon:fi:Sami"])
        XCTAssertEqual(host.listings, 2)
        for _ in 0..<5 { _ = host.voice("phonon:fi:Aino") }
        XCTAssertEqual(host.listings, 2, "nothing changed: not listed again")
        store.calibrations.save(PhononCalibration(gainDB: 1, pace: 1, eq: [0, 0, 0]), for: "phonon:fi:Aino", write: write)
        _ = host.voices
        XCTAssertEqual(host.listings, 2, "a calibration is read on its own")
        // the voices' details (another language for a voice)
        store.saveDetails(["Sami": PhononVoiceDetails(language: "fi", locale: "fi-fi", gender: "female")], write: write)
        XCTAssertEqual(host.voice("phonon:fi:Sami")?.gender, "female")
        XCTAssertEqual(host.listings, 3)
        // an update puts another folder in place; compiling in place adds to it
        let (newer, newerZip) = try makeBundle(key: "fi", languages: ["fi"], voices: ["Aino", "Sami", "Veera"], built: 1_797_000_002)
        try install(newer, newerZip)
        XCTAssertEqual(host.voices.count, 3)
        XCTAssertEqual(host.listings, 4)
        let before = store.installStamp()
        try FileManager.default.createDirectory(at: store.directory(ofModel: "fi").appendingPathComponent("extra.mlmodelc"),
                                                withIntermediateDirectories: true)
        XCTAssertNotEqual(store.installStamp(), before)
        _ = host.voices
        XCTAssertEqual(host.listings, 5)
        // removed
        try PhononInstaller.remove("fi", store: store, write: write)
        XCTAssertEqual(host.voices, [])
        XCTAssertEqual(host.listings, 6)
        // refresh() lists at once, whatever the stamp
        host.refresh()
        XCTAssertEqual(host.listings, 7)
        // with the usual lifetime, the store is not even looked at again for 3 s
        let usual = PhononHost(store: store, computeUnit: .cpu, calibrates: false, reading: { PhononReading() })
        _ = usual.voices
        try install(model, zip)
        XCTAssertEqual(usual.voices, [], "within 3 s: the list kept")
        XCTAssertEqual(usual.listings, 1)
    }

    /// A zip that is not exactly the bundle pinned installs nothing, and leaves nothing behind.
    func testRefusesWhatIsNotTheBundle() throws {
        func refused(_ expected: PhononInstaller.Failure?, _ change: @escaping (inout [(String, Data)]) -> Void,
                     pin: ((PhononCatalogModel) -> PhononCatalogModel)? = nil, line: UInt = #line) throws {
            let (made, zip) = try makeBundle(key: "fi", languages: ["fi"], voices: ["Aino", "Sami"], change: change)
            let model = pin?(made) ?? made
            XCTAssertThrowsError(try install(model, zip), line: line) { error in
                if let expected { XCTAssertEqual(error as? PhononInstaller.Failure, expected, line: line) }
            }
            XCTAssertTrue(store.installedModels().isEmpty, line: line)
            XCTAssertFalse(FileManager.default.fileExists(atPath: store.directory(ofModel: "fi").path), line: line)
            assertNoStaging()
        }
        let name = "phonon-40m-fi-coreml"
        // bundle.json: not the one pinned, or none
        try refused(.notTheBundle, { _ in }, pin: { m in
            PhononCatalogModel(key: m.key, bundleName: m.bundleName, languages: m.languages, voices: m.voices, size: m.size,
                               sha256: m.sha256, bundleSHA256: String(repeating: "0", count: 64), built: m.built,
                               unpackedSize: m.unpackedSize, installedSize: m.installedSize)
        })
        try refused(.notTheBundle, { $0.removeAll { $0.0.hasSuffix("bundle.json") } })
        // a bundle of other voices or languages than its catalogue entry says
        try refused(.notTheBundle, { _ in }, pin: { m in
            PhononCatalogModel(key: m.key, bundleName: m.bundleName, languages: m.languages, voices: ["Aino"], size: m.size,
                               sha256: m.sha256, bundleSHA256: m.bundleSHA256, built: m.built,
                               unpackedSize: m.unpackedSize, installedSize: m.installedSize)
        })
        // a file the bundle does not list, inside its folder or outside it
        try refused(.unexpectedFile("\(name)/voices/Extra.safetensors"),
                    { $0.append(("\(name)/voices/Extra.safetensors", Data("x".utf8))) })
        try refused(.unexpectedFile("\(name)/../evil.txt"), { $0.append(("\(name)/../evil.txt", Data("x".utf8))) })
        try refused(.unexpectedFile("other/tokenizer.json"), { $0.append(("other/tokenizer.json", Data("{}".utf8))) })
        try refused(.unexpectedFile("/etc/evil"), { $0.append(("/etc/evil", Data("x".utf8))) })
        // a listed file missing, of another size, or of the same size and other bytes
        try refused(.damaged("tokenizer.json"), { $0.removeAll { $0.0.hasSuffix("/tokenizer.json") } })
        try refused(.damaged("tokenizer.json"), { e in
            if let i = e.firstIndex(where: { $0.0.hasSuffix("/tokenizer.json") }) { e[i].1 = Data("{ }".utf8) }
        })
        try refused(.damaged("voices/Aino.safetensors"), { e in
            if let i = e.firstIndex(where: { $0.0.hasSuffix("/Aino.safetensors") }) { e[i].1 = Data("voice Xino".utf8) }
        })
        // not a zip at all
        let notZip = dir.appendingPathComponent("not.zip")
        try Data("not a zip".utf8).write(to: notZip)
        XCTAssertThrowsError(try install(try makeBundle(key: "fi", languages: ["fi"], voices: ["Aino", "Sami"]).model, notZip))
        assertNoStaging()
    }

    /// A zip with the bundle's files at its root (no folder of its own) installs the same.
    func testBundleAtTheZipsRoot() throws {
        let (model, zip) = try makeBundle(key: "ar", languages: ["ar"], voices: ["Bilal", "Asma"]) { entries in
            entries = entries.map { (String($0.0.drop(while: { $0 != "/" }).dropFirst()), $0.1) }
        }
        try install(model, zip)
        XCTAssertEqual(store.voices().map(\.nameArabic), ["أسماء", "بلال"])
    }

    /// The voices and their details: the base model's character voices have no gender, its English voices a region;
    /// what Voice Details says of a Phonon voice; the host's lists (Arabic voices main, the others secondary).
    func testVoicesAndDetails() throws {
        let (base, baseZip) = try makeBundle(key: "base", languages: ["en", "fr", "de", "pt", "es"],
                                             voices: ["Freya", "Captain Silas Blackwater", "Noémie", "Hugh"])
        try install(base, baseZip)
        let (ar, arZip) = try makeBundle(key: "ar", languages: ["ar"], voices: ["Bilal", "Tala"])
        try install(ar, arZip)
        XCTAssertEqual(store.installedModels().map(\.key), ["ar", "base"])

        let host = PhononHost(store: store, computeUnit: .cpu, calibrates: false)
        XCTAssertEqual(host.arabicVoices.map(\.id), ["phonon:ar:Bilal", "phonon:ar:Tala"])
        XCTAssertEqual(host.arabicVoices.map(\.nameArabic), ["بلال", "تالا"])
        XCTAssertEqual(Set(host.otherVoices.map(\.name)), ["Freya", "Captain Silas Blackwater", "Noémie", "Hugh"])
        XCTAssertTrue(host.secondaryVoices().allSatisfy { $0.language != "ar" })
        let captain = try XCTUnwrap(host.voice("phonon:base:Captain Silas Blackwater"))
        XCTAssertNil(captain.gender, "a character voice: Gradium's catalogue gives it no gender")
        XCTAssertEqual(captain.language, "en")
        XCTAssertNil(captain.region)
        let freya = try XCTUnwrap(host.voice("phonon:base:Freya"))
        XCTAssertEqual(freya.gender, "female")
        XCTAssertEqual(freya.region, "GB")
        XCTAssertEqual(host.voice("phonon:base:Hugh")?.region, "GB")
        XCTAssertEqual(host.voice("phonon:base:Noémie")?.language, "fr")
        XCTAssertEqual(host.language(of: "phonon:base:Noémie"), "fr")

        let facts = VoiceDetails.facts(phonon: captain, size: 155_000_000)
        XCTAssertEqual(facts.kind, .phonon)
        XCTAssertNil(facts.gender)
        XCTAssertEqual(facts.language, "en")
        XCTAssertFalse(facts.isDeletable, "deleted with its model, in the Voice Store")
        XCTAssertFalse(facts.hasVoiceNetwork)
        XCTAssertEqual(facts.rows, [.size(155_000_000), .phononModel(name: "Phonon 40m multilingual"), .source(.gradium), .license(.stated("CC BY-NC 4.0"))])
        let bilal = try XCTUnwrap(host.voice("phonon:ar:Bilal"))
        XCTAssertEqual(VoiceDetails.facts(phonon: bilal, size: nil).gender, "male")
        XCTAssertEqual(VoiceDetails.facts(phonon: bilal, size: nil).rows.first, .phononModel(name: "Phonon 40m"))

        // the base model removed: its voices go, the Arabic ones stay
        try PhononInstaller.remove("base", store: store)
        host.refresh()
        XCTAssertEqual(host.voices.map(\.id), ["phonon:ar:Bilal", "phonon:ar:Tala"])
    }

    /// A model not yet compiled (an install the app was quit during) offers no voice; an install's folder left behind
    /// is removed at the next launch, and nothing else is.
    func testUnfinishedInstalls() throws {
        let (model, zip) = try makeBundle(key: "sv", languages: ["sv"], voices: ["Maja", "Gustav"])
        let staging = try PhononInstaller.unpack(model, zip: zip, into: store)
        XCTAssertTrue(staging.lastPathComponent.hasPrefix(".sv-"))
        XCTAssertTrue(PhononBundle.isComplete(staging))
        XCTAssertFalse(PhononBundle.isCompiled(staging))
        XCTAssertTrue(store.installedModels().isEmpty, "a hidden folder is never a model")
        // an uncompiled model put in place is listed, but none of its voices is offered
        try FileManager.default.copyItem(at: staging, to: store.directory(ofModel: "sv"))
        XCTAssertEqual(store.installedModels().map(\.isCompiled), [false])
        XCTAssertTrue(store.voices().isEmpty)
        XCTAssertEqual(store.voices(includingUncompiled: true).count, 2)
        store.saveDetails(["Maja": PhononVoiceDetails(language: "sv", locale: "sv-se", gender: "female")])
        PhononInstaller.removeUnfinished(in: store)
        XCTAssertFalse(FileManager.default.fileExists(atPath: staging.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.directory(ofModel: "sv").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.detailsURL.path))
    }

    /// The device cannot run Phonon (an Intel Mac): nothing compiles, nothing is listed. On Apple silicon, the same
    /// calls work.
    func testIntelMacsHaveNoPhonon() throws {
        let (model, zip) = try makeBundle(key: "no", languages: ["no"], voices: ["Hanne", "Eirik"])
        let staging = try PhononInstaller.unpack(model, zip: zip, into: store)
        defer { try? FileManager.default.removeItem(at: staging) }
        #if arch(arm64)
        XCTAssertTrue(PhononModel.isSupported)
        #else
        XCTAssertFalse(PhononModel.isSupported)
        XCTAssertThrowsError(try PhononInstaller.compile(staging, language: "no")) { XCTAssertEqual($0 as? PhononError, .unsupported) }
        try Self.fakeCompile(staging, "no")
        try PhononInstaller.putInPlace(staging, model: model, store: store)
        let host = PhononHost(store: store, computeUnit: .cpu, calibrates: false)
        XCTAssertTrue(host.voices.isEmpty, "an Intel Mac lists no Phonon voice")
        XCTAssertThrowsError(try host.start("phonon:no:Hanne")) { XCTAssertEqual($0 as? PhononError, .unsupported) }
        #endif
        XCTAssertEqual(PhononError.unsupported.description, "Phonon voices need a Mac with Apple silicon")
    }

    // MARK: - Gradium's Arabic bundle (opt-in)

    /// The real Arabic bundle zipped here, installed as the app installs it: unpacked and checked, compiled on the CPU,
    /// its packages removed (about 129 MB on disk), prepared for the Neural Engine, its voices listed and measured, and
    /// removed again.
    func testInstallsTheArabicBundle() throws {
        guard let source = Bundles.sources().first(where: { PhononStore.key(forBundle: $0) == "ar" }) else {
            throw XCTSkip("no Arabic bundle given (FASIH_PHONON_BUNDLE or FASIH_PHONON_BUNDLES)")
        }
        let pinned = PhononCatalog.arabic
        let zip = try zipBundle(source, as: pinned)

        var started = Date()
        try PhononInstaller.install(pinned, zip: zip, into: store, write: { data, url in try? data.write(to: url, options: .atomic) })
        let installSeconds = Date().timeIntervalSince(started)
        assertNoStaging()
        let folder = store.directory(ofModel: "ar")
        let items = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertFalse(items.contains { $0.hasSuffix(".mlpackage") })
        XCTAssertEqual(items.filter { $0.hasSuffix(".mlmodelc") }.sorted(), ["flow-c1200.mlmodelc", "mimi-c266.mlmodelc"])
        XCTAssertEqual(store.installedModels().map(\.isCompiled), [true])
        XCTAssertFalse(PhononInstaller.needsUpdate(PhononCatalog.arabic, store: store), "the installed export is the pinned one")
        let size = store.diskSize(ofModel: "ar")
        XCTAssertEqual(Double(size), Double(pinned.installedSize), accuracy: Double(pinned.installedSize) * 0.03)

        started = Date()
        try PhononInstaller.prepare("ar", store: store)
        let prepareSeconds = Date().timeIntervalSince(started)

        let host = PhononHost(store: store, computeUnit: .cpu, calibrates: false)
        XCTAssertEqual(host.arabicVoices.map(\.name), ["Ammar", "Asma", "Bilal", "Suhaib", "Tala", "Zainab"])
        XCTAssertEqual(Set(host.arabicVoices.compactMap(\.gender)), ["male", "female"])
        started = Date()
        XCTAssertEqual(host.calibrate(host.voices), 6)
        let measureSeconds = Date().timeIntervalSince(started)
        XCTAssertEqual(store.calibrations.all.count, 6)
        XCTAssertEqual(host.calibrate(host.voices), 0, "each voice is measured once")
        // a sentence, through the host
        var samples = 0
        try host.speak("مرحبًا بك.", voice: "phonon:ar:Bilal", rate: 50, pitch: 50, volume: 50, rateBoost: false,
                       sampleRate: PhononModel.sampleRate, pieceLimit: 400, shouldStop: { false }) { samples += $0.count }
        XCTAssertGreaterThan(samples, PhononModel.sampleRate / 2)
        print(String(format: "PHONON-INSTALL ar: installed in %.1f s, %.1f MB on disk, prepared for the Neural Engine in %.1f s, "
                     + "6 voices measured in %.1f s", installSeconds, Double(size) / 1e6, prepareSeconds, measureSeconds))

        host.close()
        try PhononInstaller.remove("ar", store: store)
        XCTAssertTrue(store.installedModels().isEmpty)
        XCTAssertTrue(store.calibrations.all.isEmpty)
    }

    /// The base model, whose voices' names have accents (Débora, Noémie): installed by the app, its files' names are
    /// in the form the file system writes them (decomposed), not bundle.json's; every voice is still set by its name.
    func testInstallsTheBaseBundle() throws {
        guard let source = Bundles.sources().first(where: { PhononStore.key(forBundle: $0) == "base" }) else {
            throw XCTSkip("no base bundle given (FASIH_PHONON_BUNDLES)")
        }
        let pinned = try XCTUnwrap(PhononCatalog.model("base"))
        try PhononInstaller.install(pinned, zip: try zipBundle(source, as: pinned), into: store,
                                    write: { data, url in try? data.write(to: url, options: .atomic) })
        let host = PhononHost(store: store, computeUnit: .cpu, calibrates: false)
        XCTAssertEqual(host.voices.count, 107)
        for id in ["phonon:base:Débora", "phonon:base:Noémie", "phonon:base:Kauã", "phonon:base:Captain Silas Blackwater"] {
            XCTAssertNoThrow(try host.start(id), id)
        }
        var samples = 0
        try host.speak("Bonjour, je m’appelle Noémie.", voice: "phonon:base:Noémie", rate: 50, pitch: 50, volume: 50,
                       rateBoost: false, sampleRate: PhononModel.sampleRate, pieceLimit: 400, shouldStop: { false }) { samples += $0.count }
        XCTAssertGreaterThan(samples, PhononModel.sampleRate / 2)
        XCTAssertEqual(host.calibrate(host.voices.filter { ["Débora", "Hélène"].contains($0.name) }), 2)
        host.close()
    }

    /// A bundle zipped as the release's zip is (in a folder of its name), stored.
    func zipBundle(_ source: URL, as pinned: PhononCatalogModel) throws -> URL { try Self.zipBundle(source, as: pinned, in: dir) }

    static func zipBundle(_ source: URL, as pinned: PhononCatalogModel, in dir: URL) throws -> URL {
        let manifest = try XCTUnwrap(PhononBundle.manifest(at: source))
        let zip = dir.appendingPathComponent(pinned.zipName)
        let writer = try ZipWriter(url: zip)
        for f in manifest.files {
            try writer.addFile(source.appendingPathComponent(f.path), as: "\(pinned.bundleName)/\(f.path)", compress: false)
        }
        try writer.addFile(source.appendingPathComponent("bundle.json"), as: "\(pinned.bundleName)/bundle.json", compress: false)
        try writer.finish()
        return zip
    }

    static func sha256(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
}
