import CryptoKit
import Foundation
import XCTest
@testable import FasihKit

/// Installing a real premium voice pack the way the app does (ZipArchive, then UnitTable), checked
/// against the unit table Fasih's own add-on code makes of it. Opt-in, as a pack is 150-230 MB:
///   FASIH_PREMIUM_ZIP        the downloaded pack (e.g. Fasih-voice-Haytham-Premium.zip)
///   FASIH_PREMIUM_REFERENCE  units.bin made from its units.bin.q by the add-on's _unpack_vq_units
///   FASIH_PREMIUM_OUT        optional: where to keep the installed pack (for CRHVoiceTests' premium test)
final class PremiumPackTests: XCTestCase {
    func testInstallPremiumPack() throws {
        let env = ProcessInfo.processInfo.environment
        guard let zip = env["FASIH_PREMIUM_ZIP"], let reference = env["FASIH_PREMIUM_REFERENCE"] else {
            throw XCTSkip("set FASIH_PREMIUM_ZIP and FASIH_PREMIUM_REFERENCE")
        }
        let fm = FileManager.default
        let out = env["FASIH_PREMIUM_OUT"].map(URL.init(fileURLWithPath:))
            ?? fm.temporaryDirectory.appendingPathComponent("fasih-premium-\(UUID().uuidString)")
        try? fm.removeItem(at: out)
        if env["FASIH_PREMIUM_OUT"] == nil { addTeardownBlock { try? fm.removeItem(at: out) } }

        let start = Date()
        try ZipArchive(url: URL(fileURLWithPath: zip)).extract(to: out)
        let extracted = Date()
        try UnitTable.rebuild(in: out.appendingPathComponent("data"))
        let rebuilt = Date()
        print(String(format: "[premium] extracted in %.1f s, unit table rebuilt in %.2f s",
                     extracted.timeIntervalSince(start), rebuilt.timeIntervalSince(extracted)))

        let units = try Data(contentsOf: out.appendingPathComponent("data/units.bin"), options: .alwaysMapped)
        let expected = try Data(contentsOf: URL(fileURLWithPath: reference), options: .alwaysMapped)
        XCTAssertEqual(units.count, expected.count)
        XCTAssertEqual(SHA256.hash(data: units), SHA256.hash(data: expected), "units.bin differs from the add-on's")
        XCTAssertFalse(fm.fileExists(atPath: out.appendingPathComponent("data/units.bin.q").path))
        // the stored recordings, copied piece by piece, are whole
        let audio = try fm.attributesOfItem(atPath: out.appendingPathComponent("data/audio.opa").path)[.size] as? Int
        let archive = try ZipArchive(url: URL(fileURLWithPath: zip))
        XCTAssertEqual(audio, archive.entries.first { $0.path == "data/audio.opa" }.map { $0.size })
    }
}
