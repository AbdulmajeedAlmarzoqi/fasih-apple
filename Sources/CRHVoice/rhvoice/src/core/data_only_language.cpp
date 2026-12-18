/* Copyright (C) 2021 - 2025  Olga Yakovleva <olga@rhvoice.org> */

/* This program is free software: you can redistribute it and/or modify */
/* it under the terms of the GNU Lesser General Public License as published by */
/* the Free Software Foundation, either version 2.1 of the License, or */
/* (at your option) any later version. */

/* This program is distributed in the hope that it will be useful, */
/* but WITHOUT ANY WARRANTY; without even the implied warranty of */
/* MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the */
/* GNU Lesser General Public License for more details. */

/* You should have received a copy of the GNU Lesser General Public License */
/* along with this program.  If not, see <http://www.gnu.org/licenses/>. */

#include <list>
#include <algorithm>
#include <iterator>
#include "utf8.h"
#include "core/path.hpp"
#include "core/utterance.hpp"
#include "core/relation.hpp"
#include "core/item.hpp"
#include "core/io.hpp"
#include "core/data_only_language.hpp"
#include <sstream>
#include <fstream>
#include "core/io.hpp"
#include <cstring>

namespace RHVoice
{
  data_only_language_info::data_only_language_info(const std::string& data_path,const std::string& userdict_path):
    language_info(resource_description("language", data_path).name,data_path,userdict_path)
  {
    config cfg;
    cfg.register_setting(loc.language2);
    cfg.register_setting(loc.language3);
    cfg.register_setting(loc.country2);
    cfg.register_setting(loc.country3);
    cfg.register_setting(loc.ms_id);
    cfg.load(path::join(data_path, "locale.info"));
    set_alpha2_code(loc.language2);
    set_alpha3_code(loc.language3);
    std::ifstream gf;
    io::open_ifstream(gf, path::join(data_path, "graph.txt"));
    std::string gs;
    char t;
    utf8::uint32_t gc;
    while(gf >> gs)
      {
        auto it=gs.cbegin();
        gc=utf8::next(it, gs.cend());
        if(!(gf >> t))
          break;
        register_letter(gc);
        if(t=='v')
          register_vowel_letter(gc);
      }
  }

  std::string data_only_language_info::get_country() const
  {
    std::string res;
    auto c2=loc.country2.get();
    auto c3=loc.country3.get();
    if(!c3.empty())
      {
        res=c3;
        if(!c2.empty())
          res+='/';
      }
    if(!c2.empty())
      res+=c2;
    return res;
  }

  std::shared_ptr<language> data_only_language_info::create_instance() const
  {
    return std::shared_ptr<language>(new data_only_language(*this));
  }

  data_only_language::data_only_language(const data_only_language_info& info_):
    language(info_),
    info(info_),
    g2p_fst(path::join(info_.get_data_path(),"g2p.fst")),
    lseq_fst(path::join(info_.get_data_path(),"lseq.fst"))
  {
    try
      {
        g2g_fst.reset(new fst(path::join(info_.get_data_path(),"g2g.fst")));
      }
    catch(const io::open_error& e)
      {
      }
    try
      {
        lex_fst.reset(new fst(path::join(info_.get_data_path(),"lex.fst")));
      }
    catch(const io::open_error& e)
      {
      }
    try
      {
        gg2g_fst.reset(new fst(path::join(info_.get_data_path(),"gg2g.fst")));
      }
    catch(const io::open_error& e)
      {
      }
    try
      {
        c_split_fst.reset(new fst(path::join(info_.get_data_path(),"csplit.fst")));
	c_g2p_fst.reset(new fst(path::join(info_.get_data_path(),"cg2p.fst")));
      }
    catch(const io::open_error& e)
      {
      }
    try
      {
        // Fasih: compound.txt turns on cutting an unknown word into words of the lexicon
        std::ifstream cf;
        io::open_ifstream(cf,path::join(info_.get_data_path(),"compound.txt"));
        std::string line;
        while(std::getline(cf,line))
          {
            std::istringstream ls(line);
            std::string kind, letters, ph;
            ls>>kind;
            if(kind=="min") ls>>compound_min;
            else if(kind=="link"||kind=="prefix"||kind=="suffix")
              {
                ls>>letters;
                std::vector<std::string> l, p;
                str::utf8explode(letters,std::back_inserter(l));
                while(ls>>ph) p.push_back(ph);
                (kind=="link"?compound_links:kind=="prefix"?compound_prefixes:compound_suffixes).emplace_back(l,p);
              }
          }
      }
    catch(const io::open_error& e)
      {
      }
    try
      {
        sl_lex_fst.reset(new fst(path::join(info_.get_data_path(),"sl_lex.fst")));
      }
    catch(const io::open_error& e)
      {
      }
    try
      {
        const std::string en=path::join(info_.get_data_path(),"en");
        // Fasih for Apple: the English dictionary of a bilingual language (one with an en folder) is the English
        // language's own, byte for byte, and the app carries it once (as Fasih 2.23's add-on does, which writes the
        // bilingual copy when it first starts): without a copy of its own, the language reads the English language's
        // beside it
        const auto shared=[&](const std::string& name)
          {
            const std::string own=path::join(en,name);
            if(path::isfile(own)||!path::isdir(en)) return own;
            return path::join(path::join(path::join(info_.get_data_path(),".."),"English"),name);
          };
        en_lex_fst.reset(new fst(shared("cmulex.fst")));
        try { en_lts.reset(new lts(shared("cmulex.lts"))); } catch(const io::open_error& e) {}
        try { en_lseq_fst.reset(new fst(path::join(en,"lseq.fst"))); } catch(const io::open_error& e) {}
      }
    catch(const io::open_error& e)
      {
        en_lex_fst.reset();
      }
  }

  namespace
  {
    // Fasih: letters are read as Unicode code points: Latin with its accents (café, naïve) is Latin, any other letter is
    // not; typographic apostrophes are apostrophes
    bool fasih_latin_letter(utf8::uint32_t c)
    {
      return (c>='a'&&c<='z')||(c>='A'&&c<='Z')||(c>=0xC0&&c<=0x24F&&c!=0xD7&&c!=0xF7);
    }

    bool fasih_apostrophe(utf8::uint32_t c)
    {
      return c=='\''||c==0x2019||c==0x2018||c==0x02BC;
    }

    // the English dictionary has plain letters: an accented letter is looked up as its base letter (é as e)
    utf8::uint32_t fasih_fold(utf8::uint32_t c)
    {
      static const char* base="aaaaaa/ceeeeiiii/nooooo//uuuuy/y"; // U+00E0..U+00FF
      if(c>='A'&&c<='Z') return c-'A'+'a';
      if(c>=0xC0&&c<=0xDE&&c!=0xD7) c+=0x20;
      if(c>=0xE0&&c<=0xFF&&c!=0xF7) { char b=base[c-0xE0]; return b=='/'?c:utf8::uint32_t(b); }
      if(c>=0x100&&c<=0x17F)
        {
          static const char* ext="aaaaaaccccccccdd//eeeeeeeeeegggggggghh//iiiiiiiii///jjkk/llllll////nnnnnn///oooooo//rrrrrrsssssssstttt//uuuuuuuuuuuuwwyyyzzzzzz/";
          size_t k=c-0x100; if(k<std::strlen(ext)&&ext[k]!='/') return utf8::uint32_t(ext[k]);
        }
      return c;
    }

    std::vector<utf8::uint32_t> fasih_codepoints(const std::string& s)
    {
      std::vector<utf8::uint32_t> out;
      try { utf8::utf8to32(s.begin(),s.end(),std::back_inserter(out)); }
      catch(const std::exception&) { out.clear(); }
      return out;
    }
  }

  bool data_only_language::is_latin_word(const std::string& name) const
  {
    bool latin=false;
    for(utf8::uint32_t c: fasih_codepoints(name))
      {
        if(fasih_latin_letter(c)) latin=true;
        else if(c>=0x80&&!fasih_apostrophe(c)) return false;
      }
    return latin;
  }

  std::vector<std::string> data_only_language::get_english_transcription(const item& word,const std::string& name) const
  {
    // Fasih: the apostrophe stays in the query (the dictionary knows don't, it's), typographic apostrophes are ASCII,
    // accents are folded to their base letter
    std::vector<utf8::uint32_t> chars;
    for(utf8::uint32_t c: fasih_codepoints(name))
      chars.push_back(fasih_apostrophe(c)?utf8::uint32_t('\''):fasih_fold(c));
    std::vector<std::string> ph;
    if(word.has_feature("lseq") && en_lseq_fst)
      en_lseq_fst->translate(chars.begin(),chars.end(),std::back_inserter(ph));
    else if(!en_lex_fst->translate(chars.begin(),chars.end(),std::back_inserter(ph)) && en_lts)
      en_lts->apply(chars.begin(),chars.end(),std::back_inserter(ph));
    for(auto& p: ph)
      if(!p.empty() && p!="." && p!="pau")
        {
          // Fasih 2.22: the dictionary gives some vowels secondary stress (friday is f r ay1 d ey2); the bilingual
          // language knows stress 0 and 1 only, and a word with a 2 was left out, so every weekday went unsaid
          if(p.size()>1 && p.back()=='2')
            p.back()='1';
          p=en_prefix+p;
        }
    return ph;
  }

  bool data_only_language::try_compound(const std::vector<std::string>& input, std::vector<std::string>& output) const
  {
    if(c_split_fst==nullptr)
      return false;
    if(c_g2p_fst==nullptr)
      return false;
    std::vector<std::string> split_result;
    if(!c_split_fst->translate(input.begin(), input.end(), std::back_inserter(split_result)))
      return false;
    output.clear();
    return c_g2p_fst->translate(split_result.begin(), split_result.end(), std::back_inserter(output));
  }

  // Fasih: a word missing from the lexicon read from its pieces: prefixes (compound.txt "prefix", German ge-, ver-...),
  // words of the lexicon (compound_min letters or more, the longest first, maybe joined by a "link" such as German -s-),
  // and at the very end an ending ("suffix": -en, -ter, -ste...). Needs a word of the lexicon and at least one other
  // piece; backs off to shorter words when the rest cannot be read. Only a word's first stress mark makes its stress.
  bool data_only_language::split_compound(const std::vector<std::string>& input, std::size_t pos, std::vector<std::string>& output, int parts, int affixes) const
  {
    const std::size_t n=input.size();
    auto starts=[&](const std::vector<std::string>& l, std::size_t at){ return at+l.size()<=n&&std::equal(l.begin(),l.end(),input.begin()+at); };
    if(pos==n)
      return parts>=1&&parts+affixes>=2;
    if(parts+affixes>=7)
      return false;
    if(parts==0)
      for(const auto& pf: compound_prefixes)
        if(starts(pf.first,pos)&&pos+pf.first.size()<n)
          {
            const std::size_t keep=output.size();
            output.insert(output.end(),pf.second.begin(),pf.second.end());
            if(split_compound(input,pos+pf.first.size(),output,parts,affixes+1))
              return true;
            output.resize(keep);
          }
    if(parts>=1)
      for(const auto& sf: compound_suffixes)
        if(pos+sf.first.size()==n&&starts(sf.first,pos))
          {
            output.insert(output.end(),sf.second.begin(),sf.second.end());
            return true;
          }
    if(n-pos<compound_min)
      return false;
    for(std::size_t end=n;end>=pos+compound_min;--end)
      {
        std::vector<std::string> ph;
        if(!lex_fst->translate(input.begin()+pos,input.begin()+end,std::back_inserter(ph)))
          continue;
        const std::size_t keep=output.size();
        output.insert(output.end(),ph.begin(),ph.end());
        if(split_compound(input,end,output,parts+1,affixes))
          return true;
        for(const auto& lk: compound_links)
          {
            if(end+lk.first.size()<n&&starts(lk.first,end))
              {
                const std::size_t k2=output.size();
                output.insert(output.end(),lk.second.begin(),lk.second.end());
                if(split_compound(input,end+lk.first.size(),output,parts+1,affixes))
                  return true;
                output.resize(k2);
              }
          }
        output.resize(keep);
      }
    return false;
  }

  std::vector<std::string> data_only_language::get_word_transcription(const item& word) const
  {
    std::vector<std::string> transcription;
    std::string name=word.get("name").as<std::string>();
    if(en_lex_fst && is_latin_word(name))
      {
        std::vector<std::string> en=get_english_transcription(word,name);
        if(!en.empty())
          return en;
        // Fasih: nothing from the English dictionary: the language's own rules are tried, rather than no word at all
      }
        if(word.has_feature("lseq"))
      {
        lseq_fst.translate(str::utf8_string_begin(name),str::utf8_string_end(name),std::back_inserter(transcription));
        return transcription;
      }
        if(lcfg.g2p_case)
          name=word.eval("cname", name).as<std::string>();
	std::vector<std::string> g2p_input;
	str::utf8explode(name, std::back_inserter(g2p_input));
	std::vector<std::string> tmp;
	if(g2g_fst)
	  {
	    const item& tok=word.as("TokStructure").parent();
	    const std::string& pos=tok.get("pos").as<std::string>();
	    if(pos=="word" && !tok.has_feature("userdict"))
	      if(g2g_fst->translate(g2p_input.begin(), g2p_input.end(), std::back_inserter(tmp))) {
		g2p_input=tmp;
		tmp.clear();
		}
	  }
	if(lex_fst!=nullptr) {
	  if(lex_fst->translate(g2p_input.begin(), g2p_input.end(), std::back_inserter(tmp)))
	    return tmp;
	  if(try_compound(g2p_input, tmp)) {
	    return tmp;
	  }
	  tmp.clear();
	  if(compound_min>0&&g2p_input.size()>compound_min&&split_compound(g2p_input,0,tmp,0,0))
	    return tmp;
	  tmp.clear();
}
	if(sl_lex_fst!=nullptr && sl_lex_fst->translate(g2p_input.begin(), g2p_input.end(), std::back_inserter(tmp)))
	  return tmp;
	g2p_fst.translate(g2p_input.begin(),g2p_input.end(),std::back_inserter(transcription));
    return transcription;
  }

  void data_only_language::before_g2p(utterance& u) const
  {
    if(!gg2g_fst)
      return;
    const auto is_word=[] (const item& i) {return i.as("TokStructure").parent().get("pos").as<std::string>()=="word";};
    const auto is_not_word=[&is_word] (const item& i) {return !is_word(i);};
    const std::string wb{"#"};
    auto& phr_rel=u.get_relation("Phrase");
    std::vector<std::string> input, output;
    std::string name;
    for(auto& phr: phr_rel)
      {
	auto w1it=std::find_if(phr.begin(), phr.end(), is_word);
	while(w1it!=phr.end())
	  {
	    auto w2it=std::find_if(w1it, phr.end(), is_not_word);
	    input.clear();
	    output.clear();
	    for(auto it=w1it;it!=w2it;++it)
	      {
		name=it->get("name").as<std::string>();
		input.push_back(name);
	      }
	    gg2g_fst->translate(input.begin(), input.end(), std::back_inserter(output));
	    auto out_it=output.begin();
	    for(auto w_it=w1it;w_it!=w2it;++w_it)
	      {
		if(out_it==output.end())
		  throw std::runtime_error("Gg2g word count mismatch");
		name=*out_it;
		w_it->set("name", name);
		++out_it;
	      }
	    w1it=std::find_if(w2it, phr.end(), is_word);
	  }
      }
  }
}
