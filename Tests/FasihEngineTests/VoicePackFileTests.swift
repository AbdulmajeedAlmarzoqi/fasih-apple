import FasihKit
import Foundation
import XCTest

/// Saving voices as voice packs and installing them from files (Fasih 2.1's Save and Install a
/// voice from a file): the ZIP archives written, and the voices read back from the layouts the
/// add-on accepts.
final class VoicePackFileTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("VoicePackFileTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    private func write(_ data: Data, _ path: String, in folder: URL) throws {
        let f = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: f)
    }

    private func random(_ n: Int) -> Data { Data((0..<n).map { _ in UInt8.random(in: 0...255) }) }

    func testZipWriterRoundTrip() throws {
        let files: [(String, Data, Bool)] = [
            ("data/voice.info", Data("name=Testy\nlanguage=Arabic\n".utf8), true),
            ("data/audio.opa", random(3_000_000), false),
            ("variants/base.data", Data(repeating: 7, count: 2_500_000), true),
            ("empty.txt", Data(), true),
            ("data/اسم.txt", Data("عربي".utf8), true),
        ]
        let src = dir.appendingPathComponent("src")
        for (p, d, _) in files { try write(d, p, in: src) }
        let out = dir.appendingPathComponent("out.zip")
        let z = try ZipWriter(url: out)
        for (p, _, c) in files { try z.addFile(src.appendingPathComponent(p), as: p, compress: c) }
        try z.addData(Data("{}".utf8), as: "fasih-voice.json")
        try z.finish()
        let r = try ZipArchive(url: out)
        XCTAssertEqual(r.entries.map(\.path), files.map(\.0) + ["fasih-voice.json"])
        for (p, d, _) in files { XCTAssertEqual(try r.contents(ofPath: p), d, p) }
        // deflated: the repeated bytes shrink
        let size = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: out.path)[.size] as? Int)
        XCTAssertLessThan(size, 3_200_000)
    }

    /// A compact voice saved from its folder among the packs reads back as the same voice, and unpacks
    /// to the same files.
    func testCompactVoiceSavedAndInstalled() throws {
        let pack = VoicePack(id: "testy", name: "Testy", name_ar: "تيستي", gender: "female", description: "A test voice.",
                             version: "1.2", dataUrl: "", dataMd5: "", size: 0, language: "ar", quality: "compact")
        let folder = dir.appendingPathComponent("Packs/testy")
        try write(Data("name=Testy\nlanguage=Arabic\ngender=female\n".utf8), "data/voice.info", in: folder)
        try write(Data("1 2 3".utf8), "data/24000/bpf.txt", in: folder)
        let base = random(400_000)
        try write(base, "variants/base.data", in: folder)
        try write(random(10_000), "variants/b6.patch", in: folder)
        try write(Data("{}".utf8), "pack.json", in: folder)
        let out = dir.appendingPathComponent(VoicePackFile.fileName(for: pack))
        XCTAssertEqual(out.lastPathComponent, "Fasih-voice-Testy.zip")
        try VoicePackFile.save(packFolder: folder, pack: pack, to: out)
        let paths = try ZipArchive(url: out).entries.map(\.path)
        XCTAssertEqual(Set(paths), ["data/voice.info", "data/24000/bpf.txt", "variants/base.data", "variants/b6.patch", "fasih-voice.json"])

        let c = try VoicePackFile.inspect(out)
        XCTAssertEqual(c.pack.id, "testy")
        XCTAssertEqual(c.pack.name, "Testy")
        XCTAssertEqual(c.pack.name_ar, "تيستي")
        XCTAssertEqual(c.pack.gender, "female")
        XCTAssertEqual(c.pack.version, "1.2")
        XCTAssertEqual(c.pack.language, "ar")
        XCTAssertFalse(c.pack.isPremium)
        XCTAssertEqual(c.languageName, "Arabic")
        let unpacked = dir.appendingPathComponent("unpacked")
        try VoicePackFile.unpack(c, into: unpacked)
        XCTAssertEqual(try Data(contentsOf: unpacked.appendingPathComponent("variants/base.data")), base)
        XCTAssertTrue(FileManager.default.fileExists(atPath: unpacked.appendingPathComponent("data/24000/bpf.txt").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unpacked.appendingPathComponent("fasih-voice.json").path))
    }

    /// What belongs to this device stays out of a saved premium voice: its mapped unit table (units.map) and its
    /// join network and switch (join.fasihnet, join.on), each made again where the voice is installed.
    func testDeviceFilesLeftOut() throws {
        let pack = VoicePack(id: "premy", name: "Premy", name_ar: "بريمي", gender: "male", description: "A test voice.",
                             version: "1.0", dataUrl: "", dataMd5: "", size: 0, language: "ar", quality: "premium")
        let folder = dir.appendingPathComponent("Packs/premy")
        try write(Data("name=Premy\nlanguage=Arabic\ngender=male\nformat=3\n".utf8), "data/voice.info", in: folder)
        try write(random(1000), "data/units.bin", in: folder)
        try write(random(1000), "data/audio.opa", in: folder)
        for f in ["units.map", "units.map.tmp", "join.fasihnet", "join.fasihnet.part", "join.on"] {
            try write(random(100), "data/" + f, in: folder)
        }
        let out = dir.appendingPathComponent("premy.zip")
        try VoicePackFile.save(packFolder: folder, pack: pack, to: out)
        XCTAssertEqual(Set(try ZipArchive(url: out).entries.map(\.path)),
                       ["data/voice.info", "data/units.bin", "data/audio.opa", "fasih-voice.json"])
    }

    /// A premium voice in a ready add-on's layout (a manifest beside data/), its recordings stored.
    func testPremiumVoiceFromAddon() throws {
        let z = dir.appendingPathComponent("Haytham-Premium-1.0.nvda-addon")
        let w = try ZipWriter(url: z)
        try w.addData(Data("name = fasihVoice-haytham-premium\n".utf8), as: "manifest.ini")
        try w.addData(Data("name=Haytham-Premium\nlanguage=Arabic\ngender=male\n".utf8), as: "data/voice.info")
        try w.addData(random(100_000), as: "data/audio.opa", compress: false)
        try w.addData(random(50_000), as: "data/units.bin.q")
        try w.finish()
        let c = try VoicePackFile.inspect(z)
        XCTAssertTrue(c.pack.isPremium)
        XCTAssertEqual(c.pack.id, "haytham-premium")
        let unpacked = dir.appendingPathComponent("p")
        try VoicePackFile.unpack(c, into: unpacked)
        let have = Set(try FileManager.default.subpathsOfDirectory(atPath: unpacked.path))
        XCTAssertEqual(have, ["data", "data/voice.info", "data/audio.opa", "data/units.bin.q"])
    }

    /// A zip of a voice folder in RHVoice's layout: its model becomes the pack's base model.
    func testVoiceFolder() throws {
        let z = dir.appendingPathComponent("folder.zip")
        let w = try ZipWriter(url: z)
        let model = random(30_000)
        try w.addData(Data("name=Nour\nlanguage=Arabic\ngender=female\n".utf8), as: "Nour/voice.info")
        try w.addData(model, as: "Nour/24000/voice.data")
        try w.addData(Data("x".utf8), as: "Nour/24000/bpf.txt")
        try w.finish()
        let c = try VoicePackFile.inspect(z)
        XCTAssertEqual(c.pack.name, "Nour")
        XCTAssertFalse(c.pack.isPremium)
        let unpacked = dir.appendingPathComponent("f")
        try VoicePackFile.unpack(c, into: unpacked)
        XCTAssertEqual(try Data(contentsOf: unpacked.appendingPathComponent("variants/base.data")), model)
        XCTAssertFalse(FileManager.default.fileExists(atPath: unpacked.appendingPathComponent("data/24000/voice.data").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unpacked.appendingPathComponent("data/24000/bpf.txt").path))
    }

    func testWhatIsNotAFasihVoice() throws {
        let text = dir.appendingPathComponent("a.zip")
        try Data("not a zip".utf8).write(to: text)
        XCTAssertThrowsError(try VoicePackFile.inspect(text)) { XCTAssertEqual($0 as? VoicePackFile.Problem, .notAZip) }

        let empty = dir.appendingPathComponent("b.zip")
        let w = try ZipWriter(url: empty)
        try w.addData(Data("hello".utf8), as: "readme.txt")
        try w.finish()
        XCTAssertThrowsError(try VoicePackFile.inspect(empty)) { XCTAssertEqual($0 as? VoicePackFile.Problem, .noVoice) }

        let russian = dir.appendingPathComponent("c.zip")
        let r = try ZipWriter(url: russian)
        try r.addData(Data("name=Anna\nlanguage=Russian\n".utf8), as: "data/voice.info")
        try r.addData(random(100), as: "data/24000/voice.data")
        try r.finish()
        XCTAssertThrowsError(try VoicePackFile.inspect(russian)) {
            XCTAssertEqual($0 as? VoicePackFile.Problem, .unknownLanguage("Russian"))
        }

        let half = dir.appendingPathComponent("d.zip")
        let h = try ZipWriter(url: half)
        try h.addData(Data("name=Half\nlanguage=Arabic\n".utf8), as: "data/voice.info")
        try h.finish()
        XCTAssertThrowsError(try VoicePackFile.inspect(half)) { XCTAssertEqual($0 as? VoicePackFile.Problem, .incomplete) }
    }

    /// Saves an installed voice (FASIH_SAVE_PACK: its folder among the packs) to FASIH_SAVE_OUT, to check a
    /// real voice's file with other readers (Python's zipfile, as Fasih's NVDA add-on reads it).
    func testSaveInstalledPack() throws {
        let env = ProcessInfo.processInfo.environment
        guard let folder = env["FASIH_SAVE_PACK"], let out = env["FASIH_SAVE_OUT"] else { throw XCTSkip("set FASIH_SAVE_PACK and FASIH_SAVE_OUT") }
        let f = URL(fileURLWithPath: folder)
        let pack = try JSONDecoder().decode(VoicePack.self, from: Data(contentsOf: f.appendingPathComponent("pack.json")))
        let t = Date()
        try VoicePackFile.save(packFolder: f, pack: pack, to: URL(fileURLWithPath: out))
        print(String(format: "[save] %@ in %.1f s", pack.name, Date().timeIntervalSince(t)))
        let c = try VoicePackFile.inspect(URL(fileURLWithPath: out))
        XCTAssertEqual(c.pack.id, pack.id)
        XCTAssertEqual(c.pack.isPremium, pack.isPremium)
    }
}
