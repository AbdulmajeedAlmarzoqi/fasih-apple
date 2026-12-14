/* The voice trainer's labeller (this project's own code; see README.md). Adapted from RHVoice's
   src/utils/make-hts-labels.cpp, Copyright (C) 2012, 2013 Olga Yakovleva, GPL-2.0-or-later: the same labels,
   without the command line and without writing to standard output, with the engine's paths given. */
#include "../units/third_party_warnings.h"   // the vendored engine headers' reviewed warnings
#include "FasihLabels.h"
#include "core/document.hpp"
#include "core/engine.hpp"
#include "core/hts_labeller.hpp"
#include "core/path.hpp"
#include "core/str.hpp"
#include <cstdio>
#include <fstream>
#include <iterator>
#include <list>
#include <memory>
#include <sstream>
#include <stdexcept>
#include <string>

using namespace RHVoice;

namespace
{
  std::list<std::string> list_lab_files(const std::string& p)
  {
    std::list<std::string> result;
    for(path::directory dir(p);!dir.done();dir.next())
      {
        std::string name(dir.get());
        if(str::endswith(name,".lab"))
          {
            std::string full_path(path::join(p,name));
            if(path::isfile(full_path))
              result.push_back(name);
          }
      }
    result.sort();
    return result;
  }

  void output_labels(const utterance& utt,const std::string& file_path)
  {
    std::ofstream f(file_path.c_str());
    if(!f.is_open())
      throw std::runtime_error("Cannot open an output file: "+file_path);
    const hts_labeller& labeller=utt.get_language().get_hts_labeller();
    const relation& seg_rel=utt.get_relation("Segment");
    for(relation::const_iterator seg_iter(seg_rel.begin());seg_iter!=seg_rel.end();++seg_iter)
      {
        f << seg_iter->eval("start",value()) << " ";
        f << seg_iter->eval("end",value()) << " ";
        f << labeller.eval_segment_label(*seg_iter) << std::endl;
      }
    if(!f)
      throw std::runtime_error("Cannot write "+file_path);
  }

  // a new phrase at every pause (the aligned pauses replace the predicted phrasing)
  void rephrase(utterance& utt)
  {
    relation& phrase_rel=utt.get_relation("Phrase");
    phrase_rel.clear();
    relation& word_rel=utt.get_relation("Word");
    relation::iterator word_iter(word_rel.begin());
    if(word_iter!=word_rel.end())
      {
        phrase_rel.append();
        do
          {
            phrase_rel.last().append_child(*word_iter);
            const item& last_seg=word_iter->as("Transcription").last_child().as("Segment");
            ++word_iter;
            if(last_seg.has_next()&&(word_iter!=word_rel.end()))
              {
                const item& seg=last_seg.next();
                if(seg.get("name").as<std::string>()=="pau")
                  phrase_rel.append();
              }
          }
        while(word_iter!=word_rel.end());
      }
  }

  void load_mono_labels(utterance& utt,const std::string& file_path)
  {
    relation& seg_rel=utt.get_relation("Segment");
    relation::iterator seg_iter(seg_rel.begin());
    unsigned int start,end;
    std::string phone,name;
    std::ifstream f(file_path.c_str());
    if(!f.is_open())
      throw std::runtime_error("Cannot open "+file_path);
    while(seg_iter!=seg_rel.end())
      {
        if(!(f >> start >> end >> phone))
          throw std::runtime_error("Error while reading a label file: "+file_path);
        name=seg_iter->get("name").as<std::string>();
        if((name=="pau")&&(phone!="pau"))
          {
            item& seg=*seg_iter;
            ++seg_iter;
            if(seg_iter==seg_rel.end())
              throw std::runtime_error("Label mismatch: "+file_path);
            seg.remove();
            name=seg_iter->get("name").as<std::string>();
          }
        if(name==phone)
          {
            seg_iter->set("start",start);
            seg_iter->set("end",end);
            ++seg_iter;
          }
        else if(phone=="pau")
          {
            item& seg=seg_iter->prepend();
            seg.set("name",phone);
            seg.set("start",start);
            seg.set("end",end);
          }
        else
          throw std::runtime_error("Label mismatch in "+file_path+": expected "+name+", found "+phone);
      }
    rephrase(utt);
  }
}

extern "C" int fasih_labels_write(const char* language_dir, const char* voice_dir, const char* config_path,
                                  const char* ssml_path, const char* out_dir, const char* prefix, const char* mono_dir,
                                  char* error, unsigned long error_size)
{
  int written=0;
  try
    {
      // the folders themselves, not a data path (and not RHVoice's environment variables)
      engine::init_params params;
      params.data_path.clear();
      params.config_path=config_path?config_path:"";
      params.resource_paths={language_dir?language_dir:"",voice_dir?voice_dir:""};
      std::shared_ptr<engine> eng(new engine(params));
      std::ifstream f_in(ssml_path?ssml_path:"");
      if(!f_in.is_open())
        throw std::runtime_error("Cannot open the input file");
      std::istreambuf_iterator<char> text_start(f_in);
      std::istreambuf_iterator<char> text_end;
      std::unique_ptr<document> doc=document::create_from_ssml(eng,text_start,text_end);
      document::iterator sentence_iter=doc->begin();
      const std::string out(out_dir?out_dir:"");
      if(mono_dir)
        {
          const std::string mono(mono_dir);
          std::list<std::string> fnames=list_lab_files(mono);
          for(std::list<std::string>::const_iterator it(fnames.begin());it!=fnames.end();++it)
            {
              if(sentence_iter==doc->end())
                throw std::runtime_error("Sentence count mismatch");
              std::unique_ptr<utterance> utt=sentence_iter->create_utterance(sentence_position_single);
              load_mono_labels(*utt,path::join(mono,*it));
              output_labels(*utt,path::join(out,*it));
              ++sentence_iter;
              ++written;
            }
        }
      else
        {
          unsigned int index=1;
          for(;sentence_iter!=doc->end();++sentence_iter)
            {
              std::ostringstream s;
              s << (prefix?prefix:"test") << "_" << index << ".lab";
              std::unique_ptr<utterance> utt=sentence_iter->create_utterance(sentence_position_single);
              output_labels(*utt,path::join(out,s.str()));
              ++index;
              ++written;
            }
        }
      return written;
    }
  catch(const std::exception& e)
    {
      if(error&&error_size) std::snprintf(error,error_size,"%s (after %d sentences)",e.what(),written);
      return -1;
    }
}
