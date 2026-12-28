# Fasih for iPhone, iPad and Mac (فصيح)

Fasih's Arabic voices as **system voices** on Apple devices: VoiceOver, Spoken Content
(Speak Selection, Speak Screen) and any app that uses `AVSpeechSynthesizer` can speak with
them. It is a port of [Fasih](https://github.com/riadassoum/Fasih), Riad Assoum's NVDA
add-on: the same RHVoice engine with the WORLD vocoder and modulation postfilter, the same
voices, the same Arabic text pipeline, and the same diacritizers, Rawi and Barq. It is made with
Riad Assoum's blessing; he has no part in making or maintaining it, so questions and problems about
it go to this project's [issues](https://github.com/AbdulmajeedAlmarzoqi/fasih-apple/issues).

Based on Fasih for NVDA by Riad Assoum, [github.com/riadassoum/Fasih](https://github.com/riadassoum/Fasih),
with PlanetBlindTech's Barq diacritizer (written by Shamseddin, tuned for Fasih by Riad Assoum) and their voices Zayd, Reem, Aseel and Leen,
the RHVoice engine, and the people who made each voice, as its description says.

**Download:** [Fasih: Arabic Voices on the App Store](https://apps.apple.com/app/id6839130639),
free for iPhone, iPad and Mac. Support and privacy policy:
[abdulmajeedalmarzoqi.github.io/fasih-apple](https://abdulmajeedalmarzoqi.github.io/fasih-apple/).

**What's new:** [Fasih 3.2](https://github.com/AbdulmajeedAlmarzoqi/fasih-apple/releases/tag/v3.2), and
every version on the [releases page](https://github.com/AbdulmajeedAlmarzoqi/fasih-apple/releases).

## What it does

The app is available in Arabic, English and French. The Voice Store displays the description of
each Fasih voice in the app’s language when the publisher provides a translation.

| NVDA add-on | Here |
|---|---|
| Arabic voices Aseel and Riad bundled, Bdl (English) and Elise (French) | Bundled the same way, ready to speak even before the device's first unlock |
| Download voices | Find Fasih voices in the Voice Store by language, type, gender, or installation status. Sort by name or size. The public metadata for GitHub’s voices release also enables sorting by download count or publication date. Downloads use the checksums in the voice catalogue. |
| Export voices | Choose Save Voice in a voice’s details, or select several voices and choose Save. Compact and premium voices, including those trained locally or installed from a file, can be saved as voice packs (.zip) or data-only NVDA add-ons (.nvda-addon). Aseel, Riad and Elise can also be exported. |
| Download voices: every RHVoice Voice Manager voice by language | Voice Store > RHVoice Voices: RHVoice's catalogue voices, by language |
| Tools > Fasih > Neural voices (2.2): nipponjo's MixerTTS and FastPitch models, Riad Assoum's Khaled (3.0), and Vocos vocoders, for noncommercial use, with their Settings (3.0: vocoder, noise reduction, the fastest the model itself speaks, waiting before speaking) | Voice Store > Neural Voices (the models by language, then the vocoders): the same downloads, pinned and checked with SHA-256, run with Accelerate instead of ONNX Runtime; their settings are in Settings once one is installed, with no noise reduction and no wait unless asked for; for noncommercial use only |
| Tiny-voca voices (3.2) | The Voice Store lists 139 voices in 39 models across 20 languages. It checks Hugging Face for additional compatible models and labels them as untested. Arabic, Persian and Urdu support main voices. Settings include Egyptian, Levantine and Saudi dialects, diacritics, bilingual reading and liveliness. Models are downloaded on request and run on the device. |
| Fasih > Phonon voices (3.0): Gradium's Phonon models (Arabic, the model of English, French, German, Spanish and Portuguese, and nine other languages) with their Settings, for noncommercial use | Voice Store > Phonon Voices (Arabic first, then Other Languages): the same models converted to Core ML and published as assets of this project's `phonon-voices` release, pinned (`Sources/FasihPhonon/PhononCatalogData.swift`) and checked with SHA-256 file by file, compiled for the device on download and measured against Fasih's voices in the background. Arabic voices are main voices, the others secondary voices; their settings (own diacritics, final vowel, variation, Wait Before Speaking, Measure Voices Again) are in Settings once one is installed. Add Voice File… (upstream 3.0), Install a Voice from a File…, or sharing the file with Fasih from another app adds a voice of your own from a `.safetensors` file (one made in Gradium Studio, or of Gradium's catalogue) to any installed model; it stays on the device, is kept through updates, and is deleted from its details. Apple silicon only (none on an Intel Mac); for noncommercial use only |
| Tools > Fasih > Train a voice (2.2): a compact or premium voice from one speaker's recordings | Voice Training on Mac (File > Train New Voice…): the same stages and voice packs, entirely on the Mac |
| Tools > Fasih > Voice networks (2.2, premium voices) | The info button next to each voice opens Voice Details: its size, version, source and licence, and for a premium voice its voice network (learn it, how often it picks the right piece, compare the voice with and without it, learn it again, delete it) |
| German, Norwegian (Bokmål) and Turkish (2.2 language packs) | Downloaded with a voice of the language from the Voice Store |
| — | iCloud: Settings > iCloud > Sync Voices (off by default) keeps the voices you install or train, and their voice networks, on all your devices |
| Secondary voice | In Settings > Voices, choose a secondary voice and adjust its speed from half to twice the main voice’s speed. Language tags in the system’s speech requests select voices for those languages. |
| Numbers and symbols | In Settings > Reading, choose Automatic, Main Voice or Secondary Voice independently for numbers and symbols. |
| Clarity, Breathiness, Sharpening, Modulation postfilter, Consonant repair | Settings > Voice quality (voices rewritten from the base model and patches, 1.5 s after the last change) |
| Read emojis and symbols by name, Pausal ending, Full case endings, Proofreading (2.2: the harakat read exactly as written), Mixed Arabic and Latin text, Diacritizer (Rawi / Barq), Start speaking without leading silence | Settings > Reading, and on the Listen tab |
| How numbers, dates, times, prices and abbreviations are read (2.2) | Settings > Reading > Numbers and Abbreviations |
| Rate, Rate boost, Pitch, Volume | Settings > Speech in this app (VoiceOver brings its own) |
| Tools > Fasih > Pronunciation dictionary (Add, Edit, Remove, Listen; matches with و ف ب ل ك attached) | Dictionary tab, same `user-dic.json` format, import from and export to NVDA |
| Tools > Fasih > Diacritize text (paste, open .txt / .docx, Rawi or Barq, keep harakat, progress, Stop, copy, save) | Diacritize tab, plus Share and Listen |
| Tools > Fasih > Convert text to audio (2.2: text or a book or document; voice, voice for other languages, rate, pitch, volume, rate boost; MP3, Opus or WAV; several voices at once; progress and time left) | Listen > Convert to Audio on iPhone and iPad, File > Convert to Audio… on Mac; M4A (AAC) too, and PDF read by the system; the conversion goes on in the background, and the file can be listened to before it is shared |
| Check for updates (daily, betas) | Settings > Voice Updates: the voice packs you downloaded, checked once a day unless turned off. The app itself updates through the App Store: Fasih asks the App Store at most once a day and, when a newer version is out, offers it with Update and Not Now |
| — | What's New (Settings, or the Help menu on Mac): the installed version's notes, read from its GitHub release in the app's language; offered only when that release has notes, and without a connection it says so |
| — | Diagnostics (Settings > Diagnostics, off by default): see [Testing](#testing); never what Fasih reads, and shared only if you choose |
| Text pipeline: ClaritySynth numbers/dates, PBT dictionaries, wasl, waqf, light case, script splitting, sentence-per-utterance, look-ahead limiter, silence gate | Ported line for line; checked against the original Python on golden files |

## How it is built

```
Sources/
  FasihTextSupport  Python `re` and `str` semantics for the port (PyRegex, PyString)
  FasihPBT          PlanetBlindTech's dictionary_manager.py and pbt_textnorm.py
  FasihClarity      ClaritySynth's ar_textnorm.py (numbers, dates, currency, times...), with the
                    parts of num2words and hijridate it uses
  FasihText         arabic_pipeline.py, ar_tashkeel.py, ar_g2p merge, ar_prep.py, fr_prep.py,
                    the driver's script/sentence splitting, Rawi and Barq backends
  CRawi             Rawi (two bidirectional LSTMs) computed with Accelerate: no ONNX Runtime
  CBarq             Barq, PlanetBlindTech's C++ tashkeel engine
  CRHVoice          RHVoice with Fasih's WORLD vocoder / modulation postfilter patch, the premium
                    voices' unit-selection engine and their voice networks
  COpus             libopus 1.5.2: decodes the premium voices' recordings, encodes Opus files
  FasihEngine       SSML reader, the NVDA driver's speech logic over RHVoice, output stage
                    (silence gate, high-pass, +6 dB, look-ahead limiter), voice quality files
  FasihKit          shared by the app and the extension: settings and dictionary in the App
                    Group, the voice library, the engine host, system voices, ZIP reader,
                    language packs, voice networks, iCloud sync, diagnostics, What's New and
                    the App Store check
  CNeural           the neural voices' ONNX graphs computed with Accelerate (no ONNX Runtime),
                    and the port of Fasih's neural host (block scheduling, limiter; the speed by Sonic)
  FasihNeuralText   the neural voices' Arabic front end: Fasih's neural.py, and Nawar Halabi's
                    phonetiser as nipponjo's tts_arabic adapts it
  CTinyVoca         Tiny-voca inference with Microsoft ONNX Runtime (24 kHz mono)
  FasihTinyVoca     Arabic and dialect phonetics, multilingual tokenization, discovery and calibration
  CESpeakNG         eSpeak NG 1.52.0's text-to-phonemes code
  FasihESpeak       IPA for neural and Tiny-voca voices, and Mandarin phonemes with tones
  FasihNeural       the neural voices: catalogue, downloads, speakers (app and extension)
  CPhonon           the port of Fasih's phonon_host.c (pitch, speed, silence, tone, level of each frame)
  CSonic            Sonic, RHVoice's speed changer, under its own names: the speed of the Phonon
                    and neural voices, as Fasih's own voices change theirs
  FasihPhonon       the Phonon voices: the pinned catalogue, the store, Gradium's core through its C
                    interface, the text each voice is given, calibration (Sources/FasihPhonon/README.md)
  FasihPhononImport, CPhononVoice  a Phonon voice from the user's own file (the app only), with the
                    models' speaker projections
  CTrainer          the voice trainer's numerical work in C++ (WORLD's analysis, features,
                    alignment, regression trees), ported from numpy, numba and pyworld
  FasihTrainer      Voice Training (the Mac app): corpus, stages and voice packs, as Fasih's
                    trainer makes them
  FasihConvert      Convert to Audio (the app only): document readers, pieces, engines speaking
                    side by side, WAV, MP3, M4A and Ogg Opus files written as they come, and the
                    player for listening before sharing
  CShine, CFasihAudio  shine 4.0.0 (the MP3 encoder); the Opus encoder's set-up
App/
  Fasih             the SwiftUI app (iPhone, iPad, Mac)
  Synth             the AVSpeechSynthesisProviderAudioUnit extension (the system voice)
Resources/          languages, bundled voices, models, dictionaries (Tools/resources)
Tests/              unit, golden and end-to-end tests
Tools/              reference harness, golden generator, resource and icon scripts
```

The extension is a speech-synthesis audio unit (`ausp`, extension point `com.apple.AudioUnit`).
It lists every voice under its own language, as Apple's voices are: the Arabic voices under
`ar-001`, Arabic (World), with the regional varieties as supported languages; Bdl and Evan under
English, Elise under French, and RHVoice's catalogue voices under theirs, so each can be chosen
for its language in VoiceOver's rotor. VoiceOver's Detect Languages decides who reads other
languages: with it on, the rotor voice of each language; with it off, Fasih's secondary voice
inside the same utterance. It turns the system's SSML
into NVDA-style speech commands, runs the driver logic, and hands 24 kHz audio to the system,
waiting for real samples rather than padding silence, and reporting SSML marks.

## Building

```bash
cd App && xcodegen generate
open Fasih.xcodeproj
```

Schemes: `Fasih` (iPhone and iPad) and `FasihMac`. The team is set in `App/project.yml`;
the App Group is `group.com.abdulmajeedalmarzoqi.fasih`. On the Mac, the app must be in
/Applications for the system to offer its voices.

## Testing

```bash
swift test                          # everything (FasihKit package)
swift test --filter PipelineTests   # the text pipeline against the original Python
swift test -c release --filter EngineTests   # end to end, with timings; WAVs in .build-wav/
swift test -c release --filter StressTests   # long texts and numbers, fast navigation, under load
FASIH_CONVERT_BENCHMARK=1 swift test -c release --filter ConversionBenchmark   # speech per second, memory
FASIH_TINY_MODELS=<folder-of-onnx-models> swift test -c release --filter Tiny  # each model saved as <catalog key>.onnx
FASIH_PHONON_BUNDLES=<folder of Core ML bundles> swift test --filter FasihPhononTests   # Phonon voices, every language
```

On a device, Settings > Diagnostics > Record Diagnostics makes the app and its speech extension
record what they do (each request's shape and timing, memory, engine events, downloads, errors;
never the text read, file names or the names of the user's own voices: `Diagnostics`) in a file
on the device, which the user can view, share and delete there, and in the device's log.
`Tools/diagnostics/pull.sh [minutes]` pulls that log and the crash and memory (jetsam) reports
that name Fasih from a connected iPhone or iPad, with no administrator rights (it needs
libimobiledevice).

The golden files in `Tests/Golden` come from Fasih's original Python, run outside NVDA by
`Tools/reference/build_reference.sh` and `Tools/golden/make_goldens.sh`.
`Tools/rawi/verify_rawi.py` checks CRawi against Fasih's own Rawi engine (`rawi_native.c`) on the same weight file.

## Licences

This port is free software under the GNU General Public License, version 3 ([LICENSE](LICENSE)), as
Fasih is. It includes the work of others, each under its own licence; the licence texts are in the
folders named.

- **Fasih** (Riad Assoum): GPL-3.0 (`Resources/FasihData/licenses/Fasih-GPL-3.0.txt`), its unit-selection
  engine GPL-2.0-or-later. **ClaritySynth** (Riad Assoum): GPL-2.0-or-later, as its LICENSE says.
- **RHVoice** (Olga Yakovleva and contributors): LGPL-2.1-or-later (built without MAGE), its hts_engine and
  labeller GPL-2.0-or-later, with RHVoice's additional permission for the App Store
  (`Sources/CRHVoice/rhvoice/LICENSE_APPLE_APP_STORE.md`). Inside it: the hts_engine API (HTS Working Group,
  BSD-3-Clause, in its headers); WORLD (Masanori Morise, BSD-3-Clause: `LICENSE-WORLD.txt` in
  `Sources/CRHVoice/rhvoice/src/core/world` and `Sources/CTrainer/world`); Boost (BSL-1.0:
  `Sources/CRHVoice/boost/LICENSE_1_0.txt`); RapidXml (Marcin Kalicinski, BSL-1.0 or MIT:
  `Sources/CRHVoice/rhvoice/src/third-party/rapidxml/license.txt`); UTF8-CPP (Nemanja Trifunovic, BSL-1.0,
  in `utf8.h`); Sonic (Bill Cox, Apache-2.0: `Sources/CRHVoice/rhvoice/src/third-party/sonic/COPYING`); and
  miniz (Rich Geldreich, RAD Game Tools and Valve Software, MIT, in `miniz.c`).
- **Barq** (Shamseddin, PlanetBlindTech), with its model `Resources/Models/barq.tash`: GPL-3.0-or-later
  (`Sources/CBarq/LICENSE-GPL-3.0.txt`). PlanetBlindTech's rhvoice-arabic (the default pronunciation
  dictionary, the names of emoji and symbols, text cleanup): GPL-3.0.
- **Elise**, the French voice, trained on the SIWIS French Speech Synthesis Database (Pierre-Edouard Honnet,
  Alexandros Lazaridis, Philip N. Garner and Junichi Yamagishi, Idiap Research Institute and the University of
  Edinburgh): CC BY 4.0.
- **Rawi v3** (TigreGotico), fine-tuned for Fasih by Riad Assoum: Apache-2.0 (`Resources/Models`:
  `LICENSE-Apache-2.0.txt` and `NOTICE`).
- **num2words** (Taro Ogawa, Savoir-faire Linux and contributors): LGPL-2.1-or-later. **hijridate**
  (Mohammed Alshehri): MIT. Both in `Sources/FasihClarity/licenses`.
- **Opus** (libopus 1.5.2, Xiph.Org and contributors): BSD-3-Clause (`Sources/COpus/COPYING`). **shine** 4.0.0
  (Gabriel Bouvigne, Pete Everett, Romain Beauxis and contributors), the MP3 encoder: LGPL-2.0-or-later
  (`Sources/CShine/COPYING`).
- **eSpeak NG** 1.52.0 and its language data for the English neural and Tiny-voca voices: GPL-3.0-or-later
  (`Sources/CESpeakNG/COPYING`; the Unicode data in ucd-tools: `Sources/CESpeakNG/espeak-ng/COPYING.UCD`).
- **NumPy**, **SciPy** and **scikit-learn** (BSD-3-Clause) and **PCG** (Melissa O'Neill, MIT), parts of which the Mac's
  voice trainer ports: `Sources/CTrainer/licenses`.
- **Lexicons**: English from the CMU Pronouncing Dictionary (Carnegie Mellon University, BSD), Wiktionary
  through WikiPron (CC BY-SA 4.0) and eSpeak NG; French from ipa-dict (MIT), Wiktionary, Lexique 3 by Boris New and Christophe Pallier (CC BY-SA 4.0) and eSpeak NG; in the
  downloaded language packs, German from ipa-dict and WikiPron, and Norwegian from NB Uttale (Språkbanken, CC0).
  As Fasih records them (`licenses/THIRD-PARTY.md` and `lang_more/README.md` of
  [riadassoum/Fasih](https://github.com/riadassoum/Fasih)); each language pack carries a `NOTICE.md`.
- **English pronunciation in context** uses a model learned from Google’s [Wikipedia Homograph Data](https://github.com/google-research-datasets/WikipediaHomographData) under Apache-2.0. The English and French lexicons’ CC BY-SA terms are in [CC-BY-SA-4.0.txt](Resources/FasihData/licenses/CC-BY-SA-4.0.txt).
- **Localized symbol names** come from Unicode CLDR, © Unicode, Inc. [Unicode License v3](Resources/FasihData/licenses/CLDR.txt).
- **Tiny-voca** by Muhammed Nazeem, with dialects from oddadmix and the Maknuune Palestinian Arabic lexicon by Shahd Dibas and the CAMeL Lab. The app uses [Microsoft ONNX Runtime](https://github.com/microsoft/onnxruntime) under the [MIT license](Sources/CTinyVoca/LICENSE-ONNXRuntime). Each model has its own license, listed in the Voice Store.
- **The neural voices' Arabic phonetiser**: `Sources/FasihNeuralText/ArabicPhonetiser.swift` ports Nawar
  Halabi's [Arabic Phonetiser](https://github.com/nawarhalabi/Arabic-Phonetiser) as nipponjo's
  [tts_arabic](https://github.com/nipponjo/tts_arabic) adapts it. **That file is under CC BY-NC 4.0, for
  noncommercial use only**, not the GPL, and only the optional neural voices use it. nipponjo's tts_arabic
  code is MIT. See `Sources/FasihNeuralText/licenses`.
- **The neural voice models** are not part of Fasih or of this repository: the app downloads them only when
  asked, and they are for noncommercial use only. nipponjo's Arabic models were trained on one Arabic Speech
  Corpus voice (Nawar Halabi, CC BY 4.0) and three voices made with XTTS-v2 (Coqui Public Model License
  1.0.0); Khaled Neural is Riad Assoum's, trained on the recordings of Fasih's voice Khaled, which Abdulmajid Albaqami
  generated with a voice trained on Fish Audio's Drama3 model; the Vocos vocoders are MIT (gemelo-ai/vocos, the 44.1 kHz one by patriotyk); no licence is recorded
  for the weights of the English MixerTTS models (trained on LJ Speech, public domain), so they are treated as
  noncommercial too. About lists them as `Sources/FasihNeural/NeuralCatalog.swift` records them.
- **The Phonon models' speaker projections**, `Sources/FasihPhononImport/projections`: one tensor of each of Gradium's
  Phonon models (512 KB each), which the app needs to add a voice from a file. **They are under CC BY-NC 4.0, for
  noncommercial use only**, not the GPL: see the `NOTICE.md` and `LICENSE-model.txt` beside them.
- **The rest of the Phonon voices** is not part of Fasih or of this repository: the app downloads it only when asked,
  from this project's `phonon-voices` release. Gradium's Phonon models are CC BY-NC 4.0, for noncommercial use only;
  its voices and their catalogue are Apache-2.0; each bundle carries its licences and a NOTICE (the source: OnjLouis's
  Phonon packs for NVDA; converted to Core ML with Gradium's exporter). Gradium's runtime, the `ptts` Swift package and
  its compiled core, is MIT or Apache-2.0: its licence texts and the Rust crates in its core, each with its licence,
  are in `Sources/FasihPhonon/licenses`. Phonon builds on Kyutai's Pocket TTS and Mimi.
- **Voices**: each has its own licence, given in its description (see Fasih's README). Nabil, Ahmed and Evan
  are for personal, noncommercial use only, and Evan's voice data is IBM's (Embedded ViaVoice). Bdl, the
  English voice, comes with its recordings under the CMU licence (`Resources/FasihData/licenses/Bdl-README.md`).
