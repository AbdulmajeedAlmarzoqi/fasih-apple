import FasihEngine
@testable import FasihKit
import Foundation
import XCTest

/// Diagnostics keep no user content: paths, names in quotes, addresses and the user's own voices are taken out of every
/// message, a request is described by its shape, and the file stays small, recent and readable by the app.
final class DiagnosticsTests: XCTestCase {
    private let noVoices = Diagnostics.UserVoices(packs: [])

    /// The engine tests' folders: the settings summary looks at the installed voices, and must not be the first to set
    /// where they are (the real App Group, for the tests that follow).
    override class func setUp() { EngineTests.setUp() }

    private func pack(_ id: String, name: String, nameAr: String = "", dataUrl: String, quality: String? = nil,
                      language: String? = nil) -> VoicePack {
        VoicePack(id: id, name: name, name_ar: nameAr, gender: "male", description: "", version: "1.0", dataUrl: dataUrl,
                  dataMd5: "", size: 1, language: language, quality: quality)
    }

    // MARK: - redaction

    func testPathsKeepOnlyFasihsOwnFolders() {
        let r = { Diagnostics.redact($0, userVoices: self.noVoices) }
        XCTAssertEqual(r("/private/var/mobile/Containers/Shared/AppGroup/0F1E2D3C-4B5A-6978-8796-A5B4C3D2E1F0/Library/Application Support/Fasih/settings.json"),
                       "<app group>/Library/Application Support/Fasih/settings.json")
        XCTAssertEqual(r("/var/containers/Bundle/Application/0F1E2D3C-4B5A-6978-8796-A5B4C3D2E1F0/Fasih.app"), "<app bundle>/Fasih.app")
        XCTAssertEqual(r("/Users/someone/Library/Group Containers/JLNFD3HP3G.com.abdulmajeedalmarzoqi.fasih/Library/Caches"),
                       "<app group>/Library/Caches")
        XCTAssertEqual(r("/Users/someone/Library/Developer/CoreSimulator/Devices/0F1E2D3C-4B5A-6978-8796-A5B4C3D2E1F0/data/Containers/Shared/AppGroup/1F1E2D3C-4B5A-6978-8796-A5B4C3D2E1F0/x"),
                       "<app group>/x")
        // the user's own files: nothing but the extension is left
        XCTAssertEqual(r("couldn’t read /Users/someone/Documents/My Secret Book.epub"), "couldn’t read ~/<file>.epub")
        XCTAssertEqual(r("file:///Users/someone/Desktop/notes.txt failed"), "~/<file>.txt failed")
        XCTAssertEqual(r("/private/var/mobile/Containers/Data/Application/0F1E2D3C-4B5A-6978-8796-A5B4C3D2E1F0/tmp/fasih-x/Book of Mine.docx"),
                       "<container>/<file>.docx")
        XCTAssertEqual(r("/Volumes/Ahmad’s Drive/voices/bassam.zip"), "/Volumes/<volume>/<file>.zip")
        XCTAssertEqual(r("copy /Users/a/x y.txt to /Users/a/Desktop/z w.txt, done"), "copy ~/<file>.txt to ~/<file>.txt, done")
        XCTAssertEqual(r("folder /Users/a/My Folder failed"), "folder ~/<file>")
        XCTAssertEqual(r("/private/var/mobile/Library/Mobile Documents/iCloud~com~x/Documents/a.txt"), "<iCloud>/<file>.txt")
        for s in [r("/Users/someone/x"), r("/Users/someone")] {
            XCTAssertFalse(s.contains("someone"), s)
        }
    }

    func testNamesAddressesAndIdentifiersAreTakenOut() {
        let r = { Diagnostics.redact($0, userVoices: self.noVoices) }
        XCTAssertEqual(r("The file “رسالتي.txt” couldn’t be opened."), "The file “…” couldn’t be opened.")
        XCTAssertEqual(r("le fichier « Livre » est introuvable"), "le fichier «…» est introuvable")
        XCTAssertEqual(r("account someone.name+x@icloud.com"), "account <email>")
        XCTAssertEqual(r("host 192.168.1.20 and fe80::1c2b:3a4d:5e6f:7081"), "host <ip> and <ip>")
        XCTAssertEqual(r("work fasih-x-0F1E2D3C-4B5A-6978-8796-A5B4C3D2E1F0"), "work fasih-x-<UUID>")
        // what diagnostics do say stays
        XCTAssertEqual(r("request #12 finished: 820 ms, rate 1.90, ar-SA, 12:45:03"), "request #12 finished: 820 ms, rate 1.90, ar-SA, 12:45:03")
    }

    func testTheUsersOwnVoicesAreNumbered() {
        let voices = Diagnostics.UserVoices(packs: [
            pack("haytham-premium", name: "Haytham", dataUrl: "https://example.com/h.zip", quality: "premium"),
            pack("mona", name: "Mona", nameAr: "منى", dataUrl: "", quality: "premium"),
            pack("bassam", name: "Bassam", nameAr: "بسام", dataUrl: ""),
        ], sizes: ["mona": 182_000_000])
        XCTAssertEqual(voices.entries.count, 2)
        XCTAssertEqual(voices.label(for: "Bassam"), "user voice 1 (ar, compact)")
        XCTAssertEqual(voices.label(for: "mona"), "user voice 2 (ar, premium, 182 MB)")
        XCTAssertNil(voices.label(for: "Haytham"))
        let s = Diagnostics.redact("voice Bassam (com.abdulmajeedalmarzoqi.fasih.voice.bassam), Arabic منى, Haytham; Bassamy stays",
                                   userVoices: voices)
        XCTAssertEqual(s, "voice user voice 1 (com.abdulmajeedalmarzoqi.fasih.voice.user voice 1), Arabic user voice 2, Haytham; Bassamy stays")
    }

    func testErrorsAreTheirDomainAndCode() {
        let ns = NSError(domain: NSCocoaErrorDomain, code: 260, userInfo: [
            NSFilePathErrorKey: "/Users/someone/Documents/Private.txt",
            NSLocalizedDescriptionKey: "The file “Private.txt” couldn’t be opened.",
            NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: 2),
        ])
        XCTAssertEqual(Diagnostics.describe(ns), "NSCocoaErrorDomain 260 (underlying NSPOSIXErrorDomain 2)")
        let swift = Diagnostics.describe(ZipArchive.ZipError.damaged("data/units.bin"))
        XCTAssertTrue(swift.contains("damaged(\"data/units.bin\")"), swift)
        XCTAssertEqual(Diagnostics.failureCategory(URLError(.notConnectedToInternet)), "offline")
        XCTAssertEqual(Diagnostics.failureCategory(NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))), "storage")
    }

    // MARK: - shapes

    func testATextIsDescribedByItsShape() {
        XCTAssertEqual(Diagnostics.shape(of: "سلام 12 ok!"), "11 characters: Arabic 44%, Latin 22%, digits 22%, other 11%")
        XCTAssertEqual(Diagnostics.shape(of: "   "), "3 characters (spaces only)")
        XCTAssertEqual(Diagnostics.shape(of: "٣"), "1 characters: Arabic 0%, Latin 0%, digits 100%, other 0%")
    }

    func testARequestIsDescribedByItsShapeNeverItsText() {
        let ssml = #"<speak><prosody rate="190%"><s><lang xml:lang="ar-SA">مرحبا بكم <mark name="m1"/>في فصيح</lang></s>"#
            + #"<s><lang xml:lang="en-US">Hello there</lang></s></prosody></speak>"#
        let sequence = SSMLReader.read(ssml)
        let shape = Diagnostics.shape(of: sequence, ssml: ssml)
        XCTAssertTrue(shape.contains("1 marks"), shape)
        XCTAssertTrue(shape.contains("ar-SA"), shape)
        XCTAssertTrue(shape.contains("en-US"), shape)
        XCTAssertTrue(shape.contains("SSML 7 elements"), shape)
        XCTAssertTrue(shape.contains("spelled false"), shape)
        for word in ["مرحبا", "فصيح", "Hello", "there", "m1"] {
            XCTAssertFalse(shape.contains(word), "\(word) in \(shape)")
        }
        let spelled = Diagnostics.shape(of: SSMLReader.read("<speak><say-as interpret-as=\"characters\">ب</say-as></speak>"))
        XCTAssertTrue(spelled.contains("spelled true"), spelled)
        XCTAssertFalse(spelled.contains("ب"), spelled)
        XCTAssertEqual(Diagnostics.languageCode("ar-SA"), "ar-SA")
        XCTAssertEqual(Diagnostics.languageCode("<script>"), "other")
    }

    func testTheSettingsSummaryHasNoTextAndNamesUserVoicesByNumber() {
        var s = FasihSettings()
        s.voice = "Aseel"
        let summary = Diagnostics.settingsSummary(s)
        XCTAssertTrue(summary.hasPrefix("voice Aseel, secondary automatic"), summary)
        XCTAssertTrue(summary.contains("reading switches CDhTXAEP"), summary)
        XCTAssertTrue(summary.contains("Phonon own diacritics false final vowels true variation 30 wait false,"), summary)
    }

    func testDiagnosticsStayOnUntilTurnedOffAndHonourTheOldWeek() throws {
        var s = FasihSettings()
        XCTAssertFalse(s.detailedDiagnostics)
        s.detailedDiagnostics = true
        XCTAssertTrue(s.diagnosticsOn)
        // 2.1.1's week, still running: on until it ends
        var old = FasihSettings()
        old.diagnosticsUntil = Date().addingTimeInterval(3600)
        XCTAssertTrue(old.detailedDiagnostics)
        old.detailedDiagnostics = false
        XCTAssertNil(old.diagnosticsUntil)
        XCTAssertFalse(old.detailedDiagnostics)
        // settings written by 2.1.1 decode with diagnostics off
        let json = #"{"voice": "Riad", "diagnosticsUntil": 0}"#
        let decoded = try JSONDecoder().decode(FasihSettings.self, from: Data(json.utf8))
        XCTAssertFalse(decoded.detailedDiagnostics)
        let round = try JSONDecoder().decode(FasihSettings.self, from: JSONEncoder().encode(s))
        XCTAssertTrue(round.diagnosticsOn)
    }

    /// What Share Diagnostics sends: a header (no region of the languages), then the lines as kept.
    func testTheReport() {
        let line = "2026-12-17T10:00:00.000Z\tapp\tapp\tapp started"
        let report = Diagnostics.report(lines: [line], appLanguage: "ar", deviceLanguage: "ar-SA", settings: FasihSettings())
        XCTAssertTrue(report.hasPrefix("Fasih Diagnostics\n"), report)
        XCTAssertTrue(report.contains("Diagnostics: off, 1 events"), report)
        XCTAssertTrue(report.contains(", language ar\n"), report)
        XCTAssertFalse(report.contains("ar-SA"), report)
        XCTAssertTrue(report.contains("Settings: voice Aseel"), report)
        XCTAssertTrue(report.hasSuffix(line + "\n"), report)
    }

    // MARK: - the file

    private func folder() -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-diag-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: u) }
        return u
    }

    func testBothProcessesWriteAndTheAppReadsInTimeOrder() {
        let dir = folder()
        let app = DiagnosticsFile(folder: dir, process: .app)
        let ext = DiagnosticsFile(folder: dir, process: .extension, mayCreate: false)
        app.prepare()
        let t = Date()
        ext.appendNow(category: "speech", message: "request #1\tfinished\nnext", date: t.addingTimeInterval(1))
        app.appendNow(category: "app", message: "app started", date: t)
        ext.appendNow(category: "speech", message: "request #2 finished", date: t.addingTimeInterval(2))
        let lines = app.lines()
        XCTAssertEqual(lines.count, 3)
        XCTAssertTrue(lines[0].hasSuffix("\tapp\tapp\tapp started"), lines[0])
        XCTAssertTrue(lines[1].hasSuffix("\textension\tspeech\trequest #1 finished next"), lines[1])
        XCTAssertTrue(lines[2].contains("request #2"), lines[2])
        XCTAssertTrue(lines[0].contains("Z\t"), "times are UTC: \(lines[0])")
        app.clear()
        XCTAssertEqual(app.lines(), [])
        // the files stay, for the extension to write into
        ext.appendNow(category: "speech", message: "after clearing")
        XCTAssertEqual(app.lines().count, 1)
    }

    func testTheExtensionWritesOnlyIntoAFileTheAppMade() {
        let dir = folder()
        let ext = DiagnosticsFile(folder: dir, process: .extension, mayCreate: false)
        ext.appendNow(category: "speech", message: "lost")
        XCTAssertFalse(FileManager.default.fileExists(atPath: ext.url(for: .extension).path))
    }

    func testAFileIsCutToItsNewestLines() throws {
        let dir = folder()
        let app = DiagnosticsFile(folder: dir, process: .app, maxBytes: 4000, keepBytes: 2000)
        for i in 0..<400 { app.appendNow(category: "speech", message: "event \(i) " + String(repeating: "x", count: 20)) }
        let size = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: app.url(for: .app).path)[.size] as? Int)
        XCTAssertLessThanOrEqual(size, 4000)
        let lines = app.lines()
        XCTAssertTrue(lines.last?.contains("event 399 ") ?? false)
        XCTAssertFalse(lines.contains { $0.contains("event 0 ") })
        // whole lines only
        for l in lines { XCTAssertNotNil(DiagnosticsFile.date(ofLine: Data(l.utf8)), l) }
    }

    /// iOS: the speech extension's file is in its own container, which it may make; the app's instance reads only the
    /// app's file, and the extension's lines come to it through the unit's state.
    func testEachProcessKeepsItsOwnFileWhereTheyAreApart() {
        let appFolder = folder(), extensionFolder = folder()
        let app = DiagnosticsFile(folder: appFolder, process: .app, files: [.app])
        let ext = DiagnosticsFile(folder: extensionFolder, process: .extension, mayCreate: true, files: [.extension])
        let t = Date()
        app.appendNow(category: "app", message: "app started", date: t)
        ext.appendNow(category: "speech", message: "request #1 finished", date: t.addingTimeInterval(-1))
        ext.appendNow(category: "speech", message: "request #2 finished", date: t.addingTimeInterval(1))
        XCTAssertTrue(FileManager.default.fileExists(atPath: ext.url(for: .extension).path))
        XCTAssertEqual(app.lines().count, 1)
        XCTAssertEqual(ext.lines().count, 2)
        // the extension's answer, merged by time
        let reply = DiagnosticsExchange.reply(nil, lines: ext.lines())
        let merged = DiagnosticsFile.merge([app.lines(), DiagnosticsExchange.lines(in: reply) ?? []])
        XCTAssertEqual(merged.map { $0.components(separatedBy: "\t").last ?? "" },
                       ["request #1 finished", "app started", "request #2 finished"])
        ext.clear()
        XCTAssertEqual(ext.lines(), [])
        XCTAssertEqual(app.lines().count, 1)
    }

    func testTheStateExchange() {
        let base: [String: Any] = ["type": 1_635_087_216, "subtype": 1_718_839_656, "manufacturer": 1_181_968_744,
                                   "version": 131_584, "name": "Fasih"]
        XCTAssertNil(DiagnosticsExchange.request(in: base))
        XCTAssertNil(DiagnosticsExchange.request(in: nil))
        XCTAssertNil(DiagnosticsExchange.request(in: [DiagnosticsExchange.requestKey: "write"]))
        XCTAssertNil(DiagnosticsExchange.request(in: [DiagnosticsExchange.requestKey: 1]))
        // a request keeps the unit's own state
        let asking = DiagnosticsExchange.state(base, asking: .read)
        XCTAssertEqual(DiagnosticsExchange.request(in: asking), .read)
        XCTAssertEqual(asking["name"] as? String, "Fasih")
        XCTAssertEqual(DiagnosticsExchange.request(in: DiagnosticsExchange.state(nil, asking: .delete)), .delete)
        // the answer: the unit's state with the lines, and no request left in it
        let lines = ["2026-12-17T10:00:00.000Z\textension\tspeech\trequest #1", "2026-12-17T10:00:01.000Z\textension\tengine\tx"]
        let reply = DiagnosticsExchange.reply(asking, lines: lines)
        XCTAssertNil(DiagnosticsExchange.request(in: reply))
        XCTAssertEqual(reply["type"] as? Int, 1_635_087_216)
        XCTAssertEqual(DiagnosticsExchange.lines(in: reply), lines)
        XCTAssertEqual(DiagnosticsExchange.lines(in: DiagnosticsExchange.reply(nil, lines: [])), [])
        XCTAssertNil(DiagnosticsExchange.lines(in: base))
        // the state is a property list, as the system carries it between the app and the extension
        XCTAssertTrue(PropertyListSerialization.propertyList(reply, isValidFor: .binary))
    }

    func testMergingKeepsTimeOrderAndLeavesOutLinesWithoutATime() {
        let a = ["2026-12-17T10:00:02.000Z\tapp\tapp\ta2", "2026-12-17T10:00:00.000Z\tapp\tapp\ta0"]
        let b = ["garbage", "2026-12-17T10:00:01.000Z\textension\tspeech\tb1", "2026-12-17T10:00:02.000Z\textension\tspeech\tb2"]
        let merged = DiagnosticsFile.merge([a, b]).map { $0.components(separatedBy: "\t").last ?? "" }
        XCTAssertEqual(merged, ["a0", "b1", "a2", "b2"])
        let since = DiagnosticsFile.merge([a, b], since: ISO8601DateFormatter().date(from: "2026-12-17T10:00:01Z")!)
        XCTAssertEqual(since.count, 3)
    }

    func testTheReportSaysWhatItCouldNotInclude() {
        let report = Diagnostics.report(lines: [], appLanguage: "en", deviceLanguage: "en", settings: FasihSettings(),
                                        notes: ["Speech extension: its events could not be read (timed out)."])
        XCTAssertTrue(report.contains("\nSpeech extension: its events could not be read (timed out).\n"), report)
    }

    func testLinesOlderThanTwoWeeksAreDropped() {
        let dir = folder()
        let app = DiagnosticsFile(folder: dir, process: .app)
        let now = Date()
        app.appendNow(category: "app", message: "old", date: now.addingTimeInterval(-15 * 24 * 3600))
        app.appendNow(category: "app", message: "recent", date: now.addingTimeInterval(-13 * 24 * 3600))
        XCTAssertEqual(app.lines(now: now).count, 1)
        app.prepare(now: now)
        let text = (try? String(contentsOf: app.url(for: .app), encoding: .utf8)) ?? ""
        XCTAssertFalse(text.contains("\told"), text)
        XCTAssertTrue(text.contains("recent"), text)
    }
}
