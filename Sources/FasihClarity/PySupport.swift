import Foundation
import FasihTextSupport

// Small Python-compatibility helpers that ar_textnorm.py needs and FasihTextSupport does
// not provide (or provides with a different meaning).

/// `re.compile(pattern)` for the patterns of ar_textnorm.py: `PyRegex` plus Python's `\s`.
///
/// Python's `\s` (str patterns) is `str.isspace()`, which also matches U+001C..U+001F
/// (the file, group, record and unit separators); ICU's `\s` (White_Space) does not, and
/// `PyRegex` passes `\s` through unchanged. It is widened here before compiling.
func pyre(_ pattern: String) -> PyRegex {
    PyRegex(widenPythonSpace(pattern))
}

/// Rewrites `\s` as `[\s\x1C-\x1F]` (or `\s\x1C-\x1F` inside a character class).
func widenPythonSpace(_ p: String) -> String {
    let s = Array(p.unicodeScalars)
    var out = String.UnicodeScalarView()
    var i = 0
    var inClass = false
    var classStart = false  // right after "[" or "[^": a "]" there is a literal
    while i < s.count {
        let c = s[i]
        if c == "\\" && i + 1 < s.count {
            let n = s[i + 1]
            if n == "s" {
                out.append(contentsOf: (inClass ? #"\s\x1C-\x1F"# : #"[\s\x1C-\x1F]"#).unicodeScalars)
            } else {
                out.append(c)
                out.append(n)
            }
            classStart = false
            i += 2
            continue
        }
        if inClass {
            if c == "]" && !classStart {
                inClass = false
            } else if c == "^" && classStart && s[i - 1] == "[" {
                out.append(c)
                i += 1
                continue  // still at the start of the class
            }
            classStart = false
        } else if c == "[" {
            inClass = true
            classStart = true
        }
        out.append(c)
        i += 1
    }
    return String(out)
}

/// `re.escape(s)` (Python 3.7+: only the characters special in a pattern are escaped).
func pyEscape(_ s: String) -> String {
    var out = String.UnicodeScalarView()
    for c in s.unicodeScalars {
        if pyEscapeSpecial.contains(c) { out.append("\\") }
        out.append(c)
    }
    return String(out)
}

private let pyEscapeSpecial = Set("()[]{}?*+-|^$\\.&~# \t\n\r\u{0B}\u{0C}".unicodeScalars)

/// Python refuses to convert a string of more than 4300 digits to an int
/// (`sys.get_int_max_str_digits()`, ValueError).
let pyIntMaxStrDigits = 4300

/// `int(s)` (base 10) for the strings ar_textnorm.py converts: Python's rules, that is
/// surrounding whitespace, an optional sign, any Unicode decimal digits (mixed scripts
/// allowed) and single underscores between digits.
///
/// Returns nil where Python's `int` raises (not a number, more than 4300 digits) and
/// also when the value is 10^18 or more: every caller treats such a value like the
/// exception it would cause further on (ar_textnorm's cardinals stop at 10^15).
func pyInt(_ s: String) -> Int? {
    let sc = Array(s.unicodeScalars)
    var lo = 0
    var hi = sc.count
    while lo < hi && sc[lo].pyIsSpace { lo += 1 }
    while hi > lo && sc[hi - 1].pyIsSpace { hi -= 1 }
    var negative = false
    if lo < hi && (sc[lo] == "+" || sc[lo] == "-") {
        negative = sc[lo] == "-"
        lo += 1
    }
    var v = 0
    var count = 0
    var significant = 0
    var previousUnderscore = true  // no underscore first
    for i in lo..<max(lo, hi) {
        let c = sc[i]
        if c == "_" {
            if previousUnderscore { return nil }
            previousUnderscore = true
            continue
        }
        guard c.properties.numericType == .decimal, let d = c.properties.numericValue else { return nil }
        previousUnderscore = false
        count += 1
        if count > pyIntMaxStrDigits { return nil }
        let digit = Int(d)
        if significant == 0 && digit == 0 { continue }
        significant += 1
        if significant > 18 { return nil }
        v = v * 10 + digit
    }
    if count == 0 || previousUnderscore { return nil }
    return negative ? -v : v
}

/// Python raised inside a replacement function; `normalize` then returns its input.
struct PyRaised: Error {}

/// `bool(int(s))` for a digit string: whether any digit is not zero. Throws where Python's
/// `int` raises (more than 4300 digits).
func pyIntIsNonZero(_ s: String) throws -> Bool {
    var count = 0
    var nonZero = false
    for c in s.unicodeScalars {
        guard c.properties.numericType == .decimal, let d = c.properties.numericValue else { throw PyRaised() }
        count += 1
        if d != 0 { nonZero = true }
    }
    if count == 0 || count > pyIntMaxStrDigits { throw PyRaised() }
    return nonZero
}

/// `re.sub(pattern, function, string)` where the function may raise: the first error is
/// rethrown after the substitution, as Python would propagate it.
func pySubThrowing(_ rx: PyRegex, _ string: String, _ replace: (PyMatch) throws -> String) throws -> String {
    var failure: Error?
    let out = rx.sub(string) { m in
        if failure != nil { return "" }
        do {
            return try replace(m)
        } catch {
            failure = error
            return ""
        }
    }
    if let failure { throw failure }
    return out
}

extension Array {
    /// `list[i]` with Python's negative indexes; nil where Python raises IndexError.
    func pyItem(_ i: Int) -> Element? {
        let j = i < 0 ? count + i : i
        return j >= 0 && j < count ? self[j] : nil
    }
}

extension String {
    /// The first code point (`s[0]`), nil for an empty string.
    var firstScalar: Unicode.Scalar? { unicodeScalars.first }
}

/// `int(s)` for a short run of digits a pattern captured (`\d{1,4}` and the like), where
/// Python never fails. -1 if this Unicode version disagrees with ICU's on a digit, which
/// makes every range check that follows fail instead of crashing.
func digitsInt(_ s: String) -> Int {
    pyInt(s) ?? -1
}

// MARK: - fast literal search

/// Runs `body` on the UTF-8 bytes of `s` (made contiguous first if `s` is a bridged string).
@inline(__always)
func withUTF8Bytes<R>(_ s: String, _ body: (UnsafeBufferPointer<UInt8>) throws -> R) rethrows -> R {
    var s = s
    return try s.withUTF8(body)
}

/// The offset of the first occurrence of `needle` in `hay` at or after `from`.
func byteSearch(_ hay: UnsafeBufferPointer<UInt8>, _ needle: UnsafeBufferPointer<UInt8>, from: Int = 0) -> Int? {
    let n = needle.count
    guard n > 0 else { return from <= hay.count ? from : nil }
    guard let h = hay.baseAddress, let nd = needle.baseAddress, hay.count >= n else { return nil }
    let first = Int32(nd[0])
    let last = hay.count - n
    var i = from
    while i <= last {
        guard let p = memchr(h + i, first, last - i + 1) else { return nil }
        let j = h.distance(to: p.assumingMemoryBound(to: UInt8.self))
        if n == 1 || memcmp(h + j + 1, nd + 1, n - 1) == 0 { return j }
        i = j + 1
    }
    return nil
}

extension String {
    /// `sub in s`, as a search of the UTF-8 bytes: a whole encoded needle can only match
    /// from a code point boundary to a code point boundary, so this is the code-point
    /// search Python does (`pyContains` goes through Foundation and is much slower).
    func fastContains(_ needle: String) -> Bool {
        withUTF8Bytes(self) { h in withUTF8Bytes(needle) { n in byteSearch(h, n) != nil } }
    }

    /// `s.replace(old, new)` on code points, as a replacement of UTF-8 bytes (see
    /// `fastContains`).
    func fastReplace(_ old: String, _ new: String) -> String {
        guard !old.isEmpty else { return pyReplace(old, new) }
        return withUTF8Bytes(self) { h in
            withUTF8Bytes(old) { n in
                guard var j = byteSearch(h, n) else { return self }
                var out: [UInt8] = []
                out.reserveCapacity(h.count + new.utf8.count)
                var last = 0
                while true {
                    out.append(contentsOf: UnsafeBufferPointer(rebasing: h[last..<j]))
                    out.append(contentsOf: new.utf8)
                    last = j + n.count
                    guard let next = byteSearch(h, n, from: last) else { break }
                    j = next
                }
                out.append(contentsOf: UnsafeBufferPointer(rebasing: h[last...]))
                return String(decoding: out, as: UTF8.self)
            }
        }
    }

    /// `s.strip()` (Python's whitespace), without copying the code points to an array.
    var fastStrip: String {
        let sc = unicodeScalars
        guard let lo = sc.firstIndex(where: { !$0.pyIsSpace }) else { return "" }
        let hi = sc.lastIndex(where: { !$0.pyIsSpace })!
        if lo == sc.startIndex && hi == sc.index(before: sc.endIndex) { return self }
        return String(sc[lo...hi])
    }
}

/// Whether any of the literals occurs in `t` (an exact guard: a pattern every match of
/// which contains one of them cannot match without them).
@inline(__always)
func containsAny(_ t: String, _ needles: String...) -> Bool {
    needles.contains { t.fastContains($0) }
}

private let rxAnyDigit = pyre(#"\d"#)

/// Whether `t` contains a match of `\d` (any Unicode decimal digit): an exact guard for the
/// passes whose every match contains a digit. ASCII digits are found by a byte scan, other
/// digits by ICU, as the patterns themselves see them.
func containsDigit(_ t: String) -> Bool {
    let ascii: Bool = withUTF8Bytes(t) { b in
        if b.contains(where: { $0 >= 0x30 && $0 <= 0x39 }) { return true }
        return false
    }
    if ascii { return true }
    guard t.utf8.contains(where: { $0 >= 0x80 }) else { return false }
    return rxAnyDigit.search(t) != nil
}
