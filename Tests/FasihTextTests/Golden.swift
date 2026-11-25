import Foundation
import XCTest

/// Golden files made from Fasih's original Python pipeline (Tools/golden/make_goldens.sh):
/// one JSON object per line, {"in": input, "out": expected output}.
enum Golden {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Golden")

    struct Case { let input: String; let output: Any }

    static func load(_ name: String) throws -> [Case] {
        let url = root.appendingPathComponent(name + ".jsonl")
        let text = try String(contentsOf: url, encoding: .utf8)
        return try text.split(separator: "\n").map { line in
            let obj = try JSONSerialization.jsonObject(with: Data(line.utf8)) as! [String: Any]
            return Case(input: obj["in"] as! String, output: obj["out"] as Any)
        }
    }

    /// Compares `fn(input)` with every expected string output; fails with the first few
    /// differences and the overall count.
    static func check(_ name: String, file: StaticString = #filePath, line: UInt = #line,
                      _ fn: (String) -> String) throws {
        let cases = try load(name)
        var bad: [String] = []
        for c in cases {
            guard let want = c.output as? String else { continue }
            let got = fn(c.input)
            if got != want {
                bad.append("in:   \(c.input.debugDescription)\n  want: \(want.debugDescription)\n  got:  \(got.debugDescription)")
            }
        }
        if !bad.isEmpty {
            XCTFail("\(name): \(bad.count) of \(cases.count) differ\n" + bad.prefix(15).joined(separator: "\n"),
                    file: file, line: line)
        }
    }
}
