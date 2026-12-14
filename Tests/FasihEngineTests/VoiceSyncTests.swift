@testable import FasihKit
import Foundation
import XCTest

/// iCloud voice sync: what a device does from what it has and what iCloud holds, and the folder's files.
final class VoiceSyncTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }

    func pack(_ id: String, version: String = "1.0", store: Bool = false) -> VoicePack {
        VoicePack(id: id, name: id.capitalized, name_ar: id, gender: "male", description: "", version: version,
                  dataUrl: store ? "https://example.invalid/\(id).zip" : "", dataMd5: "", size: 1)
    }

    func file(_ id: String, version: String = "1.0", at time: Double) -> VoiceSync.Entry {
        .pack(pack(id, version: version), installed: at(time))
    }

    func testVoicesOfThisDeviceAreUploaded() {
        let local = [file("bassam", at: 0), VoiceSync.Entry.pack(pack("khaled-premium", store: true), installed: at(0))]
        let plan = VoiceSync.plan(local: local, remote: [], removals: [], excluded: [])
        XCTAssertEqual(plan.upload.map(\.key), ["pack-bassam", "pack-khaled-premium"])
        XCTAssertEqual(plan.upload.map(\.kind), [.file, .store])
        XCTAssertTrue(plan.install.isEmpty && plan.remove.isEmpty)
    }

    func testVoicesInICloudAreInstalledUnlessDeletedHere() {
        let catalog = CatalogVoiceInfo(languageID: "ru", languageName: "Russian", voiceID: "anna", voiceName: "Anna",
                                       version: "4.0", languageVersion: "4.0")
        let remote = [file("bassam", at: 0), .catalog(catalog, installed: at(0)), file("sara", at: 0)]
        let plan = VoiceSync.plan(local: [], remote: remote, removals: [], excluded: ["pack-sara"])
        XCTAssertEqual(plan.install.map(\.key), ["pack-bassam", "rhvoice-ru-anna"])
        XCTAssertTrue(plan.upload.isEmpty)
    }

    func testAVoiceInBothPlacesNeedsNothing() {
        let plan = VoiceSync.plan(local: [file("bassam", at: 50)], remote: [file("bassam", at: 0)], removals: [], excluded: [])
        XCTAssertTrue(plan.isEmpty, "\(plan)")
    }

    func testAVoiceDeletedFromAllDevicesIsDeletedHere() {
        let plan = VoiceSync.plan(local: [file("bassam", at: 0)], remote: [],
                                  removals: [VoiceSync.Removal(key: "pack-bassam", removed: at(10))], excluded: [])
        XCTAssertEqual(plan.remove, ["pack-bassam"])
        XCTAssertTrue(plan.upload.isEmpty, "a deleted voice is not uploaded again")
    }

    func testAVoiceInstalledAgainAfterItsRemovalIsKept() {
        let plan = VoiceSync.plan(local: [file("bassam", at: 20)], remote: [],
                                  removals: [VoiceSync.Removal(key: "pack-bassam", removed: at(10))], excluded: [])
        XCTAssertEqual(plan.clearRemovals, ["pack-bassam"])
        XCTAssertEqual(plan.upload.map(\.key), ["pack-bassam"])
        XCTAssertTrue(plan.remove.isEmpty)
    }

    func testAnEntryOlderThanItsRemovalIsNotInstalled() {
        let plan = VoiceSync.plan(local: [], remote: [file("bassam", at: 0)],
                                  removals: [VoiceSync.Removal(key: "pack-bassam", removed: at(10))], excluded: [])
        XCTAssertTrue(plan.install.isEmpty)
        let again = VoiceSync.plan(local: [], remote: [file("bassam", at: 30)],
                                   removals: [VoiceSync.Removal(key: "pack-bassam", removed: at(10))], excluded: [])
        XCTAssertEqual(again.install.map(\.key), ["pack-bassam"], "added again after the removal")
    }

    func testTheNewerCopyOfAFileVoiceWins() {
        let newerThere = VoiceSync.plan(local: [file("bassam", version: "1.0", at: 0)],
                                        remote: [file("bassam", version: "1.1", at: 10)], removals: [], excluded: [])
        XCTAssertEqual(newerThere.replace.map(\.version), ["1.1"])
        let newerHere = VoiceSync.plan(local: [file("bassam", version: "1.2", at: 20)],
                                       remote: [file("bassam", version: "1.1", at: 10)], removals: [], excluded: [])
        XCTAssertEqual(newerHere.upload.map(\.version), ["1.2"])
        // a Voice Store voice is updated from the store on each device
        let store = VoiceSync.plan(local: [.pack(pack("khaled", version: "2", store: true), installed: at(20))],
                                   remote: [.pack(pack("khaled", version: "1", store: true), installed: at(0))],
                                   removals: [], excluded: [])
        XCTAssertTrue(store.isEmpty)
    }

    func testAVoiceInstalledHereAgainByHandIsNoLongerExcluded() {
        let plan = VoiceSync.plan(local: [file("sara", at: 5)], remote: [file("sara", at: 0)], removals: [], excluded: ["pack-sara"])
        XCTAssertEqual(plan.include, ["pack-sara"])
    }

    func testKeysThatCannotNameAFileAreIgnored() {
        var bad = file("x", at: 0)
        bad.key = "../escape"
        let plan = VoiceSync.plan(local: [bad], remote: [bad], removals: [], excluded: [])
        XCTAssertTrue(plan.isEmpty)
        XCTAssertFalse(VoiceSync.isSafe(".hidden"))
        XCTAssertTrue(VoiceSync.isSafe("rhvoice-ru-anna"))
    }

    func testTheFolderKeepsEntriesPacksAndRemovals() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-sync-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = VoiceSync.Folder(root: root)
        try folder.upload(file("bassam", at: 0)) { try Data("pack".utf8).write(to: $0) }
        try folder.upload(.pack(pack("khaled", store: true), installed: at(0)))
        var (entries, removals) = folder.list()
        XCTAssertEqual(Set(entries.map(\.key)), ["pack-bassam", "pack-khaled"])
        XCTAssertEqual(entries.first { $0.key == "pack-bassam" }?.size, 4)
        XCTAssertEqual(entries.first { $0.key == "pack-bassam" }?.added, at(0))
        XCTAssertTrue(removals.isEmpty)
        let copy = root.appendingPathComponent("copy.zip")
        try folder.copyPack("pack-bassam", to: copy)
        XCTAssertEqual(try String(contentsOf: copy, encoding: .utf8), "pack")

        try folder.remove("pack-bassam", at: at(10))
        (entries, removals) = folder.list()
        XCTAssertEqual(entries.map(\.key), ["pack-khaled"])
        XCTAssertEqual(removals, [VoiceSync.Removal(key: "pack-bassam", removed: at(10))])
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.pack("pack-bassam").path))

        // uploading it again clears its removal
        try folder.upload(file("bassam", at: 20)) { try Data("pack2".utf8).write(to: $0) }
        (entries, removals) = folder.list()
        XCTAssertEqual(Set(entries.map(\.key)), ["pack-bassam", "pack-khaled"])
        XCTAssertTrue(removals.isEmpty)
    }
}

/// Join networks in iCloud: a network learned on one device reaches the others, and the switch follows the latest change.
final class VoiceSyncNetworkTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func testANetworkLearnedHereIsUploadedAndOneFromElsewhereDownloaded() {
        let plan = VoiceSync.networkPlan(
            local: [.init(key: "pack-khaled-premium", hasNetwork: true, enabled: true, changed: t0),
                    .init(key: "pack-bassam-premium", hasNetwork: false, enabled: false, changed: nil)],
            remoteFiles: ["pack-bassam-premium"], remoteSwitches: [:])
        XCTAssertEqual(plan.uploadNetwork, ["pack-khaled-premium"])
        XCTAssertEqual(plan.download, ["pack-bassam-premium"])
        XCTAssertEqual(plan.uploadSwitch, ["pack-khaled-premium"], "a switch changed here and not in iCloud goes up")
    }

    func testTheSwitchFollowsTheLatestChange() {
        let remote = ["pack-k": VoiceSync.NetworkInfo(enabled: false, changed: t0.addingTimeInterval(10))]
        let older = VoiceSync.networkPlan(local: [.init(key: "pack-k", hasNetwork: true, enabled: true, changed: t0)],
                                          remoteFiles: ["pack-k"], remoteSwitches: remote)
        XCTAssertEqual(older.applySwitch, ["pack-k": false])
        XCTAssertTrue(older.uploadSwitch.isEmpty && older.uploadNetwork.isEmpty)
        let newer = VoiceSync.networkPlan(local: [.init(key: "pack-k", hasNetwork: true, enabled: true, changed: t0.addingTimeInterval(20))],
                                          remoteFiles: ["pack-k"], remoteSwitches: remote)
        XCTAssertEqual(newer.uploadSwitch, ["pack-k"])
        XCTAssertTrue(newer.applySwitch.isEmpty)
        let same = VoiceSync.networkPlan(local: [.init(key: "pack-k", hasNetwork: true, enabled: false, changed: nil)],
                                         remoteFiles: ["pack-k"], remoteSwitches: remote)
        XCTAssertTrue(same.isEmpty, "\(same)")
    }

    func testTheFolderKeepsNetworksAndRemovalTakesThemToo() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-sync-net-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = VoiceSync.Folder(root: root)
        let file = root.appendingPathComponent("local.fasihnet")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("net".utf8).write(to: file)
        try folder.uploadNetwork("pack-k", from: file)
        try folder.writeSwitch("pack-k", .init(enabled: true, changed: t0))
        XCTAssertEqual(try folder.readSwitch(folder.networkSwitch("pack-k")), .init(enabled: true, changed: t0))
        let copy = root.appendingPathComponent("copy.fasihnet")
        try folder.copyNetwork("pack-k", to: copy)
        XCTAssertEqual(try Data(contentsOf: copy), Data("net".utf8))
        try folder.remove("pack-k", at: t0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.network("pack-k").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.networkSwitch("pack-k").path))
    }
}
