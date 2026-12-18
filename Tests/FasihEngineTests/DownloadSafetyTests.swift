import CryptoKit
@testable import FasihKit
import Foundation
import XCTest

/// Fasih 2.23's downloads (ca5cf03): a file with no hash is refused and every hash given must match, a secure link may
/// not end on an insecure one, and RHVoice's zips hold data only.
final class DownloadSafetyTests: XCTestCase {
    func folder() throws -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-download-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: u) }
        return u
    }

    func testAFileWithNoHashIsRefused() throws {
        XCTAssertEqual(DownloadSafety.hashes(sha256Hex: nil, md5Base64: nil), [])
        XCTAssertEqual(DownloadSafety.hashes(sha256Hex: "", md5Base64: ""), [])
        let file = try folder().appendingPathComponent("voice.zip")
        try Data("voice".utf8).write(to: file)
        XCTAssertFalse(try DownloadSafety.matches(file, []))
    }

    func testEveryHashGivenMustMatch() throws {
        let data = Data("a voice pack".utf8)
        let file = try folder().appendingPathComponent("voice.zip")
        try data.write(to: file)
        let sha = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let md5 = Data(Insecure.MD5.hash(data: data)).base64EncodedString()
        let wrongSHA = String(repeating: "0", count: 64), wrongMD5 = Data(count: 16).base64EncodedString()
        func ok(_ s: String?, _ m: String?) throws -> Bool { try DownloadSafety.matches(file, DownloadSafety.hashes(sha256Hex: s, md5Base64: m)) }
        XCTAssertTrue(try ok(sha, nil))
        XCTAssertTrue(try ok(sha.uppercased(), nil))
        XCTAssertTrue(try ok(nil, md5))
        XCTAssertTrue(try ok(sha, md5))
        XCTAssertFalse(try ok(wrongSHA, nil))
        XCTAssertFalse(try ok(nil, wrongMD5))
        // a SHA-256 and an MD5 both given: both must match, as the add-on checks them
        XCTAssertFalse(try ok(sha, wrongMD5))
        XCTAssertFalse(try ok(wrongSHA, md5))
        // a short or garbled hash never matches
        XCTAssertFalse(try ok(String(sha.prefix(40)), md5))
        XCTAssertFalse(try ok(nil, "not base64!"))
    }

    func testASecureLinkMayNotEndOnAnInsecureOne() {
        let https = URL(string: "https://github.com/riadassoum/Fasih/releases/download/voices/nour.zip")
        XCTAssertTrue(DownloadSafety.allowsRedirect(from: https, to: URL(string: "https://objects.githubusercontent.com/x")))
        XCTAssertTrue(DownloadSafety.allowsRedirect(from: https, to: URL(string: "HTTPS://example.org/x")))
        XCTAssertFalse(DownloadSafety.allowsRedirect(from: https, to: URL(string: "http://example.org/x")))
        XCTAssertFalse(DownloadSafety.allowsRedirect(from: https, to: URL(string: "ftp://example.org/x")))
        XCTAssertFalse(DownloadSafety.allowsRedirect(from: https, to: nil))
        // a link that was never secure is not made worse by a redirect
        XCTAssertTrue(DownloadSafety.allowsRedirect(from: URL(string: "http://localhost:8000/voices.json"), to: URL(string: "http://localhost/x")))
    }

    /// `_check_data_zip`: RHVoice's voices and languages hold data only, inside their folder, and at most 3 GB of it.
    func testRHVoiceZipsHoldDataOnly() throws {
        // a real voice zip as the catalogue publishes it
        let url = try folder().appendingPathComponent("data.zip")
        let w = try ZipWriter(url: url)
        try w.addData(Data("name=Anna\n".utf8), as: "voice.info")
        try w.addData(Data(repeating: 1, count: 1000), as: "24000/voice.data")
        try w.addData(Data(), as: "scripts.py/")
        try w.finish()
        XCTAssertNoThrow(try VoicePackMembers.checkData(ZipArchive(url: url).entries))
        func entry(_ path: String, size: Int = 10) -> ZipArchive.Entry {
            ZipArchive.Entry(path: path, method: 8, compressedSize: size / 2, size: size, localHeaderOffset: 0, crc: 0)
        }
        func refused(_ entries: [ZipArchive.Entry]) -> Bool { (try? VoicePackMembers.checkData(entries)) == nil }
        for path in ["../voice.data", "24000/../../x", "/etc/x", "C:/x", "a:b", "24000\\..\\..\\x"] {
            XCTAssertTrue(refused([entry("voice.info"), entry(path)]), path)
        }
        for path in ["install.py", "x.PYC", "a/lib.dylib", "b.so", "c.DLL", "run.exe", "go.bat", "go.cmd", "p.ps1", "v.vbs",
                     "s.js", "l.lnk", "app.manifest", "m.pyo", "m.pyw", "m.pyd"] {
            XCTAssertTrue(refused([entry(path)]), path)
        }
        XCTAssertFalse(refused([entry("24000/voice.data"), entry("voice.info"), entry("README"), entry("x.py/")]))
        // more than 3 GB unpacked, counted over the members
        XCTAssertTrue(refused([entry("a", size: 2 << 30), entry("b", size: (1 << 30) + 1)]))
        XCTAssertFalse(refused([entry("a", size: 2 << 30), entry("b", size: 1 << 30)]))
        // a stored member is written as long as its stored bytes
        XCTAssertTrue(refused([ZipArchive.Entry(path: "a", method: 0, compressedSize: (3 << 30) + 1, size: 1, localHeaderOffset: 0, crc: 0)]))
    }
}
