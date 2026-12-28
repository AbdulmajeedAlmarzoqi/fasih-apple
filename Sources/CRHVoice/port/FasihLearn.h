/* A premium voice's join network (this project's own code; see README.md): Fasih 2.2's learner,
   unit/src/us_learn.cpp (fasih-us-learn), as functions. The engine only ever loads the network
   (rhvoice/patches/fasih-apple-join-net.patch); the app learns it with these. */
#ifndef FASIH_LEARN_H
#define FASIH_LEARN_H
#ifdef __cplusplus
extern "C" {
#endif

/* The version of the network files the engine reads and writes (jnet::VERSION in us_core.cpp; JoinNetworkTests checks
   that a learned file says it). Fasih 3.1 changed how edge pitch is measured. Older networks are left unused until learned
   again. */
#define FASIH_JOIN_NET_VERSION 3

/* fasih_join_net_learn's results. */
enum {
    FASIH_LEARN_DONE = 0,        /* join.fasihnet written, and the engine loads it */
    FASIH_LEARN_NOT_BETTER = 1,  /* it did not rank the real next unit first more often than the plain join cost
                                    (or the voice is too small to learn from): nothing written */
    FASIH_LEARN_CANCELLED = 2,   /* stopped by progress or *cancel: nothing written */
    FASIH_LEARN_FAILED = -1      /* an error (the voice does not load, the file cannot be written): see error */
};

/* Learns the join network of the premium voice in voice_data_dir (its data folder: units.bin, audio.opa, ...) as
   fasih-us-learn does (join_net::build): every unit's sound measured from its recordings, the network trained from a
   fixed seed for a fixed number of steps, then checked on held-out joins. When it does better than the plain join
   cost, join.fasihnet is written beside the voice (to join.fasihnet.part, then renamed, so a half-written file is never
   read). The same voice gives the same file every time. Takes a minute or two on a Mac (Fasih 2.23: four passes over
   the voice's joins) and, for a large voice, about 200 MB: run it in the app, never in the speech extension.
   progress(fraction from 0 to 1, user) is called now and then from the calling thread (may be NULL), the fraction
   going as the time does (each of the learner's stages weighed by its work); returning 0 from
   it, or *cancel (may be NULL) becoming nonzero, stops the work. accuracy_net and accuracy_plain (may be NULL) get the
   held-out accuracies: how often the real next unit ranked first among 8 of the same sound, by the network and by
   plain mel distance. Returns one of the FASIH_LEARN_ values; error gets a message unless the result is DONE. */
int fasih_join_net_learn(const char* voice_data_dir, int (*progress)(double fraction, void* user), void* user,
                         const volatile int* cancel, double* accuracy_net, double* accuracy_plain,
                         char* error, unsigned long error_size);

/* 1 when voice_data_dir/join.fasihnet is a network of the voice's present unit table, which the engine loads (it
   checks the file as the engine does, mapped, without reading the recordings), else 0. accuracy_net and
   accuracy_plain (may be NULL) get the held-out accuracies it was learned with. Loads the voice's unit table:
   call it in the app. */
int fasih_join_net_valid(const char* voice_data_dir, double* accuracy_net, double* accuracy_plain);

/* The same check for a network file anywhere (one copied from iCloud, before it takes the voice's own place). */
int fasih_join_net_valid_file(const char* voice_data_dir, const char* file, double* accuracy_net, double* accuracy_plain);

#ifdef __cplusplus
}
#endif
#endif
