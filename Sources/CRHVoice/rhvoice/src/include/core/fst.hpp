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

#ifndef RHVOICE_FST_HPP
#define RHVOICE_FST_HPP

#include <stdint.h>
#include <iostream>
#include <utility>
#include <string>
#include <vector>
#include <map>
#include <iterator>
#include <algorithm>
#include <functional>
#include <memory>
#include "utf8.h"
#include "exception.hpp"
#include "item.hpp"

namespace RHVoice
{
  class fst
  {
  public:
    explicit fst(const std::string& path);
    
  private:
    typedef uint32_t state_id;
    typedef uint16_t symbol_id;

    class symbol_not_found: public lookup_error
    {
    public:
      symbol_not_found():
        lookup_error("Symbol not found")
      {
      }
    };

    class alphabet
    {
    public:
      void load(std::istream& in);
      std::string name(symbol_id id) const;
      std::string name(symbol_id id,const std::string& default_name) const;
      symbol_id id(const std::string& name) const;
      symbol_id id(const std::string& name,symbol_id default_id) const;
    private:
      typedef std::map<std::string,symbol_id> symbol_map;
      std::vector<std::string> ids_to_names;
      symbol_map names_to_ids;
    };

    struct arc
    {
      state_id target;
      symbol_id isymbol,osymbol;
      arc():
        target(0),
        isymbol(0),
        osymbol(0)
      {
      }

      arc(state_id t,symbol_id i,symbol_id o):
        target(t),
        isymbol(i),
        osymbol(o)
      {
      }

      explicit arc(std::istream& in);
    };

    // Fasih (Apple): a state is a view of its arcs in its part's single arc array (see part) instead of a vector
    // of its own, so a large dictionary takes less memory than its file instead of about twice it; the arcs, and
    // every lookup, are the same.
    class state
    {
    private:
      struct compare_arcs
      {
        bool operator()(const arc& arc1,const arc& arc2) const
        {
          return (arc1.isymbol<arc2.isymbol);
        }
      };
    public:
      typedef const arc* arc_iterator;
      state():
        final(false),
        first(nullptr),
        last(nullptr)
      {
      }
      state(bool f,arc_iterator b,arc_iterator e):
        final(f),
        first(b),
        last(e)
      {
      }
      bool is_final() const
      {
        return final;
      }
      arc_iterator begin() const
      {
        return first;
      }
      arc_iterator find_arc(symbol_id id) const
      {
        arc_iterator it=std::lower_bound(first,last,arc(0,id,0),compare_arcs());
        return (((it!=last)&&(it->isymbol==id))?it:last);
      }
      arc_iterator end() const
      {
        return last;
      }
    private:
      bool final;
      arc_iterator first;
      arc_iterator last;
    };

    typedef state::arc_iterator arc_iterator;

struct part
{
  alphabet symbols;
  // Fasih (Apple): state i's arcs are arc_data[index_data[i]..index_data[i+1]) (top bit cleared); the top bit of
  // index_data[i] marks a final state; the index ends with the number of arcs. They are the vectors below when
  // the file is RHVoice's own format, or the file itself, mapped, when it was converted for Fasih (see
  // load_mapped): then they take no memory of the process's own, and nothing is read before the first lookup.
  std::vector<arc> arcs;
  std::vector<uint32_t> index;
  const arc* arc_data{nullptr};
  const uint32_t* index_data{nullptr};
  uint32_t num_states{0};
  bool empty() const
  {
    return num_states==0;
  }
  state get(state_id i) const
  {
    const uint32_t b=index_data[i]&0x7fffffffu,e=index_data[i+1]&0x7fffffffu;
    return state((index_data[i]&0x80000000u)!=0,arc_data+b,arc_data+e);
  }
};

    std::vector<part> parts;
    // Fasih (Apple): the mapped file the parts point into (empty for a file read into the vectors)
    std::shared_ptr<const void> mapping;

    typedef std::pair<std::string,symbol_id> symbol_name;
    typedef std::vector<symbol_name> input_symbols;

    class arc_filter
    {
    public:
      arc_filter(const state& sstate,symbol_id isymbol):
        source_state(sstate),
        current_arc(source_state.find_arc(isymbol))
      {
        if(current_arc==source_state.end())
          current_arc=source_state.find_arc(0);
      }

      const arc& get() const
      {
        return *current_arc;
      }

      void next();

      bool done() const
      {
        return (current_arc==source_state.end());
      }
    private:
      state source_state;
      arc_iterator current_arc;
    };

    template<class output_iterator> bool do_translate(const input_symbols& input,output_iterator output) const;
    void append_input_symbol(const std::string& name,input_symbols& dest) const
    {
      dest.push_back(input_symbols::value_type(name,parts.at(0).symbols.id(name,1)));
    }

    void append_input_symbol(utf8::uint32_t chr,input_symbols& dest) const
    {
      std::string name;
      utf8::append(chr,std::back_inserter(name));
      append_input_symbol(name,dest);
    }

    void append_input_symbol(const item& i,input_symbols& dest) const
    {
      append_input_symbol(i.get("name").as<std::string>(),dest);
    }

    void load_states(std::istream& f,part& p);
    bool load_mapped(const std::string& path);
    bool do_translate(const part& p, const input_symbols& input, input_symbols& output) const;

  public:
    template<class input_iterator,class output_iterator> bool translate(input_iterator first,input_iterator last,output_iterator output) const;
  };

  template<class output_iterator>
  bool fst::do_translate(const input_symbols& input,output_iterator output) const
  {
    input_symbols isyms{input};
    input_symbols osyms;
      for(const auto& p: parts)
	{
	  if(!osyms.empty())
	    {
	      isyms=osyms;
	      osyms.clear();
	      for(auto& s: isyms)
		s.second=p.symbols.id(s.first, 1);
	    }
	  bool r=do_translate(p, isyms, osyms);
	  if(!r)
	    return false;
	}
    for(const auto& osym: osyms)
      {
	*output=osym.first;
	++output;
      }
    return true;
  }

  template<class input_iterator,class output_iterator>
  bool fst::translate(input_iterator first,input_iterator last,output_iterator output) const
  {
    input_symbols input;
    for(input_iterator it=first;it!=last;++it)
      {
        append_input_symbol(*it,input);
      }
    return do_translate(input,output);
  }
}
#endif
