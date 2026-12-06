"""Arabic translations of Fasih's interface, in formal Arabic with Apple's own Arabic names for
system features (التعليق الصوتي، الصوت الأساسي، إضافة صوت في الدوَّار، القراءة والنطق…).
make_catalog.py turns this into App/Fasih/Localizable.xcstrings.

A value is either a string or, for a string with a count, a dict of Arabic plural forms
(zero, one, two, few, many, other). EN_PLURALS holds the English singular forms."""

# English forms for strings that vary with a count (the key is the "other" form).
EN_PLURALS = {
    "%lld Voices": {"one": "%lld Voice", "other": "%lld Voices"},
    "%lld Results": {"one": "%lld Result", "other": "%lld Results"},
    "Imported %lld entries.": {"one": "Imported %lld entry.", "other": "Imported %lld entries."},
    "%lld Fasih voices are ready to use.": {"one": "%lld Fasih voice is ready to use.",
                                           "other": "%lld Fasih voices are ready to use."},
    # Fasih 2.1: several voices at once, voice files
    "Download %lld Voices": {"one": "Download %lld Voice", "other": "Download %lld Voices"},
    "Save %lld Voices": {"one": "Save %lld Voice", "other": "Save %lld Voices"},
    "Save %lld Voices…": {"one": "Save %lld Voice…", "other": "Save %lld Voices…"},
    "Delete %lld Voices": {"one": "Delete %lld Voice", "other": "Delete %lld Voices"},
    "Delete %lld Voices…": {"one": "Delete %lld Voice…", "other": "Delete %lld Voices…"},
    "Delete %lld Voices?": {"one": "Delete %lld Voice?", "other": "Delete %lld Voices?"},
    "%lld voices were deleted.": {"one": "%lld voice was deleted.", "other": "%lld voices were deleted."},
    "%lld voices were saved.": {"one": "%lld voice was saved.", "other": "%lld voices were saved."},
    "%lld voices will download one after the other.": {"one": "%lld voice will download.",
                                                      "other": "%lld voices will download one after the other."},
    "Preparing %lld voices…": {"one": "Preparing %lld voice…", "other": "Preparing %lld voices…"},
}

AR = {
    # --- counts (Arabic plural forms) ---
    "%lld Voices": {
        "zero": "لا توجد أصوات", "one": "صوت واحد", "two": "صوتان",
        "few": "%lld أصوات", "many": "%lld صوتًا", "other": "%lld صوت"},
    "%lld Results": {
        "zero": "لا توجد نتائج", "one": "نتيجة واحدة", "two": "نتيجتان",
        "few": "%lld نتائج", "many": "%lld نتيجة", "other": "%lld نتيجة"},
    "Imported %lld entries.": {
        "zero": "لم يُستورد أي مدخل.", "one": "تم استيراد مدخل واحد.", "two": "تم استيراد مدخلين.",
        "few": "تم استيراد %lld مدخلات.", "many": "تم استيراد %lld مدخلًا.", "other": "تم استيراد %lld مدخل."},
    "%lld Fasih voices are ready to use.": {
        "zero": "لا توجد أصوات فصيح جاهزة للاستخدام.",
        "one": "صوت واحد من أصوات فصيح جاهز للاستخدام.",
        "two": "صوتان من أصوات فصيح جاهزان للاستخدام.",
        "few": "%lld أصوات من أصوات فصيح جاهزة للاستخدام.",
        "many": "%lld صوتًا من أصوات فصيح جاهزة للاستخدام.",
        "other": "%lld صوت من أصوات فصيح جاهزة للاستخدام."},

    # --- formats ---
    "%@ %@": "%1$@ %2$@",
    "%@ (%@)": "%1$@ (%2$@)",
    "%@ of %@": "%1$@ من %2$@",
    "%@ complete": "اكتمل %@",
    "%@ per second": "%@ في الثانية",
    "%@ remaining": "يتبقى %@",
    "%@, pronounced %@": "%1$@، يُنطق %2$@",
    "Step %lld: %@": "الخطوة %1$lld: %2$@",
    "Version %@ (%@)": "الإصدار %1$@ (%2$@)",
    "Version %@ · %@": "الإصدار %1$@ · %2$@",
    "Download size: %@ — your voices keep working while they update.": "حجم التنزيل: %@، وتبقى أصواتك تعمل أثناء تحديثها.",
    "Updating…": "جارٍ التحديث…",
    "Updated": "تم التحديث",
    "Finished in %@.": "اكتمل خلال %@.",

    # --- app and sections ---
    "Fasih": "فصيح",
    "Listen": "استماع",
    "Voices": "الأصوات",
    "Diacritize": "تشكيل",
    "Dictionary": "القاموس",
    "Settings": "الإعدادات",
    "Speech": "التكلم",
    "Stop Speaking": "إيقاف التكلم",
    "About Fasih": "حول فصيح",
    "Check for Voice Updates…": "البحث عن تحديثات الأصوات…",
    "New Entry…": "مدخل جديد…",
    "Open…": "فتح…",
    "Save…": "حفظ…",
    "Import Dictionary…": "استيراد القاموس…",
    "Export Dictionary…": "تصدير القاموس…",
    "Use Fasih with VoiceOver": "استخدام فصيح مع التعليق الصوتي",
    "Use Fasih with VoiceOver…": "استخدام فصيح مع التعليق الصوتي…",
    "Use Fasih with %@": "استخدام فصيح مع %@",
    "Set Up Fasih": "إعداد فصيح",

    # --- common actions ---
    "Add": "إضافة",
    "Cancel": "إلغاء",
    "Clear": "مسح",
    "Clear Text": "مسح النص",
    "Copied": "تم النسخ",
    "Copy": "نسخ",
    "Delete": "حذف",
    "Done": "تم",
    "Download": "تنزيل",
    "Edit": "تعديل",
    "Edit…": "تعديل…",
    "More": "المزيد",
    "OK": "موافق",
    "Paste": "لصق",
    "Play": "تشغيل",
    "Play Sample": "تشغيل عينة",
    "Plays a sample.": "يشغّل عينة.",
    "Search": "بحث",
    "Share": "مشاركة",
    "Speak": "نطق",
    "Stop": "إيقاف",
    "Stops speaking.": "يوقف النطق.",
    "Speaks the text with the selected voice.": "ينطق النص بالصوت المحدد.",
    "Update": "تحديث",
    "Opens the website.": "يفتح موقع الويب.",

    # --- Listen ---
    "Arabic voices for VoiceOver, with automatic diacritization": "أصوات عربية للتعليق الصوتي، مع تشكيل تلقائي",
    "Fasih. Arabic voices for VoiceOver, with automatic diacritization": "فصيح. أصوات عربية للتعليق الصوتي، مع تشكيل تلقائي",
    "Try a Voice": "تجربة صوت",
    "Text": "النص",
    "Sample Text": "نصوص للتجربة",
    "Greeting": "تحية",
    "News": "خبر",
    "Poetry": "شعر",
    "Screen Reader": "قارئ الشاشة",
    "Arabic and English": "العربية والإنجليزية",
    "Numbers and Dates": "الأعداد والتواريخ",
    "Fasih Is Ready for VoiceOver": "فصيح جاهز للتعليق الصوتي",
    "To use Fasih with VoiceOver, choose a Fasih voice in the VoiceOver settings on this %@.":
        "لاستخدام فصيح مع التعليق الصوتي، اختر أحد أصوات فصيح في إعدادات التعليق الصوتي على %@.",
    "Fasih’s Voices Are Not Available Yet": "أصوات فصيح غير متاحة بعد",
    "If they don’t appear in the VoiceOver settings after a moment, open Fasih again or restart your %@.":
        "إذا لم تظهر في إعدادات التعليق الصوتي بعد لحظات، فافتح فصيح مرة أخرى أو أعِد تشغيل %@.",
    "Checking Voices…": "جارٍ التحقق من الأصوات…",
    "Reading": "القراءة",

    # --- Voices ---
    "Installed Voices": "الأصوات المثبَّتة",
    "Arabic voices are available to VoiceOver and %@ on this %@. English and French voices read the parts of a text that are not in Arabic.":
        "تتوفر الأصوات العربية للتعليق الصوتي ولميزة %1$@ على %2$@. وتقرأ الأصوات الإنجليزية والفرنسية أجزاء النص غير العربية.",
    "Arabic voices are available to VoiceOver and %@ on this Mac.":
        "تتوفر الأصوات العربية للتعليق الصوتي ولميزة %@ على هذا الـ Mac.",
    "Premium voices are made of real recorded speech and take more space. Compact voices are smaller and quicker to download.":
        "الأصوات الممتازة مبنية على كلام مسجَّل حقيقي وتشغل مساحة أكبر، أما الأصوات المدمجة فأصغر حجمًا وأسرع تنزيلًا.",
    "Try Again": "إعادة المحاولة",
    "Delete…": "حذف…",
    "%@, %@": "%1$@، %2$@",
    "Waiting for Network…": "بانتظار الشبكة…",
    "Rawi + Barq": "راوي + برق",
    "Delete Voice": "حذف الصوت",
    "Delete “%@”?": "هل تريد حذف \"%@\"؟",
    "You can download it again at any time.": "يمكنك تنزيله مرة أخرى في أي وقت.",
    "Used in This App": "مستخدم في هذا التطبيق",
    "Use in This App": "استخدام في هذا التطبيق",
    "Fasih now speaks with %@ in this app.": "أصبح فصيح يتحدث بصوت %@ في هذا التطبيق.",
    "Included": "مضمَّن",
    "Female": "نسائي",
    "Male": "رجالي",
    "Installing %@": "جارٍ تثبيت %@",
    "Downloading %@": "يجري تنزيل %@",
    "Update Available": "يتوفر تحديث",
    "Loading…": "جارٍ التحميل…",
    "These voices are made by their authors and listed in the RHVoice Voice Manager catalog by Alexander Linkov.":
        "صنع هذه الأصوات مؤلفوها، وهي مدرجة في فهرس مدير أصوات RHVoice من إعداد Alexander Linkov.",
    "%@ is ready to use.": "أصبح الصوت %@ جاهزًا للاستخدام.",
    "%@ is ready to use. You can now choose it as the secondary voice.":
        "أصبح الصوت %@ جاهزًا للاستخدام. يمكنك الآن اختياره صوتًا ثانويًا.",
    "%@ couldn’t be downloaded. %@": "تعذّر تنزيل %1$@. %2$@",
    "%@ was deleted.": "تم حذف الصوت %@.",
    "Download canceled.": "تم إلغاء التنزيل.",
    "The download was canceled.": "تم إلغاء التنزيل.",
    "The downloaded file is damaged. Try downloading it again.": "الملف الذي تم تنزيله تالف. حاول تنزيله مرة أخرى.",
    "The server returned error %lld. Try again later.": "أعاد الخادم الخطأ %lld. حاول مرة أخرى لاحقًا.",
    "The list of voices couldn’t be updated. Check your internet connection. The voices known to this version of Fasih are shown.":
        "تعذّر تحديث قائمة الأصوات. تحقق من اتصالك بالإنترنت. تُعرض الأصوات المعروفة لهذا الإصدار من فصيح.",
    "The RHVoice voice catalog couldn’t be loaded. Check your internet connection and try again.":
        "تعذّر تحميل فهرس أصوات RHVoice. تحقق من اتصالك بالإنترنت وحاول مرة أخرى.",

    # --- Voices: the list, the voice store, other languages ---
    "Voice Store": "متجر الأصوات",
    "You can download it again at any time from the Voice Store.": "يمكنك تنزيله مرة أخرى في أي وقت من متجر الأصوات.",
    "used in this app": "مستخدم في هذا التطبيق",
    "Playing": "قيد التشغيل",
    "Stop Sample": "إيقاف العينة",
    "Stops the sample.": "يوقف العينة.",
    "Loading Sample…": "جارٍ تحميل العينة…",
    "Downloading": "جارٍ التنزيل",
    "Installing…": "جارٍ التثبيت…",
    "Downloads the voice.": "ينزّل الصوت.",
    "Cancel Download": "إلغاء التنزيل",
    "Cancel Update": "إلغاء التحديث",
    "Voice Type": "نوع الصوت",
    "All": "الكل",
    "Filter": "تصفية",
    "Gender": "الجنس",
    "Sort By": "الترتيب حسب",
    "Name": "الاسم",
    "Size": "الحجم",
    "Sorted by Size": "مرتبة حسب الحجم",
    "Show All Voices": "عرض كل الأصوات",
    "Search by Name": "البحث بالاسم",
    "No Voices": "لا توجد أصوات",
    "No voice matches these filters.": "لا يوجد صوت يطابق عوامل التصفية هذه.",
    "All Voices Downloaded": "تم تنزيل كل الأصوات",
    "The voices of this language are among your installed voices.": "أصوات هذه اللغة ضمن أصواتك المثبَّتة.",
    "Premium voices are made of real recorded speech and take more space. Compact voices are smaller and quicker to download. All Arabic voices speak at the same rate and volume, so you can switch between them without adjusting VoiceOver again.":
        "الأصوات الممتازة مبنية على كلام مسجَّل حقيقي وتشغل مساحة أكبر، أما الأصوات المدمجة فأصغر حجمًا وأسرع تنزيلًا. وتتحدث الأصوات العربية جميعها بالسرعة ومستوى الصوت نفسيهما، لذا يمكنك التبديل بينها دون إعادة ضبط التعليق الصوتي.",

    # --- VoiceOver: other languages ---

    # --- Diacritize ---
    "Text to Diacritize": "النص المراد تشكيله",
    "Diacritizer": "أداة التشكيل",
    "Rawi": "راوي",
    "Keep Existing Diacritics": "الإبقاء على التشكيل الموجود",
    "Diacritizing…": "جارٍ التشكيل…",
    "Progress": "التقدم",
    "Result": "النتيجة",
    "Diacritized Text": "النص المشكول",
    "The File Couldn’t Be Opened": "تعذّر فتح الملف",
    "Stopped. The text diacritized so far is in the result.": "تم الإيقاف. النص الذي شُكِّل حتى الآن موجود في النتيجة.",

    # --- Dictionary ---
    "Pronunciation Dictionary": "قاموس النطق",
    "No Entries": "لا توجد مدخلات",
    "Add a word or phrase as it is written, and how Fasih should say it.":
        "أضف كلمة أو عبارة كما تُكتب، وكيف ينبغي أن ينطقها فصيح.",
    "Add Entry": "إضافة مدخل",
    "Edit Entry": "تعديل المدخل",
    "Edits the entry.": "يعدّل المدخل.",
    "Entry deleted.": "تم حذف المدخل.",
    "Entries match the word with or without diacritics, and with و ف ب ل ك attached, but never inside a longer word.":
        "تُطابق المدخلات الكلمة بتشكيل أو دونه، ومع اتصال و ف ب ل ك بها، ولا تُطابق أبدًا جزءًا من كلمة أطول.",
    "Word or Phrase": "الكلمة أو العبارة",
    "Pronunciation": "طريقة النطق",
    "As written": "كما تُكتب",
    "As it should be spoken": "كما ينبغي أن تُنطق",
    "Add diacritics to the pronunciation wherever they change how the word is read.":
        "أضف علامات التشكيل إلى طريقة النطق حيثما تغيّر قراءة الكلمة.",
    "Import or Export": "استيراد أو تصدير",
    "The file does not contain any dictionary entries.": "لا يحتوي الملف على أي مدخلات للقاموس.",

    # --- Settings ---
    "Voice": "الصوت",
    "Secondary Voice": "الصوت الثانوي",
    "Automatic": "تلقائي",
    "Speech in This App": "النطق في هذا التطبيق",
    "Speaking Rate": "سرعة الكلام",
    "Rate Boost": "تسريع إضافي",
    "Pitch": "حدة الصوت",
    "Volume": "مستوى الصوت",
    "Voice Quality": "جودة الصوت",
    "Clarity": "الوضوح",
    "Breathiness": "النَّفَس",
    "Natural (Recommended)": "طبيعي (مستحسن)",
    "Less": "أقل",
    "Low": "منخفض",
    "Very Low": "منخفض جدًا",
    "Sharpening": "زيادة الحدّة",
    "Modulation Postfilter": "المرشِّح اللاحق للتعديل",
    "Consonant Repair": "إصلاح الحروف الصامتة",
    "Read Emoji and Symbols": "قراءة الرموز التعبيرية والرموز",
    "Pausal Form at Sentence End": "الوقف في نهاية الجملة",
    "Full Case Endings": "الإعراب الكامل",
    "Mixed Arabic and Latin Text": "النص العربي واللاتيني المختلط",
    "Prefer Arabic": "تفضيل العربية",
    "Prefer Secondary Voice": "تفضيل الصوت الثانوي",
    "Latin text is read as written by the secondary voice.": "يُقرأ النص اللاتيني كما هو مكتوب بالصوت الثانوي.",
    "Numbers, symbols and Roman numerals are read in Arabic.": "تُقرأ الأعداد والرموز والأرقام الرومانية بالعربية.",
    "Numbers are also read by the secondary voice.": "تُقرأ الأعداد أيضًا بالصوت الثانوي.",
    "Trim Leading Silence": "حذف الصمت في البداية",
    "VoiceOver": "التعليق الصوتي",
    "Check for Voice Updates Automatically": "البحث عن تحديثات الأصوات تلقائيًا",
    "Check for Voice Updates": "البحث عن تحديثات الأصوات",
    "Fasih checks once a day, when the app opens, for newer versions of the voices you downloaded.":
        "يبحث فصيح مرة واحدة يوميًا، عند فتح التطبيق، عن إصدارات أحدث من الأصوات التي نزّلتها.",
    "Reset Settings": "إعادة تعيين الإعدادات",
    "Reset Settings…": "إعادة تعيين الإعدادات…",
    "Reset all settings to their defaults?": "هل تريد إعادة تعيين جميع الإعدادات إلى قيمها الافتراضية؟",
    "Your voices and your pronunciation dictionary will not be affected.": "لن تتأثر أصواتك ولا قاموس النطق.",

    # --- updates ---
    "Voice Updates": "تحديثات الأصوات",
    "Voice Updates Available": "تتوفر تحديثات للأصوات",
    "Update Voices": "تحديث الأصوات",
    "Your voices are up to date.": "أصواتك محدَّثة.",
    "Fasih couldn’t check for voice updates. Check your internet connection and try again.":
        "تعذّر على فصيح البحث عن تحديثات الأصوات. تحقق من اتصالك بالإنترنت وحاول مرة أخرى.",

    # --- Use Fasih with VoiceOver (Apple's Arabic labels) ---
    "Read & Speak": "القراءة والنطق",
    "Spoken Content": "المحتوى المنطوق",
    "Open Settings, tap Accessibility, tap VoiceOver, then tap Speech.":
        "افتح الإعدادات، واضغط على تسهيلات الاستخدام، ثم اضغط على التعليق الصوتي، ثم اضغط على النطق.",
    "Open Settings, tap Accessibility in the sidebar, tap VoiceOver, then tap Speech.":
        "افتح الإعدادات، واضغط على تسهيلات الاستخدام في الشريط الجانبي، ثم اضغط على التعليق الصوتي، ثم اضغط على النطق.",
    "Tap the name of the current primary voice, then tap Voice.":
        "اضغط على اسم الصوت الأساسي الحالي، ثم اضغط على الصوت.",
    "Tap Voice.": "اضغط على الصوت.",
    "Choose a Fasih voice, such as Aseel (Fasih).": "اختر أحد أصوات فصيح، مثل أصيل (فصيح).",
    "Tap Add Rotor Voice, tap Arabic, then choose a Fasih voice, such as Aseel (Fasih).":
        "اضغط على إضافة صوت في الدوَّار، ثم اضغط على العربية، ثم اختر أحد أصوات فصيح، مثل أصيل (فصيح).",
    "Tap Add New Language, tap Arabic, then choose a Fasih voice, such as Aseel (Fasih).":
        "اضغط على إضافة لغة جديدة، ثم اضغط على العربية، ثم اختر أحد أصوات فصيح، مثل أصيل (فصيح).",
    "Turn on Detect Languages.": "شغِّل اكتشاف اللغات.",
    "Your %@ uses a language other than Arabic, so Fasih is added as an additional voice. With Detect Languages on, VoiceOver reads Arabic text with Fasih and other text with its usual voice.":
        "يستخدم %@ لغة غير العربية، لذا يُضاف فصيح صوتًا إضافيًا. وعند تشغيل اكتشاف اللغات، يقرأ التعليق الصوتي النص العربي بفصيح، والنصوص الأخرى بصوته المعتاد.",
    "Choose Apple menu, then System Settings. Click Accessibility in the sidebar, click VoiceOver, then click Open VoiceOver Utility.":
        "اختر قائمة Apple، ثم إعدادات النظام. انقر على تسهيلات الاستخدام في الشريط الجانبي، ثم انقر على التعليق الصوتي، ثم انقر على فتح أداة التعليق الصوتي.",
    "In VoiceOver Utility, click the Speech category, then click Voices.":
        "في أداة التعليق الصوتي، انقر على فئة التكلم، ثم انقر على الأصوات.",
    "Click the name of the primary voice, click Voice, then click a Fasih voice, such as Aseel (Fasih). Click Done.":
        "انقر على اسم الصوت الأساسي، ثم انقر على الصوت، ثم انقر على أحد أصوات فصيح، مثل أصيل (فصيح). ثم انقر على تم.",
    "Click the Add button, click Arabic in the sidebar, then click a Fasih voice, such as Aseel (Fasih). Click Done.":
        "انقر على الزر إضافة، ثم انقر على العربية في الشريط الجانبي، ثم انقر على أحد أصوات فصيح، مثل أصيل (فصيح). ثم انقر على تم.",
    "Click the Default Voice pop-up menu, then choose a Fasih voice, such as Aseel (Fasih).":
        "انقر على القائمة المنبثقة \"الصوت الافتراضي\"، ثم اختر أحد أصوات فصيح، مثل أصيل (فصيح).",
    "Open VoiceOver Utility": "فتح أداة التعليق الصوتي",
    "Open Settings, tap Accessibility, then tap %@.": "افتح الإعدادات، واضغط على تسهيلات الاستخدام، ثم اضغط على %@.",
    "Open Settings, tap Accessibility in the sidebar, then tap %@.":
        "افتح الإعدادات، واضغط على تسهيلات الاستخدام في الشريط الجانبي، ثم اضغط على %@.",
    "Tap Voices, tap Arabic, then choose a Fasih voice.": "اضغط على الأصوات، ثم اضغط على العربية، ثم اختر أحد أصوات فصيح.",
    "Choose Apple menu, then System Settings. Click Accessibility in the sidebar, then click %@.":
        "اختر قائمة Apple، ثم إعدادات النظام. انقر على تسهيلات الاستخدام في الشريط الجانبي، ثم انقر على %@.",
    "Click the System voice pop-up menu, then choose a Fasih voice. If it isn’t listed, click the Info button next to System voice, then choose Arabic.":
        "انقر على القائمة المنبثقة \"صوت النظام\"، ثم اختر أحد أصوات فصيح. وإذا لم يكن مدرجًا، فانقر على الزر معلومات بجوار \"صوت النظام\"، ثم اختر العربية.",
    "Open Accessibility Settings": "فتح إعدادات تسهيلات الاستخدام",
    "%@ reads selected text or the whole screen aloud.": "تقرأ ميزة %@ النص المحدد أو الشاشة بأكملها بصوت مسموع.",
    "Turn VoiceOver On or Off": "تشغيل التعليق الصوتي أو إيقافه",
    "Press Command-F5. On a Mac or Magic Keyboard with Touch ID, you can also hold down Command while you quickly press Touch ID three times.":
        "اضغط على command-F5. وعلى Mac أو لوحة مفاتيح ماجيك المزودة ببصمة الإصبع، يمكنك أيضًا الضغط مطولًا على مفتاح command ثم الضغط بسرعة على بصمة الإصبع ثلاث مرات.",
    "Ask Siri to “Turn on VoiceOver,” or triple-click the side button if you set up the Accessibility Shortcut.":
        "اطلب من Siri: \"شغِّل التعليق الصوتي\"، أو انقر ثلاث مرات على الزر الجانبي إذا كنت قد أعددت اختصار تسهيلات الاستخدام.",
    "Ask Siri to “Turn on VoiceOver,” or triple-click the Home button if you set up the Accessibility Shortcut.":
        "اطلب من Siri: \"شغِّل التعليق الصوتي\"، أو انقر ثلاث مرات على زر الشاشة الرئيسية إذا كنت قد أعددت اختصار تسهيلات الاستخدام.",
    "Ask Siri to “Turn on VoiceOver,” or triple-click the top button if you set up the Accessibility Shortcut.":
        "اطلب من Siri: \"شغِّل التعليق الصوتي\"، أو انقر ثلاث مرات على الزر العلوي إذا كنت قد أعددت اختصار تسهيلات الاستخدام.",
    "Ask Siri to “Turn on VoiceOver,” or triple-click the side button if you set up the Accessibility Shortcut. On iPhone Duo, the side button is the Touch ID button on the right edge, above Camera Control. The volume buttons are on the top edge.":
        "اطلب من Siri: \"شغِّل التعليق الصوتي\"، أو انقر ثلاث مرات على الزر الجانبي إذا كنت قد أعددت اختصار تسهيلات الاستخدام. في iPhone Duo، الزر الجانبي هو زر بصمة الإصبع على الحافة اليمنى، فوق التحكم بالكاميرا، أما أزرار مستوى الصوت فعلى الحافة العلوية.",
    "On iPhone Duo, the tab bar and the buttons of each screen are along the side of the screen next to the front camera. When it’s open in portrait, they are at the top and bottom, as on other iPhone models.":
        "في iPhone Duo، يكون شريط علامات التبويب وأزرار كل شاشة على جانب الشاشة المجاور للكاميرا الأمامية. وعندما يكون مفتوحًا في الوضع الرأسي، تكون في أعلى الشاشة وأسفلها كما في طرز iPhone الأخرى.",
    "Good to Know": "معلومات مفيدة",
    "The dictionary has no entries to export.": "لا توجد في القاموس مدخلات لتصديرها.",
    "There is no result to save yet.": "لا توجد نتيجة لحفظها بعد.",
    "VoiceOver sets the speaking rate, pitch and volume. Fasih’s own settings, such as the diacritizer and voice quality, apply to VoiceOver as soon as you change them.":
        "يحدد التعليق الصوتي سرعة الكلام وحدة الصوت ومستواه. أما إعدادات فصيح الخاصة، مثل أداة التشكيل وجودة الصوت، فتُطبَّق على التعليق الصوتي فور تغييرها.",
    "Words in your pronunciation dictionary are pronounced your way wherever Fasih speaks.":
        "تُنطق الكلمات الموجودة في قاموس النطق بطريقتك أينما تحدّث فصيح.",
    "Voices you download are available to VoiceOver right away.": "تتوفر الأصوات التي تنزّلها للتعليق الصوتي على الفور.",
    "Troubleshooting": "حل المشكلات",
    "If Fasih’s voices don’t appear, open Fasih, wait a moment, then check again. Restarting your %@ also refreshes the list of voices.":
        "إذا لم تظهر أصوات فصيح، فافتح فصيح وانتظر قليلًا، ثم تحقق مرة أخرى. كما تؤدي إعادة تشغيل %@ إلى تحديث قائمة الأصوات.",
    "Fasih’s voices also work on the Lock Screen, even before you unlock your %@ for the first time after it restarts.":
        "تعمل أصوات فصيح أيضًا على شاشة القفل، حتى قبل أن تفتح قفل %@ لأول مرة بعد إعادة تشغيله.",

    # --- Privacy Policy ---
    "Privacy Policy": "سياسة الخصوصية",
    "Data Fasih Collects": "البيانات التي يجمعها فصيح",
    "Fasih does not collect, store on any server, sell or share any personal information. It has no accounts, no advertising, no analytics and no tracking.":
        "لا يجمع فصيح أي معلومات شخصية، ولا يخزّنها على أي خادم، ولا يبيعها ولا يشاركها. ليس فيه حسابات ولا إعلانات ولا تحليلات ولا تتبّع.",
    "On Your Device": "على جهازك",
    "Text you speak, diacritize or open in Fasih is processed entirely on your device and is never sent anywhere.":
        "النص الذي تنطقه أو تشكّله أو تفتحه في فصيح يُعالَج بالكامل على جهازك ولا يُرسَل إلى أي مكان.",
    "Speech for VoiceOver and other system features is generated on your device by Fasih’s speech extension.":
        "الكلام الذي يولّده فصيح للتعليق الصوتي وميزات النظام الأخرى يُولَّد على جهازك بواسطة امتداد النطق في فصيح.",
    "Your settings and your pronunciation dictionary are stored on your device, in a container shared only by the Fasih app and its speech extension. Deleting the app deletes them.":
        "إعداداتك وقاموس النطق محفوظة على جهازك، في حاوية لا يشاركها إلا تطبيق فصيح وامتداد النطق الخاص به، وتُحذف بحذف التطبيق.",
    "Network Use": "استخدام الشبكة",
    "It also checks, once a day or when you ask, whether newer versions of the voices you downloaded are available. You can turn this off in Settings.":
        "ويبحث أيضًا، مرة يوميًا أو عند طلبك، عن إصدارات أحدث من الأصوات التي نزّلتها، ويمكنك إيقاف ذلك من الإعدادات.",
    "These requests contain no personal information. The servers that host these files may keep standard connection logs, such as IP addresses, under their own privacy policies.":
        "لا تتضمن هذه الطلبات أي معلومات شخصية. وقد تحتفظ الخوادم التي تستضيف هذه الملفات بسجلات اتصال معتادة، مثل عناوين IP، وفق سياسات الخصوصية الخاصة بها.",
    "Fasih collects no information from anyone, including children. If this policy changes, the updated version is published with a new date.":
        "لا يجمع فصيح أي معلومات من أي شخص، بمن فيهم الأطفال. وإذا تغيّرت هذه السياسة، تُنشر النسخة المحدّثة بتاريخ جديد.",
    "Contact: Abdulmajeed Almarzoqi": "التواصل: Abdulmajeed Almarzoqi",

    # --- About ---
    "Acknowledgments": "شكر وتقدير",
    "Developer": "المطوِّر",
    "Developer of Fasih for iPhone, iPad and Mac: the app and its system voices for VoiceOver.":
        "مطوِّر فصيح لأجهزة iPhone وiPad وMac: التطبيق وأصواته في النظام للتعليق الصوتي.",
    "Licenses": "التراخيص",
    "Barq": "برق",
    "RHVoice Voice Manager": "مدير أصوات RHVoice",
    "The Rawi v3 diacritizer by TigreGotico, fine-tuned for Fasih. Apache-2.0.":
        "أداة التشكيل راوي (الإصدار 3) من TigreGotico، بعد تحسينها لفصيح. الترخيص: Apache-2.0.",
    "By Riad Assoum: reading of Arabic numbers, dates and currencies, and keeping the diacritics you type.":
        "من تطوير Riad Assoum: قراءة الأعداد والتواريخ والعملات العربية، والحفاظ على علامات التشكيل التي تكتبها.",
    "By Olga Yakovleva and contributors, with the English voice Bdl (CMU ARCTIC). LGPL. The WORLD vocoder is by Masanori Morise. BSD.":
        "من تطوير Olga Yakovleva والمساهمين، ويتضمن الصوت الإنجليزي Bdl (من CMU ARCTIC). الترخيص: LGPL. ومُرمِّز WORLD الصوتي من تطوير Masanori Morise، بترخيص BSD.",
    "The voice catalog by Alexander Linkov, used for voices in other languages.":
        "فهرس الأصوات من إعداد Alexander Linkov، ومنه تأتي أصوات اللغات الأخرى.",
    "Each voice is made from public recordings or synthetic speech and has its own license, listed in Fasih’s documentation. Nabil is for noncommercial use only. Evan’s voice data belongs to IBM and is for personal, noncommercial use only.":
        "صُنع كل صوت من تسجيلات عامة أو من كلام مُولَّد، ولكل صوت ترخيصه الخاص المذكور في وثائق فصيح. صوت نبيل للاستخدام غير التجاري فقط. وبيانات صوت إيفان مملوكة لشركة IBM، وهو للاستخدام الشخصي غير التجاري فقط.",
    # --- Fasih 2.0: premium voices, Barq 3, online samples ---
    "Arabic voices for VoiceOver, built on the RHVoice engine: compact voices of statistical speech synthesis (HTS models and the WORLD vocoder), premium voices of real recordings joined unit by unit, and neural diacritization.":
        "أصوات عربية للتعليق الصوتي مبنية على محرك RHVoice: أصوات مدمجة بتوليد كلام إحصائي (نماذج HTS ومُرمِّز WORLD الصوتي)، وأصوات ممتازة من تسجيلات حقيقية تُوصَل مقطعًا مقطعًا، مع تشكيل بالشبكات العصبية.",
    "By Riad Assoum: the voices, the premium voices’ unit-selection engine, the Arabic and French languages for RHVoice, the training recipe and the engine improvements. GPL-3.0.":
        "من تطوير Riad Assoum: الأصوات، ومحرك الأصوات الممتازة الذي يختار المقاطع ويصلها، واللغتان العربية والفرنسية في RHVoice، وطريقة التدريب، وتحسينات المحرك. الترخيص: GPL-3.0.",
    "Barq 3, the tashkeel engine by PlanetBlindTech, written by Shamseddin. GPL-3.0.":
        "برق 3، محرك التشكيل من كوكب المكفوفين التقني، من برمجة Shamseddin. الترخيص: GPL-3.0.",
    "The default pronunciation dictionary, the names of emoji and symbols, text cleanup and the audio filter design (rhvoice-arabic, GPL-3.0), the voices Zayd, Reem, Aisha and Aseel, and the Aseel and Leen datasets they published for BayanTTS.":
        "قاموس النطق الافتراضي، وأسماء الرموز التعبيرية والرموز، وتنقية النص، وتصميم مرشِّح الصوت (rhvoice-arabic، الترخيص: GPL-3.0)، والأصوات زيد وريم وعائشة وأصيل، ومجموعتا بيانات أصيل ولين اللتان نشروهما لمشروع BayanTTS.",
    "The audio codec of the premium voices’ recordings, by the Xiph.Org Foundation and contributors. BSD.":
        "ترميز الصوت الذي تُحفظ به تسجيلات الأصوات الممتازة، من مؤسسة Xiph.Org والمساهمين. الترخيص: BSD.",
    "Changes the premium voices’ rate and pitch, by Bill Cox. Apache-2.0. Also miniz, by Rich Geldreich. MIT.":
        "يغيّر سرعة الأصوات الممتازة وحدّتها، من تطوير Bill Cox. الترخيص: Apache-2.0. ومعه miniz من تطوير Rich Geldreich، بترخيص MIT.",
    "Fasih connects to the internet only to download the voices you choose, and the list of available voices, from the Fasih project’s releases on GitHub and from the RHVoice voice catalog, and to play, when you ask, the sample published with a voice.":
        "لا يتصل فصيح بالإنترنت إلا لتنزيل الأصوات التي تختارها، وقائمة الأصوات المتاحة، من إصدارات مشروع فصيح على GitHub ومن فهرس أصوات RHVoice، ولتشغيل العينة المنشورة مع الصوت حين تطلبها.",
    "Last updated: November 29, 2026":
        "آخر تحديث: ٢٩ نوفمبر ٢٠٢٦",
    "Premium":
        "ممتاز",
    "Compact":
        "مدمج",
    "The sample couldn’t be downloaded. Check your internet connection.":
        "تعذّر تنزيل العينة. تحقّق من اتصالك بالإنترنت.",
    "There isn’t enough storage for %@. It needs about %@.":
        "لا تتوفر مساحة تخزين كافية لـ %1$@، إذ يحتاج إلى نحو %2$@.",

    # --- Settings footers (Apple's style: what the option does, in a sentence or two) ---
    "The secondary voice reads text in other languages. Automatic chooses a voice in the language of your %@, or English.":
        "يقرأ الصوت الثانوي النصوص المكتوبة بلغات أخرى. ويختار الخيار «تلقائي» صوتًا بلغة %@، أو الإنجليزية.",
    "These settings apply only to speech in Fasih. VoiceOver uses its own speaking rate, pitch and volume.":
        "تُطبَّق هذه الإعدادات على النطق في فصيح فقط، إذ يستخدم التعليق الصوتي سرعة الكلام وحدة الصوت ومستواه الخاصة به.",
    "Voice quality settings apply to compact voices in Fasih and VoiceOver. Premium voices use their recordings unchanged.":
        "تُطبَّق إعدادات جودة الصوت على الأصوات المدمجة في فصيح وفي التعليق الصوتي، أما الأصوات الممتازة فتستخدم تسجيلاتها دون تغيير.",
    "Makes the voice sound livelier and less muffled.":
        "يجعل الصوت أكثر حيوية وأقل كتمًا.",
    "Reduces the breathy sound of ق, ط and ش. The voice may sound slightly muffled.":
        "يقلّل صوت النَّفَس عند نطق ق وط وش، وقد يبدو الصوت مكتومًا قليلًا.",
    "Rawi + Barq makes the fewest mistakes, and Barq is the fastest. Diacritics that you type are always kept.":
        "يخطئ «راوي + برق» أقل من غيره، و«برق» هو الأسرع. وتبقى الحركات التي تكتبها دائمًا.",
    "When Full Case Endings is on, every case ending is pronounced, as in classical Arabic.":
        "عند تشغيل «الإعراب الكامل»، تُنطق علامات الإعراب كلها كما في القراءة الفصحى المتأنية.",
    "When Rate Boost is on, Fasih voices speak 2.5 times faster in VoiceOver and %@.":
        "عند تشغيل «تسريع إضافي»، تصبح أصوات فصيح أسرع بمرتين ونصف في التعليق الصوتي وفي «%@».",
    "When Detect Languages is on in VoiceOver Speech settings, VoiceOver reads other languages with its own voices. When it’s off, Fasih reads them.":
        "عند تشغيل «اكتشاف اللغات» في إعدادات النطق في التعليق الصوتي، يقرأ التعليق الصوتي اللغات الأخرى بأصواته الخاصة، وعند إيقافه يقرؤها فصيح.",
    "When Detect Languages is on in VoiceOver, VoiceOver reads other languages with its own voices. When it’s off, Fasih reads them.":
        "عند تشغيل «اكتشاف اللغات» في التعليق الصوتي، يقرأ التعليق الصوتي اللغات الأخرى بأصواته الخاصة، وعند إيقافه يقرؤها فصيح.",

    # --- Voices by language ---
    "Search Languages or Voices": "البحث في اللغات أو الأصوات",
    "Languages": "اللغات",
    "Download voices in Arabic and other languages.": "نزّل أصواتًا بالعربية وبلغات أخرى.",
    "Voices you download in this language appear here.": "تظهر هنا الأصوات التي تنزّلها بهذه اللغة.",
    "Every voice is on this device. A voice you delete comes back here.":
        "جميع الأصوات موجودة على هذا الجهاز، وأي صوت تحذفه يعود إلى هنا.",
    "Fasih Voices": "أصوات فصيح",
    "RHVoice Voices": "أصوات RHVoice",

    # --- Fasih 2.1: several voices at once (Select), Install a Voice from a File, Save ---
    "%lld Selected": {"zero": 'لم يُحدَّد أي صوت', "one": 'صوت واحد محدد', "two": 'صوتان محددان', "few": '%lld أصوات محددة', "many": '%lld صوتًا محددًا', "other": '%lld صوت محدد'},
    "Download %lld Voices": {"zero": 'تنزيل', "one": 'تنزيل صوت واحد', "two": 'تنزيل صوتين', "few": 'تنزيل %lld أصوات', "many": 'تنزيل %lld صوتًا', "other": 'تنزيل %lld صوت'},
    "Save %lld Voices": {"zero": 'حفظ', "one": 'حفظ صوت واحد', "two": 'حفظ صوتين', "few": 'حفظ %lld أصوات', "many": 'حفظ %lld صوتًا', "other": 'حفظ %lld صوت'},
    "Save %lld Voices…": {"zero": 'حفظ…', "one": 'حفظ صوت واحد…', "two": 'حفظ صوتين…', "few": 'حفظ %lld أصوات…', "many": 'حفظ %lld صوتًا…', "other": 'حفظ %lld صوت…'},
    "Delete %lld Voices": {"zero": 'حذف', "one": 'حذف صوت واحد', "two": 'حذف صوتين', "few": 'حذف %lld أصوات', "many": 'حذف %lld صوتًا', "other": 'حذف %lld صوت'},
    "Delete %lld Voices…": {"zero": 'حذف…', "one": 'حذف صوت واحد…', "two": 'حذف صوتين…', "few": 'حذف %lld أصوات…', "many": 'حذف %lld صوتًا…', "other": 'حذف %lld صوت…'},
    "Delete %lld Voices?": {"zero": 'هل تريد الحذف؟', "one": 'هل تريد حذف صوت واحد؟', "two": 'هل تريد حذف صوتين؟', "few": 'هل تريد حذف %lld أصوات؟', "many": 'هل تريد حذف %lld صوتًا؟', "other": 'هل تريد حذف %lld صوت؟'},
    "%lld voices were deleted.": {"zero": 'لم يُحذف أي صوت.', "one": 'تم حذف صوت واحد.', "two": 'تم حذف صوتين.', "few": 'تم حذف %lld أصوات.', "many": 'تم حذف %lld صوتًا.', "other": 'تم حذف %lld صوت.'},
    "%lld voices were saved.": {"zero": 'لم يُحفظ أي صوت.', "one": 'تم حفظ صوت واحد.', "two": 'تم حفظ صوتين.', "few": 'تم حفظ %lld أصوات.', "many": 'تم حفظ %lld صوتًا.', "other": 'تم حفظ %lld صوت.'},
    "%lld voices will download one after the other.": {"zero": 'لا توجد أصوات للتنزيل.', "one": 'سيُنزَّل صوت واحد.', "two": 'سيُنزَّل الصوتان واحدًا تلو الآخر.', "few": 'ستُنزَّل %lld أصوات واحدًا تلو الآخر.', "many": 'سيُنزَّل %lld صوتًا واحدًا تلو الآخر.', "other": 'سيُنزَّل %lld صوت واحدًا تلو الآخر.'},
    "Preparing %lld voices…": {"zero": 'جارٍ التجهيز…', "one": 'جارٍ تجهيز صوت واحد…', "two": 'جارٍ تجهيز صوتين…', "few": 'جارٍ تجهيز %lld أصوات…', "many": 'جارٍ تجهيز %lld صوتًا…', "other": 'جارٍ تجهيز %lld صوت…'},
    "Select": "تحديد",
    "Select All": "تحديد الكل",
    "Deselect All": "إلغاء تحديد الكل",
    "Selects the voice.": "يحدد الصوت.",
    "Deselects the voice.": "يلغي تحديد الصوت.",
    "Waiting to Download": "بانتظار التنزيل",
    "You can download them again at any time.": "يمكنك تنزيلها مرة أخرى في أي وقت.",
    "Save Voice": "حفظ الصوت",
    "Save Voice…": "حفظ الصوت…",
    "Preparing %@…": "جارٍ تجهيز %@…",
    "Preparing Voices…": "جارٍ تجهيز الأصوات…",
    "%@ was saved.": "تم حفظ %@.",
    "The Voices Couldn’t Be Saved": "تعذّر حفظ الأصوات",
    "Save keeps voices as voice packs (.zip), to install on another device or to share; Fasih on Windows installs them too.":
        "يحفظ «حفظ» الأصوات حِزمَ أصوات (‎.zip) لتثبيتها على جهاز آخر أو لمشاركتها، ويثبّتها فصيح على Windows أيضًا.",
    "Several voices download one after the other. Save keeps Fasih voices as voice packs (.zip), to install on another device or to share; Fasih on Windows installs them too.":
        "تُنزَّل الأصوات المتعددة واحدًا تلو الآخر. ويحفظ «حفظ» أصوات فصيح حِزمَ أصوات (‎.zip) لتثبيتها على جهاز آخر أو لمشاركتها، ويثبّتها فصيح على Windows أيضًا.",
    "Install a Voice from a File": "تثبيت صوت من ملف",
    "Install a Voice from a File…": "تثبيت صوت من ملف…",
    "Install a voice pack (.zip), official or not, or a voice saved as an NVDA add-on":
        "تثبيت حزمة صوت (‎.zip) رسمية أو غير رسمية، أو صوت محفوظ إضافةً لـ NVDA",
    "Reading the File…": "جارٍ قراءة الملف…",
    "Install": "تثبيت",
    "Replace": "استبدال",
    "Install “%@”?": "هل تريد تثبيت \"%@\"؟",
    "Replace “%@”?": "هل تريد استبدال \"%@\"؟",
    "Language: %@": "اللغة: %@",
    "Quality: %@": "الجودة: %@",
    "Size: %@": "الحجم: %@",
    "Made by: %@": "من إعداد: %@",
    "Source of the recordings: %@": "مصدر التسجيلات: %@",
    "Licence: %@": "الترخيص: %@",
    "British English": "الإنجليزية البريطانية",
    "A voice with this name is already installed. The new one replaces it.":
        "يوجد صوت مثبَّت بهذا الاسم، وسيحلّ الجديد محلّه.",
    "The voice is installed on this device.": "سيُثبَّت الصوت على هذا الجهاز.",
    "Another voice named %@ is already on this device. Delete it first, or rename this voice.":
        "يوجد على هذا الجهاز صوت آخر باسم %@. احذفه أولًا، أو غيِّر اسم هذا الصوت.",
    "The Voice Couldn’t Be Installed": "تعذّر تثبيت الصوت",
    "This file is not a voice: it is not a zip file.": "هذا الملف ليس صوتًا: إنه ليس ملف zip.",
    "No voice was found in this file (it has no voice.info).": "لم يُعثر على صوت في هذا الملف (لا يحتوي على voice.info).",
    "This voice speaks %@, a language Fasih doesn’t have.": "هذا الصوت يتحدث %@، وهي لغة غير موجودة في فصيح.",
    "This voice is incomplete: it has neither a voice model nor recordings.":
        "هذا الصوت غير مكتمل: لا يحتوي على نموذج صوتي ولا على تسجيلات.",
}
