/* A premium voice's unit table, mapped instead of built in memory (this project's own code; see README.md). */
#ifndef FASIH_UNITS_H
#define FASIH_UNITS_H
#ifdef __cplusplus
extern "C" {
#endif

/* Loads the premium voice in voice_data_dir (its data folder: units.bin, audio.opa, ...) as the engine does, and
   writes units.map beside it: the unit table, its indexes, the pitch marks and the packet offsets, laid out as the
   engine uses them, which a voice then maps read-only instead of building in memory. Returns 0, or -1 with a
   message in error. Takes about as much memory as the voice did before, for a moment: call it in the app, not in
   the speech extension (whose access to the voices is read-only). */
int fasih_units_write_map(const char* voice_data_dir, char* error, unsigned long error_size);

/* 1 when voice_data_dir/units.map was made from the folder's present files by this engine, else 0. */
int fasih_units_map_is_current(const char* voice_data_dir);

#ifdef __cplusplus
}
#endif
#endif
