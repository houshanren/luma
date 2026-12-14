#ifndef LUMA_WHISPER_H
#define LUMA_WHISPER_H

#include <stdint.h>

/// whisper.cpp 的运行时装载层：编译期不链接，运行时 `dlopen`。
///
/// whisper.cpp 官方只提供静态 XCFramework 和 Windows 二进制，没有 macOS 可执行文件；
/// 但 XCFramework 的 macOS 切片里是**动态库**（4.3MB 的 whisper.framework），
/// 所以可以像 onnxruntime 一样走 dlopen：仓库只留头文件，框架由 build.sh 按需下载。

/// 打开 dylib 并加载模型。成功返回句柄，失败返回 NULL。
void *luma_whisper_open(const char *dylib_path, const char *model_path,
                        int32_t threads, int32_t use_gpu);

void luma_whisper_close(void *handle);

const char *luma_whisper_error(void);

/// 识别一段 16kHz 单声道 float32 PCM。成功返回 UTF-8 文本（调用方用
/// `luma_whisper_free_text` 释放），失败返回 NULL。`language` 传 NULL 则自动检测。
char *luma_whisper_transcribe(void *handle, const float *pcm, int32_t count,
                              const char *language);

void luma_whisper_free_text(char *text);

#endif