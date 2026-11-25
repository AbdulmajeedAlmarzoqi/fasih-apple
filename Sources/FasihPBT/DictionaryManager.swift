import Foundation
import FasihTextSupport

/// PlanetBlindTech's dictionaries as Fasih ships them (pbt/dictionary_manager.py):
///
/// 1. the default dictionary (Default-dic.json): character, diacritic and symbol names,
///    currencies, abbreviations and phrase rules, with Fasih's own adaptations
///    (`_fix_split`, `_fasih_entry`, `_FASIH_WORDS`);
/// 2. emoji and symbol names (emojis.json), replaced through a prefix tree.
///
/// The user dictionary (user-dic.json) is a separate, small object, `UserDictionary`, so
/// the pipeline can swap it at run time without reloading these defaults.
///
/// Immutable after loading, so one instance can be shared between threads. The Python
/// loads these once into module globals (`load_default`); here the folder holding the two
/// files is passed in explicitly.
public final class DictionaryManager: Sendable {
    public static let defaultDictionaryFileName = "Default-dic.json"
    public static let emojisFileName = "emojis.json"

    /// `get_char_names()`
    public let charNames: PBTDict
    /// `get_diacritic_names()`
    public let diacriticNames: PBTDict
    /// `get_symbols()`
    public let symbols: PBTDict
    /// `get_currencies()`
    public let currencies: PBTDict
    /// `get_abbreviations()`
    public let abbreviations: PBTDict
    /// `get_phrase_rules()`
    public let phraseRules: PBTDict
    /// `_emoji_map`: every entry of emojis.json, including symbols that are not emoji.
    public let emojiMap: PBTDict
    /// `_default_compiled_rules`, in the order they are applied (longest entry first).
    public let defaultRules: [CompiledRule]

    /// A replacement Python cannot compile as a template makes `apply_default_rules` raise
    /// for every text (the template is compiled before matching).
    let defaultRulesRaise: Bool
    let emojiTrie: EmojiTrie
    /// The values of the char, diacritic and symbol names (`is_pre_diacritized_spelling`).
    let spellingValues: Set<PyKey>
    /// ArNorm.x_currency's patterns, in its order (longest symbol first).
    let currencyPatterns: [CurrencyPattern]
    /// ArNorm.x_abbrev's patterns, in its order (longest abbreviation first).
    let abbreviationPatterns: [AbbreviationPattern]

    struct CurrencyPattern: @unchecked Sendable {
        let name: String
        let after: PyRegex
        let before: PyRegex?
    }

    struct AbbreviationPattern: @unchecked Sendable {
        let regex: PyRegex
        let template: PyTemplate
    }

    /// Loads Default-dic.json and emojis.json from `resourcesDirectory`
    /// (`load_default`). A missing or unreadable file leaves its part empty, as in Python.
    public convenience init(resourcesDirectory: URL) {
        self.init(defaultDictionary: resourcesDirectory.appendingPathComponent(Self.defaultDictionaryFileName),
                  emojis: resourcesDirectory.appendingPathComponent(Self.emojisFileName))
    }

    /// Loads the two files from explicit locations (nil: absent).
    public init(defaultDictionary: URL?, emojis: URL?) {
        let d = DictionaryManager.loadDefaultDictionary(defaultDictionary)
        charNames = d.charNames
        diacriticNames = d.diacriticNames
        symbols = d.symbols
        currencies = d.currencies
        abbreviations = d.abbreviations
        phraseRules = d.phraseRules
        defaultRules = d.rules
        defaultRulesRaise = d.rules.contains { if case .failure = $0.template { return true }; return false }

        let e = DictionaryManager.loadEmojis(emojis)
        emojiMap = e.map
        emojiTrie = e.trie

        var values = Set<PyKey>()
        for v in d.charNames.values { values.insert(PyKey(v)) }
        for v in d.diacriticNames.values { values.insert(PyKey(v)) }
        for v in d.symbols.values { values.insert(PyKey(v)) }
        spellingValues = values

        // sorted(currencies.keys(), key=len, reverse=True): stable
        currencyPatterns = DictionaryManager.longestFirst(d.currencies.items.map(\.key)).map { sym in
            let esym = pyEscape(sym)
            let before = ["$", "\u{00A3}", "\u{20AC}", "\u{00A5}"].contains { $0.pyEquals(sym) }
            return CurrencyPattern(name: d.currencies[sym]!,
                                   after: pyRe("(\\d+(?:\\.\\d+)?)\\s*" + esym),
                                   before: before ? pyRe(esym + "\\s*(\\d+(?:\\.\\d+)?)") : nil)
        }
        // sorted(abbrevs.items(), key=lambda kv: -len(kv[0])): stable
        let arLetterClass = PBTStrings.abbrevLetter
        abbreviationPatterns = DictionaryManager.longestFirst(d.abbreviations.items.map(\.key)).map { ab in
            AbbreviationPattern(regex: pyRe("(?<!" + arLetterClass + ")" + pyEscape(ab) + "(?!" + arLetterClass + ")"),
                                template: PyTemplate(d.abbreviations[ab]!))
        }
    }

    /// Keys by decreasing length in code points, ties in their order (Python's stable sort).
    static func longestFirst(_ keys: [String]) -> [String] {
        keys.enumerated().sorted { a, b in
            let la = a.element.pyLen, lb = b.element.pyLen
            return la != lb ? la > lb : a.offset < b.offset
        }.map(\.element)
    }

    // MARK: - loading (load_default)

    struct DefaultData {
        var charNames = PBTDict()
        var diacriticNames = PBTDict()
        var symbols = PBTDict()
        var currencies = PBTDict()
        var abbreviations = PBTDict()
        var phraseRules = PBTDict()
        var rules: [CompiledRule] = []
    }

    /// `_SKIP_CP`: أما / إما: Rawi chooses correctly; the PBT entry dropped the hamza
    static let skipCP = Set(PBTStrings.skipCP.map(PyKey.init))

    /// Default-dic.json, as `load_default` reads it: a list of {cp, tts, type} (the shipped
    /// format), or a dict of tables. Python's exceptions stop the loading where they happen
    /// (the tables filled so far stay, the rules are not compiled).
    static func loadDefaultDictionary(_ url: URL?) -> DefaultData {
        var d = DefaultData()
        guard let url, FileManager.default.fileExists(atPath: url.path) else { return d }
        guard let data = try? PyJSON.parse(contentsOf: url) else { return d }
        var rulesToCompile: [(String, String)] = []
        switch data {
        case .array(let items):
            for item in items {
                guard case .object = item else { return d }  // item.get raises
                let cpV = item.get("cp") ?? .string("")
                let ttsV = item.get("tts") ?? .string("")
                let typeStr = (item.get("type") ?? .string("char")).string ?? ""
                if !cpV.truthy || !ttsV.truthy { continue }
                guard let cp = cpV.string, let tts0 = ttsV.string else {
                    // Python raises on a non-string phrase entry; it would store a non-string
                    // name for the other types, which cannot be represented: skipped.
                    if typeStr == "phrase" || typeStr == "word" { return d }
                    continue
                }
                switch typeStr {
                case "phrase", "word":
                    if skipCP.contains(PyKey(cp)) { continue }
                    var tts = fixSplit(cp, tts0)
                    guard let t = fasihEntry(cp, tts) else { continue }
                    tts = t
                    d.phraseRules[cp] = tts
                    let cleanCp = String(scalars: cp.unicodeScalars.filter { !isFlexMark($0) }).pyStripped
                    if cleanCp.unicodeScalars.count > 1 && !cp.pyEquals(tts) {
                        rulesToCompile.append((cp, tts))
                    }
                case "abbreviation": d.abbreviations[cp] = tts0
                case "currency": d.currencies[cp] = tts0
                case "symbol": d.symbols[cp] = tts0
                case "diacritic": d.diacriticNames[cp] = tts0
                default: d.charNames[cp] = tts0
                }
            }
        case .object:
            func table(_ key: String) -> PBTDict {
                var t = PBTDict()
                for (k, v) in (data.get(key) ?? .null).dictItems {
                    if let s = v.string { t[k] = s }
                }
                return t
            }
            d.charNames = table("char_names")
            d.diacriticNames = table("diacritic_names")
            d.symbols = table("symbols")
            d.currencies = table("currencies")
            d.abbreviations = table("abbreviations")
            d.phraseRules = table("phrase_rules")
            for (k, v) in d.phraseRules {
                let cleanK = String(scalars: k.unicodeScalars.filter { !isFlexMark($0) }).pyStrip
                if cleanK.pyLen > 1 && !k.pyEquals(v) {
                    rulesToCompile.append((k, v))
                }
            }
        default:
            break
        }

        // Fasih additions: words the diacritizer gets wrong at the edge of a phrase
        for (cp, tts) in PBTStrings.fasihWords {
            d.phraseRules[cp] = tts
            rulesToCompile.append((cp, tts))
        }
        // rules_to_compile.sort(key=lambda x: len(x[0].strip()), reverse=True): stable
        let sorted = rulesToCompile.enumerated()
            .map { (len: $0.element.0.pyStripped.unicodeScalars.count, index: $0.offset, rule: $0.element) }
            .sorted { a, b in a.len != b.len ? a.len > b.len : a.index < b.index }
        var rules: [CompiledRule] = []
        rules.reserveCapacity(sorted.count)
        for (_, _, (cp, tts)) in sorted {
            if let pat = FlexibleRegex.build(cp) {
                rules.append(CompiledRule(original: cp, replacement: tts, pattern: pat, asTemplate: true))
            }
        }
        d.rules = rules
        return d
    }

    /// `_fix_split`: PBT's engine needed some single words split with spaces ("الْسِّ عْر") to
    /// get the stress right. Fasih's language handles stress itself, and a split breaks the
    /// word, so join the pieces again, keeping real word boundaries (before the article ال,
    /// or Latin).
    public static func fixSplit(_ cp: String, _ tts: String) -> String {
        if cp.pyStrippedContainsSpace || !tts.pyStrippedContainsSpace {
            return tts
        }
        // re.fullmatch(r"[\u0621-\u064A\u064B-\u0652\u0670]{3,}", cp.strip())
        let c = cp.pyStripped.unicodeScalars
        let plainArabic = c.count >= 3 && c.allSatisfy {
            ($0.value >= 0x0621 && $0.value <= 0x064A) || ($0.value >= 0x064B && $0.value <= 0x0652) || $0.value == 0x0670
        }
        if !plainArabic {
            return tts  // only plain Arabic words; letter/symbol names stay as they are
        }
        let parts = tts.pySplitSpace
        var out = parts[0]
        for piece in parts.dropFirst() {
            // bare = re.sub(r"[\u064B-\u0652\u0670]", "", piece)
            let bare = String(scalars: piece.unicodeScalars.filter {
                !(($0.value >= 0x064B && $0.value <= 0x0652) || $0.value == 0x0670)
            })
            let latinFirst = bare.unicodeScalars.first.map { $0.isASCII && $0.properties.isAlphabetic } ?? false
            if bare.pyStartsWith("\u{0627}\u{0644}") || bare.pyStartsWith("\u{0671}\u{0644}") || latinFirst || bare.isEmpty {
                out += " " + piece
            } else {
                out += piece
            }
        }
        return out
    }

    static let lastMarksRx = PyRegex("[\\u064B-\\u0650\\u0652]+(?=\\u0651?[^\\u0621-\\u064A\\u064B-\\u0652]*$)")
    static let afterShaddaRx = PyRegex("(\\u0651)[\\u064B-\\u0650\\u0652]+(?=[^\\u0621-\\u064A\\u064B-\\u0652]*$)")

    /// `_fasih_entry`: adapt a PlanetBlindTech entry to Fasih, whose diacritizer reads the
    /// sentence as a whole. nil: the entry is dropped.
    /// - Half-vowelled entries (hints for PBT's diacritizer) are dropped: Rawi does better,
    ///   and the few marks they carried blocked it (الإسلامِية was read without its ة before
    ///   a comma).
    /// - Single Arabic words lose the marks on their last letter, so the case ending comes
    ///   from the sentence (قبل was always قَبْلْ, even in قَبْلَ أَنْ).
    public static func fasihEntry(_ cp: String, _ tts: String) -> String? {
        var letters = 0
        var marks = 0
        var latin = false
        for c in tts.unicodeScalars {
            if c.value >= 0x0621 && c.value <= 0x064A { letters += 1 }
            if (c.value >= 0x064B && c.value <= 0x0652) || c.value == 0x0670 { marks += 1 }
            if c.isASCII && c.properties.isAlphabetic { latin = true }
        }
        guard letters > 0 && !latin else { return tts }
        if Double(marks) < 0.5 * Double(letters) {
            return nil
        }
        let cpS = cp.pyStripped
        let single = !cpS.pyStrippedContainsSpace && !tts.pyStrippedContainsSpace
        // re.fullmatch(r"[\u0621-\u064A\u064B-\u0652\u0670\u0640]+", cp.strip())
        if single && !cpS.isEmpty && cpS.unicodeScalars.allSatisfy({
            ($0.value >= 0x0621 && $0.value <= 0x0652) || $0.value == 0x0670 || $0.value == 0x0640
        }) {
            // A single ordinary Arabic word is better read from the sentence: measured on 1,200
            // human-vowelled sentences, these entries made 67 words wrong and 12 right
            // (سجل، فعل، علم، حدث، قبل، تعالى...). Names and phrases are kept.
            return nil
        }
        var out = tts
        if single {
            out = lastMarksRx.sub("", out)
            out = afterShaddaRx.sub("\\1", out)
        }
        return out
    }

    // MARK: - emojis

    /// emojis.json, as `load_default` reads it (a list of {cp, tts}, or a dict).
    static func loadEmojis(_ url: URL?) -> (map: PBTDict, trie: EmojiTrie) {
        var map = PBTDict()
        var trie = EmojiTrie()
        guard let url, FileManager.default.fileExists(atPath: url.path),
              let data = try? PyJSON.parse(contentsOf: url) else { return (map, trie) }
        switch data {
        case .array(let items):
            for item in items {
                guard case .object = item else { return (map, trie) }  // item.get raises
                let cpV = item.get("cp") ?? .string("")
                let ttsV = item.get("tts") ?? .string("")
                guard cpV.truthy && ttsV.truthy else { continue }
                guard let cp = cpV.string, let tts = ttsV.string else { return (map, trie) }
                map[cp] = tts
                if isGenuineEmojiOrFlag(cp) {
                    trie.insert(cp, tts)
                }
            }
        case .object:
            for (cp, v) in data.dictItems {
                guard let tts = v.string else { continue }
                map[cp] = tts
                if !cp.isEmpty && !tts.isEmpty && isGenuineEmojiOrFlag(cp) {
                    trie.insert(cp, tts)
                }
            }
        default:
            break
        }
        return (map, trie)
    }

    /// `is_genuine_emoji_or_flag(cp)`
    public static func isGenuineEmojiOrFlag(_ cp: String) -> Bool {
        if cp.isEmpty { return false }
        for ch in cp.unicodeScalars {
            let code = ch.value
            if 0x1F1E6 <= code && code <= 0x1F1FF { return true }
            if code == 0x1F3F4 || code == 0x1F3F3 { return true }
            if (0x1F300 <= code && code <= 0x1FAFF) || (0x1F000 <= code && code <= 0x1F2FF)
                || (0x2600 <= code && code <= 0x27BF)
                || [0x231A, 0x231B, 0x2B50, 0x2B55, 0x203C, 0x2049, 0x2122, 0x2139, 0x2934, 0x2935, 0x3030, 0x303D, 0x3297, 0x3299].contains(code)
                || (0x23E9 <= code && code <= 0x23FA) {
                return true
            }
        }
        return false
    }

    // MARK: - API (the module's functions)

    /// `get_emoji_or_symbol_name(token)`
    public func getEmojiOrSymbolName(_ token: String) -> String? {
        if token.isEmpty { return nil }
        if let v = emojiMap[token] { return v }
        if let v = symbols[token] { return v }
        return nil
    }

    /// `replace_emojis(text)`
    public func replaceEmojis(_ text: String) -> String {
        if text.isEmpty { return text }
        return emojiTrie.replaceAll(text)
    }

    /// `apply_default_rules(text)`. Where the Python raises (only with a replacement that is
    /// not a valid template, never with the shipped data), the text comes back unchanged,
    /// as the pipeline's `_step` does.
    public func applyDefaultRules(_ text: String) -> String {
        if text.isEmpty || text.pyIsBlank { return text }
        if defaultRulesRaise { return text }
        var res = text
        var present = scalarSet(res)
        for rule in defaultRules where rule.pattern.mayMatch(present) {
            let (out, n) = rule.pattern.regex.subn(res) { rule.template.expand($0) }
            if n > 0 {
                res = out
                present.formUnion(rule.addedScalars)
            }
        }
        return res
    }

    /// Compiles every default rule now (they are otherwise compiled on first use), for a
    /// background preload. Results never depend on it.
    public func compileAllRules() {
        for rule in defaultRules { _ = rule.pattern.regex }
    }

    /// True when `text` is exactly one of the char, diacritic or symbol names
    /// (`text in char_names.values()` ...), for `is_pre_diacritized_spelling`.
    func isSpellingValue(_ text: String) -> Bool { spellingValues.contains(PyKey(text)) }
}

// MARK: - EmojiTrie

/// `EmojiTrie`: a prefix tree of emoji sequences (code points), longest match first.
struct EmojiTrie: Sendable {
    /// (node << 32 | scalar) -> child node
    private var edges: [UInt64: Int32] = [:]
    /// node -> replacement (`TrieNode.replacement`)
    private var replacement: [String?] = [nil]
    /// The scalars that start an entry: a text with none of them is returned as is.
    private var firstScalars = Set<UInt32>()

    @inline(__always)
    private func child(_ node: Int32, _ c: UInt32) -> Int32? { edges[UInt64(UInt32(bitPattern: node)) << 32 | UInt64(c)] }

    /// `insert(emoji, name)`
    mutating func insert(_ emoji: String, _ name: String) {
        if emoji.isEmpty || name.isEmpty { return }
        var node: Int32 = 0
        var first = true
        for u in emoji.unicodeScalars {
            if first { firstScalars.insert(u.value); first = false }
            if let n = child(node, u.value) {
                node = n
            } else {
                let n = Int32(replacement.count)
                replacement.append(nil)
                edges[UInt64(UInt32(bitPattern: node)) << 32 | UInt64(u.value)] = n
                node = n
            }
        }
        replacement[Int(node)] = name
    }

    /// `replace_all(text)`
    func replaceAll(_ text: String) -> String {
        if text.isEmpty { return text }
        let t = Array(text.unicodeScalars)
        // Without a possible match the Python rebuilds the same text character by character.
        guard t.contains(where: { firstScalars.contains($0.value) }) else { return text }
        let n = t.count
        var result = String.UnicodeScalarView()
        var lastIsSpace = false  // result[-1].endswith(" ") (every piece is non-empty)
        var i = 0
        while i < n {
            var node: Int32 = 0
            var matchLen = 0
            var matchRepl: String?
            var j = i
            while j < n {
                guard let next = child(node, t[j].value) else { break }
                node = next
                j += 1
                if let r = replacement[Int(node)] {
                    matchLen = j - i
                    matchRepl = r
                }
            }
            if let repl = matchRepl {
                if !result.isEmpty && !lastIsSpace {
                    result.append(" ")
                }
                result.append(contentsOf: repl.unicodeScalars)
                lastIsSpace = repl.unicodeScalars.last == " "
                // j is where the walk stopped, which may be past the match (Python's quirk)
                if j < n && t[j] != " " {
                    result.append(" ")
                    lastIsSpace = true
                }
                i += matchLen
            } else {
                result.append(t[i])
                lastIsSpace = t[i] == " "
                i += 1
            }
        }
        return String(result)
    }
}
