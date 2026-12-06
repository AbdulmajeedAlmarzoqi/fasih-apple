// Converts RHVoice FST files (a language's g2p.fst, cmulex.fst, lseq.fst and the others) into the layout the
// engine maps instead of reading (fst::load_mapped in Sources/CRHVoice/rhvoice/src/core/fst.cpp): the same
// alphabets, states and arcs, in the device's byte order and aligned, so a large dictionary takes none of the
// speech extension's memory and nothing is read before the first lookup.
//
// usage: fst_map FILE...    each file is converted in place; a file already converted is left as it is.
// Built and run by prepare_resources.sh (xcrun clang++ -std=c++17 -O2 fst_map.cpp -o fst_map).
//
// RHVoice's format, big-endian: per part an alphabet (u16 number of symbols, each a u8 length and its bytes) and
// its states (u32 number of states; each a u8 final flag, a u32 number of arcs and its arcs: u32 target,
// u16 input symbol, u16 output symbol); after the first part, optionally a u8 number of further parts.
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <iostream>
#include <iterator>
#include <stdexcept>
#include <string>
#include <vector>

namespace {

struct Reader {
    const std::vector<uint8_t>& d;
    size_t at = 0;
    void need(size_t n) const {
        if (n > d.size() - at) throw std::runtime_error("truncated at byte " + std::to_string(at));
    }
    uint8_t u8() { need(1); return d[at++]; }
    uint16_t u16() { need(2); uint16_t v = uint16_t(d[at] << 8 | d[at + 1]); at += 2; return v; }
    uint32_t u32() {
        need(4);
        uint32_t v = uint32_t(d[at]) << 24 | uint32_t(d[at + 1]) << 16 | uint32_t(d[at + 2]) << 8 | d[at + 3];
        at += 4;
        return v;
    }
    void skip(size_t n) { need(n); at += n; }
};

struct Arc { uint32_t target; uint16_t isymbol, osymbol; };
static_assert(sizeof(Arc) == 8, "an arc as the engine's struct arc");

struct Part {
    std::vector<uint8_t> alphabet;   // as RHVoice writes it: the engine reads it with alphabet::load
    std::vector<uint32_t> index;     // first arc of each state, top bit for a final state, then the number of arcs
    std::vector<Arc> arcs;
};

Part readPart(Reader& r) {
    Part p;
    const size_t start = r.at;
    const uint16_t symbols = r.u16();
    for (uint16_t i = 0; i < symbols; ++i) r.skip(r.u8());
    p.alphabet.assign(r.d.begin() + long(start), r.d.begin() + long(r.at));
    const uint32_t states = r.u32();
    if (states >= 0x7fffffffu) throw std::runtime_error("too many states");
    p.index.reserve(size_t(states) + 1);
    for (uint32_t s = 0; s < states; ++s) {
        const bool final = r.u8() != 0;
        const uint32_t n = r.u32();
        if (p.arcs.size() + n >= 0x7fffffffu) throw std::runtime_error("too many arcs");
        p.index.push_back(uint32_t(p.arcs.size()) | (final ? 0x80000000u : 0u));
        r.need(size_t(n) * 8);
        for (uint32_t k = 0; k < n; ++k) {
            Arc a{r.u32(), r.u16(), 0};
            a.osymbol = r.u16();
            p.arcs.push_back(a);
        }
    }
    p.index.push_back(uint32_t(p.arcs.size()));
    for (const Arc& a : p.arcs)
        if (a.target >= states) throw std::runtime_error("an arc to a state that does not exist");
    return p;
}

template <typename T> void put(std::vector<uint8_t>& out, uint64_t at, T v) { std::memcpy(out.data() + at, &v, sizeof v); }

void pad(std::vector<uint8_t>& out) { out.resize((out.size() + 7) / 8 * 8, 0); }

std::vector<uint8_t> convert(const std::vector<uint8_t>& in) {
    Reader r{in};
    std::vector<Part> parts;
    parts.push_back(readPart(r));
    if (r.at < in.size()) {
        const uint8_t more = r.u8();
        for (uint8_t i = 0; i < more; ++i) parts.push_back(readPart(r));
    }
    if (r.at != in.size()) throw std::runtime_error("unexpected bytes after the last part");

    const uint32_t order = 0x01020304u;
    std::vector<uint8_t> out(24 + parts.size() * 40, 0);
    std::memcpy(out.data(), "FASIHFST", 8);
    put(out, 8, uint32_t(1));
    put(out, 12, order);
    put(out, 16, uint32_t(parts.size()));
    for (size_t i = 0; i < parts.size(); ++i) {
        const Part& p = parts[i];
        const uint64_t entry = 24 + i * 40;
        pad(out);
        put(out, entry, uint64_t(out.size()));
        put(out, entry + 8, uint64_t(p.alphabet.size()));
        put(out, entry + 16, uint64_t(p.index.size() - 1));
        out.insert(out.end(), p.alphabet.begin(), p.alphabet.end());
        pad(out);
        put(out, entry + 24, uint64_t(out.size()));
        const auto* ib = reinterpret_cast<const uint8_t*>(p.index.data());
        out.insert(out.end(), ib, ib + p.index.size() * 4);
        pad(out);
        put(out, entry + 32, uint64_t(out.size()));
        const auto* ab = reinterpret_cast<const uint8_t*>(p.arcs.data());
        out.insert(out.end(), ab, ab + p.arcs.size() * sizeof(Arc));
    }
    return out;
}

}  // namespace

int main(int argc, char** argv) {
    {
        const uint32_t one = 1;
        uint8_t first;
        std::memcpy(&first, &one, 1);
        if (first != 1) { std::cerr << "fst_map: the mapped layout is written on a little-endian Mac\n"; return 1; }
    }
    if (argc < 2) { std::cerr << "usage: fst_map FILE...\n"; return 2; }
    for (int i = 1; i < argc; ++i) {
        const std::string path = argv[i];
        try {
            std::ifstream f(path, std::ios::binary);
            if (!f) throw std::runtime_error("cannot open");
            std::vector<uint8_t> in((std::istreambuf_iterator<char>(f)), std::istreambuf_iterator<char>());
            if (in.size() >= 8 && std::memcmp(in.data(), "FASIHFST", 8) == 0) continue;
            const std::vector<uint8_t> out = convert(in);
            const std::string tmp = path + ".fst_map";
            {
                std::ofstream o(tmp, std::ios::binary | std::ios::trunc);
                o.write(reinterpret_cast<const char*>(out.data()), std::streamsize(out.size()));
                if (!o) throw std::runtime_error("cannot write " + tmp);
            }
            if (std::rename(tmp.c_str(), path.c_str()) != 0) throw std::runtime_error("cannot replace the file");
        } catch (const std::exception& e) {
            std::cerr << "fst_map: " << path << ": " << e.what() << "\n";
            return 1;
        }
    }
    return 0;
}
