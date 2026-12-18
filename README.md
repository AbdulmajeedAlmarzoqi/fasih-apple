# Fasih for iPhone, iPad and Mac (فصيح)

Fasih's Arabic voices as **system voices** on Apple devices: VoiceOver, Spoken Content
(Speak Selection, Speak Screen) and any app that uses `AVSpeechSynthesizer` can speak with
them. It is a port of [Fasih](https://github.com/riadassoum/Fasih), Riad Assoum's NVDA
add-on: the same RHVoice engine with the WORLD vocoder and modulation postfilter, the same
voices, the same Arabic text pipeline, and the same diacritizers, Rawi and Barq. It is made with
Riad Assoum's blessing; he has no part in making or maintaining it, so questions and problems about
it go to this project's [issues](https://github.com/AbdulmajeedAlmarzoqi/fasih-apple/issues).

Based on Fasih for NVDA by Riad Assoum, [github.com/riadassoum/Fasih](https://github.com/riadassoum/Fasih),
with PlanetBlindTech's Barq diacritizer (by Shamseddin) and their voices Zayd, Reem, Aseel and Leen,
the RHVoice engine, and the people who made each voice, as its description says.

**Download:** [Fasih: Arabic Voices on the App Store](https://apps.apple.com/app/id6839130639),
free for iPhone, iPad and Mac. Support and privacy policy:
[abdulmajeedalmarzoqi.github.io/fasih-apple](https://abdulmajeedalmarzoqi.github.io/fasih-apple/).

**What's new:** [Fasih 2.1.1](https://github.com/AbdulmajeedAlmarzoqi/fasih-apple/releases/tag/v2.1.1), and
every version on the [releases page](https://github.com/AbdulmajeedAlmarzoqi/fasih-apple/releases).

## What it does (feature for feature with the NVDA add-on)

| NVDA add-on | Here |
|---|---|
| Arabic voices Aseel and Riad bundled, Bdl (English) and Elise (French) | Bundled the same way, ready to speak even before the device's first unlock |
| Tools > Fasih > Download voices: Fasih voice packs with Listen, Update available, Remove | Voices tab: the same catalogue (Fasih's `voices` release), samples, updates, removal; size, speed, time elapsed and left; checksum checked |
| Download voices: every RHVoice Voice Manager voice by language | Voices tab > Voices in other languages |
| Secondary voice (Automatic or any installed voice), language-tagged passages to a voice of that language | Settings > Voices; `xml:lang` in the system's SSML picks the voice |
| Clarity, Breathiness, Sharpening, Modulation postfilter, Consonant repair | Settings > Voice quality (voices rewritten from the base model and patches, 1.5 s after the last change) |
| Read emojis and symbols by name, Pausal ending, Full case endings, Mixed Arabic and Latin text, Diacritizer (Rawi / Barq), Start speaking without leading silence | Settings > Reading, and on the Listen tab |
| Rate, Rate boost, Pitch, Volume | Settings > Speech in this app (VoiceOver brings its own) |
| Tools > Fasih > Pronunciation dictionary (Add, Edit, Remove, Listen; matches with و ف ب ل ك attached) | Dictionary tab, same `user-dic.json` format, import from and export to NVDA |
| Tools > Fasih > Diacritize text (paste, open .txt / .docx, Rawi or Barq, keep harakat, progress, Stop, copy, save) | Diacritize tab, plus Share and Listen |
| Tools > Fasih > Convert text to audio (2.2: text or a book or document; voice, voice for other languages, rate, pitch, volume, rate boost; MP3, Opus or WAV; several voices at once; progress and time left) | Listen > Convert to Audio on iPhone and iPad, File > Convert to Audio… on Mac; M4A (AAC) too, and PDF read by the system; the conversion goes on in the background |
| Check for updates (daily, betas) | Settings > Updates: voice packs, and the app when its release repository is configured |
| Text pipeline: ClaritySynth numbers/dates, PBT dictionaries, wasl, waqf, light case, script splitting, sentence-per-utterance, look-ahead limiter, silence gate | Ported line for line; checked against the original Python on golden files |

## How it is built

```
Sources/
  FasihTextSupport  Python `re` and `str` semantics for the port (PyRegex, PyString)
  FasihPBT          PlanetBlindTech's dictionary_manager.py and pbt_textnorm.py
  FasihClarity      ClaritySynth's ar_textnorm.py (numbers, dates, currency, times...)
  FasihText         arabic_pipeline.py, ar_tashkeel.py, ar_g2p merge, ar_prep.py, fr_prep.py,
                    the driver's script/sentence splitting, Rawi and Barq backends
  CRawi             Rawi (two bidirectional LSTMs) computed with Accelerate: no ONNX Runtime
  CBarq             Barq, PlanetBlindTech's C++ tashkeel engine
  CRHVoice          RHVoice with Fasih's WORLD vocoder / modulation postfilter patch
  FasihEngine       SSML reader, the NVDA driver's speech logic over RHVoice, output stage
                    (silence gate, high-pass, +6 dB, look-ahead limiter), voice quality files
  FasihKit          shared by the app and the extension: settings and dictionary in the App
                    Group, the voice library, the engine host, system voices, ZIP reader
  FasihConvert      Convert to Audio (the app only): document readers, pieces, engines speaking
                    side by side, WAV, MP3, M4A and Ogg Opus files written as they come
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

Fasih is GPL-3.0, and so is this port. RHVoice is LGPL/GPL (with its own App Store
permission), Barq and PlanetBlindTech's components GPL-3.0, Rawi Apache-2.0, WORLD BSD,
shine (the MP3 encoder of Convert to Audio, `Sources/CShine`) LGPL-2.0-or-later.
Each voice has its own licence (see Fasih's README): Nabil is for non-commercial use only,
and Evan's voice data is IBM's, for personal, non-commercial use only.
