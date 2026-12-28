@testable import FasihKit
import Foundation
import XCTest

/// What's New: a GitHub release's Markdown read in the app's language, in both of the forms the notes are written in,
/// and the sheets shown when the app opens.
final class ReleaseNotesTests: XCTestCase {
    /// As Fasih 2.1.1's release is published: English, a rule, then the Arabic in a right-to-left block.
    static let published = """
    This update makes Fasih's voices in every language available in the VoiceOver rotor, and makes speech more reliable.

    ### VoiceOver

    - Fasih’s English and French voices are now available in the VoiceOver rotor under their own language
    - Speech volume now changes the same way as Apple’s voices, **all the way down**

    ### Performance and Reliability

    - Fixes an issue where speech could stop responding
      when reading certain numbers
    - Fixes brief interruptions in speech

    ---

    <div dir="rtl">

    يجعل هذا التحديث أصوات فصيح بكل لغاتها متاحة في دوّار التعليق الصوتي.

    ### التعليق الصوتي

    - أصبحت أصوات فصيح الإنجليزية والفرنسية متاحة في دوّار التعليق الصوتي ضمن لغاتها
    - أصبح مستوى صوت النطق يتغيّر بالطريقة نفسها التي تتغيّر بها أصوات Apple

    ### الأداء والثبات

    - يعالج انقطاعات قصيرة في النطق

    </div>
    """

    func testThePublishedFormInEnglish() throws {
        let notes = try XCTUnwrap(ReleaseNotes.parse(Self.published, language: "en"))
        XCTAssertEqual(notes.language, "en")
        XCTAssertFalse(notes.isRightToLeft)
        XCTAssertEqual(notes.intro, ["This update makes Fasih's voices in every language available in the VoiceOver rotor, and makes speech more reliable."])
        XCTAssertEqual(notes.sections.map(\.title), ["VoiceOver", "Performance and Reliability"])
        XCTAssertEqual(notes.sections[0].items.count, 2)
        XCTAssertEqual(notes.sections[0].items[1], "Speech volume now changes the same way as Apple’s voices, **all the way down**")
        // an item over two lines is one item
        XCTAssertEqual(notes.sections[1].items[0], "Fixes an issue where speech could stop responding when reading certain numbers")
        XCTAssertFalse(notes.sections.flatMap(\.items).contains { $0.contains("<") || $0.contains("---") })
    }

    func testThePublishedFormInArabic() throws {
        for language in ["ar", "ar-SA", "AR"] {
            let notes = try XCTUnwrap(ReleaseNotes.parse(Self.published, language: language))
            XCTAssertEqual(notes.language, "ar")
            XCTAssertTrue(notes.isRightToLeft)
            XCTAssertEqual(notes.intro, ["يجعل هذا التحديث أصوات فصيح بكل لغاتها متاحة في دوّار التعليق الصوتي."])
            XCTAssertEqual(notes.sections.map(\.title), ["التعليق الصوتي", "الأداء والثبات"])
            XCTAssertEqual(notes.sections.map(\.items.count), [2, 1])
        }
    }

    func testMarkedParts() throws {
        let body = """
        <!-- lang:ar -->
        ## الأصوات
        * صوت جديد
        <!-- lang:en -->
        Intro line one
        continues here.

        ## Voices
        1. A new voice
        2) Another
        """
        let en = try XCTUnwrap(ReleaseNotes.parse(body, language: "en"))
        XCTAssertEqual(en.intro, ["Intro line one continues here."])
        XCTAssertEqual(en.sections.first?.items, ["A new voice", "Another"])
        let ar = try XCTUnwrap(ReleaseNotes.parse(body, language: "ar"))
        XCTAssertEqual(ar.sections.first?.title, "الأصوات")
        XCTAssertEqual(ar.sections.first?.items, ["صوت جديد"])
    }

    func testThreeLanguagesStaySeparateInTheInstalledVersionsNotes() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let body = try String(contentsOf: root.appendingPathComponent("docs/releases/3.2.md"), encoding: .utf8)
        let english = try XCTUnwrap(ReleaseNotes.parse(body, language: "en-GB"))
        let french = try XCTUnwrap(ReleaseNotes.parse(body, language: "fr-CA"))
        let arabic = try XCTUnwrap(ReleaseNotes.parse(body, language: "ar-SA"))
        XCTAssertEqual(english.language, "en")
        XCTAssertEqual(french.language, "fr")
        XCTAssertEqual(arabic.language, "ar")
        XCTAssertFalse(french.isRightToLeft)
        XCTAssertTrue(arabic.isRightToLeft)
        XCTAssertEqual(english.sections.first?.title, "Voices")
        XCTAssertEqual(french.sections.first?.title, "Voix")
        XCTAssertEqual(arabic.sections.first?.title, "الأصوات")
        XCTAssertEqual(english.sections.map(\.items.count), french.sections.map(\.items.count))
        XCTAssertEqual(english.sections.map(\.items.count), arabic.sections.map(\.items.count))
    }

    func testOtherLanguagesAndMissingPartsFallBackToEnglish() throws {
        XCTAssertEqual(ReleaseNotes.parse(Self.published, language: "fr")?.language, "en")
        let englishOnly = "### Fixes\n- One fix\n"
        let notes = try XCTUnwrap(ReleaseNotes.parse(englishOnly, language: "ar"))
        XCTAssertEqual(notes.language, "en")
        XCTAssertEqual(notes.sections.first?.items, ["One fix"])
        // an empty Arabic part
        let emptyArabic = "- Fix\n\n---\n\n<div dir=\"rtl\">\n\n</div>\n"
        XCTAssertEqual(ReleaseNotes.parse(emptyArabic, language: "ar")?.language, "en")
        XCTAssertNil(ReleaseNotes.parse("   \n<div dir=\"rtl\"></div>", language: "en"))
        // Windows line ends
        XCTAssertEqual(ReleaseNotes.parse("### A\r\n- b\r\n", language: "en")?.sections.first?.items, ["b"])
    }

    /// This version's notes, as published on GitHub (`docs/releases/VERSION.md`, the release's body): ready for the
    /// version the project builds, in both languages, with the same sections.
    func testThisVersionsNotesAreReadyForGitHub() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let project = try String(contentsOf: root.appendingPathComponent("App/project.yml"), encoding: .utf8)
        let version = try XCTUnwrap(project.range(of: #"MARKETING_VERSION: "([0-9.]+)""#, options: .regularExpression)
            .map { String(project[$0]).components(separatedBy: "\"")[1] })
        let body = try String(contentsOf: root.appendingPathComponent("docs/releases/\(version).md"), encoding: .utf8)
        let en = try XCTUnwrap(ReleaseNotes.parse(body, language: "en"))
        let ar = try XCTUnwrap(ReleaseNotes.parse(body, language: "ar"))
        XCTAssertEqual(en.language, "en")
        XCTAssertEqual(ar.language, "ar")
        XCTAssertFalse(en.sections.isEmpty)
        XCTAssertEqual(en.sections.count, ar.sections.count)
        XCTAssertEqual(en.sections.map(\.items.count), ar.sections.map(\.items.count), "the same items in both languages")
    }

    /// Why notes can't be shown: no connection (a warning), none published (What's New is hidden), or GitHub's error.
    func testWhyNotesAreUnavailable() {
        XCTAssertEqual(ReleaseNotes.unavailable(URLError(.notConnectedToInternet)), .offline)
        XCTAssertEqual(ReleaseNotes.unavailable(URLError(.timedOut)), .offline)
        XCTAssertEqual(ReleaseNotes.unavailable(URLError(.cannotFindHost)), .offline)
        XCTAssertEqual(ReleaseNotes.unavailable(ReleaseNotes.FetchError.notFound), .notPublished)
        XCTAssertEqual(ReleaseNotes.unavailable(ReleaseNotes.FetchError.badResponse(403)), .failed)
        XCTAssertEqual(ReleaseNotes.unavailable(DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: ""))), .failed)
    }

    func testTheReleaseAddress() {
        XCTAssertEqual(ReleaseNotes.releaseURL(version: "2.2").absoluteString,
                       "https://api.github.com/repos/AbdulmajeedAlmarzoqi/fasih-apple/releases/tags/v2.2")
    }

    // MARK: - the sheets at launch

    func testTheFirstLaunchWelcomes() {
        XCTAssertEqual(LaunchSheet.plan(lastVersion: nil, currentVersion: "2.2", existingInstall: false,
                                        helpImproveAnswered: false, diagnosticsOn: false), [.welcome, .helpImprove])
    }

    func testAnUpdateFromAVersionWithoutWhatsNewShowsWhatsNew() {
        // 2.1.1 kept no version: its settings tell an earlier install
        XCTAssertEqual(LaunchSheet.plan(lastVersion: nil, currentVersion: "2.2", existingInstall: true,
                                        helpImproveAnswered: false, diagnosticsOn: false), [.whatsNew, .helpImprove])
        // diagnostics already on: not asked
        XCTAssertEqual(LaunchSheet.plan(lastVersion: nil, currentVersion: "2.2", existingInstall: true,
                                        helpImproveAnswered: false, diagnosticsOn: true), [.whatsNew])
    }

    func testLaterUpdatesShowWhatsNewOnly() {
        XCTAssertEqual(LaunchSheet.plan(lastVersion: "2.2", currentVersion: "2.3", existingInstall: true,
                                        helpImproveAnswered: true, diagnosticsOn: false), [.whatsNew])
        XCTAssertEqual(LaunchSheet.plan(lastVersion: "2.2", currentVersion: "2.2.1", existingInstall: true,
                                        helpImproveAnswered: true, diagnosticsOn: false), [.whatsNew])
    }

    func testNothingOnAnOrdinaryLaunchOrAfterADowngrade() {
        XCTAssertEqual(LaunchSheet.plan(lastVersion: "2.2", currentVersion: "2.2", existingInstall: true,
                                        helpImproveAnswered: true, diagnosticsOn: false), [])
        XCTAssertEqual(LaunchSheet.plan(lastVersion: "2.3", currentVersion: "2.2", existingInstall: true,
                                        helpImproveAnswered: true, diagnosticsOn: false), [])
        // Help Improve Fasih left unanswered (the app quit while it showed): asked once more
        XCTAssertEqual(LaunchSheet.plan(lastVersion: "2.2", currentVersion: "2.2", existingInstall: true,
                                        helpImproveAnswered: false, diagnosticsOn: false), [.helpImprove])
    }

    func testVersionOrder() {
        XCTAssertTrue(LaunchSheet.isVersion("2.2", newerThan: "2.1.1"))
        XCTAssertTrue(LaunchSheet.isVersion("2.10", newerThan: "2.9"))
        XCTAssertTrue(LaunchSheet.isVersion("3", newerThan: "2.9.9"))
        XCTAssertFalse(LaunchSheet.isVersion("2.2", newerThan: "2.2.0"))
        XCTAssertFalse(LaunchSheet.isVersion("2.2.0", newerThan: "2.2"))
        XCTAssertFalse(LaunchSheet.isVersion("2.1.1", newerThan: "2.2"))
    }
}

/// The App Store update: offered only when newer, supported by this system, out for a day, and a week after Not Now.
final class AppStoreReleaseTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func release(_ version: String, minimum: String? = "18.0", daysAgo: Double = 3) -> AppStoreRelease {
        AppStoreRelease(version: version, trackID: 6839130639, minimumOSVersion: minimum,
                        released: now.addingTimeInterval(-daysAgo * 86_400))
    }

    func testOnlyANewerVersionIsOffered() {
        XCTAssertEqual(AppStoreRelease.offer(release("2.3"), installed: "2.2", osVersion: "27.3", now: now, notNow: [:])?.version, "2.3")
        XCTAssertNil(AppStoreRelease.offer(release("2.2"), installed: "2.2", osVersion: "27.3", now: now, notNow: [:]))
        XCTAssertNil(AppStoreRelease.offer(release("2.1.1"), installed: "2.2", osVersion: "27.3", now: now, notNow: [:]),
                     "a TestFlight build newer than the store's is not told to go back")
        XCTAssertNil(AppStoreRelease.offer(nil, installed: "2.2", osVersion: "27.3", now: now, notNow: [:]), "not on the App Store")
    }

    func testNotOfferedWhenThisSystemCantRunIt() {
        XCTAssertNil(AppStoreRelease.offer(release("2.3", minimum: "28.0"), installed: "2.2", osVersion: "27.3", now: now, notNow: [:]))
        XCTAssertNotNil(AppStoreRelease.offer(release("2.3", minimum: "27.3"), installed: "2.2", osVersion: "27.3", now: now, notNow: [:]))
    }

    func testANewVersionIsOfferedOnceItHasBeenOutADay() {
        XCTAssertNil(AppStoreRelease.offer(release("2.3", daysAgo: 0.5), installed: "2.2", osVersion: "27.3", now: now, notNow: [:]))
        XCTAssertNotNil(AppStoreRelease.offer(release("2.3", daysAgo: 1.1), installed: "2.2", osVersion: "27.3", now: now, notNow: [:]))
    }

    func testNotNowHoldsAWeekForThatVersion() {
        let asked = ["2.3": now.addingTimeInterval(-2 * 86_400)]
        XCTAssertNil(AppStoreRelease.offer(release("2.3"), installed: "2.2", osVersion: "27.3", now: now, notNow: asked))
        XCTAssertNotNil(AppStoreRelease.offer(release("2.3"), installed: "2.2", osVersion: "27.3",
                                              now: now.addingTimeInterval(6 * 86_400), notNow: asked))
        XCTAssertNotNil(AppStoreRelease.offer(release("2.4"), installed: "2.2", osVersion: "27.3", now: now, notNow: asked),
                        "a later version is offered")
    }

    func testTheLookupAndItsAnswer() throws {
        XCTAssertEqual(AppStoreRelease.lookupURL(bundleID: "com.example.app", country: "SA", mac: false).absoluteString,
                       "https://itunes.apple.com/lookup?bundleId=com.example.app&country=sa")
        XCTAssertEqual(AppStoreRelease.lookupURL(bundleID: "com.example.app", country: nil, mac: true).absoluteString,
                       "https://itunes.apple.com/lookup?bundleId=com.example.app&entity=desktopSoftware")
        let json = """
        {"resultCount":2,"results":[
          {"kind":"mac-software","bundleId":"com.example.app","trackId":42,"version":"2.3","minimumOsVersion":"15.0",
           "currentVersionReleaseDate":"2026-12-20T08:00:00Z"},
          {"kind":"software","bundleId":"com.example.app","trackId":42,"version":"2.3.1","minimumOsVersion":"18.0"}]}
        """
        let ios = try XCTUnwrap(AppStoreRelease.parse(Data(json.utf8), bundleID: "com.example.app", mac: false))
        XCTAssertEqual(ios.version, "2.3.1")
        XCTAssertEqual(ios.minimumOSVersion, "18.0")
        let mac = try XCTUnwrap(AppStoreRelease.parse(Data(json.utf8), bundleID: "com.example.app", mac: true))
        XCTAssertEqual(mac.version, "2.3")
        XCTAssertNotNil(mac.released)
        // as the App Store answers for Fasih, sold once for every device: both listings are "software", told apart by their
        // devices; the iPhone's, with a version the Mac's store does not have yet, is not offered on a Mac (nor the other way)
        func answer(_ version: String, _ devices: String) -> Data {
            Data("""
            {"resultCount":1,"results":[{"kind":"software","wrapperType":"software","bundleId":"com.example.app","trackId":42,
             "version":"\(version)","minimumOsVersion":"15.0","currentVersionReleaseDate":"2026-12-07T23:24:05Z","supportedDevices":[\(devices)]}]}
            """.utf8)
        }
        let onMac = answer("3.0", #""MacDesktop-MacDesktop""#)
        let onPhone = answer("3.0.1", #""MacDesktop-MacDesktop","iPhone5s-iPhone5s","iPadAir-iPadAir""#)
        XCTAssertEqual(AppStoreRelease.parse(onMac, bundleID: "com.example.app", mac: true)?.version, "3.0")
        XCTAssertNil(AppStoreRelease.parse(onPhone, bundleID: "com.example.app", mac: true))
        XCTAssertEqual(AppStoreRelease.parse(onPhone, bundleID: "com.example.app", mac: false)?.version, "3.0.1")
        XCTAssertNil(AppStoreRelease.parse(onMac, bundleID: "com.example.app", mac: false))
        XCTAssertNil(AppStoreRelease.parse(Data(#"{"resultCount":0,"results":[]}"#.utf8), bundleID: "com.example.app", mac: false))
        XCTAssertNil(AppStoreRelease.parse(Data("not json".utf8), bundleID: "com.example.app", mac: false))
        XCTAssertEqual(AppStoreRelease.storeURL(trackID: 42, mac: false).absoluteString, "itms-apps://apps.apple.com/app/id42")
        XCTAssertEqual(AppStoreRelease.storeURL(trackID: 42, mac: true).absoluteString, "macappstore://apps.apple.com/app/id42")
    }
}
