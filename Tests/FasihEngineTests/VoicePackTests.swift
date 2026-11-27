@testable import FasihKit
import Foundation
import XCTest

/// Voices published in Fasih's voice list after this version: their language comes from
/// their own voice.info, and an Arabic description from the list when it gives one.
final class VoicePackTests: XCTestCase {
    func pack(language: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pack-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("data"), withIntermediateDirectories: true)
        try "name=Test\nlanguage=\(language)\ngender=female\nformat=4\n"
            .write(to: folder.appendingPathComponent("data/voice.info"), atomically: true, encoding: .utf8)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    func testLanguageFromVoiceInfo() throws {
        XCTAssertEqual(VoiceLibrary.languageCode(ofPackAt: try pack(language: "Arabic")), "ar")
        XCTAssertEqual(VoiceLibrary.languageCode(ofPackAt: try pack(language: "English")), "en")
        XCTAssertEqual(VoiceLibrary.languageCode(ofPackAt: try pack(language: "French")), "fr")
        XCTAssertEqual(VoiceLibrary.languageCode(ofPackAt: try pack(language: "Russian")), "ru")
        XCTAssertEqual(VoiceLibrary.languageCode(ofPackAt: try pack(language: "Brazilian-Portuguese")), "pt")
        XCTAssertNil(VoiceLibrary.languageCode(ofPackAt: try pack(language: "Klingon")))
        XCTAssertNil(VoiceLibrary.languageCode(ofPackAt: FileManager.default.temporaryDirectory.appendingPathComponent("none")))
    }

    func testListEntries() throws {
        let json = #"""
        {"id": "new", "name": "New", "name_ar": "جديد", "gender": "female", "description": "A new voice.",
         "description_ar": "صوت جديد.", "version": "2.0", "dataUrl": "https://example.com/new.zip", "dataMd5": "x", "size": 1}
        """#
        let p = try JSONDecoder().decode(VoicePack.self, from: Data(json.utf8))
        XCTAssertEqual(p.description_ar, "صوت جديد.")
        XCTAssertEqual(p.voice.descriptionArabic, "صوت جديد.")
        XCTAssertEqual(p.assumedLanguage, "ar")
        // the entries of today's list, which give neither
        let old = try JSONDecoder().decode(VoicePack.self, from: Data(#"{"id": "evan", "name": "Evan", "name_ar": "إيفان", "gender": "male", "description": "d", "version": "1", "dataUrl": "u", "dataMd5": "m", "size": 1}"#.utf8))
        XCTAssertNil(old.description_ar)
        XCTAssertEqual(old.assumedLanguage, "en")
    }
}
