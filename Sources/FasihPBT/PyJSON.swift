import Foundation

/// A small JSON reader with Python `json.load` semantics where they matter here:
/// objects keep their key order (Python dicts are ordered; the dictionary files' rule order
/// depends on it), a duplicate key keeps its first position and its last value, the input
/// must be valid UTF-8 without a BOM, and control characters inside strings are errors
/// (`strict=True`). It is also faster than JSONSerialization for these files.
enum PyJSON {
    indirect enum Value {
        case object([(String, Value)])
        case array([Value])
        case string(String)
        case number
        case bool(Bool)
        case null

        /// `d.get(key)` (the last duplicate wins, as in a Python dict).
        func get(_ key: String) -> Value? {
            guard case .object(let pairs) = self else { return nil }
            var found: Value?
            for (k, v) in pairs where k.utf8.elementsEqual(key.utf8) { found = v }
            return found
        }

        /// The object's items as a Python dict would iterate them: first position, last value.
        var dictItems: [(String, Value)] {
            guard case .object(let pairs) = self else { return [] }
            var order: [PyKey: Int] = [:]
            var out: [(String, Value)] = []
            for (k, v) in pairs {
                if let i = order[PyKey(k)] { out[i].1 = v } else {
                    order[PyKey(k)] = out.count
                    out.append((k, v))
                }
            }
            return out
        }

        var string: String? { if case .string(let s) = self { return s }; return nil }

        /// Python truthiness.
        var truthy: Bool {
            switch self {
            case .object(let p): return !p.isEmpty
            case .array(let a): return !a.isEmpty
            case .string(let s): return !s.isEmpty
            case .number: return true  // 0 is falsy in Python; numbers never matter here
            case .bool(let b): return b
            case .null: return false
            }
        }
    }

    struct Failure: Error {}

    static func parse(contentsOf url: URL) throws -> Value {
        try parse(Data(contentsOf: url))
    }

    static func parse(_ data: Data) throws -> Value {
        try data.withUnsafeBytes { raw -> Value in
            let buf = raw.bindMemory(to: UInt8.self)
            guard validUTF8(buf) else { throw Failure() }
            // json.loads: "Unexpected UTF-8 BOM"
            if buf.count >= 3 && buf[0] == 0xEF && buf[1] == 0xBB && buf[2] == 0xBF { throw Failure() }
            var p = Parser(buf: buf)
            p.skipWS()
            let v = try p.value()
            p.skipWS()
            guard p.i == buf.count else { throw Failure() }  // Extra data
            return v
        }
    }

    static func validUTF8(_ b: UnsafeBufferPointer<UInt8>) -> Bool {
        var i = 0
        let n = b.count
        @inline(__always) func cont(_ j: Int) -> Bool { j < n && b[j] & 0xC0 == 0x80 }
        while i < n {
            let c = b[i]
            if c < 0x80 { i += 1; continue }
            if c >= 0xC2 && c <= 0xDF {
                guard cont(i + 1) else { return false }
                i += 2
            } else if c == 0xE0 {
                guard i + 1 < n, b[i + 1] >= 0xA0 && b[i + 1] <= 0xBF, cont(i + 2) else { return false }
                i += 3
            } else if (c >= 0xE1 && c <= 0xEC) || c == 0xEE || c == 0xEF {
                guard cont(i + 1), cont(i + 2) else { return false }
                i += 3
            } else if c == 0xED {
                guard i + 1 < n, b[i + 1] >= 0x80 && b[i + 1] <= 0x9F, cont(i + 2) else { return false }
                i += 3
            } else if c == 0xF0 {
                guard i + 1 < n, b[i + 1] >= 0x90 && b[i + 1] <= 0xBF, cont(i + 2), cont(i + 3) else { return false }
                i += 4
            } else if c >= 0xF1 && c <= 0xF3 {
                guard cont(i + 1), cont(i + 2), cont(i + 3) else { return false }
                i += 4
            } else if c == 0xF4 {
                guard i + 1 < n, b[i + 1] >= 0x80 && b[i + 1] <= 0x8F, cont(i + 2), cont(i + 3) else { return false }
                i += 4
            } else {
                return false
            }
        }
        return true
    }

    struct Parser {
        let buf: UnsafeBufferPointer<UInt8>
        var i = 0

        init(buf: UnsafeBufferPointer<UInt8>) { self.buf = buf }

        mutating func skipWS() {
            while i < buf.count {
                let c = buf[i]
                if c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D { i += 1 } else { break }
            }
        }

        mutating func value() throws -> Value {
            guard i < buf.count else { throw Failure() }
            switch buf[i] {
            case UInt8(ascii: "{"): return try object()
            case UInt8(ascii: "["): return try array()
            case UInt8(ascii: "\""): return .string(try string())
            case UInt8(ascii: "t"): try literal("true"); return .bool(true)
            case UInt8(ascii: "f"): try literal("false"); return .bool(false)
            case UInt8(ascii: "n"): try literal("null"); return .null
            case UInt8(ascii: "N"): try literal("NaN"); return .number
            case UInt8(ascii: "I"): try literal("Infinity"); return .number
            case UInt8(ascii: "-"):
                if i + 1 < buf.count && buf[i + 1] == UInt8(ascii: "I") { i += 1; try literal("Infinity"); return .number }
                try number(); return .number
            case UInt8(ascii: "0")...UInt8(ascii: "9"): try number(); return .number
            default: throw Failure()
            }
        }

        mutating func literal(_ word: String) throws {
            let w = Array(word.utf8)
            guard i + w.count <= buf.count else { throw Failure() }
            for k in 0..<w.count where buf[i + k] != w[k] { throw Failure() }
            i += w.count
        }

        mutating func number() throws {
            func digit(_ j: Int) -> Bool { j < buf.count && buf[j] >= 0x30 && buf[j] <= 0x39 }
            if buf[i] == UInt8(ascii: "-") { i += 1 }
            guard digit(i) else { throw Failure() }
            if buf[i] == UInt8(ascii: "0") { i += 1 } else { while digit(i) { i += 1 } }
            if i < buf.count && buf[i] == UInt8(ascii: "."), digit(i + 1) {
                i += 1
                while digit(i) { i += 1 }
            }
            if i < buf.count && (buf[i] == UInt8(ascii: "e") || buf[i] == UInt8(ascii: "E")) {
                var j = i + 1
                if j < buf.count && (buf[j] == UInt8(ascii: "+") || buf[j] == UInt8(ascii: "-")) { j += 1 }
                if digit(j) {
                    i = j
                    while digit(i) { i += 1 }
                }
            }
        }

        mutating func array() throws -> Value {
            i += 1
            var out: [Value] = []
            skipWS()
            if i < buf.count && buf[i] == UInt8(ascii: "]") { i += 1; return .array(out) }
            while true {
                skipWS()
                out.append(try value())
                skipWS()
                guard i < buf.count else { throw Failure() }
                if buf[i] == UInt8(ascii: ",") { i += 1; continue }
                if buf[i] == UInt8(ascii: "]") { i += 1; return .array(out) }
                throw Failure()
            }
        }

        mutating func object() throws -> Value {
            i += 1
            var out: [(String, Value)] = []
            skipWS()
            if i < buf.count && buf[i] == UInt8(ascii: "}") { i += 1; return .object(out) }
            while true {
                skipWS()
                guard i < buf.count, buf[i] == UInt8(ascii: "\"") else { throw Failure() }
                let k = try string()
                skipWS()
                guard i < buf.count, buf[i] == UInt8(ascii: ":") else { throw Failure() }
                i += 1
                skipWS()
                out.append((k, try value()))
                skipWS()
                guard i < buf.count else { throw Failure() }
                if buf[i] == UInt8(ascii: ",") { i += 1; continue }
                if buf[i] == UInt8(ascii: "}") { i += 1; return .object(out) }
                throw Failure()
            }
        }

        mutating func hex4() throws -> UInt32 {
            guard i + 4 <= buf.count else { throw Failure() }
            var v: UInt32 = 0
            for _ in 0..<4 {
                let c = buf[i]
                let d: UInt32
                switch c {
                case 0x30...0x39: d = UInt32(c - 0x30)
                case 0x41...0x46: d = UInt32(c - 0x41 + 10)
                case 0x61...0x66: d = UInt32(c - 0x61 + 10)
                default: throw Failure()
                }
                v = v << 4 | d
                i += 1
            }
            return v
        }

        mutating func string() throws -> String {
            i += 1  // opening quote
            let start = i
            // fast path: no escape
            while i < buf.count {
                let c = buf[i]
                if c == UInt8(ascii: "\"") {
                    let s = String(decoding: UnsafeBufferPointer(rebasing: buf[start..<i]), as: UTF8.self)
                    i += 1
                    return s
                }
                if c == UInt8(ascii: "\\") { break }
                if c < 0x20 { throw Failure() }  // Invalid control character
                i += 1
            }
            guard i < buf.count else { throw Failure() }
            var bytes = Array(buf[start..<i])
            var out = String(decoding: bytes, as: UTF8.self)
            bytes.removeAll(keepingCapacity: true)
            func flushBytes() {
                if !bytes.isEmpty { out += String(decoding: bytes, as: UTF8.self); bytes.removeAll(keepingCapacity: true) }
            }
            while i < buf.count {
                let c = buf[i]
                if c == UInt8(ascii: "\"") {
                    flushBytes()
                    i += 1
                    return out
                }
                if c < 0x20 { throw Failure() }
                if c != UInt8(ascii: "\\") { bytes.append(c); i += 1; continue }
                i += 1
                guard i < buf.count else { throw Failure() }
                let e = buf[i]
                i += 1
                switch e {
                case UInt8(ascii: "\""): bytes.append(0x22)
                case UInt8(ascii: "\\"): bytes.append(0x5C)
                case UInt8(ascii: "/"): bytes.append(0x2F)
                case UInt8(ascii: "b"): bytes.append(0x08)
                case UInt8(ascii: "f"): bytes.append(0x0C)
                case UInt8(ascii: "n"): bytes.append(0x0A)
                case UInt8(ascii: "r"): bytes.append(0x0D)
                case UInt8(ascii: "t"): bytes.append(0x09)
                case UInt8(ascii: "u"):
                    var v = try hex4()
                    if v >= 0xD800 && v <= 0xDBFF, i + 1 < buf.count,
                       buf[i] == UInt8(ascii: "\\"), buf[i + 1] == UInt8(ascii: "u") {
                        let save = i
                        i += 2
                        let lo = try hex4()
                        if lo >= 0xDC00 && lo <= 0xDFFF {
                            v = 0x10000 + ((v - 0xD800) << 10) + (lo - 0xDC00)
                        } else {
                            i = save
                        }
                    }
                    // Python keeps a lone surrogate in the str; Swift cannot: U+FFFD.
                    let scalar = Unicode.Scalar(v) ?? "\u{FFFD}"
                    flushBytes()
                    out.unicodeScalars.append(scalar)
                default: throw Failure()
                }
            }
            throw Failure()
        }
    }
}
