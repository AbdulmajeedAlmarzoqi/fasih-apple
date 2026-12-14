// A premium voice's recordings as Opus: the original trainer's unit/src/us_encode.cpp (fasih-us-encode; Riad Assoum,
// Fasih, GPL-3.0), as a function. Every recording becomes an independent Opus stream of 20 ms frames with a frame
// table for random access (audio.opa, FSOP0001); audio that no unit can reach is encoded as digital silence.
#include "CTrainer.h"

#include <opus.h>
#include <dispatch/dispatch.h>
#include <fcntl.h>
#include <unistd.h>
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <string>
#include <vector>

namespace {

// zero-phase 4-8 kHz band-pass (two biquads, forward then backward), for the sibilant boost of the voice mode
void bandpass_zero_phase(const std::vector<double> &x, std::vector<double> &y, double sr) {
    auto run = [&](std::vector<double> &v, double f0, double q) {
        const double w = 2 * 3.14159265358979 * f0 / sr, al = std::sin(w) / (2 * q), a0 = 1 + al;
        const double b0 = al / a0, b2 = -al / a0, a1 = -2 * std::cos(w) / a0, a2 = (1 - al) / a0;
        double x1 = 0, x2 = 0, y1 = 0, y2 = 0;
        for (auto &s : v) { double o = b0 * s + b2 * x2 - a1 * y1 - a2 * y2; x2 = x1; x1 = s; y2 = y1; y1 = o; s = o; }
        x1 = x2 = y1 = y2 = 0;
        for (auto it = v.rbegin(); it != v.rend(); ++it) { double s = *it; double o = b0 * s + b2 * x2 - a1 * y1 - a2 * y2; x2 = x1; x1 = s; y2 = y1; y1 = o; *it = o; }
    };
    y = x;
    run(y, 5657, 0.71);   // centre sqrt(4000*8000), about one octave wide
}

int fail(char *error, unsigned long size, const std::string &m) {
    if (error && size) std::snprintf(error, size, "%s", m.c_str());
    return -1;
}

}  // namespace

extern "C" int ctr_opus_encode_voice(const char *voice_dir, int kbps, int celt, double boost_db, int keep_ms,
                                     char *error, unsigned long error_size) {
    const std::string dir(voice_dir);
    std::ifstream u(dir + "/units.bin", std::ios::binary);
    if (!u) return fail(error, error_size, "cannot open units.bin");
    char magic[8];
    u.read(magic, 8);
    uint32_t hdr[5];
    u.read((char *)hdr, 20);
    uint32_t nutt = hdr[1], jd = hdr[2], sr = hdr[4];
    u.seekg(4 * jd, std::ios::cur);
    std::vector<std::pair<uint64_t, uint32_t>> utts(nutt);
    for (auto &x : utts) { u.read((char *)&x.first, 8); u.read((char *)&x.second, 4); float pf[2]; u.read((char *)pf, 8); }
    // keep_ms around every unit (joins, ramps, releases and onsets stay intact); removed units (quality 255) keep nothing
    uint32_t nu = hdr[0], nc = hdr[3];
    std::vector<std::vector<std::pair<uint32_t, uint32_t>>> keep(nutt);
    {
        const uint32_t M = uint32_t(sr * keep_ms / 1000);
        const bool compact = std::string(magic, 8) == "FSUV0003";
        if (compact) u.seekg((nu + 7) / 8, std::ios::cur);
        const std::streamoff tail = compact ? 2 * (jd + 1) : 4 * (jd + 1);
        for (uint32_t i = 0; i < nu; ++i) {
            char rec[16];
            u.read(rec, 16);
            uint32_t ut, a0, b0;
            std::memcpy(&ut, rec + 4, 4); std::memcpy(&a0, rec + 8, 4); std::memcpy(&b0, rec + 12, 4);
            u.seekg(nc + tail, std::ios::cur);
            if (ut < nutt && uint8_t(rec[3]) != 255) keep[ut].push_back({a0 > M ? a0 - M : 0, b0 + M});
        }
        if (!u) return fail(error, error_size, "units.bin is damaged");
    }
    // the settings of every encoder; each recording is an independent stream (the original resets one encoder
    // between recordings), so the recordings are encoded in parallel, each by an encoder of its own
    auto make = [&](int *err) -> OpusEncoder * {
        OpusEncoder *enc = opus_encoder_create((opus_int32)sr, 1, OPUS_APPLICATION_AUDIO, err);
        if (*err != OPUS_OK) return nullptr;
        opus_encoder_ctl(enc, OPUS_SET_BITRATE(kbps * 1000));
        opus_encoder_ctl(enc, OPUS_SET_VBR(1));
        opus_encoder_ctl(enc, OPUS_SET_COMPLEXITY(10));
        if (celt) opus_encoder_ctl(enc, 11002, 1002);   // OPUS_SET_FORCE_MODE(MODE_CELT_ONLY)
        else opus_encoder_ctl(enc, OPUS_SET_SIGNAL(OPUS_SIGNAL_VOICE));
        return enc;
    };
    int err = 0;
    OpusEncoder *probe = make(&err);
    if (!probe) return fail(error, error_size, std::string("encoder: ") + opus_strerror(err));
    opus_int32 la = 0;
    opus_encoder_ctl(probe, OPUS_GET_LOOKAHEAD(&la));
    opus_encoder_destroy(probe);
    const int FR = (int)sr / 50;
    // each recording is read by the thread that encodes it (ten hours of recordings are 1.7 GB)
    const int fd = open((dir + "/audio.pcm").c_str(), O_RDONLY);
    if (fd < 0) return fail(error, error_size, "cannot open audio.pcm");
    std::vector<std::vector<uint32_t>> offsets(nutt);
    std::vector<std::vector<unsigned char>> blocks(nutt);
    std::vector<int> status(nutt, 0);
    {
        int *st = status.data();
        auto *up = &utts; auto *kp = &keep; auto *op = &offsets; auto *bp = &blocks;
        const double boost = boost_db;
        dispatch_apply(nutt, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t i) {
            int e = 0;
            OpusEncoder *enc = make(&e);
            if (!enc) { st[i] = e ? e : -1; return; }
            std::vector<int16_t> x((*up)[i].second, 0);
            const size_t bytes = 2 * x.size();
            if (pread(fd, x.data(), bytes, (off_t)((*up)[i].first * 2)) != (ssize_t)bytes) { opus_encoder_destroy(enc); st[i] = -100; return; }
            {
                std::vector<char> k(x.size(), 0);
                for (auto &r : (*kp)[i]) for (uint32_t p = r.first; p < std::min<uint32_t>(r.second, (uint32_t)x.size()); ++p) k[p] = 1;
                for (size_t p = 0; p < x.size(); ++p) if (!k[p]) x[p] = 0;
            }
            if (!celt && boost > 0) {
                std::vector<double> d(x.begin(), x.end()), bpass;
                bandpass_zero_phase(d, bpass, sr);
                const double g = std::pow(10.0, boost / 20.0) - 1.0;
                for (size_t p = 0; p < x.size(); ++p) {
                    double v = d[p] + g * bpass[p];
                    x[p] = int16_t(std::max(-32768.0, std::min(32767.0, std::lround(v) * 1.0)));
                }
            }
            size_t need = x.size() + la, nf = (need + FR - 1) / FR;
            x.resize(nf * FR, 0);
            // per-recording block: u32 frame offsets (relative to the block, nf+1 of them), then the packets
            std::vector<uint32_t> &offs = (*op)[i];
            std::vector<unsigned char> &data = (*bp)[i];
            offs.assign(nf + 1, 0);
            unsigned char pkt[4000];
            for (size_t f = 0; f < nf; ++f) {
                offs[f] = (uint32_t)data.size();
                int n = opus_encode(enc, x.data() + f * FR, FR, pkt, (opus_int32)sizeof pkt);
                if (n < 0) { st[i] = n; break; }
                data.insert(data.end(), pkt, pkt + n);
            }
            offs[nf] = (uint32_t)data.size();
            opus_encoder_destroy(enc);
        });
    }
    close(fd);
    for (uint32_t i = 0; i < nutt; ++i)
        if (status[i] != 0)
            return fail(error, error_size, status[i] == -100 ? std::string("audio.pcm is shorter than units.bin says")
                                                             : std::string("encode: ") + opus_strerror(status[i]));
    const std::string tmp = dir + "/audio.opa.tmp";
    std::FILE *o = std::fopen(tmp.c_str(), "wb");
    if (!o) return fail(error, error_size, "cannot write audio.opa");
    std::fwrite("FSOP0001", 1, 8, o);
    uint32_t h2[4] = {nutt, sr, uint32_t(FR), uint32_t(la)};
    std::fwrite(h2, 4, 4, o);
    long table = std::ftell(o);
    std::vector<uint64_t> uoff(nutt);
    std::vector<uint32_t> ufr(nutt);
    std::vector<char> zero(16 * (size_t)nutt, 0);
    std::fwrite(zero.data(), 1, zero.size(), o);
    for (uint32_t i = 0; i < nutt; ++i) {
        uoff[i] = (uint64_t)std::ftell(o);
        ufr[i] = (uint32_t)offsets[i].size() - 1;
        std::fwrite(offsets[i].data(), 4, offsets[i].size(), o);
        std::fwrite(blocks[i].data(), 1, blocks[i].size(), o);
    }
    std::fseek(o, table, SEEK_SET);
    for (uint32_t i = 0; i < nutt; ++i) { std::fwrite(&uoff[i], 8, 1, o); std::fwrite(&ufr[i], 4, 1, o); std::fwrite(&utts[i].second, 4, 1, o); }
    bool ok = std::ferror(o) == 0;
    ok = std::fclose(o) == 0 && ok;
    if (!ok || std::rename(tmp.c_str(), (dir + "/audio.opa").c_str()) != 0) {
        std::remove(tmp.c_str());
        return fail(error, error_size, "cannot write audio.opa");
    }
    return 0;
}
