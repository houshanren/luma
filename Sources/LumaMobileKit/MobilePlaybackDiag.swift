#if os(iOS)
import Foundation

/// 本机播放诊断日志：起播 / 出画 / 失败 / 换线 / 断网恢复各留一行。
/// 只写本机，不上报；用户反馈「某个台 / 某部片放不出来」时，把最近几十行发过来就能对时间线。
///
/// 存储策略：
/// - 内存保留最近 300 行，`recent()` 直接读内存，界面不用碰磁盘；
/// - 落盘到 `Application Support/LumaMobile/playback.log`，超过 512KB 清空后用内存环重写，
///   避免长期使用把文件撑到几 MB。
package final class MobilePlaybackDiag: @unchecked Sendable {
    package static let shared = MobilePlaybackDiag()

    /// 内存环行数：够一次问题复现的上下文，也不至于占太多内存。
    private static let memoryLimit = 300
    /// 文件上限：超出就清空重写。
    private static let fileLimit = 512 * 1024

    /// 串行队列：写盘与改内存都在这里做，调用方（主线程）只付一次入队开销。
    private let queue = DispatchQueue(label: "luma.mobile.playback.diag")
    private var lines: [String] = []
    private let fileURL: URL?
    private let formatter: DateFormatter

    private init() {
        let manager = FileManager.default
        // 单独放一个子目录：诊断日志随时可能被清空，不和续看记录这类用户数据挤在一起。
        let base = manager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let directory = base.appendingPathComponent("LumaMobile", isDirectory: true)
        try? manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("playback.log")
        fileURL = url
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MM-dd HH:mm:ss"
        self.formatter = formatter
        // 冷启动把上次的尾巴读回内存：用户复现完直接杀 App，日志也不会丢。
        if let data = try? Data(contentsOf: url),
           let text = String(data: data, encoding: .utf8) {
            lines = text.split(separator: "\n", omittingEmptySubsequences: true)
                .suffix(Self.memoryLimit)
                .map(String.init)
        }
    }

    /// 记一行：`MM-dd HH:mm:ss 事件 · 细节`。
    package func log(_ event: String, _ detail: String = "") {
        let now = Date()
        queue.async { [weak self] in
            guard let self else { return }
            let stamp = self.formatter.string(from: now)
            let trimmed = detail.trimmingCharacters(in: .whitespacesAndNewlines)
            let text = trimmed.isEmpty ? "\(stamp) \(event)" : "\(stamp) \(event) · \(trimmed)"
            self.lines.append(text)
            if self.lines.count > Self.memoryLimit {
                self.lines.removeFirst(self.lines.count - Self.memoryLimit)
            }
            self.append(text)
        }
    }

    /// 最近的日志（旧 → 新）：诊断面板直接展示，不再读文件。
    package func recent(_ count: Int = 80) -> [String] {
        queue.sync { Array(lines.suffix(max(1, count))) }
    }

    /// 清空内存与文件：用户点「清除诊断日志」时调用。
    package func clear() {
        queue.async { [weak self] in
            guard let self else { return }
            self.lines.removeAll()
            self.rewrite()
        }
    }

    /// 追加一行；写完后文件超限就整体重写，等于「清空后只留最近的」。
    private func append(_ text: String) {
        guard let fileURL else { return }
        let manager = FileManager.default
        let data = Data((text + "\n").utf8)
        guard manager.fileExists(atPath: fileURL.path) else {
            try? data.write(to: fileURL)
            return
        }
        if let handle = try? FileHandle(forWritingTo: fileURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        }
        let size = ((try? manager.attributesOfItem(atPath: fileURL.path))?[.size] as? NSNumber)?.intValue ?? 0
        guard size > Self.fileLimit else { return }
        rewrite()
    }

    /// 清空重写：内存环最多 300 行，写回去不会再次超限。
    private func rewrite() {
        guard let fileURL else { return }
        let text = lines.isEmpty ? "" : lines.joined(separator: "\n") + "\n"
        try? Data(text.utf8).write(to: fileURL, options: .atomic)
    }
}
#endif