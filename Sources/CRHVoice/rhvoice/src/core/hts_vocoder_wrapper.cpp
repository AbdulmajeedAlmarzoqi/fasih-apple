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

#include <cmath>
#include <utility>
#include <iostream>
#include "core/hts_vocoder_wrapper.hpp"
#include "HTS_hidden.h"
#include <cstring>
#include "world/synthesisrealtime.h"
#include <fstream>
#include <complex>
#include <cstdlib>
#include <cstdio>

// fasih-apple: a callback of the calling thread that gets every generated spectrum frame (fasih_mgc_capture)
static thread_local void (*fasih_apple_mgc_sink)(const float*,unsigned int,void*)=nullptr;
static thread_local void* fasih_apple_mgc_sink_user=nullptr;
extern "C" void fasih_mgc_capture(void (*sink)(const float* frame,unsigned int count,void* user),void* user)
{
  fasih_apple_mgc_sink=sink;
  fasih_apple_mgc_sink_user=user;
}

namespace RHVoice
{
  hts_vocoder_wrapper::hts_vocoder_wrapper()
  {}

  void hts_vocoder_wrapper::init(_HTS_Engine* e, pitch::editor* ed, double psh, const std::string& model_path)
  {
    ms_gain.clear();
    if(!model_path.empty())
      ms_load(model_path+"/ms_gain.txt");
    vocoder.reset(new _HTS_Vocoder);
    engine=e;
    pitch_editor=ed;
    pitch_shift=psh;
    HTS_Vocoder_initialize(vocoder.get(),
                           HTS_ModelSet_get_vector_length(&engine->ms, 0) - 1,
                           0,
                           0,
                           HTS_Engine_get_sampling_frequency(engine),
                           HTS_Engine_get_fperiod(engine));
    const char* fmt=HTS_Engine_get_fullcontext_label_format(engine);
    world=(fmt!=nullptr && std::strstr(fmt, "WORLD")!=nullptr);
    world_soft_unvoiced=(fmt!=nullptr && std::strstr(fmt, "WORLD1")!=nullptr);
    if(world)
      world_init();
}

  void hts_vocoder_wrapper::clear()
  {
    if(vocoder==nullptr)
      return;
    HTS_Vocoder_clear(vocoder.get());
    vocoder.reset();
    world_clear();
    engine=nullptr;
    pitch_editor=nullptr;
    count=0;
    pitch_shift=0;
    while(!fq.empty())
      fq.pop();
  }

  hts_vocoder_wrapper::~hts_vocoder_wrapper()
  {
    clear();
  }

  void hts_vocoder_wrapper::synth(std::size_t i, std::size_t n)
  {
    auto* pss=&engine->pss;
    const auto nspec=HTS_PStreamSet_get_vector_length(pss, 0);
    const auto nbap=HTS_PStreamSet_get_vector_length(pss, 2);
    std::size_t l=0;
    for(std::size_t j=0; j<i; ++j)
      {
        if(HTS_PStreamSet_get_msd_flag(pss, 1, j) == TRUE)
          ++l;
      }
    const auto m=i+n;
    if(i==0 && pitch_editor->has_auto_key())
      {
        // Fasih: the key of a voice without one is the mean pitch of this utterance
        double sum=0; std::size_t cnt=0, ll=0;
        const auto total=HTS_PStreamSet_get_total_frame(pss);
        for(std::size_t j=0; j<total; ++j)
          if(HTS_PStreamSet_get_msd_flag(pss, 1, j) == TRUE)
            { sum+=HTS_PStreamSet_get_parameter(pss, 1, ll, 0); ++ll; ++cnt; }
        // an utterance with no voiced frame gets the default key, never the previous utterance's
        pitch_editor->set_key(cnt>0?std::exp(sum/cnt):200.0);
      }
    ms_filter();
    static FILE* dump=std::getenv("RHVOICE_DUMP_MGC")?std::fopen(std::getenv("RHVOICE_DUMP_MGC"), "ab"):nullptr;
    // fasih-apple: the same frames to a callback of the calling thread (the voice trainer's spectral filter), as
    // an app cannot point a whole process's synthesis at a file
    void (*const sink)(const float*,unsigned int,void*)=fasih_apple_mgc_sink;
    for(auto j=i; j<m; ++j)
      {
        frame_t f;
        f.index=count;
        auto spec=HTS_PStreamSet_get_parameter_vector(pss, 0, j);
        if(!ms_spec.empty() && j<ms_spec.size())
          f.spec=ms_spec[j];
        else
          f.spec.assign(spec, spec+nspec);
        if(dump)
          {
            std::vector<float> fv(f.spec.begin(), f.spec.end());
            std::fwrite(fv.data(), sizeof(float), fv.size(), dump);
          }
        if(sink)
          {
            std::vector<float> fv(f.spec.begin(), f.spec.end());
            sink(fv.data(), (unsigned int)fv.size(), fasih_apple_mgc_sink_user);
          }
        f.lf0=HTS_NODATA;
        if(HTS_PStreamSet_get_msd_flag(pss, 1, j) == TRUE)
          {
            f.voiced=true;
            f.lf0=HTS_PStreamSet_get_parameter(pss, 1, l, 0);
            ++l;
          }
        if(pitch_editor->has_work())
          {
            if(f.voiced)
              pitch_editor->append(f.lf0);
            else
              pitch_editor->append();
          }
        auto bap=HTS_PStreamSet_get_parameter_vector(pss, 2, j);
        f.bap.assign(bap, bap+nbap);
        for(auto& v: f.bap)
          {
            if(v>0)
              v=0;
            v=std::pow(10.0, v/10.0);
            if(v>1)
              v=1;    
          }
        fq.push(std::move(f));
        ++count;
      }
    do_synth();
  }

  void hts_vocoder_wrapper::ms_load(const std::string& path)
  {
    std::ifstream in(path);
    if(!in)
      return;
    std::size_t d=0, k=0;
    // Fasih: a table that cannot be right (sizes, a frame rate that is not a positive finite number, a gain that is
    // not finite) is left out with a message, rather than applied in part
    if(!(in>>d>>k>>ms_frame_rate) || d==0 || d>64 || k<2 || k>4096 || !std::isfinite(ms_frame_rate) || ms_frame_rate<=0)
      {
        std::fprintf(stderr, "RHVoice: %s ignored (bad header)\n", path.c_str());
        ms_frame_rate=0;
        return;
      }
    std::vector<std::vector<double>> g(d, std::vector<double>(k, 1.0));
    for(auto& row: g)
      for(auto& v: row)
        if(!(in>>v) || !std::isfinite(v) || v<0 || v>100)
          {
            std::fprintf(stderr, "RHVoice: %s ignored (bad values)\n", path.c_str());
            return;
          }
    ms_step=(ms_frame_rate/2.0)/static_cast<double>(k-1);
    ms_gain.swap(g);
  }

  namespace
  {
    // Fasih: the twiddle factors of every stage, made once per window with the very same recurrence (w*=wl from 1
    // at the start of each block, so the same numbers to the last bit) instead of again for every block of every
    // coefficient, and multiplied without the library's NaN checks (the same result for finite numbers)
    struct twiddles
    {
      std::vector<std::complex<double>> w;    // stage len starts at offset len/2-1
      explicit twiddles(std::size_t n, bool inverse)
      {
        w.reserve(n);
        for(std::size_t len=2; len<=n; len<<=1)
          {
            const double ang=2*M_PI/static_cast<double>(len)*(inverse?1:-1);
            const std::complex<double> wl(std::cos(ang), std::sin(ang));
            std::complex<double> x(1);
            for(std::size_t j=0; j<len/2; ++j)
              {
                w.push_back(x);
                x*=wl;
              }
          }
      }
    };

    void fft(std::vector<std::complex<double>>& a, const twiddles& tw, bool inverse)
    {
      const std::size_t n=a.size();
      for(std::size_t i=1, j=0; i<n; ++i)
        {
          std::size_t bit=n>>1;
          for(; j&bit; bit>>=1)
            j^=bit;
          j^=bit;
          if(i<j)
            std::swap(a[i], a[j]);
        }
      double* p=reinterpret_cast<double*>(a.data());
      for(std::size_t len=2; len<=n; len<<=1)
        {
          const std::complex<double>* w=tw.w.data()+(len/2-1);
          const std::size_t h=len/2;
          for(std::size_t i=0; i<n; i+=len)
            for(std::size_t j=0; j<h; ++j)
              {
                double* u=p+2*(i+j);
                double* v=p+2*(i+j+h);
                const double wr=w[j].real(), wi=w[j].imag();
                const double vr=v[0]*wr-v[1]*wi, vi=v[0]*wi+v[1]*wr;
                const double ur=u[0], ui=u[1];
                u[0]=ur+vr; u[1]=ui+vi;
                v[0]=ur-vr; v[1]=ui-vi;
              }
        }
      if(inverse)
        for(auto& x: a)
          x/=static_cast<double>(n);
    }
  }

  // The spectral trajectory of the whole generation window, each coefficient filtered in the
  // modulation-frequency domain (mean kept, the window mirrored at both ends to avoid edges).
  void hts_vocoder_wrapper::ms_filter()
  {
    ms_spec.clear();
    if(ms_gain.empty())
      return;
    auto* pss=&engine->pss;
    const std::size_t T=HTS_PStreamSet_get_total_frame(pss);
    const std::size_t D=std::min<std::size_t>(HTS_PStreamSet_get_vector_length(pss, 0), ms_gain.size());
    const std::size_t nspec=HTS_PStreamSet_get_vector_length(pss, 0);
    if(T<8)
      return;
    ms_spec.resize(T);
    for(std::size_t t=0; t<T; ++t)
      {
        auto v=HTS_PStreamSet_get_parameter_vector(pss, 0, t);
        ms_spec[t].assign(v, v+nspec);
      }
    const std::size_t pad=std::min<std::size_t>(T-1, 64);
    std::size_t n=1;
    while(n<T+2*pad)
      n<<=1;
    std::vector<std::complex<double>> a(n);
    const twiddles tw_f(n, false), tw_i(n, true);
    const auto& g0=ms_gain[0];
    for(std::size_t d=0; d<D; ++d)
      {
        double mean=0;
        for(std::size_t t=0; t<T; ++t)
          mean+=ms_spec[t][d];
        mean/=static_cast<double>(T);
        std::fill(a.begin(), a.end(), std::complex<double>(0));
        for(std::size_t i=0; i<T+2*pad; ++i)
          {
            long t=static_cast<long>(i)-static_cast<long>(pad);
            if(t<0) t=-t;
            if(t>=static_cast<long>(T)) t=2*(static_cast<long>(T)-1)-t;
            a[i]=ms_spec[t][d]-mean;
          }
        fft(a, tw_f, false);
        const auto& g=ms_gain[d];
        for(std::size_t b=1; b<=n/2; ++b)
          {
            const double hz=ms_frame_rate*static_cast<double>(b)/static_cast<double>(n);
            const double pos=hz/ms_step;
            std::size_t k=static_cast<std::size_t>(pos);
            double gain;
            if(k+1>=g.size())
              gain=g.back();
            else
              {
                const double fr=pos-static_cast<double>(k);
                gain=g[k]*(1-fr)+g[k+1]*fr;
              }
            a[b]*=gain;
            if(b!=n-b)
              a[n-b]*=gain;
          }
        fft(a, tw_i, true);
        for(std::size_t t=0; t<T; ++t)
          ms_spec[t][d]=a[t+pad].real()+mean;
      }
    (void)g0;
  }

  void hts_vocoder_wrapper::finish()
  {
    pitch_editor->finish();
    do_synth();
    if(world && !engine->condition.stop)
      world_flush();
  }

  void hts_vocoder_wrapper::do_synth()
  {
    const auto nspec=HTS_PStreamSet_get_vector_length(&engine->pss, 0);
    while(!fq.empty())
      {
        if(engine->condition.stop)
          return;
        auto& f=fq.front();
        auto lf0=f.lf0;
        if(pitch_editor->has_work() && f.voiced)
          {
            if(!pitch_editor->has_result(f.index))
              return;
            lf0=pitch_editor->get_result(f.index);
          }
        if(f.voiced)
          lf0+=pitch_shift;
        if(world)
          {
            world_frame(f, lf0);
            fq.pop();
            continue;
          }
        HTS_Vocoder_synthesize(vocoder.get(),
                               nspec - 1,
                               lf0,
                               f.spec.data(),
                               f.bap.data(),
                               &engine->bpf,
                               engine->condition.alpha,
                               engine->condition.beta,
                               engine->condition.volume,
                               nullptr,
                               &engine->audio);
        fq.pop();
      }
  }

  // ======================= WORLD vocoder =======================
  // Mel-cepstrum -> power spectrum: log|H| = sum_m c_m cos(m * warped(w)),
  // band aperiodicity (7 bands, as linear power weights) -> per-bin amplitude.
  // WORLD generates the aperiodic part pulse by pulse, i.e. pitch-synchronously.

  void hts_vocoder_wrapper::world_init()
  {
    const int fs=HTS_Engine_get_sampling_frequency(engine);
    const int fp=HTS_Engine_get_fperiod(engine);
    const int nspec=HTS_ModelSet_get_vector_length(&engine->ms, 0);
    const int nbap=HTS_ModelSet_get_vector_length(&engine->ms, 2);
    const double alpha=engine->condition.alpha;
    world_fft=(fs>32000)?2048:1024;
    const int nb=world_fft/2+1;
    world_cos.assign(nb*nspec, 0.0);
    for(int k=0; k<nb; ++k)
      {
        const double w=M_PI*k/(nb-1);
        const double ww=w+2.0*std::atan(alpha*std::sin(w)/(1.0-alpha*std::cos(w)));
        for(int m=0; m<nspec; ++m)
          world_cos[k*nspec+m]=std::cos(m*ww);
      }
    // the same table bin-major, so a frame's envelope is summed over many bins at once (SIMD); each bin still adds
    // its terms in the same order, so the result is the same to the last bit
    world_cos_t.assign(nb*nspec, 0.0);
    for(int k=0; k<nb; ++k)
      for(int m=0; m<nspec; ++m)
        world_cos_t[m*nb+k]=world_cos[k*nspec+m];
    world_la.assign(nb, 0.0);
    world_d.assign(nb, 0.0);
    // the turn-down of lows in unvoiced frames, once instead of in every frame
    world_soft.assign(nb, 1.0);
    for(int k=0; k<nb; ++k)
      {
        const double hz=k*static_cast<double>(fs)/world_fft;
        if(hz>=1200.0) break;
        const double x=hz/1200.0;
        const double db=-18.0*(1.0-x)*(1.0-x);
        world_soft[k]=std::pow(10.0, db/10.0);
      }
    // band centres (Hz) of the 7-band set used by our voices; generic split otherwise
    std::vector<double> cent;
    if(nbap==7)
      cent={500, 1500, 3000, 5000, 7000, 9000, 11000};
    else
      for(int i=0; i<nbap; ++i)
        cent.push_back((i+0.5)*fs/2.0/nbap);
    world_bapw.assign(nb*2, 0.0);   // for each bin: lower band index, weight of upper band
    for(int k=0; k<nb; ++k)
      {
        const double f=0.5*fs*k/(nb-1);
        int i=0;
        while(i+1<nbap && cent[i+1]<f) ++i;
        double t=0;
        if(i+1<nbap && f>cent[i])
          t=(f-cent[i])/(cent[i+1]-cent[i]);
        if(t<0) t=0;
        if(t>1) t=1;
        world_bapw[2*k]=i;
        world_bapw[2*k+1]=(i+1<nbap)?t:0.0;
      }
    auto* s=new WorldSynthesizer;
    InitializeSynthesizer(fs, 1000.0*fp/fs, world_fft, fp, 4096, s);
    ws=s;
  }

  void hts_vocoder_wrapper::world_clear()
  {
    if(ws!=nullptr)
      {
        auto* s=static_cast<WorldSynthesizer*>(ws);
        DestroySynthesizer(s);
        delete s;
        ws=nullptr;
      }
    world_frames.clear();
    world=false;
  }

  void hts_vocoder_wrapper::world_frame(const frame_t& f, double lf0)
  {
    auto* s=static_cast<WorldSynthesizer*>(ws);
    const int nspec=f.spec.size();
    const int nb=world_fft/2+1;
    std::unique_ptr<world_frame_t> wf(new world_frame_t);
    wf->f0[0]=f.voiced?std::exp(lf0):0.0;
    // spectral envelope with cepstral postfilter (HTS-style beta, energy preserved)
    std::vector<double> c(f.spec.begin(), f.spec.end());
    const double beta=engine->condition.beta;
    wf->sp.assign(nb, 0.0);
    double* la=world_la.data();
    double* dd=world_d.data();
    const double* ct=world_cos_t.data();
    double e0=0, e1=0;
    // Fasih: summed over bins in the inner loop (vectorized), each bin's terms in the original order
    std::fill(la, la+nb, 0.0);
    for(int m=0; m<nspec; ++m)
      {
        const double cm=c[m];
        const double* row=ct+static_cast<std::size_t>(m)*nb;
        for(int k=0; k<nb; ++k) la[k]+=cm*row[k];
      }
    for(int k=0; k<nb; ++k)
      e0+=std::exp(2*la[k]);
    if(beta!=0)
      {
        std::fill(dd, dd+nb, 0.0);
        for(int m=2; m<nspec; ++m)
          {
            const double bc=beta*c[m];
            const double* row=ct+static_cast<std::size_t>(m)*nb;
            for(int k=0; k<nb; ++k) dd[k]+=bc*row[k];
          }
        for(int k=0; k<nb; ++k)
          {
            la[k]+=dd[k]; e1+=std::exp(2*la[k]);
          }
        const double g=0.5*std::log(e0/e1);
        for(int k=0; k<nb; ++k) la[k]+=g;
      }
    for(int k=0; k<nb; ++k)
      wf->sp[k]=std::exp(2*la[k]);
    if(!f.voiced && world_soft_unvoiced)
      {
        // Voiceless sounds have little energy below about 1 kHz. Where the model gives an
        // unvoiced frame a vowel-like envelope (edges of ق ط ش next to a vowel), that low
        // energy is heard as a breathy cough, so it is turned down smoothly: -18 dB at 0 Hz,
        // -6 dB at 500 Hz, nothing above 1200 Hz (world_soft, made once in world_init).
        for(int k=0; k<nb && world_soft[k]!=1.0; ++k)
          wf->sp[k]*=world_soft[k];
      }
    // aperiodicity (amplitude): bap arrives as linear power weights
    wf->ap.assign(nb, 1.0);
    if(f.voiced)
      {
        const int nbap=f.bap.size();
        double bdb[64];
        const int nb_db=nbap<64?nbap:64;
        for(int i=0; i<nb_db; ++i)
          bdb[i]=10.0*std::log10(std::max(f.bap[i], 1e-10));    // each band once, not once per bin
        for(int k=0; k<nb; ++k)
          {
            const int i=static_cast<int>(world_bapw[2*k]);
            const double t=world_bapw[2*k+1];
            const double lo=i<nb_db?bdb[i]:10.0*std::log10(std::max(f.bap[i], 1e-10));
            const double hi=(i+1<nbap)?((i+1)<nb_db?bdb[i+1]:10.0*std::log10(std::max(f.bap[i+1], 1e-10))):lo;
            const double db=(1-t)*lo+t*hi;
            double a=std::pow(10.0, db/20.0);
            if(a<0.001) a=0.001;
            if(a>1) a=1;
            wf->ap[k]=a;
          }
      }
    wf->spp[0]=wf->sp.data();
    wf->app[0]=wf->ap.data();
    // Fasih: when the ring is full, every block WORLD makes to free room is written (the first one was lost), the
    // frame is offered again, and it is kept (its buffers owned until WORLD releases them) only once accepted
    bool accepted=false;
    for(int tries=0; tries<64 && !engine->condition.stop; ++tries)
      {
        if(AddParameters(wf->f0, 1, wf->spp, wf->app, s)!=0)
          { accepted=true; break; }
        if(Synthesis2(s)!=0)
          world_write_block();
        else if(IsLocked(s))
          RefreshSynthesizer(s);
        world_drain();
      }
    if(!accepted)
      return;
    wf->pointer=s->head_pointer;
    world_frames.push_back(std::move(wf));
    world_drain();
  }

  void hts_vocoder_wrapper::world_write_block()
  {
    auto* s=static_cast<WorldSynthesizer*>(ws);
    const double vol=engine->condition.volume;
    for(int i=0; i<s->buffer_size; ++i)
      {
        double x=s->buffer[i]*vol;
        if(x>32767) x=32767;
        if(x<-32768) x=-32768;
        HTS_Audio_write(&engine->audio, static_cast<short>(x));
      }
  }

  void hts_vocoder_wrapper::world_drain()
  {
    auto* s=static_cast<WorldSynthesizer*>(ws);
    while(Synthesis2(s)!=0)
      {
        world_write_block();
        if(engine->condition.stop)
          return;
      }
    // frames whose buffers WORLD has released can go
    while(!world_frames.empty() && world_frames.front()->pointer + 2 < s->current_pointer2)
      world_frames.pop_front();
  }

  void hts_vocoder_wrapper::world_flush()
  {
    // push a little silence so the last real frames are synthesized
    frame_t z;
    z.voiced=false;
    z.spec.assign(HTS_ModelSet_get_vector_length(&engine->ms, 0), 0.0);
    z.spec[0]=-10.0;
    z.bap.assign(HTS_ModelSet_get_vector_length(&engine->ms, 2), 1.0);
    for(int i=0; i<8; ++i)
      world_frame(z, 0.0);
  }
}
