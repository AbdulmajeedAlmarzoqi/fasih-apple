import Foundation
import XCTest
@testable import FasihClarity
import FasihTextSupport

final class ScratchTiming: XCTestCase {
    func testPhases() throws {
        typealias N = ArabicTextNormalizer
        let o = N.Options()
        let sentence = "في 25/7/2026 الساعة 14:30 ارتفعت الأسعار 15% إلى 1500$ بعد أن كانت 1,250,000 ريال، "
            + "وبيع 3 سيارات و 12 كتابا خلال 20 دقيقة، والإصدار 2.5.1 صدر في 2 مايو 2024، "
            + "اتصل على +966 50 123 4567 أو اقرأ ص 45 من الفصل IV، المسافة 120 كم/س والوزن 2.5 كغ، "
            + "حضر 21 طالبة و 103 طلاب في القرن الـ21 منذ عام 1990م، "
        let s = String(repeating: sentence, count: 12)
        _ = N.normalize(s)
        var acc: [String: Double] = [:]
        var order: [String] = []
        for _ in 0..<10 {
            var t = s
            func time(_ name: String, _ f: (String) throws -> String) rethrows {
                let t0 = Date(); t = try f(t); let dt = Date().timeIntervalSince(t0)
                if acc[name] == nil { order.append(name) }
                acc[name, default: 0] += dt / 10
            }
            try time("fold") { N.toAsciiDigits($0) }
            try time("replaces") { var t = $0.pyReplace("\u{066B}", ".").pyReplace("\u{066C}", ","); for (a, b) in N.honorifics { t = t.pyReplace(a, b) }; return t }
            try time("joiners") { N.rxJoiners.sub("", $0) }
            try time("thousands") { N.rxThousands.sub($0) { m in m.value.pyReplace(",", "") } }
            try time("neg..range") { var t = N.rxNegative.sub("سالب ", $0)
                t = N.rxPageRef.sub(t) { m in N.pageWords[m.group(1)!]! + " " + N.cardinal(m.group(2)!) }
                t = N.rxWawSpace.sub("و", t); t = N.rxUnderscore.sub(" ", t); if !t.pyContains("=") { t = N.rxSpacedRange.sub(" إلى ", t) }
                t = N.rxVersionWord.sub(t) { m in m.group(1)! + N.cardinal(m.group(2)!) + " نقطة " + N.cardinal(m.group(3)!) }
                t = N.rxListLetter.sub(t) { m in N.listLetters[m.group(1)!]! + "، " }; return t }
            try time("units") { var t = $0; for (rx, tp) in N.unitRules { t = rx.sub(tp, t) }; return t }
            try time("range") { N.rxRange.sub(" إلى ", $0) }
            try time("abbrev") { N.xAbbrev($0, o) }
            try time("dates") { N.xDates($0, o) }
            try time("times") { N.xTimes($0, o) }
            try time("currency") { try N.xCurrency($0, o) }
            try time("percent") { N.xPercent($0, o) }
            try time("math") { N.xMath($0, o) }
            try time("roman") { N.xRoman($0, o) }
            try time("ordinals") { N.xOrdinals($0, o) }
            try time("phone") { N.xPhone($0, o) }
            try time("numbers") { N.xNumbers($0, o) }
            try time("symbols") { N.xSymbols($0, o) }
            try time("spaces") { N.rxSpaces.sub(" ", $0).pyStrip }
        }
        var total = 0.0
        for n in order { print(String(format: "%8.3f ms  %@", acc[n]! * 1000, n)); total += acc[n]! }
        print(String(format: "%8.3f ms  total", total * 1000))
    }
}
