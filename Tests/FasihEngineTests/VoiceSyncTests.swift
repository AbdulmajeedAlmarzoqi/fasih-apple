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

    /// A switch iCloud has in a version not downloaded yet (another device just changed it): this device neither writes
    /// its own over it nor follows an older one, until the new one is here. (Tried on two devices: each wrote its own
    /// switch over the other's, and the newer change never won.)
    func testASwitchNotDownloadedYetIsWaitedFor() {
        let mine = VoiceSync.LocalNetwork(key: "pack-k", hasNetwork: true, enabled: true, changed: t0)
        let waiting = VoiceSync.networkPlan(local: [mine], remoteFiles: ["pack-k"], remoteSwitches: [:], pendingSwitches: ["pack-k"])
        XCTAssertTrue(waiting.isEmpty, "\(waiting)")
        // once it is here, the latest change wins as before
        let arrived = VoiceSync.networkPlan(local: [mine], remoteFiles: ["pack-k"],
                                            remoteSwitches: ["pack-k": .init(enabled: false, changed: t0.addingTimeInterval(60))])
        XCTAssertEqual(arrived.applySwitch, ["pack-k": false])
        // the network itself still comes down while its switch is on its way
        let download = VoiceSync.networkPlan(local: [.init(key: "pack-k", hasNetwork: false, enabled: false, changed: nil)],
                                             remoteFiles: ["pack-k"], remoteSwitches: [:], pendingSwitches: ["pack-k"])
        XCTAssertEqual(download.download, ["pack-k"])
    }

    // MARK: - deleting a network (Voice Details)

    func local(_ key: String, network: Bool, enabled: Bool = false, learned: Double? = nil, changed: Double? = nil) -> VoiceSync.LocalNetwork {
        .init(key: key, hasNetwork: network, enabled: enabled, changed: changed.map { t0.addingTimeInterval($0) },
              learned: learned.map { t0.addingTimeInterval($0) })
    }

    /// Deleted from all devices: a copy learned before the removal is deleted here (switch included), and nothing goes
    /// up or comes down for it, even while iCloud still lists its file.
    func testANetworkDeletedFromAllDevicesIsDeletedHere() {
        let removal = [VoiceSync.NetworkRemoval(key: "pack-k", removed: t0.addingTimeInterval(10))]
        let plan = VoiceSync.networkPlan(local: [local("pack-k", network: true, enabled: true, learned: 0, changed: 0)],
                                         remoteFiles: ["pack-k"], remoteSwitches: ["pack-k": .init(enabled: true, changed: t0)],
                                         removals: removal)
        XCTAssertEqual(plan.remove, ["pack-k"])
        XCTAssertTrue(plan.uploadNetwork.isEmpty && plan.uploadSwitch.isEmpty && plan.download.isEmpty && plan.applySwitch.isEmpty,
                      "\(plan)")
        // a device without it: nothing to delete, and it is not downloaded
        let none = VoiceSync.networkPlan(local: [local("pack-k", network: false)], remoteFiles: ["pack-k"], remoteSwitches: [:],
                                         removals: removal)
        XCTAssertTrue(none.isEmpty, "\(none)")
        // a network from before the dates were kept (no date): older than any removal
        let undated = VoiceSync.networkPlan(local: [.init(key: "pack-k", hasNetwork: true, enabled: false, changed: nil)],
                                            remoteFiles: [], remoteSwitches: [:], removals: removal)
        XCTAssertEqual(undated.remove, ["pack-k"])
    }

    /// Learned again after the removal (here or on a device that learned it later): it stays, its removal is cleared
    /// and it goes to iCloud again.
    func testANetworkLearnedAgainAfterItsRemovalIsKept() {
        let plan = VoiceSync.networkPlan(local: [local("pack-k", network: true, enabled: true, learned: 20, changed: 20)],
                                         remoteFiles: [], remoteSwitches: [:],
                                         removals: [.init(key: "pack-k", removed: t0.addingTimeInterval(10))])
        XCTAssertEqual(plan.clearRemovals, ["pack-k"])
        XCTAssertEqual(plan.uploadNetwork, ["pack-k"])
        XCTAssertEqual(plan.uploadSwitch, ["pack-k"])
        XCTAssertTrue(plan.remove.isEmpty)
    }

    /// Switched on again after the removal, to learn the network anew: the removal doesn't undo it while it learns (it
    /// did, on a Mac: the switch went off and learning stopped at once, so no device could ever learn it again); a copy
    /// from before the removal is still deleted, switched on later or not.
    func testSwitchingOnAgainAfterTheRemovalLearnsAnew() {
        let removal = [VoiceSync.NetworkRemoval(key: "pack-k", removed: t0.addingTimeInterval(10))]
        let learning = VoiceSync.networkPlan(local: [local("pack-k", network: false, enabled: true, changed: 20)],
                                             remoteFiles: [], remoteSwitches: ["pack-k": .init(enabled: true, changed: t0)],
                                             removals: removal)
        XCTAssertTrue(learning.isEmpty, "\(learning)")
        // once learned, the removal is cleared and the network goes up
        let learned = VoiceSync.networkPlan(local: [local("pack-k", network: true, enabled: true, learned: 30, changed: 20)],
                                            remoteFiles: [], remoteSwitches: [:], removals: removal)
        XCTAssertEqual(learned.clearRemovals, ["pack-k"])
        XCTAssertEqual(learned.uploadNetwork, ["pack-k"])
        // switched on before the removal: the removal applies
        let before = VoiceSync.networkPlan(local: [local("pack-k", network: false, enabled: true, changed: 5)],
                                           remoteFiles: [], remoteSwitches: [:], removals: removal)
        XCTAssertEqual(before.remove, ["pack-k"])
        // an old copy, switched on after the removal: still deleted (the removal is about the copies learned before it)
        let old = VoiceSync.networkPlan(local: [local("pack-k", network: true, enabled: true, learned: 0, changed: 20)],
                                        remoteFiles: [], remoteSwitches: [:], removals: removal)
        XCTAssertEqual(old.remove, ["pack-k"])
    }

    /// Removed from this device only: not downloaded again, and its switch neither follows the other devices nor goes up;
    /// once the voice learns it here again, it is synced again.
    func testANetworkRemovedFromThisDeviceIsNotDownloadedAgain() {
        let remote = ["pack-k": VoiceSync.NetworkInfo(enabled: true, changed: t0.addingTimeInterval(30))]
        let plan = VoiceSync.networkPlan(local: [local("pack-k", network: false, changed: 40)], remoteFiles: ["pack-k"],
                                         remoteSwitches: remote, excluded: ["pack-k"])
        XCTAssertTrue(plan.isEmpty, "\(plan)")
        let again = VoiceSync.networkPlan(local: [local("pack-k", network: true, enabled: true, learned: 50, changed: 50)],
                                          remoteFiles: ["pack-k"], remoteSwitches: remote, excluded: ["pack-k"])
        XCTAssertEqual(again.include, ["pack-k"])
        XCTAssertEqual(again.uploadSwitch, ["pack-k"])
        XCTAssertTrue(again.uploadNetwork.isEmpty, "iCloud has the same network already")
        // another voice is not affected
        let other = VoiceSync.networkPlan(local: [local("pack-h", network: false)], remoteFiles: ["pack-h"], remoteSwitches: [:],
                                          excluded: ["pack-k"])
        XCTAssertEqual(other.download, ["pack-h"])
    }

    /// The folder: a removal deletes the file and the switch from iCloud and is listed until the network is uploaded again.
    func testTheFolderKeepsNetworkRemovals() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-sync-netrm-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = VoiceSync.Folder(root: root)
        let file = root.appendingPathComponent("local.fasihnet")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("net".utf8).write(to: file)
        try folder.uploadNetwork("pack-k", from: file)
        try folder.writeSwitch("pack-k", .init(enabled: true, changed: t0))
        try folder.removeNetwork("pack-k", at: t0.addingTimeInterval(10))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.network("pack-k").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.networkSwitch("pack-k").path))
        XCTAssertEqual(folder.listNetworkRemovals(), [.init(key: "pack-k", removed: t0.addingTimeInterval(10))])
        XCTAssertEqual(folder.removedNetworks.lastPathComponent, "RemovedNetworks", "not Removed, which holds the voices' removals")
        XCTAssertTrue(folder.list().removals.isEmpty, "a network's removal is not a voice's")
        // an old copy uploaded by a device that has not seen the removal yet does not undo it
        try folder.uploadNetwork("pack-k", from: file)
        XCTAssertEqual(folder.listNetworkRemovals().map(\.key), ["pack-k"])
        // learned again: the plan clears it
        try folder.clearNetworkRemoval("pack-k")
        XCTAssertTrue(folder.listNetworkRemovals().isEmpty)
    }

    /// A network copied from iCloud keeps the date it was learned, which a removal is compared with.
    func testACopiedNetworkKeepsItsDate() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-sync-netdate-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = VoiceSync.Folder(root: root)
        let file = root.appendingPathComponent("local.fasihnet")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("net".utf8).write(to: file)
        let learned = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: learned], ofItemAtPath: file.path)
        try folder.uploadNetwork("pack-k", from: file)
        let data = root.appendingPathComponent("data", isDirectory: true)
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        try folder.copyNetwork("pack-k", to: data.appendingPathComponent(JoinNetwork.fileName))
        let info = try XCTUnwrap(JoinNetwork.fileInfo(in: data))
        XCTAssertEqual(info.learned.timeIntervalSince1970, learned.timeIntervalSince1970, accuracy: 1)
        XCTAssertEqual(info.size, 3)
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

    /// A switch changed within a second (15:14:15.6) comes back from iCloud in whole seconds (15:14:15): it is the same
    /// change, and doesn't go up again. (Build 13 wrote it again at every look, on two devices.)
    func testASwitchIsComparedAsICloudKeepsIt() throws {
        let made = t0.addingTimeInterval(0.6)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-sync-switch-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = VoiceSync.Folder(root: root)
        try folder.writeSwitch("pack-k", .init(enabled: true, changed: made))
        let back = try folder.readSwitch(folder.networkSwitch("pack-k"))
        XCTAssertEqual(back.changed, t0, "whole seconds in iCloud")
        let mine = VoiceSync.LocalNetwork(key: "pack-k", hasNetwork: true, enabled: true, changed: made)
        let plan = VoiceSync.networkPlan(local: [mine], remoteFiles: ["pack-k"], remoteSwitches: ["pack-k": back])
        XCTAssertTrue(plan.isEmpty, "\(plan)")
        // a change a second or more later still goes up, and a later one elsewhere still wins
        let later = VoiceSync.networkPlan(local: [.init(key: "pack-k", hasNetwork: true, enabled: false, changed: t0.addingTimeInterval(1))],
                                          remoteFiles: ["pack-k"], remoteSwitches: ["pack-k": back])
        XCTAssertEqual(later.uploadSwitch, ["pack-k"])
        let elsewhere = VoiceSync.networkPlan(local: [.init(key: "pack-k", hasNetwork: true, enabled: false, changed: t0.addingTimeInterval(-0.5))],
                                              remoteFiles: ["pack-k"], remoteSwitches: ["pack-k": back])
        XCTAssertEqual(elsewhere.applySwitch, ["pack-k": true])
        XCTAssertEqual(VoiceSync.wholeSeconds(made), t0)
        XCTAssertEqual(VoiceSync.wholeSeconds(.distantPast), .distantPast)
    }

    // MARK: - Fasih 3.1: networks of version 3

    /// Each version of the network files has its own name in iCloud: version 1 as Fasih 2.2 named it, this version
    /// with its number, so devices with different versions of Fasih never write over each other's.
    func testANetworkFileNameSaysItsVersion() {
        XCTAssertEqual(JoinNetwork.version, 3)
        XCTAssertEqual(VoiceSync.networkFileName("pack-k"), "pack-k.v3.fasihnet")
        XCTAssertEqual(VoiceSync.networkFileName("pack-k", version: 2), "pack-k.v2.fasihnet")
        XCTAssertEqual(VoiceSync.networkFileName("pack-k", version: 1), "pack-k.fasihnet")
        for (name, key, version) in [("pack-k.v2.fasihnet", "pack-k", 2), ("pack-k.fasihnet", "pack-k", 1),
                                     ("pack-khaled-premium.v10.fasihnet", "pack-khaled-premium", 10),
                                     ("pack-k.vx.fasihnet", "pack-k.vx", 1), ("pack-k.v1.fasihnet", "pack-k.v1", 1)] {
            let f = VoiceSync.networkFile(name)
            XCTAssertEqual(f?.key, key, name)
            XCTAssertEqual(f?.version, version, name)
        }
        for name in ["pack-k.json", ".v2.fasihnet", "pack k.v2.fasihnet", ".fasihnet"] {
            XCTAssertNil(VoiceSync.networkFile(name), name)
        }
    }

    /// A version 1 network in iCloud (from a device with Fasih 2.2 before 2.23) is never downloaded, and doesn't keep
    /// this version's from going up; once this version's is up, the version 1 copy is deleted from iCloud.
    func testANetworkOfAnEarlierFasihInICloudIsNotTakenNorInTheWay() {
        // nothing here, only version 1 in iCloud: nothing comes down (the engine would not use it)
        let none = VoiceSync.networkPlan(local: [local("pack-k", network: false, enabled: true, changed: 0)], remoteFiles: [],
                                         remoteSwitches: ["pack-k": .init(enabled: true, changed: t0)], remoteLegacy: ["pack-k"])
        XCTAssertTrue(none.isEmpty, "\(none)")
        // learned here in this version: it goes up beside the version 1 copy, which goes
        let up = VoiceSync.networkPlan(local: [local("pack-k", network: true, enabled: true, learned: 50, changed: 0)],
                                       remoteFiles: [], remoteSwitches: ["pack-k": .init(enabled: true, changed: t0)],
                                       remoteLegacy: ["pack-k"])
        XCTAssertEqual(up.uploadNetwork, ["pack-k"])
        XCTAssertEqual(up.removeLegacy, ["pack-k"])
        XCTAssertTrue(up.uploadSwitch.isEmpty && up.applySwitch.isEmpty, "the switch is the same for every version: \(up)")
    }

    /// A version 1 network here (learned before 2.23, out of date) takes this version's from iCloud in its place; the
    /// version 1 copy in iCloud is deleted once, and not again when a device with an earlier Fasih uploads its own again.
    func testANetworkOutOfDateHereTakesTheNewOne() {
        let outOfDate = local("pack-k", network: false, enabled: true, learned: 0, changed: 0)
        let plan = VoiceSync.networkPlan(local: [outOfDate], remoteFiles: ["pack-k"],
                                         remoteSwitches: ["pack-k": .init(enabled: true, changed: t0)], remoteLegacy: ["pack-k"])
        XCTAssertEqual(plan.download, ["pack-k"])
        XCTAssertEqual(plan.removeLegacy, ["pack-k"])
        XCTAssertTrue(plan.uploadNetwork.isEmpty, "an out-of-date network never goes up")
        let again = VoiceSync.networkPlan(local: [outOfDate], remoteFiles: ["pack-k"],
                                          remoteSwitches: ["pack-k": .init(enabled: true, changed: t0)], remoteLegacy: ["pack-k"],
                                          legacyRemoved: ["pack-k"])
        XCTAssertEqual(again.download, ["pack-k"])
        XCTAssertTrue(again.removeLegacy.isEmpty, "deleted once only: \(again)")
        // the new one here: nothing to do, whatever iCloud still has of version 1
        let done = VoiceSync.networkPlan(local: [local("pack-k", network: true, enabled: true, learned: 60, changed: 0)],
                                         remoteFiles: ["pack-k"], remoteSwitches: ["pack-k": .init(enabled: true, changed: t0)],
                                         remoteLegacy: ["pack-k"], legacyRemoved: ["pack-k"])
        XCTAssertTrue(done.isEmpty, "\(done)")
    }

    /// Two devices, one with its network out of date and one that learned it again: neither switch moves (the out-of-date
    /// one keeps the person's choice, on, until the new network arrives), so nothing goes back and forth through iCloud.
    func testAnOutOfDateNetworkMovesNoSwitch() {
        let remote = ["pack-k": VoiceSync.NetworkInfo(enabled: true, changed: t0)]
        let a = VoiceSync.networkPlan(local: [local("pack-k", network: false, enabled: true, learned: 0, changed: 0)],
                                      remoteFiles: ["pack-k"], remoteSwitches: remote)
        let b = VoiceSync.networkPlan(local: [local("pack-k", network: true, enabled: true, learned: 100, changed: 0)],
                                      remoteFiles: ["pack-k"], remoteSwitches: remote)
        XCTAssertEqual(a, { var p = VoiceSync.NetworkPlan(); p.download = ["pack-k"]; return p }())
        XCTAssertTrue(b.isEmpty, "\(b)")
        // not downloaded yet when the person turns it off here: the change goes up as any other
        let off = VoiceSync.networkPlan(local: [local("pack-k", network: false, enabled: false, learned: 0, changed: 30)],
                                        remoteFiles: ["pack-k"], remoteSwitches: remote)
        XCTAssertEqual(off.uploadSwitch, ["pack-k"])
        XCTAssertEqual(off.download, ["pack-k"])
    }

    /// The folder: this version's network under its own name, the version 1 copy left alone until it is deleted, and both
    /// deleted with a removal from all devices or the voice's.
    func testTheFolderKeepsEachVersionApart() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-sync-netv3-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = VoiceSync.Folder(root: root)
        let file = root.appendingPathComponent("local.fasihnet")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("v3".utf8).write(to: file)
        try folder.prepare()
        let previous = folder.network("pack-k", version: 2)
        let future = folder.network("pack-k", version: 4)
        try Data("v2".utf8).write(to: previous)
        try Data("v4".utf8).write(to: future)
        try Data("v1".utf8).write(to: folder.legacyNetwork("pack-k"))
        try folder.uploadNetwork("pack-k", from: file)
        XCTAssertEqual(folder.network("pack-k").lastPathComponent, "pack-k.v3.fasihnet")
        XCTAssertEqual(try Data(contentsOf: folder.network("pack-k")), Data("v3".utf8))
        XCTAssertEqual(try Data(contentsOf: folder.legacyNetwork("pack-k")), Data("v1".utf8), "the upload leaves version 1 alone")
        let copy = root.appendingPathComponent("copy.fasihnet")
        try folder.copyNetwork("pack-k", to: copy)
        XCTAssertEqual(try Data(contentsOf: copy), Data("v3".utf8), "this version's comes down")
        XCTAssertTrue(FileManager.default.fileExists(atPath: previous.path))
        try folder.removeLegacyNetwork("pack-k")
        XCTAssertFalse(FileManager.default.fileExists(atPath: previous.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: future.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.legacyNetwork("pack-k").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.network("pack-k").path))
        try folder.removeLegacyNetwork("pack-k")   // already gone: nothing to do
        // a removal from all devices, and a voice's removal, take every version
        for remove in [{ try folder.removeNetwork("pack-k", at: self.t0) }, { try folder.remove("pack-k", at: self.t0) }] {
            try Data("v1".utf8).write(to: folder.legacyNetwork("pack-k"))
            try folder.uploadNetwork("pack-k", from: file)
            try Data("v2".utf8).write(to: previous)
            try remove()
            XCTAssertFalse(FileManager.default.fileExists(atPath: previous.path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: future.path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: folder.network("pack-k").path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: folder.legacyNetwork("pack-k").path))
        }
    }
}
