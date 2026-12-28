// SPDX-License-Identifier: MIT
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

// mitsume-engine (Apache-2.0) の C API のうち、使うもの
typedef struct GgmlRuntime GgmlRuntime;
typedef struct {
    const char *model_dir;
    int32_t device_mode; // 1 = CPU
    int32_t lm_quant;    // 2 = Q8_0
    int32_t n_threads;   // 0 = 自動
} MitsumeGgmlConfig;
typedef struct {
    char *text;
    float score;
    bool english, user;
} MitsumeGgmlCandidate;
typedef struct {
    MitsumeGgmlCandidate *items;
    size_t count;
} MitsumeGgmlCandidateList;

GgmlRuntime *mitsume_ggml_open(const MitsumeGgmlConfig *config);
void mitsume_ggml_clear_cache(GgmlRuntime *runtime);
void mitsume_ggml_reset_live(GgmlRuntime *runtime);
int32_t mitsume_ggml_convert_live(GgmlRuntime *runtime, const char *context, const char *reading, uint32_t limit,
                                  MitsumeGgmlCandidateList *out);
void mitsume_ggml_candidate_list_free(MitsumeGgmlCandidateList *list);

// 文節の編集 (Engine/clauses.rs)
typedef struct NanoClauses NanoClauses;
NanoClauses *nano_clauses_open(GgmlRuntime *runtime, const char *context, const char *reading, const char *text);
void nano_clauses_free(NanoClauses *clauses);
size_t nano_clauses_count(const NanoClauses *clauses);
size_t nano_clauses_length(const NanoClauses *clauses, size_t index);
char *nano_clauses_text(const NanoClauses *clauses, size_t index);
void nano_string_free(char *text);
int32_t nano_clauses_options(GgmlRuntime *runtime, NanoClauses *clauses, size_t index, uint32_t limit,
                             MitsumeGgmlCandidateList *out);
int32_t nano_clauses_all(GgmlRuntime *runtime, NanoClauses *clauses, uint32_t limit, MitsumeGgmlCandidateList *out);
bool nano_dictionary_add(GgmlRuntime *runtime, const char *path);
bool nano_clauses_resize(GgmlRuntime *runtime, NanoClauses *clauses, size_t index, int32_t delta);

/// このプロセスのメモリ (バイト)。iOS が拡張機能の上限と比べる値と同じ数え方。
typedef struct {
    uint64_t now, peak;
    /// 上限までの残り。分からなければ 0。
    uint64_t left;
} NanoMemory;
NanoMemory nano_memory(void);
