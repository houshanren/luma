#include "luma_whisper.h"

#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "whisper.h"

/// 只有这几个入口是必需的，按 dlsym 逐个取，取不到就报错而不是崩在 vtable 上。
typedef struct {
    void *library;
    struct whisper_context_params (*context_default_params)(void);
    struct whisper_context *(*init_from_file)(const char *, struct whisper_context_params);
    struct whisper_full_params (*full_default_params)(enum whisper_sampling_strategy);
    int (*full)(struct whisper_context *, struct whisper_full_params, const float *, int);
    int (*full_n_segments)(struct whisper_context *);
    const char *(*full_get_segment_text)(struct whisper_context *, int);
    void (*free_context)(struct whisper_context *);
} WhisperApi;

typedef struct {
    WhisperApi api;
    struct whisper_context *context;
    int32_t threads;
} LumaWhisper;

static char g_error[1024];

static void set_error(const char *message) {
    snprintf(g_error, sizeof(g_error), "%s", message ? message : "未知错误");
}

const char *luma_whisper_error(void) {
    return g_error[0] ? g_error : "未知错误";
}

static void *resolve(void *library, const char *name) {
    void *symbol = dlsym(library, name);
    if (!symbol) {
        char message[256];
        snprintf(message, sizeof(message), "dylib 缺少符号 %s", name);
        set_error(message);
    }
    return symbol;
}

void *luma_whisper_open(const char *dylib_path, const char *model_path,
                        int32_t threads, int32_t use_gpu) {
    set_error("");
    void *library = dlopen(dylib_path, RTLD_NOW | RTLD_LOCAL);
    if (!library) {
        set_error(dlerror());
        return NULL;
    }

    WhisperApi api;
    memset(&api, 0, sizeof(api));
    api.library = library;
    api.context_default_params = resolve(library, "whisper_context_default_params");
    api.init_from_file = resolve(library, "whisper_init_from_file_with_params");
    api.full_default_params = resolve(library, "whisper_full_default_params");
    api.full = resolve(library, "whisper_full");
    api.full_n_segments = resolve(library, "whisper_full_n_segments");
    api.full_get_segment_text = resolve(library, "whisper_full_get_segment_text");
    api.free_context = resolve(library, "whisper_free");
    if (!api.context_default_params || !api.init_from_file || !api.full_default_params ||
        !api.full || !api.full_n_segments || !api.full_get_segment_text || !api.free_context) {
        dlclose(library);
        return NULL;
    }

    struct whisper_context_params params = api.context_default_params();
    params.use_gpu = use_gpu != 0;
    struct whisper_context *context = api.init_from_file(model_path, params);
    if (!context) {
        set_error("加载模型失败");
        dlclose(library);
        return NULL;
    }

    LumaWhisper *whisper = calloc(1, sizeof(LumaWhisper));
    if (!whisper) {
        api.free_context(context);
        dlclose(library);
        set_error("内存不足");
        return NULL;
    }
    whisper->api = api;
    whisper->context = context;
    whisper->threads = threads > 0 ? threads : 4;
    return whisper;
}

void luma_whisper_close(void *handle) {
    LumaWhisper *whisper = handle;
    if (!whisper) return;
    if (whisper->context) whisper->api.free_context(whisper->context);
    if (whisper->api.library) dlclose(whisper->api.library);
    free(whisper);
}

char *luma_whisper_transcribe(void *handle, const float *pcm, int32_t count,
                              const char *language) {
    LumaWhisper *whisper = handle;
    if (!whisper || !whisper->context) { set_error("上下文未初始化"); return NULL; }
    if (!pcm || count <= 0) { set_error("没有音频数据"); return NULL; }

    struct whisper_full_params params =
        whisper->api.full_default_params(WHISPER_SAMPLING_GREEDY);
    params.print_realtime = false;
    params.print_progress = false;
    params.print_timestamps = false;
    params.print_special = false;
    params.translate = false;       // 只做转写，翻译交给 OPUS-MT
    params.no_timestamps = true;
    params.single_segment = true;   // 一块音频出一句，便于对齐字幕
    params.suppress_blank = true;
    params.n_threads = whisper->threads;
    if (language && language[0]) {
        params.language = language;
        params.detect_language = false;
    } else {
        params.detect_language = true;
    }

    if (whisper->api.full(whisper->context, params, pcm, count) != 0) {
        set_error("识别失败");
        return NULL;
    }

    int segments = whisper->api.full_n_segments(whisper->context);
    if (segments <= 0) return calloc(1, 1);  // 静音：返回空串而不是错误

    size_t capacity = 256;
    size_t length = 0;
    char *text = malloc(capacity);
    if (!text) { set_error("内存不足"); return NULL; }
    text[0] = '\0';

    for (int index = 0; index < segments; index++) {
        const char *segment = whisper->api.full_get_segment_text(whisper->context, index);
        if (!segment) continue;
        // 段首的空白去掉：whisper 常给 " Hello there"，拼起来会多空格。
        while (*segment == ' ') segment++;
        size_t piece = strlen(segment);
        if (length + piece + 2 > capacity) {
            size_t wanted = capacity * 2 + piece + 2;
            char *grown = realloc(text, wanted);
            if (!grown) { free(text); set_error("内存不足"); return NULL; }
            text = grown;
            capacity = wanted;
        }
        memcpy(text + length, segment, piece);
        length += piece;
        text[length] = '\0';
    }
    return text;
}

void luma_whisper_free_text(char *text) {
    free(text);
}