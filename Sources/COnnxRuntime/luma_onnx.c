#include "luma_onnx.h"

#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "onnxruntime_c_api.h"

/// 跟随 Vendor/onnxruntime 的版本（1.20.1 → API 20）。
#define LUMA_ONNX_API_VERSION 20

typedef struct {
    void *library;
    const OrtApi *api;
    OrtEnv *env;
} LumaRuntime;

typedef struct {
    LumaRuntime *runtime;
    OrtSession *session;
} LumaSession;

static char g_error[1024];

static void set_error(const char *message) {
    snprintf(g_error, sizeof(g_error), "%s", message ? message : "未知错误");
}

const char *luma_onnx_error(void) {
    return g_error[0] ? g_error : "未知错误";
}

/// 把 OrtStatus 转成 g_error；成功（NULL）返回 1。
static int32_t check_status(LumaRuntime *runtime, OrtStatus *status) {
    if (!status) return 1;
    // 先把消息拷出来再 Release，否则指针悬空。
    const char *message = runtime->api->GetErrorMessage(status);
    char buffer[1024];
    snprintf(buffer, sizeof(buffer), "%s", message ? message : "未知错误");
    runtime->api->ReleaseStatus(status);
    set_error(buffer);
    return 0;
}

void *luma_onnx_open(const char *path) {
    set_error("");
    void *library = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    if (!library) {
        set_error(dlerror());
        return NULL;
    }

    typedef const OrtApiBase *(ORT_API_CALL *GetApiBaseFn)(void);
    GetApiBaseFn get_api_base = (GetApiBaseFn)dlsym(library, "OrtGetApiBase");
    if (!get_api_base) {
        set_error("dylib 没有导出 OrtGetApiBase");
        dlclose(library);
        return NULL;
    }
    const OrtApi *api = get_api_base()->GetApi(LUMA_ONNX_API_VERSION);
    if (!api) {
        set_error("运行时 API 版本不匹配");
        dlclose(library);
        return NULL;
    }

    LumaRuntime *runtime = calloc(1, sizeof(LumaRuntime));
    if (!runtime) {
        set_error("内存不足");
        dlclose(library);
        return NULL;
    }
    runtime->library = library;
    runtime->api = api;

    OrtStatus *status = api->CreateEnv(ORT_LOGGING_LEVEL_WARNING, "LumaSubtitle", &runtime->env);
    if (!check_status(runtime, status) || !runtime->env) {
        if (runtime->env) api->ReleaseEnv(runtime->env);
        dlclose(library);
        free(runtime);
        return NULL;
    }
    return runtime;
}

void luma_onnx_close(void *handle) {
    LumaRuntime *runtime = handle;
    if (!runtime) return;
    if (runtime->env) runtime->api->ReleaseEnv(runtime->env);
    if (runtime->library) dlclose(runtime->library);
    free(runtime);
}

void *luma_onnx_session(void *handle, const char *model_path, int32_t threads) {
    LumaRuntime *runtime = handle;
    if (!runtime) { set_error("运行时未初始化"); return NULL; }

    OrtSessionOptions *options = NULL;
    if (!check_status(runtime, runtime->api->CreateSessionOptions(&options))) return NULL;
    // 这两个设置失败也不致命：线程数退回默认，优化级别退回基础。
    OrtStatus *tuning = runtime->api->SetIntraOpNumThreads(options, threads);
    if (tuning) runtime->api->ReleaseStatus(tuning);
    tuning = runtime->api->SetSessionGraphOptimizationLevel(options, ORT_ENABLE_ALL);
    if (tuning) runtime->api->ReleaseStatus(tuning);

    OrtSession *ort_session = NULL;
    OrtStatus *status = runtime->api->CreateSession(runtime->env, model_path, options, &ort_session);
    runtime->api->ReleaseSessionOptions(options);
    if (!check_status(runtime, status)) return NULL;

    LumaSession *session = calloc(1, sizeof(LumaSession));
    if (!session) {
        runtime->api->ReleaseSession(ort_session);
        set_error("内存不足");
        return NULL;
    }
    session->runtime = runtime;
    session->session = ort_session;
    return session;
}

void luma_onnx_session_release(void *handle) {
    LumaSession *session = handle;
    if (!session) return;
    if (session->session) session->runtime->api->ReleaseSession(session->session);
    free(session);
}

static void *make_tensor(void *handle, void *data, int64_t count, size_t element_size,
                         const int64_t *shape, int32_t rank, ONNXTensorElementDataType type) {
    LumaRuntime *runtime = handle;
    if (!runtime) { set_error("运行时未初始化"); return NULL; }

    OrtMemoryInfo *info = NULL;
    if (!check_status(runtime, runtime->api->CreateCpuMemoryInfo(
            OrtArenaAllocator, OrtMemTypeDefault, &info))) {
        return NULL;
    }
    OrtValue *value = NULL;
    OrtStatus *status = runtime->api->CreateTensorWithDataAsOrtValue(
        info, data, (size_t)count * element_size, shape, (size_t)rank, type, &value);
    runtime->api->ReleaseMemoryInfo(info);
    if (!check_status(runtime, status)) return NULL;
    return value;
}

void *luma_onnx_tensor_i64(void *runtime, int64_t *data, int64_t count,
                           const int64_t *shape, int32_t rank) {
    return make_tensor(runtime, data, count, sizeof(int64_t), shape, rank,
                       ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64);
}

void *luma_onnx_tensor_f32(void *runtime, float *data, int64_t count,
                           const int64_t *shape, int32_t rank) {
    return make_tensor(runtime, data, count, sizeof(float), shape, rank,
                       ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT);
}

void luma_onnx_value_release(void *handle, void *value) {
    LumaRuntime *runtime = handle;
    if (!runtime || !value) return;
    runtime->api->ReleaseValue((OrtValue *)value);
}

const float *luma_onnx_float_data(void *handle, void *value, int64_t *count) {
    LumaRuntime *runtime = handle;
    if (!runtime || !value) return NULL;

    OrtTensorTypeAndShapeInfo *info = NULL;
    if (!check_status(runtime, runtime->api->GetTensorTypeAndShape((OrtValue *)value, &info))) {
        return NULL;
    }
    size_t elements = 0;
    OrtStatus *shape_status = runtime->api->GetTensorShapeElementCount(info, &elements);
    if (shape_status) runtime->api->ReleaseStatus(shape_status);
    runtime->api->ReleaseTensorTypeAndShapeInfo(info);

    void *data = NULL;
    if (!check_status(runtime, runtime->api->GetTensorMutableData((OrtValue *)value, &data))) {
        return NULL;
    }
    if (count) *count = (int64_t)elements;
    return (const float *)data;
}

int32_t luma_onnx_run(void *handle, void *session,
                      int32_t input_count, const char *const *input_names, void *const *inputs,
                      int32_t output_count, const char *const *output_names, void **outputs) {
    LumaRuntime *runtime = handle;
    LumaSession *wrapper = session;
    if (!runtime || !wrapper) { set_error("会话未初始化"); return 0; }
    OrtStatus *status = runtime->api->Run(
        wrapper->session, NULL,
        input_names, (const OrtValue *const *)inputs, (size_t)input_count,
        output_names, (size_t)output_count, (OrtValue **)outputs);
    return check_status(runtime, status);
}