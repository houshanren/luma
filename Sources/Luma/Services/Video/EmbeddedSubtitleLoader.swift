import Foundation
import PlaybackCore

/// 内嵌字幕提取：实现在 PlaybackCore 的 `EmbeddedSubtitleExtractor`，这里只注入 ffmpeg 路径。
enum EmbeddedSubtitleLoader {
    /// 提取指定字幕轨；失败或超时返回空数组。
    static func extract(source: URL,
                        headers: [String: String],
                        trustSelfSigned: Bool,
                        track: Int) async -> [SubtitleCue] {
        await EmbeddedSubtitleExtractor.extract(source: source,
                                                headers: headers,
                                                trustSelfSigned: trustSelfSigned,
                                                track: track,
                                                ffmpeg: FFmpeg.executable)
    }
}