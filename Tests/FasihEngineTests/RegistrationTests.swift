import Foundation
import XCTest

/// The speech extension's registration with the system.
final class RegistrationTests: XCTestCase {
    /// The audio component's version is the app's, as 0xMMMMmmDD (major, minor, release): Audio
    /// Unit hosts and the system's audio component registry tell an updated component by it, and it
    /// stayed 2.0 through later releases.
    func testComponentVersionIsTheAppVersion() throws {
        let root = EngineTests.root
        let yml = try String(contentsOf: root.appendingPathComponent("App/project.yml"), encoding: .utf8)
        let line = try XCTUnwrap(yml.split(separator: "\n").first { $0.contains("MARKETING_VERSION:") })
        let version = line.split(separator: ":")[1].trimmingCharacters(in: CharacterSet(charactersIn: " \""))
        let parts = version.split(separator: ".").map { Int($0) ?? 0 } + [0, 0]
        let expected = parts[0] << 16 | parts[1] << 8 | parts[2]

        let data = try Data(contentsOf: root.appendingPathComponent("App/Synth/Info.plist"))
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let ext = try XCTUnwrap(plist["NSExtension"] as? [String: Any])
        let components = try XCTUnwrap((ext["NSExtensionAttributes"] as? [String: Any])?["AudioComponents"] as? [[String: Any]])
        XCTAssertEqual(components.count, 1)
        XCTAssertEqual(components[0]["type"] as? String, "ausp")
        XCTAssertEqual(components[0]["version"] as? Int, expected,
                       "AudioComponents version for \(version) is \(expected) (0x\(String(expected, radix: 16)))")
    }
}
