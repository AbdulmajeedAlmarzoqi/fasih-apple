/* Copyright (C) 2012  Olga Yakovleva <yakovleva.o.v@gmail.com> */

/* This program is free software: you can redistribute it and/or modify */
/* it under the terms of the GNU Lesser General Public License as published by */
/* the Free Software Foundation, either version 2.1 of the License, or */
/* (at your option) any later version. */

/* This program is distributed in the hope that it will be useful, */
/* but WITHOUT ANY WARRANTY; without even the implied warranty of */
/* MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the */
/* GNU Lesser General Public License for more details. */

/* You should have received a copy of the GNU Lesser General Public License */
/* along with this program.  If not, see <https://www.gnu.org/licenses/>. */

#include <fstream>
#include <sstream>
#include <cstring>
#include <cstddef>
#ifndef _WIN32
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#endif
#include "core/fst.hpp"
#include "core/exception.hpp"
#include "core/io.hpp"

namespace RHVoice
{
  namespace
  {
    const std::string err_msg("Incorrect format of the fst file");
  }

  void fst::alphabet::load(std::istream& in)
  {
    fst::symbol_id num_symbols;
    if(!io::read_integer(in,num_symbols))
      throw file_format_error(err_msg);
    ids_to_names.clear();
    names_to_ids.clear();
    ids_to_names.reserve(num_symbols);
    std::string name;
    for(fst::symbol_id i=0;i<num_symbols;++i)
      {
        if(!io::read_string(in,name))
          throw file_format_error(err_msg);
        ids_to_names.push_back(name);
        names_to_ids[name]=i+2;
      }
  }

  fst::arc::arc(std::istream& in)
  {
    io::read_integer(in,target);
    io::read_integer(in,isymbol);
    io::read_integer(in,osymbol);
    if(!in)
      throw file_format_error(err_msg);
  }

  fst::fst(const std::string& path)
  {
    if(load_mapped(path))
      return;
    std::ifstream f;
    io::open_ifstream(f,path,true);
    parts.push_back(part());
    parts[0].symbols.load(f);
    load_states(f,parts[0]);
  uint8_t n{0};
    if(io::read_integer(f, n) && n!=0)
      {
    parts.reserve(n+1);
    for(auto i=0;i<n;++i)
      {
	parts.push_back(part());
	parts.back().symbols.load(f);
	load_states(f,parts.back());
      }
      }
    // Fasih (Apple): the parts read into their vectors are used from there (set once they no longer move)
    for(auto& p: parts)
      {
        p.arc_data=p.arcs.data();
        p.index_data=p.index.data();
        p.num_states=p.index.empty()?0:uint32_t(p.index.size()-1);
      }
  }

  // Fasih (Apple): a file converted by Tools/resources/fst_map.cpp is mapped instead of read. The layout, in the
  // byte order of the device (little-endian, checked), every section aligned to 8 bytes:
  //   "FASIHFST", u32 version (1), u32 0x01020304, u32 number of parts, u32 0,
  //   per part: u64 alphabet offset, u64 alphabet size, u64 number of states, u64 index offset, u64 arcs offset,
  //   then the sections: the alphabet as RHVoice writes it, the index (number of states + 1 entries, as in part),
  //   the arcs (u32 target, u16 input symbol, u16 output symbol each, as struct arc).
  // The pages of a mapped file are the file's: the system reads them when a lookup needs them and may drop them
  // again, and they do not count against the memory limit of the speech extension. Returns false for a file in
  // RHVoice's own format.
  bool fst::load_mapped(const std::string& path)
  {
#ifdef _WIN32
    (void)path;
    return false;
#else
    static_assert(sizeof(arc)==8&&offsetof(arc,isymbol)==4&&offsetof(arc,osymbol)==6,"arcs as fst_map writes them");
    const char magic[8]={'F','A','S','I','H','F','S','T'};
    const int fd=::open(path.c_str(),O_RDONLY|O_CLOEXEC);
    if(fd<0)
      return false;
    char head[8];
    struct stat st;
    if(::pread(fd,head,8,0)!=8||std::memcmp(head,magic,8)!=0||::fstat(fd,&st)!=0)
      {
        ::close(fd);
        return false;
      }
    const uint64_t size=uint64_t(st.st_size);
    void* m=size>=24?::mmap(nullptr,size_t(size),PROT_READ,MAP_SHARED,fd,0):MAP_FAILED;
    ::close(fd);
    if(m==MAP_FAILED)
      throw file_format_error(err_msg);
    mapping=std::shared_ptr<const void>(m,[size](const void* p) { ::munmap(const_cast<void*>(p),size_t(size)); });
    const unsigned char* base=static_cast<const unsigned char*>(m);
    auto u32=[base](uint64_t at) { uint32_t v; std::memcpy(&v,base+at,4); return v; };
    auto u64=[base](uint64_t at) { uint64_t v; std::memcpy(&v,base+at,8); return v; };
    const uint32_t nparts=u32(16);
    if(u32(8)!=1||u32(12)!=0x01020304u||nparts==0||nparts>256||24+uint64_t(nparts)*40>size)
      throw file_format_error(err_msg);
    parts.resize(nparts);
    for(uint32_t i=0;i<nparts;++i)
      {
        const uint64_t e=24+uint64_t(i)*40;
        const uint64_t alpha=u64(e),alpha_size=u64(e+8),states=u64(e+16),index=u64(e+24),arcs=u64(e+32);
        if(alpha>size||alpha_size>size-alpha||states>=0x7fffffffu||index%8||arcs%8||index>size
           ||(states+1)*4>size-index||arcs>size)
          throw file_format_error(err_msg);
        part& p=parts[i];
        std::istringstream in(std::string(reinterpret_cast<const char*>(base+alpha),size_t(alpha_size)));
        p.symbols.load(in);
        p.index_data=reinterpret_cast<const uint32_t*>(base+index);
        p.arc_data=reinterpret_cast<const arc*>(base+arcs);
        p.num_states=uint32_t(states);
        // every state's arcs within the arcs, in order (what reading the file builds), so a lookup stays inside
        uint32_t prev=0;
        for(uint64_t k=0;k<=states;++k)
          {
            const uint32_t at=p.index_data[k]&0x7fffffffu;
            if(at<prev)
              throw file_format_error(err_msg);
            prev=at;
          }
        if(uint64_t(prev)*8>size-arcs)
          throw file_format_error(err_msg);
      }
    return true;
#endif
  }

  std::string fst::alphabet::name(symbol_id id) const
  {
    if((id<2)||(id>=(ids_to_names.size()+2)))
      throw symbol_not_found();
    return ids_to_names[id-2];
  }

  std::string fst::alphabet::name(symbol_id id,const std::string& default_name) const
  {
    try
      {
        return name(id);
      }
    catch(const lookup_error&)
      {
        return default_name;
      }
  }

  fst::symbol_id fst::alphabet::id(const std::string& name) const
  {
    symbol_map::const_iterator it=names_to_ids.find(name);
    if(it==names_to_ids.end())
      throw symbol_not_found();
    return it->second;
  }

  fst::symbol_id fst::alphabet::id(const std::string& name,fst::symbol_id default_id) const
  {
    symbol_map::const_iterator it=names_to_ids.find(name);
    return ((it==names_to_ids.end())?default_id:(it->second));
  }

  void fst::arc_filter::next()
  {
    if(current_arc==source_state.end())
      return;
    symbol_id symbol=current_arc->isymbol;
    ++current_arc;
    if(current_arc==source_state.end())
      {
        if(symbol!=0)
          current_arc=source_state.find_arc(0);
      }
    else
      {
        if(current_arc->isymbol!=symbol)
          {
            if(symbol==0)
              current_arc=source_state.end();
            else
              current_arc=source_state.find_arc(0);
          }
      }
  }

  // Fasih (Apple): every arc of the part in one array (see fst.hpp), counted first so it takes exactly its room.
  // A state in the file: final flag (1 byte), number of arcs (4), and each arc: target (4), isymbol (2), osymbol (2),
  // big-endian as io::read_integer reads them. Read in blocks: as fast as one state at a time was.
  void fst::load_states(std::istream& f,part& p)
  {
    state_id num_states;
    if(!io::read_integer(f,num_states))
      throw file_format_error(err_msg);
    const auto be32=[](const unsigned char* b) { return (uint32_t(b[0])<<24)|(uint32_t(b[1])<<16)|(uint32_t(b[2])<<8)|uint32_t(b[3]); };
    const auto be16=[](const unsigned char* b) { return uint16_t((uint16_t(b[0])<<8)|uint16_t(b[1])); };
    unsigned char head[5];
    const std::istream::pos_type start=f.tellg();
    uint64_t total=0;
    for(state_id i=0;i<num_states;++i)
      {
        if(!f.read(reinterpret_cast<char*>(head),5))
          throw file_format_error(err_msg);
        const uint32_t num_arcs=be32(head+1);
        total+=num_arcs;
        f.ignore(std::streamsize(num_arcs)*8);
      }
    if(!f||total>0x7fffffffu)
      throw file_format_error(err_msg);
    f.seekg(start);
    p.index.reserve(std::size_t(num_states)+1);
    p.arcs.reserve(std::size_t(total));
    std::vector<unsigned char> buf;
    for(state_id i=0;i<num_states;++i)
      {
        if(!f.read(reinterpret_cast<char*>(head),5))
          throw file_format_error(err_msg);
        const uint32_t num_arcs=be32(head+1);
        p.index.push_back(uint32_t(p.arcs.size())|(head[0]?0x80000000u:0u));
        if(num_arcs==0)
          continue;
        buf.resize(std::size_t(num_arcs)*8);
        if(!f.read(reinterpret_cast<char*>(buf.data()),std::streamsize(buf.size())))
          throw file_format_error(err_msg);
        for(uint32_t j=0;j<num_arcs;++j)
          {
            const unsigned char* a=buf.data()+std::size_t(j)*8;
            p.arcs.push_back(arc(be32(a),be16(a+4),be16(a+6)));
          }
      }
    p.index.push_back(uint32_t(p.arcs.size()));
  }

  bool fst::do_translate(const fst::part& p, const fst::input_symbols& input, fst::input_symbols& output) const
  {
    if(p.empty())
      return false;
    input_symbols::const_iterator pos=input.begin();
    if(pos==input.end())
      return false;
    arc_filter f(p.get(0),pos->second);
    if(f.done())
      return false;
    std::vector<arc_filter> path;
    path.push_back(f);
    if(f.get().isymbol!=0)
      ++pos;
    while(!path.empty())
      {
        if(pos==input.end())
          {
            if(p.get(path.back().get().target).is_final())
              break;
            else
              f=arc_filter(p.get(path.back().get().target),0);
          }
        else
          f=arc_filter(p.get(path.back().get().target),pos->second);
        if(f.done())
          {
            while(!path.empty())
              {
                if(path.back().get().isymbol!=0)
                  --pos;
                path.back().next();
                if(path.back().done())
                  path.pop_back();
                else
                  {
                    if(path.back().get().isymbol!=0)
                      ++pos;
                    break;
                  }
              }
          }
        else
          {
            path.push_back(f);
            if(f.get().isymbol!=0)
              ++pos;
          }
      }
    if((pos!=input.end())||path.empty()||(!p.get(path.back().get().target).is_final()))
      return false;
    pos=input.begin();
    for(std::vector<arc_filter>::const_iterator it=path.begin();it!=path.end();++it)
      {
        if(it->get().osymbol!=0)
          {
            if(it->get().osymbol==1)
              {
		output.push_back(*pos);
              }
            else
              {
		auto id=it->get().osymbol;
                output.push_back(symbol_name(p.symbols.name(id), id));
              }
          }
        if(it->get().isymbol!=0)
          ++pos;
      }
    return true;
  }
}
