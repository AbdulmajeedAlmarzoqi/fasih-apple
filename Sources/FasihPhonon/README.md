# FasihPhonon: Fasih 2.23's Phonon voices

Optional voices of Gradium's Phonon (github.com/gradium-ai/xn-ptts), as in upstream Fasih 2.23 (Riad Assoum): one
Core ML bundle per model, downloaded by the user; Fasih ships none. The Arabic voices are Fasih voices (main voices);
the voices of other languages are secondary voices. Every voice is brought to Fasih's own voices before it speaks: as
loud, as fast at the same rate, with the same tonal balance.

## Targets

| Target | What it is |
|---|---|
| `ptts` (package `xn-ptts`, 0.9.0) | Gradium's Swift package and its compiled core, `PhononCore.xcframework` (Apple silicon only). FasihPhonon calls the core's C interface (`ptts.h`) as upstream's `phonon_host.c` does. |
| `CPhonon` | The port of upstream's `phonon_host.c`: the sound of each 80 ms frame (pitch, speed, silence gate, tone, level and limiter, the hold-back and its mode, upstream's 'H', the early stop, the timing log's lines). The same as upstream's own C (at 46b2691) sample for sample, block for block and line for line (`ChainTests`, `HostTests.testRealFramesMatchUpstream`): the speed by Sonic, as Fasih's own voices change theirs (CSonic: RHVoice's copy under names of its own, the file upstream compiles), and the early stop after 1.5 s of silence, longer than Phonon's pause at a comma (0.5-0.7 s). C API: `include/fasih_phonon.h`. `ptts_intel.c`: the Intel half of the Mac app links without the core. |
| `FasihPhonon` | The Swift API below. Its calls into the core are compiled out on Intel (`#if arch(arm64)`): `PhononModel` throws `PhononError.unsupported` there and no voice is listed. |
| `FasihPhononImport` | A voice from the user's own file (the app only; the speech extension never adds one): `PhononVoiceFile` reads it, `PhononProjection` makes it a model's voice (`CPhononVoice`), `PhononVoiceAdder` adds, keeps and deletes it. `projections/`: each model's speaker projection, CC BY-NC 4.0 (`NOTICE.md`), made by `Tools/phonon/make_projections.py`. |
| `FasihKit` | `PhononHost`, the speech engine's provider in the app and the speech extension; `SystemVoices` offers the voices to the system; `FasihSettings` holds the four Phonon settings. |

## Where things are

- The store: `FasihPaths.shared.phononVoices` (`<App Group>/Library/Application Support/Fasih/Phonon`), excluded from
  backup. One folder per model, named by its key, holding the bundle as Gradium's exporter writes it (`bundle.json`
  lists every file with its size and SHA-256): `ar`, `fi`, `hi`, `it`, `ja`, `ko`, `nl`, `no`, `pl`, `sv`, and `base`
  for the model of English, French, German, Spanish and Portuguese (`PhononStore.key(forBundle:)`).
- Beside them, written by the app only: `voices.json` (Gradium's catalogue entries: language, locale, gender;
  `PhononStore.saveDetails`, from `voices.jsonl` with `PhononStore.details(fromCatalog:)`) and `calibration.json`
  (`PhononCalibrationStore`).
- `.added`, the voices the user added (PhononAddedVoices.swift): `voices.json` (each one's model, name, language and
  date) and `<model>/<name>.safetensors`, the files as the user gave them.
- Voice ids: `phonon:<model>:<name>`, as upstream's (`phonon:ar:Bilal`, `phonon:base:Captain Silas Blackwater`). The
  system's identifiers: `com.abdulmajeedalmarzoqi.fasih.voice.phonon.<model>.<name>`.

## The catalogue and the install

`PhononCatalog` (`PhononCatalogData.swift`, made by `Tools/phonon/make_catalog.py` from the bundles and their zips) pins
the 11 models the app offers: each a zip named after its bundle (`phonon-40m-<key>-coreml.zip`, `multilingual` for the
base model), an asset of this project's release `phonon-voices`
(`https://github.com/AbdulmajeedAlmarzoqi/fasih-apple/releases/download/phonon-voices/<zip>`), with the zip's size and
SHA-256 and its bundle.json's SHA-256 and export stamp; and Gradium's catalogue entries of their 165 voices. The app
downloads a zip with its Downloader (SHA-256 checked), then FasihKit's `PhononInstaller` checks and unpacks it into a
hidden folder of the store (bundle.json must be the pinned one; the zip may hold only the files it lists, each checked
against its SHA-256), compiles it there on the CPU and removes its `.mlpackage` folders (129 MB for Arabic), puts it in
place in one step, saves its voices' details and removes its calibrations; then loads it once on the Neural Engine
(`prepare`) and measures its voices in the background (`PhononHost.calibrate(_:)`). An installed model whose bundle.json
is not the pinned one is offered as an update (`needsUpdate`). App/Fasih/Model/PhononVoiceStore.swift is the app's side;
a development build downloads from another folder with `-FasihPhononVoicesURL file:///…/export/`.

## A voice from the user's own file

Upstream 3.0's "Add voice file". A Phonon voice file (`.safetensors`: one designed or cloned in Gradium Studio with
"Download for Phonon", or one of Gradium's catalogue) holds up to ten seconds of speech as a speaker encoder wrote them:
`speaker_wavs`, F32, [1, 512, frames], at most 125 frames, the length the Core ML graphs are made for. The same file
works with every model, so the language asked for is the one the voice will read. Upstream hands it to Gradium's core,
which projects it into the model's own width; a Core ML bundle has no projection, and the core refuses (`ptts_add_voice`),
so the app does it: `emb[1, frames, 512] = transpose(speaker_wavs) x transpose(W)`, `W` being the checkpoint's
`flow_lm.condition_provider.conditioners.speaker_wavs.output_proj.weight`. `VoiceFileTests` checks it against the
exporter's own files: all 165 voices of the 11 models are the same, byte for byte.

- What is refused (`PhononVoiceFile.Problem`): a file that is not safetensors, is over 16 MB, or holds no F32 voice of that
  width; one longer than ten seconds; one cut short or with values that are not numbers; one whose `model_ext` (or `sig` and
  `epoch`) names another encoder than the models' `embeddings_ext`, as Gradium's loader does. A file that records nothing is
  accepted. An already projected `emb` is accepted only for the model its `model_ext` names (`create_voice` writes the
  model's own), since every model projects differently and nothing else would tell.
- The name is cleaned as upstream cleans the file's (`PhononVoiceName`), and never hides one of the model's own voices:
  theirs are refused (in English or Arabic, whatever the case, the accents' form or the harakat), one the user added is
  replaced.
- Where it goes: the voice made for the model into the model's `voices/`, where the core lists voices by their files' names,
  and the user's file into `.added`. `installStamp()` follows both, so an open copy of the model is closed and read again, in
  the speech extension too.
- An update replaces the model's folder in one step: the voices are made again for the new export and are in it before it
  takes the old one's place (`PhononInstaller.install(addingVoices:)`, `PhononVoiceAdder.putBack`); `reconcile` does the
  same after an install and at launch for one that was missed. A voice is added only to the export its projection belongs
  to (`PhononProjection.bundleSHA256`, the one `PhononCatalog` pins).
- Deleting a model deletes the voices added to it: the question names them.
- They are not kept in iCloud, nor in the device's backups (the whole store is left out of them), and diagnostics name them
  "user voice N".

## The app's part

```swift
import FasihPhonon
import FasihKit

let store = PhononStore(folder: FasihPaths.shared.phononVoices)

// Install: put the bundle's files in store.directory(ofModel: key) (download and check each file's size and SHA-256
// against bundle.json, as PhononModels.download does; then move the folder into place), save the catalogue entries:
store.saveDetails(PhononStore.details(fromCatalog: voicesJSONL, voices: Set(manifest.voices)))
// Compile (the app only, off the main thread; the extension never writes the bundle and offers nothing until then).
// On the CPU it takes about a second; .neuralEngine also compiles for the Neural Engine (7 s on a Mac, once per folder).
try store.compile(model: key, computeUnit: .neuralEngine)
// Optional: the .mlpackage folders can be deleted once compiled (123 MB instead of 234 MB a model): still installed.
PhononHost.shared.refresh()

// Calibrate (optional: PhononHost does it in the background the first time a voice speaks in the app).
try PhononHost.calibrate(info, store: store)  // about a second a voice; saved for the extension
// "Measure the voices again" (upstream's button): each is measured again the next time it speaks in the app
store.calibrations.removeAll(write: { data, url in FasihPaths.shared.writeUnprotected(data, to: url) })

// Lists
store.installedModels()            // [PhononInstalledModel]: key, languages, voices, built, isCompiled
PhononHost.shared.voices           // [PhononVoiceInfo] that can speak: id, model, name, nameArabic, language, gender, region
                                   // (the store looked at every 3 s, its files read again only when installStamp() changed)
PhononHost.shared.arabicVoices     // main voices (FasihSettings.voice = id)
PhononHost.shared.otherVoices      // secondary voices (FasihSettings.secondaryVoice = id)
store.installedModels()[0].added    // the voices the user added to a model; PhononVoiceInfo.isAdded, added (the date)
store.diskSize(ofModel: key)
PhononModel.isSupported            // false on an Intel Mac: offer nothing there

// Remove: close it first, then delete the folder and its voices' calibrations.
PhononHost.shared.close(); try FileManager.default.removeItem(at: store.directory(ofModel: key)); PhononHost.shared.refresh()
store.calibrations.removeAll(where: { PhononVoiceInfo.parse($0)?.model == key },
                             write: { d, u in FasihPaths.shared.writeUnprotected(d, to: u) })

// After a main voice could not start in this process (Aseel read instead), until it starts again:
SynthesisHost.shared.fallback      // (voice, standIn)?
```

Settings (`FasihSettings`, decoded with their defaults when absent): `phononOwnDiacritics` (false: read with Fasih's
diacritizer), `phononFinalVowels` (true: say a sentence's final haraka when Fasih keeps it), `phononVariation` (-1:
the model's own; 0...100; 30 by default since 2.23, as upstream; settings saved before keep theirs, -1 included, as
upstream's do), `phononWaitBeforeSpeaking` (2.23, upstream's `smooth_start`; false: a piece starts at once,
`PhononChain.hold` off). `PhononReading(settings:)` carries the last three to `PhononSpeaker`.

Convert to Audio (FasihConvert's `ConversionPhononVoices`): a `PhononHost(store:computeUnit: .neuralEngine)` of its
own as every worker's engine's `phononVoices`, each copy of a model speaking for one worker at a time: on a Mac up to
three copies (the first on the Neural Engine, the others on the CPU, as the free memory allows; none on the CPU for a
model silent there), on iPhone and iPad one. A voice never measured is measured before it first speaks, so the whole file
sounds alike.

## Intel Macs

Fasih for Mac stays universal. The x86_64 half links without Gradium's core: `CPhonon/ptts_intel.c` defines, for
x86_64 only, the core's functions that the package's Swift code names (each fails, saying Phonon needs Apple silicon),
and App/project.yml passes `-Xlinker -w` to that half's link only (the linker otherwise notes each of the core's 754
arm64 objects it ignores there; the arm64 link keeps every warning). The iOS simulator is built for arm64 only.
Checked: a Release build of FasihMac for arm64 and x86_64 has the core in its arm64 half and the stand-ins in its x86_64
half, with no new warning.

## How a voice speaks

`SpeechEngine` routes a "phonon:" voice as it routes a neural voice (upstream's `_EXT_PREFIXES`): its text gathered up
to each index mark, given to `PhononHost.speak`, its sound past the output stage (upstream's `RAW`). For an Arabic
Phonon voice the pipeline keeps the words as written before hamzat al-wasl (`standardSpelling`) and, with
`phononOwnDiacritics`, leaves the diacritizer and the fixed words out (`skipDiacritizer`). `PhononSpeaker` then does
what upstream's `Engine.speak` and the driver's `_neural_pieces` do: pieces of at most the user's limit, 380 ms
between sentences and 160 ms after a comma (shorter as the rate goes up), each piece given `PhononArabic.prepare`
(Arabic) or its spaces collapsed (other languages, read by Phonon's own normalizer for their language), the
parameters of `PhononProsody.request` (upstream's `Engine.params`) with the voice's calibration, and the temperature
of `PhononProsody.temperature(variation:text:ownTemperature:)`: the variation's, or, when it is left to the model (-1),
0.3 for a piece of at most 12 letters (upstream 2.23's `SHORT_VARIATION`, `_letters`), so a letter or a short word
nearly always starts on the model's first frame, and the model's own for a longer one. Gradium's Core ML exports give
0.3 as their own temperature, so with them neither this nor the default variation of 30 changes the sound; they matter
for a model whose own is higher (upstream's runtime reads with 0.8).

When a piece's sound starts (upstream 2.23): the chain holds the sound back at the start only while `PhononChain.hold`
is on (upstream's 'H' 1). Then a piece starts once this device can keep up with the rest of it, judged on the steady
cost of a frame (the frames after the first, which carry the model's start-up, blended with what the pieces before
took), not on the slowest frame, so a brief slowdown no longer makes a long piece wait seconds; a device near the
speech's pace is measured on eight frames first; a letter or a short word (under 0.35 s of sound) is held whole only
when the device truly cannot keep up, and goes once its sound has stopped for 0.1 s, not after the model's closing
silence. With the hold off its first sound goes as soon as it is made.

Upstream's timing log (FASIH_PROFILE_FILE) is the detailed diagnostics here: while they are on, `PhononHost` puts each
piece's two lines in them, as upstream writes them (`phonon: sound starts 212 ms into the sentence, 4 of about 57
frames made, ...` and `phonon: 60 letters, 47 frames made in 380 ms (9.9x as fast as spoken)`): numbers only, never
the text. A conversion's host logs none (`logsTiming`), so its thousands of pieces do not push the rest out.

One model per role is open (the main voice's, the secondary voice's), closed when the voices change and under memory
pressure; in the speech extension on iPhone and iPad only one at a time (`maxOpenModels`), for its memory. The speech extension runs them on the CPU (0.4 s to load, 50x real time on an M5 Pro, about 120 MB),
the app on the Neural Engine. Gradium's Italian model makes only silence on the CPU: it opens on the Neural Engine
everywhere, and any model found silent (no sound in its first 1.6 s, `PhononChain.silentFrames`) is opened there
once; silent there too, the voice is taken as failing: a main voice is replaced by Aseel, a secondary one by Fasih's
English voice, and it is tried again after a minute (upstream's fallbacks).

## Differences from upstream

- A Japanese or Hindi text's sentences (。！？ । ॥) are pieces of their own, each with the driver's pause after it:
  upstream's pieces end only at . ! ? ؟ ۔ before a space (until 46b2691 its host's early stop, then at 0.4 s, also
  took the pause between two such sentences in one piece for the end, and cut the second).
- Variation set back to -1 sets the model's own temperature again (upstream kept the last one until its host
  restarted).
- Add voice file asks for a name, and which language only when the installed models read more than one; upstream takes
  the file's name, and copies the file as it is into the model's folder.
- No GPU setting (Core ML picks the Neural Engine), and no log of the text a voice is given.
- The spoken notice when the main voice falls back (`_FALLBACK_NOTICE`) is not said, as for the neural voices: the
  fallback is in the log, and `SynthesisHost.fallback` holds it for the app.
