/* The voice trainer's pruning statistics (this project's own code; see README.md): the original trainer's
   unit/src/us_usage.cpp (fasih-us-usage; Riad Assoum, Fasih, GPL-3.0) as a function, the sentences in parallel.
   Fasih 2.2's changes to it are to its command line: its per-recording table (OUT) has one row per recording instead
   of 10,000, and its list is read tab-separated. Pruning uses only the counts per unit (OUT_UNITS), which this gives;
   they come from the engine's own select_units, so 2.2's choices apply here as there: one contiguity rule, a phone
   the voice lacks read with the closest one (phonesim.txt), and units marked removed (quality 255) never chosen.
   A label file that cannot be read is an error, as in 2.2. */
#include "../units/third_party_warnings.h"   // the vendored engine header's reviewed warnings
#include "FasihUsage.h"
#include "core/us_core.hpp"
#include <dispatch/dispatch.h>
#include <atomic>
#include <cstdio>
#include <fstream>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>

extern "C" int fasih_units_usage(const char* voice_dir, int count, const int64_t* utt, const char* const* label_files,
                                 const char* types, uint32_t* uses, unsigned long nunits, char* error, unsigned long error_size)
{
  try
    {
      // the unit table built in memory (a voice being trained has no units.map)
      fasih_us::voice V(voice_dir?voice_dir:"",false);
      if(V.units().size()!=nunits)
        throw std::runtime_error("the usage table does not match the voice's units");
      std::vector<std::atomic<uint32_t>> counts(nunits);
      std::atomic<bool> failed{false};
      // a block copies the C++ objects it uses: it gets pointers to the voice and the counts instead
      const fasih_us::voice* vp=&V;
      std::atomic<uint32_t>* cp=counts.data();
      std::atomic<bool>* fp=&failed;
      const size_t n=counts.size();
      dispatch_apply((size_t)count,dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^(size_t k){
        // every sentence spoken by the voice without its own recording; each unit chosen counts once
        std::ifstream f(label_files[k]);
        if(!f.is_open()) { fp->store(true); return; }
        std::string l; std::vector<std::string> labs;
        while(std::getline(f,l)){ std::istringstream s2(l); std::string t,last; while(s2>>t) last=t; if(!last.empty()) labs.push_back(last); }
        std::vector<fasih_us::target> T;
        for(size_t i=0;i<labs.size();++i)
          {
            fasih_us::target a,b;
            if(vp->parse_label(labs[i],types[k],a,b)){ T.push_back(a); T.push_back(b); }
            else { a.phone=-1; a.pause_ms=0; T.push_back(a); }
          }
        auto sel=fasih_us::select_units(*vp,T,utt[k]);
        for(auto id: sel.units) if(id>=0&&size_t(id)<n) cp[size_t(id)].fetch_add(1,std::memory_order_relaxed);
      });
      if(failed) throw std::runtime_error("cannot read a sentence's labels");
      for(size_t i=0;i<nunits;++i) uses[i]=counts[i].load();
      return 0;
    }
  catch(const std::exception& e)
    {
      if(error&&error_size) std::snprintf(error,error_size,"%s",e.what());
      return -1;
    }
}
