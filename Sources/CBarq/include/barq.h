/*
 * BARQ — High-Speed Hybrid Arabic Diacritization Engine
 * Copyright (C) 2026 Planet BlindTech
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <https://www.gnu.org/licenses/>.
 */

#pragma once

#include <stddef.h>
#include <stdint.h>

#ifdef _WIN32
#  if defined(BARQ_EXPORTS) || defined(TASHKEEL_EXPORTS)
#    define BARQ_C_API __declspec(dllexport)
#  else
#    define BARQ_C_API __declspec(dllimport)
#  endif
#else
#  if defined(__GNUC__) || defined(__clang__)
#    define BARQ_C_API __attribute__((visibility("default")))
#  else
#    define BARQ_C_API
#  endif
#endif

#ifdef __cplusplus
extern "C" {
#endif

/* Per-call opt_flags for BarqOptions */
#define BARQ_OPT_RESTORE_SPELLING    (1u << 0)
#define BARQ_OPT_PRESERVE_INPUT_DIAC (1u << 1)

/* Orthography style_flags for barq_set_style_flags / BarqOptions.style_flags */
#define BARQ_STYLE_DEFAULT            0u
#define BARQ_STYLE_LUNAR_SUKUN_FORCE  (1u << 0)
#define BARQ_STYLE_LUNAR_SUKUN_STRIP  (1u << 1)
#define BARQ_STYLE_HAMZA_I_KASRA      (1u << 2)
#define BARQ_STYLE_ILTIQA_MSA         (1u << 3)
#define BARQ_STYLE_ILTIQA_KEEP_SUKUN  (1u << 4)

typedef struct BarqOptions {
    uint32_t struct_size;
    uint32_t opt_flags;
    uint32_t style_flags;
} BarqOptions;

BARQ_C_API void* barq_create(const char* model_path);
BARQ_C_API void barq_destroy(void* handle);
BARQ_C_API char* barq_diacritize(void* handle, const char* utf8_text, size_t len, size_t* out_len);
BARQ_C_API char* barq_diacritize_ex(void* handle, const char* utf8_text, size_t len,
                                    const BarqOptions* opts, size_t* out_len);
BARQ_C_API int barq_diacritize_into(void* handle, const char* utf8_text, size_t len,
                                    char* out_buf, size_t out_cap, size_t* out_len);
BARQ_C_API int barq_diacritize_into_ex(void* handle, const char* utf8_text, size_t len,
                                       const BarqOptions* opts, char* out_buf, size_t out_cap, size_t* out_len);
BARQ_C_API char* barq_diacritize_batch(void* handle, const char* utf8_lines, size_t len,
                                       int num_threads, size_t* out_len);
BARQ_C_API char* barq_diacritize_batch_ex(void* handle, const char* utf8_lines, size_t len,
                                          int num_threads, const BarqOptions* opts, size_t* out_len);
BARQ_C_API void barq_free_str(char* str);
BARQ_C_API uint32_t barq_vocab_size(void* handle);
BARQ_C_API int32_t barq_get_weight(void* handle, uint32_t id);
BARQ_C_API int barq_set_weight(void* handle, uint32_t id, int32_t value);
BARQ_C_API void barq_set_restore_spelling(void* handle, int enabled);
BARQ_C_API void barq_set_preserve_input_diac(void* handle, int enabled);
BARQ_C_API void barq_set_style_flags(void* handle, uint32_t style_flags);
BARQ_C_API uint32_t barq_get_style_flags(void* handle);
BARQ_C_API uint16_t* barq_diacritize_utf16(void* handle, const uint16_t* in_utf16, size_t code_units, size_t* out_code_units);
BARQ_C_API void barq_free_utf16(uint16_t* str);

BARQ_C_API void* tashkeel_create(const char* model_path);
BARQ_C_API void tashkeel_destroy(void* handle);
BARQ_C_API char* tashkeel_diacritize(void* handle, const char* utf8_text, size_t len, size_t* out_len);
BARQ_C_API char* tashkeel_diacritize_ex(void* handle, const char* utf8_text, size_t len,
                                        const BarqOptions* opts, size_t* out_len);
BARQ_C_API int tashkeel_diacritize_into(void* handle, const char* utf8_text, size_t len,
                                        char* out_buf, size_t out_cap, size_t* out_len);
BARQ_C_API int tashkeel_diacritize_into_ex(void* handle, const char* utf8_text, size_t len,
                                           const BarqOptions* opts, char* out_buf, size_t out_cap, size_t* out_len);
BARQ_C_API char* tashkeel_diacritize_batch(void* handle, const char* utf8_lines, size_t len,
                                           int num_threads, size_t* out_len);
BARQ_C_API char* tashkeel_diacritize_batch_ex(void* handle, const char* utf8_lines, size_t len,
                                              int num_threads, const BarqOptions* opts, size_t* out_len);
BARQ_C_API void tashkeel_free_str(char* str);
BARQ_C_API uint32_t tashkeel_vocab_size(void* handle);
BARQ_C_API int32_t tashkeel_get_weight(void* handle, uint32_t id);
BARQ_C_API int tashkeel_set_weight(void* handle, uint32_t id, int32_t value);
BARQ_C_API void tashkeel_set_restore_spelling(void* handle, int enabled);
BARQ_C_API void tashkeel_set_preserve_input_diac(void* handle, int enabled);
BARQ_C_API void tashkeel_set_style_flags(void* handle, uint32_t style_flags);
BARQ_C_API uint32_t tashkeel_get_style_flags(void* handle);
BARQ_C_API uint16_t* tashkeel_diacritize_utf16(void* handle, const uint16_t* in_utf16, size_t code_units, size_t* out_code_units);
BARQ_C_API void tashkeel_free_utf16(uint16_t* str);

#ifdef __cplusplus
}
#endif
