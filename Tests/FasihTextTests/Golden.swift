import Foundation
import XCTest
@testable import FasihPBT

/// Golden files made from Fasih's original Python pipeline (Tools/golden/make_goldens.sh):
/// one JSON object per line, {"in": input, "out": expected output}.
///
/// Outputs are compared code point by code point: Swift's `==` on String is canonical
/// equivalence, which would hide a wrong order of marks (shadda + fatha vs fatha + shadda)
/// or a missing NFC step.
enum Golden {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Golden")

    struct Case { let input: String; let output: Any }

    /// Lines are decoded with FasihPBT's own JSON reader: JSONSerialization drops a U+FEFF
    /// at the start of a string value, which several inputs here are.
    static func load(_ name: String) throws -> [Case] {
        let url = root.appendingPathComponent(name + ".jsonl")
        let data = try Data(contentsOf: url)
        return try data.split(separator: UInt8(ascii: "\n")).map { line in
            let obj = try PyJSON.parse(Data(line))
            guard case .string(let input)? = obj.get("in") else { throw PyJSON.Failure() }
            return Case(input: input, output: plain(obj.get("out") ?? .null))
        }
    }

    static func plain(_ v: PyJSON.Value) -> Any {
        switch v {
        case .string(let s): return s
        case .null: return NSNull()
        case .bool(let b): return b
        case .number: return 0
        case .array(let a): return a.map(plain)
        case .object(let pairs): return Dictionary(pairs.map { ($0.0, plain($0.1)) }, uniquingKeysWith: { $1 })
        }
    }

    static func same(_ a: String, _ b: String) -> Bool { a.unicodeScalars.elementsEqual(b.unicodeScalars) }

    static func show(_ v: Any?) -> String {
        switch v {
        case nil, is NSNull: return "nil"
        case let s as String: return s.debugDescription + " " + s.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: ".")
        default: return String(describing: v!)
        }
    }

    /// Compares `fn(input)` with every expected output (a string, or null for nil); fails
    /// with the first differences and the overall count. Returns the number of cases.
    @discardableResult
    static func check(_ name: String, file: StaticString = #filePath, line: UInt = #line,
                      _ fn: (String) -> String?) throws -> Int {
        let cases = try load(name)
        var bad: [String] = []
        for c in cases {
            let got = fn(c.input)
            let ok: Bool
            switch c.output {
            case let want as String: ok = got.map { same($0, want) } ?? false
            case is NSNull: ok = got == nil
            default: ok = false  // an error object: the Python raised
            }
            if !ok {
                bad.append("in:   \(c.input.debugDescription)\n  want: \(show(c.output))\n  got:  \(show(got))")
            }
        }
        report(name, cases.count, bad, file: file, line: line)
        return cases.count
    }

    /// The same for functions returning a Bool.
    @discardableResult
    static func checkBool(_ name: String, file: StaticString = #filePath, line: UInt = #line,
                          _ fn: (String) -> Bool) throws -> Int {
        let cases = try load(name)
        var bad: [String] = []
        for c in cases {
            let got = fn(c.input)
            if (c.output as? Bool) != got {
                bad.append("in:   \(c.input.debugDescription)\n  want: \(show(c.output))\n  got:  \(got)")
            }
        }
        report(name, cases.count, bad, file: file, line: line)
        return cases.count
    }

    /// For outputs that are not strings (lists, [pattern, flag] pairs...): `fn` returns the
    /// JSON-like value, compared after encoding both sides.
    @discardableResult
    static func checkJSON(_ name: String, file: StaticString = #filePath, line: UInt = #line,
                          _ fn: (String) -> Any?) throws -> Int {
        let cases = try load(name)
        var bad: [String] = []
        for c in cases {
            let got = fn(c.input)
            if !equalJSON(c.output, got) {
                bad.append("in:   \(c.input.debugDescription)\n  want: \(show(c.output))\n  got:  \(show(got))")
            }
        }
        report(name, cases.count, bad, file: file, line: line)
        return cases.count
    }

    /// What a Swift wrapper returns where the Python raised ({"error": ...} in the golden).
    struct Raised {}

    static func equalJSON(_ a: Any?, _ b: Any?) -> Bool {
        switch (a, b) {
        case (let x as [String: Any], is Raised): return x["error"] != nil
        case (nil, nil), (is NSNull, nil), (nil, is NSNull), (is NSNull, is NSNull): return true
        case let (x as String, y as String): return same(x, y)
        case let (x as Bool, y as Bool): return x == y
        case let (x as [Any], y as [Any]):
            return x.count == y.count && zip(x, y).allSatisfy { equalJSON($0, $1) }
        default: return false
        }
    }

    static func report(_ name: String, _ total: Int, _ bad: [String], file: StaticString, line: UInt) {
        print("GOLDEN \(name): \(total - bad.count)/\(total) passed")
        if !bad.isEmpty {
            XCTFail("\(name): \(bad.count) of \(total) differ\n" + bad.prefix(15).joined(separator: "\n"),
                    file: file, line: line)
        }
    }
}
