import Foundation
import FasihTextSupport

/// Port of Fasih 2.2's `scripts/nb_prep.py`: the Norwegian (Bokmål) text front end. Numbers with thousands spaces or
/// dots and decimal commas, years (1999 → nitten nittini), ordinals (3. → tredje), dates, times (kl. 14.30),
/// percentages, currencies (kr) and common abbreviations, in words before the engine reads the text. Used for
/// Norwegian voices, and by the trainer.
public enum NbPrep {
    static let units = ["null", "en", "to", "tre", "fire", "fem", "seks", "sju", "åtte", "ni", "ti", "elleve", "tolv",
                        "tretten", "fjorten", "femten", "seksten", "sytten", "atten", "nitten"]
    static let tens = [2: "tjue", 3: "tretti", 4: "førti", 5: "femti", 6: "seksti", 7: "sytti", 8: "åtti", 9: "nitti"]
    static let ordinals = ["nullte", "første", "andre", "tredje", "fjerde", "femte", "sjette", "sjuende", "åttende", "niende",
                           "tiende", "ellevte", "tolvte", "trettende", "fjortende", "femtende", "sekstende", "syttende",
                           "attende", "nittende"]
    static let ordinalTens = [2: "tjuende", 3: "trettiende", 4: "førtiende", 5: "femtiende", 6: "sekstiende", 7: "syttiende",
                              8: "åttiende", 9: "nittiende"]
    static let months = ["januar", "februar", "mars", "april", "mai", "juni", "juli", "august", "september", "oktober",
                         "november", "desember"]
    static let abbreviations: [(PyRegex, String)] = [
        (#"\bf\.\s?eks\."#, "for eksempel"), (#"\bosv\."#, "og så videre"), (#"\bdvs\."#, "det vil si"),
        (#"\bbl\.\s?a\."#, "blant annet"), (#"\bnr\."#, "nummer"), (#"\bkl\."#, "klokka"), (#"\bca\."#, "cirka"),
        (#"\bmv\."#, "med videre"), (#"\bpga\."#, "på grunn av"), (#"\bevt\."#, "eventuelt"), (#"\biflg\."#, "ifølge"),
        (#"\bDr\."#, "doktor"), (#"\bProf\."#, "professor"), (#"\bkm/t\b"#, "kilometer i timen"), (#"\bkm\b"#, "kilometer"),
        (#"\bkg\b"#, "kilo"), (#"\bcm\b"#, "centimeter"), (#"\bmm\b"#, "millimeter"),
    ].map { (re($0.0), $0.1) }

    static func below100(_ n: Int) -> String {
        if n < 20 { return units[n] }
        let t = n / 10, u = n % 10
        return tens[t]! + (u != 0 ? units[u] : "")
    }

    /// `below1000`; also given the thousand millions of a number (Python's `U[h]` fails from 2,000 of them on).
    static func below1000(_ n: Int) throws -> String {
        let h = n / 100, r = n % 100
        if h == 0 { return below100(r) }
        guard h < units.count else { throw EnPrep.Raised() }
        let head = h == 1 ? "hundre" : units[h] + " hundre"
        return head + (r != 0 ? " og " + below100(r) : "")
    }

    static func number(_ value: PyNatural) throws -> String {
        if value.isZero { return "null" }
        var out: [String] = []
        let (bn, rest) = value.divmod(pow10: 9)
        let m = rest / 1_000_000, t = rest / 1000 % 1000, n = rest % 1000
        if !bn.isZero {
            if bn.digits == "1" {
                out.append("en milliard")
            } else {
                guard let b = bn.small else { throw EnPrep.Raised() }
                out.append(try below1000(b) + " milliarder")
            }
        }
        if m != 0 { out.append(m == 1 ? "en million" : try below1000(m) + " millioner") }
        if t != 0 { out.append(t == 1 ? "tusen" : try below1000(t) + " tusen") }
        if n != 0 { out.append((!out.isEmpty && n < 100 ? "og " : "") + (try below1000(n))) }
        return out.joined(separator: " ")
    }

    public static func number(_ n: Int) -> String { (try? number(PyNatural(n))) ?? String(n) }

    /// `year`: 1100-1999 in hundreds (nitten nittini); 2000 and later as numbers (to tusen og tjueseks).
    static func year(_ n: Int) throws -> String {
        if (1100...1999).contains(n) {
            let h = n / 100, r = n % 100
            return below100(h) + (r != 0 ? " " + below100(r) : " hundre")
        }
        return try number(PyNatural(n))
    }

    static func ordinal(_ n: Int) throws -> String {
        if n < 20 { return ordinals[n] }
        let t = n / 10, u = n % 10
        if n < 100 { return u == 0 ? ordinalTens[t]! : tens[t]! + ordinals[u] }
        return try number(PyNatural(n)) + "de"
    }

    /// `_num`: a number written with thousands spaces or dots.
    static func num(_ s: String) throws -> PyNatural { try PyNatural(digits: rxNumberSeparators.sub("", s)) }

    static let rxNumberSeparators = re("[ .\u{00A0}\u{202F}]")
    static let rxDate = re(#"\b(\d{1,2})\.(\d{1,2})\.(\d{4})?\b"#)
    static let rxOrdinal = re(#"\b(\d{1,3})\.(?=\s+(?:"# + months.joined(separator: "|") + #")\b)"#)
    static let rxTime = re(#"\b(\d{1,2})[.:](\d{2})\b(?!\.\d)"#)
    static let rxYear = re(#"\b(1[1-9]\d\d)\b(?![.,]\d)"#)
    static let rxKronerOre = re(#"(\d[\d .]*?),(\d\d)\s*(kr|NOK)\b"#)
    static let rxKroner = re(#"(\d[\d .]*?)\s*(kr|NOK)\b"#)
    static let rxEuro = re(#"(\d[\d .]*?)\s*€"#)
    static let rxPercent = re(#"\s?%"#)
    static let rxDecimal = re("\\b(\\d{1,3}(?:[ .\u{00A0}]\\d{3})+|\\d+),(\\d+)\\b")
    static let rxThousands = re("\\b\\d{1,3}(?:[ .\u{00A0}]\\d{3})+\\b")
    static let rxCardinal = re(#"\b\d{1,12}\b"#)

    /// `prepare`, as the driver calls it (`_other_prep`): the text unchanged where the Python raises.
    public static func prepare(_ text: String) -> String { (try? prepareChecked(text)) ?? text }

    /// `prepare`: throws where the Python raises (thousands of millions from 2,000 on, a number of more than 4,300 digits).
    static func prepareChecked(_ input: String) throws -> String {
        let guarded = MoreLanguages.Guard()
        func small(_ s: String?) -> Int { MoreLanguages.small(s ?? "") }
        var text = input.nfc
        for (rx, rep) in abbreviations { text = rx.sub(rep, text) }
        text = rxDate.sub(text, guarded { m in
            let d = small(m.group(1)), mo = small(m.group(2))
            guard (1...31).contains(d), (1...12).contains(mo) else { return m.value }
            let y = m.group(3) ?? ""
            return "\(try ordinal(d)) \(months[mo - 1]) \(y.isEmpty ? "" : try year(small(y)))"
        })
        try guarded.check()
        text = rxOrdinal.sub(text, guarded { m in try ordinal(small(m.group(1))) })
        try guarded.check()
        text = rxTime.sub(text, guarded { m in
            guard small(m.group(1)) < 25 && small(m.group(2)) < 60 else { return m.value }
            return "\(try number(PyNatural(small(m.group(1))))) \(m.group(2) != "00" ? try number(PyNatural(small(m.group(2)))) : "")"
        })
        try guarded.check()
        text = rxYear.sub(text, guarded { m in try year(small(m.group(1))) })
        try guarded.check()
        text = rxKronerOre.sub(text, guarded { m in
            "\(try number(try num(m.group(1)!))) kroner og \(try number(PyNatural(small(m.group(2))))) øre"
        })
        try guarded.check()
        text = rxKroner.sub(text, guarded { m in try number(try num(m.group(1)!)) + " kroner" })
        try guarded.check()
        text = rxEuro.sub(text, guarded { m in try number(try num(m.group(1)!)) + " euro" })
        try guarded.check()
        text = rxPercent.sub(" prosent", text)
        text = rxDecimal.sub(text, guarded { m in
            "\(try number(try num(m.group(1)!))) komma \(m.group(2)!.unicodeScalars.map { units[Int($0.properties.numericValue ?? 0)] }.joined(separator: " "))"
        })
        try guarded.check()
        text = rxThousands.sub(text, guarded { m in try number(try num(m.value)) })
        try guarded.check()
        text = rxCardinal.sub(text, guarded { m in try number(PyNatural(small(m.value))) })
        try guarded.check()
        return text
    }
}
