import Foundation
import PlaybackCore

/// 外挂字幕加载：发现规则与解析都在 PlaybackCore，这里只把图库根目录传进去。
/// 这里仍只做文本渲染，不处理 ASS 样式与定位（复杂排版会被压成纯文本）。
enum SubtitleLoader {
    static let supportedExtensions = SubtitleLocator.supportedExtensions

    static func load(url: URL) -> [SubtitleCue] {
        SubtitleParser.load(url: url)
    }

    static func cue(at time: Double, in cues: [SubtitleCue]) -> SubtitleCue? {
        SubtitleParser.cue(at: time, in: cues)
    }

    /// 同目录同名的外挂字幕候选。图库（originals / renders）里的文件不会带外挂字幕，
    /// 直接跳过整目录扫描，否则打开本地视频会卡住好几秒。
    static func discoverSiblings(of videoURL: URL) -> [URL] {
        SubtitleLocator.siblings(of: videoURL, ignoredRoot: LibraryPaths.root)
    }

    /// 按字幕语言偏好挑一条外挂字幕：简体 > 繁体 > 中文 > 无语言标记 > 英语 > 其他。
    static func preferredSibling(of videoURL: URL) -> URL? {
        SubtitleLocator.preferredSibling(of: videoURL, ignoredRoot: LibraryPaths.root)
    }

    /// 恢复记忆时按文件名精确查找同目录外挂字幕。
    static func sibling(named name: String, of videoURL: URL) -> URL? {
        SubtitleLocator.sibling(named: name, of: videoURL, ignoredRoot: LibraryPaths.root)
    }
}