# The Rust crates in Gradium's Phonon core

`PhononCore.xcframework`, the compiled core of Gradium's `ptts` Swift package (github.com/gradium-ai/xn-ptts, v0.9.0,
commit cdb528cd7569514fbd77830bce31f6fe2233bb68), which FasihPhonon links on Apple silicon, is the static library of
the `ptts-ffi` crate. Its crates, as xn-ptts v0.9.0's Cargo.lock (SHA-256
94aa0695cf60e71fb4224f6b5366adeb9a548e6a5fcbc4ba67cbc63c8420543d) resolves them for the build of that framework
(`ios/build-xcframework.sh`: `-p ptts-ffi --features accelerate,kai`), for iPhone, the iOS simulator and Apple-silicon
Macs, listed with:

    cargo tree -p ptts-ffi --features accelerate,kai --target <aarch64-apple-ios | aarch64-apple-ios-sim |
        aarch64-apple-darwin> -e normal --prefix none --format "{p}|{l}" --offline --locked

With the `kai` feature, the `xn` crate also compiles into it a few of Arm's KleidiAI kernels (v1.24.0, Apache-2.0,
vendored in `xn`'s `third_party/kleidiai`, with their copyright headers), for speech to text on the CPU, which Phonon
does not use.

xn-ptts itself is MIT or Apache-2.0 (`xn-ptts-LICENSE-MIT`, `xn-ptts-LICENSE-APACHE`); each crate below is under the
licence it declares, every one of them permissive. Gradium's Phonon models and voices are not part of this repository
(the app downloads them when asked): the models are CC BY-NC 4.0 (not for commercial use), the voices Apache-2.0, each
bundle carrying its licences (LICENSE-model.txt, LICENSE-voices.txt and NOTICE.txt).

## Linked into the core

| Crate | Version | Licence |
|---|---|---|
| ahash | 0.8.12 | MIT OR Apache-2.0 |
| aho-corasick | 1.1.4 | Unlicense OR MIT |
| allocator-api2 | 0.2.21 | MIT OR Apache-2.0 |
| anyhow | 1.0.102 | MIT OR Apache-2.0 |
| base64 | 0.13.1 | MIT/Apache-2.0 |
| bit-set | 0.8.0 | Apache-2.0 OR MIT |
| bit-vec | 0.8.0 | Apache-2.0 OR MIT |
| bitflags | 1.3.2 | MIT/Apache-2.0 |
| bitflags | 2.11.1 | MIT OR Apache-2.0 |
| block2 | 0.6.2 | MIT |
| bytemuck | 1.25.0 | Zlib OR Apache-2.0 OR MIT |
| byteorder | 1.5.0 | Unlicense OR MIT |
| bytes | 1.11.1 | MIT |
| castaway | 0.2.4 | MIT |
| cfg-if | 1.0.4 | MIT OR Apache-2.0 |
| compact_str | 0.9.0 | MIT |
| crossbeam-deque | 0.8.6 | MIT OR Apache-2.0 |
| crossbeam-epoch | 0.9.18 | MIT OR Apache-2.0 |
| crossbeam-utils | 0.8.21 | MIT OR Apache-2.0 |
| daachorse | 1.0.1 | MIT OR Apache-2.0 |
| darling | 0.20.11 | MIT |
| darling_core | 0.20.11 | MIT |
| dary_heap | 0.3.9 | MIT OR Apache-2.0 |
| dasp_frame | 0.11.0 | MIT OR Apache-2.0 |
| dasp_sample | 0.11.0 | MIT OR Apache-2.0 |
| derive_builder | 0.20.2 | MIT OR Apache-2.0 |
| derive_builder_core | 0.20.2 | MIT OR Apache-2.0 |
| dispatch2 | 0.3.1 | Zlib OR Apache-2.0 OR MIT |
| dyn-stack | 0.13.2 | MIT |
| ebur128 | 0.1.10 | MIT |
| either | 1.15.0 | MIT OR Apache-2.0 |
| equivalent | 1.0.2 | Apache-2.0 OR MIT |
| esaxx-rs | 0.1.10 | Apache-2.0 |
| fancy-regex | 0.17.0 | MIT |
| fnv | 1.0.7 | Apache-2.0 / MIT |
| foldhash | 0.2.0 | Zlib |
| getrandom | 0.3.4 | MIT OR Apache-2.0 |
| getrandom | 0.4.2 | MIT OR Apache-2.0 |
| graphon | 0.9.0 | MIT OR Apache-2.0 (part of xn-ptts) |
| half | 2.7.1 | MIT OR Apache-2.0 |
| hashbrown | 0.16.1 | MIT OR Apache-2.0 |
| heck | 0.5.0 | MIT OR Apache-2.0 |
| ident_case | 1.0.1 | MIT/Apache-2.0 |
| itertools | 0.14.0 | MIT OR Apache-2.0 |
| itoa | 1.0.18 | MIT OR Apache-2.0 |
| libc | 0.2.186 | MIT OR Apache-2.0 |
| libm | 0.2.16 | MIT |
| log | 0.4.29 | MIT OR Apache-2.0 |
| macro_rules_attribute | 0.2.2 | Apache-2.0 OR MIT OR Zlib |
| memchr | 2.8.0 | Unlicense OR MIT |
| memmap2 | 0.9.10 | MIT OR Apache-2.0 |
| minimal-lexical | 0.2.1 | MIT/Apache-2.0 |
| monostate | 0.1.18 | MIT OR Apache-2.0 |
| nom | 7.1.3 | MIT |
| num-complex | 0.4.6 | MIT OR Apache-2.0 |
| num-integer | 0.1.46 | MIT OR Apache-2.0 |
| num-traits | 0.2.19 | MIT OR Apache-2.0 |
| num_cpus | 1.17.0 | MIT OR Apache-2.0 |
| objc2 | 0.6.4 | MIT |
| objc2-core-foundation | 0.3.2 | Zlib OR Apache-2.0 OR MIT |
| objc2-core-graphics | 0.3.2 | Zlib OR Apache-2.0 OR MIT |
| objc2-core-ml | 0.3.2 | Zlib OR Apache-2.0 OR MIT |
| objc2-core-video | 0.3.2 | Zlib OR Apache-2.0 OR MIT |
| objc2-encode | 4.1.0 | MIT |
| objc2-foundation | 0.3.2 | MIT |
| objc2-image-io | 0.3.2 | Zlib OR Apache-2.0 OR MIT |
| objc2-metal | 0.3.2 | Zlib OR Apache-2.0 OR MIT |
| once_cell | 1.21.4 | MIT OR Apache-2.0 |
| pin-project-lite | 0.2.17 | Apache-2.0 OR MIT |
| ppv-lite86 | 0.2.21 | MIT OR Apache-2.0 |
| primal-check | 0.3.4 | MIT OR Apache-2.0 |
| proc-macro2 | 1.0.106 | MIT OR Apache-2.0 |
| prost | 0.13.5 | Apache-2.0 |
| ptts | 0.9.0 | MIT OR Apache-2.0 (part of xn-ptts) |
| ptts-coreml | 0.9.0 | MIT OR Apache-2.0 (part of xn-ptts) |
| ptts-ffi | 0.9.0 | MIT OR Apache-2.0 (part of xn-ptts) |
| pulp | 0.22.2 | MIT |
| pulp-wasm-simd-flag | 0.1.0 | MIT |
| quote | 1.0.45 | MIT OR Apache-2.0 |
| rand | 0.9.4 | MIT OR Apache-2.0 |
| rand_chacha | 0.9.0 | MIT OR Apache-2.0 |
| rand_core | 0.9.5 | MIT OR Apache-2.0 |
| rand_distr | 0.5.1 | MIT OR Apache-2.0 |
| raw-cpuid | 11.6.0 | MIT |
| rayon | 1.12.0 | MIT OR Apache-2.0 |
| rayon-cond | 0.4.0 | Apache-2.0/MIT |
| rayon-core | 1.13.0 | MIT OR Apache-2.0 |
| realfft | 3.5.0 | MIT |
| reborrow | 0.5.5 | MIT |
| regex | 1.12.3 | MIT OR Apache-2.0 |
| regex-automata | 0.4.14 | MIT OR Apache-2.0 |
| regex-syntax | 0.8.10 | MIT OR Apache-2.0 |
| rubato | 0.15.0 | MIT |
| rustfft | 6.4.1 | MIT OR Apache-2.0 |
| ryu | 1.0.23 | Apache-2.0 OR BSL-1.0 |
| safetensors | 0.7.0 | Apache-2.0 |
| serde | 1.0.228 | MIT OR Apache-2.0 |
| serde_core | 1.0.228 | MIT OR Apache-2.0 |
| serde_json | 1.0.149 | MIT OR Apache-2.0 |
| smallvec | 1.15.1 | MIT OR Apache-2.0 |
| spm_precompiled | 0.1.4 | Apache-2.0 |
| stable_deref_trait | 1.2.1 | MIT OR Apache-2.0 |
| static_assertions | 1.1.0 | MIT OR Apache-2.0 |
| strength_reduce | 0.2.4 | MIT OR Apache-2.0 |
| strsim | 0.11.1 | MIT |
| syn | 2.0.117 | MIT OR Apache-2.0 |
| synstructure | 0.13.2 | MIT |
| sysctl | 0.6.0 | MIT |
| thiserror | 1.0.69 | MIT OR Apache-2.0 |
| thiserror | 2.0.18 | MIT OR Apache-2.0 |
| tokenizers | 0.23.1 | Apache-2.0 |
| tracing | 0.1.44 | MIT |
| tracing-core | 0.1.36 | MIT |
| transpose | 0.2.3 | MIT OR Apache-2.0 |
| unicode-ident | 1.0.24 | (MIT OR Apache-2.0) AND Unicode-3.0 |
| unicode-normalization-alignments | 0.1.12 | MIT/Apache-2.0 |
| unicode-segmentation | 1.13.2 | MIT OR Apache-2.0 |
| unicode_categories | 0.1.1 | MIT OR Apache-2.0 |
| uuid | 1.23.1 | Apache-2.0 OR MIT |
| xn | 0.2.16 | MIT/Apache-2.0 |
| xn-gemm | 0.20.2 | MIT |
| xn-gemm-c32 | 0.20.2 | MIT |
| xn-gemm-c64 | 0.20.2 | MIT |
| xn-gemm-common | 0.20.2 | MIT |
| xn-gemm-f16 | 0.20.2 | MIT |
| xn-gemm-f32 | 0.20.2 | MIT |
| xn-gemm-f64 | 0.20.2 | MIT |
| yoke | 0.8.2 | Unicode-3.0 |
| zerocopy | 0.8.48 | BSD-2-Clause OR Apache-2.0 OR MIT |
| zerofrom | 0.1.7 | Unicode-3.0 |
| zmij | 1.0.21 | MIT |

## Used to build it (procedural macros, not linked)

| Crate | Version | Licence |
|---|---|---|
| bytemuck_derive | 1.10.2 | Zlib OR Apache-2.0 OR MIT |
| darling_macro | 0.20.11 | MIT |
| derive_builder_macro | 0.20.2 | MIT OR Apache-2.0 |
| dyn-stack-macros | 0.1.3 | MIT |
| enum-as-inner | 0.6.1 | MIT/Apache-2.0 |
| macro_rules_attribute-proc_macro | 0.2.2 | Apache-2.0 OR MIT OR Zlib |
| monostate-impl | 0.1.18 | MIT OR Apache-2.0 |
| paste | 1.0.15 | MIT OR Apache-2.0 |
| prost-derive | 0.13.5 | Apache-2.0 |
| rustversion | 1.0.22 | MIT OR Apache-2.0 |
| seq-macro | 0.3.6 | MIT OR Apache-2.0 |
| serde_derive | 1.0.228 | MIT OR Apache-2.0 |
| thiserror-impl | 1.0.69 | MIT OR Apache-2.0 |
| thiserror-impl | 2.0.18 | MIT OR Apache-2.0 |
| tracing-attributes | 0.1.31 | MIT |
| yoke-derive | 0.8.2 | Unicode-3.0 |
| zerocopy-derive | 0.8.48 | BSD-2-Clause OR Apache-2.0 OR MIT |
| zerofrom-derive | 0.1.7 | Unicode-3.0 |
