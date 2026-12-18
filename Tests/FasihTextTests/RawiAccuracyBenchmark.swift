import Foundation
import XCTest
@testable import FasihText

/// Opt-in: how close two Rawi models come to fully diacritized text, word by word (for a model change such as 2.23's
/// int8 weights). Each reference line is stripped of its marks, diacritized by each model, and compared with the
/// reference: a word is right when every letter but the last has the reference's marks (internal vowels), and its
/// ending is right when its last letter has them (case endings are counted apart, as upstream's regression set does).
/// Sukun and no mark count as the same.
///
///   FASIH_RAWI_OLD   a RAWN model to compare with the bundled one (e.g. `git show v2.22:third_party/rawi/rawi_fasih.rawn`)
///   FASIH_RAWI_GOLD  reference files, comma separated: `id|text` lines (a voice corpus's metadata.csv) or
///                    `category<TAB>text` lines (upstream's tests/diacritizer_regression.tsv); `#` lines are skipped
final class RawiAccuracyBenchmark: XCTestCase {
    struct Score { var words = 0, internalWrong = 0, endingWrong = 0 }

    func testCompareModels() throws {
        let env = ProcessInfo.processInfo.environment
        guard let old = env["FASIH_RAWI_OLD"], let gold = env["FASIH_RAWI_GOLD"] else {
            throw XCTSkip("set FASIH_RAWI_OLD and FASIH_RAWI_GOLD")
        }
        let vocab = TashkeelTests.models.appendingPathComponent("rawi_vocab.json")
        let models = [("bundled", TashkeelTests.models.appendingPathComponent("rawi_fasih.rawn")),
                      ("other", URL(fileURLWithPath: old))]
        let rawis = try models.map { try XCTUnwrap(RawiDiacritizer(modelURL: $0.1, vocabURL: vocab), $0.0) }
        var lines: [String] = []
        for path in gold.split(separator: ",") {
            let text = try String(contentsOfFile: String(path), encoding: .utf8)
            for raw in text.split(separator: "\n") where !raw.hasPrefix("#") {
                let fields = raw.split(separator: raw.contains("\t") ? "\t" : "|", maxSplits: 1)
                if let t = fields.last.map(String.init), t.unicodeScalars.contains(where: { (0x064B...0x0652).contains($0.value) }) {
                    lines.append(t)
                }
            }
        }
        var scores = [Score(), Score()]
        var onlyOld: [String] = [], onlyNew: [String] = []
        for line in lines {
            let base = Tashkeel.strip(line)
            let outs = rawis.map { $0.diacritize(base) }
            let ref = Self.words(line)
            let got = outs.map(Self.words)
            guard got.allSatisfy({ $0.count == ref.count }) else { continue }
            for (w, r) in ref.enumerated() where r.letters.count > 1 {
                var right = [Bool]()
                for m in 0..<2 {
                    let g = got[m][w]
                    scores[m].words += 1
                    let internalRight = Array(g.marks.dropLast()) == Array(r.marks.dropLast())
                    if !internalRight { scores[m].internalWrong += 1 }
                    if g.marks.last != r.marks.last { scores[m].endingWrong += 1 }
                    right.append(internalRight)
                }
                if right[1] && !right[0] { onlyOld.append("\(r.text): bundled \(got[0][w].text), other \(got[1][w].text)") }
                if right[0] && !right[1] { onlyNew.append("\(r.text): bundled \(got[0][w].text), other \(got[1][w].text)") }
            }
        }
        for (m, s) in scores.enumerated() {
            print(String(format: "[rawi] %@: %d words, internal errors %d (%.2f%%), ending errors %d (%.2f%%)", models[m].0,
                         s.words, s.internalWrong, 100 * Double(s.internalWrong) / Double(max(s.words, 1)),
                         s.endingWrong, 100 * Double(s.endingWrong) / Double(max(s.words, 1))))
        }
        print("[rawi] \(lines.count) lines; words right only with the other model: \(onlyOld.count); only with the bundled: \(onlyNew.count)")
        for x in onlyOld.prefix(40) { print("[rawi] worse now  \(x)") }
        for x in onlyNew.prefix(40) { print("[rawi] better now \(x)") }
    }

    struct Word { let text: String; let letters: [Character]; let marks: [String] }

    /// A text's words, each with the marks on each of its letters (sorted, sukun dropped).
    static func words(_ text: String) -> [Word] {
        text.split(separator: " ").map { w in
            var letters: [Character] = [], marks: [String] = []
            for ch in w {
                let scalars = ch.unicodeScalars
                guard let base = scalars.first, !(0x064B...0x0652).contains(base.value) else { continue }
                letters.append(Character(base))
                let m = scalars.dropFirst().filter { (0x064B...0x0651).contains($0.value) }.map { String($0) }.sorted().joined()
                marks.append(m)
            }
            return Word(text: String(w), letters: letters, marks: marks)
        }
    }
}
