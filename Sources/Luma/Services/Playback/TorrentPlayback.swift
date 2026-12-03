import AppKit
import Foundation
import LumaHostCore

/// 磁力 / 种子播放的唯一入口。
///
/// 播放链路没有分叉：引擎把种子暴露成标准 Range HTTP 地址，
/// 之后仍走通用远端播放（RemoteRangeSource → ffmpeg HLS → AVPlayer），
/// 字幕、多音轨、进度、缓冲档位都沿用现有实现。
@MainActor
final class TorrentPlayback {
    static let shared = TorrentPlayback()

    private let holder = TorrentEngineHolder()
    /// 引擎起停与添加种子都会阻塞（等监听、等元数据），不能占主线程。
    private let queue = DispatchQueue(label: "luma.torrent.playback")
    /// 正在播放的种子：清理缓存时跳过，不能把正在看的片删掉。
    private var activeIDs: Set<Int> = []

    var hasActivePlayback: Bool { !activeIDs.isEmpty }

    /// 退出时收掉子进程：否则强退后 rqbit 会留在后台继续占带宽与端口。
    func shutdown() {
        activeIDs.removeAll()
        holder.stop()
    }

    func playClipboard(in store: LibraryStore) {
        let text = NSPasteboard.general.string(forType: .string)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard text.lowercased().hasPrefix("magnet:?") else {
            store.showToast("剪贴板里没有磁力链接")
            return
        }
        play(magnet: text, in: store)
    }

    func play(magnet: String, in store: LibraryStore) {
        store.showToast("磁力：正在连接 peer…")
        let holder = holder
        queue.async {
            do {
                let engine = try holder.resolveEngine()
                let item = try engine.addMagnet(magnet)
                guard let file = item.primaryVideoFile else {
                    throw HostTorrentError.api("种子里没有可播放的视频文件")
                }
                let url = engine.streamURL(id: item.id, file: file.index)
                Task { @MainActor in
                    store.showToast("磁力：开始播放 \(file.name)")
                    store.playRemoteURL(url)
                }
            } catch {
                Task { @MainActor in
                    store.showToast("磁力失败：\(error.localizedDescription)")
                }
            }
        }
    }

    // MARK: - 播放页生命周期

    /// 播放页打开：把该种子恢复下载（上次关闭时被暂停过），并记下播放时间。
    func resume(streamURL: URL) {
        guard let id = Self.torrentID(from: streamURL) else { return }
        // 切片时上一个片不会走 onDisappear：把不在播的种子一起停掉，只留当前这个。
        let previous = activeIDs.subtracting([id])
        activeIDs = [id]
        let holder = holder
        queue.async {
            guard let engine = try? holder.resolveEngine() else { return }
            for old in previous { try? engine.pauseTorrent(id: old) }
            try? engine.startTorrent(id: id)
            if let item = try? engine.snapshot(id: id) {
                TorrentCache.rememberPlayed(infoHash: item.infoHash)
            }
        }
    }

    /// 播放页关闭：暂停下载（别在后台把整部片下完），并顺手做一次缓存清理。
    /// 只对磁力流生效，网盘 / 本地文件完全不经过这里。
    func pause(streamURL: URL) {
        guard let id = Self.torrentID(from: streamURL) else { return }
        activeIDs.remove(id)
        let active = activeIDs
        queue.async {
            // 只暂停已经在跑的引擎：不能因为「关了个播放页」又把 rqbit 拉起来。
            guard let engine = HostTorrentEngine.currentlyRunning else { return }
            try? engine.pauseTorrent(id: id)
            TorrentCache.prune(engine: engine, activeIDs: active)
        }
    }

    /// `/torrents/{id}/stream/{file}` → 种子 id。
    static func torrentID(from url: URL) -> Int? {
        guard HostTorrentEngine.isStreamURL(url) else { return nil }
        let parts = url.path.split(separator: "/")
        guard parts.count >= 2 else { return nil }
        return Int(parts[1])
    }
}

/// 播放时间记录与缓存清理：不持有 UI 状态，跑在后台队列上。
private enum TorrentCache {
    private static let playedKey = "luma.torrent.playedAt"
    private static let lastPruneKey = "luma.torrent.lastPrune"
    /// 下载目录上限与闲置期限：磁力是「看完就丢」的内容，不能无限攒。
    private static let limit: Int64 = 20 * 1024 * 1024 * 1024
    private static let idleLimit: TimeInterval = 7 * 24 * 3600

    static func rememberPlayed(infoHash: String) {
        var raw = playedTimes()
        raw[infoHash] = Date().timeIntervalSince1970
        UserDefaults.standard.set(raw, forKey: playedKey)
    }

    private static func playedTimes() -> [String: Double] {
        UserDefaults.standard.dictionary(forKey: playedKey) as? [String: Double] ?? [:]
    }

    /// 清理规则：已完成、不在播放、且（闲置超过 7 天 或 总量超过 20GB）→ 忘掉种子并删文件。
    /// 每小时最多扫一次，避免每次关播放页都遍历下载目录。
    static func prune(engine: HostTorrentEngine, activeIDs: Set<Int>) {
        let defaults = UserDefaults.standard
        let now = Date()
        if let last = defaults.object(forKey: lastPruneKey) as? Date,
           now.timeIntervalSince(last) < 3600 { return }
        defaults.set(now, forKey: lastPruneKey)

        guard let items = try? engine.items() else { return }
        var played = playedTimes()
        let root = engine.downloadsDirectory.standardizedFileURL.path
        func bytes(_ item: HostTorrentItem) -> Int64 { max(0, item.progressBytes) }
        func playedAt(_ item: HostTorrentItem) -> Date {
            // 从没记过的种子按「刚刚」算：宁可留着，也别删用户刚加进来的东西。
            played[item.infoHash].map { Date(timeIntervalSince1970: $0) } ?? now
        }

        var total = items.reduce(Int64(0)) { $0 + bytes($1) }
        let candidates = items
            .filter { !activeIDs.contains($0.id) && $0.finished }
            .sorted { playedAt($0) < playedAt($1) }

        for item in candidates {
            let age = now.timeIntervalSince(playedAt(item))
            guard age > idleLimit || total > limit else { break }
            let path = engine.downloadsDirectory
                .appendingPathComponent(item.name).standardizedFileURL.path
            // 只删下载目录里的东西：item.name 来自种子元数据，必须挡住越界路径。
            guard path.hasPrefix(root + "/") else { continue }
            try? engine.forget(id: item.id)
            try? FileManager.default.removeItem(atPath: path)
            total -= bytes(item)
            played.removeValue(forKey: item.infoHash)
            defaults.set(played, forKey: playedKey)
            Diagnostics.record("BT 缓存清理 \(item.name)（闲置 \(Int(age / 86400)) 天，"
                               + "剩余 \(total / 1024 / 1024) MB）")
        }
    }
}

/// 引擎的懒启动与持有：跨线程只通过它访问，避免把非 Sendable 的引擎塞进并发闭包。
private final class TorrentEngineHolder: @unchecked Sendable {
    private let lock = NSLock()
    private var engine: HostTorrentEngine?

    func resolveEngine() throws -> HostTorrentEngine {
        lock.lock()
        defer { lock.unlock() }
        // 单例：主机 /v1 用的也是同一个 rqbit，避免两个进程抢同一份下载目录。
        guard let binary = HostServerController.torrentExecutableURL() else {
            throw HostTorrentError.engineMissing("rqbit")
        }
        let base = HostServerController.torrentStorageDirectory()
        let engine = HostTorrentEngine.shared(
            binary: binary,
            downloadDirectory: base.appendingPathComponent("Downloads", isDirectory: true),
            sessionDirectory: base.appendingPathComponent("Session", isDirectory: true),
            log: { Diagnostics.record("BT：\($0)") })
        // 主机服务停过会把它停掉：再次播放时自动拉起。
        if !engine.isRunning { try engine.start() }
        self.engine = engine
        return engine
    }

    func stop() {
        lock.lock()
        let engine = self.engine
        self.engine = nil
        lock.unlock()
        engine?.stop()
    }
}