# Release Notes

## Fasih 2.2 (12)

Fasih 2.2 brings voice training on Mac, Convert to Audio, optional neural voices, German, Norwegian and Turkish, and more natural reading of Arabic. It includes the latest improvements of Fasih for NVDA.

### Voices

- Train your own Fasih voice on Mac from your recordings, as a compact or premium voice
- Sync the voices you train or install with your other devices using iCloud
- Neural voices: download optional Arabic neural voices by nipponjo. Neural voices are for noncommercial use only
- The info button next to each voice shows its details: size, version, source and license, with its actions in one place
- Voice Networks: a premium voice can learn from its own recordings to join them more naturally. In its details, compare it with and without the network, or delete what it learned
- Premium voices start speaking sooner and no longer pause after the first syllables
- Premium voices say the name of God from their own recordings of it
- Premium voices keep their natural timbre when you change the pitch
- Questions rise at the end and statements fall, even with premium voices
- Premium voices sound smoother, with fewer audible joins
- If a neural voice can’t start, an Arabic voice reads instead
- After you download an Arabic voice, Fasih offers to use it

### Convert to Audio

- Save a document, book or pasted text as an MP3, M4A, WAV or Opus file, with the voice, rate and pitch you choose
- Choose the pause between sentences and between paragraphs
- Listen to the file before you share it
- Supports text, Word, OpenDocument, RTF, EPUB, FictionBook, HTML, Markdown and PDF files
- Converting continues while you use other apps, and after your device sleeps

### Languages

- Fasih can now read German, Norwegian (Bokmål) and Turkish. When you install a voice in one of these languages, Fasih downloads the language too
- Train German, Norwegian and Turkish voices on Mac
- Ordinals such as 21. yüzyıl are read correctly

### Reading Arabic

- Proofreading reads diacritics exactly as written, for lessons, poetry and the Qur’an in the Uthmani script
- New settings choose how numbers, dates, times, prices, abbreviations and honorifics are read
- A word on its own, a menu item or a short line is diacritized more accurately
- If Rawi doesn’t respond, Barq adds the diacritics, so text is never read without them
- Diacritics you type are always kept
- Text in the Qur’anic (Uthmani) spelling is read correctly, such as موسىٰ, الصلوٰة and فى
- The name of God joins the word before it, as in من الله and على الله
- Words such as الاستخدام, لذلك, للناس and الإله are read correctly
- Words such as ووالله and وبالكتاب are read correctly, along with the rest of their line
- The ending of words such as بناءً and خطأً is read
- Prices are read with their minor unit, such as dollars and cents
- The Arabic percent sign (٪), fractions such as ½, and digits in other forms are read as numbers
- Dual nouns written after the number 2, as in messaging apps, are read correctly
- Zero is read as صفر everywhere
- Footnote marks are read apart from their word, and spelled letters keep their diacritic
- Each pronunciation dictionary entry applies once, to the text as written

### English and French

- Ordinals, clock times, and short weekday and month names are read in full, and a time such as 9:30 AM. ends its sentence
- Weekday names are read whole by English and bilingual voices
- Web addresses are read whole, and phrases such as “iPhone 15 Pro” stay in English within Arabic text
- American English reads dates month first, and numbered list items in English are read in English
- Version numbers, keycap emojis and prices are read naturally
- French no longer adds a liaison before an aspirated h

### Welcome and Diagnostics

- A short welcome introduces Fasih, and What’s New appears after each update
- Optional diagnostics help find and fix problems. They never include what Fasih reads, stay on your device, and are shared only if you choose

### Performance and Reliability

- Voice downloads are verified with SHA-256, and damaged files are refused before installing
- A failed download explains why
- If the voice can’t read a sentence, Fasih tries again and continues instead of stopping
- Voice update checks no longer interrupt you with a window
- Fixes an issue where installing a voice from a file with a non-Latin name could remove other voices
- Improves stability with damaged files and unusual speech requests
- Rawi is smaller and faster, and Fasih takes less space

## Fasih 2.1.1 (9)

This update makes Fasih's voices in every language available in the VoiceOver rotor, adjusts the speech volume the way Apple's voices do, and makes speech more reliable.

### VoiceOver

- Fasih’s English and French voices, and voices you download in other languages, are now available in the VoiceOver rotor under their own language
- VoiceOver’s Detect Languages setting now decides who reads other languages: when it’s on, each language is read with the voice chosen for it in the rotor; when it’s off, Fasih reads them with its secondary voice, and bilingual voices read English themselves
- Speech volume now changes the same way as Apple’s voices, all the way down

### Performance and Reliability

- Fixes an issue where speech could stop responding when reading certain numbers
- Fixes brief interruptions in speech
- Improves stability when moving quickly between items and when reading long text

## Fasih 2.1 (8)

Fasih 2.1 introduces Rawi + Barq, a new diacritizer that makes fewer mistakes, more natural reading of Arabic, English and French, smoother premium voices, and support for bilingual voices. You can also install voices from a file, save voices, and manage several voices at once.

### Reading Arabic

- Rawi + Barq is the new default diacritizer and makes fewer mistakes than either one alone. If you used Rawi, Fasih switches you to Rawi + Barq once, and you can choose another diacritizer at any time
- Barq is updated, with fewer mistakes in word endings and about 4,400 new words
- Sentences that end with a question mark sound like questions
- The Qur’an in the Uthmani script is read with the marks of the Mushaf, with pauses at its stopping signs
- In fully vowelled text, such as the Qur’an, poetry and school books, every ending is read as written
- Long sentences without punctuation include short pauses where a reader would take a breath
- About 480 names, places, brands and common dialect words are read with the correct vowels
- Times, durations, ordinals, dates, verification codes, phone numbers, fractions and temperatures are read naturally
- Sentences that begin with punctuation are no longer skipped

### English and French

- English reads prices, dates, units, keyboard shortcuts, web addresses, file names and abbreviations the way a person would
- English and French choose the right pronunciation for words spelled alike, such as “read” in “Read more”
- Larger English and French dictionaries read far more words correctly
- French names single letters correctly when you spell or move by character
- British English is included for British English voices

### Voices

- Premium voices sound smoother, with fewer joins between recordings
- Support for bilingual voices, which read Arabic and English in the same voice without switching
- Install a voice from a file, such as a voice pack you received or made
- Save voices as voice packs to install on another device or to share, including with Fasih on Windows
- Select several voices to download, save or delete them at once. Voices download one after the other

### Mac

- Select several voices with Command or Shift, then Control-click for options
- Install a Voice from a File is available in the File menu and the toolbar
- Voice training is coming soon to Mac, so you can make your own Fasih voice from your recordings

### Performance and Reliability

- English and French load faster and use much less memory
- Fixes an issue where VoiceOver could briefly stop speaking when reading French text with a premium voice
- Words spoken in separate pieces, such as a file name and its position in a list, no longer run together

### Share Your Feedback

Help shape Fasih before its official release on the App Store. Send your feedback and suggestions from the TestFlight app, or take a screenshot while using Fasih and send it with your comments.

## Fasih 2.0 (6)

This update adds Rate Boost for VoiceOver, organizes voices by language, brings a redesigned Voices experience to Mac, and makes voice downloads more reliable.

### VoiceOver

- Rate Boost makes Fasih voices speak 2.5 times faster in VoiceOver and Read & Speak
- Voice quality settings, such as Clarity and Breathiness, apply to VoiceOver immediately

### Voices

- Installed voices and the Voice Store are organized by language
- Search lets you find a language or a voice in your voices and in the Voice Store
- Voice filters are available within each language in the Voice Store
- Voice descriptions appear with each voice and are read by VoiceOver

### Mac

- Voices and the Voice Store each have their own place in the sidebar, with languages listed beside their voices
- Search and filters are in the toolbar
- Double-click a voice to play its sample, press Delete to delete a downloaded voice, or Control-click a voice for more options
- VoiceOver reads the name of each language and voice first, and each button includes the name of its voice, such as "Play Sample, Aseel"
- VoiceOver settings have their own tab in Settings

### Downloads

- Downloads continue where they stopped after the connection is interrupted, instead of starting over
- Without an internet connection, downloads wait and continue automatically when the connection returns
- On iPhone and iPad, a download that stops when you leave Fasih continues when you return
- On Mac, several voices can download at the same time without slowing down Fasih

### Settings

- Simplified settings with clearer descriptions
- Improved layout at larger text sizes

### Share Your Feedback

Help shape Fasih before its official release on the App Store. Send your feedback and suggestions from the TestFlight app, or take a screenshot while using Fasih and send it with your comments.

## Fasih 2.0 (5)

This update adds Rate Boost for VoiceOver, organizes voices by language, and includes other improvements.

### VoiceOver

- Rate Boost makes Fasih voices speak 2.5 times faster in VoiceOver and Read & Speak
- Voice quality settings, such as Clarity and Breathiness, apply to VoiceOver immediately

### Voices

- Installed voices and the Voice Store are organized by language
- Search lets you find a language or a voice in your voices and in the Voice Store
- Voice filters are available within each language in the Voice Store
- Voice descriptions appear with each voice and are read by VoiceOver

### Settings

- Simplified settings with clearer descriptions
- Improved layout at larger text sizes

### Share Your Feedback

Help shape Fasih before its official release on the App Store. Send your feedback and suggestions from the TestFlight app, or take a screenshot while using Fasih and send it with your comments.

## Fasih 2.0 (4)

Fasih 2.0 introduces premium voices made from real recorded speech, a redesigned Voices screen with the new Voice Store, and the Barq 3 diacritizer. This update also includes the following improvements and bug fixes:

- Five premium voices, Aseel, Haytham, Jamal, Leen and Zayd, made from real recordings for the most natural speech.
- Two new voices: Haytham and Leen.
- The new Voice Store, with search by name, filters for premium or compact and male or female voices, and sorting by name or size.
- Play a sample of any voice before you download it.
- Downloaded voices move to Installed Voices, where you can use, update or delete them.
- With VoiceOver, each voice is a single item: double-tap to play or stop its sample, and use its actions to download, update or delete it.
- Words and sentences are highlighted as Fasih’s voices read them in Speak Screen and Speak Selection.
- VoiceOver’s Detect Languages setting now decides who reads other languages: VoiceOver’s own voices when it’s on, Fasih’s voices when it’s off.
- Barq 3, a much faster diacritizer that makes fewer mistakes.
- Voice descriptions appear in Arabic for all voices.
- Words written with letters such as پ, چ and گ are read correctly.
- Fasih checks for enough free space before downloading a voice, and downloaded voices no longer take up space in your iCloud backup.
- Fixes an issue where a sentence could be skipped if it contained an unusual word.
- Fixes an issue that prevented premium voices from installing.

## Fasih 1.0 (3)

This update adds support for iPhone Duo and improves spelling with VoiceOver. It also includes the following improvements and bug fixes:

- Support for iPhone Duo, with a layout that takes advantage of the larger inner display. On iPad, Fasih also shows two columns in landscape.
- Letters are spelled clearly with VoiceOver on iOS 26 and earlier, without "hidden symbol" read around them.
- Invisible characters are never read aloud.
- With Read Other Languages with Fasih turned on, Fasih reads what you type on an English or French keyboard, and reads English and French sentences with the matching voice.
- Percentages and digits are read correctly.
- New voices you download are available in their correct language, and any downloaded voice can play a sample.
- The voice update screen shows each voice's size and download progress.
- The VoiceOver setup guide includes instructions for iPhone Duo.
- Fixes an issue that prevented adding pronunciation dictionary entries on Mac.
- Fixes an issue where Command-W didn't close windows on Mac.
- Fixes an issue where spelling some symbols could stop speech.
- Improves stability.

## Fasih 1.0 (2)

This update fixes an issue that could prevent voices from downloading on iPhone and iPad.

## Fasih 1.0 (1)

The first beta of Fasih: natural Arabic voices for VoiceOver on iPhone, iPad and Mac, with automatic diacritization.

---

# ملاحظات الإصدار

## فصيح 2.1 (8)

يقدّم فصيح 2.1 أداة التشكيل الجديدة «راوي + برق» الأقل أخطاءً، وقراءة أكثر طبيعية للعربية والإنجليزية والفرنسية، وأصواتًا ممتازة أكثر سلاسة، ودعم الأصوات ثنائية اللغة. ويمكنك أيضًا تثبيت الأصوات من ملف، وحفظ الأصوات، وإدارة عدة أصوات معًا.

### قراءة العربية

- «راوي + برق» هي أداة التشكيل الافتراضية الجديدة، وتخطئ أقل من كلٍّ منهما وحده. إذا كنت تستخدم «راوي»، ينقلك فصيح إلى «راوي + برق» مرة واحدة، ويمكنك اختيار أداة تشكيل أخرى في أي وقت
- تحديث «برق» بأخطاء أقل في أواخر الكلمات ونحو ٤٤٠٠ كلمة جديدة
- يرتفع الصوت في نهاية الجمل المنتهية بعلامة الاستفهام، فتُنطق كما تُنطق الأسئلة
- قراءة القرآن الكريم بالرسم العثماني وفق علامات المصحف، مع الوقوف عند علامات الوقف
- في النصوص المشكولة بالكامل، مثل القرآن الكريم والشعر والكتب المدرسية، تُقرأ أواخر الكلمات كما كُتبت
- تتضمن الجمل الطويلة الخالية من علامات الترقيم وقفات قصيرة حيث يتنفس القارئ عادةً
- قراءة نحو ٤٨٠ اسمًا ومكانًا وعلامة تجارية وكلمة عامية شائعة بتشكيل صحيح
- قراءة طبيعية للأوقات والمُدد والأعداد الترتيبية والتواريخ ورموز التحقق وأرقام الهواتف والكسور ودرجات الحرارة
- لم تعد الجمل التي تبدأ بعلامة ترقيم تُتخطّى

### الإنجليزية والفرنسية

- تقرأ الإنجليزية الأسعار والتواريخ والوحدات واختصارات لوحة المفاتيح وعناوين الويب وأسماء الملفات والاختصارات كما يقرؤها الإنسان
- تختار الإنجليزية والفرنسية النطق الصحيح للكلمات المتشابهة في الكتابة، مثل «read» في «Read more»
- قواميس إنجليزية وفرنسية أكبر تقرأ كلمات أكثر بكثير بشكل صحيح
- تنطق الفرنسية أسماء الحروف المفردة بشكل صحيح عند التهجئة أو التنقل حرفًا حرفًا
- تضمين الإنجليزية البريطانية للأصوات الإنجليزية البريطانية

### الأصوات

- أصوات ممتازة أكثر سلاسة، مع وصلات أقل بين التسجيلات
- دعم الأصوات ثنائية اللغة التي تقرأ العربية والإنجليزية بالصوت نفسه دون تبديل
- تثبيت صوت من ملف، مثل حزمة صوت وصلتك أو أعددتها
- حفظ الأصوات حِزمَ أصوات لتثبيتها على جهاز آخر أو لمشاركتها، بما في ذلك مع فصيح على Windows
- تحديد عدة أصوات لتنزيلها أو حفظها أو حذفها معًا، وتُنزَّل الأصوات واحدًا تلو الآخر

### Mac

- حدّد عدة أصوات بالضغط على Command أو Shift، ثم انقر مع الضغط على مفتاح Control لمزيد من الخيارات
- يتوفر «تثبيت صوت من ملف» في قائمة «ملف» وفي شريط الأدوات
- ميزة تدريب الأصوات قادمة قريبًا إلى Mac، لتصنع صوت فصيح خاصًّا بك من تسجيلاتك

### الأداء والموثوقية

- تحميل أسرع للإنجليزية والفرنسية مع استهلاك أقل بكثير للذاكرة
- إصلاح مشكلة قد تجعل التعليق الصوتي يتوقف لحظيًا عند قراءة نص فرنسي بصوت ممتاز
- لم تعد الكلمات المنطوقة على أجزاء، مثل اسم ملف وموقعه في قائمة، تتصل ببعضها

### شاركنا رأيك

يسعدنا أن تشارك في تطوير فصيح قبل إطلاقه رسميًا على App Store. أرسل ملاحظاتك واقتراحاتك من تطبيق TestFlight، أو التقط لقطة شاشة أثناء استخدام فصيح وأرسلها مع تعليقك.

## فصيح 2.0 (6)

يضيف هذا التحديث ميزة التسريع الإضافي إلى التعليق الصوتي، وينظِّم الأصوات حسب اللغة، ويقدِّم تصميمًا جديدًا للأصوات على Mac، ويجعل تنزيل الأصوات أكثر موثوقية.

### التعليق الصوتي

- يجعل التسريع الإضافي أصوات فصيح أسرع بمرتين ونصف في التعليق الصوتي و«القراءة والنطق»
- تُطبَّق إعدادات جودة الصوت، مثل الوضوح والنَّفَس، على التعليق الصوتي فورًا

### الأصوات

- تُنظَّم الأصوات المثبَّتة ومتجر الأصوات حسب اللغة
- يتيح البحث العثور على لغة أو صوت في أصواتك وفي متجر الأصوات
- تتوفر فلاتر الأصوات داخل كل لغة في متجر الأصوات
- يظهر وصف كل صوت مع معلوماته، ويقرؤه التعليق الصوتي

### Mac

- لكلٍّ من الأصوات ومتجر الأصوات مكانه في الشريط الجانبي، وتظهر اللغات بجانب أصواتها
- البحث والفلاتر في شريط الأدوات
- انقر مرتين على صوت لتشغيل عينته، واضغط Delete لحذف صوت منزَّل، وانقر مع الضغط على مفتاح Control لمزيد من الخيارات
- يقرأ التعليق الصوتي اسم كل لغة وكل صوت أولًا، ويحمل كل زر اسم صوته، مثل «تشغيل عينة، أصيل»
- لإعدادات التعليق الصوتي علامة تبويب خاصة في الإعدادات

### التنزيل

- يُستأنف التنزيل من حيث توقف عند انقطاع الاتصال، بدلًا من أن يبدأ من جديد
- عند عدم توفر اتصال بالإنترنت، ينتظر التنزيل ويُستأنف تلقائيًا عند عودة الاتصال
- على iPhone وiPad، يُستأنف التنزيل الذي توقف عند مغادرة فصيح بمجرد العودة إليه
- على Mac، يمكن تنزيل عدة أصوات في الوقت نفسه دون أن يتباطأ فصيح

### الإعدادات

- إعدادات مبسَّطة بأوصاف أوضح
- تحسين العرض مع أحجام النص الكبيرة

### شاركنا رأيك

يسعدنا أن تشارك في تطوير فصيح قبل إطلاقه رسميًا على App Store. أرسل ملاحظاتك واقتراحاتك من تطبيق TestFlight، أو التقط لقطة شاشة أثناء استخدام فصيح وأرسلها مع تعليقك.

## فصيح 2.0 (5)

يضيف هذا التحديث ميزة التسريع الإضافي إلى التعليق الصوتي، وينظِّم الأصوات حسب اللغة، ويتضمن تحسينات أخرى.

### التعليق الصوتي

- يجعل التسريع الإضافي أصوات فصيح أسرع بمرتين ونصف في التعليق الصوتي و«القراءة والنطق»
- تُطبَّق إعدادات جودة الصوت، مثل الوضوح والنَّفَس، على التعليق الصوتي فورًا

### الأصوات

- تُنظَّم الأصوات المثبَّتة ومتجر الأصوات حسب اللغة
- يتيح البحث العثور على لغة أو صوت في أصواتك وفي متجر الأصوات
- تتوفر فلاتر الأصوات داخل كل لغة في متجر الأصوات
- يظهر وصف كل صوت مع معلوماته، ويقرؤه التعليق الصوتي

### الإعدادات

- إعدادات مبسَّطة بأوصاف أوضح
- تحسين العرض مع أحجام النص الكبيرة

### شاركنا رأيك

يسعدنا أن تشارك في تطوير فصيح قبل إطلاقه رسميًا على App Store. أرسل ملاحظاتك واقتراحاتك من تطبيق TestFlight، أو التقط لقطة شاشة أثناء استخدام فصيح وأرسلها مع تعليقك.

## فصيح 2.0 (4)

يقدّم فصيح 2.0 أصواتًا ممتازة مبنية على كلام مسجَّل حقيقي، وشاشة أصوات بتصميم جديد مع متجر الأصوات، وأداة التشكيل برق 3. ويتضمن هذا التحديث أيضًا التحسينات وإصلاحات الأخطاء التالية:

- خمسة أصوات ممتازة: أصيل وهيثم وجمال ولين وزيد، مبنية على تسجيلات حقيقية لنطق أكثر طبيعية.
- صوتان جديدان: هيثم ولين.
- متجر الأصوات الجديد، مع البحث بالاسم، والتصفية حسب الأصوات الممتازة أو المدمجة والرجالية أو النسائية، والترتيب حسب الاسم أو الحجم.
- إمكانية تشغيل عينة من أي صوت قبل تنزيله.
- انتقال الأصوات المنزَّلة إلى «الأصوات المثبَّتة»، حيث يمكنك استخدامها أو تحديثها أو حذفها.
- مع التعليق الصوتي، يصبح كل صوت عنصرًا واحدًا: اضغط عليه مرتين لتشغيل عينته أو إيقافها، واستخدم الإجراءات لتنزيله أو تحديثه أو حذفه.
- إبراز الكلمات والجمل أثناء قراءتها بأصوات فصيح في «نطق الشاشة» و«نطق التحديد».
- أصبح خيار «اكتشاف اللغات» في التعليق الصوتي يحدد من يقرأ اللغات الأخرى: أصوات التعليق الصوتي عند تشغيله، وأصوات فصيح عند إيقافه.
- برق 3، أداة تشكيل أسرع بكثير وأقل أخطاءً.
- عرض وصف كل صوت بالعربية.
- قراءة صحيحة للكلمات المكتوبة بحروف مثل پ وچ وگ.
- التحقق من توفّر مساحة كافية قبل تنزيل أي صوت، وعدم احتساب الأصوات المنزَّلة ضمن نسخة iCloud الاحتياطية.
- إصلاح مشكلة قد تؤدي إلى تخطي جملة كاملة إذا احتوت على كلمة غير مألوفة.
- إصلاح مشكلة كانت تمنع تثبيت الأصوات الممتازة.

## فصيح 1.0 (3)

يضيف هذا التحديث دعم iPhone Duo ويحسّن التهجئة مع التعليق الصوتي. ويتضمن أيضًا التحسينات وإصلاحات الأخطاء التالية:

- دعم iPhone Duo بتصميم يستفيد من الشاشة الداخلية الأكبر، وعرض فصيح في عمودين على iPad في الوضع الأفقي.
- تهجئة واضحة للحروف مع التعليق الصوتي في iOS 26 والإصدارات الأقدم، دون قراءة عبارة "رمز مخفي" حولها.
- عدم نطق الرموز غير المرئية أبدًا.
- عند تشغيل "قراءة اللغات الأخرى بفصيح"، يقرأ فصيح ما تكتبه بلوحة المفاتيح الإنجليزية أو الفرنسية، ويقرأ الجمل الإنجليزية والفرنسية بالصوت المناسب.
- قراءة صحيحة للنسب المئوية والأرقام.
- توفّر الأصوات الجديدة التي تنزّلها بلغتها الصحيحة، وإمكانية تشغيل عينة من أي صوت منزَّل.
- عرض حجم كل صوت وتقدّم تنزيله في شاشة تحديث الأصوات.
- تعليمات خاصة بـ iPhone Duo في دليل إعداد التعليق الصوتي.
- إصلاح مشكلة كانت تمنع إضافة مدخلات إلى قاموس النطق على Mac.
- إصلاح مشكلة كانت تمنع إغلاق النوافذ بالأمر Command-W على Mac.
- إصلاح مشكلة قد توقف النطق عند تهجئة بعض الرموز.
- تحسين الثبات.

## فصيح 1.0 (2)

يصلح هذا التحديث مشكلة قد تمنع تنزيل الأصوات على iPhone وiPad.

## فصيح 1.0 (1)

الإصدار التجريبي الأول من فصيح: أصوات عربية طبيعية للتعليق الصوتي على iPhone وiPad وMac، مع تشكيل تلقائي.
