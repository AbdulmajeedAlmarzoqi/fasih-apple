/* The voice trainer's labeller: RHVoice's make-hts-labels utility, in the engine (this project's own code, adapted
   from RHVoice's src/utils/make-hts-labels.cpp; see README.md). */
#ifndef FASIH_LABELS_H
#define FASIH_LABELS_H
#ifdef __cplusplus
extern "C" {
#endif

/* Full-context labels for the sentences (<s>) of the SSML document at ssml_path, as `RHVoice-make-hts-labels`
   writes them for Fasih's trainer.
   - mono_dir NULL: out_dir/PREFIX_N.lab for the N-th sentence, from 1, without times (`-p PREFIX`).
   - mono_dir set: for each .lab file of mono_dir, in name order, the next sentence with the file's aligned times
     and pauses, written under the same name in out_dir (`-l MONO_DIR`).
   language_dir is the RHVoice language folder; voice_dir a voice of that language, which only needs its voice.info
   (a language loads when one of its voices is listed); config_path a folder for RHVoice.conf (it may be empty).
   Returns the number of files written, or -1 with a message in error. */
int fasih_labels_write(const char* language_dir, const char* voice_dir, const char* config_path,
                       const char* ssml_path, const char* out_dir, const char* prefix, const char* mono_dir,
                       char* error, unsigned long error_size);

#ifdef __cplusplus
}
#endif
#endif
