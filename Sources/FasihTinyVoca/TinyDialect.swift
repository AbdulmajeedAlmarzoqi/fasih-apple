import Foundation
import FasihTextSupport

/// The lexicons of tinyvoca_text.py, indexed in UTF-8 order. A dictionary of 440,000 Swift strings would
/// occupy much more of the speech extension's memory. Only dialect voices need these tables.
private struct Lexicon {
    let bytes: Data
    let offsets: [Int]
    init(_ name: String) {
        // Python's zlib.compress wraps DEFLATE in a two-byte header and an Adler-32 suffix.
        // Foundation's .zlib expects the raw stream, as in ZIP members.
        let compressed = try? Data(contentsOf: TinyModel.resource(name + ".dat"))
        let data = compressed.flatMap {
            try? (Data($0.dropFirst(2).dropLast(4)) as NSData).decompressed(using: .zlib) as Data
        }
        bytes = data ?? Data()
        var rows = [0]
        for (i, c) in bytes.enumerated() where c == 10 { rows.append(i + 1) }
        if rows.last != bytes.count { rows.append(bytes.count) }
        offsets = rows
    }
    subscript(_ word: String) -> String? {
        let key = Array(word.utf8)
        var lo = 0, hi = offsets.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            let row = bytes[offsets[mid]..<offsets[mid + 1]]
            guard let split = row.firstIndex(of: 32) else { return nil }
            let w = row[..<split]
            if w.elementsEqual(key) {
                let value = row[(split + 1)...]
                return String(decoding: value.prefix(while: { $0 != 10 }), as: UTF8.self)
            }
            if w.lexicographicallyPrecedes(key) { lo = mid + 1 } else { hi = mid }
        }
        return nil
    }
}

enum Dialect {
    private struct DataFile: Decodable {
        let words: [String: [String: String]]
        let q: [String: Set<String>]
    }
    private static let data = try! JSONDecoder().decode(
        DataFile.self, from: Data(contentsOf: TinyModel.resource("dialects.json")))
    private static let cairo = Lexicon("arz"), levant = Lexicon("apc"), formal = Lexicon("msa")
    private static let ipa = re(rules.tokens)
    private static let proclitic = re("^[وف]?(?:لل|[بكل]?ال|[بلك])?")
    private static let suffix = re("(?:ات|ها|هم|نا|كم|وا|ون|ين|تي|ته|تك|تها|[ةهكيتا])$")
    private static let heavy: Set<String> = ["sˤ", "dˤ", "tˤ", "zˤ", "ðˤ"]
    private static let numbers: Set<String> = Set(
        "واحد ثلاث اربع أربع خمس ست سبع ثماني تسع عشر".split(separator: " ").map { $0 + "ه" })
    private static func pronouns(_ d: String) -> [(String, [String])] {
        var list = [("ها", ["h", "a"]), ("هم", d == "apc" ? ["h", "o", "n"] : ["h", "u", "m"]), ("نا", ["n", "a"])]
        if d != "arz" { list.append(("كم", d == "apc" ? ["k", "o", "n"] : ["k", "u", "m"])) }
        if d == "apc" { list.append(("كن", ["k", "o", "n"])) }
        return list + [("ك", [d == "ars" ? "i" : "a", "k"]), ("ي", ["i"])]
    }
    typealias Pronunciation = ([String], Int?)
    static func sounds(_ text: String) -> Pronunciation {
        var p = [String](), mark = false, stress: Int?
        for x in ipa.findall(text) {
            if x == "ˈ" {
                mark = true
            } else if x == "ː" {
                if let last = p.last { p.append(last) }
            } else {
                if mark && vowels.contains(x) { stress = p.count; mark = false }
                p.append(x)
            }
        }
        return (p, stress)
    }

    /// _egyptian / _levantine: clitics and pronouns are outside the sorted headwords.
    private static func lookup(_ bare: String, _ d: String, depth: Int = 0) -> Pronunciation? {
        guard !bare.isEmpty, depth < 12 else { return nil }
        let egypt = d == "arz", book = egypt ? cairo : levant
        if let raw = book[bare] ?? book[Arabic.skeleton(bare)] {
            let (p, s) = sounds(raw)
            if !p.isEmpty { return (p, egypt ? s : nil) }
        }
        let n = bare.count, first = String(bare.prefix(1))
        if n > 4
            && (bare.hasPrefix("ال") || bare.hasPrefix("لل")
                || (!egypt && n > 5 && ["وال", "بال", "هال", "عال", "فال", "كال"].contains(String(bare.prefix(3)))))
        {
            let k = bare.hasPrefix("ال") || bare.hasPrefix("لل") ? 2 : 3
            let stem = String(bare.dropFirst(k))
            // The Egyptian article alone takes an exact dictionary headword. All the
            // other forms may be attached to a stem that already has a pronoun.
            if egypt && first == "ا" {
                guard let raw = book[stem] ?? book[Arabic.skeleton(stem)] else { return nil }
                let (p, s) = sounds(raw)
                guard let c = p.first else { return nil }
                let onset = sun.contains(String(stem.prefix(1))) ? c : "l"
                return (["i", onset] + p, s.map { $0 + 2 })
            }
            if let (p, s) = lookup(stem, d, depth: depth + 1), let c = p.first, !vowels.contains(c) {
                var head: [String] =
                    k == 2 && first == "ا" ? ["a"] : [rules.cons[first] ?? "l", "بلو".contains(first) ? "i" : "a"]
                head.append(sun.contains(String(stem.prefix(1))) ? c : "l")
                return (head + p, s.map { $0 + head.count })
            }
            if !egypt { return nil }
        }
        if !egypt {
            for (tail, said) in pronouns(d) + [("ه", ["o"])] where bare.hasSuffix(tail) && n >= tail.count + 3 {
                let stem = String(bare.dropLast(tail.count))
                if let raw = book[stem] {
                    let p = sounds(raw).0
                    if let c = p.last, !vowels.contains(c) { return (p + said, nil) }
                } else if stem.hasSuffix("ت"), let raw = book[String(stem.dropLast()) + "ة"] {
                    let p = Array(sounds(raw).0.dropLast())
                    let join = vowels.contains(said[0]) && p.count > 1 && vowels.contains(p[p.count - 2])
                    return (p + (join ? ["t"] : ["i", "t"]) + said, nil)
                }
            }
        }
        if n > 3 && (egypt ? "وفبلك" : "وفبل").contains(first),
            let (rest, st) = lookup(String(bare.dropFirst()), d, depth: depth + 1), let start = rest.first
        {
            var q = rest, stress = st
            var head = [rules.cons[first]!]
            if !vowels.contains(start) {
                head.append((egypt ? "وبل" : "بل").contains(first) ? "i" : "a")
            } else if egypt && start == "i" {
                head.append("i")
                q.removeFirst()
                stress = stress.map { max(0, $0 - 1) }
            }
            if !egypt && start == "ʔ" && bare.dropFirst().first == "ا" { q.removeFirst() }
            return (head + q, stress.map { $0 + head.count })
        }
        return nil
    }
    static func known(_ key: String, _ d: String, lexiconOnly: Bool) -> Bool {
        if data.words[d]?[key] != nil { return true }
        if lexiconOnly { return false }
        if d == "apc" && lookup(key, d) != nil { return true }
        return lookup(key, "arz") != nil && (d == "arz" || standard(key) == nil)
    }
    private static func standard(_ bare: String, depth: Int = 0) -> [Letter]? {
        guard depth < 12 else { return nil }
        if let v = formal[bare] ?? formal[Arabic.skeleton(bare)] { return Letter.read(v) }
        if bare.count > 4 && ["ال", "لل"].contains(String(bare.prefix(2))),
            let rest = standard(String(bare.dropFirst(2)), depth: depth + 1)
        {
            return Letter.read(bare.first == "ل" ? "لِل" : "ال") + rest
        }
        if bare.count > 3, let c = bare.first, "وفبلك".contains(c),
            let rest = standard(String(bare.dropFirst()), depth: depth + 1)
        {
            return [Letter(c: String(c), m: ["بل".contains(c) ? "ِ" : "َ"])] + rest
        }
        return nil
    }
    private static func sayQ(_ bare: String, egypt: Bool, dialect: String) -> Bool {
        for var w in [bare, proclitic.sub("", bare)] {
            if egypt {
                for _ in 0..<3 {
                    if rules.everyday.contains(w) || rules.everyday.contains(w + "ة") { return true }
                    let shorter = suffix.sub("", w)
                    if shorter == w || shorter.count < 2 { break }
                    w = shorter
                }
            } else if let set = data.q[dialect], [w, w + "ة", suffix.sub("", w)].contains(where: set.contains) {
                return false
            }
        }
        return !egypt
    }

    /// _put: check the whole word before applying any marks. A conflicting vowel or
    /// a shadda absent from the dictionary means the writer intended another reading.
    private static func put(_ u: inout [Letter], _ template: [Letter]) -> Bool {
        guard u.count == template.count else { return false }
        for i in u.indices {
            let m = u[i].m, x = template[i].m
            if i + 1 < u.count && !m.isSubset(of: ["ّ"]) && !x.isEmpty && !m.isSubset(of: x.union(["ْ"])) {
                return false
            }
            if m.contains("ّ") && !x.contains("ّ") { return false }
        }
        for i in u.indices {
            if u[i].c == "ا" && "أإآ".contains(template[i].c) { u[i].c = template[i].c }
            if u[i].m.isSubset(of: ["ّ"]) { u[i].m.formUnion(template[i].m) }
        }
        return true
    }

    private static let plain = ["ɑ": "a", "ɑː": "aː", "e": "i", "o": "u"]
    private static let diacritic = ["a": "َ", "ɑ": "َ", "i": "ِ", "e": "ِ", "u": "ُ", "o": "ُ"]

    /// _voweled: align the dictionary's phonemes with Arabic letters. A partially typed
    /// word keeps its own marks. In particular a typed shadda must match a doubled sound.
    private static func voweled(_ u: inout [Letter], _ sounds: [String]) -> Bool {
        let p = sounds.map { plain[$0] ?? $0 }
        var k = 0
        var got: [Set<String>] = []
        got.reserveCapacity(u.count)
        for i in u.indices {
            let c = u[i].c
            var m: Set<String> = []
            let current = k < p.count ? p[k] : ""
            if i == 1 && "اٱ".contains(c) && "وفبلك".contains(u[0].c) && u.count > 3 && u[2].c == "ل" {
                // The article's alif after a proclitic is silent.
            } else if i > 0 && "اٱى".contains(c) {
                if current.hasPrefix("a") || current.hasPrefix("ɑ") {
                    k += 1
                } else if got.last?.contains("َ") != true && i + 1 < u.count {
                    return false
                }
            } else if "اٱ".contains(c) {
                if current == "ʔ" { k += 1 }
                if k < p.count, ["a", "i", "u"].contains(p[k]), let mark = diacritic[p[k]] {
                    m.insert(mark)
                    k += 1
                }
            } else if !got.isEmpty
                && ((c == "و" && ["uː", "oː", "o"].contains(current))
                    || (c == "ي" && ["iː", "eː", "i", "e"].contains(current)))
            {
                let wide = current == "oː" || current == "eː"
                got[i - 1].insert(wide ? "َ" : c == "و" ? "ُ" : "ِ")
                if wide { m.insert("ْ") }
                k += 1
            } else if c == "آ" {
                guard current == "ʔ", k + 1 < p.count, p[k + 1] == "aː" else { return false }
                k += 2
            } else if c == "ة" {
                if !got.isEmpty { got[i - 1].insert("َ") }
                if current == "a" { k += 1 }
            } else if c == "ه" && i == u.count - 1 && ["u", "a", "o"].contains(current) {
                m.insert("ُ")
                k += 1
            } else {
                // A lam before a sun letter takes the first of the doubled consonants.
                if c == "ل" && (i == 1 || i == 2) && "اٱ".contains(u[i - 1].c) && k + 1 < p.count && current == p[k + 1] {
                    got.append(m)
                    k += 1
                    continue
                }
                let expected = rules.saId[c] ?? String((rules.cons[c] ?? "").prefix(1))
                guard let first = current.first, expected.contains(first) else { return false }
                k += 1
                if k < p.count && p[k] == current {
                    m.insert("ّ")
                    k += 1
                } else if u[i].m.contains("ّ") {
                    return false
                }

                let next = i + 1 < u.count ? u[i + 1].c : ""
                let sound = k < p.count ? p[k] : ""
                if ["ا", "ى"].contains(next) && (sound.hasPrefix("a") || sound.hasPrefix("ɑ")) {
                    m.insert("َ")
                } else if let vowel = diacritic[sound],
                    !(["ا", "ى", "ة"].contains(next) && sound == "a"),
                    !(next == "ه" && i + 2 == u.count && k + 1 == p.count)
                {
                    let long =
                        ["و", "ي"].contains(next) && ["u", "o", "i", "e"].contains(sound)
                        && (k + 1 == p.count || !(p[k + 1].hasPrefix("w") || p[k + 1].hasPrefix("j")))
                    if !long { m.insert(vowel); k += 1 }
                } else if !next.isEmpty
                    && (!"اىةوي".contains(next) || (sound.first.map { !"aeiouɑ".contains($0) } ?? false))
                {
                    m.insert("ْ")
                }
            }
            got.append(m)
        }
        // شكرا: the final n is tanween, not a separate consonant.
        if k > 0 && k + 1 == p.count && p[k] == "n" && p[k - 1] == "a" && u.last?.c == "ا" && u.count > 1 {
            got[u.count - 2].remove("َ")
            got[u.count - 2].insert("ً")
            k += 1
        }
        guard k == p.count else { return false }
        for i in u.indices {
            if u[i].m.isEmpty { u[i].m = got[i] } else if u[i].m == ["ّ"] { u[i].m.formUnion(got[i].subtracting(["ْ"])) }
        }
        return true
    }

    /// _fill: apply only when the word is missing a vowel. Egyptian and Levantine voices
    /// prefer their local pronunciation. Saudi starts with the formal dictionary.
    private static func fill(_ u: inout [Letter], _ d: String) {
        let n = u.count
        guard n > 1,
            (0..<(n - 1)).contains(where: { i in
                let c = u[i].c
                return u[i].m.isSubset(of: ["ّ"]) && !"اٱىآة".contains(c) && !"اىآ".contains(u[i + 1].c)
                    && !(i > 0 && "وي".contains(c)) && !(c == "ل" && i > 0 && "اٱ".contains(u[i - 1].c))
            })
        else { return }
        let bare = u.map { $0.c == "ٱ" ? "ا" : $0.c }.joined()
        let order = d == "arz" ? ["arz", "msa"] : d == "apc" ? ["apc", "msa", "arz"] : ["msa", "apc", "arz"]
        for source in order {
            if source == "msa" {
                guard let template = standard(bare), put(&u, template) else { continue }
                if u[n - 1].c == "ه" && u[n - 1].m.isEmpty && n > 2 && !rules.rootH.contains(bare)
                    && !"اوي".contains(u[n - 2].c)
                {
                    let stem = String(bare.dropLast())
                    let cairoEnd = lookup(bare, "arz")?.0.last
                    if let feminine = standard(stem + "ة"), standard(stem) == nil || cairoEnd == "a" || cairoEnd == "ɑ" {
                        // مدرسه is a common spelling of مدرسة. Prefer the feminine entry.
                        var letters = Letter.read(stem + "ة")
                        if put(&letters, feminine) && letters.count == n { u = letters }
                        u[n - 1].c = "ة"
                    } else {
                        u[n - 1].m.insert("ُ")  // كتابه: his book
                    }
                }
                return
            }
            if let (p, _) = lookup(bare, source), voweled(&u, p) { return }
        }
        shape(&u)
    }

    /// _shape: infer remaining vowels from common Arabic word shapes.
    private static func shape(_ u: inout [Letter]) {
        let n = u.count
        let bare = u.map { $0.c == "ٱ" ? "ا" : $0.c }.joined()
        var first = 0
        if n > 4 && bare.hasPrefix("ال") {
            first = 2
        } else if n > 4 && "وفبلك".contains(u[0].c) && bare.dropFirst().hasPrefix("ال") {
            if u[0].m.isEmpty { u[0].m.insert("بل".contains(u[0].c) ? "ِ" : "َ") }
            first = 3
        } else if n > 4 && "وف".contains(u[0].c) {
            if u[0].m.isEmpty { u[0].m.insert("َ") }; first = 1
        }
        func long(_ j: Int) -> Bool {
            guard j > first, j < n, u[j].m.isEmpty else { return false }
            return "اى".contains(u[j].c) || ("وي".contains(u[j].c) && (j == n - 1 || !"اىةوي".contains(u[j + 1].c)))
        }
        if n - first > 4 && u[first].c == "م" && u[first + 1].c == "ت" && u[first].m.isEmpty && u[first + 1].m.isEmpty
            && !long(first + 2)
        {
            u[first].m.insert("ُ")
            u[first + 1].m.insert("َ")
            if n - first == 5 && u[n - 2].m.isEmpty && !long(n - 2) { u[n - 2].m = ["ّ", "ِ"] }
        }
        var before = 0
        for i in first..<(n - 1) {
            let x = u[i], next = u[i + 1].c
            if long(i) || x.c == "آ" { before = 2; continue }
            if !x.m.isSubset(of: ["ّ", "ْ"]) { before = 1; continue }
            if x.m.contains("ْ") { before = 0; continue }
            if x.c == "ة" { continue }
            if long(i + 1) || "ةآ".contains(next) {
                u[i].m.insert("اىةآ".contains(next) ? "َ" : next == "و" ? "ُ" : "ِ")
            } else if before == 1 && i + 2 < n && !x.m.contains("ّ") && !u[i + 1].m.contains("ّ")
                && (long(i + 2) || u[i + 2].c == "ة" || i + 3 < n)
            {
                u[i].m.insert("ْ")
                before = 0
                continue
            } else {
                let damma = i == first && x.c == "م" && n - first > 4 && !u.indices.contains { long($0) && u[$0].c == "و" }
                u[i].m.insert(before == 2 || x.c == "إ" ? "ِ" : damma ? "ُ" : "َ")
            }
            before = 1
        }
    }

    static func read(_ word: String, _ d: String, initial: Bool, after: Bool) -> Pronunciation {
        var (p, s) = pronounce(word, d, initial: initial, after: after)
        if d == "arz" {
            let dark = p.contains(where: heavy.contains)
            for i in p.indices {
                if dark && ["a", "aː"].contains(p[i]) {
                    p[i] = p[i] == "a" ? "ɑ" : "ɑː"
                } else if ["i", "u"].contains(p[i]) && i + 1 < p.count
                    && [i > 0 ? p[i - 1] : "", p[i + 1]].contains(where: { heavy.contains($0) || ["ħ", "ʕ"].contains($0) })
                {
                    p[i] = p[i] == "i" ? "e" : "o"
                }
            }
            if s == nil { s = Arabic.stress(p, cairo: true) }
        }
        return (p, s)
    }

    private static func pronounce(_ word: String, _ d: String, initial: Bool, after: Bool) -> Pronunciation {
        let typed = word.contains(Arabic.typed), keepEnd = word.contains(Arabic.typedEnd)
        var u = Letter.read(word)
        let n = u.count
        guard n > 0 else { return ([], nil) }
        if numbers.contains(u.map(\.c).joined()) { u[n - 1] = Letter(c: "ة") }
        let exact = u.map { $0.c == "ٱ" ? "ا" : $0.c }.joined(), bare = Arabic.skeleton(exact)
        let egypt = d == "arz", syria = d == "apc", al = exact.hasPrefix("ال")
        let lex = data.words[d] ?? [:]
        if ["إلى", "إل", "الى"].contains(exact) { return (["ʔ", "i", "l", "a"], nil) }
        if exact == "عل" { return (["ʕ", "a", "l", "a"], nil) }
        if exact == "حت" { return (["ħ", "a", "t", "t", "a"], nil) }
        if exact == "ال" { return (initial ? ["ʔ", egypt ? "i" : "a", "l"] : after ? ["l"] : ["i", "l"], nil) }
        func article(_ raw: [String], _ stress: Int?) -> Pronunciation {
            var p = raw, s = stress
            if p.count > 2 && p[0] == "ʔ" && ["a", "i", "e"].contains(p[1]) {
                p.removeFirst(); s = s.map { max(0, $0 - 1) }
            }
            if initial { return (["ʔ"] + p, s.map { $0 + 1 }) }
            if after { return (Array(p.dropFirst()), s.map { max(0, $0 - 1) }) }
            return (["i"] + p.dropFirst(), s)
        }
        if !typed, let raw = lex[bare] {
            let (p, s) = sounds(raw)
            if al && p.count > 2
                && ((["a", "e", "i", "ʔ"].contains(p[0]) && p[1...2].contains("l"))
                    || (["a", "e"].contains(p[0]) && p[1] == p[2]))
            {
                return article(p, s)
            }
            return (p, s)
        }
        if !u.contains(where: { !$0.m.isEmpty }) {
            if n > 3 && "وفبلك".contains(u[0].c) && !bare.dropFirst().hasPrefix("ال"),
                let raw = lex[String(bare.dropFirst())]
            {
                var rest = sounds(raw).0
                if rest.count > 1 && rest[0] == "ʔ" && ["i", "e"].contains(rest[1]) { rest.removeFirst() }
                var head = [rules.cons[u[0].c]!]
                if !vowels.contains(rest.first ?? "") { head.append("بل".contains(u[0].c) ? "i" : "a") }
                return (head + rest, nil)
            }
            if n > 5 && bare.hasPrefix("عال") {
                let (rest, _) = read(String(word.unicodeScalars.dropFirst()), d, initial: false, after: true)
                return (["ʕ", "a"] + rest, nil)
            }
            if al && !egypt && n > 4, let v = lex[String(bare.dropFirst(2))] {
                let p = sounds(v).0
                if let c = p.first { return article(["a", sun.contains(u[2].c) ? c : "l"] + p, nil) }
            }
            if egypt, let (q, s) = lookup(exact, d), let first = q.first {
                if al && (["i", "e"].contains(first) || (first == "ʔ" && q.count > 1 && ["i", "e"].contains(q[1])))
                    && (u[2].c != "ت" || !q.prefix(3).contains("l"))
                {
                    return article(q, s)
                }
                if initial && ["i", "a", "u", "e"].contains(first) { return (["ʔ"] + q, s.map { $0 + 1 }) }
                return (q, s)
            }
            for (tail, said) in pronouns(d) where n > tail.count + 2 && bare.hasSuffix(tail) {
                let stem = String(bare.dropLast(tail.count))
                if let v = lex[stem], let c = stem.last, !"اويىةه".contains(c) {
                    let p = sounds(v).0
                    if !vowels.contains(p.last ?? "") { return (p + said, nil) }
                }
            }
            if syria, let (q, _) = lookup(exact, d) { return al && q.first == "a" ? article(q, nil) : (q, nil) }
        }
        fill(&u, d)
        let allah = rules.rootH.contains(bare) && bare.contains("لل")
        var end = [String]()
        if !typed && n > 4 && ["ها", "هم", "كم", "هن", "كن", "نا"].contains(String(bare.suffix(2)))
            && !"اوي".contains(u[n - 3].c) && u[n - 3].vowel != nil && !u[n - 3].m.contains("ّ")
            && !rules.rootH.contains(bare) && u[n - 2].c != "ن"
        {
            u[n - 3].m.subtract(short)
            u[n - 3].m.insert("ْ")
        }
        if n > 1 && !allah && !keepEnd {
            let last = u[n - 1]
            if u.suffix(2).contains(where: { $0.tanween != nil }) {
                if !rules.keepAn.contains(bare) {
                    if last.c == "ا" { u.removeLast() }
                    u[u.count - 1].m.subtract(tan)
                    if last.c == "ى" { u[n - 2].m.subtract(tan); u[n - 2].m.insert("َ") }
                }
            } else if last.c == "ه" && last.vowel != nil && !rules.rootH.contains(bare) && n > 2 {
                if "اوي".contains(u[n - 2].c) && u[n - 2].vowel == nil {
                    u[n - 1].m = []
                } else {
                    u.removeLast(); u[n - 2].m.subtract(short); end = egypt ? ["u"] : syria ? ["o"] : ["a", "h"]
                }
            } else if last.c == "ك" && ["a", "i"].contains(last.vowel ?? "") && n > 2 && !"اوي".contains(u[n - 2].c)
                && !["ذلك", "كذلك", "لذلك", "بذلك"].contains(bare)
            {
                if last.vowel == "i" || (u[n - 2].vowel == nil && u[n - 2].m.contains("ْ"))
                    || ["a", "u"].contains(u[n - 2].vowel ?? "")
                {
                    u.removeLast(); u[n - 2].m.subtract(short); end = [last.vowel!, "k"]
                } else {
                    u[n - 1].m = []
                }
            } else {
                u[n - 1].m.subtract(short)
            }
        }
        let nisba = n > 2 && !keepEnd && end.isEmpty && u.last?.c == "ي" && u.last!.m.contains("ّ")
        if nisba { u[u.count - 1].m = [] }
        let marbuta = u.last?.c == "ة" && end.isEmpty && !keepEnd
        let hasArticle = n > 3 && "اٱ".contains(u[0].c) && u[1].c == "ل"
        var p = Arabic.phones(u, initial: initial || hasArticle)
        guard !p.isEmpty else { return (end, nil) }
        if hasArticle && !allah && p.count > 1 {
            p[1] = initial && !egypt ? "a" : "i"
            if !initial { p.removeFirst(after ? 2 : 1) }
        } else if !initial && !after && "اٱ".contains(u[0].c) && p.count > 1 && !vowels.contains(p[0])
            && !vowels.contains(p[1])
        {
            p.insert("i", at: 0)
        }
        if p.contains("q") && sayQ(bare, egypt: egypt, dialect: d) {
            p = p.map { $0 == "q" ? (d == "ars" ? "ɡ" : "ʔ") : $0 }
        }
        if d != "ars" {
            let sounds = ["dʒ": egypt ? "ɡ" : "ʒ", "θ": "s", "ð": "z", "ðˤ": "zˤ"]
            p = p.map { sounds[$0] ?? $0 }
        }
        if !["او", "اي", "كي", "لكي", "لو"].contains(bare) {
            var k = 0, result = [String]()
            while k < p.count {
                let next = k + 1 < p.count ? p[k + 1] : "", later = k + 2 < p.count ? p[k + 2] : ""
                if p[k] == "a" && ["j", "w"].contains(next) && !vowels.contains(later) && later != next
                    && (!later.isEmpty || end.isEmpty)
                {
                    result.append(next == "j" ? "eː" : "oː")
                    k += 2
                } else {
                    result.append(p[k]); k += 1
                }
            }
            p = result
        }
        if nisba && p.last == "iː" { p[p.count - 1] = "i" }
        if marbuta && syria && p.count > 1 && p.last == "a" {
            let c = p[p.count - 2], v = p.count > 2 ? p[p.count - 3] : ""
            if !["ʕ", "ħ", "x", "ɣ", "h", "ʔ", "q", "sˤ", "dˤ", "tˤ", "zˤ", "w"].contains(c)
                && !(c == "r" && !["i", "iː", "e", "eː"].contains(v))
            {
                p[p.count - 1] = "e"
            }
        }
        if egypt && end.isEmpty && !marbuta && !keepEnd && ["aː", "iː", "uː"].contains(p.last ?? "")
            && p.filter(vowels.contains).count > 1
        {
            p[p.count - 1] = String(p.last!.prefix(1))
        }
        return (p + end, nil)
    }
}
