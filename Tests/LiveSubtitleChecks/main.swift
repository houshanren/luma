import Foundation
import LumaLiveSubtitle
import PlaybackCore

/// 直播字幕内核检查：分词结果与 HF `tokenizers` 逐 id 对拍，译文与 Python 参考实现对拍。
///
/// 模型按需下载、不入库；找不到模型就整组跳过（退出 0），这样 CI 不需要背 119MB。
/// 指定目录：`LUMA_LIVE_SUBTITLE_MODELS=/path/to/opus-mt-en-zh swift run LiveSubtitleChecks`

private struct Golden {
    let text: String
    let ids: [Int]
    let chinese: String
}

private let goldens: [Golden] = [
    Golden(text: "The president will visit Beijing next week.",
           ids: [26, 13195, 75, 3107, 5813, 1222, 3558, 6, 0],
           chinese: "总统下周会去北京"),
    Golden(text: "Breaking news: a powerful storm is moving across the Midwest, with wind gusts up to 80 miles per hour.",
           ids: [34476, 129, 5624, 37, 13, 10523, 24474, 32, 6460, 2699, 3, 22107, 28522, 2, 29,
                 13825, 4976, 17833, 24, 186, 9, 6095, 13576, 203, 8851, 6, 0],
           chinese: "突发新闻:一场强大的风暴正在穿越中西部, 风力每小时高达80英里。"),
    Golden(text: "The Federal Reserve raised interest rates by a quarter point on Wednesday.",
           ids: [26, 3051, 20594, 2789, 1521, 2271, 31, 13, 8879, 1685, 19, 7776, 6, 0],
           chinese: "美联储将利率提升四分之一点,"),
    Golden(text: "In tonight's game, the Lakers beat the Celtics by three points in overtime.",
           ids: [68, 6100, 23, 24, 7218, 2, 3, 27816, 5805, 12097, 3, 45146, 42495, 31, 512, 2697,
                 11, 28754, 6, 0],
           chinese: "在今晚的比赛中 湖人队在超时中击败凯尔特人 击败了三分"),
    Golden(text: "Scientists say the new telescope captured the sharpest image yet of a distant galaxy.",
           ids: [453, 33048, 13423, 896, 3, 214, 50822, 22580, 3, 17485, 4330, 11910, 1338, 4, 13,
                 35409, 53003, 6, 0],
           chinese: "科学家说新望远镜 捕捉了遥远星系最锋利的图像"),
    Golden(text: "Good morning, and welcome to the show. We'll be right back after this break.",
           ids: [2220, 3937, 2, 7, 2915, 9, 3, 2446, 6, 142, 23, 294, 34, 154, 617, 560, 58, 6027, 6, 0],
           chinese: "早上好 欢迎收看节目 我们休息后马上回来"),
]

private let directory = URL(fileURLWithPath: ProcessInfo.processInfo.environment["LUMA_LIVE_SUBTITLE_MODELS"]
                            ?? "Resources/Models/LiveSubtitle/opus-mt-en-zh")

private func require(_ path: String) -> Bool {
    FileManager.default.fileExists(atPath: directory.appendingPathComponent(path).path)
}

guard require("encoder.onnx"), require("decoder.onnx"), require("tokenizer.json") else {
    print("跳过 LiveSubtitleChecks：\(directory.path) 下没有 OPUS-MT 模型（按需下载，不入库）")
    exit(0)
}

var failures = 0

let tokenizer = try UnigramTokenizer(tokenizerJSON: directory.appendingPathComponent("tokenizer.json"))
for golden in goldens {
    let produced = tokenizer.encode(golden.text)
    if produced != golden.ids {
        failures += 1
        print("分词不一致：\(golden.text)\n  期望 \(golden.ids)\n  实际 \(produced)")
    }
}
print("分词对拍：\(goldens.count) 句")

let started = Date()
let translator = try OpusMT(directory: directory)
for golden in goldens {
    let chinese = try translator.translate(golden.text)
    if chinese != golden.chinese {
        failures += 1
        print("译文不一致：\(golden.text)\n  期望 \(golden.chinese)\n  实际 \(chinese)")
    }
}
let cost = Date().timeIntervalSince(started) / Double(goldens.count)
print(String(format: "译文对拍：%d 句，平均 %.0f ms/句", goldens.count, cost * 1000))

// 识别这半条链：给了模型和一段 16kHz float32 PCM 才跑，否则跳过。
// 例：LUMA_WHISPER_MODEL=/tmp/models/ggml-base.bin LUMA_WHISPER_AUDIO=/tmp/asr.f32 make live-subtitle-check
let environment = ProcessInfo.processInfo.environment
if let model = environment["LUMA_WHISPER_MODEL"], let audio = environment["LUMA_WHISPER_AUDIO"],
   FileManager.default.fileExists(atPath: model),
   let data = try? Data(contentsOf: URL(fileURLWithPath: audio)) {
    let samples = data.withUnsafeBytes { raw -> [Float] in
        Array(raw.bindMemory(to: Float.self))
    }
    let asrStarted = Date()
    let recognizer = try WhisperASR(modelPath: model, useGPU: false)
    let text = try recognizer.transcribe(samples, language: "en")
    let asrCost = Date().timeIntervalSince(asrStarted)
    print(String(format: "识别：%d 个采样（%.1f 秒音频），耗时 %.0f ms",
                 samples.count, Double(samples.count) / 16000, asrCost * 1000))
    print("  原文 \(text)")
    if text.isEmpty {
        failures += 1
        print("识别结果为空")
    }
    let chinese = try translator.translate(text)
    print("  译文 \(chinese)")
    if chinese.isEmpty {
        failures += 1
        print("翻译结果为空")
    }
} else {
    print("跳过识别对拍：没给 LUMA_WHISPER_MODEL / LUMA_WHISPER_AUDIO")
}

// 整条直播链：给了流地址就拉 20 秒，看能不能同时出原文和译文。
// 例：LUMA_LIVE_STREAM=<hls> LUMA_WHISPER_MODEL=... LUMA_FFMPEG=Vendor/ffmpeg/ffmpeg make live-subtitle-check
if let stream = environment["LUMA_LIVE_STREAM"], !stream.isEmpty,
   let model = environment["LUMA_WHISPER_MODEL"] {
    let ffmpeg = environment["LUMA_FFMPEG"] ?? "Vendor/ffmpeg/ffmpeg"
    // 走本机 HLS 中转：内置 ffmpeg 的 TLS 栈读不动这些 CDN 的分片（分片阶段报
    // "tls Unknown error"），而 URLSession 能读。中转后 ffmpeg 只面对 127.0.0.1 的明文。
    let relay = HLSRelay(headers: [:])
    guard let upstream = URL(string: stream) else {
        print("直播流地址不合法")
        exit(1)
    }
    let local = try relay.localURL(for: upstream)
    print("中转地址：\(local.absoluteString)")
    // 与 App 一致：只挑码率最低的子列表，避免 1080p 分片拖垮实时性。
    let input = await LiveSubtitleEngine.lowestBitrateVariant(of: local, headers: [:])
    print("识别用子列表：\(input.absoluteString)")
    let recognizer = try WhisperASR(modelPath: model, useGPU: false)
    let engine = LiveSubtitleEngine(ffmpeg: ffmpeg, streamURL: input.absoluteString,
                                    language: "en", asr: recognizer, translator: translator)
    var liveCues = 0
    let watchdog = Task {
        try? await Task.sleep(nanoseconds: 40 * 1_000_000_000)
        engine.stop()
    }
    for await cue in engine.cues() {
        print(String(format: "  [%.1f–%.1f] %@ → %@", cue.start, cue.end, cue.source, cue.display))
        liveCues += 1
        if cue.end > 20 { break }
    }
    watchdog.cancel()
    engine.stop()
    relay.stop()
    print("直播字幕：\(liveCues) 条")
    if liveCues == 0 { failures += 1; print("直播流没有产出任何字幕") }
} else {
    print("跳过直播字幕：没给 LUMA_LIVE_STREAM")
}

if failures > 0 {
    print("LiveSubtitleChecks 失败：\(failures) 项")
    exit(1)
}
print("LiveSubtitleChecks OK（分词与译文均与参考实现一致）")