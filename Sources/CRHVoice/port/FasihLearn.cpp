/* A premium voice's join network (this project's own code; see README.md): the original learner's
   unit/src/us_learn.cpp (fasih-us-learn; Riad Assoum, Fasih, GPL-2.0-or-later) as functions. The learning itself is
   the engine's join_net::build, unchanged: the same seed, steps and held-out test as fasih-us-learn. */
#include "../units/third_party_warnings.h"   // the vendored engine header's reviewed warnings
#include "FasihLearn.h"
#include "core/us_core.hpp"
#include <algorithm>
#include <cstdio>
#include <stdexcept>
#include <string>
#include <sys/stat.h>
#include <vector>

namespace
{
  std::string join_file(const std::string& dir)
  {
    return dir+((!dir.empty()&&dir.back()=='/')?"":"/")+"join.fasihnet";
  }

  void say(char* error,unsigned long error_size,const char* what)
  {
    if(error&&error_size) std::snprintf(error,error_size,"%s",what);
  }

  // The fraction done, as time goes. build() reports its own stages: measuring every unit's sound up to 60%, learning
  // up to 97%, coding every unit and checking the result after that. Fasih 2.23 learns four passes over the voice's
  // joins (up to 3 million examples, about seven times as many as before for Khaled Premium), so learning now takes
  // about three quarters of the time, and the 60% the measuring reports came after a quarter of it. Each stage is
  // weighed here by its work: the units it measures, the examples it learns from (counted as build() counts them),
  // the units it codes, at what each costs (measured on a Mac with Khaled Premium: 36.5, 29.6 and 2.8 microseconds;
  // the same code on one core, so the same ratios on an iPhone). Only the pace of the fraction depends on this count;
  // what is learned does not.
  struct pace
  {
    double measure{1}, learn{0}, finish{0};
    explicit pace(const fasih_us::voice& v)
    {
      const auto& U=v.units();
      const size_t n=U.size();
      std::vector<uint32_t> same;
      for(size_t i=0;i<n;++i)
        {
          const size_t k=size_t(U[i].phone)*2+U[i].half;
          if(k>=same.size()) same.resize(k+1,0);
          ++same[k];
        }
      size_t pairs=0;
      for(size_t i=0;i+1<n;++i)
        if(fasih_us::contiguous(U,int64_t(i),int64_t(i+1))&&same[size_t(U[i+1].phone)*2+U[i+1].half]>8) ++pairs;
      const size_t n_test=std::min<size_t>(4000,pairs/10);
      const double steps=pairs>n_test?double(std::min<size_t>(3000000,(pairs-n_test)*4)):0.0;
      measure=36.5*double(n); learn=29.6*steps; finish=2.8*double(n);
      if(measure+learn+finish<=0) { measure=1; learn=finish=0; }
    }
    // build()'s fraction f as a fraction of the time
    double operator()(double f) const
    {
      double done;
      if(f<=0.6) done=measure*std::max(0.0,f)/0.6;
      else if(f<=0.97) done=measure+learn*(f-0.6)/0.37;
      else done=measure+learn+finish*std::min(1.0,(f-0.97)/0.03);
      return std::min(1.0,std::max(0.0,done/(measure+learn+finish)));
    }
  };

  int check(const char* voice_data_dir,const std::string& file,double* accuracy_net,double* accuracy_plain)
  {
    if(accuracy_net) *accuracy_net=0;
    if(accuracy_plain) *accuracy_plain=0;
    try
      {
        const std::string dir(voice_data_dir?voice_data_dir:"");
        struct stat st;
        if(dir.empty()||file.empty()||::stat(file.c_str(),&st)!=0) return 0;
        fasih_us::voice v(dir);
        fasih_us::join_net net;
        if(!net.load(v,file)) return 0;
        if(accuracy_net) *accuracy_net=net.acc_net;
        if(accuracy_plain) *accuracy_plain=net.acc_raw;
        return 1;
      }
    catch(...) { return 0; }
  }
}

extern "C" int fasih_join_net_learn(const char* voice_data_dir,int (*progress)(double,void*),void* user,
                                    const volatile int* cancel,double* accuracy_net,double* accuracy_plain,
                                    char* error,unsigned long error_size)
{
  const std::string dir(voice_data_dir?voice_data_dir:"");
  const std::string file=join_file(dir);
  if(accuracy_net) *accuracy_net=0;
  if(accuracy_plain) *accuracy_plain=0;
  bool stopped=false;
  int result=FASIH_LEARN_FAILED;
  try
    {
      if(dir.empty()) throw std::runtime_error("no voice folder");
      fasih_us::voice v(dir);
      fasih_us::join_net net;
      const pace time(v);
      // as fasih-us-learn: build() calls this now and then; false stops it, and nothing is written
      net.build(v,file,[&](double f)->bool{
        if((cancel&&*cancel)||(progress&&!progress(time(f),user))) stopped=true;
        return !stopped;
      });
      if(accuracy_net) *accuracy_net=net.acc_net;
      if(accuracy_plain) *accuracy_plain=net.acc_raw;
      if(net.ready())
        {
          // finished (a stop asked for during its last report comes too late: the file is written). build() keeps
          // the network even when its file could not be written: the file must load as the engine loads it
          fasih_us::join_net check;
          if(!check.load(v,file)) throw std::runtime_error("join.fasihnet could not be written");
          result=FASIH_LEARN_DONE;
        }
      else if(stopped)
        { result=FASIH_LEARN_CANCELLED; say(error,error_size,"cancelled"); }
      else
        {
          result=FASIH_LEARN_NOT_BETTER;
          say(error,error_size,(net.acc_net==0&&net.acc_raw==0)
              ?"the voice has too few joined units to learn from"
              :"the network did not learn better than the plain join cost");
        }
    }
  catch(const std::exception& e)
    {
      result=FASIH_LEARN_FAILED;
      say(error,error_size,e.what());
    }
  std::remove((file+".part").c_str());   // what a stop during the writing left
  return result;
}

extern "C" int fasih_join_net_valid(const char* voice_data_dir,double* accuracy_net,double* accuracy_plain)
{
  return check(voice_data_dir,join_file(voice_data_dir?voice_data_dir:""),accuracy_net,accuracy_plain);
}

extern "C" int fasih_join_net_valid_file(const char* voice_data_dir,const char* file,double* accuracy_net,double* accuracy_plain)
{
  return check(voice_data_dir,file?file:"",accuracy_net,accuracy_plain);
}
