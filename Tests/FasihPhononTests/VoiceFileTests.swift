import CryptoKit
import FasihKit
import FasihPhonon
@testable import FasihPhononImport
import Foundation
import XCTest

/// A Phonon voice from the user's own file (upstream 3.0's "Add voice file"): what is read and what is refused, the
/// projection, the names, and the voice in the store through replacing, updating and deleting, with small bundles and a
/// projection made here; opt-in (FASIH_PHONON_BUNDLES), the shipped projections against every voice of every bundle, bit
/// for bit (the checkpoints beside them, or FASIH_PHONON_CHECKPOINTS), and Gradium's Arabic model speaking with a voice
/// added from a file.
final class VoiceFileTests: XCTestCase {
    var dir: URL!
    var store: PhononStore!
    static let write: PhononInstaller.Writer = { data, url in try? data.write(to: url, options: .atomic) }

    override class func setUp() {
        FasihPaths.overrideSupport = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-tests-\(UUID().uuidString)")
    }

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-phonon-voice-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = PhononStore(folder: dir.appendingPathComponent("Phonon"))
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    // MARK: - files

    /// A safetensors file: a header and the bytes after it.
    static func safetensors(_ header: String, _ body: Data = Data(), length: UInt64? = nil) -> Data {
        var d = Data()
        withUnsafeBytes(of: (length ?? UInt64(header.utf8.count)).littleEndian) { d.append(contentsOf: $0) }
        return d + Data(header.utf8) + body
    }

    static func bytes(_ values: [Float]) -> Data { values.withUnsafeBytes { Data($0) } }

    /// A voice's latents of `frames`, each value its own.
    static func latents(_ frames: Int, seed: Float = 1) -> [Float] {
        (0..<512 * frames).map { seed * sin(Float($0) * 0.37) * 0.5 }
    }

    static func voice(_ frames: Int = 125, name: String = "speaker_wavs", shape: String? = nil, dtype: String = "F32",
                      metadata: String? = "\"sig\":\"ba7a5a45\",\"epoch\":\"300\"", seed: Float = 1, values: [Float]? = nil) -> Data {
        let values = values ?? latents(frames, seed: seed)
        let meta = metadata.map { "\"__metadata__\":{\($0)}," } ?? ""
        return safetensors("{\(meta)\"\(name)\":{\"dtype\":\"\(dtype)\",\"shape\":\(shape ?? "[1,512,\(frames)]"),"
            + "\"data_offsets\":[0,\(values.count * 4)]}}", bytes(values))
    }

    func testReads() throws {
        let file = try PhononVoiceFile(data: Self.voice())
        XCTAssertEqual(file.frames, 125)
        XCTAssertEqual(file.seconds, 10)
        XCTAssertEqual(file.content, .latents(Self.latents(125), encoder: "ba7a5a45@300"))
        XCTAssertEqual(try PhononVoiceFile(data: Self.voice(1)).frames, 1)
        XCTAssertEqual(try PhononVoiceFile(data: Self.voice(60, shape: "[512,60]")).frames, 60)
        // from a file on disk
        let url = dir.appendingPathComponent("a voice.safetensors")
        try Self.voice(60).write(to: url)
        XCTAssertEqual(try PhononVoiceFile(contentsOf: url).size, Self.voice(60).count)
        // a file may hold more than its voice, and its voice need not be first
        let two = Self.safetensors("{\"other\":{\"dtype\":\"BF16\",\"shape\":[2],\"data_offsets\":[0,4]},\"note\":[1,{\"a\":null}],"
            + "\"speaker_wavs\":{\"dtype\":\"F32\",\"shape\":[512,1],\"data_offsets\":[4,2052]}}",
                                   Data([1, 2, 3, 4]) + Self.bytes(Self.latents(1)))
        XCTAssertEqual(try PhononVoiceFile(data: two).content, .latents(Self.latents(1), encoder: nil))
    }

    /// Whom a voice was made for (Gradium's `check_model_ext`): its encoder when the file records one, `model_ext` before
    /// `sig` and `epoch`, half of the pair being no record; a projected voice, only the model it names.
    func testFits() throws {
        let ar = try XCTUnwrap(PhononProjection.of("ar")), fi = try XCTUnwrap(PhononProjection.of("fi"))
        func fits(_ metadata: String?, name: String = "speaker_wavs", shape: String? = nil) throws -> [Bool] {
            let file = try PhononVoiceFile(data: Self.voice(2, name: name, shape: shape, metadata: metadata))
            return [file.fits(ar), file.fits(fi)]
        }
        XCTAssertEqual(try fits("\"sig\":\"ba7a5a45\",\"epoch\":\"300\""), [true, true])
        XCTAssertEqual(try fits("\"model_ext\":\"ba7a5a45@300\",\"sig\":\"x\",\"epoch\":\"1\""), [true, true])
        XCTAssertEqual(try fits(nil), [true, true])
        XCTAssertEqual(try fits("\"sig\":\"x\""), [true, true])
        XCTAssertEqual(try fits("\"sig\":\"ba7a5a45\",\"epoch\":\"299\""), [false, false])
        XCTAssertEqual(try fits("\"model_ext\":\"other@1\""), [false, false])
        let emb = "[1,2,512]"
        XCTAssertEqual(try fits("\"model_ext\":\"\(ar.modelExt)\"", name: "emb", shape: emb), [true, false])
        XCTAssertEqual(try fits("\"model_ext\":\"ba7a5a45@300\"", name: "emb", shape: emb), [false, false],
                       "the encoder does not say which model projected it")
        XCTAssertThrowsError(try fits(nil, name: "emb", shape: emb)) { XCTAssertEqual($0 as? PhononVoiceFile.Problem, .otherModel) }
        // a projected voice is written as it is
        let projected = try PhononVoiceFile(data: Self.voice(2, name: "emb", shape: emb, metadata: "\"model_ext\":\"\(ar.modelExt)\""))
        XCTAssertEqual(try projected.converted(for: ar), PhononVoiceFile.voice(Self.latents(2), frames: 2))
        XCTAssertThrowsError(try projected.converted(for: fi)) { XCTAssertEqual($0 as? PhononVoiceFile.Problem, .otherModel) }
    }

    func testRefuses() throws {
        func refused(_ data: Data, _ problem: PhononVoiceFile.Problem, line: UInt = #line) {
            XCTAssertThrowsError(try PhononVoiceFile(data: data), line: line) {
                XCTAssertEqual($0 as? PhononVoiceFile.Problem, problem, line: line)
            }
        }
        // not a safetensors file: nothing, a few bytes, a zip, a header longer than the file or of no length, bad JSON
        refused(Data(), .notAVoice)
        refused(Data([2, 0, 0]), .notAVoice)
        refused(Data("PK\u{3}\u{4}".utf8) + Data(repeating: 7, count: 400), .notAVoice)
        refused(Self.safetensors("{}", length: 3), .notAVoice)
        refused(Self.safetensors("{}", length: .max), .notAVoice)
        refused(Self.safetensors("{}", length: 1), .notAVoice)
        refused(Self.safetensors("[1]"), .notAVoice)
        refused(Self.safetensors("{\"speaker_wavs\":"), .notAVoice)
        refused(Self.safetensors(String(repeating: "[", count: 100_000)), .notAVoice)
        refused(Self.safetensors("{}" + String(repeating: " ", count: 1 << 20)), .notAVoice)
        // no voice in it
        refused(Self.safetensors("{}"), .notAVoice)
        refused(Self.voice(name: "weights"), .notAVoice)
        // another kind, width or shape of tensor
        refused(Self.voice(dtype: "F16"), .notAVoice)
        refused(Self.voice(shape: "[1,256,250]"), .notAVoice)
        refused(Self.voice(shape: "[2,512,125]"), .notAVoice)
        refused(Self.voice(shape: "[1,1,512,125]"), .notAVoice)
        refused(Self.voice(shape: "[64000]"), .notAVoice)
        refused(Self.voice(shape: "[1,512,0]"), .notAVoice)
        refused(Self.voice(shape: "[1,512,-125]"), .notAVoice)
        refused(Self.voice(shape: "[1,512,125.5]"), .notAVoice)
        refused(Self.voice(shape: "[1,512,99999999999999999999]"), .notAVoice)
        refused(Self.voice(name: "emb", shape: "[1,512,125]", metadata: "\"model_ext\":\"3218fb77@100\""), .notAVoice)
        // longer than ten seconds, however long it says it is
        refused(Self.voice(126), .tooLong)
        refused(Self.voice(shape: "[1,512,\(Int.max)]"), .tooLong)
        // cut short, or with places outside the file or of another size
        refused(Self.voice().dropLast(4), .damaged)
        for offsets in ["[0,255996]", "[4,256004]", "[-4,255996]", "[256000,0]", "[0]", "[0,256000,1]", "[0,\(Int.max)]"] {
            refused(Self.safetensors("{\"speaker_wavs\":{\"dtype\":\"F32\",\"shape\":[1,512,125],\"data_offsets\":\(offsets)}}",
                                     Self.bytes(Self.latents(125))), .damaged)
        }
        // values that are not numbers
        for bad in [Float.nan, .infinity, -.infinity] {
            var values = Self.latents(125)
            values[63_999] = bad
            refused(Self.voice(values: values), .damaged)
        }
        // too large to be a voice, and a folder
        let large = dir.appendingPathComponent("model.safetensors")
        XCTAssertTrue(FileManager.default.createFile(atPath: large.path, contents: nil))
        let handle = try FileHandle(forWritingTo: large)
        try handle.truncate(atOffset: UInt64(PhononVoiceFile.maxFileSize) + 1)
        try handle.close()
        for url in [large, dir!] {
            XCTAssertThrowsError(try PhononVoiceFile(contentsOf: url)) { XCTAssertEqual($0 as? PhononVoiceFile.Problem, .notAVoice) }
        }
    }

    // MARK: - the projection

    /// A projection made here: each value of a voice is `scale` times its channel, plus the next channel's half.
    func projection(_ key: String, bundle: PhononCatalogModel, scale: Float = 2) throws -> PhononProjection {
        let folder = dir.appendingPathComponent("projections-\(scale)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var weights = [UInt16](repeating: 0, count: 512 * 512)
        for row in 0..<512 {
            weights[row * 512 + row] = UInt16(scale.bitPattern >> 16)
            weights[row * 512 + (row + 1) % 512] = UInt16(Float(0.5).bitPattern >> 16)
        }
        let data = weights.withUnsafeBytes { Data($0) }
        try data.write(to: folder.appendingPathComponent(key + ".bf16"))
        return PhononProjection(key: key, sha256: InstallerTests.sha256(data), bundleSHA256: bundle.bundleSHA256,
                                modelExt: "\(key)@1", embeddingsExt: ["ba7a5a45@300"], folder: folder)
    }

    func testProjects() throws {
        let (model, _) = try InstallerTests.makeBundle(in: dir, key: "fi", languages: ["fi"], voices: ["Aino"])
        let p = try projection("fi", bundle: model)
        let x = Self.latents(3)
        let out = PhononProjection.project(x, frames: 3, weights: try p.weights())
        for (t, channel) in [(0, 0), (1, 200), (2, 511)] {
            XCTAssertEqual(out[t * 512 + channel], 2 * x[channel * 3 + t] + 0.5 * x[(channel + 1) % 512 * 3 + t], accuracy: 1e-6)
        }
        // the file made: the exporter's header, then the values
        let made = try PhononVoiceFile(data: Self.voice(3)).converted(for: p)
        XCTAssertEqual(made, PhononVoiceFile.voice(out, frames: 3))
        XCTAssertEqual(made.prefix(8).first, 72)
        XCTAssertEqual((8 + 72) % 8, 0)
        // values that overflow once projected are refused
        let huge = try PhononVoiceFile(data: Self.voice(values: [Float](repeating: 3e38, count: 64_000)))
        XCTAssertThrowsError(try huge.converted(for: p)) { XCTAssertEqual($0 as? PhononVoiceFile.Problem, .damaged) }
        // another file in the projection's place is never used
        try Data(repeating: 0, count: 524_288).write(to: p.folder!.appendingPathComponent("fi.bf16"))
        XCTAssertThrowsError(try p.weights()) { XCTAssertEqual($0 as? PhononProjection.Failure, .unreadable("fi")) }
    }

    /// The projections the app ships: one for each model of the catalogue, tied to its pinned bundle, whole, with their
    /// licence and notice.
    func testShippedProjections() throws {
        XCTAssertEqual(PhononProjection.all.map(\.key), PhononCatalog.models.map(\.key))
        for p in PhononProjection.all {
            XCTAssertEqual(p.bundleSHA256, PhononCatalog.model(p.key)?.bundleSHA256, p.key)
            XCTAssertTrue(try p.weights().allSatisfy(\.isFinite), p.key)
            XCTAssertEqual(p.embeddingsExt, ["ba7a5a45@300"], p.key)
        }
        XCTAssertEqual(Set(PhononProjection.all.map(\.modelExt)).count, 11, "each model's own")
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/FasihPhononImport/projections")
        let notice = try String(contentsOf: folder.appendingPathComponent("NOTICE.md"), encoding: .utf8)
        XCTAssertTrue(notice.contains("CC BY-NC") || notice.contains("Attribution-NonCommercial 4.0"))
        for p in PhononProjection.all { XCTAssertTrue(notice.contains(p.sha256), p.key) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("LICENSE-model.txt").path))
    }

    /// Every voice of every checkpoint, projected here, is the voice Gradium's exporter wrote in the bundle: the same file.
    func testProjectsAsTheExporter() throws {
        let env = ProcessInfo.processInfo.environment
        guard let bundles = env["FASIH_PHONON_BUNDLES"].map({ URL(fileURLWithPath: $0) }) else {
            throw XCTSkip("FASIH_PHONON_BUNDLES is not set")
        }
        let root = env["FASIH_PHONON_CHECKPOINTS"].map { URL(fileURLWithPath: $0) } ?? bundles.deletingLastPathComponent()
        var voices = 0, models = 0
        for p in PhononProjection.all {
            let name = switch p.key {
            case "ar": "phonon-40m-ar-checkpoint"
            case "base": "packs/base/unpacked/model"
            default: "packs/\(p.key)/phonon-40m-\(p.key)-checkpoint"
            }
            let source = root.appendingPathComponent(name).appendingPathComponent("voices")
            let model = try XCTUnwrap(PhononCatalog.model(p.key))
            let exported = bundles.appendingPathComponent(model.bundleName).appendingPathComponent("voices")
            guard FileManager.default.fileExists(atPath: source.path), FileManager.default.fileExists(atPath: exported.path) else { continue }
            models += 1
            let weights = try p.weights()
            for voice in model.voices {
                let file = try PhononVoiceFile(contentsOf: source.appendingPathComponent(voice + ".safetensors"))
                XCTAssertTrue(file.fits(p), voice)
                guard case .latents(let x, _) = file.content else { return XCTFail(voice) }
                let made = PhononVoiceFile.voice(PhononProjection.project(x, frames: file.frames, weights: weights), frames: file.frames)
                XCTAssertEqual(made, try Data(contentsOf: exported.appendingPathComponent(voice + ".safetensors")), "\(p.key) \(voice)")
                voices += 1
            }
        }
        if models == 0 { throw XCTSkip("no checkpoints beside the bundles") }
        print("PHONON-PROJECTION \(voices) voices of \(models) models made as the exporter makes them, byte for byte")
    }

    // MARK: - names

    func testNames() {
        func clean(_ s: String) -> String { PhononVoiceName.clean(s) }
        XCTAssertEqual(clean("My voice-2"), "My voice-2")
        XCTAssertEqual(clean("  a/b\\c:d..e\"*?  "), "abcde")
        XCTAssertEqual(clean("../../etc/passwd"), "etcpasswd")
        XCTAssertEqual(clean("صوتي عمّار"), "صوتي عمّار")
        XCTAssertEqual(clean("प्रिया"), "प्रिया")
        XCTAssertEqual(clean("De\u{301}bora"), "D\u{e9}bora")
        XCTAssertEqual(Array(clean("De\u{301}bora").utf8), Array("D\u{e9}bora".utf8), "composed")
        XCTAssertEqual(clean("a\u{202e}b\u{200f}\u{0}\nc   d"), "abc d")
        for s in ["", "  ", "...", "default", "Default-Voice", "\u{301}"] { XCTAssertEqual(clean(s), "Voice", s) }
        for s in [String(repeating: "ab ", count: 100), String(repeating: "प्रि", count: 100), String(repeating: "é", count: 100)] {
            XCTAssertLessThanOrEqual(clean(s).count, 60)
            XCTAssertLessThanOrEqual(clean(s).decomposedStringWithCanonicalMapping.utf8.count, 200)
        }
        for s in ["My voice-2", "صوتي عمّار", "De\u{301}bora", String(repeating: "ab ", count: 100)] {
            XCTAssertEqual(clean(clean(s)), clean(s), "a cleaned name stays as it is")
        }
        XCTAssertTrue(PhononVoiceName.same("De\u{301}bora", "D\u{e9}BORA"))
        XCTAssertFalse(PhononVoiceName.same("Debora", "D\u{e9}bora"))
    }

    // MARK: - in the store

    /// A model installed in the store, of a small bundle, with a projection made here.
    func installed(_ key: String = "ar", languages: [String] = ["ar"], voices: [String] = ["Bilal", "Ammar"], built: Int = 1_797_000_001,
                   scale: Float = 2) throws -> PhononProjection {
        let (model, zip) = try InstallerTests.makeBundle(in: dir, key: key, languages: languages, voices: voices, built: built)
        let p = try projection(key, bundle: model, scale: scale)
        try PhononInstaller.install(model, zip: zip, into: store, write: Self.write, addingVoices: { [store] folder in
            PhononVoiceAdder.putBack(in: folder, model: key, store: store!, projections: { _ in p })
        }, compile: InstallerTests.fakeCompile)
        return p
    }

    @discardableResult
    func add(_ name: String, _ language: String = "ar", to key: String = "ar", seed: Float = 1, with p: PhononProjection) throws -> PhononAddedVoice {
        try PhononVoiceAdder.add(PhononVoiceFile(data: Self.voice(seed: seed)), name: name, language: language, toModel: key, store: store,
                                 projections: { _ in p }, write: Self.write)
    }

    func content(_ name: String, in key: String = "ar") throws -> Data {
        try Data(contentsOf: store.directory(ofModel: key).appendingPathComponent("voices/\(name).safetensors"))
    }

    func testAddReplaceAndDelete() throws {
        let p = try installed()
        let host = PhononHost(store: store, computeUnit: .cpu, calibrates: false)
        XCTAssertEqual(host.voices.map(\.name), ["Ammar", "Bilal"])
        let before = store.installStamp()

        // added: among the model's voices, the user's, with nothing claimed of it
        let sami = try add("Sami", with: p)
        XCTAssertEqual(sami.id, "phonon:ar:Sami")
        XCTAssertNotEqual(store.installStamp(), before)
        host.refresh()
        XCTAssertEqual(host.voices.map(\.name), ["Ammar", "Bilal", "Sami"])
        let info = try XCTUnwrap(host.voice("phonon:ar:Sami"))
        XCTAssertTrue(info.isAdded && info.isArabic)
        XCTAssertNil(info.gender)
        XCTAssertEqual(info.nameArabic, "Sami")
        XCTAssertFalse(try XCTUnwrap(host.voice("phonon:ar:Bilal")).isAdded)
        XCTAssertEqual(try content("Sami"), try PhononVoiceFile(data: Self.voice()).converted(for: p))
        XCTAssertEqual(try Data(contentsOf: store.originalFile(of: sami)), Self.voice(), "the user's file, as given")
        XCTAssertFalse(PhononInstaller.needsUpdate(PhononCatalogModel(key: "ar", bundleName: "", languages: [], voices: [], size: 0, sha256: "",
                                                                     bundleSHA256: p.bundleSHA256, built: 0, unpackedSize: 0,
                                                                     installedSize: 0), store: store), "bundle.json is untouched")
        let facts = VoiceDetails.facts(phonon: info, size: 512_000)
        XCTAssertEqual(facts.rows, [.size(512_000), .phononModel(name: "Phonon 40m"), .source(.user), .added(try XCTUnwrap(info.added)),
                                    .modelLicense("CC BY-NC 4.0")])
        XCTAssertTrue(facts.isDeletable)

        // replaced, spelled otherwise: one voice, the new one, its calibration gone, the model read again
        store.calibrations.save(.neutral, for: "phonon:ar:Sami", write: Self.write)
        store.calibrations.save(.neutral, for: "phonon:ar:Bilal", write: Self.write)
        let mark = store.voiceMark(info), stamp = store.installStamp()
        guard case .added(sami) = PhononVoiceAdder.use(of: "SAMI", in: store.installedModels()[0]) else { return XCTFail("not the added one") }
        try add("Sami", seed: 0.5, with: p)
        XCTAssertNotEqual(store.voiceMark(info), mark)
        XCTAssertNotEqual(store.installStamp(), stamp, "replaced in place: an open copy of the model is closed")
        XCTAssertNil(store.calibrations.calibration(of: "phonon:ar:Sami"))
        XCTAssertNotNil(store.calibrations.calibration(of: "phonon:ar:Bilal"))
        try add("SAMI", seed: 0.25, with: p)
        XCTAssertEqual(store.voices().map(\.name), ["Ammar", "Bilal", "SAMI"])
        XCTAssertEqual(store.addedVoices().map(\.name), ["SAMI"])
        XCTAssertEqual(try content("SAMI"), try PhononVoiceFile(data: Self.voice(seed: 0.25)).converted(for: p))

        // deleted: the voice, the user's file and its calibration; another voice is never deleted so
        store.calibrations.save(.neutral, for: "phonon:ar:SAMI", write: Self.write)
        try PhononVoiceAdder.remove("phonon:ar:Bilal", store: store, write: Self.write)
        XCTAssertEqual(store.voices().count, 3)
        try PhononVoiceAdder.remove("phonon:ar:SAMI", store: store, write: Self.write)
        XCTAssertEqual(store.voices().map(\.name), ["Ammar", "Bilal"])
        XCTAssertNil(store.calibrations.calibration(of: "phonon:ar:SAMI"))
        XCTAssertNotNil(store.calibrations.calibration(of: "phonon:ar:Bilal"))
        XCTAssertEqual(try leftovers(), [])
        // no part of a file on its way is left, and iCloud can hold no key for such a voice
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.folder.path).filter { $0.hasPrefix(".") }, [".added"])
        XCTAssertFalse(VoiceSync.isSafe(sami.id))
    }

    /// With no room to write it (here, a store that cannot be written), the voice already there stays as it was.
    func testAFailedReplacementKeepsTheVoice() throws {
        let p = try installed()
        let sami = try add("Sami", with: p)
        let before = try content("Sami")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: store.folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: store.folder.path) }
        XCTAssertThrowsError(try add("SAMI", seed: 0.5, with: p))
        XCTAssertEqual(store.addedVoices(), [sami])
        XCTAssertEqual(try content("Sami"), before)
        XCTAssertEqual(try Data(contentsOf: store.originalFile(of: sami)), Self.voice())
    }

    /// The list could not be written: the voice is not said to be added, and nothing of it is left.
    func testAVoiceThatCouldNotBeListedIsNotAdded() throws {
        let p = try installed()
        XCTAssertThrowsError(try PhononVoiceAdder.add(PhononVoiceFile(data: Self.voice()), name: "Sami", language: "ar", toModel: "ar",
                                                      store: store, projections: { _ in p }, write: { _, _ in }))
        XCTAssertEqual(store.addedVoices(), [])
        XCTAssertEqual(store.voices().map(\.name), ["Ammar", "Bilal"])
        XCTAssertEqual(try leftovers(), [])
    }

    /// Every file of a voice of the user's under the store: those of `.added`, and the voices that are not the bundle's.
    func leftovers() throws -> [String] {
        let own = ["Bilal", "Ammar"].map { "ar/voices/\($0).safetensors" } + ["ar/host.safetensors"]
        return try FileManager.default.subpathsOfDirectory(atPath: store.folder.path).filter {
            $0.hasSuffix(".safetensors") && !own.contains($0)
        }
    }

    func testAddRefuses() throws {
        func refused(_ failure: PhononVoiceAdder.Failure, line: UInt = #line, _ body: () throws -> Void) {
            XCTAssertThrowsError(try body(), line: line) { XCTAssertEqual($0 as? PhononVoiceAdder.Failure, failure, line: line) }
        }
        let (model, _) = try InstallerTests.makeBundle(in: dir, key: "ar", languages: ["ar"], voices: ["Bilal"])
        refused(.notInstalled) { try self.add("Sami", with: self.projection("ar", bundle: model)) }
        let p = try installed(voices: ["Bilal", "Ammar", "Débora"])
        // one of the model's own voices: whatever the case, the accents' form, the Arabic name or its harakat
        for name in ["Bilal", "bilal", "BILAL ", "De\u{301}bora", "بلال", "عمّار", "عمار"] {
            refused(.nameTaken) { try self.add(name, with: p) }
        }
        XCTAssertEqual(PhononVoiceAdder.freeName("Bilal", in: store.installedModels()[0]), "Bilal 2")
        XCTAssertEqual(PhononVoiceAdder.freeName("Sami", in: store.installedModels()[0]), "Sami")
        refused(.language) { try self.add("Sami", "fr", with: p) }
        // another export of the model than the projection's
        let (newer, _) = try InstallerTests.makeBundle(in: dir, key: "ar", languages: ["ar"], voices: ["Bilal"], built: 1_797_000_009)
        refused(.needsUpdate) { try self.add("Sami", with: self.projection("ar", bundle: newer, scale: 3)) }
        // a voice of another encoder
        let other = try PhononVoiceFile(data: Self.voice(metadata: "\"model_ext\":\"other@1\""))
        XCTAssertThrowsError(try PhononVoiceAdder.add(other, name: "Sami", language: "ar", toModel: "ar", store: store,
                                                      projections: { _ in p }, write: Self.write)) {
            XCTAssertEqual($0 as? PhononVoiceFile.Problem, .otherModel)
        }
        XCTAssertEqual(store.addedVoices(), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.addedFolder.path), "nothing is written for a refused voice")
    }

    /// The base model: the language the user chose; a name Gradium gives a voice of another model says nothing of this one.
    func testLanguagesAndNamesOfTheBaseModel() throws {
        let p = try installed("base", languages: ["en", "fr", "de", "pt", "es"], voices: ["Freya", "Noémie"])
        store.saveDetails(["Giulia": PhononVoiceDetails(language: "it", locale: "it-it", gender: "female")], write: Self.write)
        try add("Giulia", "fr", to: "base", with: p)
        try add("Bilal", "de", to: "base", with: p)
        let voices = store.voices()
        XCTAssertEqual(voices.first { $0.name == "Giulia" }.map { [$0.language, $0.gender, $0.region] }, ["fr", nil, nil])
        XCTAssertEqual(voices.first { $0.name == "Bilal" }?.language, "de")
        XCTAssertEqual(voices.first { $0.name == "Bilal" }?.isArabic, false)
        XCTAssertEqual(voices.count, 4)
    }

    /// An update replaces the model's folder: the user's voices are in the new one from the start, made again for it.
    func testUpdatesKeepTheVoices() throws {
        let p = try installed()
        let sami = try add("Sami", with: p)
        try add("De\u{301}bora", with: p)
        XCTAssertEqual(store.voices().count, 4)
        let newer = try installed(built: 1_797_000_002, scale: 3)
        XCTAssertEqual(store.installedModels().map(\.built), [1_797_000_002])
        XCTAssertEqual(store.voices().map(\.name), ["Ammar", "Bilal", "D\u{e9}bora", "Sami"])
        XCTAssertEqual(try content("Sami"), try PhononVoiceFile(data: Self.voice()).converted(for: newer), "with the new export's projection")
        XCTAssertFalse(PhononVoiceAdder.reconcile(store, projections: { _ in newer }, write: Self.write), "nothing left to do")

        // one the model came without (added as it was updating) is made again; a stray file goes; the bundle's stay
        try FileManager.default.removeItem(at: store.voiceFile(model: "ar", name: "Sami"))
        try Data("stray".utf8).write(to: store.voiceFile(model: "ar", name: "Deleted"))
        XCTAssertEqual(store.voices().map(\.name), ["Ammar", "Bilal", "D\u{e9}bora"])
        XCTAssertTrue(PhononVoiceAdder.reconcile(store, projections: { _ in newer }, write: Self.write))
        XCTAssertEqual(store.voices().map(\.name), ["Ammar", "Bilal", "D\u{e9}bora", "Sami"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.voiceFile(model: "ar", name: "Deleted").path))
        XCTAssertEqual(store.addedVoices().first { $0.name == "Sami" }, sami)

        // a newer export with a voice of its own of that name: the bundle's keeps it, the user's gets another
        let newest = try installed(voices: ["Bilal", "Ammar", "Sami"], built: 1_797_000_003)
        XCTAssertFalse(try XCTUnwrap(store.voice("phonon:ar:Sami")).isAdded, "never hidden")
        XCTAssertTrue(PhononVoiceAdder.reconcile(store, projections: { _ in newest }, write: Self.write))
        XCTAssertEqual(store.voices().filter(\.isAdded).map(\.name), ["D\u{e9}bora", "Sami 2"])
        XCTAssertEqual(try content("Sami"), Data("voice Sami".utf8))

        // unfinished installs are cleared without touching the user's voices
        try FileManager.default.createDirectory(at: store.folder.appendingPathComponent(".ar-\(UUID().uuidString)"), withIntermediateDirectories: true)
        PhononInstaller.removeUnfinished(in: store)
        XCTAssertEqual(store.addedVoices().count, 2)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.folder.path).filter { $0.hasPrefix(".") }, [".added"])

        // the model deleted: nothing of the user's voices stays where they can no longer see it
        try PhononInstaller.remove("ar", store: store, write: Self.write)
        XCTAssertEqual(store.addedVoices(), [])
        XCTAssertEqual(try leftovers(), [])
    }

    /// A download is still only what the catalogue pins: the user's voices do not loosen it, and are there after it.
    func testDownloadsStayStrict() throws {
        let p = try installed()
        try add("Sami", with: p)
        let (model, zip) = try InstallerTests.makeBundle(in: dir, key: "ar", languages: ["ar"], voices: ["Bilal", "Sami"])
        let pinned = PhononCatalogModel(key: "ar", bundleName: model.bundleName, languages: ["ar"], voices: ["Bilal"], size: model.size,
                                        sha256: model.sha256, bundleSHA256: model.bundleSHA256, built: model.built,
                                        unpackedSize: model.unpackedSize, installedSize: model.installedSize)
        XCTAssertThrowsError(try PhononInstaller.unpack(pinned, zip: zip, into: store)) {
            XCTAssertEqual($0 as? PhononInstaller.Failure, .notTheBundle)
        }
        XCTAssertEqual(store.voices().map(\.name), ["Ammar", "Bilal", "Sami"])
    }

    /// The list names files: an entry the app could not have written is not one.
    func testListIsNotTrusted() throws {
        _ = try installed()
        let entries = [("ar", "../../Bilal"), ("../x", "Sami"), ("ar", ""), ("ar", "default"), ("ar", "Sami"), ("ar", "sami")]
        try store.saveAddedVoices(entries.map { PhononAddedVoice(model: $0.0, name: $0.1, language: "ar", added: Date()) }, write: Self.write)
        XCTAssertEqual(store.addedVoices().count, 1)
        XCTAssertEqual(store.voices().map(\.name), ["Ammar", "Bilal"], "listed only with its file in the model")
        try Data("not a list".utf8).write(to: store.addedListURL)
        XCTAssertEqual(store.addedVoices(), [])
    }

    /// Diagnostics never name a voice of the user's.
    func testDiagnosticsNeverNameThem() {
        let voices = Diagnostics.UserVoices(packs: [], phonon: [
            PhononAddedVoice(model: "ar", name: "صوت أمي", language: "ar", added: Date()),
            PhononAddedVoice(model: "base", name: "Mona K", language: "fr", added: Date()),
        ])
        let text = voices.redact("Phonon voice phonon:base:Mona K measured; phonon:ar:صوت أمي could not start: no voice named \"صوت أمي\"; "
            + "com.x.voice.phonon.base.Mona K; phonon:ar:Bilal")
        XCTAssertEqual(text, "Phonon voice user voice 2 measured; user voice 1 could not start: no voice named \"user voice 1\"; "
            + "com.x.voice.user voice 2; phonon:ar:Bilal")
        XCTAssertEqual(voices.label(for: "phonon:base:Mona K"), "user voice 2 (fr, Phonon base)")
    }

    // MARK: - Gradium's Arabic model (opt-in)

    /// A voice file added to Gradium's Arabic model as the app adds it: spoken on the CPU and measured; a short voice too;
    /// replaced, the open model read again; kept, and still speaking, through an update; deleted.
    func testSpeaksWithAnAddedVoice() throws {
        guard let source = Bundles.sources().first(where: { PhononStore.key(forBundle: $0) == "ar" }) else {
            throw XCTSkip("no Arabic bundle given (FASIH_PHONON_BUNDLE or FASIH_PHONON_BUNDLES)")
        }
        let root = ProcessInfo.processInfo.environment["FASIH_PHONON_CHECKPOINTS"].map { URL(fileURLWithPath: $0) }
            ?? source.deletingLastPathComponent().deletingLastPathComponent()
        let mine = root.appendingPathComponent("packs/fi/phonon-40m-fi-checkpoint/voices/Aino.safetensors")
        guard FileManager.default.fileExists(atPath: mine.path) else { throw XCTSkip("no checkpoints beside the bundles") }
        let pinned = PhononCatalog.arabic
        let zip = try InstallerTests.zipBundle(source, as: pinned, in: dir)
        let store = self.store!
        func install() throws {
            try PhononInstaller.install(pinned, zip: zip, into: store, write: Self.write,
                                        addingVoices: { PhononVoiceAdder.putBack(in: $0, model: "ar", store: store) })
        }
        try install()
        let host = PhononHost(store: store, computeUnit: .cpu, calibrates: false, reading: { PhononReading(variation: 0) })
        func speak(_ id: String) throws -> [Int16] {
            var out: [Int16] = []
            try host.speak("مرحبًا بك في فصيح.", voice: id, rate: 50, pitch: 50, volume: 50, rateBoost: false,
                           sampleRate: PhononModel.sampleRate, pieceLimit: 400, shouldStop: { false }) { out.append(contentsOf: $0) }
            return out
        }
        func loudness(_ x: [Int16]) -> Double { (x.reduce(0.0) { $0 + pow(Double($1) / 32768, 2) } / Double(max(1, x.count))).squareRoot() }
        func adding(_ data: Data, _ name: String) throws {
            try PhononVoiceAdder.add(PhononVoiceFile(data: data), name: name, language: "ar", toModel: "ar", store: store, write: Self.write)
            host.refresh()
        }
        let bilal = try speak("phonon:ar:Bilal")
        // added while the model is open: closed and read again by itself
        try adding(Data(contentsOf: mine), "صوتي")
        let first = try speak("phonon:ar:صوتي")
        XCTAssertGreaterThan(first.count, PhononModel.sampleRate / 2)
        XCTAssertGreaterThan(loudness(first), 0.01)
        XCTAssertNotEqual(first, bilal)
        XCTAssertEqual(host.calibrate(host.voices.filter(\.isAdded)), 1)
        let measured = try XCTUnwrap(store.calibrations.calibration(of: "phonon:ar:صوتي"))
        // a voice shorter than ten seconds (five), made from the same file
        guard case .latents(let x, _) = try PhononVoiceFile(contentsOf: mine).content else { return XCTFail("latents") }
        let short = (0..<512).flatMap { c in x[c * 125..<c * 125 + 62] }
        try adding(Self.voice(62, values: short), "Short 1")
        XCTAssertGreaterThan(loudness(try speak("phonon:ar:Short 1")), 0.01)
        // replaced by another: heard at once, measured anew
        try adding(Data(contentsOf: root.appendingPathComponent("packs/fi/phonon-40m-fi-checkpoint/voices/Sami.safetensors")), "صوتي")
        XCTAssertNil(store.calibrations.calibration(of: "phonon:ar:صوتي"))
        XCTAssertEqual(host.calibrate(host.voices.filter { $0.name == "صوتي" }), 1)
        XCTAssertNotEqual(store.calibrations.calibration(of: "phonon:ar:صوتي"), measured)
        let second = try speak("phonon:ar:صوتي")
        XCTAssertNotEqual(second, first)
        // updated: there from the start, the same voice
        try install()
        host.refresh()
        XCTAssertEqual(host.voices.filter(\.isAdded).map(\.name).sorted(), ["Short 1", "صوتي"])
        XCTAssertEqual(host.calibrate(host.voices.filter { $0.name == "صوتي" }), 1)
        XCTAssertEqual(try speak("phonon:ar:صوتي"), second)
        XCTAssertFalse(PhononVoiceAdder.reconcile(store, write: Self.write))
        // deleted
        try PhononVoiceAdder.remove("phonon:ar:صوتي", store: store, write: Self.write)
        host.refresh()
        XCTAssertThrowsError(try speak("phonon:ar:صوتي")) { XCTAssertEqual($0 as? PhononError, .notInstalled("phonon:ar:صوتي")) }
        XCTAssertEqual(host.voices.count, 7)
        print(String(format: "PHONON-VOICE-FILE first %.2f s, RMS %.3f; second %.2f s; Bilal %.2f s", Double(first.count) / 24000,
                     loudness(first), Double(second.count) / 24000, Double(bilal.count) / 24000))
        host.close()
    }
}
