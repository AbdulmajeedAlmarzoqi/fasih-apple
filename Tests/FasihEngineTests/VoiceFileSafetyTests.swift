@testable import FasihKit
import FasihEngine
import Foundation
import XCTest

/// A voice file's id and name become folder names: they can never name the voices' folder itself, a folder outside
/// it, or a bundled voice's.
final class VoiceFileSafetyTests: XCTestCase {
    let bundled: Set<String> = ["aseel", "riad", "elise", "bdl"]

    func testSafeIDs() {
        for id in ["khaled-premium", "aseel", "voice-1a2b3c4d5e", "x"] { XCTAssertTrue(VoicePackFile.isSafeID(id), id) }
        for id in ["", ".", "..", "../x", "a/b", "-x", "Khaled", "سالم", "a b", String(repeating: "a", count: 65)] {
            XCTAssertFalse(VoicePackFile.isSafeID(id), id)
        }
    }

    func testSafeNames() {
        for n in ["Khaled Premium", "سالم", "Riad", "Amy (2)"] { XCTAssertTrue(VoicePackFile.isSafeName(n), n) }
        for n in ["", " ", ".", "..", ".hidden", "a/b", "a\\b", "a:b", " Khaled", "Khaled ", "a\nb"] {
            XCTAssertFalse(VoicePackFile.isSafeName(n), n)
        }
    }

    func testAnArabicNameGetsAStableID() {
        let a = VoicePackFile.packID(given: nil, name: "سالم", bundled: bundled)
        XCTAssertTrue(a.hasPrefix("voice-"), a)
        XCTAssertTrue(VoicePackFile.isSafeID(a))
        XCTAssertEqual(a, VoicePackFile.packID(given: nil, name: "سالم", bundled: bundled), "installing it again replaces it")
        XCTAssertNotEqual(a, VoicePackFile.packID(given: nil, name: "سلمى", bundled: bundled))
    }

    func testUnsafeGivenIDsAreNotUsed() {
        XCTAssertEqual(VoicePackFile.packID(given: "../../x", name: "Salem", bundled: bundled), "salem")
        XCTAssertEqual(VoicePackFile.packID(given: "", name: "Salem", bundled: bundled), "salem")
        XCTAssertEqual(VoicePackFile.packID(given: "Khaled-Premium", name: "x", bundled: bundled), "khaled-premium")
        XCTAssertTrue(VoicePackFile.packID(given: "..", name: "..", bundled: bundled).hasPrefix("voice-"))
    }

    func testABundledIDIsNeverTaken() {
        XCTAssertEqual(VoicePackFile.packID(given: "aseel", name: "Aseel", bundled: bundled), "aseel-file")
        XCTAssertEqual(VoicePackFile.packID(given: nil, name: "Riad", bundled: bundled), "riad-file")
    }
}

/// Voice quality settings written by another version keep what they can.
final class VoiceQualityDecodingTests: XCTestCase {
    func testUnknownOrMissingFieldsKeepTheRest() throws {
        let json = #"{"clarity": 70, "breathiness": "b99", "modulationPostfilter": false, "newSetting": 3}"#
        let q = try JSONDecoder().decode(VoiceQuality.self, from: Data(json.utf8))
        XCTAssertEqual(q.clarity, 70)
        XCTAssertEqual(q.breathiness, .natural, "an unknown value falls back to the default")
        XCTAssertFalse(q.modulationPostfilter)
        XCTAssertFalse(q.consonantRepair)
        let back = try JSONDecoder().decode(VoiceQuality.self, from: JSONEncoder().encode(q))
        XCTAssertEqual(back, q)
    }
}
