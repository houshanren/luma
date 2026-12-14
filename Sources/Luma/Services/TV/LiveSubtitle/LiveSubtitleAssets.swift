import Foundation
import LumaLiveSubtitle

/// 自动字幕要用的三样外部依赖：识别模型、翻译模型目录、抽音轨的 ffmpeg。
///
/// 三者都按需下载、不入库；缺任何一样就把字幕按钮标成不可用，而不是等点了才报错。
enum LiveSubtitleAssets {
    /// 识别模型：优先 small（准确率高），没下载时退回 base。
    /// 路径：`Models/LiveSubtitle/whisper-small/ggml-small.bin` 或 `whisper-base/ggml-base.bin`。
    static var whisperModel: String? {
        if let override = ProcessInfo.processInfo.environment["LUMA_WHISPER_MODEL"],
           FileManager.default.fileExists(atPath: override) {
            return override
        }
        if let small = ModelRegistry.resolve("LiveSubtitle/whisper-small/ggml-small.bin") {
            return small.path
        }
        return ModelRegistry.resolve("LiveSubtitle/whisper-base/ggml-base.bin")?.path
    }

    /// 翻译模型目录：`Models/LiveSubtitle/opus-mt-en-zh/`，里面有 encoder/decoder/tokenizer/config。
    static var opusDirectory: URL? {
        if let override = ProcessInfo.processInfo.environment["LUMA_LIVE_SUBTITLE_MODELS"] {
            let url = URL(fileURLWithPath: override)
            if FileManager.default.fileExists(atPath: url.appendingPathComponent("encoder.onnx").path) {
                return url
            }
        }
        guard let encoder = ModelRegistry.resolve("LiveSubtitle/opus-mt-en-zh/encoder.onnx") else {
            return nil
        }
        return encoder.deletingLastPathComponent()
    }

    static var ffmpeg: String? {
        #if os(macOS)
        FFmpeg.executable?.path
        #else
        nil
        #endif
    }

    static var isEnabled: Bool { ModelRegistry.isEnabled(.liveSubtitle) }

    static var isReady: Bool {
        whisperModel != nil && opusDirectory != nil && ffmpeg != nil
    }

    /// 缺什么，给一句能照着做的提示。
    static var missingHint: String {
        let assetsReady = whisperModel != nil && opusDirectory != nil && ffmpeg != nil
        if assetsReady, !isEnabled {
            return "自动字幕已在设置中关闭，打开后即可使用"
        }
        var missing: [String] = []
        if whisperModel == nil { missing.append("识别模型") }
        if opusDirectory == nil { missing.append("翻译模型") }
        if ffmpeg == nil { missing.append("ffmpeg") }
        return "缺少" + missing.joined(separator: "、") + "，请先在「设置 › 本地模型」里下载自动字幕"
    }
}