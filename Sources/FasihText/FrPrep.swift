import Foundation
import FasihTextSupport

/// Port of Fasih's `scripts/fr_prep.py`: the French front end for the French voice (Elise).
///
/// RHVoice reads one word at a time, so the liaison (les‿amis, c'est‿un, mon‿ami) is written
/// here: the consonant heard at the start of the next word is put before it as ‿z, ‿t, ‿n,
/// ‿r or ‿p, which the French g2p reads as that sound. Common abbreviations are expanded,
/// numbers, times and ordinals read in words.
public enum FrPrep {
    static let liaison = "\u{203F}"
    static let vowelStart = Set("aàâæeéèêëiîïoôöuùûüyœ".unicodeScalars)
    /// Words starting with an aspirated h (no liaison, no elision) and others that refuse liaison.
    static let noLiaisonNext: Set<String> = [
        "haricot", "haricots", "héros", "hache", "haches", "haine", "hasard", "haut", "haute", "hauts", "hautes",
        "honte", "hors", "huit", "huitième", "hibou", "hiboux", "hall", "halte", "hamac", "hameau", "hanche",
        "handicap", "hangar", "hareng", "harpe", "hausse", "hérisson", "hêtre", "hockey", "homard", "hongrois",
        "hollande", "hublot", "huer", "hurler", "hutte", "onze", "onzième", "oui", "ouistiti", "yaourt", "yoga",
        "yacht", "et", "ou", "où",
    ]

    /// word -> liaison consonant, built in the same order as the Python (setdefault keeps the first).
    static let link: [String: String] = {
        var d: [String: String] = [:]
        for w in ("les des ces mes tes ses nos vos leurs aux quels quelles plusieurs certains certaines "
                  + "nous vous ils elles deux trois six dix dans chez sans sous très plus moins gros mauvais "
                  + "quelques autres mêmes").pySplit { d[w] = "z" }
        for w in "un aucun mon ton son on en bien rien bon".pySplit { d[w] = "n" }
        for w in "est sont petit grand tout quand dont vingt cent font vont doit peut fait étaient était".pySplit { d[w] = "t" }
        d["premier"] = "r"; d["dernier"] = "r"; d["trop"] = "p"; d["beaucoup"] = "p"
        for w in ("petits petites grands grandes bons bonnes beaux belles nouveaux nouvelles vieux vieilles anciens "
                  + "anciennes premiers premières derniers dernières différents différentes divers diverses tels telles "
                  + "aucuns mes vos nos ses tes ces leurs aux quels quelles lesquels lesquelles desquels auxquels "
                  + "assez jamais toujours après depuis").pySplit where d[w] == nil { d[w] = "z" }
        for w in "comment fort vont avaient seront serait sont ont".pySplit where d[w] == nil { d[w] = "t" }
        d["ont"] = "t"
        return d
    }()

    static let abbr: [(PyRegex, String)] = [
        (re(#"\bM\.\s"#), "Monsieur "), (re(#"\bMM\.\s"#), "Messieurs "), (re(#"\bMme\b\.?"#), "Madame"),
        (re(#"\bMlle\b\.?"#), "Mademoiselle"), (re(#"\bDr\b\.?"#), "Docteur"), (re(#"\bSt\b\.?"#), "Saint"),
        (re(#"\betc\."#), "et cetera"), (re(#"\bp\.\s?ex\."#), "par exemple"), (re(#"\bn°\s?"#), "numéro "),
        (re(#"(\d)\s?%"#), #"\1 pour cent"#), (re(#"(\d)\s?€"#), #"\1 euros"#), (re(#"(\d)\s?\$"#), #"\1 dollars"#),
    ]
    static let letters = "A-Za-zÀ-ÖØ-öø-ÿŒœ"
    static let rxToken = re("\u{203F}?[" + letters + "]+(?:'[" + letters + "]+)*'?|[^\\s" + letters + "\u{203F}]+|\\s+")

    // MARK: - numbers

    static let units = ["zéro", "un", "deux", "trois", "quatre", "cinq", "six", "sept", "huit", "neuf", "dix", "onze",
                        "douze", "treize", "quatorze", "quinze", "seize"]
    static let tens = [2: "vingt", 3: "trente", 4: "quarante", 5: "cinquante", 6: "soixante"]
    /// Feminine nouns often counted: "vingt et une heures", "une fois".
    static let feminine = Set(("heure heures fois minute minutes seconde secondes semaine semaines année années personne "
                               + "personnes page pages fille filles femme femmes voix chose choses journée journées place places").pySplit)

    static func below100(_ n: Int) -> String {
        if n <= 16 { return units[n] }
        if n < 20 { return "dix-" + units[n - 10] }
        let t = n / 10, u = n % 10
        if let tw = tens[t] { return tw + (u == 0 ? "" : (u == 1 ? " et un" : "-" + units[u])) }
        if t == 7 { return "soixante" + (u == 1 ? " et onze" : "-" + below100(10 + u)) }
        if t == 8 { return "quatre-vingt" + (u == 0 ? "s" : "-" + units[u]) }
        return "quatre-vingt-" + below100(10 + u)
    }

    static func below1000(_ n: Int, plural: Bool = true) -> String {
        let h = n / 100, r = n % 100
        var out: [String] = []
        if h != 0 { out.append(h == 1 ? "cent" : units[h] + " cent" + (r == 0 && plural ? "s" : "")) }
        if r != 0 || h == 0 { out.append(below100(r)) }
        let t = out.joined(separator: " ")
        return (!plural && t.pyEndsWith("vingts")) ? t.py(nil, -1) : t
    }

    /// `number_words`.
    public static func numberWords(_ value: Int) -> String {
        if value == 0 { return "zéro" }
        var n = value
        var parts: [String] = []
        for (div, one, many) in [(1_000_000_000, "un milliard", "milliards"), (1_000_000, "un million", "millions"), (1000, "mille", "mille")] {
            let q = n / div
            n %= div
            if q != 0 { parts.append(q == 1 ? one : below1000(q, plural: false) + " " + many) }
        }
        if n != 0 { parts.append(below1000(n)) }
        return parts.joined(separator: " ")
    }

    static func ordinal(_ n: Int) -> String {
        if n == 1 { return "premier" }
        var w = numberWords(n)
        if w.pyEndsWith("cinq") { return w + "uième" }
        if w.pyEndsWith("neuf") { return w.py(nil, -1) + "vième" }
        if w.pyEndsWith("e") { w = w.py(nil, -1) }
        if w.pyEndsWith("vingts") || w.pyEndsWith("cents") { w = w.py(nil, -1) }
        if w.pyEndsWith(" et un") || w == "un" { return w.py(nil, -2) + "unième" }
        return w + "ième"
    }

    static func digitWords(_ s: String) -> String {
        s.unicodeScalars.map { units[Int($0.properties.numericValue ?? 0)] }.joined(separator: " ")
    }

    /// Python's `int()` of a digit string (any script's decimal digits).
    static func pyInt(_ s: String) -> Int {
        s.unicodeScalars.reduce(0) { $0 * 10 + Int($1.properties.numericValue ?? 0) }
    }

    /// `_decimal`: 3,05 -> trois virgule zéro cinq.
    static func decimal(_ whole: String, _ frac: String) -> String {
        let w = whole.pyLen <= 12 ? numberWords(pyInt(whole)) : digitWords(whole)
        let rest = frac.pyLStrip("0")
        let zeros = frac.pyLen - rest.pyLen
        var parts = Array(repeating: "zéro", count: zeros)
        if !rest.isEmpty { parts.append(rest.pyLen <= 3 ? numberWords(pyInt(rest)) : digitWords(rest)) }
        return w + " virgule " + parts.joined(separator: " ")
    }

    static let rxHours = re(#"\b(\d{1,2})\s?h\s?(\d{2})\b"#)
    static let rxFirst = re(#"\b1(er|re|ère)\b"#)
    static let rxOrdinal = re(#"\b(\d{1,12})(e|ème|eme)\b"#)
    static let rxDecimal = re(#"\b(\d+),(\d+)\b"#)
    static let rxCardinal = re(#"\b(\d+)\b"#)

    static func numbers(_ input: String) -> String {
        var text = rxHours.sub(input) { m in "\(m.group(1)!) heures \(m.group(2)!)" }
        text = rxFirst.sub(text) { m in m.group(1) == "er" ? "premier" : "première" }
        text = rxOrdinal.sub(text) { m in ordinal(pyInt(m.group(1)!)) }
        text = rxDecimal.sub(text) { m in decimal(m.group(1)!, m.group(2)!) }
        let current = text
        let total = current.pyLen
        return rxCardinal.sub(current) { m in
            let n = m.group(1)!
            if n.pyLen > 12 { return digitWords(n) }
            var w = numberWords(pyInt(n))
            let nxt = m.end() < total
                ? (m.after.pyLStrip.pySplit(" ").first ?? "").pyLower.pyStrip(".,;:!?")
                : ""
            if feminine.contains(nxt) && (w == "un" || w.pyEndsWith(" un") || w.pyEndsWith("-un")) { w += "e" }
            return w
        }
    }

    /// `_no_liaison`: aspirated h and other words refusing liaison, plural and feminine forms too.
    static func noLiaison(_ word: String) -> Bool {
        let w = word.pySplit("'")[0]
        if noLiaisonNext.contains(w) { return true }
        for cut in ["s", "x", "es", "e"] where w.pyEndsWith(cut) && noLiaisonNext.contains(w.py(nil, -cut.pyLen)) {
            return true
        }
        return false
    }

    /// `_tail`: c'est -> est, qu'ils -> ils; a liaison prefix already written is ignored.
    static func tail(_ word: String) -> String {
        var w = word
        if w.pyStartsWith(liaison) { w = w.py(2) }
        return w.pyLower.pySplit("'").last!
    }

    static let pronouns: Set<String> = ["il", "ils", "elle", "elles", "on", "en", "y", "je", "nous", "vous"]
    static let rxThousands = re("(?<=\\d)[ \u{00A0}\u{202F}.](?=\\d{3}\\b)")

    /// `prepare`.
    public static func prepare(_ input: String) -> String {
        var text = input.pyReplace("\u{2019}", "'").pyReplace("\u{02BC}", "'")
        for (rx, rep) in abbr { text = rx.sub(rep, text) }
        // numbers with a thousands space or dot (1 000, 1.000) are joined, then read in words
        text = rxThousands.sub("", text)
        text = numbers(text)
        var toks = rxToken.findall(text)
        func first(_ s: String) -> Unicode.Scalar? { s.unicodeScalars.first }
        for i in toks.indices {
            let t = toks[i]
            if !((first(t)?.pyIsAlpha ?? false) || t.pyStartsWith(liaison)) || i + 2 >= toks.count { continue }
            let sep = toks[i + 1], nxt = toks[i + 2]
            let hyphen = sep == "-"
            if !((sep.pyIsSpace && !sep.contains("\n")) || hyphen) || !(first(nxt)?.pyIsAlpha ?? false) { continue }
            let w = tail(t), low = nxt.pyLower
            var c = link[w]
            let wLast = w.py(-1)
            if hyphen {
                // inversion: dit-il, vont-ils, a-t-elle (already written), allons-y, prends-en
                if pronouns.contains(low) && !["je", "nous", "vous"].contains(low) {
                    c = "td".pyContains(wLast) ? "t" : ("sxz".pyContains(wLast) ? "z" : nil)
                } else if w == "vingt" && low == "et" {
                    c = "t"
                } else if ["et", "un", "huit", "onze"].contains(where: { low.pyStartsWith($0) })
                            && ["vingt", "trente", "quarante", "cinquante", "soixante"].contains(w) {
                    c = nil
                } else if !["deux", "trois", "six", "dix", "vingt", "cent"].contains(w) || noLiaison(low) {
                    c = nil
                }
            }
            if w == "vingt" && low == "et" { c = "t" }
            if w == "neuf" && ["heures", "ans", "hommes"].contains(low) {
                toks[i] = t.py(nil, -1) + "ve"  // neuf‿heures: the f itself becomes v
                continue
            }
            guard let cons = c, !(noLiaison(low) && !(w == "vingt" && low == "et")) else { continue }
            let l0 = low.py(at: 0)
            if vowelStart.contains(l0) || (l0 == "h" && low.pyLen > 1) {
                toks[i + 2] = liaison + cons + nxt
            }
        }
        return toks.joined()
    }
}
