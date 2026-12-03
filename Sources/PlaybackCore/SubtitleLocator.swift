import Foundation

/// 外挂字幕发现：同目录同名的 srt / vtt / ass / ssa。
/// 原本在 Mac App 的 `Services/Video/SubtitleLoader.swift`，下沉后 iPhone / iPad 也能用。
public enum SubtitleLocator {
    public static let supportedExtensions = SubtitleParser.supportedExtensions

    /// 同目录同名的外挂字幕候选：movie.mkv → movie.srt / movie.zh-Hans.srt / movie.en.srt。
    /// 分片目录可能有几万个文件，逐个构造 URL 枚举会卡住调用线程：
    /// 先按精确同名做几次 stat，实在没有再退回目录枚举。
    ///
    /// - Parameter ignoredRoot: 命中这个根目录的文件直接返回空（图库 originals / renders
    ///   里不会有外挂字幕，扫整目录会卡住好几秒）。传 `nil` 表示不排除。
    public static func siblings(of videoURL: URL, ignoredRoot: URL? = nil) -> [URL] {
        guard videoURL.isFileURL else { return [] }
        if let ignoredRoot, videoURL.path.hasPrefix(ignoredRoot.path + "/") { return [] }
        let directory = videoURL.deletingLastPathComponent()
        let base = videoURL.deletingPathExtension().lastPathComponent
        let fm = FileManager.default
        var found: [URL] = []
        for ext in supportedExtensions {
            let exact = directory.appendingPathComponent("\(base).\(ext)", isDirectory: false)
            if fm.fileExists(atPath: exact.path) { found.append(exact) }
        }
        // 只找精确同名会漏掉 movie.zh-Hans.srt 这类带语言后缀的文件，
        // 枚举失败时就退回已找到的精确同名。
        guard let names = try? fm.contentsOfDirectory(atPath: directory.path) else {
            return found
        }
        var seen = Set(found.map(\.lastPathComponent))
        for name in names {
            let ext = (name as NSString).pathExtension.lowercased()
            guard supportedExtensions.contains(ext), !seen.contains(name) else { continue }
            let stem = (name as NSString).deletingPathExtension
            guard stem.hasPrefix(base) else { continue }
            seen.insert(name)
            found.append(directory.appendingPathComponent(name))
        }
        return found
    }

    /// 按字幕语言偏好挑一条外挂字幕：简体 > 繁体 > 中文 > 无语言标记 > 英语 > 其他。
    /// 同分时文件名更短的优先（`movie.zh.srt` 优于 `movie.zh-Hans.forced.srt`）。
    public static func preferredSibling(of videoURL: URL, ignoredRoot: URL? = nil) -> URL? {
        let base = videoURL.deletingPathExtension().lastPathComponent
        let candidates = siblings(of: videoURL, ignoredRoot: ignoredRoot)
        return candidates.min { lhs, rhs in
            let leftRank = SubtitlePreference.rank(externalFileName: lhs.lastPathComponent,
                                                   baseName: base)
            let rightRank = SubtitlePreference.rank(externalFileName: rhs.lastPathComponent,
                                                    baseName: base)
            if leftRank != rightRank { return leftRank < rightRank }
            let leftName = lhs.lastPathComponent
            let rightName = rhs.lastPathComponent
            if leftName.count != rightName.count { return leftName.count < rightName.count }
            return leftName < rightName
        }
    }

    /// 恢复记忆时按文件名精确查找同目录外挂字幕。
    public static func sibling(named name: String, of videoURL: URL, ignoredRoot: URL? = nil) -> URL? {
        guard videoURL.isFileURL, !name.isEmpty else { return nil }
        if let ignoredRoot, videoURL.path.hasPrefix(ignoredRoot.path + "/") { return nil }
        let directory = videoURL.deletingLastPathComponent()
        let candidate = directory.appendingPathComponent(name, isDirectory: false)
        return FileManager.default.fileExists(atPath: candidate.path) ? candidate : nil
    }
}