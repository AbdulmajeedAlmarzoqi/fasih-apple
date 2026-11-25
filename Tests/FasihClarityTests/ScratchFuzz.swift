import Foundation
import XCTest
import FasihClarity

final class ScratchFuzz: XCTestCase {
    func testFuzzFile() throws {
        guard let path = ProcessInfo.processInfo.environment["CLARITY_FUZZ"] else { return }
        let text = try String(contentsOfFile: path, encoding: .utf8)
        var bad = 0
        var n = 0
        for line in text.split(separator: "\n") {
            let obj = try JSONSerialization.jsonObject(with: Data(line.utf8)) as! [String: Any]
            let input = obj["in"] as! String
            guard let want = obj["out"] as? String else { continue }
            n += 1
            let got = ArabicTextNormalizer.normalize(input)
            if !got.unicodeScalars.elementsEqual(want.unicodeScalars) {
                bad += 1
                if bad <= 25 { print("FUZZ in:   \(input.debugDescription)\n  want: \(want.debugDescription)\n  got:  \(got.debugDescription)") }
            }
        }
        print("FUZZ \(bad) of \(n) differ")
    }
}
