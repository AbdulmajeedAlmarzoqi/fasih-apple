/* A premium voice's unit table, mapped instead of built in memory (this project's own code; see README.md). */
#include "../units/third_party_warnings.h"   // the vendored engine headers' reviewed warnings
#include "FasihUnits.h"
#include "core/us_core.hpp"
#include <cstdio>
#include <stdexcept>
#include <string>

extern "C" int fasih_units_write_map(const char* voice_data_dir, char* error, unsigned long error_size)
{
  const std::string dir(voice_data_dir ? voice_data_dir : "");
  const std::string tmp = dir + "/units.map.tmp";
  try
    {
      // built in memory as before (not from an older units.map), then written whole and moved into place
      fasih_us::voice v(dir, false);
      v.write_map(tmp);
      if (std::rename(tmp.c_str(), (dir + "/units.map").c_str()) != 0)
        throw std::runtime_error("fasih_us: cannot move units.map into place");
      return 0;
    }
  catch (const std::exception& e)
    {
      std::remove(tmp.c_str());
      if (error && error_size) std::snprintf(error, error_size, "%s", e.what());
      return -1;
    }
}

extern "C" int fasih_units_map_is_current(const char* voice_data_dir)
{
  try { return fasih_us::voice::map_current(voice_data_dir ? voice_data_dir : "") ? 1 : 0; }
  catch (...) { return 0; }
}
