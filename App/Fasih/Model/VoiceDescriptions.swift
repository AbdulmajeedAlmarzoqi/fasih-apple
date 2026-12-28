import FasihKit
import Foundation

/// Arabic descriptions of Fasih's voices. Fasih's voice list gives one for every voice it
/// publishes (`description_ar`, from 2.0), which always comes first; these are for the voices
/// bundled with the app, which the list does not describe, and for a voice installed from an
/// older list.
enum VoiceDescriptions {
    static let arabic: [String: String] = [
        "aseel": "صوت رجالي درّبه كوكب المكفوفين التقني بوصفة فصيح، على نحو 12 ساعة من صوت الأستاذ أصيل بشير وبموافقته. الصوت الافتراضي.",
        "riad": "صوت رياض، مطوّر فصيح، نفسه: نحو ثلاث ساعات ونصف وُلِّدت من مقطع من صوته بنموذج SILMA TTS، ودُرِّب كبقية الأصوات.",
        "elise": "صوت فرنسي نسائي شاب، أول صوت فرنسي لـ RHVoice، دُرِّب على قاعدة SIWIS الفرنسية. صوت فصيح للنصوص الفرنسية.",
        "bdl": "صوت RHVoice الإنجليزي Bdl، مضبوط على مستوى صوت أصيل. صوت فصيح للنصوص الإنجليزية.",
        "jamal": "صوت رجالي بالعربية الفصحى الكلاسيكية، دُرِّب على مدوّنة ClArTTS نحو 11 ساعة.",
        "nour": "صوت نسائي دُرِّب على الجزء النسائي من NeoBoy/arabic-tts-wav-24k، نحو خمس ساعات ونصف.",
        "sami": "صوت رجالي بالعربية الفصحى المعاصرة بلون دمشقي، دُرِّب على مدوّنة الكلام العربي لنوار حلبي، نحو أربع ساعات.",
        "faris": "صوت رجالي بالعربية الفصحى المعاصرة، دُرِّب على نحو 4.8 ساعات من الجزء المولَّد في ArVoice.",
        "huda": "صوت نسائي بالعربية الفصحى المعاصرة، دُرِّب بالطريقة نفسها على نحو 4.7 ساعات من ArVoice.",
        "karim": "صوت رجالي دُرِّب على نحو 4.8 ساعات من ArVoice.",
        "rima": "صوت نسائي دُرِّب على نحو 4.8 ساعات من ArVoice.",
        "lamees": "صوت نسائي شاب، دُرِّب على نحو 4.7 ساعات وُلِّدت بنموذج Nabra-82M.",
        "zayd": "صوت كوكب المكفوفين التقني الرجالي، أُعيد تدريبه بوصفة فصيح على مدوّنتهم (12.5 ساعة).",
        "reem": "صوت نسائي درّبه كوكب المكفوفين التقني بوصفة فصيح، على نحو 6 ساعات من كلام SILMA TTS.",
        "amjad": "صوت رجالي بالعربية الفصحى المعاصرة، دُرِّب على نحو 6.4 ساعات من مدوّنة Arabic MSA 25K Saudi Male.",
        "nabil": "صوت رجالي هو الأوضح حتى الآن، دُرِّب على نحو 7.7 ساعات. للاستخدام غير التجاري فقط.",
        "aisha": "صوت نسائي درّبه كوكب المكفوفين التقني بوصفة فصيح.",
        "shahrazad": "صوت راوية، دُرِّب على نحو ساعتين ونصف من قراءة عائدة بومعزة لألف ليلة وليلة (ليبريفوكس). صوت بشري حقيقي.",
        "evan": "صوت إنجليزي رجالي يمكن اختياره بدل Bdl. بيانات صوته ملك لشركة IBM، وهو للاستخدام الشخصي غير التجاري فقط.",
        "bassel": "صوت رجالي دُرِّب على نحو 5.9 ساعات قرأها لفصيح المتحدث الأول في FastPitch العربي.",
        "hadi": "صوت رجالي دُرِّب على كلام مستنسخ بنموذج OmniVoice من مجموعة Yahya Alnwsany الصوتية.",
        "rana": "صوت نسائي دُرِّب على نحو سبع ساعات قرأتها لفصيح المتحدثةُ الثانية في نموذج FastPitch العربي من nipponjo، وهي من عائلة صوتَي سامي ونور.",
    ]

    static let french = [
        "aseel": "Voix masculine entraînée par PlanetBlindTech avec la méthode de Fasih, à partir de 12 heures de parole générées avec l’accord de M. Aseel Bashir. C’est la voix par défaut.",
        "riad": "La voix de Riad Assoum, le développeur de Fasih. Environ trois heures et demie de parole ont été générées à partir d’un extrait de sa voix avec SILMA TTS.",
        "elise": "Première voix française de RHVoice, entraînée sur la base de données SIWIS. Fasih la choisit par défaut pour le français.",
        "bdl": "Voix anglaise Bdl de RHVoice (CMU ARCTIC), au même volume qu’Aseel. Fasih la choisit par défaut pour l’anglais."
    ]

    static var frenchInterface: Bool { Bundle.main.preferredLocalizations.first == "fr" }
    static var arabicInterface: Bool { (Locale.preferredLanguages.first ?? "").hasPrefix("ar") }
}

extension VoicePack {
    var localizedDescription: String {
        if VoiceDescriptions.frenchInterface {
            return description_fr ?? VoiceDescriptions.french[id] ?? description
        }
        return VoiceDescriptions.arabicInterface ? (description_ar ?? VoiceDescriptions.arabic[id] ?? description) : description
    }
}

extension FasihVoice {
    var localizedDescription: String {
        if VoiceDescriptions.frenchInterface {
            return descriptionFrench ?? VoiceDescriptions.french[id] ?? description
        }
        return VoiceDescriptions.arabicInterface ? (descriptionArabic ?? VoiceDescriptions.arabic[id] ?? description) : description
    }
}
