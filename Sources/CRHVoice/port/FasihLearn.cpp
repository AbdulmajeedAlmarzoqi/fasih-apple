/* A premium voice's join network (this project's own code; see README.md): the original learner's
   unit/src/us_learn.cpp (fasih-us-learn; Riad Assoum, Fasih, GPL-2.0-or-later) as functions. The learning itself is
   the engine's join_net::build, unchanged: the same seed, steps and held-out test as fasih-us-learn. */
#include "../units/third_party_warnings.h"   // the vendored engine header's reviewed warnings
#include "FasihLearn.h"
#include "core/us_core.hpp"
#include <cstdio>
#include <stdexcept>
#include <string>
#include <sys/stat.h>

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
      // as fasih-us-learn: build() calls this now and then; false stops it, and nothing is written
      net.build(v,file,[&](double f)->bool{
        if((cancel&&*cancel)||(progress&&!progress(f,user))) stopped=true;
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
  if(accuracy_net) *accuracy_net=0;
  if(accuracy_plain) *accuracy_plain=0;
  try
    {
      const std::string dir(voice_data_dir?voice_data_dir:"");
      struct stat st;
      if(dir.empty()||::stat(join_file(dir).c_str(),&st)!=0) return 0;
      fasih_us::voice v(dir);
      fasih_us::join_net net;
      if(!net.load(v,join_file(dir))) return 0;
      if(accuracy_net) *accuracy_net=net.acc_net;
      if(accuracy_plain) *accuracy_plain=net.acc_raw;
      return 1;
    }
  catch(...) { return 0; }
}
