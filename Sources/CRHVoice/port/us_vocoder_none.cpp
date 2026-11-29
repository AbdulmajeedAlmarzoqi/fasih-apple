/* Fasih-Apple: stands in for Fasih's unit/src/us_vocoder.cpp, the premium voices' optional neural
   smoothing, which loads ONNX Runtime and a Vocos model at run time. Fasih's published premium voices
   never use it (their weights.txt has "vocoder 0" and they have no mel.bin), and an app must not load
   code that is not part of it, so here the vocoder is never available: us_engine_impl then speaks the
   recordings themselves, as Fasih does without its vocoder.
   GPL-2.0-or-later, like the file it replaces. */
#include "core/us_vocoder.hpp"
#include <stdexcept>

namespace fasih_us
{
  struct vocoder::impl {};

  vocoder::vocoder(const std::string&, const std::string&, int)
  {
    throw std::runtime_error("The neural vocoder is not available");
  }

  vocoder::~vocoder() = default;

  void vocoder::process(const std::vector<float>& x, const std::vector<size_t>&, const std::vector<float>&,
                        std::vector<float>& out, bool)
  {
    out = x;
  }

  void vocoder::process_mel(const std::vector<float>& frames, const std::vector<size_t>&, const std::vector<float>&,
                            std::vector<float>& out)
  {
    out.assign(frames.size() / 100 * 256, 0.0f);   // 100-band frames, 256 samples each: silence
  }

  std::shared_ptr<vocoder> vocoder::shared(const std::string&, const std::string&)
  {
    return nullptr;
  }
}
