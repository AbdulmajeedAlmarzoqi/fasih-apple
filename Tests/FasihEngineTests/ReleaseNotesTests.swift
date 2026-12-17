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

    /// The notes bundled for What's New offline: of this version (the app shows them only then), in both languages.
    func testTheBundledNotesOfThisVersionRead() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let body = try String(contentsOf: root.appendingPathComponent("App/Fasih/Resources/WhatsNew.md"), encoding: .utf8)
        let project = try String(contentsOf: root.appendingPathComponent("App/project.yml"), encoding: .utf8)
        let version = try XCTUnwrap(project.range(of: #"MARKETING_VERSION: "([0-9.]+)""#, options: .regularExpression)
            .map { String(project[$0]).components(separatedBy: "\"")[1] })
        XCTAssertTrue(body.contains("<!-- version: \(version) -->"), "WhatsNew.md is not marked as the notes of \(version)")
        let en = try XCTUnwrap(ReleaseNotes.parse(body, language: "en"))
        let ar = try XCTUnwrap(ReleaseNotes.parse(body, language: "ar"))
        XCTAssertEqual(en.language, "en")
        XCTAssertEqual(ar.language, "ar")
        XCTAssertFalse(en.sections.isEmpty)
        XCTAssertFalse(ar.sections.isEmpty)
        XCTAssertEqual(en.sections.count, ar.sections.count)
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
