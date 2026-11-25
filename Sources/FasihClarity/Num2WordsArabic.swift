import Foundation
import FasihTextSupport

/// The part of num2words' Arabic converter (`lib_pure/num2words/lang_AR.py`,
/// `Num2Word_AR`) that ar_textnorm.py uses: `num2words(n, lang="ar", to="ordinal")`
/// for an integer `n`.
///
/// num2words keeps one shared converter whose fields (`isCurrencyNameFeminine`, the
/// currency units, prefix and suffix) other calls change; `to_ordinal` sets every one of
/// them that matters for an integer, so the result does not depend on earlier calls and
/// nothing needs to be kept here. Decimals, currencies and the other `to_*` modes are
/// not used by ar_textnorm.py and are not ported.
enum Num2WordsArabic {
    static let arabicOnes = [
        "", "واحد", "اثنان", "ثلاثة", "أربعة", "خمسة", "ستة", "سبعة", "ثمانية",
        "تسعة",
        "عشرة", "أحد عشر", "اثنا عشر", "ثلاثة عشر", "أربعة عشر", "خمسة عشر",
        "ستة عشر", "سبعة عشر", "ثمانية عشر",
        "تسعة عشر",
    ]
    static let arabicFeminineOnes = [
        "", "إحدى", "اثنتان", "ثلاث", "أربع", "خمس", "ست", "سبع", "ثمان",
        "تسع",
        "عشر", "إحدى عشرة", "اثنتا عشرة", "ثلاث عشرة", "أربع عشرة",
        "خمس عشرة", "ست عشرة", "سبع عشرة", "ثماني عشرة",
        "تسع عشرة",
    ]
    static let arabicOrdinal = [
        "", "اول", "ثاني", "ثالث", "رابع", "خامس", "سادس", "سابع", "ثامن",
        "تاسع", "عاشر", "حادي عشر", "ثاني عشر", "ثالث عشر", "رابع عشر",
        "خامس عشر", "سادس عشر", "سابع عشر", "ثامن عشر", "تاسع عشر",
    ]
    static let arabicTens = [
        "عشرون", "ثلاثون", "أربعون", "خمسون", "ستون", "سبعون", "ثمانون",
        "تسعون",
    ]
    static let arabicHundreds = [
        "", "مائة", "مئتان", "ثلاثمائة", "أربعمائة", "خمسمائة", "ستمائة",
        "سبعمائة", "ثمانمائة", "تسعمائة",
    ]
    static let arabicAppendedTwos = [
        "مئتا", "ألفا", "مليونا", "مليارا", "تريليونا", "كوادريليونا",
        "كوينتليونا", "سكستيليونا", "سبتيليونا", "أوكتيليونا ",
        "نونيليونا", "ديسيليونا", "أندسيليونا", "دوديسيليونا",
        "تريديسيليونا", "كوادريسيليونا", "كوينتينيليونا",
    ]
    static let arabicTwos = [
        "مئتان", "ألفان", "مليونان", "ملياران", "تريليونان",
        "كوادريليونان", "كوينتليونان", "سكستيليونان", "سبتيليونان",
        "أوكتيليونان ", "نونيليونان ", "ديسيليونان", "أندسيليونان",
        "دوديسيليونان", "تريديسيليونان", "كوادريسيليونان", "كوينتينيليونان",
    ]
    static let arabicGroup = [
        "مائة", "ألف", "مليون", "مليار", "تريليون", "كوادريليون",
        "كوينتليون", "سكستيليون", "سبتيليون", "أوكتيليون", "نونيليون",
        "ديسيليون", "أندسيليون", "دوديسيليون", "تريديسيليون",
        "كوادريسيليون", "كوينتينيليون",
    ]
    static let arabicAppendedGroup = [
        "", "ألفاً", "مليوناً", "ملياراً", "تريليوناً", "كوادريليوناً",
        "كوينتليوناً", "سكستيليوناً", "سبتيليوناً", "أوكتيليوناً",
        "نونيليوناً", "ديسيليوناً", "أندسيليوناً", "دوديسيليوناً",
        "تريديسيليوناً", "كوادريسيليوناً", "كوينتينيليوناً",
    ]
    static let arabicPluralGroups = [
        "", "آلاف", "ملايين", "مليارات", "تريليونات", "كوادريليونات",
        "كوينتليونات", "سكستيليونات", "سبتيليونات", "أوكتيليونات",
        "نونيليونات", "ديسيليونات", "أندسيليونات", "دوديسيليونات",
        "تريديسيليونات", "كوادريسيليونات", "كوينتينيليونات",
    ]

    /// `Num2Word_AR.to_ordinal(number)`; nil where num2words raises (ar_textnorm's
    /// `_num2words` returns None then).
    static func toOrdinal(_ number: Int) -> String? {
        if number <= 19 {
            // Python indexes the table directly, negative numbers from its end
            return arabicOrdinal.pyItem(number)
        }
        // isCurrencyNameFeminine = number < 100; currency units, prefix and suffix empty
        guard let words = convertToArabic(number, feminine: number < 100) else { return nil }
        return words.pyStrip
    }

    /// `digit_feminine_status(digit, group_level)` (group level -1, the decimal part, is
    /// never reached for an integer).
    static func digitFeminineStatus(_ digit: Int, _ groupLevel: Int, _ feminine: Bool) -> String {
        if groupLevel == -1 {
            return arabicFeminineOnes[digit]
        } else if groupLevel == 0 {
            return feminine ? arabicFeminineOnes[digit] : arabicOnes[digit]
        }
        return arabicOnes[digit]
    }

    /// `process_arabic_group(group_number, group_level, remaining_number)`; nil where an
    /// assertion fails.
    static func processArabicGroup(_ groupNumber: Int, _ groupLevel: Int, _ remainingNumber: Int,
                                   integerValue: Int, feminine: Bool) -> String? {
        var tens = groupNumber % 100
        let hundreds = groupNumber / 100  // int(Decimal(group_number) / 100)
        // `hundreds == 0` compares the Decimal quotient, which is 0 only for group 0
        let hundredsIsZero = groupNumber == 0
        var retVal = ""

        if hundreds > 0 {
            if tens == 0 && hundreds == 2 {
                retVal = arabicAppendedTwos[0]
            } else {
                retVal = arabicHundreds[hundreds]
                if retVal != "" && tens != 0 {
                    retVal += " و "
                }
            }
        }

        if tens > 0 {
            if tens < 20 {
                guard groupLevel < arabicTwos.count else { return nil }
                if tens == 2 && hundreds == 0 && groupLevel > 0 {
                    if integerValue > 10, let pow = exactPowerOfTenTimesTwo(integerValue), pow % 3 == 0 {
                        retVal = arabicAppendedTwos[groupLevel]
                    } else {
                        retVal = arabicTwos[groupLevel]
                    }
                } else {
                    if tens == 1 && groupLevel > 0 && hundredsIsZero {
                        // Note: this never happens (hundreds == 0 only if group_number is 0)
                        retVal += ""
                    } else if (tens == 1 || tens == 2) && (groupLevel == 0 || groupLevel == -1)
                                && hundredsIsZero && remainingNumber == 0 {
                        // Note: this never happens (idem)
                        retVal += ""
                    } else if tens == 1 && groupLevel > 0 {
                        retVal += arabicGroup[groupLevel]
                    } else {
                        retVal += digitFeminineStatus(tens, groupLevel, feminine)
                    }
                }
            } else {
                let ones = tens % 10
                tens = tens / 10 - 2  // int((tens / 10) - 2) on Decimals
                if ones > 0 {
                    retVal += digitFeminineStatus(ones, groupLevel, feminine)
                }
                if retVal != "" && ones != 0 {
                    retVal += " و "
                }
                retVal += arabicTens[tens]
            }
        }
        return retVal
    }

    /// `p` when `n == 2 * 10**p` (num2words computes p as `int(math.log10(n))`, which is
    /// exact for such numbers; for others the comparison fails either way).
    static func exactPowerOfTenTimesTwo(_ n: Int) -> Int? {
        var v = n
        var p = 0
        while v >= 10 && v % 10 == 0 {
            v /= 10
            p += 1
        }
        return v == 2 ? p : nil
    }

    /// `convert(value)` + `convert_to_arabic()` for a non-negative integer, with the empty
    /// currency units, prefix and suffix that `to_ordinal` sets.
    static func convertToArabic(_ value: Int, feminine: Bool) -> String? {
        if value == 0 {
            return "صفر"
        }
        var retVal = ""
        var group = 0
        var tempNumber = value
        while tempNumber > 0 {
            let numberToProcess = tempNumber % 1000
            tempNumber = tempNumber / 1000
            guard let groupDescription = processArabicGroup(numberToProcess, group, tempNumber,
                                                            integerValue: value, feminine: feminine) else { return nil }
            if groupDescription != "" {
                if group > 0 {
                    if retVal != "" {
                        retVal = "و " + retVal
                    }
                    if numberToProcess != 2 && numberToProcess != 1 {
                        guard group < arabicGroup.count else { return nil }
                        if numberToProcess % 100 != 1 {
                            if 3 <= numberToProcess && numberToProcess <= 10 {
                                retVal = arabicPluralGroups[group] + " " + retVal
                            } else {
                                if retVal != "" {
                                    retVal = arabicAppendedGroup[group] + " " + retVal
                                } else {
                                    retVal = arabicGroup[group] + " " + retVal
                                }
                            }
                        } else {
                            retVal = arabicGroup[group] + " " + retVal
                        }
                    }
                }
                retVal = groupDescription + " " + retVal
            }
            group += 1
        }
        // the integer part's currency unit and the suffix are empty strings here
        return retVal
    }
}
