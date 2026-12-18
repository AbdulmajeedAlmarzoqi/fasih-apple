import Foundation
import FasihTextSupport

/// Port of Fasih 2.2's `scripts/de_prep.py`: the German text front end. What the language data cannot know from the
/// letters alone is written out in words before the engine reads the text: numbers with thousands dots and decimal
/// commas, years, ordinals (3. → dritten), dates, times (14:30 Uhr), percentages, currencies and common abbreviations.
/// Used for German voices, and by the trainer for German training text.
public enum DePrep {
    static let units = ["null", "eins", "zwei", "drei", "vier", "fünf", "sechs", "sieben", "acht", "neun", "zehn", "elf",
                        "zwölf", "dreizehn", "vierzehn", "fünfzehn", "sechzehn", "siebzehn", "achtzehn", "neunzehn"]
    static let tens = [2: "zwanzig", 3: "dreißig", 4: "vierzig", 5: "fünfzig", 6: "sechzig", 7: "siebzig", 8: "achtzig", 9: "neunzig"]
    static let ordinalStems = [1: "erst", 3: "dritt", 7: "siebt", 8: "acht"]
    static let months = ["Januar", "Februar", "März", "April", "Mai", "Juni", "Juli", "August", "September", "Oktober",
                         "November", "Dezember"]
    static let abbreviations: [(PyRegex, String)] = [
        (#"\bz\.\s?B\."#, "zum Beispiel"), (#"\busw\."#, "und so weiter"), (#"\bd\.\s?h\."#, "das heißt"),
        (#"\bbzw\."#, "beziehungsweise"), (#"\bca\."#, "circa"), (#"\bNr\."#, "Nummer"), (#"\bDr\."#, "Doktor"),
        (#"\bProf\."#, "Professor"), (#"\bHr\."#, "Herr"), (#"\bFr\."#, "Frau"), (#"\bevtl\."#, "eventuell"),
        (#"\bggf\."#, "gegebenenfalls"), (#"\binkl\."#, "inklusive"), (#"\bu\.\s?a\."#, "unter anderem"), (#"\bz\.\s?T\."#, "zum Teil"),
        (#"\bvgl\."#, "vergleiche"), (#"\bS\.(?=\s*\d)"#, "Seite"), (#"\bStr\."#, "Straße"), (#"\bmind\."#, "mindestens"),
        (#"\bmax\."#, "maximal"), (#"\bmin\."#, "minimal"), (#"\bJh\."#, "Jahrhundert"), (#"\bv\.\s?Chr\."#, "vor Christus"),
        (#"\bn\.\s?Chr\."#, "nach Christus"), (#"\bGmbH\b"#, "G m b H"), (#"\bAG\b"#, "A G"), (#"\bEU\b"#, "E U"),
        (#"\bkm/h\b"#, "Kilometer pro Stunde"), (#"\bkm\b"#, "Kilometer"), (#"\bkg\b"#, "Kilogramm"), (#"\bcm\b"#, "Zentimeter"),
        (#"\bmm\b"#, "Millimeter"), (#"\bm²"#, "Quadratmeter"),
    ].map { (re($0.0), $0.1) }

    static func below100(_ n: Int, ein: Bool = false) -> String {
        if n < 20 { return n == 1 ? (ein ? "ein" : "eins") : units[n] }
        let t = n / 10, u = n % 10
        return u == 0 ? tens[t]! : (u == 1 ? "ein" : units[u]) + " und " + tens[t]!
    }

    static func below1000(_ n: Int, ein: Bool = false) -> String {
        let h = n / 100, r = n % 100
        let head = h != 0 ? (h == 1 ? "ein" : units[h]) + " hundert" : ""
        return (head + " " + (r != 0 ? below100(r, ein: ein) : "")).pyStrip
    }

    /// `number`: a whole number in words (its parts as separate words, which the engine reads as German says them).
    static func number(_ value: PyNatural) -> String {
        if value.isZero { return "null" }
        var out: [String] = []
        let (b, rest) = value.divmod(pow10: 9)
        let m = rest / 1_000_000, t = rest / 1000 % 1000, n = rest % 1000
        if !b.isZero { out.append(b.digits == "1" ? "eine Milliarde" : number(b) + " Milliarden") }
        if m != 0 { out.append(m == 1 ? "eine Million" : below1000(m, ein: true) + " Millionen") }
        if t != 0 || n != 0 {
            out.append(((t != 0 ? below1000(t, ein: true) + " tausend" : "") + " " + (n != 0 ? below1000(n) : "")).pyStrip)
        }
        return out.joined(separator: " ")
    }

    public static func number(_ n: Int) -> String { number(PyNatural(n)) }

    /// `year`: 1100-1999 as hundreds (neunzehn hundert neun und neunzig); other years as numbers.
    static func year(_ n: Int) -> String {
        if (1100...1999).contains(n) {
            let h = n / 100, r = n % 100
            return units[h] + " hundert" + (r != 0 ? " " + below100(r) : "")
        }
        return number(n)
    }

    /// `ordinal`: 3 → dritte; ending te, ten, ter (the -s- of 20 and more: zwanzigste).
    static func ordinal(_ n: Int, _ ending: String = "te") -> String {
        if n < 20 {
            if let stem = ordinalStems[n] { return stem + ending.py(1) }   // dritt-e, erst-en, acht-er
            return number(n) + ending
        }
        return number(n) + "s" + ending
    }

    /// `_ordinal_ending`: the ending the word before asks for.
    static func ordinalEnding(_ before: String) -> String {
        let w = before.pyStrip.isEmpty ? "" : (before.pyLower.pySplit.last ?? "")
        if ["am", "im", "zum", "vom", "beim", "den", "dem", "des", "seit", "ab", "bis"].contains(w) { return "ten" }
        if ["der", "die", "das"].contains(w) { return "te" }
        return "ter"
    }

    /// `_num`: a number written with thousands dots.
    static func num(_ s: String) throws -> PyNatural {
        try PyNatural(digits: s.pyReplace(".", "").pyReplace(" ", "").pyReplace("\u{202F}", ""))
    }

    static let rxDate = re(#"\b(\d{1,2})\.(\d{1,2})\.(\d{4})?\b"#)
    static let rxOrdinal = re(#"\b(\d{1,3})\.(?=\s+(?:"# + months.joined(separator: "|") + #"|[A-ZÄÖÜ][a-zäöüß]))"#)
    static let rxTimeUhr = re(#"\b(\d{1,2}):(\d{2})\s*Uhr\b"#)
    static let rxTime = re(#"\b(\d{1,2}):(\d{2})\b"#)
    static let rxYear = re(#"\b(1[1-9]\d\d)\b(?![.,]\d)"#)
    static let rxEuroCents = re(#"(\d[\d.]*),(\d\d)\s*(€|EUR)"#)
    static let rxEuro = re(#"(\d[\d.]*)\s*(€|EUR)"#)
    static let rxDollar = re(#"(\d[\d.]*)\s*\$"#)
    static let rxPercent = re(#"\s?%"#)
    static let rxOneMillion = re(#"\b1\s+(Million|Milliarde)\b"#)
    static let rxDecimal = re(#"\b(\d{1,3}(?:\.\d{3})+|\d+),(\d+)\b"#)
    /// 2.23: a decimal written with a point (1.5 kg, 3.75): any number of digits after it but a group of three, which is a
    /// thousands dot (1.250)
    static let rxPointDecimal = re(#"(?<![\d.])(\d+)\.(\d{1,2}|\d{4,})(?![\d.])"#)
    static let rxThousands = re(#"\b\d{1,3}(?:\.\d{3})+\b"#)
    static let rxCardinal = re(#"\b\d{1,12}\b"#)

    /// `prepare`, as the driver calls it (`_other_prep`): the text unchanged where the Python raises.
    public static func prepare(_ text: String) -> String { (try? prepareChecked(text)) ?? text }

    /// `prepare`: throws where the Python raises (a number of more than 4,300 digits).
    static func prepareChecked(_ input: String) throws -> String {
        let guarded = MoreLanguages.Guard()
        func time(_ m: PyMatch) -> String {
            "\(number(MoreLanguages.small(m.group(1)!))) Uhr \(m.group(2) == "00" ? "" : number(MoreLanguages.small(m.group(2)!)))"
        }
        var text = input.nfc
        for (rx, rep) in abbreviations { text = rx.sub(rep, text) }
        // dates: 03.10.2026, 3.10.2026
        text = rxDate.sub(text) { m in
            let d = MoreLanguages.small(m.group(1)!), mo = MoreLanguages.small(m.group(2)!)
            guard (1...31).contains(d), (1...12).contains(mo) else { return m.value }
            let y = m.group(3) ?? ""
            return "\(ordinal(d, ordinalEnding(m.before))) \(months[mo - 1]) \(y.isEmpty ? "" : year(MoreLanguages.small(y)))"
        }
        // an ordinal before a month or a noun: 3. Oktober, am 3. Mai, der 2. Weltkrieg
        text = rxOrdinal.sub(text) { m in ordinal(MoreLanguages.small(m.group(1)!), ordinalEnding(m.before)) }
        // times: 14:30 (Uhr), 9 Uhr
        text = rxTimeUhr.sub(text, time)
        text = rxTime.sub(text) { m in
            MoreLanguages.small(m.group(1)!) < 25 && MoreLanguages.small(m.group(2)!) < 60 ? time(m) : m.value
        }
        // years: im Jahr 1999, 1999 alone between 1100 and 1999
        text = rxYear.sub(text) { m in year(MoreLanguages.small(m.group(1)!)) }
        // money and percent: 3,50 €, 5 %, $
        text = rxEuroCents.sub(text, guarded { m in
            "\(number(try num(m.group(1)!))) Euro \(number(MoreLanguages.small(m.group(2)!)))"
        })
        try guarded.check()
        text = rxEuro.sub(text, guarded { m in number(try num(m.group(1)!)) + " Euro" })
        try guarded.check()
        text = rxDollar.sub(text, guarded { m in number(try num(m.group(1)!)) + " Dollar" })
        try guarded.check()
        text = rxPercent.sub(" Prozent", text)
        text = rxOneMillion.sub(#"eine \1"#, text)
        // decimal comma, thousands dots: 3,5 / 1.000.000
        func decimal(_ m: PyMatch) throws -> String {
            "\(number(try num(m.group(1)!))) Komma \(m.group(2)!.unicodeScalars.map { units[Int($0.properties.numericValue ?? 0)] }.joined(separator: " "))"
        }
        text = rxDecimal.sub(text, guarded(decimal))
        try guarded.check()
        // 2.23: a decimal written with a point; it was read "eins.fünf"
        text = rxPointDecimal.sub(text, guarded(decimal))
        try guarded.check()
        text = rxThousands.sub(text, guarded { m in number(try num(m.value)) })
        try guarded.check()
        text = rxCardinal.sub(text) { m in number(MoreLanguages.small(m.value)) }
        return text
    }
}
