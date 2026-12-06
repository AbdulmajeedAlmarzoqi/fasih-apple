import Foundation
import FasihTextSupport

/// Port of Fasih's `scripts/en_homographs.py` (2.1): English homographs, words spelled alike
/// but read differently (record the record, read and read, a live show and where they live,
/// close the door and close to home).
///
/// RHVoice's English lexicon has one reading per word, sometimes the rarer one (read is "red",
/// live as in "live show", use and close as nouns), so "Read more" was heard "Red more" and a
/// Close button as "close by". Here the words around each homograph decide, with rules about
/// the word before and after (determiners and prepositions point to a noun, to, modals and
/// pronouns to a verb...), and the word is replaced by a lexicon key with the right reading
/// (recordverb, readpast, closeadj), which en_homographs.tsv puts in the English lexicon. Only
/// for the C++ English language (American voices).
///
/// The keys present in the lexicon (`_keys`) are read once from en_homographs.tsv; only those
/// are written. Immutable after loading, so shared between threads.
public final class EnHomographs: Sendable {
    /// `_keys()`.
    public let keys: Set<String>

    /// `resources`: the folder of en_homographs.tsv (no keys, so nothing written, without it).
    public init(resources: URL) {
        var keys = Set<String>()
        if let data = try? Data(contentsOf: resources.appendingPathComponent("en_homographs.tsv")) {
            for line in String(decoding: data, as: UTF8.self).pySplit("\n")
            where !line.pyStrip.isEmpty && !line.pyStartsWith("#") {
                keys.insert(line.pySplit("\t")[0])
            }
        }
        self.keys = keys
    }

    init(keys: Set<String>) { self.keys = keys }

    static func set(_ s: String) -> Set<String> { Set(s.pySplit) }

    static let det = set("the a an this that these those my your his her its our their no every each some any another which whose what either neither")
    static let prep = set("of in on for with by from at about into onto over under through without within between against during after before upon via per among across")
    static let modal = set("will would can could should must may might shall cannot can't won't wouldn't couldn't shouldn't mustn't 'll 'd ll")
    static let doWords = set("do does did don't doesn't didn't not never please let's lets")
    static let subj = set("i you we they")
    static let subj3 = set("he she it who")
    static let perf = set("have has had having 've was were been be being is are am 's")
    static let obj = det.union(set("it them me us him her you all"))
    static let quant = set("many few several all both two three four five six seven eight nine ten most more")
    static let verby = Set(["to"]).union(modal).union(doWords)
    static let liveNext = set("music show shows stream streams streaming broadcast broadcasts performance performances concert concerts event events "
        + "wire coverage version album recording recordings chat update updates demo tv radio feed audience action bait "
        + "ammunition footage blog session sessions translation captions caption preview region regions mode data on")
    static let livePrev = set("go goes went gone going is are was were be been being broadcast broadcasting stream streaming streamed performed "
        + "performing play played playing now still")
    static let closeNext = set("to by friend friends call calls relationship relationships enough attention together family range contact "
        + "relative relatives second look eye behind proximity encounter encounters quarters up")
    static let closePrev = set("very so too quite is are was were be being been get gets got getting stay stayed staying come came coming more most "
        + "really pretty as remain remains a")
    static let metalNext = set("poisoning pipe pipes paint pencil pencils levels level exposure contamination bullet bullets acid free shot weight weights")
    static let bassFish = set("fish fishing boat lake pond")
    static let bassFishPrev = set("sea striped largemouth smallmouth caught catch")
    static let nounVerb = set("record present object project produce permit conduct contract increase decrease import progress rebel subject "
        + "suspect convert conflict contest insult protest refund reject survey upset update extract combat transfer transport perfect console "
        + "compound discount digest convict defect torment segment implant insert recall reset addict ally")
    static let ate = set("separate estimate graduate moderate alternate appropriate associate duplicate approximate advocate delegate")
    static let ateKind: [String: String] = ["separate": "adj", "moderate": "adj", "alternate": "adj", "appropriate": "adj", "approximate": "adj"]

    static let rxToken = re(#"[A-Za-z]+(?:'[A-Za-z]+)?|\s+|[^\sA-Za-z]"#)

    /// `x in s` for an optional word (None is in no set).
    @inline(__always) static func isIn(_ x: String?, _ s: Set<String>) -> Bool { x.map { s.contains($0) } ?? false }

    /// `_decide`: the key for one homograph, or nil. `words`: lowercase words, nil at a boundary.
    static func decide(_ w: String, _ low: String, _ i: Int, _ words: [String?], _ capMid: Bool) -> String? {
        let p1 = i > 0 ? words[i - 1] : nil
        let p2 = i > 1 ? words[i - 2] : nil
        let n1 = i + 1 < words.count ? words[i + 1] : nil
        let nounish = isIn(p1, det) || isIn(p1, prep) || (p1 ?? "").pyEndsWith("'s") || (p1 ?? "").pyIsDigit
        let verbish = isIn(p1, verby) || isIn(p1, subj) || (p1 == nil && isIn(n1, obj))
            || ((p1 == "and" || p1 == "or") && isIn(n1, obj) && !isIn(p2, det))
        let base = low.pyEndsWith("s") && nounVerb.contains(low.py(nil, -1)) ? low.py(nil, -1) : low
        if nounVerb.contains(base) {
            let plural = base != low
            if plural {
                if isIn(p1, subj3) || (isIn(p1, ["also", "often", "always", "never", "usually", "still"]) && isIn(p2, subj3)) {
                    return low + "verb"
                }
                if nounish || isIn(p1, quant) { return low + "noun" }
                return nil
            }
            if nounish { return low + "noun" }
            if verbish || (isIn(p1, ["also", "often", "always", "never", "just", "then", "not"]) && isIn(p2, verby.union(subj))) {
                return low + "verb"
            }
            return nil
        }
        if ate.contains(low) {
            if isIn(p1, verby) || isIn(p1, subj) || (p1 == nil && isIn(n1, obj)) { return low + "verb" }
            if nounish || isIn(p1, ["is", "are", "was", "were", "be", "very", "more", "most", "as"]) || isIn(n1, ["from", "and"]) {
                return low + (ateKind[low] ?? "noun")
            }
            return nil
        }
        if low == "read" {
            var past = (isIn(p1, subj3) && p1 != "who") || isIn(p1, perf) || n1 == "by"
                || (isIn(p1, ["already", "just", "never", "ever", "recently", "once", "also"]) && (isIn(p2, perf) || isIn(p2, subj.union(subj3))))
            if !past && isIn(p1, subj) && isIn(n1, ["it", "that", "this", "the", "a", "an", "about", "yesterday"]) {
                let window = words[min(i + 1, words.count)..<min(i + 6, words.count)]
                past = window.contains { x in isIn(x, ["yesterday", "ago", "last", "once", "already"]) }
            }
            if isIn(p1, verby) { past = false }
            return past ? "readpast" : "readpresent"
        }
        if low == "live" || low == "lives" {
            if low == "lives" {
                return nil                       // the plural noun (l ay v z) and the verb (l ih v z): left to the lexicon
            }
            var adj = isIn(n1, liveNext) || isIn(p1, livePrev) || isIn(p1, det) || isIn(p1, ["go", "went", "goes"])
                || (n1 == nil && isIn(p1, ["go", "went", "goes", "gone", "going", "now"]))
            if isIn(p1, verby) || isIn(p1, subj) || isIn(p1, ["who", "where", "people", "they"]) { adj = false }
            return adj ? "liveadj" : "liveverb"
        }
        if low == "close" {
            if p1 == "the" && n1 == "of" {
                return "closeverb"               // the close of the day: same sound as the verb
            }
            let adj = (isIn(n1, closeNext) || isIn(p1, closePrev)) && !isIn(p1, verby) && !isIn(p1, subj)
            return adj ? "closeadj" : "closeverb"
        }
        if low == "use" {
            var noun = nounish || isIn(p1, ["much", "little", "good", "great", "full", "common", "personal", "commercial", "fair"])
                || isIn(n1, ["of", "case", "cases"])
            if isIn(p1, verby) || isIn(p1, subj) { noun = false }
            return noun ? "usenoun" : "useverb"
        }
        if low == "excuse" || low == "abuse" {
            if nounish || isIn(p1, ["an", "good", "poor", "lame", "child", "drug", "substance", "verbal", "physical"]) {
                return low + "noun"
            }
            if isIn(p1, verby) || isIn(p1, subj) || isIn(n1, ["me", "us", "him", "her", "them", "my", "the", "it", "your", "yourself"]) {
                return low + "verb"
            }
            return nil
        }
        if low == "house" {
            if isIn(p1, verby) || (isIn(p1, subj) && isIn(n1, obj)) || (p1 == nil && isIn(n1, obj) && !isIn(n1, det)) {
                return "houseverb"
            }
            return nil
        }
        if low == "lead" {
            if isIn(n1, metalNext) || (p1 == "of" && isIn(p2, ["made", "full", "traces", "levels", "amounts"])) {
                return "leadmetal"
            }
            return nil
        }
        if low == "wind" || low == "winds" {
            if low == "wind" && (isIn(p1, verby) || isIn(p1, subj) || isIn(n1, ["up", "down", "back", "around", "it", "them", "your", "my", "the"]))
                && !isIn(p1, det) {
                return "windverb"
            }
            if low == "winds" && (isIn(p1, subj3) || isIn(n1, ["up", "down", "around", "its", "his", "her", "through"]))
                && !isIn(p1, det) && !isIn(p1, ["strong", "high", "cold", "trade"]) {
                return "windsverb"
            }
            return nil
        }
        if low == "tear" || low == "tears" {
            let next: Set<String> = ["up", "down", "apart", "off", "open", "it", "them", "the", "through", "into", "out", "away", "my",
                                     "your", "his", "her"]
            if low == "tear" && (isIn(p1, verby) || isIn(p1, subj) || isIn(n1, next)) && !isIn(p1, det) { return "tearverb" }
            if low == "tears" && isIn(p1, subj3) && isIn(n1, next) { return "tearsverb" }
            return nil
        }
        if low == "wound" {
            if (isIn(p1, subj.union(subj3)) || isIn(p1, perf))
                && isIn(n1, ["up", "down", "around", "back", "the", "it", "its", "his", "her", "their", "through", "tightly", "itself"]) {
                return "woundpast"
            }
            return nil
        }
        if low == "bass" {
            if isIn(n1, bassFish) || isIn(p1, bassFishPrev) { return nil }
            return "bassmusic"
        }
        if low == "polish" {
            if capMid || isIn(n1, ["language", "people", "government", "president", "city", "border", "history", "food", "culture",
                                   "translation", "version", "zloty"]) {
                return "polishcountry"
            }
            if isIn(p1, verby) || isIn(p1, subj) || isIn(p1, det) || isIn(p1, ["nail", "shoe", "furniture"]) { return "polishverb" }
            return nil
        }
        if low == "desert" {
            if isIn(p1, verby) || isIn(p1, subj) { return "desertverb" }
            return nil
        }
        return nil
    }

    /// `TARGETS`: the words `_decide` looks at.
    static let targets: Set<String> = nounVerb.union(nounVerb.map { $0 + "s" }).union(ate)
        .union(["read", "live", "close", "use", "excuse", "abuse", "house", "lead", "wind", "winds", "tear", "tears", "wound",
                "bass", "polish", "desert"])
    static let boundaryTokens: Set<String> = [".", "!", "?", ";", ":", ",", "(", ")", "[", "]", "\""]

    /// `disambiguate`.
    public func disambiguate(_ text: String) -> String {
        let toks = Self.rxToken.findall(text)
        // the word sequence, with nil at a sentence or clause boundary
        var words: [String?] = []
        var at: [Int] = []
        for (k, t) in toks.enumerated() {
            if t.unicodeScalars.first?.pyIsAlpha ?? false {
                words.append(t.pyLower)
                at.append(k)
            } else if !t.pyIsSpace && Self.boundaryTokens.contains(t) {
                words.append(nil)
                at.append(-1)
            }
        }
        // nothing to look at: the text as it was (no word is replaced)
        guard words.contains(where: { $0.map { Self.targets.contains($0) } ?? false }) else { return text }
        var out = toks
        for (i, w) in words.enumerated() {
            guard let w, Self.targets.contains(w) else { continue }
            let t = toks[at[i]]
            let sentStart = i == 0 || words[i - 1] == nil
            let capMid = (t.unicodeScalars.first?.properties.isUppercase ?? false) && !sentStart
            if let key = Self.decide(t, w, i, words, capMid), keys.contains(key) {
                out[at[i]] = key
            }
        }
        return out.joined()
    }
}
