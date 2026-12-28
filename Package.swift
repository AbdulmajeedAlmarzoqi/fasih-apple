// swift-tools-version: 6.0
// FasihKit: the engine, text pipeline and shared code of Fasih for Apple platforms.
// The app and its speech-synthesis extension (App/) link these libraries.
import PackageDescription

let package = Package(
    name: "FasihKit",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "FasihText", targets: ["FasihText"]),
        .library(name: "FasihEngine", targets: ["FasihEngine"]),
        .library(name: "FasihKit", targets: ["FasihKit"]),
        .library(name: "FasihTrainer", targets: ["FasihTrainer"]),
        .library(name: "FasihConvert", targets: ["FasihConvert"]),
        // Fasih 2.2's optional neural voices (downloaded models): Sources/FasihNeural/README.md.
        .library(name: "FasihNeural", targets: ["FasihNeural"]),
        // Fasih 2.23's optional Phonon voices (Gradium's model, downloaded): Sources/FasihPhonon/README.md.
        .library(name: "FasihPhonon", targets: ["FasihPhonon"]),
        // Fasih 3.0: a Phonon voice from the user's own file (the app only): Sources/FasihPhonon/README.md.
        .library(name: "FasihPhononImport", targets: ["FasihPhononImport"]),
    ],
    dependencies: [
        // Gradium's Phonon for Apple platforms (MIT or Apache 2.0): its Swift package and its compiled core
        // (PhononCore.xcframework, Apple silicon only, pinned by the package to its release's checksum).
        .package(url: "https://github.com/gradium-ai/xn-ptts.git", exact: "0.9.0"),
    ],
    targets: [
        // Microsoft ONNX Runtime 1.24.2. The original Apple archive mirrored with its published SwiftPM checksum.
        .binaryTarget(name: "onnxruntime",
                      url: "https://github.com/w20labs/onnxruntime-swift-package-manager/releases/download/1.24.2/pod-archive-onnxruntime-c-1.24.2.zip",
                      checksum: "f7100a992d2a8135168c8afd831e6a58b465349101982aa58b3e11d36e600b54"),
        .target(name: "CTinyVoca", dependencies: ["onnxruntime"], exclude: ["LICENSE-ONNXRuntime"],
                linkerSettings: [.linkedFramework("CoreML"), .linkedFramework("Network"), .linkedFramework("Security"),
                                 .linkedFramework("SystemConfiguration"), .linkedFramework("IOKit", .when(platforms: [.macOS])),
                                 .linkedFramework("UIKit", .when(platforms: [.iOS]))]),
        .target(name: "FasihTinyVoca", dependencies: ["CTinyVoca", "FasihESpeak", "FasihPhonon", "FasihTextSupport"],
                resources: [.copy("Data")]),
        .testTarget(name: "FasihTinyVocaTests", dependencies: ["FasihTinyVoca", "FasihKit", "FasihEngine", "FasihPhonon"]),
        // Python `re` / `str` semantics for the ported code (PyRegex, PyString).
        .target(name: "FasihTextSupport", path: "Sources/FasihTextSupport"),
        // PlanetBlindTech's Arabic components (pbt/dictionary_manager.py, pbt/pbt_textnorm.py).
        .target(name: "FasihPBT", dependencies: ["FasihTextSupport"], path: "Sources/FasihPBT"),
        // ClaritySynth's Arabic text normalization (numbers, dates, currency: ar_textnorm.py).
        .target(name: "FasihClarity", dependencies: ["FasihTextSupport"], path: "Sources/FasihClarity", exclude: ["licenses"]),
        // Rawi, the neural diacritizer (two bidirectional LSTM layers), computed with Accelerate.
        .target(name: "CRawi", path: "Sources/CRawi",
                cSettings: [.define("ACCELERATE_NEW_LAPACK"), .unsafeFlags(["-O3"])],
                linkerSettings: [.linkedFramework("Accelerate")]),
        // Barq, PlanetBlindTech's tashkeel engine (C++).
        .target(name: "CBarq", path: "Sources/CBarq",
                exclude: ["README.md", "LICENSE-GPL-3.0.txt"],
                sources: ["src"],
                cxxSettings: [.headerSearchPath("internal"), .unsafeFlags(["-O3", "-Wno-unused-parameter"])]),
        // Fasih's own pipeline (arabic_pipeline.py, ar_prep.py, fr_prep.py, ar_tashkeel.py, driver helpers).
        .target(name: "FasihText", dependencies: ["FasihTextSupport", "FasihPBT", "FasihClarity", "CRawi", "CBarq"],
                path: "Sources/FasihText"),
        // RHVoice with Fasih's WORLD vocoder / modulation postfilter patch (C API: include/RHVoice.h).
        // libopus 1.5.2 (float build, no neural features): decodes premium voices' recordings.
        .target(name: "COpus", path: "Sources/COpus", exclude: ["README.md", "COPYING", "vendor.sh"],
                sources: ["celt", "silk", "src"],
                cSettings: [.define("OPUS_BUILD"), .define("VAR_ARRAYS"), .define("HAVE_LRINT"), .define("HAVE_LRINTF"),
                            .headerSearchPath("celt"), .headerSearchPath("silk"), .headerSearchPath("silk/float"),
                            .headerSearchPath("src")]),

        // Static, no audio output, no compiled-in paths; see Sources/CRHVoice/README.md.
        .target(name: "CRHVoice", dependencies: ["COpus"], path: "Sources/CRHVoice",
                // units/ has one file per RHVoice source: it silences reviewed third-party warnings, then
                // #includes rhvoice/src/<same path> (no unsafeFlags needed). Both are made by vendor.sh.
                // port/ is this project's own code (the premium voices' vocoder stand-in).
                sources: ["units", "port"],
                cSettings: [.headerSearchPath("rhvoice/src/include"), .headerSearchPath("rhvoice/src/hts_engine"),
                            .headerSearchPath("rhvoice/src/core/world"), .headerSearchPath("rhvoice/src/third-party/utf8"),
                            .headerSearchPath("rhvoice/src/third-party/rapidxml"),
                            .headerSearchPath("rhvoice/src/third-party/sonic"), .headerSearchPath("boost")],
                // RHVoice derives from std::unary_function / std::binary_function (removed in C++17)
                // and std::iterator: keep them, without libc++'s deprecation warnings.
                // FASIH_US_OPUS: premium voices' recordings are Opus packets (COpus).
                cxxSettings: [.define("_LIBCPP_ENABLE_CXX17_REMOVED_UNARY_BINARY_FUNCTION"),
                              .define("_LIBCPP_DISABLE_DEPRECATION_WARNINGS"), .define("FASIH_US_OPUS", to: "1")],
                linkerSettings: [.linkedFramework("Accelerate")]),

        // The speech engine: SSML from the system, Fasih's driver logic (voices per script,
        // sentences as utterances), RHVoice, the audio output stage, voice files and settings.
        .target(name: "FasihEngine", dependencies: ["FasihText", "FasihTextSupport", "CRHVoice"], path: "Sources/FasihEngine"),

        // What the app and its speech extension share: settings and the pronunciation
        // dictionary in the App Group, the voice library, the engine host, system voices.
        // FasihNeural: the neural voices the engine speaks with (NeuralHost), in the app and the speech extension.
        // FasihPhonon: the Phonon voices (PhononHost), likewise.
        .target(name: "FasihKit", dependencies: ["FasihEngine", "FasihText", "FasihNeural", "FasihPhonon", "FasihTinyVoca"], path: "Sources/FasihKit"),

        // The voice trainer's numerical work (the original trainer's numpy, numba and pyworld): WORLD's analysis
        // files (WORLD's shared code comes from CRHVoice), features and alignment. See Sources/CTrainer/README.md.
        .target(name: "CTrainer", dependencies: ["CRHVoice", "COpus"], path: "Sources/CTrainer",
                exclude: ["README.md", "vendor.sh", "world/LICENSE-WORLD.txt", "licenses"],
                sources: ["world", "src"],
                cxxSettings: [.headerSearchPath("world"), .headerSearchPath("src"), .unsafeFlags(["-O3"])],
                linkerSettings: [.linkedFramework("Accelerate")]),

        // Voice training (the Mac app): corpus, stages and voice packs, as Fasih's trainer makes them.
        .target(name: "FasihTrainer", dependencies: ["CTrainer", "CRHVoice", "FasihKit", "FasihText", "FasihTextSupport"], path: "Sources/FasihTrainer"),
        // shine 4.0.0 (LGPL-2.0-or-later), the MP3 encoder of Convert to Audio: see Sources/CShine/README.md.
        // Two reviewed warnings silenced: labs() of a 32-bit sample and a frame's slot count, both in range.
        .target(name: "CShine", path: "Sources/CShine", exclude: ["README.md", "COPYING", "vendor.sh"], sources: ["src"],
                cSettings: [.unsafeFlags(["-Wno-shorten-64-to-32"])]),

        // Convert to Audio (Fasih 2.2): books, documents and text made into MP3, M4A, Opus or WAV files, several
        // engines at once. Only the app links it, not the speech extension.
        // CFasihAudio: the Opus encoder's set-up (opus_encoder_ctl is variadic, which Swift cannot call).
        .target(name: "CFasihAudio", dependencies: ["COpus"], path: "Sources/CFasihAudio"),
        // NeuralRenderer.swift: conversions with a neural voice (FasihNeural). ConversionPhonon.swift: with Phonon voices
        // (FasihPhonon). Preview/: the converted file's player (its Ogg Opus files decoded by COpus).
        .target(name: "FasihConvert", dependencies: ["FasihKit", "FasihEngine", "FasihText", "CShine", "CFasihAudio", "COpus", "FasihNeural",
                                                     "FasihPhonon"],
                path: "Sources/FasihConvert"),
        .testTarget(name: "FasihConvertTests", dependencies: ["FasihConvert", "FasihKit", "FasihEngine", "FasihText", "COpus", "FasihNeural",
                                                             "FasihPhonon"],
                    path: "Tests/FasihConvertTests", exclude: ["Fixtures"]),

        // Neural voices (Fasih 2.2): nipponjo's MixerTTS / FastPitch acoustic models and Vocos vocoders, downloaded
        // by the user. CNeural runs their ONNX graphs with Accelerate, the weights mapped from an aligned copy of
        // the model (clean memory), and holds the port of upstream's neural_host (block scheduling, limiter); the speed
        // beyond the model's pace by Sonic (CSonic), as upstream's since 46b2691.
        .target(name: "CNeural", dependencies: ["CSonic"], path: "Sources/CNeural",
                cSettings: [.define("ACCELERATE_NEW_LAPACK"), .unsafeFlags(["-O3"])],
                linkerSettings: [.linkedFramework("Accelerate")]),
        // eSpeak NG (GPL-3.0), English only: the English neural voices' phonemes (IPA).
        // eSpeak NG 1.52.0's text-to-phonemes code, unchanged, compiled through units/ (vendor.sh; README.md): no audio,
        // no MBROLA, no async thread. port/config.h is its configuration; -fwrapv as eSpeak NG's own build has it.
        .target(name: "CESpeakNG", path: "Sources/CESpeakNG",
                exclude: ["README.md", "COPYING", "vendor.sh", "espeak-ng"],
                sources: ["units", "fasih_espeak.c"],
                cSettings: [.headerSearchPath("port"), .headerSearchPath("espeak-ng/src/include"),
                            .headerSearchPath("espeak-ng/src/include/compat"),
                            .headerSearchPath("espeak-ng/src/ucd-tools/src/include"), .unsafeFlags(["-fwrapv"])]),
        // English text to IPA (ESpeak.ipa), with eSpeak NG's English data built by CESpeakNG/vendor.sh.
        .target(name: "FasihESpeak", dependencies: ["CESpeakNG"], path: "Sources/FasihESpeak",
                resources: [.copy("espeak-ng-data")]),
        // The Arabic front end of the neural voices: Fasih's fixes (neural.py), Buckwalter, Nawar Halabi's
        // phonetiser (CC BY-NC 4.0) as nipponjo's tts_arabic adapts it, and the models' symbol ids.
        .target(name: "FasihNeuralText", dependencies: ["FasihTextSupport"], path: "Sources/FasihNeuralText", exclude: ["licenses"]),
        .target(name: "FasihNeural", dependencies: ["CNeural", "FasihNeuralText", "FasihESpeak", "FasihTextSupport"],
                path: "Sources/FasihNeural", exclude: ["README.md"]),

        .testTarget(name: "FasihNeuralTests", dependencies: ["FasihNeural", "FasihNeuralText", "FasihESpeak", "CNeural"],
                    path: "Tests/FasihNeuralTests", exclude: ["Fixtures"]),
        .testTarget(name: "FasihNeuralTextTests", dependencies: ["FasihNeuralText", "FasihTextSupport"],
                    path: "Tests/FasihNeuralTextTests", exclude: ["Fixtures"]),
        .testTarget(name: "FasihESpeakTests", dependencies: ["FasihESpeak"], path: "Tests/FasihESpeakTests"),

        // Phonon voices (Fasih 2.23): Gradium's streaming model, downloaded by the user as Core ML bundles, one per
        // language. CPhonon is the port of upstream's phonon_host.c (the sound of each frame: pitch, speed, silence, tone,
        // level, the hold-back); FasihPhonon loads a bundle through ptts's C interface (PhononCore), gives each voice
        // the text upstream gives it, and matches it to Fasih's own voices (PhononCalibrator). On an Intel Mac there is
        // no Phonon: CPhonon/ptts_intel.c lets the universal app link (App/project.yml), FasihPhonon is compiled out.
        .target(name: "CPhonon", dependencies: ["CSonic"], path: "Sources/CPhonon"),
        // Sonic (Apache 2.0), the speed changer of Fasih's own voices, as RHVoice vendors it, compiled under names of its
        // own (fasih_sonic*) for the Phonon chain and the neural voices, beside RHVoice's copy.
        .target(name: "CSonic", path: "Sources/CSonic"),
        .target(name: "FasihPhonon", dependencies: ["CPhonon", "FasihTextSupport", "FasihNeuralText",
                                                    .product(name: "ptts", package: "xn-ptts")],
                path: "Sources/FasihPhonon", exclude: ["README.md", "licenses"], linkerSettings: [.linkedFramework("Accelerate")]),
        // A Phonon voice from the user's own file (Fasih 3.0): read, made into a voice of a model with that model's speaker
        // projection (projections/: one tensor of each of Gradium's models, CC BY-NC 4.0, 512 KB each, see its
        // NOTICE.md), and kept through updates. The app only: the speech extension never adds a voice.
        // CPhononVoice: the projection itself (C, for its speed in a development build).
        .target(name: "CPhononVoice", path: "Sources/CPhononVoice"),
        .target(name: "FasihPhononImport", dependencies: ["CPhononVoice", "FasihPhonon", "FasihKit"], path: "Sources/FasihPhononImport",
                resources: [.copy("projections")]),
        .testTarget(name: "FasihPhononTests", dependencies: ["FasihPhonon", "CPhonon", "FasihTextSupport", "FasihKit",
                                                             "FasihPhononImport", "FasihEngine", "FasihText"],
                    path: "Tests/FasihPhononTests", exclude: ["Fixtures"]),
        // phonon-probe: a Phonon bundle timed (load, voice, first audio, real-time factor, memory); see its main.swift.
        .executableTarget(name: "phonon-probe",
                          dependencies: ["FasihPhonon", "FasihText", "FasihNeuralText", .product(name: "ptts", package: "xn-ptts")],
                          path: "Tools/phonon-probe"),

        .testTarget(name: "FasihEngineTests", dependencies: ["FasihEngine", "FasihText", "FasihKit", "FasihNeural"],
                    path: "Tests/FasihEngineTests"),
        .testTarget(name: "FasihTextTests", dependencies: ["FasihText", "FasihTextSupport", "FasihPBT"], path: "Tests/FasihTextTests"),
        .testTarget(name: "FasihPBTTests", dependencies: ["FasihPBT", "FasihTextSupport"], path: "Tests/FasihPBTTests"),
        .testTarget(name: "FasihClarityTests", dependencies: ["FasihClarity", "FasihTextSupport"], path: "Tests/FasihClarityTests"),
        .testTarget(name: "CRHVoiceTests", dependencies: ["CRHVoice"], path: "Tests/CRHVoiceTests"),
        .testTarget(name: "FasihTrainerTests", dependencies: ["FasihTrainer", "CTrainer", "FasihKit"], path: "Tests/FasihTrainerTests"),
    ],
    swiftLanguageModes: [.v5],
    cLanguageStandard: .c11,
    cxxLanguageStandard: .cxx17
)
