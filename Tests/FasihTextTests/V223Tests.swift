import Darwin
import XCTest
@testable import FasihText

/// Rawi's int8 weights (5cb16f2).
final class V223RawiTests: XCTestCase {
    /// Fasih 2.23 ships Rawi's weights as int8 with one scale per row (RAWN version 3, 2.5 MB instead of 9.7): the file
    /// is upstream's own, and the goldens above and in every Rawi test come from its answers. Worked out into floats at
    /// load, the weights stay in purgeable memory that is volatile between runs, so loading the model adds next to
    /// nothing to the process's footprint (about 9.4 MB if they were kept as ordinary memory).
    func testRawiInt8() throws {
        let url = TashkeelTests.models.appendingPathComponent("rawi_fasih.rawn")
        let head = try XCTUnwrap(FileHandle(forReadingFrom: url).read(upToCount: 8))
        XCTAssertEqual(Array(head), Array("RAWN".utf8) + [3, 0, 0, 0], "RAWN version 3")
        XCTAssertLessThan(try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int), 2_600_000)
        let before = Self.footprintMB()
        let rawi = try XCTUnwrap(RawiDiacritizer(modelURL: url, vocabURL: TashkeelTests.models.appendingPathComponent("rawi_vocab.json")))
        XCTAssertLessThan(Self.footprintMB() - before, 3, "the weights are volatile while no run is in progress")
        XCTAssertEqual(Tashkeel.strip(rawi.diacritize("ذهب الولد إلى المدرسة")), "ذهب الولد إلى المدرسة")
        XCTAssertNotEqual(rawi.diacritize("ذهب الولد إلى المدرسة"), "ذهب الولد إلى المدرسة")
    }

    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let r = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return r == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
    }
}
