import CRHVoice
import Darwin
import Foundation
import XCTest

/// What Fasih 2.2 changed in the engine and its languages, through RHVoice's C API: zero in the number, spelling and
/// key tables (lang/Arabic, lang/ArabicEnglish and lang_fr/French at 1c3c5f0), and premium voices that are damaged
/// being refused when they load (unit/src/us_core.cpp's checks of units.bin, audio.opa and the rest).
final class Fasih22Tests: XCTestCase {
    override func setUp() {
        super.setUp()
        unsetenv("RHVOICE_DATA_PATH"); unsetenv("RHVOICE_CONFIG_PATH")
    }

    /// Speaks on another thread and waits at most `seconds`: nil when it did not finish (a hang).
    private func speak(_ e: Engine, _ text: String, voice: String, seconds: Double = 15) -> (ok: Int32, capture: Capture)? {
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var result: (ok: Int32, capture: Capture)?
        Thread.detachNewThread {
            result = e.speak(text, voice: voice)
            done.signal()
        }
        guard done.wait(timeout: .now() + seconds) == .success else { return nil }
        return result
    }

    /// "0" and "105" are read, without hanging, in Arabic, the bilingual language and French: zero had no entry in
    /// the number, spelling and key tables, and was read as nothing in a loop (Fasih 1c3c5f0). With the languages
    /// the app carries (their FSTs mapped) and with Fasih's own files.
    func testZeroAndNumbers() throws {
        let app: DataLayout, fasih: DataLayout
        do {
            app = try EngineDigestTests.layout(languages: Paths.appLanguages)
            fasih = try EngineDigestTests.layout()
        } catch { throw XCTSkip("Fasih's data not found at \(Paths.fasih.path) (set FASIH_REPO)") }
        defer { app.remove(); fasih.remove() }
        for (what, l) in [("app", app), ("Fasih", fasih)] {
            let e = try XCTUnwrap(Engine(dataPath: l.data.path, configPath: l.config.path))
            for voice in ["Aseel", "Bilingual", "Elise"] {
                var lengths: [String: Int] = [:]
                for text in ["0", "105", "0 105 0"] {
                    guard let r = speak(e, text, voice: voice) else {
                        XCTFail("\(what) \(voice) \"\(text)\": no end after 15 s"); return
                    }
                    XCTAssertEqual(r.ok, 1, "\(what) \(voice) \"\(text)\"")
                    XCTAssertGreaterThan(r.capture.duration, 0.25, "\(what) \(voice) \"\(text)\": read")
                    XCTAssertGreaterThan(Audio.rms(r.capture.samples), 300, "\(what) \(voice) \"\(text)\": silent")
                    lengths[text] = r.capture.samples.count
                    try Audio.writeWAV(r.capture.samples, sampleRate: r.capture.sampleRate,
                                       to: Paths.wav.appendingPathComponent("number_\(voice)_\(text.replacingOccurrences(of: " ", with: "_")).wav"))
                }
                XCTAssertGreaterThan(lengths["105"] ?? 0, lengths["0"] ?? 0, "\(what) \(voice): 105 is longer than 0")
                XCTAssertGreaterThan(lengths["0 105 0"] ?? 0, lengths["105"] ?? 0, "\(what) \(voice): both zeros are read")
            }
        }
    }

    // MARK: - damaged premium voices

    /// A temporary copy of the premium voice in FASIH_PREMIUM_VOICE (never changed itself), writable.
    static func premiumCopy(_ tag: String) throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["FASIH_PREMIUM_VOICE"] else {
            throw XCTSkip("set FASIH_PREMIUM_VOICE to an installed premium voice's data folder (it is copied, not changed)")
        }
        let fm = FileManager.default
        let dst = fm.temporaryDirectory.appendingPathComponent("Fasih22Tests-\(tag)-\(UUID().uuidString)")
        try fm.copyItem(at: URL(fileURLWithPath: path), to: dst)   // a clone on APFS: instant, no space
        try DataLayout.setReadOnly(dst, false)
        // a units.map of the original is not current here (a copy has new times): written as the app does
        try? fm.removeItem(at: dst.appendingPathComponent("units.map"))
        return dst
    }

    static func writeMap(_ folder: URL) throws {
        var error = [CChar](repeating: 0, count: 512)
        guard fasih_units_write_map(folder.path, &error, UInt(error.count)) == 0 else {
            throw NSError(domain: "units.map", code: 1, userInfo: [NSLocalizedDescriptionKey: String(cString: error)])
        }
    }

    static func voiceName(_ folder: URL) throws -> String {
        let info = try String(contentsOf: folder.appendingPathComponent("voice.info"), encoding: .utf8)
        return String(try XCTUnwrap(info.split(separator: "\n").first { $0.hasPrefix("name=") }).dropFirst(5))
    }

    private static func truncate(_ file: URL, toFraction f: Double) throws {
        let size = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int)
        let h = try FileHandle(forWritingTo: file)
        try h.truncate(atOffset: UInt64(Double(size) * f))
        try h.close()
    }

    /// A version 3 units.bin (shared right edges as a bitmask) whose last unit is marked as sharing its right edge with
    /// the next unit, which it does not have.
    private static func shareLastEdge(_ file: URL) throws {
        var d = try Data(contentsOf: file)
        guard d.prefix(8) == Data("FSUV0003".utf8) else { throw XCTSkip("units.bin is not version 3") }
        func u32(_ at: Int) -> Int { Int(d.subdata(in: at..<(at + 4)).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian) }
        let units = u32(8), recordings = u32(12), jd = u32(16)
        let mask = 8 + 20 + 4 * jd + 20 * recordings   // magic, header, spectral spreads, the recordings' table
        d[mask + (units - 1) / 8] |= UInt8(1 << ((units - 1) % 8))
        try d.write(to: file)
    }

    /// A premium voice whose files are cut short (or, Fasih 2.23, whose units.bin is damaged inside) is refused when it
    /// loads (Fasih 2.2: "a damaged Premium voice is refused when it loads"): RHVoice_speak returns 0 with no sound, and nothing crashes, where it read past the
    /// files before. A units.map made before the damage is not used (its stamp holds the files' sizes and times).
    /// The intact voice, mapped or not, speaks.
    func testDamagedPremiumVoiceIsRefused() throws {
        let layout: DataLayout
        do { layout = try DataLayout() } catch { throw XCTSkip("Fasih's data not found at \(Paths.fasih.path) (set FASIH_REPO)") }
        defer { layout.remove() }
        let sentence = "ذَهَبَ ٱلْوَلَدُ إِلَى ٱلْمَدْرَسَةِ."
        let cases: [(String, (URL) throws -> Void)] = [
            ("intact", { _ in }),
            ("intact-mapped", { try Self.writeMap($0) }),
            ("audio.opa cut", { try Self.truncate($0.appendingPathComponent("audio.opa"), toFraction: 0.5) }),
            ("audio.opa cut, map before", { try Self.writeMap($0); try Self.truncate($0.appendingPathComponent("audio.opa"), toFraction: 0.98) }),
            ("units.bin cut", { try Self.truncate($0.appendingPathComponent("units.bin"), toFraction: 0.7) }),
            ("units.bin cut, map before", { try Self.writeMap($0); try Self.truncate($0.appendingPathComponent("units.bin"), toFraction: 0.99) }),
            ("audio.opa empty", { try Self.truncate($0.appendingPathComponent("audio.opa"), toFraction: 0) }),
            // Fasih 2.23: the last unit's right edge marked as shared with a next unit there is not (read past the table)
            ("units.bin last edge shared", { try Self.shareLastEdge($0.appendingPathComponent("units.bin")) }),
        ]
        var folders: [URL] = []
        defer { for f in folders { try? FileManager.default.removeItem(at: f) } }
        for (what, damage) in cases {
            let folder = try Self.premiumCopy(what.replacingOccurrences(of: " ", with: "-").replacingOccurrences(of: ",", with: ""))
            folders.append(folder)
            try damage(folder)
            let name = try Self.voiceName(folder)
            let e = try XCTUnwrap(Engine(dataPath: layout.data.path, configPath: layout.config.path, resourcePaths: [folder.path]))
            XCTAssertTrue(e.voices.contains { $0.name == name }, "\(what): listed (it is checked when it loads)")
            let r = e.speak(sentence, voice: name)
            if what.hasPrefix("intact") {
                XCTAssertEqual(r.ok, 1, what)
                XCTAssertGreaterThan(Audio.rms(r.capture.samples), 300, "\(what): speaks")
            } else {
                XCTAssertEqual(r.ok, 0, "\(what): refused")
                XCTAssertTrue(r.capture.samples.isEmpty, "\(what): no sound")
            }
        }
    }
}
