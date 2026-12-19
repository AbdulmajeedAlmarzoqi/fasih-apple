import Foundation
import XCTest

/// Apple asks an app to say, in its privacy manifest, why it calls certain system functions (the free space, a file's
/// dates, the time since the device started, preferences, keyboards): what the code calls must be there.
final class PrivacyManifestTests: XCTestCase {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// Each kind of function Apple asks about, and how it is called in Swift.
    static let kinds: [(category: String, calls: [String])] = [
        ("DiskSpace", ["volumeAvailableCapacity", "volumeTotalCapacity", ".systemFreeSize", ".systemSize"]),
        ("FileTimestamp", ["contentModificationDate", "creationDateKey", ".modificationDate", ".creationDate"]),
        ("UserDefaults", ["UserDefaults"]),
        ("SystemBootTime", [".systemUptime", "mach_absolute_time("]),
        ("ActiveKeyboards", ["activeInputModes"]),
    ]

    private func declared(_ manifest: String) throws -> [String: [String]] {
        let data = try Data(contentsOf: Self.root.appendingPathComponent(manifest))
        let plist = try XCTUnwrap(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let types = try XCTUnwrap(plist["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        return Dictionary(uniqueKeysWithValues: types.map {
            (($0["NSPrivacyAccessedAPIType"] as? String ?? "").replacingOccurrences(of: "NSPrivacyAccessedAPICategory", with: ""),
             $0["NSPrivacyAccessedAPITypeReasons"] as? [String] ?? [])
        })
    }

    private func source(in folders: [String]) -> String {
        folders.flatMap { folder -> [URL] in
            let e = FileManager.default.enumerator(at: Self.root.appendingPathComponent(folder), includingPropertiesForKeys: nil)
            return (e?.allObjects as? [URL] ?? []).filter { $0.pathExtension == "swift" }
        }.compactMap { try? String(contentsOf: $0, encoding: .utf8) }.joined(separator: "\n")
    }

    func testTheManifestsSayWhatTheCodeCalls() throws {
        // the app links every module; its speech extension, the engine and what it stands on
        for (manifest, folders) in [("App/Fasih/PrivacyInfo.xcprivacy", ["App/Fasih", "Sources"]),
                                    ("App/Synth/PrivacyInfo.xcprivacy", ["App/Synth", "Sources/FasihKit", "Sources/FasihEngine"])] {
            let declared = try declared(manifest), source = source(in: folders)
            XCTAssertGreaterThan(source.count, 100_000, manifest)
            for (category, calls) in Self.kinds where calls.contains(where: source.contains) {
                XCTAssertFalse(declared[category, default: []].isEmpty, "\(manifest) doesn't say why \(category) is used")
            }
        }
        XCTAssertEqual(try declared("App/Fasih/PrivacyInfo.xcprivacy")["DiskSpace"], ["E174.1"], "room for what is written")
    }
}
