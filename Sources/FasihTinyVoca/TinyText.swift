// Tiny-voca symbol tables, multilingual text front ends and bounded input tensors.
import Foundation
import FasihESpeak
import FasihTextSupport

struct TinyInput {
    let ids, stress: [Int64]
}

typealias Phone = (String, Int64)
enum Piece {
    case word([Phone]), latin([Phone]), symbols([Phone]), mark(String)
}

struct TinyText {
    let model: TinyModel
    let reading: TinyReading
    let ids: [String: Int64]
    let extra: [String: String]
    let dialect: String?
    static let latin = re(rules.latin), french = re(rules.french, .ignoreCase)
    static let tied = re(#"\((?:_?[a-z0-9]_?){2,3}(?:-(?:_?[a-z0-9]_?)+)*\)"#)
    static let punctuation = Set(",;:.?!…،؛؟。、，？！；：।॥—".unicodeScalars)
    static let spaces = re(#"\s+"#)
    static let chineseLatin = re(#"([A-Za-zÀ-ɏ][A-Za-zÀ-ɏ'’\-]*(?:\s+[A-Za-zÀ-ɏ][A-Za-zÀ-ɏ'’\-]*)*)"#)
    static let uzWords = re(#"[a-zа-яёғқўҳ]+(?:'[a-zа-яёғқўҳ]*)*"#)
    static let tone = re(#"^(.*?)-?(\d+)$"#), initial = re("^(zh|ch|sh|[bpmfdtnlgkhjqxrzcs])?(.*)$")
    static let zh = try! JSONDecoder().decode([String: String].self, from: Data(contentsOf: TinyModel.resource("zh.json")))
    static let wide = [",": "，", ".": "。", "?": "？", "!": "！", ";": "；", ":": "："]
    static let ascii = Dictionary(
        uniqueKeysWithValues: zip("،؛؟。、，？！；：।॥", ",;?.,,?!;:..").map { (String($0), String($1)) })
    static let back = emphatic.union(["x", "ɣ", "r"])
    static let sunLatin: Set<String> = ["t", "d", "s", "z", "n", "l", "ɹ", "r", "ʁ", "ʃ", "ʒ", "θ", "ð"]

    init(_ model: TinyModel, _ reading: TinyReading) {
        self.model = model
        self.reading = reading
        dialect = reading.dialects ? model.dialect : nil
        ids = Dictionary(model.symbols.enumerated().map { ($1, Int64($0)) }, uniquingKeysWith: { _, new in new })
        extra = rules.lang[model.code] ?? [:]
    }

    func arabic(_ input: String) -> [Piece] {
        var out = [Piece](), initial = true, before = ""
        for token in Arabic.word.findall(Arabic.clean(input)) {
            if token.count == 1 && "،؛؟۔,;:.?!…".contains(token) {
                let mark = Arabic.pauses[token] ?? token
                if case .mark(let old) = out.last {
                    if ",:;".contains(old) && ".?!".contains(mark) { out[out.count - 1] = .mark(mark) }
                } else if !out.isEmpty {
                    out.append(.mark(mark))
                }
                initial = true
                before = ""
                continue
            }
            var p: [String], s: Int?
            if let dialect {
                (p, s) = Dialect.read(token, dialect, initial: initial, after: vowels.contains(before))
            } else {
                p = Arabic.phones(Letter.read(token), initial: initial)
                s = Arabic.stress(p, word: token)
            }
            guard !p.isEmpty else { continue }
            if ["i", "iː"].contains(before) && p.first == "lˤ" { p = p.map { $0 == "lˤ" ? "l" : $0 } }
            if s == nil { s = Arabic.stress(p) }
            if dialect == "apc" && !initial && p.count > 2 && p[0] == "i" && !vowels.contains(p[1]),
                case .word(let prev) = out.last
            {
                out[out.count - 1] = .word(prev + [("i", 0)])
                p.removeFirst()
                s = s.map { max(0, $0 - 1) }
            }
            before = p.last!
            out.append(.word(p.enumerated().map { ($1, $0 == s ? 1 : 0) }))
            initial = false
        }
        return out
    }

    func ipa(_ text: String, _ language: String) -> [[Phone]] {
        guard let result = ESpeak.tokens(text, voice: language) else { return [] }
        return Self.tied.sub("", result).split(whereSeparator: \.isWhitespace).compactMap { word in
            var p = [Phone]()
            for unit in word.split(separator: "_") {
                let stress: Int64 = unit.contains("ˈ") ? 1 : unit.contains("ˌ") ? 2 : 0
                var x = unit.unicodeScalars.filter {
                    $0.properties.generalCategory != .format && !"ˈˌ()-|‖ˑ".unicodeScalars.contains($0)
                }.map(String.init).joined()
                if x.isEmpty { continue }
                if let last = p.last, ["ⁿ", "ᵐ", "ᵑ"].contains(last.0) { x = p.removeLast().0 + x }
                p.append((x, stress))
            }
            return p.isEmpty ? nil : p
        }
    }

    func uzbek(_ text: String) -> [Piece] {
        let s = text.lowercased().map { "ʻʼ‘’´".contains($0) || $0.unicodeScalars.first?.value == 96 ? "'" : String($0) }
            .joined()
        return Self.uzWords.findall(s).compactMap { word in
            let w = Array(word.map { rules.cyr[String($0)] ?? String($0) }.joined())
            var k = 0, ph = [String]()
            while k < w.count {
                if k + 1 < w.count, let two = rules.uz[String(w[k...k + 1])] {
                    ph.append(two); k += 2
                } else {
                    if let p = rules.uz[String(w[k])] { ph.append(p) }; k += 1
                }
            }
            let last = ph.lastIndex { "aeiouɒ".contains($0) }
            return ph.isEmpty ? nil : .word(ph.enumerated().map { ($1, $0 == last ? 1 : 0) })
        }
    }

    func chinese(_ text: String) -> [Piece] {
        let prefix = ids["zh/a1"] != nil ? "zh/" : ""
        var result = [Piece]()
        // The Arabic bilingual splitter groups adjacent numbers into the English
        // run. Chinese keeps them in the Mandarin run (tinyvoca_text.latin_runs).
        for (i, raw) in Self.chineseLatin.split(text).enumerated() {
            let part = raw.pyStrip
            guard part.unicodeScalars.contains(where: \.pyIsAlnum) else { continue }
            if i % 2 == 1 && ids.keys.contains(where: { $0.hasPrefix("en/") }) {
                for word in ipa(part, "en-us") { result.append(.symbols(expand(word, prefix: "en/"))) }
                continue
            }
            guard let names = ESpeak.tokens(part, voice: "cmn", native: true) else { continue }
            for word in names.split(whereSeparator: { $0.isWhitespace || $0 == "|" }) {
                let units = word.filter { !"',%=".contains($0) }.split(separator: "_").map(String.init)
                var p = [Phone](), onset = [String](), k = 0
                while k < units.count {
                    defer { k += 1 }
                    guard let m = Self.tone.match(units[k]) else { onset.append(units[k]); continue }
                    let tone = ["55": "1", "35": "2", "214": "3", "51": "4", "11": "5"][m.group(2) ?? ""] ?? "5"
                    let key = (onset + [m.group(1) ?? ""]).joined(separator: "_") + "#"
                    onset = []
                    var syl = Self.zh[key]
                    if k + 1 < units.count && ["n", "N"].contains(units[k + 1])
                        && !(units[k + 1] == "n" && k + 2 < units.count && units[k + 2].last?.isNumber == true
                            && syl != nil),
                        let v = Self.zh[key + "_" + units[k + 1]]
                    {
                        syl = v; k += 1
                    }
                    guard let syllable = syl else { continue }
                    let s = syllable.replacingOccurrences(of: "ü", with: "v")
                    let y = [
                        "yi": "i", "yin": "in", "ying": "ing", "yu": "v", "yue": "ve", "yuan": "van", "yun": "vn",
                        "you": "iu", "yong": "iong",
                    ]
                    let w = ["wu": "u", "wei": "ui", "wen": "un", "weng": "ueng"]
                    var ini = "", fin = ""
                    if s.first == "y" {
                        fin = y[s] ?? "i" + s.dropFirst()
                    } else if s.first == "w" {
                        fin = w[s] ?? "u" + s.dropFirst()
                    } else if let split = Self.initial.match(s) {
                        ini = split.group(1) ?? ""; fin = split.group(2) ?? ""
                    }
                    if ["j", "q", "x"].contains(ini) && fin.first == "u" { fin = "v" + fin.dropFirst() }
                    if !ini.isEmpty && ids[prefix + ini] != nil { p.append((prefix + ini, 0)) }
                    if ids[prefix + fin + tone] != nil { p.append((prefix + fin + tone, 0)) }
                }
                if !p.isEmpty { result.append(.symbols(p)) }
            }
        }
        return result
    }

    func pieces(_ text: String) -> [Piece] {
        var out = [Piece]()
        if model.code == "ar" {
            guard model.bilingual && reading.bilingual else { return arabic(text) }
            for (i, t) in Self.latin.split(text).enumerated() where !t.isEmpty {
                if i % 2 == 0 { out += arabic(t); continue }
                let french = ids["œ̃"] != nil && Self.french.search(t) != nil
                var words = ipa(t, french ? "fr" : "en-us")
                if let first = words.first?.first?.0, case .word(let last) = out.last {
                    let w = last.map(\.0)
                    if w == ["l"]
                        || (w.count >= 2 && w.count <= 5 && w.last == "l" && ["a", "i", "e"].contains(w[w.count - 2])
                            && (w.count == 2 || ["ʔ", "w", "b", "f", "k", "l", "ʕ"].contains(w[w.count - 3])))
                    {
                        out.removeLast()
                        let head = w.dropLast().map { ($0, Int64(0)) }
                        words[0] = head + [(Self.sunLatin.contains(first) ? first : "l", 0)] + words[0]
                    }
                }
                out += words.map(Piece.latin)
            }
            return out
        }
        let lang = ["en": "en-us", "es": "es-419", "lg": "sw", "pt-br": "pt-BR"][model.language] ?? model.language
        let s = text.map { c -> String in
            if let v = c.wholeNumberValue, v < 10, "٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹".contains(c) { return String(v) }
            return String(c)
        }.joined()
        for (clause, mark) in Self.clauses(s) {
            if model.code == "uz" {
                out += uzbek(clause)
            } else if model.code == "zh" {
                out += chinese(clause)
            } else {
                out += ipa(clause, lang).map(Piece.word)
            }
            if !mark.isEmpty { out.append(.mark(mark)) }
        }
        return out
    }

    /// tinyvoca_text.clauses. Keep decimal points, times and initials within a
    /// word. A group of marks, even after a space, produces just one pause.
    static func clauses(_ text: String) -> [(text: String, mark: String)] {
        let normalized = spaces.sub(" ", text.precomposedStringWithCanonicalMapping).pyStrip
        let chars = Array(normalized.unicodeScalars)
        var result: [(text: String, mark: String)] = []
        var start = 0, i = 0
        func push(upTo end: Int, mark: String) {
            let part = String(String.UnicodeScalarView(chars[start..<end])).pyStrip(" \"'()[]{}«»“”‘")
            if part.unicodeScalars.contains(where: \.pyIsAlnum) {
                result.append((part, mark == "—" ? "," : mark))
            } else if !result.isEmpty && [".", "?", "!"].contains(mark) {
                result[result.count - 1].mark = mark
            }
        }
        while i < chars.count {
            guard punctuation.contains(chars[i]) else { i += 1; continue }
            let a = i
            while i < chars.count && punctuation.contains(chars[i]) { i += 1 }
            if i == a + 1, ".,:".unicodeScalars.contains(chars[a]), a > 0, i < chars.count,
               chars[a - 1].pyIsAlnum, chars[i].pyIsAlnum { continue }
            let marks = chars[a..<i].map { ascii[String($0)] ?? String($0) }
            push(upTo: a, mark: [".", "?", "!"].first(where: marks.contains) ?? marks[0])
            start = i
        }
        push(upTo: chars.count, mark: "")
        return result
    }

    func say(_ s: String, prefix: String, seen: Set<String> = []) -> [String] {
        func parts(_ word: String) -> [String] { word.split(separator: "+").map { prefix + $0 } }
        if let special = extra[s], parts(special).allSatisfy({ ids[$0] != nil }) { return parts(special) }
        if ids[prefix + s] != nil { return [prefix + s] }
        if s.isEmpty || seen.contains(s) || seen.count >= 8 { return [] }
        let seen = seen.union([s]), options = (rules.near[s] ?? "").split(separator: " ")
        for x in options {
            let translated = parts(String(x))
            if translated.allSatisfy({ ids[$0] != nil }) { return translated }
        }
        let chars = s.decomposedStringWithCanonicalMapping.unicodeScalars
        let plain = chars.filter {
            $0.properties.canonicalCombiningClass.rawValue == 0 && !"ːʲʰˤˠʷ̯ˑ".unicodeScalars.contains($0)
        }.map(String.init).joined()
        if !plain.isEmpty && plain != s {
            let got = say(plain, prefix: prefix, seen: seen)
            if !got.isEmpty { return got }
        }
        for x in options {
            let got = x.split(separator: "+").flatMap { say(String($0), prefix: prefix, seen: seen) }
            if !got.isEmpty { return got }
        }
        guard chars.count > 1 else { return [] }
        let scalars = Array(chars)
        var tail = scalars[...], out = [String]()
        while !tail.isEmpty {
            var n = min(8, tail.count, scalars.count - 1)
            while n > 1 && ids[prefix + String(String.UnicodeScalarView(tail.prefix(n)))] == nil { n -= 1 }
            let x = String(String.UnicodeScalarView(tail.prefix(n)))
            out += say(x, prefix: prefix, seen: seen)
            tail.removeFirst(n)
        }
        return out
    }

    func expand(_ word: [Phone], arabic: Bool = false, prefix: String = "") -> [Phone] {
        var result = [Phone](), i = 0
        let back = arabic && ids["ɑ"] != nil && ids["ħ"] != nil && ids["sˤ"] != nil
        while i < word.count {
            defer { i += 1 }
            var (s, stress) = word[i]
            let next = i + 1 < word.count ? word[i + 1].0 : ""
            if back && ["a", "aː"].contains(s) && ((i > 0 && Self.back.contains(word[i - 1].0)) || emphatic.contains(next))
            {
                s = s == "a" ? "ɑ" : "ɑː"
            }
            if arabic && ids["bː"] != nil && s == next && !vowels.contains(s) {
                let twin = (s == "lˤ" ? "l" : s) + "ː"
                if ids[twin] != nil { result.append((twin, 0)); i += 1; continue }
            }
            for (j, symbol) in say(s, prefix: prefix).enumerated() { result.append((symbol, j == 0 ? stress : 0)) }
        }
        return result
    }

    /// Slice after realization so an unusually long single word can never exceed a model's 512-token window.
    func inputs(_ text: String, ends: Bool) -> [TinyInput] {
        guard let bos = ids["<bos>"], let eos = ids["<eos>"] else { return [] }
        let marks = Set(",.?!;:…，。？！；：".compactMap { ids[String($0)] })
        var all = [TinyInput](), seq = [bos], stresses: [Int64] = [0]
        func append(_ token: Int64, _ stress: Int64 = 0) { seq.append(token); stresses.append(stress) }
        func finish(_ final: Bool) {
            guard seq.count > 1 else { return }
            if !marks.contains(seq.last!) {
                let last = final ? nil : (ids[","] ?? ids["，"])
                append(last ?? ids["."] ?? ids["。"] ?? eos)
            }
            append(eos)
            all.append(TinyInput(ids: seq, stress: stresses))
            seq = [bos]; stresses = [0]
        }
        for piece in pieces(text) {
            let phones: [Phone]
            switch piece {
            case .mark(let mark):
                let fallback = [";", ":"].contains(mark) ? "," : "."
                if let id = [mark, Self.wide[mark], fallback, Self.wide[fallback]].compactMap({ $0.flatMap { ids[$0] } })
                    .first,
                    seq.count > 1 && seq.last != id
                {
                    append(id)
                }
                if seq.count >= 480 { finish(false) }
                continue
            case .word(let w): phones = expand(w, arabic: model.code == "ar")
            case .latin(let w): phones = expand(w)
            case .symbols(let w): phones = w
            }
            if phones.isEmpty { continue }
            if seq.count + phones.count + 1 > 481 { finish(false) }
            if seq.count > 1 && !marks.contains(seq.last!), let space = ids["<sp>"] { append(space) }
            for (x, stress) in phones {
                if seq.count >= 481 { finish(false) }
                if let id = ids[x] { append(id, stress) }
            }
        }
        finish(ends)
        return all
    }
}
