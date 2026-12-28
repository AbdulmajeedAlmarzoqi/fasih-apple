// Riad Assoum's tinyvoca_text.py. The input is the Arabic pipeline's prepared text.
// Work with scalars throughout: a grapheme cluster can contain several different harakat.
import Foundation
import FasihTextSupport

struct Rules: Decodable {
    let near, uz, cyr, cons, joined, same, saId: [String: String]
    let hidden, silent: [String: Int]
    let lang: [String: [String: String]]
    let everyday, rootH, keepAn: Set<String>
    let latin, french, tokens, nothing, word, arabicWord: String
}

let rules = try! JSONDecoder().decode(Rules.self, from: Data(contentsOf: TinyModel.resource("rules.json")))
let vowels: Set<String> = ["a", "i", "u", "aː", "iː", "uː", "e", "eː", "o", "oː", "ɑ", "ɑː"]
let emphatic: Set<String> = ["sˤ", "dˤ", "tˤ", "ðˤ", "zˤ", "q", "lˤ"]
let sun = Set("تثدذرزسشصضطظلن".map(String.init))
let short: Set<String> = ["َ", "ُ", "ِ"]
let tan: Set<String> = ["ً", "ٌ", "ٍ"]
let marks = short.union(tan).union(["ْ", "ّ", "ٰ"])
let skeletonMap = ["أ": "ا", "إ": "ا", "آ": "ا", "ٱ": "ا", "ى": "ي", "ؤ": "و", "ئ": "ي"]

struct Letter {
    var c: String
    var m: Set<String> = []
    var vowel: String? { m.contains("َ") ? "a" : m.contains("ُ") ? "u" : m.contains("ِ") ? "i" : nil }
    var tanween: String? { m.contains("ً") ? "a" : m.contains("ٌ") ? "u" : m.contains("ٍ") ? "i" : nil }
    var text: String { c + (m.contains("ّ") ? "ّ" : "") + m.subtracting(["ّ"]).sorted().joined() }
    static func read(_ text: String) -> [Letter] {
        var out = [Letter]()
        for scalar in text.unicodeScalars {
            let c = String(scalar)
            if marks.contains(c) {
                if !out.isEmpty { out[out.count - 1].m.insert(c) }
            } else if rules.cons[c] != nil || "اآٱى".contains(c) {
                out.append(Letter(c: c))
            }
        }
        return out
    }
}

enum Arabic {
    static let word = re(rules.word), span = re(rules.arabicWord), nothing = re(rules.nothing)
    static let prefix = re("[وفأ]?[بكل]?(?:ال)?")
    static let hamza = re("ـ([ً-ْٰ]*)[ٕٔ]([ً-ْٰ]*)")
    static let upper = re("([اٱوىي])([ً-ْٰ]+)ٔ"), lower = re("([اٱ])([ً-ْٰ]+)ٕ")
    static let lone = re("[ٕٔ]"), under = re("[ً-ْٰ]*ٖ"), over = re("[ً-ْٰ]*ٗ")
    static let waw = re("َ?وٰ"), madd = re("َآ(?=ء|[^ء-ْ]|$)")
    static let ending = re("[ً-ِ]ّ?$|ً[اى]$")
    static let pauses = ["،": ",", "؛": ";", "؟": "?", "۔": "."]
    static let typed = "\u{e010}", typedEnd = "\u{e011}"

    static func clean(_ text: String) -> String {
        var s = ""
        for c in text.unicodeScalars {
            if let joined = rules.joined[String(c)] {
                s += joined
            } else if (0xfb50...0xfdff).contains(c.value) || (0xfe70...0xfefc).contains(c.value) {
                s += String(c).precomposedStringWithCompatibilityMapping.trimmingCharacters(in: .whitespaces)
            } else {
                s.unicodeScalars.append(c)
            }
        }
        s = hamza.sub("ئ\\1\\2", s.precomposedStringWithCanonicalMapping)
        s = upper.sub(s) { (["ا": "أ", "ٱ": "أ", "و": "ؤ"][$0.group(1) ?? ""] ?? "ئ") + ($0.group(2) ?? "") }
        s = lower.sub("إ\\2", s)
        s = over.sub("ُو", under.sub("ِي", lone.sub("ء", s)))
        s = nothing.sub("", s.unicodeScalars.map { rules.same[String($0)] ?? String($0) }.joined())
        s = waw.sub("َا", s.replacingOccurrences(of: "ـ", with: "", options: .literal))
        return madd.sub("َا", s.replacingOccurrences(of: "ىٰ", with: "ى", options: .literal))
    }

    static func skeleton(_ text: String) -> String {
        text.unicodeScalars.map { c in
            let key = String(c)
            return marks.contains(key) ? "" : skeletonMap[key] ?? key
        }.joined()
    }

    /// Align words across number expansion, dictionary replacement and the restoration of missing hamzas.
    static func fit(_ input: String, _ given: String, pausal: Bool, dialect: String?, harakat: TinyReading.Harakat)
        -> String
    {
        let original = span.findall(clean(input))
        let hasMarks = original.contains { $0.unicodeScalars.contains { marks.contains(String($0)) } }
        if !hasMarks && dialect == nil { return given }
        let keys = original.map(skeleton)
        let spans = span.finditer(given)
        var pairs = [Int: Int]()
        if hasMarks {
            // Matching blocks preserve repeated words; a number inserted in the middle moves only later matches.
            let dest = spans.map { skeleton($0.value) }
            let changes = dest.difference(from: keys)
            var removed = Set<Int>(), added = Set<Int>()
            for change in changes {
                switch change {
                case .remove(let n, _, _): removed.insert(n)
                case .insert(let n, _, _): added.insert(n)
                }
            }
            for (i, j) in zip(keys.indices.filter { !removed.contains($0) }, dest.indices.filter { !added.contains($0) }) {
                pairs[j] = i
            }
        }
        var i = 0
        return span.sub(given) { match in
            defer { i += 1 }
            var result = match.value
            if let dialect, Dialect.known(skeleton(result), dialect, lexiconOnly: harakat == .diacritizer) {
                result = result.unicodeScalars.filter { !marks.contains(String($0)) }.map(String.init).joined()
            }
            guard let index = pairs[i] else { return result }
            let src = Letter.read(original[index])
            var dst = Letter.read(result)
            guard src.count == dst.count, src.contains(where: { !$0.m.isEmpty }) else { return result }
            let next = match.after.unicodeScalars.drop(while: { $0 == " " }).first
            let pause = pausal && (next.map { "،؛؟.,;:?!…\n".unicodeScalars.contains($0) } ?? true)
            var end = false
            for j in src.indices {
                var m = src[j].m
                if j == src.count - 1 && pause && !m.isDisjoint(with: short.union(["ٌ", "ٍ"])) {
                    m.formIntersection(["ّ"])
                }
                if m.isEmpty { continue }
                if m == ["ّ"] { dst[j].m.insert("ّ"); continue }
                if j > 0 && dst[j - 1].c == "ل" && sun.contains(src[j].c) && dst[j].m.contains("ّ") { m.insert("ّ") }
                dst[j].m = m
                if j == src.count - 1 || (j == src.count - 2 && "اى".contains(dst[j + 1].c) && m.contains("ً")) {
                    end = true
                }
            }
            return dst.map(\.text).joined() + (dialect == nil ? "" : typed + (end ? typedEnd : ""))
        }
    }

    static func phones(_ units: [Letter], initial: Bool) -> [String] {
        var u = units
        let n = u.count
        guard n > 0 else { return [] }
        let bare = u.map { $0.c == "ٱ" ? "ا" : $0.c }.joined()
        var hidden: Int?, silent: Int?
        for k in 0..<min(4, n) where k == 0 || prefix.fullmatch(String(bare.prefix(k))) != nil {
            let suffix = String(bare.dropFirst(k))
            if hidden == nil { hidden = rules.hidden[suffix].map { $0 + k } }
            if silent == nil { silent = rules.silent[suffix].map { $0 + k } }
        }
        func verb(_ k: Int) -> Bool {
            k + 1 < n && u[k].m.contains("ْ") && sun.contains(u[k + 1].c) && u[k + 1].c != "ل" && !u[k + 1].m.contains("ّ")
        }
        var out = [String](), i = 0, article = false
        let first = u[0].c
        if "اٱ".contains(first) {
            if n == 1 { return ["ʔ", u[0].vowel ?? "a"] }
            if initial { out += ["ʔ", u[0].vowel ?? (u[1].c == "ل" && !verb(1) ? "a" : "i")] }
            i = 1
            article = n > 2 && u[1].c == "ل"
        } else if n > 3 && "وفبكل".contains(first) && "اٱ".contains(u[1].c) && u[2].c == "ل" {
            out += [rules.cons[first]!, u[0].vowel ?? ("بل".contains(first) ? "i" : "a")]
            i = 2
            article = true
        } else if n > 2 && first == "ل" && u[1].c == "ل" {
            out += ["l", u[0].vowel ?? "i"]
            i = 1
            article = true
        }
        if article && i + 1 < n && !verb(i) {
            let rest = String(bare.dropFirst(i))
            if ["لله", "للهم"].contains(rest)
                || (["له", "لهم"].contains(rest) && (u[i].m.contains("ّ") || ["لله", "ولله", "فلله"].contains(bare)))
            {
                let l = ["i", "iː"].contains(out.last ?? "") ? "l" : "lˤ"
                out += [l, l, "aː"]
                i = u[i...].firstIndex { $0.c == "ه" } ?? n
                hidden = nil
            } else if sun.contains(u[i + 1].c) && (u[i + 1].c != "ل" || u[i + 1].m.contains("ّ")) {
                i += 1
                u[i].m.insert("ّ")
            }
        }
        while i < n {
            defer { i += 1 }
            let c = u[i].c, m = u[i].m, prev = out.last ?? ""
            if i == silent && m.isSubset(of: ["ْ"]) { continue }
            if "اى".contains(c) {
                if m.contains("ٰ") || !vowels.contains(prev) {
                    if u[i].tanween != nil {
                        out += ["a", "n"]
                    } else if i > 0 && u[i - 1].tanween == nil && !prev.isEmpty
                        && !(c == "ا" && i == n - 1 && u[i - 1].c == "و")
                    {
                        out.append("aː")
                    }
                } else if ["a", "aː"].contains(prev) {
                    if u[i].tanween != nil { out.append("n") } else { out[out.count - 1] = "aː" }
                } else if prev == "i" && c == "ى" {
                    out[out.count - 1] = "iː"
                }
                continue
            }
            if c == "آ" { out += ["ʔ", "aː"]; continue }
            let v = u[i].vowel, t = u[i].tanween
            if "وي".contains(c) && v == nil && t == nil && m.isDisjoint(with: ["ّ", "ٰ"]) {
                let want = c == "و" ? "u" : "i"
                if prev == want {
                    out[out.count - 1] = want + "ː"
                    if i + 2 == n && c == "و" && u[i + 1].c == "ا" { i += 1 }
                    continue
                }
                if i > 0 && !prev.isEmpty && !vowels.contains(prev) && !m.contains("ْ") { out.append(want + "ː"); continue }
            }
            if c == "ة" && i == n - 1 && v == nil && t == nil {
                if !["a", "aː"].contains(prev) { out.append("a") }
                continue
            }
            guard let s = rules.cons[c] else { continue }
            out.append(s)
            if m.contains("ّ") { out.append(s) }
            if m.contains("ٰ") {
                out.append("aː")
            } else if let t {
                out += [t, "n"]
            } else if let v {
                out.append(v)
            } else if c == "إ" && !m.contains("ْ") {
                out.append("i")
            }
            if i == hidden {
                if out.last == "a" {
                    out[out.count - 1] = "aː"
                } else if !vowels.contains(out.last ?? "") {
                    out.append("aː")
                }
            }
        }
        return out
    }

    static func stress(_ phones: [String], word: String = "", cairo: Bool = false) -> Int? {
        var p = phones
        if p.count > 4 && ending.search(word) != nil {
            var cut =
                p.last == "n" && ["a", "u", "i"].contains(p[p.count - 2]) ? 2 : ["a", "i", "u"].contains(p.last!) ? 1 : 0
            if cut > 0 && Letter.read(word).last?.c == "ة" { cut += 1 }
            if p.dropLast(cut).filter(vowels.contains).count > 1 { p.removeLast(cut) }
        }
        let at = p.indices.filter { vowels.contains(p[$0]) }, n = at.count
        guard n > 1 else { return at.first }
        let weight = at.indices.map { j -> Int in
            let k = at[j]
            let coda = j + 1 < n ? at[j + 1] - k - 2 : p.count - k - 1
            return 1 + (p[k].hasSuffix("ː") ? 1 : 0) + max(0, coda)
        }
        if weight[n - 1] >= 3 { return at[n - 1] }
        if weight[n - 2] >= 2 || n == 2 { return at[n - 2] }
        if cairo, (n - 3 - (weight.dropLast(2).lastIndex(where: { $0 >= 2 }) ?? -1)) % 2 == 0 { return at[n - 2] }
        return at[n - 3]
    }
}
