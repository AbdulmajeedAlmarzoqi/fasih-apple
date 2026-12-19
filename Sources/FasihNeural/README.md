# FasihNeural: Fasih 2.2's neural voices

Optional voices made of two downloads: an acoustic model (nipponjo's MixerTTS or FastPitch, or Riad Assoum's Khaled: text
to a mel spectrogram) and a vocoder (Vocos 22 or 44 kHz: the sound), as in upstream Fasih 2.2. Nothing neural ships in the app.
The app needs only the code below.

## Targets

| Target | What it is |
|---|---|
| `CNeural` | A runner for the ONNX operators these models use, computed with Accelerate (`nn_*.c`), and the port of upstream's `neural_host.c` (`host.c`): block scheduling with hold-back, the speed beyond the model's pace and the pitch (Sonic, from CSonic, as upstream's and Fasih's own voices), limiter, gains, trim. Also a windowed-sinc resampler. C API: `include/fasih_neural.h`. |
| `FasihNeuralText` | The Arabic front end: `NeuralArabic` (Fasih's `fix_text` and helpers, `token_ids`, `_neural_pieces`), Buckwalter, Halabi's phonetiser as nipponjo adapts it. It matches upstream's Python exactly on 2,715 texts. `NeuralArabic.letterIDs` is the front end of a model trained on the vowelled letters themselves (Khaled): `fix_chars` and `char_ids`, the same as the Python's on 1,559 texts (`Tools/neural/make_letters_fixture.py`). |
| `CESpeakNG`, `FasihESpeak` | eSpeak NG 1.52.0, English only: `ESpeak.ipa` for the English models. |
| `FasihNeural` | The Swift API: `NeuralCatalog`, `NeuralStore`, `NeuralVoice`, `NeuralSpeaker`, `NeuralProsody`, `NeuralResampler`. |
| `FasihConvert` | `NeuralRendererFactory`: Convert to Audio with a neural voice. |

## Why not ONNX Runtime

Upstream runs the models with ONNX Runtime. Here they run in CNeural, because:
- Microsoft's Swift package repository is gone, and its download host fails TLS.
- ONNX Runtime's iOS build is a 50 MB static library, which would be linked into both the app and its extension.
- Above all, ONNX Runtime copies every weight into memory of its own.

CNeural reads a *prepared* copy of each model, with every weight on a 64-byte boundary, and uses the weights where
they lie in the mapped file. That memory is clean: the system does not count it against the speech extension.

Measured on an M5 Pro for a 265-character sentence:

| | real-time factor | first sound | peak footprint |
|---|---|---|---|
| Mixer + Vocos 22 kHz, CNeural | 0.010 | 38 ms | 13 MB |
| Mixer + Vocos 22 kHz, ONNX Runtime (4 threads) | 0.006 | 16 ms | 124 MB |
| FastPitch + Vocos 44 kHz, CNeural | 0.015 | 96 ms | 60 MB |
| FastPitch + Vocos 44 kHz, ONNX Runtime (4 threads) | 0.020 | 122 ms | 362 MB |

Its output matches ONNX Runtime 1.32 (the same mel frames, waves at a median 89 to 96 dB SNR) and upstream's
neural_host (the same sample counts, a mean difference under 0.5 LSB).

## Using it

```swift
import FasihNeural

let store = NeuralStore(folder: FasihPaths.shared.neuralVoices)  // App Group: the extension reads it too

// Downloads (the app's UI): each item's files are pinned URLs with sizes and SHA-256s.
for item in NeuralCatalog.items { item.name; item.size; item.kind; item.speakers; item.licenses; item.files }
try NeuralInstaller.install(item, from: downloadedFileURLs, into: store)  // FasihKit: `item.downloads` (Khaled's zip unpacked); checks SHA-256, prepares, moves into place (off the main thread)
try store.remove(item)

// Voices: one per speaker of each installed model, once a vocoder is installed.
store.voices()  // [NeuralVoiceInfo]: id "neural:mixer128:0", name "Mixer 1", language "ar" (main) or "en" (secondary)

// Speaking: one NeuralSpeaker per model + vocoder, one request at a time (make one per thread).
let speaker = try NeuralSpeaker(store: store, model: info.model, vocoder: store.vocoder(preferring: chosen)!)
try speaker.voice.warmUp()  // optional: reads the weights now, not at the first sentence
try speaker.speak(diacritizedArabic, speaker: info.speaker, rate: 50, pitch: 50, volume: 50, rateBoost: false,
                  outputRate: 24000, shouldStop: { cancel.isCancelled }) { samples in sink.write(Array(samples)) }
```

## Integration note (SpeechEngine routing, the Voices UI)

- **Voice ids.** They are upstream's: `neural:<model>:<speaker>`. Only ids with this prefix go to FasihNeural
  (`NeuralVoiceInfo.parse`). Arabic neural voices are main voices. English ones (`language == "en"`) are offered as
  secondary voices only, as upstream does.
- **Text.** The routing is upstream's `_neural_say`:
  - Run Fasih's pipeline as for any Arabic voice (`ArabicPipeline.process`, diacritized), then
    `Segmentation.splitByScript`.
  - Arabic runs go to the neural voice's `NeuralSpeaker.speak`: the raw pipeline text, without `_engine_tidy`, SSML or
    the wasl-alif rewrite. NeuralArabic does its own fixes.
  - Latin runs go to the secondary voice. That is Fasih's English voice as today, or an English neural voice, which
    reads the Latin chunk as written (eSpeak reads numbers). In character mode, spell letters with their English names
    first, as upstream does.
  - Join the text between two index marks into one call, and report each mark after its call returns. `speak` makes
    the 400-character pieces and the 380/160 ms pauses between them.
- **Sound.** Pass `outputRate: 24000` in the speech extension.
  - The neural sound is already levelled and limited (upstream sets `raw = True`). Do not pass it through
    `OutputStage` or the silence gate.
  - Do apply the utterance volume on Apple's scale (`OutputVolume.gain`), and give `volume: 50` to `speak`.
  - Map the system rate and pitch to Fasih's 0...100 as for the other voices, then to `speak`. Rate boost applies.
- **Vocoder choice.** Use a setting holding a vocoder id (`store.vocoder(preferring:)`): Vocos 22 kHz by default, as
  upstream. Keep one `NeuralSpeaker` per language loaded (Arabic, and its English) and close others, as upstream's
  "one model per language in memory".
- **Where they can run.** Everywhere, the speech extension on iPhone and iPad included (it may use 372 MB there).
  Measured through the system on an iPhone 15 Pro Max, from the request to the first sound: an item of the screen
  ("الإعدادات") in 24 ms with FastPitch and 13 ms with Mixer, a 70-character sentence in 101 and 45 ms, the first
  request of a new process in 348 and 314 ms (1.8 s once, the first time FastPitch's 187 MB are read after the
  download). FastPitch attends to the whole piece at once, so its memory grows with the square of the length: 19 MB for
  60 symbols, 99 MB for 400, 296 MB for 800, 4.3 GB for 3,000. It is therefore never given more than 400 characters at
  once (`NeuralItem.longestPiece`), whatever the user's limit.
- **Convert to Audio.** In `ConvertModel`, use `NeuralRendererFactory(voice:settings:)` instead of
  `EngineRendererFactory` when `voice.voice` is a neural id.
- **About.** Show `item.licenses` for each installed item, and `NeuralCatalog.frontEndLicenses` with the
  "not for commercial use" notice.
- **Tests.** `FASIH_NEURAL_MODELS=<folder> swift test --filter "FasihNeuralTests|NeuralConversionTests"`. The folder
  holds the pinned files named as `NeuralFile.name` (or as upstream saves them: `fp_ms.onnx`). The model-free tests
  always run.

## Where it is connected

- `FasihEngine`: `NeuralVoiceProvider` (NeuralVoices.swift) and `SpeechEngine.speakNeural`, the routing above;
  `NeuralProsodyRequest` maps the engine's prosody to the 0...100 scale. Other voices are untouched. Fasih 2.21 and
  2.22: a voice is started (`NeuralVoiceProvider.start`) before a word is given to it; an English one that cannot start
  has its text read by Fasih's own English voice and is tried again a minute later, and a main voice that cannot start
  is replaced by an installed Arabic voice (Aseel first), each reported once (`SpeechEngine.report`). Louder than the
  middle, a voice follows the RHVoice voices' volume curve (`NeuralProsody.volumeGain`, upstream PR #11).
- `FasihKit`: `NeuralHost`, the provider of the app and of the speech extension (one model per language open, the
  vocoder setting `FasihSettings.neuralVocoder`); `SynthesisHost` gives it to its
  engine; `SystemVoices` offers the voices to the system ("Mixer 1 Neural (Fasih)").
- `FasihConvert`: `NeuralRendererFactory` for a neural voice; each `EngineRenderer` has a `NeuralHost` for an English
  neural secondary voice.
- The app: `NeuralVoiceStore` (downloads), `NeuralVoicesUI.swift` (the store's rows, the voices' rows), the pickers,
  Voice Quality's vocoder, About.
- Tests: `NeuralRoutingTests` (a stand-in provider: routing, marks, a stop, volume, prosody, other voices unchanged),
  `NeuralVoicesTests` (real models with FASIH_NEURAL_MODELS).

## Licences (for About)

- **nipponjo's Arabic models** (MixerTTS, MixerTTS Lite, FastPitch): not for commercial use. They were trained on
  one Arabic Speech Corpus voice and three voices made with XTTS-v2, under the Coqui Public Model License 1.0.0.
  nipponjo's tts_arabic code is MIT.
- **Arabic Speech Corpus**: Nawar Halabi, CC BY 4.0.
- **Arabic phonetiser**: Nawar Halabi, CC BY-NC 4.0. It is ported here (`FasihNeuralText`) from nipponjo's
  adaptation, with Fasih's patch.
- **Vocos**: MIT (gemelo-ai/vocos).
  - Vocos 22 kHz: trained and published by nipponjo with his models.
  - Vocos 44 kHz: converted by nipponjo from patriotyk/vocos-mel-hifigan-compat-44100khz (MIT).
- **English MixerTTS** (nipponjo/mixer-tts-pytorch, trained on LJ Speech, which is public domain): no licence is
  recorded for the weights, so treat them as not for commercial use. They are downloaded from
  OpenVoiceOS-Model-Exports, whose files are identical to upstream's pins.
- **eSpeak NG 1.52.0**: GPL-3.0.
- **ONNX Runtime**: not used by the app. It was used only to check CNeural's results (MIT).
