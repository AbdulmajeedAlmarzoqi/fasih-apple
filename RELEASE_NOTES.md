# Release Notes

## Fasih 3.2 (18)

Fasih 3.2 introduces Tiny-voca voices, with 139 voices in Arabic and 19 other languages, including support for Saudi, Egyptian, and Levantine Arabic. You can now adjust the secondary voice’s speed independently and choose which voice reads numbers and symbols. Fasih is also available in French.

This update also includes the latest improvements from the Fasih add-on for NVDA to Arabic, English, and French pronunciation, along with performance, stability, and accessibility improvements.

### Tiny-voca Voices

- Choose from 139 voices across 39 lightweight models.
- Listen to Arabic text in Saudi, Egyptian, and Levantine dialects.
- Read Arabic and English in the same sentence with a single bilingual voice.
- Customize dialect diacritics and voice liveliness.
- Use Persian and Urdu voices as primary voices.
- Discover new models automatically in the Voice Store.

### Voices

- Download Saleh and Tameem in Arabic, Nadine in French, and the premium version of Elise.
- Adjust the secondary voice’s speed independently of the primary voice.
- Choose which voice reads numbers, punctuation, and symbols.
- Enjoy more natural pronunciation with premium voices, particularly for individual letters and word endings.
- Experience more consistent volume when switching between Fasih and RHVoice voices.

### Voice Store

- Filter voices by gender, voice type, and installation status.
- Sort voices by name, number of downloads, release date, or download size.
- View each voice’s download size and number of downloads.
- Save compact and premium voices as voice packs or NVDA add-ons, including voices you train or install from a file.

### Reading Arabic

- More accurate automatic diacritization with the latest version of Barq.
- Fully diacritized words are read as written.
- Improved reading of the Qur’an across different writing traditions, including Uthmani script and Warsh, with better handling of pause marks and opening letters.
- More accurate reading of numeric Hijri and Gregorian dates.
- Improved pronunciation of words with unwritten long vowels, such as أهذا and الرحمن.
- Improved reading of Arabic abbreviations and emoji.
- Improved reading of Arabic text copied from PDF files.

### Reading English and French

- Words with multiple pronunciations are read according to their context.
- Improved reading of numbers, dates, times, prices, and phone numbers.
- More accurate pronunciation of English and French words and individual letters.
- More natural rhythm for French voices.

### Accessibility

- Faster response when navigating with VoiceOver.
- Improved navigation and access to voice actions in the Voice Store.
- Improved reading of multilingual text and switching between voices.
- Better support for larger text sizes.

### Performance and Stability

- Speech starts more quickly.
- Reduced memory usage, particularly with premium voices.
- Improved reliability when resuming downloads and audio conversions.
- Improved voice syncing with iCloud.
- Additional performance improvements, stability enhancements, and bug fixes.

[Full release notes in English, Arabic, and French](docs/releases/3.2.md).

## Fasih 3.0.2 (16)

Fasih 3.0.2 reads Arabic letters, phrases and dates more accurately, and gives its voices better intonation. It also includes the latest improvements from the Fasih add-on for NVDA, along with performance and stability improvements.

### Reading Arabic

- A letter on its own is read by its name, such as المحور ص and ش.ق.ز
- A phrase such as لوحة المفاتيح is pronounced to suit its sentence
- A date written with its time, such as 2026-12-19T10:30, is read in words
- The fourth item of a lettered list is read as the letter د, not as “doctor”

### Voices

- Fasih’s compact voices say an exclamation with its own intonation
- English compact voices raise their pitch at the end of a question
- Neural and Phonon voices now follow VoiceOver’s pitch changes, such as for capital letters
- English neural and Phonon voices read a name such as package.json without a pause

### Voice training on Mac

- A connecting hamza written with its vowel, such as اُكْتُبْ, is learned as it was read

The GitHub release's notes, in English and Arabic: [docs/releases/3.0.2.md](docs/releases/3.0.2.md).

## Fasih 3.0.1 (15)

Fasih 3.0.1 adds Khaled, a new Arabic neural voice, with settings for neural voices, and reads Arabic more accurately. It also includes the latest improvements from the Fasih add-on for NVDA, along with performance and stability improvements.

### Voices

- Download Khaled (beta), a neural voice made by Riad Assoum, from the Voice Store, for noncommercial use
- Choose the noise reduction and the maximum model speed of neural voices in Settings
- Neural voices now follow the pitch you choose, as Fasih’s other voices do
- Wait Before Speaking keeps speech from breaking on slower devices, and is now available for neural voices too
- Neural and Phonon voices read long sentences without extra pauses
- Clearer messages when a voice can’t be downloaded

### Reading Arabic

- Words written without their hamza, as in messages, are pronounced correctly
- Dates such as 2026/12/19, times such as 3:30 PM, and temperatures such as 12°C are read in words
- Words in Qur’anic spelling are read more accurately

### Convert to Audio

- Conversions are faster on Mac, and give way to what you do meanwhile

The GitHub release's notes, in English and Arabic: [docs/releases/3.0.1.md](docs/releases/3.0.1.md).

## Fasih 3.0 (14)

Fasih 3.0 brings voice training on Mac, Convert to Audio, neural and Phonon voices, and three new languages. It also includes the latest improvements from the Fasih add-on for NVDA, along with performance and stability improvements.

### Voices

- Train your own voice on Mac from your recordings, as a compact or premium voice
- Sync the voices you train or install across your devices with iCloud
- Download Arabic neural voices from the Voice Store, for noncommercial use
- Download Phonon voices by Gradium in Arabic and 14 other languages, for noncommercial use
- Add a Phonon voice of your own from a file, such as one you made in Gradium Studio
- Share a voice file with Fasih from another app, such as a messaging app, to install it
- Premium voices can learn from their own recordings to sound more natural
- Premium voices start speaking sooner and keep their natural sound when you change the pitch
- Premium voices end a word at a pause more naturally, such as words ending in ta marbuta
- Each kind of voice has its own place in the Voice Store: Fasih, neural, Phonon and RHVoice voices
- The info button next to each voice shows its details, such as its size, version and license

### Convert to Audio

- Save a document, book or text as an audio file in MP3, M4A, WAV or Opus format
- Continue a conversion that was interrupted from where it stopped
- Listen to the file before you share it

### Languages

- Fasih now reads German, Norwegian (Bokmål) and Turkish

### Reading Arabic

- Proofreading reads diacritics exactly as written, for lessons, poetry and the Qur’an
- Choose how numbers, dates, times, prices and abbreviations are read
- Short text, such as a single word or a menu item, is diacritized more accurately
- The name of God and words in Qur’anic spelling are read more accurately

### Diagnostics

- Optional diagnostics help find and fix problems. They never include what Fasih reads, and are shared only if you choose

The GitHub release's notes, in English and Arabic: [docs/releases/3.0.md](docs/releases/3.0.md).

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

## فصيح 3.0.2 (16)

يقرأ فصيح 3.0.2 الحروف والعبارات والتواريخ العربية بدقة أعلى، ويحسّن تنغيم أصواته. ويتضمن أيضًا أحدث تحسينات إضافة فصيح لـ NVDA، إلى جانب تحسينات في الأداء والثبات.

### قراءة العربية

- يُقرأ الحرف المنفرد باسمه، مثل: المحور ص، وش.ق.ز
- تُنطق عبارة مثل «لوحة المفاتيح» بما يناسب جملتها
- يُقرأ بالكلمات التاريخ المكتوب مع وقته، مثل 2026-12-19T10:30
- يُقرأ البند الرابع في القائمة المرتبة بالحروف «دال»، لا «دكتور»

### الأصوات

- تنطق أصوات فصيح المدمجة جملة التعجب بتنغيمها الخاص
- ترفع الأصوات الإنجليزية المدمجة طبقتها في نهاية السؤال
- تتبع الأصوات العصبية وأصوات Phonon الآن تغييرات طبقة الصوت من VoiceOver، كما عند الأحرف الكبيرة
- تقرأ الأصوات الإنجليزية العصبية وأصوات Phonon الإنجليزية اسمًا مثل package.json بلا وقفة

### تدريب الأصوات على Mac

- تُتعلَّم همزة الوصل المكتوبة بحركتها، مثل «اُكْتُبْ»، كما قُرئت

## فصيح 3.0.1 (15)

يضيف فصيح 3.0.1 صوت خالد العصبي وإعدادات للأصوات العصبية، ويقرأ العربية بدقة أعلى. ويتضمن أيضًا أحدث تحسينات إضافة فصيح لـ NVDA، إلى جانب تحسينات في الأداء والثبات.

### الأصوات

- نزِّل صوت خالد العصبي (تجريبي)، من إعداد رياض أَسُّوم، من متجر الأصوات، للاستخدام غير التجاري
- اختر خفض التشويش وأقصى سرعة للنموذج في الأصوات العصبية من الإعدادات
- أصبحت الأصوات العصبية تتبع طبقة الصوت التي تختارها، كأصوات فصيح الأخرى
- يمنع «الانتظار قبل النطق» تقطّع الكلام على الأجهزة الأبطأ، وأصبح متاحًا للأصوات العصبية أيضًا
- تقرأ الأصوات العصبية وأصوات Phonon الجمل الطويلة بلا وقفات زائدة
- رسائل أوضح عند تعذّر تنزيل صوت

### قراءة العربية

- نطق صحيح للكلمات المكتوبة بلا همزة، كما في الرسائل
- تُقرأ بالكلمات التواريخ مثل 2026/12/19، والأوقات مثل 3:30 PM، ودرجات الحرارة مثل 12°C
- قراءة أدق للكلمات المكتوبة بالرسم العثماني

### التحويل إلى صوت

- أصبح التحويل أسرع على Mac، ولا يبطئ ما تعمل عليه أثناءه

## فصيح 3.0 (14)

يقدّم فصيح 3.0 تدريب الأصوات على Mac، والتحويل إلى صوت، والأصوات العصبية وأصوات Phonon، وثلاث لغات جديدة. ويتضمن أيضًا أحدث تحسينات إضافة فصيح لـ NVDA، إلى جانب تحسينات في الأداء والثبات.

### الأصوات

- درِّب صوتك الخاص على Mac من تسجيلاتك، صوتًا مدمجًا أو ممتازًا
- زامِن الأصوات التي تدرّبها أو تثبّتها عبر أجهزتك باستخدام iCloud
- نزِّل أصواتًا عربية عصبية من متجر الأصوات، للاستخدام غير التجاري
- نزِّل أصوات Phonon من Gradium بالعربية و14 لغة أخرى، للاستخدام غير التجاري
- أضف صوت Phonon خاصًا بك من ملف، مثل صوت أنشأته في Gradium Studio
- شارِك ملف صوت مع فصيح من تطبيق آخر، مثل تطبيقات المراسلة، لتثبيته
- يمكن للأصوات الممتازة أن تتعلّم من تسجيلاتها لتصبح أكثر طبيعية
- تبدأ الأصوات الممتازة النطق أسرع، وتحتفظ بنبرتها الطبيعية عند تغيير طبقة الصوت
- تنتهي الكلمات عند الوقف بشكل أكثر طبيعية في الأصوات الممتازة، مثل المنتهية بتاء مربوطة
- لكل نوع من الأصوات مكانه في متجر الأصوات: أصوات فصيح والأصوات العصبية وأصوات Phonon وأصوات RHVoice
- يعرض زر المعلومات بجانب كل صوت تفاصيله، مثل حجمه وإصداره وترخيصه

### التحويل إلى صوت

- احفظ المستند أو الكتاب أو النص في ملف صوتي بصيغة MP3 أو M4A أو WAV أو Opus
- تابع التحويل من حيث توقّف إذا انقطع
- استمع إلى الملف قبل مشاركته

### اللغات

- أصبح فصيح يقرأ الألمانية والنرويجية (بوكمول) والتركية

### قراءة العربية

- يقرأ «تدقيق التشكيل» الحركات كما كُتبت تمامًا، للدروس والشعر والقرآن الكريم
- اختر طريقة قراءة الأعداد والتواريخ والأوقات والأسعار والاختصارات
- تشكيل أدق للنصوص القصيرة، مثل الكلمة المنفردة أو عنصر القائمة
- قراءة أدق للفظ الجلالة وللكلمات المكتوبة بالرسم العثماني

### التشخيص

- يساعد التشخيص الاختياري في اكتشاف المشكلات وإصلاحها، ولا يتضمن أبدًا ما يقرؤه فصيح، ولا يُشارَك إلا إذا اخترت ذلك

## فصيح 2.1.1 (9)

يجعل هذا التحديث أصوات فصيح بكل اللغات متاحة في دوّار التعليق الصوتي، ويغيّر مستوى صوت النطق كما تفعل أصوات Apple، ويجعل النطق أكثر موثوقية.

### التعليق الصوتي

- أصبحت أصوات فصيح الإنجليزية والفرنسية، والأصوات التي تنزّلها بلغات أخرى، متاحة في دوّار التعليق الصوتي ضمن لغاتها
- أصبح إعداد «اكتشاف اللغات» في التعليق الصوتي يحدد من يقرأ اللغات الأخرى: عند تشغيله تُقرأ كل لغة بالصوت المختار لها في الدوّار، وعند إيقافه يقرؤها فصيح بالصوت الثانوي، وتقرأ الأصوات ثنائية اللغة الإنجليزية بنفسها
- أصبح مستوى صوت النطق يتغيّر بالطريقة نفسها التي تتغيّر بها أصوات Apple، حتى أدنى المستويات

### الأداء والموثوقية

- يعالج مشكلة قد تؤدي إلى توقّف النطق عن الاستجابة عند قراءة بعض الأرقام
- يعالج انقطاعات قصيرة في النطق
- يحسّن ثبات النطق عند التنقل السريع بين العناصر وعند قراءة النصوص الطويلة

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
