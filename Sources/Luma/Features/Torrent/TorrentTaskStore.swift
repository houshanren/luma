import AppKit
import Foundation
import LumaDomain
import LumaHostCore
import Observation

/// 磁力任务列表的状态源：磁力任务页读这一份。
///
/// 列表直接读本机 rqbit（`HostTorrentEngine`），不走 `/v1`：主机服务没开时
/// Mac 端同样能看到任务。只有页面可见时才轮询，离开页面即停，不在后台空转。
@MainActor
@Observable
final class TorrentTaskStore {
    static let shared = TorrentTaskStore()

    private(set) var items: [HostTorrentItem] = []
    /// 任务行里的「播放中」判定：引擎状态之外还要看播放器是否真的开着这个流。
    private(set) var playingIDs: Set<Int> = []

    /// 详情抽屉里的时间线：由每秒轮询的状态变化拼出来，不额外请求引擎。
    struct TorrentEvent: Identifiable, Equatable {
        let id = UUID()
        let date: Date
        let text: String
    }

    /// 每个任务最近 24 次速度采样，用来画行内的小曲线。
    private(set) var speedHistory: [Int: [Double]] = [:]
    private(set) var events: [Int: [TorrentEvent]] = [:]
    @ObservationIgnored private var lastStates: [Int: String] = [:]
    @ObservationIgnored private var lastMilestones: [Int: Int] = [:]
    @ObservationIgnored private var lastErrors: [Int: String] = [:]

    @ObservationIgnored private var polling: Task<Void, Never>?
    @ObservationIgnored private let queue = DispatchQueue(label: "luma.torrent.tasks")

    #if DEBUG
    /// 截图演示开关：TestKit 要求铺假任务时置位，轮询不再覆盖这批数据。
    @ObservationIgnored private var screenshotDemo = false

    /// 铺一批形状真实的演示任务，供 TestKit 截图评估界面密度与层级。
    /// 只写内存，不连引擎、不落盘。
    func loadScreenshotDemo() {
        guard !screenshotDemo else { return }
        screenshotDemo = true
        let json = """
        [
          {"id": 901, "infoHash": "3f9a1c2d4e5f60718293a4b5c6d7e8f901234567",
           "name": "Dune.Part.Two.2024.2160p.WEB-DL.H265.DDP5.1-UBits",
           "progressBytes": 11811160064, "totalBytes": 26456998502, "finished": false,
           "downloadSpeed": "12.4 MB/s", "peers": 42, "state": "live",
           "downloadBytesPerSecond": 13002342, "uploadSpeed": "860.0 KB/s",
           "uploadedBytes": 1288490188, "outputFolder": "/Users/Shared/Luma/Downloads",
           "files": [
             {"index": 0, "name": "Dune.Part.Two.2024.2160p.mkv", "length": 25800000000, "isVideo": true, "included": true},
             {"index": 1, "name": "Dune.Part.Two.2024.2160p.zh.srt", "length": 89000, "isVideo": false, "included": true}
           ]},
          {"id": 902, "infoHash": "9b8c7d6e5f4a3b2c1d0e9f8a7b6c5d4e3f2a1b0c",
           "name": "Planet.Earth.III.S01E02.2160p.HDR.WEB-DL.DDP5.1.Atmos",
           "progressBytes": 1610612736, "totalBytes": 21474836480, "finished": false,
           "downloadSpeed": "0 KB/s", "peers": 3, "state": "live",
           "downloadBytesPerSecond": 0, "uploadSpeed": "0 KB/s", "uploadedBytes": 0,
           "outputFolder": "/Users/Shared/Luma/Downloads",
           "files": [
             {"index": 0, "name": "Planet.Earth.III.S01E02.2160p.mkv", "length": 21474836480, "isVideo": true, "included": true}
           ]},
          {"id": 903, "infoHash": "11223344556677889900aabbccddeeff00112233",
           "name": "Oppenheimer.2023.1080p.BluRay.x264.DTS-HD.MA.5.1",
           "progressBytes": 7516192768, "totalBytes": 12884901888, "finished": false,
           "downloadSpeed": "0 KB/s", "peers": 17, "state": "paused",
           "downloadBytesPerSecond": 0, "uploadSpeed": "0 KB/s", "uploadedBytes": 214748364,
           "outputFolder": "/Users/Shared/Luma/Downloads",
           "files": [
             {"index": 0, "name": "Oppenheimer.2023.1080p.mkv", "length": 12884901888, "isVideo": true, "included": true}
           ]}
        ]
        """
        guard let data = json.data(using: .utf8),
              let demo = try? JSONDecoder().decode([HostTorrentItem].self, from: data) else { return }
        items = demo
        let now = Date()
        for (index, item) in demo.enumerated() {
            let base = item.downloadBytesPerSecond ?? 0
            speedHistory[item.id] = (0..<24).map { step in
                guard base > 0 else { return 0 }
                let wave = 0.55 + 0.45 * sin(Double(step) / 3.2 + Double(index))
                return base * max(0.15, wave)
            }
            events[item.id] = [
                TorrentEvent(date: now.addingTimeInterval(-712), text: "开始下载"),
                TorrentEvent(date: now.addingTimeInterval(-690), text: "元数据就绪：12 个文件"),
                TorrentEvent(date: now.addingTimeInterval(-436), text: "首段可播"),
                TorrentEvent(date: now.addingTimeInterval(-120), text: "已完成 25%"),
                TorrentEvent(date: now.addingTimeInterval(-38), text: "已完成 50%")
            ]
        }
    }
    #endif

    private init() {}

    // MARK: - 读数

    /// 进行中（下载 / 播放 / 连接中）的任务数。已完成但正在播放的也算。
    var activeCount: Int {
        items.filter { playingIDs.contains($0.id) || ($0.state != "paused" && !$0.finished) }.count
    }

    /// 已落盘总量：与「20 GB 上限」对比显示在页头。
    var totalBytes: Int64 {
        items.reduce(0) { $0 + max(0, $1.progressBytes) }
    }

    var limitBytes: Int64 { TorrentCache.limitBytes }

    /// 控制台读数：所有任务加起来的速度与上传量。
    var totalDownloadBytesPerSecond: Double {
        items.reduce(0) { $0 + ($1.downloadBytesPerSecond ?? 0) }
    }

    var totalUploadedBytes: Int64 {
        items.reduce(0) { $0 + ($1.uploadedBytes ?? 0) }
    }

    var downloadingItems: [HostTorrentItem] {
        items.filter { !$0.finished && $0.state != "paused" && !isError($0) }
    }

    var completedItems: [HostTorrentItem] {
        items.filter(\.finished)
    }

    var errorItems: [HostTorrentItem] {
        items.filter { !$0.finished && isError($0) }
    }

    func isError(_ item: HostTorrentItem) -> Bool {
        !(item.errorMessage ?? "").isEmpty
    }

    func events(for item: HostTorrentItem) -> [TorrentEvent] {
        events[item.id] ?? []
    }

    func speedSamples(for item: HostTorrentItem) -> [Double] {
        speedHistory[item.id] ?? []
    }

    /// 刚加入任务后立刻刷一次，不等下一秒轮询。
    func refreshNow() {
        Task { await refresh() }
    }

    /// 播放器实际开着的那一条：显示「播放中」，操作变成「暂停下载」。
    func isPlaying(_ item: HostTorrentItem) -> Bool { playingIDs.contains(item.id) }

    func statusLabel(for item: HostTorrentItem) -> String {
        if isPlaying(item) { return "播放中" }
        if item.finished { return "已完成" }
        if isError(item) { return "出错" }
        switch item.state {
        case "paused": return "已暂停"
        case "live":
            // live 但速度为 0：还在找 peer，和真正在下载分开说。
            return (item.downloadBytesPerSecond ?? 0) > 100_000 ? "下载中" : "连接中"
        default: return "连接中"
        }
    }

    // MARK: - 轮询

    /// 磁力任务页出现：rqbit 会把上次的种子列表恢复出来，这里负责把引擎拉起来，
    /// 然后每秒刷新一次（页面离开即停）。
    func activate() {
        #if DEBUG
        // 截图演示不碰真实引擎：既不拉任务，也不启停 rqbit。
        if screenshotDemo { return }
        #endif
        guard polling == nil else { return }
        queue.async {
            _ = try? resolveTorrentEngine()
            Task { @MainActor in await self.refresh() }
        }
        polling = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    func deactivate() {
        polling?.cancel()
        polling = nil
    }

    private func refresh() async {
        refreshPlaying()
        #if DEBUG
        // 截图演示：TestKit 铺好的假任务不连引擎，轮询直接跳过，避免被清空。
        if screenshotDemo { return }
        #endif
        guard HostTorrentEngine.currentlyRunning != nil else {
            if !items.isEmpty { items = [] }
            return
        }
        let listed: [HostTorrentItem] = await withCheckedContinuation { continuation in
            queue.async {
                guard let engine = HostTorrentEngine.currentlyRunning,
                      let fetched = try? engine.items() else {
                    continuation.resume(returning: [])
                    return
                }
                continuation.resume(returning: fetched)
            }
        }
        // 每秒轮询：内容没变就不发更新，避免整页 SwiftUI 重算。
        record(listed)
        if listed != items { items = listed }
        enforceDownloadLimit()
    }

    /// 每次轮询顺手记两件事：速度曲线（给行内 sparkline）与状态时间线（给详情抽屉）。
    /// 全部在内存里，不落盘、不额外请求引擎。
    private func record(_ listed: [HostTorrentItem]) {
        var alive = Set<Int>()
        for item in listed {
            alive.insert(item.id)

            var samples = speedHistory[item.id] ?? []
            samples.append(max(0, item.downloadBytesPerSecond ?? 0))
            if samples.count > 24 { samples.removeFirst(samples.count - 24) }
            if speedHistory[item.id] != samples { speedHistory[item.id] = samples }

            if lastStates[item.id] == nil {
                if item.finished {
                    appendEvent(item.id, "任务已在引擎里")
                } else if item.state == "paused" {
                    appendEvent(item.id, "任务已暂停")
                } else {
                    appendEvent(item.id, "开始下载")
                }
                lastStates[item.id] = item.finished ? "finished" : (item.state ?? "unknown")
            }

            let error = item.errorMessage ?? ""
            if !error.isEmpty, lastErrors[item.id] != error {
                appendEvent(item.id, "出错：\(error)")
                lastErrors[item.id] = error
            } else if error.isEmpty {
                lastErrors[item.id] = nil
            }

            let stateKey = item.finished ? "finished" : (item.state ?? "unknown")
            if lastStates[item.id] != stateKey {
                switch stateKey {
                case "finished":
                    appendEvent(item.id, "下载完成")
                case "paused":
                    appendEvent(item.id, "已暂停")
                case "live":
                    if lastStates[item.id] == "paused" { appendEvent(item.id, "继续下载") }
                default:
                    break
                }
                lastStates[item.id] = stateKey
            }

            guard item.totalBytes > 0 else { continue }
            let percent = Int(Double(item.progressBytes) / Double(item.totalBytes) * 100)
            let milestone = lastMilestones[item.id] ?? 0
            for step in [25, 50, 75] where percent >= step && milestone < step {
                appendEvent(item.id, "已完成 \(step)%")
                lastMilestones[item.id] = step
            }
        }

        // 任务被删掉之后，内存里的曲线与时间线一并收走。
        for id in Array(speedHistory.keys) where !alive.contains(id) { speedHistory[id] = nil }
        for id in Array(lastStates.keys) where !alive.contains(id) {
            lastStates[id] = nil
            lastErrors[id] = nil
            lastMilestones[id] = nil
            events[id] = nil
        }
    }

    private func appendEvent(_ id: Int, _ text: String) {
        var list = events[id] ?? []
        list.append(TorrentEvent(date: Date(), text: text))
        if list.count > 60 { list.removeFirst(list.count - 60) }
        events[id] = list
    }

    /// 并发下载上限（设置里可调，0 = 不限）：只约束「下载中但没在播放」的任务，
    /// 超出时暂停最新加入的那几个，正在看的片不受影响。
    private func enforceDownloadLimit() {
        let limit = TorrentPreferences.shared.maxConcurrent
        guard limit > 0 else { return }
        let downloads = items
            .filter { $0.state == "live" && !$0.finished && !playingIDs.contains($0.id) }
            .sorted { $0.id > $1.id }
        guard downloads.count > limit else { return }
        let extras = downloads.prefix(downloads.count - limit).map(\.id)
        queue.async {
            guard let engine = HostTorrentEngine.currentlyRunning else { return }
            for id in extras { try? engine.pauseTorrent(id: id) }
        }
    }

    private func refreshPlaying() {
        let playing = TorrentPlayback.shared.playingIDs
        if playing != playingIDs { playingIDs = playing }
    }

    /// 设置里换了保存位置：立刻作用到已在跑的引擎（只影响之后新加的任务）。
    func applyDestination() {
        guard let engine = HostTorrentEngine.currentlyRunning else { return }
        engine.outputFolder = TorrentDestinationSettings.ensuringFolder()
    }

    // MARK: - 页面进出

    /// 进入前停留的页面：从影院 / 电视点「下载」进来，返回时回到原页。
    @ObservationIgnored private var returnItem: SidebarItem?

    /// 顶栏「下载」：进入磁力任务页；已经在页面上时再点一次就是关闭。
    /// 带 `tab` 时表示「打开并落在这个分页」，已经在页面上就只切分页、不关闭。
    func open(in store: LibraryStore, tab: TorrentPageTab? = nil) {
        if let tab {
            UserDefaults.standard.set(tab.rawValue, forKey: "luma.torrent.pageTab")
        }
        if store.sidebarItem == .torrents {
            if tab == nil { close(in: store) }
            return
        }
        returnItem = store.sidebarItem
        store.navigate(to: .torrents)
    }

    /// 页面里的「返回」/ Esc。
    func close(in store: LibraryStore) {
        let target = returnItem ?? .library
        returnItem = nil
        store.navigate(to: target)
    }

    // MARK: - 操作

    /// 播放：仍走 `playRemoteURL`，不新增播放路径；播放页出现后由它负责恢复下载。
    func play(_ item: HostTorrentItem, in store: LibraryStore) {
        guard let file = item.primaryVideoFile else {
            store.showToast("磁力：种子元数据还没到，稍等一下")
            return
        }
        guard let engine = HostTorrentEngine.currentlyRunning else {
            store.showToast("磁力引擎未就绪")
            return
        }
        store.playRemoteURL(engine.streamURL(id: item.id, file: file.index))
    }

    func togglePause(_ item: HostTorrentItem) {
        let shouldPause = (item.state ?? "") != "paused"
        queue.async {
            guard let engine = HostTorrentEngine.currentlyRunning else { return }
            if shouldPause {
                try? engine.pauseTorrent(id: item.id)
            } else {
                try? engine.startTorrent(id: item.id)
            }
            Task { @MainActor in await self.refresh() }
        }
    }

    /// 控制台「全部暂停」：只暂停还在下载 / 连接中的任务，正在播放的那条不动。
    func pauseAll() {
        let live = items.filter {
            !$0.finished && $0.state != "paused" && !playingIDs.contains($0.id)
        }
        guard !live.isEmpty else { return }
        queue.async {
            guard let engine = HostTorrentEngine.currentlyRunning else { return }
            for item in live { try? engine.pauseTorrent(id: item.id) }
            Task { @MainActor in await self.refresh() }
        }
    }

    /// 控制台「全部继续」：只恢复暂停中的未完成任务。
    func resumeAll() {
        let paused = items.filter { !$0.finished && $0.state == "paused" }
        guard !paused.isEmpty else { return }
        queue.async {
            guard let engine = HostTorrentEngine.currentlyRunning else { return }
            for item in paused { try? engine.startTorrent(id: item.id) }
            Task { @MainActor in await self.refresh() }
        }
    }

    /// 搜索结果里的「加入任务」/「已下载」判定：按 infoHash 对齐同一个种子。
    func task(infoHash: String) -> HostTorrentItem? {
        guard infoHash.count >= 6 else { return nil }
        return items.first { $0.infoHash.caseInsensitiveCompare(infoHash) == .orderedSame }
    }

    /// 删除 / 清理前的确认：用应用内卡片，不弹系统告警。
    enum Confirmation: Identifiable, Equatable {
        case remove(id: Int, name: String)
        case clearFinished(count: Int)

        var id: String {
            switch self {
            case .remove(let id, _): return "remove-\(id)"
            case .clearFinished(let count): return "clear-\(count)"
            }
        }

        var title: String {
            switch self {
            case .remove: return "删除这个任务？"
            case .clearFinished(let count): return "清理 \(count) 个已完成任务？"
            }
        }

        var message: String {
            switch self {
            case .remove(_, let name):
                return "「\(name)」已下载的文件会一并删除，无法恢复。"
            case .clearFinished:
                return "已下载的文件会一并删除，无法恢复；正在播放的任务不会被清理。"
            }
        }
    }

    /// 等待确认的操作；非 nil 时任务页盖一层确认卡片。
    var pendingConfirmation: Confirmation?

    /// 删除：先出确认卡片，确认后才真正删文件。
    func remove(_ item: HostTorrentItem) {
        pendingConfirmation = .remove(id: item.id, name: item.name)
    }

    /// 「清理已完成」：批量删掉所有已完成、且不在播放的任务。
    func clearFinished() {
        let finished = items.filter { $0.finished && !playingIDs.contains($0.id) }
        guard !finished.isEmpty else {
            return
        }
        pendingConfirmation = .clearFinished(count: finished.count)
    }

    func cancelConfirmation() {
        pendingConfirmation = nil
    }

    func performPendingConfirmation() {
        guard let request = pendingConfirmation else { return }
        pendingConfirmation = nil
        switch request {
        case .remove(let id, _):
            queue.async {
                guard let engine = HostTorrentEngine.currentlyRunning else { return }
                if let fresh = try? engine.snapshot(id: id) {
                    TorrentCache.remove(item: fresh, engine: engine)
                } else {
                    try? engine.forget(id: id)
                }
                Task { @MainActor in await self.refresh() }
            }
        case .clearFinished:
            let finished = items.filter { $0.finished && !playingIDs.contains($0.id) }
            queue.async {
                guard let engine = HostTorrentEngine.currentlyRunning else { return }
                for item in finished {
                    TorrentCache.remove(item: item, engine: engine)
                }
                Task { @MainActor in await self.refresh() }
            }
        }
    }

    func reveal(_ item: HostTorrentItem) {
        guard let engine = HostTorrentEngine.currentlyRunning else { return }
        // 自定义保存位置之后，文件不在默认目录里：优先用任务自己记录的 output_folder。
        let root: URL
        if let folder = item.outputFolder, !folder.isEmpty {
            root = URL(fileURLWithPath: folder, isDirectory: true)
        } else {
            root = engine.downloadsDirectory
        }
        let url = root.appendingPathComponent(item.name)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func confirm(title: String, message: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: "删除")
        alert.addButton(withTitle: "取消")
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }
}