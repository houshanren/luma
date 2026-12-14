import AppKit
import Foundation
import LumaHostCore
import UniformTypeIdentifiers

/// 磁力 / 种子播放的唯一入口。
///
/// 播放链路没有分叉：引擎把种子暴露成标准 Range HTTP 地址，
/// 之后仍走通用远端播放（RemoteRangeSource → ffmpeg HLS → AVPlayer），
/// 字幕、多音轨、进度、缓冲档位都沿用现有实现。
@MainActor
final class TorrentPlayback {
    static let shared = TorrentPlayback()

    private let holder = torrentEngineHolder
    /// 引擎起停与添加种子都会阻塞（等监听、等元数据），不能占主线程。
    /// 并发执行：一个没有 peer 的磁力会把请求挂住很久，串行队列会连带堵死后面每一次点击。
    private let queue = DispatchQueue(label: "luma.torrent.playback", attributes: .concurrent)
    /// 正在播放的种子：清理缓存时跳过，不能把正在看的片删掉。
    private var activeIDs: Set<Int> = []
    /// 「播放时暂停其它下载」临时停掉的任务：离开播放页后原样恢复。
    private var pausedForPlayback: Set<Int> = []

    var hasActivePlayback: Bool { !activeIDs.isEmpty }

    /// 任务面板要对「正在播放」的那一条显示不同的操作。
    var playingIDs: Set<Int> { activeIDs }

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
        guard engineAvailable(in: store, retry: { [weak self] in self?.play(magnet: magnet, in: store) })
        else { return }
        add(magnet: magnet, playNow: true, in: store)
    }

    /// 搜索结果里的「加入任务」：只建任务，不进播放页。
    func add(magnet: String, in store: LibraryStore) {
        guard engineAvailable(in: store, retry: { [weak self] in self?.add(magnet: magnet, in: store) })
        else { return }
        add(magnet: magnet, playNow: false, in: store)
    }

    /// 引擎不在时先走统一下载确认；装好后自动继续原来的动作。
    private func engineAvailable(in store: LibraryStore, retry: @escaping () -> Void) -> Bool {
        guard HostServerController.torrentExecutableURL() == nil else { return true }
        store.dependencyGate.ensure(.torrent, action: retry)
        return false
    }

    private func add(magnet: String, playNow: Bool, in store: LibraryStore) {
        store.showToast(playNow ? "磁力：正在连接 peer…" : "磁力：正在加入下载…")
        let holder = holder
        queue.async {
            // 冷门种子找 peer 可能要十几秒：中途补一句，避免又变成「点了没反应」。
            let hint = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                guard !Task.isCancelled else { return }
                store.showToast(playNow ? "仍在寻找 peer，拿到种子信息就开播…"
                                        : "仍在寻找 peer，拿到种子信息就开始下载…")
            }
            defer { hint.cancel() }
            do {
                let engine = try holder.resolveEngine()
                // rqbit 的添加接口会阻塞到拿到元数据为止：磁力没有可用 peer 时它就一直没有响应。
                let id = try engine.queueMagnet(magnet)
                let item = try engine.prepare(id: id)
                Task { @MainActor in
                    self.finishAdding(item, engine: engine, playNow: playNow, store: store)
                }
            } catch let error as URLError
                        where error.code == .timedOut || error.code == .networkConnectionLost {
                // 客户端先放弃，rqbit 会把这次添加一起丢掉：如实说明没加成，不要谎称已入队。
                Diagnostics.record("磁力加入超时（种子没有可用 peer）code=\(error.code.rawValue)")
                Task { @MainActor in
                    store.showToast("这个磁力暂时连不上 peer（拿不到种子信息），换个种子再试")
                }
            } catch {
                Diagnostics.record("磁力加入失败：\(error)")
                Task { @MainActor in
                    store.showToast("磁力失败：\(error.localizedDescription)")
                }
            }
        }
    }

    /// 本地 `.torrent` 文件：与磁力同一条链路，只是正文换成种子字节。
    func play(torrentFile url: URL, in store: LibraryStore) {
        add(torrentFile: url, playNow: true, in: store)
    }

    /// 搜索结果 / 文件拖入：只加入任务，不播放。
    func add(torrentFile url: URL, in store: LibraryStore) {
        add(torrentFile: url, playNow: false, in: store)
    }

    private func add(torrentFile url: URL, playNow: Bool, in store: LibraryStore) {
        store.showToast(playNow
                        ? "磁力：正在读取 \(url.lastPathComponent)…"
                        : "正在加入 \(url.lastPathComponent)…")
        let holder = holder
        queue.async {
            do {
                let engine = try holder.resolveEngine()
                let item = try engine.addTorrentFile(url)
                Task { @MainActor in
                    self.finishAdding(item, engine: engine, playNow: playNow, store: store)
                }
            } catch {
                Diagnostics.record("种子文件加入失败：\(error)")
                Task { @MainActor in
                    store.showToast("磁力失败：\(error.localizedDescription)")
                }
            }
        }
    }

    /// 添加完成后的分流：播放 / 只入队。
    private func finishAdding(_ item: HostTorrentItem,
                              engine: HostTorrentEngine,
                              playNow: Bool,
                              store: LibraryStore) {
        guard let file = item.primaryVideoFile else {
            store.showToast(playNow ? "磁力：种子里没有可播放的视频文件"
                                    : "已加入下载，暂时没有解析出视频文件")
            TorrentTaskStore.shared.refreshNow()
            return
        }
        if playNow {
            store.showToast("磁力：开始播放 \(file.name)")
            store.playRemoteURL(engine.streamURL(id: item.id, file: file.index))
        } else {
            store.showToast("已加入下载：\(file.name)")
            TorrentTaskStore.shared.refreshNow()
        }
    }

    /// 文件 › 打开磁力链接…：走应用内卡片，不弹系统告警。
    func presentOpen(in store: LibraryStore) {
        store.showMagnetPrompt = true
    }

    // MARK: - 播放页生命周期

    /// 播放页打开：把该种子恢复下载（上次关闭时被暂停过），并记下播放时间。
    func resume(streamURL: URL) {
        guard let id = Self.torrentID(from: streamURL) else { return }
        // 切片时上一个片不会走 onDisappear：把不在播的种子一起停掉，只留当前这个。
        let previous = activeIDs.subtracting([id])
        activeIDs = [id]
        let pauseOthers = TorrentPreferences.shared.pauseOthersWhilePlaying
        let holder = holder
        queue.async { [weak self] in
            guard let engine = try? holder.resolveEngine() else { return }
            for old in previous { try? engine.pauseTorrent(id: old) }
            try? engine.startTorrent(id: id)
            if let item = try? engine.snapshot(id: id) {
                TorrentCache.rememberPlayed(infoHash: item.infoHash)
            }
            // 正在看的那条独占带宽：其它未完成的下载先停掉，离开播放页再恢复。
            guard pauseOthers, let items = try? engine.items() else { return }
            var paused: [Int] = []
            for item in items where item.id != id && !item.finished {
                try? engine.pauseTorrent(id: item.id)
                paused.append(item.id)
            }
            guard !paused.isEmpty else { return }
            Task { @MainActor in self?.pausedForPlayback.formUnion(paused) }
        }
    }

    /// 播放页关闭：暂停下载（别在后台把整部片下完），并顺手做一次缓存清理。
    /// 只对磁力流生效，网盘 / 本地文件完全不经过这里。
    func pause(streamURL: URL) {
        guard let id = Self.torrentID(from: streamURL) else { return }
        activeIDs.remove(id)
        let active = activeIDs
        let resumeIDs = pausedForPlayback
        pausedForPlayback.removeAll()
        let purgeFinished = TorrentPreferences.shared.purgeFinishedOnClose
        queue.async {
            // 只暂停已经在跑的引擎：不能因为「关了个播放页」又把 rqbit 拉起来。
            guard let engine = HostTorrentEngine.currentlyRunning else { return }
            try? engine.pauseTorrent(id: id)
            // 恢复因为播放而被临时停掉的任务。
            for pausedID in resumeIDs where !active.contains(pausedID) {
                try? engine.startTorrent(id: pausedID)
            }
            TorrentCache.prune(engine: engine, activeIDs: active)
            if purgeFinished, !active.contains(id), let item = try? engine.snapshot(id: id),
               item.finished {
                TorrentCache.remove(item: item, engine: engine)
            }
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
enum TorrentCache {
    private static let playedKey = "luma.torrent.playedAt"
    private static let lastPruneKey = "luma.torrent.lastPrune"

    /// 面板底部要显示「占用 x / 上限」；0 表示不限（见 `TorrentCacheSettings`）。
    static var limitBytes: Int64 { TorrentCacheSettings.limitBytes }

    static func rememberPlayed(infoHash: String) {
        var raw = playedTimes()
        raw[infoHash] = Date().timeIntervalSince1970
        UserDefaults.standard.set(raw, forKey: playedKey)
    }

    /// 删除单个任务：忘掉种子并删掉下载目录里的文件（面板的「删除」与「清理已完成」共用）。
    @discardableResult
    static func remove(item: HostTorrentItem, engine: HostTorrentEngine) -> Bool {
        // 文件可能在默认目录，也可能在设置里自定义的保存位置：两个根都试一次。
        let roots = [engine.downloadsDirectory, engine.outputFolder].compactMap { $0 }
        var removedAny = false
        for root in roots {
            let rootPath = root.standardizedFileURL.path
            let path = root.appendingPathComponent(item.name).standardizedFileURL.path
            // 只删下载目录里的东西：item.name 来自种子元数据，必须挡住越界路径。
            guard path.hasPrefix(rootPath + "/"),
                  FileManager.default.fileExists(atPath: path) else { continue }
            try? FileManager.default.removeItem(atPath: path)
            removedAny = true
        }
        try? engine.forget(id: item.id)
        var played = playedTimes()
        played.removeValue(forKey: item.infoHash)
        UserDefaults.standard.set(played, forKey: playedKey)
        return removedAny
    }

    private static func playedTimes() -> [String: Double] {
        UserDefaults.standard.dictionary(forKey: playedKey) as? [String: Double] ?? [:]
    }

    /// 清理规则：已完成、不在播放、且（闲置超过设定天数 或 总量超过上限）→ 忘掉种子并删文件。
    /// 上限 / 天数在「设置 › 资源下载」里可调，0 表示对应维度不限制。
    /// 每小时最多扫一次，避免每次关播放页都遍历下载目录。
    static func prune(engine: HostTorrentEngine, activeIDs: Set<Int>) {
        let defaults = UserDefaults.standard
        let now = Date()
        if let last = defaults.object(forKey: lastPruneKey) as? Date,
           now.timeIntervalSince(last) < 3600 { return }
        defaults.set(now, forKey: lastPruneKey)

        let limit = TorrentCacheSettings.limitBytes
        let idleLimit = TorrentCacheSettings.idleLimit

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
            guard age > idleLimit || (limit > 0 && total > limit) else { break }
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

/// 引擎持有者：播放（TorrentPlayback）与任务面板（TorrentTaskStore）共用同一个实例。
private let torrentEngineHolder = TorrentEngineHolder()

/// 面板共用入口：必要时拉起共享引擎。会阻塞（起进程、等监听），调用方负责放到后台队列。
func resolveTorrentEngine() throws -> HostTorrentEngine {
    try torrentEngineHolder.resolveEngine()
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
            Diagnostics.record("磁力加入失败：找不到 rqbit 可执行文件")
            throw HostTorrentError.engineMissing("rqbit")
        }
        let base = HostServerController.torrentStorageDirectory()
        let engine = HostTorrentEngine.shared(
            binary: binary,
            downloadDirectory: base.appendingPathComponent("Downloads", isDirectory: true),
            sessionDirectory: base.appendingPathComponent("Session", isDirectory: true),
            log: { Diagnostics.record("BT：\($0)") })
        // 设置里的保存位置：只影响之后新加的任务，已有任务留在原地。
        engine.outputFolder = TorrentDestinationSettings.ensuringFolder()
        // 主机服务停过会把它停掉：再次播放时自动拉起。
        if !engine.isRunning { try engine.start() }
        // 引擎刚起来时 rqbit 的限速是默认值：把设置里的全局限速补下发一次。
        TorrentSpeedSettings.apply(to: engine)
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