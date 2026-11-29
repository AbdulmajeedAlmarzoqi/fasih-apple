"""Arabic translations of Fasih's interface, in formal Arabic with Apple's own Arabic names for
system features (التعليق الصوتي، الصوت الأساسي، إضافة صوت في الدوَّار، القراءة والنطق…).
make_catalog.py turns this into App/Fasih/Localizable.xcstrings.

A value is either a string or, for a string with a count, a dict of Arabic plural forms
(zero, one, two, few, many, other). EN_PLURALS holds the English singular forms."""

# English forms for strings that vary with a count (the key is the "other" form).
EN_PLURALS = {
    "%lld Voices": {"one": "%lld Voice", "other": "%lld Voices"},
    "Imported %lld entries.": {"one": "Imported %lld entry.", "other": "Imported %lld entries."},
    "%lld Fasih voices are ready to use.": {"one": "%lld Fasih voice is ready to use.",
                                           "other": "%lld Fasih voices are ready to use."},
}

AR = {
    # --- counts (Arabic plural forms) ---
    "%lld Voices": {
        "zero": "لا توجد أصوات", "one": "صوت واحد", "two": "صوتان",
        "few": "%lld أصوات", "many": "%lld صوتًا", "other": "%lld صوت"},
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
    "Voices in Other Languages": "أصوات بلغات أخرى",
    "RHVoice voices for other languages. An installed voice reads text in its language as the secondary voice.":
        "أصوات RHVoice للغات الأخرى. يقرأ الصوت المثبَّت النصوص المكتوبة بلغته بوصفه صوتًا ثانويًا.",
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
    "Other Languages": "لغات أخرى",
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
    "More Voices": "مزيد من الأصوات",
    "Voice Store": "متجر الأصوات",
    "Fasih’s Arabic voices, compact and premium. Play a sample of any voice before you download it.":
        "أصوات فصيح العربية، المدمجة والممتازة. استمع إلى عينة من أي صوت قبل تنزيله.",
    "You can download it again at any time from the Voice Store.": "يمكنك تنزيله مرة أخرى في أي وقت من متجر الأصوات.",
    "used in this app": "مستخدم في هذا التطبيق",
    "Playing": "قيد التشغيل",
    "Stop Sample": "إيقاف العينة",
    "Stops the sample.": "يوقف العينة.",
    "Loading Sample…": "جارٍ تحميل العينة…",
    "Description": "الوصف",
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
    "Search Languages": "البحث في اللغات",
    "No Voices": "لا توجد أصوات",
    "No voice matches these filters.": "لا يوجد صوت يطابق عوامل التصفية هذه.",
    "All Voices Downloaded": "تم تنزيل كل الأصوات",
    "Every Fasih voice is on this device. A voice you delete comes back here.":
        "كل أصوات فصيح موجودة على هذا الجهاز، وأي صوت تحذفه يعود إلى هنا.",
    "The voices of this language are among your installed voices.": "أصوات هذه اللغة ضمن أصواتك المثبَّتة.",
    "Premium voices are made of real recorded speech and take more space. Compact voices are smaller and quicker to download. All Arabic voices speak at the same rate and volume, so you can switch between them without adjusting VoiceOver again.":
        "الأصوات الممتازة مبنية على كلام مسجَّل حقيقي وتشغل مساحة أكبر، أما الأصوات المدمجة فأصغر حجمًا وأسرع تنزيلًا. وتتحدث الأصوات العربية جميعها بالسرعة ومستوى الصوت نفسيهما، لذا يمكنك التبديل بينها دون إعادة ضبط التعليق الصوتي.",

    # --- VoiceOver: other languages ---
    "VoiceOver’s Detect Languages setting (in VoiceOver’s Speech settings) decides who reads English, French and other languages. When it is on, VoiceOver switches to its own voice for each language. When it is off, Fasih reads them with its voices for those languages, including what you type.":
        "يحدد خيار «اكتشاف اللغات» (في إعدادات الكلام في التعليق الصوتي) مَن يقرأ الإنجليزية والفرنسية وغيرهما من اللغات. فعند تشغيله، ينتقل التعليق الصوتي إلى صوته الخاص بكل لغة، وعند إيقافه، يقرؤها فصيح بأصواته لهذه اللغات، بما فيها ما تكتبه.",
    "VoiceOver’s Detect Languages setting decides who reads English, French and other languages. When it is on, VoiceOver switches to its own voice for each language. When it is off, Fasih reads them with its voices for those languages, including what you type.":
        "يحدد خيار «اكتشاف اللغات» في التعليق الصوتي مَن يقرأ الإنجليزية والفرنسية وغيرهما من اللغات. فعند تشغيله، ينتقل التعليق الصوتي إلى صوته الخاص بكل لغة، وعند إيقافه، يقرؤها فصيح بأصواته لهذه اللغات، بما فيها ما تكتبه.",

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
    "Fasih reads Arabic with the selected voice and everything else with the secondary voice. Automatic uses a voice in the language of this %@ when one is installed, and English otherwise. To read Latin text in French, choose Elise. VoiceOver’s own voice is chosen in the VoiceOver settings.":
        "يقرأ فصيح النص العربي بالصوت المحدد، وما سواه بالصوت الثانوي. ويستخدم الخيار \"تلقائي\" صوتًا بلغة جهاز %@ إن كان مثبَّتًا، وإلا فالصوت الإنجليزي. لقراءة النص اللاتيني بالفرنسية، اختر إليز. أما صوت التعليق الصوتي نفسه فيُختار من إعدادات التعليق الصوتي.",
    "Speech in This App": "النطق في هذا التطبيق",
    "Speaking Rate": "سرعة الكلام",
    "Rate Boost": "تسريع إضافي",
    "Pitch": "حدة الصوت",
    "Volume": "مستوى الصوت",
    "These settings apply when Fasih speaks in this app. VoiceOver uses its own speaking rate, pitch and volume.":
        "تنطبق هذه الإعدادات عندما يتحدث فصيح في هذا التطبيق. أما التعليق الصوتي فيستخدم سرعة الكلام وحدة الصوت ومستواه الخاصة به.",
    "Voice Quality": "جودة الصوت",
    "Clarity": "الوضوح",
    "Breathiness": "النَّفَس",
    "Natural (Recommended)": "طبيعي (مستحسن)",
    "Less": "أقل",
    "Low": "منخفض",
    "Very Low": "منخفض جدًا",
    "Sharpening": "زيادة الحدّة",
    "Makes the voice sound crisper.": "يجعل الصوت أكثر صفاءً.",
    "Modulation Postfilter": "المرشِّح اللاحق للتعديل",
    "Restores some of the natural movement of the voice, so it sounds livelier and less muffled.":
        "يعيد جزءًا من الحركة الطبيعية للصوت، فيبدو أكثر حيوية وأقل كتمًا.",
    "Consonant Repair": "إصلاح الحروف الصامتة",
    "Removes the breathy noise some voices make on ق ط ش. The voice may sound slightly muffled.":
        "يزيل صوت النَّفَس الذي تُصدره بعض الأصوات عند نطق ق ط ش، وقد يصبح الصوت مكتومًا قليلًا.",
    "Preparing Voices…": "جارٍ تجهيز الأصوات…",
    "Read Emoji and Symbols": "قراءة الرموز التعبيرية والرموز",
    "Pausal Form at Sentence End": "الوقف في نهاية الجملة",
    "Reads the last word of each sentence in its pausal form (waqf).": "يقرأ آخر كلمة في كل جملة بالوقف.",
    "Full Case Endings": "الإعراب الكامل",
    "Reads every case ending, as in classical recitation. When this is off, case endings inside a phrase are dropped, as in everyday reading.":
        "يقرأ علامات الإعراب كاملةً كما في القراءة الفصحى المتأنية. وعند إيقاف هذا الخيار، تُحذف علامات الإعراب داخل العبارة كما في القراءة المعتادة.",
    "Mixed Arabic and Latin Text": "النص العربي واللاتيني المختلط",
    "Prefer Arabic": "تفضيل العربية",
    "Prefer Secondary Voice": "تفضيل الصوت الثانوي",
    "Latin text is read as written by the secondary voice.": "يُقرأ النص اللاتيني كما هو مكتوب بالصوت الثانوي.",
    "Numbers, symbols and Roman numerals are read in Arabic.": "تُقرأ الأعداد والرموز والأرقام الرومانية بالعربية.",
    "Numbers are also read by the secondary voice.": "تُقرأ الأعداد أيضًا بالصوت الثانوي.",
    "Trim Leading Silence": "حذف الصمت في البداية",
    "Shortens the silence before speech to 5 milliseconds, so speech starts sooner.":
        "يقصّر الصمت الذي يسبق الكلام إلى ٥ أجزاء من الألف من الثانية، فيبدأ الكلام أسرع.",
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
    "English and French words in an Arabic sentence are read by Fasih’s secondary voice, without a pause.":
        "تُقرأ الكلمات الإنجليزية والفرنسية داخل الجملة العربية بالصوت الثانوي في فصيح دون توقف.",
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
    "Rawi is the default diacritizer. Barq 3, by PlanetBlindTech, is many times faster, and in Fasih’s tests it makes fewer mistakes on modern sentences, news and classical text. Diacritics you type yourself are always kept.":
        "راوي هو أداة التشكيل الافتراضية، أما برق 3 من كوكب المكفوفين التقني فأسرع منه بأضعاف، ويخطئ أقل منه في الجمل الحديثة والأخبار والنصوص التراثية في اختبارات فصيح. ويُحتفظ دائمًا بعلامات التشكيل التي تكتبها بنفسك.",
    "Clarity sets how strongly the postfilter sharpens the voice. Changes are applied to all compact voices, including VoiceOver’s, a moment after you make them. Premium voices speak their recordings as they are.":
        "يحدد الوضوح شدة تأثير المرشِّح اللاحق في صفاء الصوت. وتُطبَّق التغييرات على جميع الأصوات المدمجة، بما فيها أصوات التعليق الصوتي، بعد لحظات من إجرائها. أما الأصوات الممتازة فتنطق تسجيلاتها كما هي.",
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

}
