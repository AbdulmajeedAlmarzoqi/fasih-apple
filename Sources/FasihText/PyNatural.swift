import Foundation
import FasihTextSupport

/// A whole number of any length, as Python's `int` keeps one: the German, Norwegian and Turkish front ends (Fasih 2.2)
/// turn digit runs of any length into numbers (`_num`, `int()`), which may not fit in an `Int`. Only what they do with
/// them is here: division by a power of ten (`divmod(n, 10**k)`), and the value when it is small.
struct PyNatural: Equatable {
    /// ASCII digits, without leading zeros ("0" for zero).
    let digits: String

    /// Python's `int()` of a run of decimal digits of any script. Throws where `int()` refuses: more than 4,300 digits.
    init(digits s: String) throws {
        let d = s.unicodeScalars.map { Int($0.properties.numericValue ?? 0) }
        guard d.count <= 4300 else { throw EnPrep.Raised() }
        let significant = d.drop { $0 == 0 }
        digits = significant.isEmpty ? "0" : significant.map(String.init).joined()
    }

    init(_ n: Int) { digits = String(n) }

    var isZero: Bool { digits == "0" }

    /// The value, when it fits in an `Int` (up to 18 digits).
    var small: Int? { digits.count <= 18 ? Int(digits) : nil }

    /// `divmod(n, 10**k)` for k up to 18: the quotient, and the remainder as an `Int`.
    func divmod(pow10 k: Int) -> (PyNatural, Int) {
        guard digits.count > k else { return (PyNatural(0), Int(digits)!) }
        let cut = digits.index(digits.endIndex, offsetBy: -k)
        let quotient = (try? PyNatural(digits: String(digits[..<cut]))) ?? PyNatural(0)
        return (quotient, Int(digits[cut...])!)
    }
}

/// What the three front ends share.
enum MoreLanguages {
    /// `int(s)` of a short run of digits (at most a few), any script.
    static func small(_ s: String) -> Int {
        s.unicodeScalars.reduce(0) { $0 * 10 + Int($1.properties.numericValue ?? 0) }
    }

    /// A replacement function that may raise, as the Python's lambdas may: the first failure is kept, the matches after
    /// it are left as they are, and `check` throws it once the substitution is done.
    final class Guard {
        private(set) var failure: Error?

        func callAsFunction(_ fn: @escaping (PyMatch) throws -> String) -> (PyMatch) -> String {
            { [self] m in
                if failure != nil { return m.value }
                do { return try fn(m) } catch { failure = error; return m.value }
            }
        }

        func check() throws { if let failure { throw failure } }
    }
}
