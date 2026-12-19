@testable import FasihKit
import Foundation
import XCTest

/// What voices a shared file holds (`VoiceFileContents`), told from its bytes: whatever it is named, and whatever it was
/// packed in to be sent.
final class VoiceFileContentsTests: XCTestCase {
    private var dir: URL!
    private var workspace: URL { dir.appendingPathComponent("workspace") }

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceFileContentsTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    /// An archive with these entries.
    private func zip(_ name: String, _ entries: [(String, Data)]) throws -> URL {
        let url = dir.appendingPathComponent(name)
        let z = try ZipWriter(url: url)
        for (path, data) in entries { try z.addData(data, as: path) }
        try z.finish()
        return url
    }

    /// A compact voice's entries, under a folder.
    private func voice(_ name: String, in folder: String = "") -> [(String, Data)] {
        [(folder + "data/voice.info", Data("name=\(name)\nlanguage=Arabic\ngender=female\n".utf8)),
         (folder + "variants/base.data", Data(repeating: 1, count: 100)),
         (folder + "fasih-voice.json", Data(#"{"author": "\#(name)’s author"}"#.utf8))]
    }

    /// A safetensors file's first bytes: its header's length, then the header.
    private var safetensors: Data {
        let header = Data(#"{"speaker_wavs":{"dtype":"F32","shape":[1,512,1],"data_offsets":[0,2048]}}"#.utf8)
        return withUnsafeBytes(of: UInt64(header.count).littleEndian) { Data($0) } + header + Data(count: 2048)
    }

    private func file(_ name: String, _ data: Data) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    private func voices(_ url: URL) throws -> [VoiceFileContents.Voice] {
        try VoiceFileContents.voices(in: url, workspace: workspace)
    }

    /// The names of the voices found, read from what was found.
    private func names(_ url: URL) throws -> [String] {
        try voices(url).map {
            switch $0 {
            case .pack(let f, let info): return try VoicePackFile.inspect(f, voiceInfo: info).pack.name
            case .phonon(let f): return "phonon " + f.lastPathComponent
            }
        }
    }

    func testAVoicePackWhateverItsName() throws {
        for name in ["Noor.zip", "Noor.nvda-addon", "Noor.bin", "document", "Noor.zip.txt"] {
            let pack = try zip(name, voice("Noor"))
            XCTAssertEqual(try voices(pack), [.pack(pack, voiceInfo: "data/voice.info")], name)
        }
        // the folder itself zipped, as Finder does
        XCTAssertEqual(try names(zip("folder.zip", voice("Noor", in: "Noor/"))), ["Noor"])
    }

    func testAPhononVoiceWhateverItsName() throws {
        for name in ["Sami.safetensors", "Sami.bin", "Sami"] {
            let f = try file(name, safetensors)
            XCTAssertEqual(try voices(f), [.phonon(f)], name)
        }
    }

    /// Several voice folders in one archive: each one, with what its own file says of it.
    func testSeveralVoicesInOneArchive() throws {
        let both = try zip("voices.zip", voice("Noor", in: "Noor/") + voice("Salem", in: "Salem/")
                           + [("__MACOSX/Noor/data/voice.info", Data("name=x".utf8))])
        XCTAssertEqual(try names(both), ["Noor", "Salem"])
        let authors = try voices(both).map { v -> String? in
            guard case .pack(let f, let info) = v else { return nil }
            return try VoicePackFile.inspect(f, voiceInfo: info).author
        }
        XCTAssertEqual(authors, ["Noor’s author", "Salem’s author"])
        // and only its own files are installed with it
        guard case .pack(let f, let info) = try voices(both)[1] else { return XCTFail() }
        let out = dir.appendingPathComponent("out")
        try VoicePackFile.unpack(VoicePackFile.inspect(f, voiceInfo: info), into: out)
        XCTAssertEqual(try String(contentsOf: out.appendingPathComponent("data/voice.info"), encoding: .utf8).contains("Salem"), true)
    }

    /// Voice files zipped to be sent: taken out, with their names, a Mac's own files left out.
    func testVoiceFilesInAnArchive() throws {
        let inner = try Data(contentsOf: zip("inner.zip", voice("Noor")))
        let sent = try zip("sent.zip", [("To you/Sami.safetensors", safetensors), ("To you/Noor.zip", inner), ("To you/read me.txt", Data("hi".utf8)),
                                        ("__MACOSX/To you/._Sami.safetensors", Data([0, 5, 22, 7])), ("To you/.hidden.safetensors", safetensors)])
        XCTAssertEqual(try names(sent), ["phonon Sami.safetensors", "Noor"])
        // two of the same name keep it
        let same = try zip("same.zip", [("a/Sami.safetensors", safetensors), ("b/Sami.safetensors", safetensors)])
        XCTAssertEqual(try names(same), ["phonon Sami.safetensors", "phonon Sami.safetensors"])
    }

    /// What is no voice says so, in the words of what it was meant to be.
    func testWhatIsNotAVoice() throws {
        let photos = try zip("photos.zip", [("a.jpg", Data(count: 10))])
        XCTAssertEqual(try voices(photos), [.pack(photos, voiceInfo: nil)])
        XCTAssertThrowsError(try VoicePackFile.inspect(photos)) { XCTAssertEqual($0 as? VoicePackFile.Problem, .noVoice) }
        let cut = try file("cut.zip", Data(contentsOf: zip("whole.zip", voice("Noor"))).prefix(60))
        XCTAssertEqual(try voices(cut), [.pack(cut, voiceInfo: nil)])
        XCTAssertThrowsError(try VoicePackFile.inspect(cut)) { XCTAssertEqual($0 as? VoicePackFile.Problem, .notAZip) }
        let notZip = try file("text.zip", Data("hello".utf8))
        XCTAssertEqual(try voices(notZip), [.pack(notZip, voiceInfo: nil)])
        for (name, data) in [("photo.jpg", Data([0xFF, 0xD8, 0xFF, 0xE0, 0, 0, 0, 0, 0, 0])), ("empty", Data()), ("a.txt", Data("12345678{".utf8))] {
            XCTAssertThrowsError(try voices(file(name, data)), name) { XCTAssertEqual($0 as? VoiceFileContents.Problem, .notAVoice) }
        }
        // an archive in an archive in an archive in an archive: not followed for ever
        var nested = try Data(contentsOf: zip("n0.zip", voice("Noor")))
        for i in 1...3 { nested = try Data(contentsOf: zip("n\(i).zip", [("n.zip", nested)])) }
        let deep = try file("deep.zip", nested)
        XCTAssertEqual(try voices(deep), [.pack(deep, voiceInfo: nil)])
    }
}
