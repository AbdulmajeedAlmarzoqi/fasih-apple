import CRHVoice
import Darwin
import Foundation
import XCTest

/// What Fasih 2.23 changed in the engine: the premium voices' name of God (34274c1), its lam and long a only from the
/// voice's own recordings of it.
final class Fasih223Tests: XCTestCase {
    override func setUp() {
        super.setUp()
        unsetenv("RHVOICE_DATA_PATH"); unsetenv("RHVOICE_CONFIG_PATH")
    }

    /// The name of God in a premium voice: the engine finds the voice's own recordings of it through its index of units
    /// (fasih-apple-mapped-units.patch) instead of reading every unit, which upstream does and FASIH_NAME_UNITS_SCAN=1
    /// asks for: the same units are found, so the audio is the same, sample for sample. Opt-in: FASIH_PREMIUM_VOICE.
    func testNameOfGodUnitsAsUpstream() throws {
        guard let path = ProcessInfo.processInfo.environment["FASIH_PREMIUM_VOICE"] else { throw XCTSkip("set FASIH_PREMIUM_VOICE") }
        let layout: DataLayout
        do { layout = try DataLayout() } catch { throw XCTSkip("Fasih's data not found at \(Paths.fasih.path) (set FASIH_REPO)") }
        defer { layout.remove() }
        let source = URL(fileURLWithPath: path)
        let name = try Fasih22Tests.voiceName(source)
        let folder = try PremiumLatencyTests.voiceCopy(source, tag: "name")
        defer { try? FileManager.default.removeItem(at: folder) }
        let texts = ["ٱللَّهُ أَكْبَرُ.", "وَٱللَّهُ أَعْلَمُ، رَسُولُ ٱللَّهِ.", "بِسْمِ ٱللَّهِ وَٱلْحَمْدُ لِلَّهِ.", "ذَهَبَ ٱلْوَلَدُ إِلَى ٱلْمَدْرَسَةِ."]
        var audio: [[[Int16]]] = []
        for scan in [false, true] {
            if scan { setenv("FASIH_NAME_UNITS_SCAN", "1", 1) } else { unsetenv("FASIH_NAME_UNITS_SCAN") }
            defer { unsetenv("FASIH_NAME_UNITS_SCAN") }
            let e = try XCTUnwrap(Engine(dataPath: layout.data.path, configPath: layout.config.path, resourcePaths: [folder.path]))
            let resident = Self.residentMB()
            let t0 = now()
            let first = e.speak(texts[0], voice: name)   // loads the voice and finds the name's recordings
            let t1 = now()
            XCTAssertEqual(first.ok, 1)
            print(String(format: "[name units] %@: first sentence %.0f ms, %.0f MB more resident", scan ? "every unit read" : "by the index",
                         ms(t0, t1), Self.residentMB() - resident))
            audio.append([first.capture.samples] + texts.dropFirst().map { e.speak($0, voice: name).capture.samples })
        }
        for (k, text) in texts.enumerated() {
            XCTAssertFalse(audio[0][k].isEmpty, text)
            XCTAssertEqual(audio[0][k], audio[1][k], "the same units, so the same audio: \(text)")
        }
    }

    static func residentMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let r = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return r == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : -1
    }
}
