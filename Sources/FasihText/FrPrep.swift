import FasihClarity
import Foundation
import os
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

    /// Python's `divmod` (floor division): a Roman numeral such as VVVVVX is negative (-15),
    /// and the Python reads it without failing.
    static func pyDivmod(_ a: Int, _ b: Int) -> (Int, Int) {
        var q = a / b, r = a % b
        if r != 0 && ((r < 0) != (b < 0)) { q -= 1; r += b }
        return (q, r)
    }

    static func below1000(_ n: Int, plural: Bool = true) -> String {
        let (h, r) = pyDivmod(n, 100)
        var out: [String] = []
        // (h is -1 for a negative number: _U[-1], as in Python)
        if h != 0 { out.append(h == 1 ? "cent" : units[h < 0 ? units.count + h : h] + " cent" + (r == 0 && plural ? "s" : "")) }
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
            let q: Int
            (q, n) = pyDivmod(n, div)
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

    // MARK: - letters, acronyms, symbols (2.1)

    /// `LETTERS`: the French RHVoice language has no names for letters in character mode (it
    /// says « caractère soixante-cinq »), so letters are named here and spoken as words.
    public static let letterNames: [String: String] = [
        "a": "a", "b": "bé", "c": "cé", "d": "dé", "e": "eu", "f": "effe", "g": "gé", "h": "ache", "i": "i",
        "j": "ji", "k": "ka", "l": "elle", "m": "emme", "n": "enne", "o": "o", "p": "pé", "q": "ku", "r": "erre",
        "s": "esse", "t": "té", "u": "u", "v": "vé", "w": "double vé", "x": "ixe", "y": "i grec", "z": "zède",
        "é": "e accent aigu", "è": "e accent grave", "ê": "e accent circonflexe", "ë": "e tréma",
        "à": "a accent grave", "â": "a accent circonflexe", "î": "i accent circonflexe", "ï": "i tréma",
        "ô": "o accent circonflexe", "ù": "u accent grave", "û": "u accent circonflexe", "ü": "u tréma",
        "ÿ": "i grec tréma", "ç": "cé cédille", "œ": "o e collés", "æ": "a e collés",
    ]
    /// `WORD_ACRONYMS`: acronyms said as words, not spelled.
    static let wordAcronyms: Set<String> = ["UNESCO", "OTAN", "ONU", "SIDA", "OVNI", "CAF", "SMIC", "ZUP", "COVID", "NASA",
                                            "LASER", "RADAR"]

    /// `letter_name`: one character -> its French name, or nil (digits and symbols are left to
    /// the engine).
    public static func letterName(_ ch: String) -> String? { letterNames[ch.pyLower] }

    /// `spell`.
    static func spell(_ word: String) -> String {
        word.unicodeScalars.map { c in letterNames[String(c).pyLower] ?? String(c) }.joined(separator: " ")
    }

    static let romanValues: [Unicode.Scalar: Int] = ["I": 1, "V": 5, "X": 10, "L": 50, "C": 100, "D": 500, "M": 1000]

    /// `_roman`.
    static func roman(_ s: String) -> Int {
        var total = 0, prev = 0
        for c in s.unicodeScalars.reversed() {
            let v = romanValues[c]!
            total = v < prev ? total - v : total + v
            prev = max(prev, v)
        }
        return total
    }

    static let symbolNames: [String: String] = [
        ".": "point", "/": "barre oblique", "\\": "barre oblique inversée", "-": "tiret", "_": "tiret bas",
        ":": "deux-points", "?": "point d'interrogation", "=": "égal", "&": "et", "#": "dièse", "@": "arobase",
        "~": "tilde", "%": "pour cent", "+": "plus",
    ]
    /// `UNITS`, in the Python dict's order (the order of the alternatives built from it).
    static let unitList: [(String, String)] = [
        ("km", "kilomètres"), ("kg", "kilos"), ("g", "grammes"), ("mg", "milligrammes"), ("cm", "centimètres"),
        ("mm", "millimètres"), ("m", "mètres"), ("km/h", "kilomètres heure"), ("l", "litres"), ("ml", "millilitres"),
        ("ko", "kilo-octets"), ("mo", "méga-octets"), ("go", "giga-octets"), ("to", "téra-octets"), ("°c", "degrés"),
        ("°", "degrés"), ("ghz", "gigahertz"), ("mhz", "mégahertz"), ("hz", "hertz"), ("ms", "millisecondes"),
    ]
    static let unitNames: [String: String] = Dictionary(uniqueKeysWithValues: unitList)
    static let keyNames: [String: String] = [
        "ctrl": "Contrôle", "alt": "Alt", "maj": "Majuscule", "shift": "Majuscule", "suppr": "Supprimer",
        "del": "Supprimer", "échap": "Échap", "esc": "Échap", "entrée": "Entrée", "enter": "Entrée", "tab": "Tab",
        "inser": "Insérer", "win": "Windows", "nvda": "N V D A",
    ]

    static let rxScheme = re("(https?|ftp)://", .ignoreCase)
    static let rxAddressSplit = re(#"([./\\\-_:?=&#~%+@])"#)
    static let rxFrenchVowel = re("[aeiouyéèê]")

    /// `_address`: a web or e-mail address read piece by piece.
    static func address(_ input: String) -> String {
        var s = input
        var out: [String] = []
        if let m = rxScheme.match(s) {
            out.append(spell(m.group(1)!) + " deux-points barre oblique barre oblique")
            s = m.after
        }
        for piece in rxAddressSplit.split(s) where !piece.isEmpty {
            if let name = symbolNames[piece] { out.append(name) }
            else if piece.pyLower == "www" { out.append("trois double vé") }
            else if piece.pyLen <= 3 && piece.pyIsAlpha && rxFrenchVowel.search(piece.pyLower) == nil { out.append(spell(piece)) }
            else { out.append(piece) }
        }
        return out.joined(separator: " ")
    }

    /// `LOANWORDS`: hyphenated or spaced spellings of words the French lexicon knows in one
    /// piece (2.1: the loanwords themselves, Windows, Google, YouTube..., are in the lexicon
    /// with their French pronunciation).
    static let loanwords: [String: String] = ["week-end": "weekend", "week-ends": "weekends", "e-mail": "email",
                                              "e-mails": "emails", "Wi-Fi": "wifi", "wi-fi": "wifi", "Wifi": "wifi",
                                              "WiFi": "wifi"]
    /// Longest first, ties in the dict's order (Python's stable `sorted(..., key=len, reverse=True)`).
    static let rxLoanwords = re(#"(?<![\w-])(week\-ends|week\-end|e\-mails|e\-mail|Wi\-Fi|wi\-fi|Wifi|WiFi)(?![\w-])"#)
    static let rxURL = re(#"(?:(?:https?|ftp)://|www\.)[^\s<>\"]+[^\s<>\".,;:!?)]"#, .ignoreCase)
    static let rxEmail = re(#"\b[\w.+-]+@[\w-]+(?:\.[\w-]+)+\b"#)
    static let rxKeys = re(#"\b(?:[A-Za-zé]+\d*\s*\+\s*)+[A-Za-z0-9]+\b"#)
    static let rxPlusSplit = re(#"\s*\+\s*"#)
    static let rxRomanOrdinal = re(#"\b([IVXLC]{2,6}|[IVX])(e|ème)\b"#)
    static let rxRegnalFirst = re(#"\b(Louis|Henri|Charles|François|Napoléon|Philippe|Jean|Pie|Benoît|Léon|Grégoire|Paul|Jean-Paul|Elizabeth|Élisabeth)\s+(I)\b"#)
    static let rxRegnal = re(#"\b([A-ZÉ][a-zéèêëàâîïôûç-]+)\s+([IVXLC]{2,6}|[VX])\b"#)
    /// `(\d)\s?(km/h|°C|°|<alphabetic units, longest first>)(?![\w/])`.
    static let rxUnit: PyRegex = {
        let alpha = unitList.map(\.0).filter { ($0.unicodeScalars.first?.pyIsAlpha ?? false) && !$0.contains("/") }
        let sorted = alpha.enumerated().sorted { a, b in
            a.element.pyLen != b.element.pyLen ? a.element.pyLen > b.element.pyLen : a.offset < b.offset
        }.map(\.element)
        return re(#"(\d)\s?(km/h|°C|°|"# + sorted.joined(separator: "|") + #")(?![\w/])"#, .ignoreCase)
    }()
    static let months = "janvier février mars avril mai juin juillet août septembre octobre novembre décembre".pySplit
    static let rxSlashDate = re(#"\b(\d{1,2})/(\d{1,2})/(\d{4})\b"#)
    static let rxIsoDate = re(#"\b(\d{4})-(\d{1,2})-(\d{1,2})\b"#)
    static let rxAcronym = re(#"\b[A-Z]{2,5}\b"#)
    static let rxAmpersand = re(#"(?<=\w)\s*&\s*(?=\w)"#)

    /// `_symbols`: loanwords, web and e-mail addresses, keyboard shortcuts, Roman numerals
    /// (XXIe siècle, Louis XIV, chapitre III), units, dates and acronyms.
    static func symbols(_ input: String) -> String? {
        var failed = false
        var text = rxLoanwords.sub(input) { loanwords[$0.group(1)!]! }
        text = rxURL.sub(text) { address($0.value) }
        text = rxEmail.sub(text) { address($0.value) }
        text = rxKeys.sub(text) { m in
            rxPlusSplit.split(m.value).map { keyNames[$0.pyLower] ?? $0 }.joined(separator: " ")
        }
        // siècles and rois : XXIe siècle, Louis XIV, chapitre III
        text = rxRomanOrdinal.sub(text) { ordinal(roman($0.group(1)!)) }
        text = rxRegnalFirst.sub(text) { $0.group(1)! + " premier" }
        text = rxRegnal.sub(text) { $0.group(1)! + " " + numberWords(roman($0.group(2)!)) }
        text = rxUnit.sub(text) { m in
            // a unit matched without regard to case whose lowercase is no key (mſ: ſ matches s) raises KeyError
            guard var u = unitNames[m.group(2)!.pyLower] else { failed = true; return m.value }
            if ["1", "un"].contains(m.group(1)!) { u = u.pyEndsWith("s") ? u.py(nil, -1) : u }
            return m.group(1)! + " " + u
        }
        if failed { return nil }
        // dates : 04/12/2026 -> 4 décembre 2026
        func date(_ dd: String, _ mm: String, _ y: String, whole: String) -> String {
            let d = pyInt(dd), mo = pyInt(mm)
            if !(1...12).contains(mo) || !(1...31).contains(d) { return whole }
            if d > ArabicTextNormalizer.daysInMonth(pyInt(y), mo) { return whole }  // 2.2: 31/02/2026 n'est pas une date
            return (d == 1 ? "1er" : String(d)) + " " + months[mo - 1] + " " + y
        }
        text = rxSlashDate.sub(text) { m in date(m.group(1)!, m.group(2)!, m.group(3)!, whole: m.value) }
        // ISO dates: the same reading, with the fields given in day, month, year order (2.2: through a match of
        // "d/m/y", so a date that does not exist comes back as that, 2026-02-31 as 31/02/2026)
        text = rxIsoDate.sub(text) { m in
            date(m.group(3)!, m.group(2)!, m.group(1)!, whole: m.group(3)! + "/" + m.group(2)! + "/" + m.group(1)!)
        }
        // sigles : PDF, SNCF, USB épelés avec les noms des lettres
        text = rxAcronym.sub(text) { m in
            wordAcronyms.contains(m.value) || m.value == "XXI" ? m.value : spell(m.value)
        }
        text = rxAmpersand.sub(" et ", text)
        return text
    }

    // MARK: - homographs (2.1)

    // Words spelled alike, read differently: « les poules du couvent couvent », « ils président le comité », « nous
    // portions », « six livres » / « j'en ai six », « ils sont tous là », « à l'est », « en plus ». The words around
    // decide, and the word is replaced by a key of the French lexicon with the right reading (tools/lexicons/fr_extra.tsv
    // and build_fr_lexicon.py): présidentvb (the verb, ent silent), portionsvb (t, not s), sixc (si), touspron (tous with
    // its s), plusfin (plus with its s), estpoint (the east).
    // 2.2: only words the lexicon has a verb key for (convergentvb, mentionsvb, intentionsvb, exceptionsvb, éditionsvb do
    // not exist: "nous mentions" was read with an invented "v b")
    static let entVerbs = Set(("président content différent excellent précédent violent parent couvent résident ferment influent excédent "
        + "émergent affluent divergent adhérent référent confluent négligent expédient somnolent").pySplit)
    static let tionsVerbs = Set(("relations actions formations stations options notions directions infections promotions portions "
        + "exécutions auditions inventions injections affections objections contractions rations interceptions potions sécrétions exemptions "
        + "assertions adoptions acceptions prospections translations détections désertions").pySplit)
    static let subjPlural: Set<String> = ["ils", "elles", "qui", "ne", "n'", "se", "s'", "y"]
    static let objPronouns: Set<String> = ["le", "la", "les", "l'", "leur", "lui", "me", "m'", "te", "t'", "nous", "vous", "en"]
    static let determiners = Set(("le la les l' un une des du de d' ce cet cette ces mon ton son ma ta sa mes tes ses notre votre nos vos leur leurs "
        + "quelques plusieurs chaque aucun aucune").pySplit)
    static let determinersNotPronouns = determiners.subtracting(objPronouns)
    static let numSilent: [String: String] = ["six": "sixc", "dix": "dixc", "huit": "huitc"]
    static let consonants = Set("bcdfgjklmnpqrstvwxzç".unicodeScalars)
    static let boundaryChars = Set(".!?;:,()«»\"–—".unicodeScalars)

    /// `_homographs`.
    static func homographs(_ input: [String]) -> [String] {
        var toks = input
        // (token index, lowercase word), or nil at a boundary
        var words: [(Int, String)?] = []
        for (k, t) in toks.enumerated() {
            if (t.unicodeScalars.first?.pyIsAlpha ?? false) || t.pyStartsWith(liaison) {
                words.append((k, t.pyLower))
            } else if !t.pyIsSpace && t.unicodeScalars.contains(where: { boundaryChars.contains($0) }) {
                words.append(nil)
            }
        }
        func endsWithTheyElided(_ s: String?) -> Bool { guard let s else { return false }; return s.pyEndsWith("'ils") || s.pyEndsWith("'elles") }
        for (i, entry) in words.enumerated() {
            guard let (k, w) = entry else { continue }
            let p1 = i > 0 ? words[i - 1]?.1 : nil
            let p2 = i > 1 ? words[i - 2]?.1 : nil
            let n1 = i + 1 < words.count ? words[i + 1]?.1 : nil
            let tail = w.pySplit("'").last!
            func isIn(_ x: String?, _ set: Set<String>) -> Bool { x.map { set.contains($0) } ?? false }
            if entVerbs.contains(tail) {
                let p1Last = (p1 ?? "").py(-1)
                let subj = isIn(p1, subjPlural) || endsWithTheyElided(p1) || p1 == tail
                    || ((p1Last == "s" || p1Last == "x") && !isIn(p1, determiners) && isIn(p2, determiners))
                    || (isIn(p1, objPronouns) && (isIn(p2, subjPlural) || endsWithTheyElided(p2)))
                if subj && !isIn(p1, determinersNotPronouns) {
                    toks[k] = toks[k] + "vb"
                }
            } else if tionsVerbs.contains(tail) && (p1 == "nous" || p1 == "\u{203F}znous") {
                toks[k] = toks[k] + "vb"
            } else if let silent = numSilent[tail], let n1, let n1First = n1.unicodeScalars.first, consonants.contains(n1First),
                      !["cents", "mille", "millions", "milliards"].contains(n1), !n1.pyStartsWith(liaison),
                      k + 2 < toks.count, toks[k + 1] == " " {
                toks[k] = silent          // six livres (si), dix jours (di), huit personnes (ɥi)
            } else if tail == "tous" {
                var pron: Bool
                if n1 == nil || ["les", "ces", "mes", "tes", "ses", "nos", "vos", "leurs", "deux", "trois", "ceux", "celles", "ceux-ci"].contains(n1!) {
                    // « ils sont tous. » « merci à tous » (tus)
                    pron = n1 == nil && p1 != nil && !["de", "pour", "après", "à"].contains(p1!)
                    pron = pron || (n1 == nil && isIn(p1, ["à", "pour", "de", "après", "nous", "vous", "eux"]))
                } else {
                    pron = isIn(p1, ["sont", "étaient", "seront", "ont", "avons", "avez", "sommes", "êtes", "nous", "vous", "eux", "ils",
                                     "elles", "proviennent", "viennent", "vont", "venus", "partis", "arrivés", "presque", "à", "pour", "de"])
                }
                if pron { toks[k] = "touspron" }
            } else if tail == "plus" {
                let neg = words[max(0, i - 4)..<i].contains { e in
                    guard let x = e?.1 else { return false }
                    return ["ne", "n'", "non", "ni"].contains(x) || x.pyStartsWith("n'")
                }
                let firstIsUpper = toks[k].py(nil, 1).pyIsUpper
                if (n1 == nil && !neg) || (p1 == "en" && !neg) || (p1 == nil && n1 == nil) || (p1 == nil && !firstIsUpper && n1 == nil) {
                    toks[k] = "plusfin"
                } else if p1 == "de" && n1 == nil {
                    toks[k] = "plusfin"
                }
            } else if (w == "l'est" || w == "l'est-ce") && isIn(p1, ["à", "de", "vers", "dans", "par", "depuis", "nord", "sud"]) {
                toks[k] = "l'estpoint"
            } else if w == "est" && isIn(p1, ["nord", "sud"]) {
                toks[k] = "estpoint"
            }
        }
        return toks
    }

    // MARK: - aspirated h (2.2)

    /// The folder of fr_h_aspire.txt, and its words once read (`_H_ASPIRE`).
    static let aspiratedH = OSAllocatedUnfairLock<(folder: URL?, words: Set<String>?)>(initialState: (nil, nil))

    /// Where `_h_aspire` reads fr_h_aspire.txt (the add-on reads it beside fr_prep.py): the folder of the text
    /// resources. The pipeline sets it when it is made; without it the list is empty, as when the file cannot be read.
    public static func setResources(_ folder: URL) {
        aspiratedH.withLock { s in
            if s.folder != folder { s = (folder, nil) }
        }
    }

    /// `_h_aspire()`: every word with an aspirated h in the lexicon (les haras, les héros, les hiboux), not only a
    /// short list; read once.
    static func hAspire() -> Set<String> {
        aspiratedH.withLock { s in
            if let w = s.words { return w }
            var words = Set<String>()
            if let url = s.folder?.appendingPathComponent("fr_h_aspire.txt"), let data = try? Data(contentsOf: url) {
                // {l.strip() for l in f if l.strip() and not l.startswith("#")}, in text mode (universal newlines)
                let text = String(decoding: data, as: UTF8.self).pyReplace("\r\n", "\n").pyReplace("\r", "\n")
                for line in text.pySplit("\n") {
                    let w = line.pyStrip
                    if !w.isEmpty && !line.pyStartsWith("#") { words.insert(w) }
                }
            }
            s.words = words
            return words
        }
    }

    /// `_no_liaison`: aspirated h and other words refusing liaison, plural and feminine forms too.
    static func noLiaison(_ word: String) -> Bool {
        let w = word.pySplit("'")[0]
        if noLiaisonNext.contains(w) || hAspire().contains(w) { return true }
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

    /// `prepare`, as the driver calls it (`_fr`): the text unchanged where the Python raises.
    public static func prepare(_ input: String) -> String { prepareChecked(input) ?? input }

    /// `prepare`: nil where the Python raises (`_symbols`' KeyError).
    static func prepareChecked(_ input: String) -> String? {
        // 2.2: é sent as e + ◌́ too
        var text = input.nfc.pyReplace("\u{2019}", "'").pyReplace("\u{02BC}", "'")
        for (rx, rep) in abbr { text = rx.sub(rep, text) }
        // numbers with a thousands space or dot (1 000, 1.000) are joined, then read in words
        text = rxThousands.sub("", text)
        guard let sym = symbols(text) else { return nil }
        text = numbers(sym)
        var toks = homographs(rxToken.findall(text))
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
                    // 2.2: a-t-elle: the t is already written, it is not doubled (a-t-‿telle)
                    c = w == "t" ? nil : ("td".pyContains(wLast) ? "t" : ("sxz".pyContains(wLast) ? "z" : nil))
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
