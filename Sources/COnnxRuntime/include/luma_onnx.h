#ifndef LUMA_ONNX_H
#define LUMA_ONNX_H

#include <stdint.h>

/// ONNX Runtime 的运行时装载层：编译期不链接 dylib，运行时 `dlopen`。
///
/// SwiftPM 的 `binaryTarget` 会在解析包清单时就要求产物存在，缺文件连 iOS 构建都会失败，
/// 只能把 34MB 二进制入库。改成 C 侧 `dlopen` + 这份极简接口后：
/// 仓库里只有头文件，dylib 由 build.sh 按需下载、按需放进 .app，iOS 完全不碰。
///
/// 句柄一律用 `void *`，Swift 侧对应 `UnsafeMutableRawPointer`。

/// 打开 dylib。成功返回运行时句柄，失败返回 NULL（错误见 `luma_onnx_error`）。
void *luma_onnx_open(const char *path);

/// 关闭运行时并释放环境。
void luma_onnx_close(void *runtime);

/// 最近一次错误信息（静态缓冲，下一次调用会被覆盖）。
const char *luma_onnx_error(void);

/// 建会话；失败返回 NULL。
void *luma_onnx_session(void *runtime, const char *model_path, int32_t threads);

void luma_onnx_session_release(void *session);

/// 用外部内存建张量。**调用方必须保证 data 在 Run 结束前一直有效**。
void *luma_onnx_tensor_i64(void *runtime, int64_t *data, int64_t count,
                           const int64_t *shape, int32_t rank);
void *luma_onnx_tensor_f32(void *runtime, float *data, int64_t count,
                           const int64_t *shape, int32_t rank);

void luma_onnx_value_release(void *runtime, void *value);

/// 取 float32 张量的数据指针与元素个数。失败返回 NULL。
const float *luma_onnx_float_data(void *runtime, void *value, int64_t *count);

/// 跑一次。成功返回 1，失败返回 0。
int32_t luma_onnx_run(void *runtime, void *session,
                      int32_t input_count, const char *const *input_names, void *const *inputs,
                      int32_t output_count, const char *const *output_names, void **outputs);

#endif