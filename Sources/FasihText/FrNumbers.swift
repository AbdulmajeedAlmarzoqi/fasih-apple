import Foundation
import FasihTextSupport

/// French numeric expressions from scripts/fr_prep.py (3.1).
extension FrPrep {
    private static let fractions = ["2": ("demi", "demis"), "3": ("tiers", "tiers"), "4": ("quart", "quarts")]
    private static let vulgar = ["½": "1/2", "⅓": "1/3", "⅔": "2/3", "¼": "1/4", "¾": "3/4"]
    private static let rxWholeFraction = re(#"(\d)([½⅓⅔¼¾])"#)
    private static let rxVulgar = re(#"[½⅓⅔¼¾]"#)
    private static let rxYears = re(#"(?<![\w,./+-])(1[0-9]\d\d|20\d\d)\s?[-–]\s?(1[0-9]\d\d|20\d\d)(?![\w,./-]\d|\d|\s?=)"#)
    private static let rxDash = re(#"(?<=[\d%])\s?–\s?(?=\d)"#)
    private static let rxSpan = re(#"(?<![\w,./:+-])(\d{1,2})-(\d{1,3})(?=\s?[%€]|\s?(?:km|kg|cm|mm|ml|h|min)\b|\s+[a-zà-ÿ]{2,})(?!\s?[-=/+])"#)
    private static let rxPageRange = re(#"\b([Pp]ages?|[Ll]ignes?|[Vv]ersets?|[Cc]hapitres?|pp?\.)(\s+)(\d{1,4})-(\d{1,4})(?![\w-])"#)
    private static let rxWhole = re(#"(?<![\d/.,-])(\d{1,3}) (?=([1-9])/(\d)(?![\d/.,-]))"#)
    private static let rxClock = re(#"\b([01]?\d|2[0-4]):([0-5]\d)(?::([0-5]\d))?\b(?![:/])"#)
    private static let rxHour = re(#"\b([01]?\d|2[0-4])\s?h(?:\s?([0-5]\d))?\b(?!\w)"#)
    private static let rxFraction = re(#"(?<![\d/.,-])([1-3])/([234])(?![\d/.,-]\d|\d)"#)
    private static let operations: [(PyRegex, String)] = [
        (re(#"(?<=\d)\s*[×✕]\s*(?=\d)"#), " fois "),
        (re(#"(?<=\d)\s*÷\s*(?=\d)"#), " divisé par "),
        (re(#"(?<=\d)\s*=\s*(?=[-−]?\d)"#), " égale "),
        (re(#"(?<=\d)\s*\+\s*(?=\d)"#), " plus "),
        (re(#"(?<=\d)\s+[-−]\s+(?=\d)"#), " moins "),
        (re(#"(?:(?<=^)|(?<=[\s(«]))[-−–](?=\d)"#), "moins "),
    ]

    private struct Currency: Sendable {
        let one, many, of: String
        let millions, billions, thousands, minor, single, suffix, prefix: PyRegex

        init(_ sign: String, _ one: String, _ many: String, _ of: String) {
            self.one = one
            self.many = many
            self.of = of
            millions = re(#"\b(\d+(?:[.,]\d+)?)\s?(?:M|[Mm]illions?)\s?"# + sign)
            billions = re(#"\b(\d+(?:[.,]\d+)?)\s?(?:Mds?|[Mm]illiards?)\s?"# + sign)
            thousands = re(#"\b(\d+(?:,\d+)?)\s?k"# + sign)
            minor = re(#"\b(\d{1,9}),(\d{2})\s?"# + sign)
            single = re(#"\b1\s?"# + sign + #"(?!\w)|(?<!\S)"# + sign + #"\s?1\b(?![.,]?\d)"#)
            suffix = re(#"(\d)\s?"# + sign)
            prefix = re(#"(?<!\w)"# + sign + #"\s?(\d+(?:[.,]\d+)?)"#)
        }
    }
    private static let currencies = [Currency("€", "euro", "euros", "d'euros"),
                                     Currency("\\$", "dollar", "dollars", "de dollars"),
                                     Currency("£", "livre", "livres", "de livres")]

    /// _hour: 14:30, 14h, 14h30, 14:30:15.
    private static func hour(_ h: String, _ m: String?, _ s: String? = nil) -> String {
        let hours = pyInt(h), minutes = pyInt(m ?? "0")
        var text = "\(hours) " + (hours > 1 ? "heures" : "heure")
        if minutes != 0 || s != nil { text += " \(minutes)" }
        if let s { text += " minutes \(pyInt(s)) secondes" }
        return text
    }

    /// _maths: recognize ranges, fractions, time, sums and amounts before reading digits.
    static func maths(_ text: String) -> String {
        func span(_ m: PyMatch) -> String {
            let a = m.group(1)!, b = m.group(2)!
            return pyInt(a) < pyInt(b) && !a.hasPrefix("0") ? a + " à " + b : m.value
        }
        var t = rxWholeFraction.sub(text) { $0.group(1)! + " et " + vulgar[$0.group(2)!]! }
        t = rxVulgar.sub(t) { vulgar[$0.value]! }
        t = rxYears.sub(t, span)
        t = rxDash.sub(" à ", t)
        t = rxSpan.sub(t, span)
        t = rxPageRange.sub(t) { m in
            let a = m.group(3)!, b = m.group(4)!
            return m.group(1)! + m.group(2)! + a + (pyInt(a) < pyInt(b) ? " à " : "-") + b
        }
        for c in currencies {
            for (rx, word) in [(c.millions, "million"), (c.billions, "milliard")] {
                t = rx.sub(t) { m in
                    let n = m.group(1)!
                    let plural = (Double(n.pyReplace(",", ".")) ?? 0) >= 2
                    return n.pyReplace(".", ",") + " " + word + (plural ? "s " : " ") + c.of
                }
            }
            t = c.thousands.sub(t) { $0.group(1)! + " mille " + c.many }
        }
        t = rxWhole.sub(t) { m in
            let d = m.group(3)!
            return pyInt(m.group(2)!) < pyInt(d) && fractions[d] != nil ? m.group(1)! + " et " : m.value
        }
        t = rxClock.sub(t) { hour($0.group(1)!, $0.group(2), $0.group(3)) }
        t = rxHour.sub(t) { hour($0.group(1)!, $0.group(2)) }
        t = rxFraction.sub(t) { m in
            let a = m.group(1)!, b = m.group(2)!
            guard pyInt(a) < pyInt(b), let names = fractions[b] else { return m.value }
            return a + " " + (a == "1" ? names.0 : names.1)
        }
        for (rx, replacement) in operations { t = rx.sub(replacement, t) }
        for c in currencies {
            t = c.minor.sub(t) { m in
                let w = m.group(1)!, f = pyInt(m.group(2)!)
                return w + " " + (pyInt(w) < 2 ? c.one : c.many) + (f > 0 ? " \(f)" : "")
            }
            t = c.single.sub("1 " + c.one, t)
            t = c.suffix.sub("\\1 " + c.many, t)
            t = c.prefix.sub(t) { $0.group(1)! + " " + c.many }
        }
        return t
    }
}
