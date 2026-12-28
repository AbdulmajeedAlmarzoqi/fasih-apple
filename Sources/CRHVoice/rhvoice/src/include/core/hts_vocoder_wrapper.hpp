/* Copyright (C) 2022  Olga Yakovleva <olga@rhvoice.org> */

/* This program is free software: you can redistribute it and/or modify */
/* it under the terms of the GNU General Public License as published by */
/* the Free Software Foundation, either version 2 of the License, or */
/* (at your option) any later version. */

/* This program is distributed in the hope that it will be useful, */
/* but WITHOUT ANY WARRANTY; without even the implied warranty of */
/* MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the */
/* GNU General Public License for more details. */

/* You should have received a copy of the GNU General Public License */
/* along with this program.  If not, see <https://www.gnu.org/licenses/>. */

#ifndef RHVOICE_HTS_VOCODER_WRAPPER_HPP
#define RHVOICE_HTS_VOCODER_WRAPPER_HPP

#include <memory>
#include <vector>
#include <queue>
#include <array>
#include <deque>
#include "pitch.hpp"

struct _HTS_Vocoder;
struct _HTS_Engine;

namespace RHVoice
{
  class hts_vocoder_wrapper
  {
  public:
    hts_vocoder_wrapper();
    hts_vocoder_wrapper(hts_vocoder_wrapper&)=delete;
    hts_vocoder_wrapper& operator=(hts_vocoder_wrapper&)=delete;
    ~hts_vocoder_wrapper();
    void init(_HTS_Engine*, pitch::editor*, double, const std::string& model_path=std::string());
    void clear();
    void synth(std::size_t i, std::size_t n);
    void finish();

  private:

    void do_synth();

    struct frame_t
    {
      std::size_t index{0};
      bool voiced{false};
      double lf0{0};
      std::vector<double> spec, bap;
    };

    std::unique_ptr<_HTS_Vocoder> vocoder;
    _HTS_Engine* engine;
    pitch::editor* pitch_editor;
    std::size_t count{0};
    std::queue<frame_t> fq;
    double pitch_shift{0};

    // ---- modulation spectrum postfilter (Fasih): ms_gain.txt next to voice.data ----
    // gains[d][k]: gain of the spectral trajectory of coefficient d at modulation frequency
    // k*ms_step Hz (time-invariant MS postfilter, Takamichi et al. 2014)
    std::vector<std::vector<double>> ms_gain;
    double ms_step{1.0};
    double ms_frame_rate{200.0};
    std::vector<std::vector<double>> ms_spec;   // filtered spectral trajectory of the current window
    void ms_load(const std::string& path);
    void ms_filter();

    // ---- WORLD vocoder (voices whose FULLCONTEXT_FORMAT contains "WORLD") ----
    struct world_frame_t
    {
      int pointer{0};
      double f0[1]{0};
      std::vector<double> sp, ap;
      double* spp[1]{nullptr};
      double* app[1]{nullptr};
    };
    void world_init();
    void world_frame(const frame_t& f, double lf0, bool silent=false);
    void world_drain();
    void world_write_block();
    void world_flush();
    void world_clear();
    void world_rest();
    void world_offer(const frame_t& f, double lf0);
    void world_wake();
    // Fasih 3.1.2: kept between messages
    std::array<double,5> world_key{{0,0,0,0,0}};
    std::string ms_path;
    bool ms_read{false};
    bool world_lead{false};                                    // nothing but silence so far in this message
    double world_silent{8.0};                                  // the level (16-bit steps) under which a frame is silence
    std::deque<std::pair<frame_t,double>> world_quiet;         // the last silent frames, not made yet
    bool world{false};
    bool world_soft_unvoiced{false};   // FULLCONTEXT_FORMAT ends in WORLD1: turn down lows in unvoiced frames
    void* ws{nullptr};
    int world_fft{1024};
    std::vector<double> world_cos, world_bapw;
    std::vector<double> world_cos_t, world_soft, world_la, world_d;   // Fasih: tables laid out for speed
    std::deque<std::unique_ptr<world_frame_t>> world_frames;
  };
}
#endif
