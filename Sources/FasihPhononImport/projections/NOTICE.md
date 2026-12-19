# The Phonon models' speaker projections

By Gradium, under Creative Commons Attribution-NonCommercial 4.0 International (`LICENSE-model.txt`,
https://creativecommons.org/licenses/by-nc/4.0/): **for noncommercial use only**, as the Phonon models they are part of.

Each file is one tensor of one of Gradium's Phonon models, `flow_lm.condition_provider.conditioners.speaker_wavs.output_proj.weight`
(BF16, little-endian, [512, 512]), copied byte for byte and otherwise unchanged: what turns a voice as Gradium
publishes it, or makes it in Gradium Studio, into that model's voice. Gradium's Core ML export of the models, which Fasih
downloads, leaves this tensor out, so the app carries it to add a voice from a file. Only the app does; the speech
extension has no copy.

Made by `Tools/phonon/make_projections.py` from the checkpoints the app's Core ML bundles were exported from. The
multilingual model's checkpoint (`base.bf16`) is the copy in OnjLouis's Phonon add-on for NVDA, which holds Gradium's
tensors saved in another order.

| File | Model | SHA-256 of its model.safetensors | SHA-256 of the file |
|---|---|---|---|
| `ar.bf16` | gradium/phonon-40m-ar@ca178996b704fe683460e475b7bdc4e409381382 | `97a5a65df2fe7ea74b6613ea9b6ac73c8e6df37c462ff39d7961bf095110f37d` | `a09d4de3b27b1fac4154189969ad882d4956958bec6dfb4acad1a1097be6df52` |
| `base.bf16` | gradium/phonon-40m-multilingual@1537ce46c64f42903e0d608b132ccb073dac46d2 | `79ae43d94821bc372ca00c3c81178881a0781c0af098b7be7d89af0130615701` | `89415917a148e7b31ff1849cee381165b4551c0d6ceea1417e15b63aebe65c3b` |
| `fi.bf16` | gradium/phonon-40m-fi@a824fb0974ccd069372022d154ce69c21835717c | `c6d242e8084c56b00209d86a510ed8e99ba588533029a7f0ba680cf320b0f5dd` | `c69fc4a40b37bbdad0a2545213a10299e28205c107d1ef3fa59d25a48de93edd` |
| `hi.bf16` | gradium/phonon-40m-hi@bca09534eb973fcacf087f67cab8e8400eba7451 | `1a7229f4bbb14cddc91738aaf33b0fd53eece94a6fba8399d8e9726379c3d1cc` | `71ec017ca45f91270f4e6ac45850c62050b3e574f203af6f530b4fc335342830` |
| `it.bf16` | gradium/phonon-40m-it@8dee8696bdeb7e7df54792e656e9ae7c00ad1ea9 | `a745ce986b4c6a5c65a48f9f7d78f3ab909e12964787d8c2f91ca2c7d0899ba7` | `07db2fe1d8a8395e1d95366ca3f42ae89828ae2a879ea2b99a344156b47642ff` |
| `ja.bf16` | gradium/phonon-40m-ja@3836dd92b398740fa098b4f1339adb057fa64a4a | `7942792fbd3fd7e1f291e84a2b6fd503ab83f4e3f941de55391a4961f55c2987` | `259c9fa8dd4af9edc96f8313456056119d7d3f8f7ada527ca2310fc64266653f` |
| `ko.bf16` | gradium/phonon-40m-ko@465cbb073b089036a411a2b4884be569ef59cc3d | `32f6a9bab78e1c0134b0f3c9d64803a5a750178da176591911bdebb7fc05e902` | `334e17b3219a35b6f662168acde92a31033a1572f5cbdcb2c2d38fd135fb6e9d` |
| `nl.bf16` | gradium/phonon-40m-nl@327dae12de9b8e6669f9a78ef0df08f13dc55b1d | `533a53d8e32177272be86508cec466d7ece293788df379b9ed56565fabf8c3ec` | `fea14ee909636d82874defd417174c409d88249bfaf0b379c8bcbb8b31489171` |
| `no.bf16` | gradium/phonon-40m-no@af20d77ddb926d808a064c09ad560b8dd493f4e5 | `e40c081c80a97afe267dfee7a238143ab595e49508ee712cc4e95660bd83e9e5` | `94503d03cf7980092a870ada5238cd815d4f9f4b64ad6ca0ec990e5fcae11ddf` |
| `pl.bf16` | gradium/phonon-40m-pl@e8c97ceb00e15e1273849ed1e2114c0950409baf | `43e48b4c3dbf5754f90a22550999fb6648a0c19446628d81397c076df1cdabcc` | `20456b3c60883bee3c5aa1fc6c211d6a115606ccc89aca6da2442853c44a2e01` |
| `sv.bf16` | gradium/phonon-40m-sv@0aa0272c5c36c98f82abe4c7019a76b5cd9296bd | `dacfdbede1867be3989b1739aab0b13915f16b335dcefc1a13803087aae15f59` | `a5769f7e1e8e464707fe7052cedf8ab19340746ab5499ba80c6b66afa63113d7` |
