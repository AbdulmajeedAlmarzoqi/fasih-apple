// numpy's random generator, for the one draw the original trainer makes with it (unit/build_models.py:
// np.random.default_rng(1).choice(n, size, replace=False), the units the models learn from): SeedSequence, PCG64
// (XSL-RR, the 128-bit multiplier), Lemire's bounded integers and Generator.choice's partial Fisher-Yates shuffles.
#include "CTrainer.h"

#include <vector>

namespace {

typedef unsigned __int128 u128;

// numpy.random.SeedSequence(entropy).generate_state(n_words, uint32)
std::vector<uint32_t> seed_sequence(uint32_t entropy, int n_words) {
    const uint32_t INIT_A = 0x43b0d7e5, MULT_A = 0x931e8875, INIT_B = 0x8b51f9dd, MULT_B = 0x58f38ded;
    const uint32_t MIX_MULT_L = 0xca01f9dd, MIX_MULT_R = 0x4973f715;
    uint32_t hash_const = INIT_A;
    auto hashmix = [&](uint32_t value) {
        value ^= hash_const;
        hash_const *= MULT_A;
        value *= hash_const;
        value ^= value >> 16;
        return value;
    };
    auto mix = [&](uint32_t x, uint32_t y) {
        uint32_t r = MIX_MULT_L * x - MIX_MULT_R * y;
        r ^= r >> 16;
        return r;
    };
    uint32_t pool[4];
    for (int i = 0; i < 4; i++) pool[i] = hashmix(i == 0 ? entropy : 0);
    for (int s = 0; s < 4; s++)
        for (int d = 0; d < 4; d++)
            if (s != d) pool[d] = mix(pool[d], hashmix(pool[s]));
    std::vector<uint32_t> out(n_words);
    uint32_t hc = INIT_B;
    for (int i = 0; i < n_words; i++) {
        uint32_t v = pool[i % 4];
        v ^= hc;
        hc *= MULT_B;
        v *= hc;
        v ^= v >> 16;
        out[i] = v;
    }
    return out;
}

struct PCG64 {
    u128 state = 0, inc = 0;
    bool has32 = false;
    uint32_t buffered = 0;

    static constexpr u128 MULT = ((u128)0x2360ED051FC65DA4ull << 64) | 0x4385DF649FCCF645ull;

    void step() { state = state * MULT + inc; }

    // PCG64(SeedSequence(seed)): generate_state(4, uint64) as (seed high, seed low, inc high, inc low)
    explicit PCG64(uint32_t seed) {
        std::vector<uint32_t> w = seed_sequence(seed, 8);
        uint64_t v[4];
        for (int i = 0; i < 4; i++) v[i] = (uint64_t)w[2 * i] | ((uint64_t)w[2 * i + 1] << 32);
        u128 initstate = ((u128)v[0] << 64) | v[1], initseq = ((u128)v[2] << 64) | v[3];
        state = 0;
        inc = (initseq << 1) | 1;
        step();
        state += initstate;
        step();
    }

    uint64_t next64() {
        step();
        uint64_t x = (uint64_t)(state >> 64) ^ (uint64_t)state;
        unsigned rot = (unsigned)(state >> 122);
        return (x >> rot) | (x << ((64 - rot) & 63));
    }

    uint32_t next32() {
        if (has32) { has32 = false; return buffered; }
        uint64_t n = next64();
        has32 = true;
        buffered = (uint32_t)(n >> 32);
        return (uint32_t)n;
    }

    // random_bounded_uint64(off 0, rng, masked no) for rng within 32 bits: Lemire's method
    uint64_t bounded(uint64_t rng) {
        if (rng == 0) return 0;
        if (rng == 0xFFFFFFFFull) return next32();
        const uint32_t excl = (uint32_t)rng + 1;
        uint64_t m = (uint64_t)next32() * excl;
        uint32_t leftover = (uint32_t)m;
        if (leftover < excl) {
            const uint32_t threshold = (UINT32_MAX - (uint32_t)rng) % excl;
            while (leftover < threshold) { m = (uint64_t)next32() * excl; leftover = (uint32_t)m; }
        }
        return m >> 32;
    }

    // _shuffle_int: for i from n-1 down to first, swap data[i] with data[bounded(i)]
    void shuffle(int64_t n, int64_t first, int64_t *data) {
        for (int64_t i = n - 1; i >= first; i--) {
            int64_t j = (int64_t)bounded((uint64_t)i);
            int64_t t = data[j]; data[j] = data[i]; data[i] = t;
        }
    }
};

}  // namespace

extern "C" int ctr_numpy_choice(uint32_t seed, int64_t population, int64_t size, int64_t *out) {
    if (size > population || size < 0) return -1;
    PCG64 rng(seed);
    if (population > 10000 && size > population / 50) {
        // tail shuffle: the last `size` places of a partial Fisher-Yates shuffle, already in random order
        std::vector<int64_t> idx(population);
        for (int64_t i = 0; i < population; i++) idx[i] = i;
        rng.shuffle(population, std::max<int64_t>(population - size, 1), idx.data());
        for (int64_t i = 0; i < size; i++) out[i] = idx[population - size + i];
        return 0;
    }
    // Floyd's algorithm with numpy's open-addressing set, then a shuffle
    uint64_t setSize = (uint64_t)(1.2 * (double)size), mask = setSize;
    for (int s = 1; s <= 32; s <<= 1) mask |= mask >> s;
    std::vector<uint64_t> hash(mask + 1, ~0ull);
    for (int64_t j = population - size; j < population; j++) {
        uint64_t val = rng.bounded((uint64_t)j), loc = val & mask;
        while (hash[loc] != ~0ull && hash[loc] != val) loc = (loc + 1) & mask;
        if (hash[loc] == ~0ull) {
            hash[loc] = val;
            out[j - population + size] = (int64_t)val;
        } else {
            loc = (uint64_t)j & mask;
            while (hash[loc] != ~0ull) loc = (loc + 1) & mask;
            hash[loc] = (uint64_t)j;
            out[j - population + size] = j;
        }
    }
    rng.shuffle(size, 1, out);
    return 0;
}
