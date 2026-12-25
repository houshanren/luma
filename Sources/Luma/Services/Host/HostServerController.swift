import AppKit
import Darwin
import Foundation
import LumaDomain
import LumaHostCore
import LumaSourceKit
import Network
import Observation
import UniformTypeIdentifiers

/// 菜单栏图标的显示策略。图标只在「多端访问」开启后才有意义：
/// 关闭多端访问时不会留下任何常驻图标，也不会保留后台进程。
enum HostMenuBarIconMode: String, CaseIterable, Identifiable {
    case running
    case never

    var id: String { rawValue }

    var title: String {
        switch self {
        case .running: return "开启时显示"
        case .never: return "不显示"
        }
    }

    var detail: String {
        switch self {
        case .running: return "多端访问开启期间常驻菜单栏；关闭多端访问后图标与进程一起退出。"
        case .never: return "开启期间也不占状态区，审批改走系统通知；需要打开主窗口才能配置。"
        }
    }
}

/// 端口被别的进程占用时记住「想要的」与「实际用的」。
struct HostPortConflict: Equatable {
    let requested: UInt16
    let actual: UInt16
}

/// 菜单栏「最近事件」的一条记录。
struct HostEventItem: Identifiable, Equatable {
    let id = UUID()
    let atEpoch: Int
    let text: String
}

/// 主机 `/v1` 服务的组装与生命周期。
///
/// 默认不启动：只有当 `luma.host.server.enabled` 为真时才监听端口，
/// 避免影响现有的单机使用路径。设置页「多端访问」直接读写 `shared`。
@MainActor
@Observable
final class HostServerController {

    static let shared = HostServerController()

    static let enabledKey = "luma.host.server.enabled"
    static let portKey = "luma.host.server.port"
    static let menuBarIconKey = "luma.host.menubar.icon"

    /// 关闭时保留上一次的监听端口，客户端记住的地址就不用每次改。
    private var server: HostHTTPServer
    private var skillService: HostSkillService?
    private var assistantService: HostAssistantService?
    private var infoService: HostInfoService?
    private var libraryService: HostLibraryService?
    private var importService: HostImportService?
    private var sourceService: HostSourceService?
    /// `/v1/catalog/*`：筛选 / 榜单口径只在主机算一次，Android 与 Windows 直接取结果。
    private var catalogService: HostCatalogService?
    private var danmakuService: HostDanmakuService?
    /// BT：主机内嵌的 rqbit 进程与 /v1/torrents 路由。二进制缺失时保持为 nil。
    private var torrentEngine: HostTorrentEngine?
    private var torrentService: HostTorrentService?
    private var authService: HostAuthService?
    /// 配对设备表在服务没开时也要可读：设置页要用它显示「谁连过」。
    private let deviceStore: HostDeviceStore
    private(set) var port: UInt16 = 0
    /// 当前对外公布的局域网地址。换网后 en0 可能同时挂着旧网段的残留地址，
    /// 因此这里是「解析结果 + 随网络变化刷新」的观察值，视图与二维码都读它。
    private(set) var localAddress: String = HostServerController.lanIPv4Address() ?? "127.0.0.1"
    /// 当前屏幕上那枚配对码；过期或服务停止后清空。
    var pairingCode: HostPairingCode?
    /// 已配对设备的只读快照，供设置页直接渲染。
    var pairedDevices: [HostDeviceInfo] = []
    /// 用户主动「暂停服务」：监听停了，但配对与设备表保留。
    private(set) var isPaused = false
    /// 多端访问是否开启（与偏好同步的观察值）：关闭后不留图标、不留后台进程。
    private(set) var hostEnabled: Bool
    /// 端口冲突要显式告诉用户，不能静默换端口。
    private(set) var portConflict: HostPortConflict?
    /// 菜单栏「最近事件」：配对、拒绝、端口、唤醒，保留最近 30 条。
    private(set) var recentEvents: [HostEventItem] = []
    /// 菜单栏统计：今日请求、今日流量、瞬时上行。
    private(set) var todayRequestCount = 0
    private(set) var todayBytes: Int64 = 0
    private(set) var todayThumbnailBytes: Int64 = 0
    private(set) var todayOriginalBytes: Int64 = 0
    private(set) var rateBytesPerSecond: Double = 0
    /// 最近 24 分钟的请求数，菜单栏用它画趋势。
    private(set) var requestSamples: [Int] = Array(repeating: 0, count: 24)
    /// 菜单栏图标策略：随偏好落盘，默认仅运行时显示。
    var menuBarIconMode: HostMenuBarIconMode {
        didSet { UserDefaults.standard.set(menuBarIconMode.rawValue, forKey: Self.menuBarIconKey) }
    }
    /// 局域网广播：手机在配对页直接看到这台 Mac，不必手输地址。
    private var advertiser: HostBonjourAdvertiser?
    /// TXT 里的地址随网络切换更新，靠这个任务定时对账。
    private var advertiseTask: Task<Void, Never>?
    /// 上次广播时用的 IP：网络回调只在地址变化时重发，避免启动瞬间重复发布。
    private var lastAdvertisedIP: String?
    /// 服务运行期间禁止系统自动回收进程，也不让 App Nap 掐掉广播刷新。
    private var activityToken: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var pathMonitor: NWPathMonitor?
    /// 审批浮窗 30 秒无人处理自动拒绝；同一请求只留一个定时器。
    private var approvalDeadlines: [String: Date] = [:]
    private var approvalTasks: [String: Task<Void, Never>] = [:]
    /// 本次监听开始的时间：客户端用它在设备卡上显示「已在线多久」。
    private var startedAtEpoch = 0
    /// 统计按本地日归零。
    private var metricsDayStart = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
    private var lastSampleMinute = 0
    private var lastServedEpoch = 0.0

    init() {
        self.server = HostHTTPServer(host: "0.0.0.0", port: 0)
        self.deviceStore = HostDeviceStore(storageURL: Self.deviceStorageURL())
        self.pairedDevices = deviceStore.devices().map(\.info)
        self.hostEnabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        self.menuBarIconMode = HostMenuBarIconMode(
            rawValue: UserDefaults.standard.string(forKey: Self.menuBarIconKey) ?? ""
        ) ?? .running
        self.lastSampleMinute = Int(Date().timeIntervalSince1970 / 60)
    }

    // MARK: - 线程

    /// 路由处理器由 `HostHTTPServer` 的接收线程同步调用，而图库、设置都是 `@MainActor`。
    /// 请求线程在这里同步切到主队列，处理器内部才能直接读 Store。
    /// 已经在主线程时（本机验收、单元测试）直接执行，避免 `main.sync` 自锁。
    nonisolated private static func onMain<T>(_ body: @MainActor () -> T) -> T {
        if Thread.isMainThread { return MainActor.assumeIsolated(body) }
        return DispatchQueue.main.sync { MainActor.assumeIsolated(body) }
    }

    nonisolated private static func onMainThrowing<T>(_ body: @MainActor () throws -> T) throws -> T {
        if Thread.isMainThread { return try MainActor.assumeIsolated(body) }
        return try DispatchQueue.main.sync { try MainActor.assumeIsolated(body) }
    }

    var isRunning: Bool { port > 0 }

    /// 菜单栏图标是否出现：只在多端访问开启后按策略显示。
    var isMenuBarIconVisible: Bool {
        hostEnabled && menuBarIconMode == .running
    }

    /// 60 秒内有过带令牌请求的设备，菜单栏按它显示「在线」。
    var onlineDevices: [HostDeviceInfo] {
        let now = Int(Date().timeIntervalSince1970)
        return pairedDevices.filter { !$0.paused && now - $0.lastSeenEpoch < 60 }
    }

    /// 菜单栏状态胶囊的文案。
    var serviceStateTitle: String {
        if portConflict != nil { return "端口冲突" }
        if isRunning { return "广播中" }
        if isPaused { return "已暂停" }
        return "已关闭"
    }

    /// 当前瞬时上行；空闲超过 5 秒就归零，避免菜单栏一直挂着旧速率。
    var currentRateBytesPerSecond: Double {
        Date().timeIntervalSince1970 - lastServedEpoch > 5 ? 0 : rateBytesPerSecond
    }

    /// 客户端应填的地址：局域网 IPv4 + 当前端口。没联网时退回回环，至少本机可用。
    var connectionAddress: String {
        "http://\(localAddress):\(port)"
    }

    /// 重新解析本机地址。换网、唤醒、或界面定时刷新时调用；
    /// 值没变就不写回，避免无意义的重绘。
    func refreshLocalAddress() {
        let next = Self.lanIPv4Address() ?? "127.0.0.1"
        guard next != localAddress else { return }
        localAddress = next
    }

    /// 由 App 启动时调用；未开启开关时什么也不做。
    func startIfEnabled(store: LibraryStore) {
        guard UserDefaults.standard.bool(forKey: Self.enabledKey) else { return }
        do {
            try start(store: store)
        } catch {
            NSLog("[LumaHost] /v1 服务启动失败：\(error)")
        }
    }

    /// 设置页的开关：先落偏好再启停，失败时把开关弹回去（`isRunning` 以真实监听状态为准）。
    func setEnabled(_ enabled: Bool, store: LibraryStore) {
        UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
        hostEnabled = enabled
        isPaused = false
        if enabled {
            do {
                try start(store: store)
            } catch {
                NSLog("[LumaHost] /v1 服务启动失败：\(error)")
                stop()
            }
        } else {
            recordEvent("多端访问已关闭")
            stop()
            // 从菜单栏关掉服务时主窗口可能是关着的：没有窗口也没有图标，进程不该继续留着。
            if !hasVisibleMainWindow {
                DispatchQueue.main.async { NSApp.terminate(nil) }
            }
        }
    }

    func start(store: LibraryStore) throws {
        guard !isRunning else { return }
        isPaused = false

        let preferred = UInt16(UserDefaults.standard.integer(forKey: Self.portKey))
        server = HostHTTPServer(host: "0.0.0.0", port: preferred)
        server.onServed = { [weak self] path, status, bytes in
            Task { @MainActor in
                self?.recordServed(path: path, status: status, bytes: bytes)
            }
        }

        let installer = HostSkillSourceInstaller(catalog: store.catalogModel,
                                                 television: store.tvModel)
        let codesURL = Self.codeStorageURL()
        let skillStore = SkillCodeStore(storageURL: codesURL)

        // 签发只走发码站点；主机上的签发路由留给 `LumaHostDev` 联调。
        let service = HostSkillService(store: skillStore, allowIssue: false) { config in
            // 服务线程到这里时由 onMain 切到主队列。
            try Self.onMainThrowing { try installer.install(config) }
        }
        service.register(on: server)
        skillService = service

        // 配对与令牌：先挂鉴权，再注册配对路由；两者都比其余业务路由早。
        let auth = HostAuthService(store: deviceStore) { Host.current().localizedName ?? "Mac" }
        auth.attach(to: server)
        auth.register(on: server)
        authService = auth
        refreshDevices()

        startedAtEpoch = Int(Date().timeIntervalSince1970)
        let info = HostInfoService { [weak self, weak store] in
            // 快照要读 @MainActor 的 Store 与设置，由服务自己切到主队列。
            Self.onMain {
                Self.makeSnapshot(store: store, startedAtEpoch: self?.startedAtEpoch ?? 0)
            }
        }
        info.register(on: server)
        infoService = info

        // 图库读取：网格分页 + 缩略图字节。缩略图走已有的解码缓存，
        // 请求的边长落在固定档位上，同一张图会被多个客户端共用。
        let library = HostLibraryService(page: { [weak store] offset, limit in
            Self.hostPage(store: store, offset: offset, limit: limit)
        }, scopedPage: { [weak store] scope, month, offset, limit in
            Self.hostScopedPage(store: store, scope: scope, month: month,
                                offset: offset, limit: limit)
        }, counts: { [weak store] in
            Self.hostLibraryCounts(store: store)
        }, categories: { [weak store] in
            Self.hostCategoryCatalog(store: store)
        }, albums: { [weak store] in
            Self.hostAlbumCatalog(store: store)
        }, thumbnail: { [weak store] id, pixel in
            Self.thumbnail(store: store, id: id, pixel: pixel)
        }, detail: { [weak store] id in
            Self.detail(store: store, id: id)
        }, playback: { [weak store] id in
            Self.playbackTicket(store: store, id: id)
        }, assetFile: { [weak store] id in
            Self.assetFile(store: store, id: id)
        }, slowAssetFile: { [weak store] id in
            // 系统图库的视频没有现成文件路径：等 PhotoKit 交出素材（跑在请求线程上）。
            Self.systemVideoFile(store: store, id: id)
        })
        library.register(on: server)
        libraryService = library

        // 相册回传：手机把原图 / 原片上传上来，主机按内容哈希幂等入库。
        let imports = HostImportService { [weak store] fileURL, name, takenAt in
            Self.importUploaded(store: store, fileURL: fileURL, name: name, takenAt: takenAt)
        }
        imports.register(on: server)
        importService = imports

        // 源清单：客户端连上主机后按「主机为主、本机为辅」展示影院 / 资源 / 电视 / 网盘，
        // 并且直接用主机配好的刮削凭据。播放仍由客户端自己直连站点。
        let sources = HostSourceService(snapshot: { [weak store] in
            Self.onMain {
                Self.makeSourcesSnapshot(store: store,
                                         startedAtEpoch: self.startedAtEpoch)
            }
        }, remove: { [weak store] kind, id in
            Self.onMain {
                Self.deleteSource(store: store, kind: kind, id: id)
            }
        })
        sources.register(on: server)
        sourceService = sources

        // 内容浏览：筛选 / 频道 / 榜单都在这里算一次。
        // Swift 端也可以本地跑同一份 `CatalogBrowseEngine`，这条路由是给
        // Android / Windows 与弱网设备用的，不是必经路径。
        let catalog = HostCatalogService { [weak store] in
            Self.onMain { store?.catalogModel.sources ?? [] }
        }
        catalog.register(on: server)
        catalogService = catalog

        // 助手问答：手机上的光球把问题发上来，主机用自己的模型回答。
        // 模型与 Key 都在主机侧，手机只拿回答文本。
        let assistant = HostAssistantService(unavailableReason: { [weak store] in
            Self.onMain {
                guard let store else { return "主机侧 Store 已经释放" }
                let availability = AIAssistCenter.availability(config: store.aiConfig, assistantBusy: false)
                return availability.isReady ? nil : (availability.hint ?? "主机还没配置 AI 模型")
            }
        }, ask: { [weak store] question, context in
            let (config, key) = Self.onMain { (store?.aiConfig ?? AIConfig(), store?.aiAPIKey ?? "") }
            let text = try await AIAssistCenter.shared.complete(
                config: config,
                apiKey: key,
                system: Self.assistantSystemPrompt(context: context),
                user: question,
                maxTokens: 700,
                preferLightweight: true
            )
            return (text, "\(config.provider.rawValue) · \(config.model)")
        })
        assistant.register(on: server)
        assistantService = assistant

        // 弹幕：手机播放时来取。同目录旁挂文件优先，必要时主机代拉 B 站。
        let danmaku = HostDanmakuService { [weak store] id in
            Self.onMain { Self.assetFile(store: store, id: id)?.path }
        }
        danmaku.register(on: server)
        danmakuService = danmaku

        // BT：路由先挂上，引擎在后台起（起进程要等监听，不能卡住主线程）。
        // 内置二进制只在发布包 / 本机装了 rqbit 时存在，缺失时整块功能不可见。
        if let binary = Self.torrentExecutableURL() {
            let base = Self.torrentStorageDirectory()
            // 全机共用一个引擎：磁力播放也会拿到同一个实例，不会起第二个 rqbit 抢同一份目录。
            let engine = HostTorrentEngine.shared(binary: binary,
                                                  downloadDirectory: base.appendingPathComponent("Downloads",
                                                                                                isDirectory: true),
                                                  sessionDirectory: base.appendingPathComponent("Session",
                                                                                                isDirectory: true),
                                                  log: { message in
                Diagnostics.record("BT：\(message)")
            })
            // 与播放 / 任务面板共用同一个引擎：保存位置在这里同样生效。
            engine.outputFolder = TorrentDestinationSettings.ensuringFolder()
            let service = HostTorrentService(engine: engine, search: TorrentSearchService())
            service.register(on: server)
            torrentEngine = engine
            torrentService = service
            DispatchQueue.global(qos: .utility).async {
                do {
                    try engine.start()
                    // 引擎重启后 rqbit 会忘掉限速：把设置里的全局限速补上。
                    TorrentSpeedSettings.apply(to: engine)
                    NSLog("[LumaHost] BT 引擎已启动 127.0.0.1:\(engine.port)")
                } catch {
                    NSLog("[LumaHost] BT 引擎无法启动：\(error.localizedDescription)")
                }
            }
        }

        port = try server.start()
        if preferred > 0, port != preferred {
            portConflict = HostPortConflict(requested: preferred, actual: port)
            NSLog("[LumaHost] 请求端口 \(preferred) 不可用，改用 \(port)")
            recordEvent("端口 \(preferred) 被占用，改用 \(port)")
        } else {
            portConflict = nil
        }
        UserDefaults.standard.set(Int(port), forKey: Self.portKey)
        NSLog("[LumaHost] /v1 已监听 0.0.0.0:\(port)")

        // 手机来找这台 Mac：广播 _luma._tcp，TXT 里带上地址与端口。
        auth.onPairRequest = { [weak self] approval in
            Task { @MainActor in self?.presentPairApproval(approval) }
        }
        startAdvertising()
        activateBackgroundServing()
        recordEvent("服务已启动，端口 \(port)")
    }

    /// 停掉 BT 引擎：主机服务暂停 / App 退出时都要调用，子进程不能在后台留着。
    func stopTorrentEngine() {
        torrentEngine?.stop()
        torrentEngine = nil
        torrentService = nil
    }

    func stop() {
        advertiser?.stop()
        advertiser = nil
        advertiseTask?.cancel()
        advertiseTask = nil
        deactivateBackgroundServing()
        server.stop()
        // 引擎是子进程：主机服务停掉就一起收掉，不在后台继续占端口与带宽。
        stopTorrentEngine()
        skillService = nil
        assistantService = nil
        infoService = nil
        libraryService = nil
        importService = nil
        sourceService = nil
        danmakuService = nil
        authService = nil
        pairingCode = nil
        portConflict = nil
        HostApprovalPanel.shared.dismiss()
        for task in approvalTasks.values { task.cancel() }
        approvalTasks.removeAll()
        approvalDeadlines.removeAll()
        port = 0
    }

    /// 用户主动暂停：停监听与广播，配对、令牌、设备表全部保留。
    func pause() {
        guard isRunning else { return }
        stop()
        isPaused = true
        recordEvent("服务已暂停，配对与设备保留")
    }

    /// 从暂停恢复：沿用上次端口，失败则保持暂停并记事件。
    func resume(store: LibraryStore) {
        guard isPaused else { return }
        do {
            try start(store: store)
            recordEvent("服务已恢复")
        } catch {
            isPaused = true
            NSLog("[LumaHost] 恢复服务失败：\(error)")
            recordEvent("恢复失败：端口不可用")
        }
    }

    // MARK: - 局域网广播

    private func startAdvertising() {
        refreshLocalAddress()
        let text = advertiseTXT()
        lastAdvertisedIP = localAddress
        let advertiser = HostBonjourAdvertiser(name: Self.hostDisplayName, port: port, txt: text)
        advertiser.start()
        self.advertiser = advertiser

        // 换 Wi-Fi / 有线后 IP 会变：每 15 秒对一次账，只更新 TXT，不重新发布。
        advertiseTask?.cancel()
        advertiseTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                guard let self, let advertiser = self.advertiser else { return }
                self.refreshLocalAddress()
                advertiser.update(txt: self.advertiseTXT())
                self.lastAdvertisedIP = self.localAddress
            }
        }
    }

    /// TXT 是手机的「免输入」依据：地址、端口、身份、是否需要配对。
    private func advertiseTXT() -> [String: String] {
        var txt: [String: String] = [
            "id": deviceStore.hostID,
            "name": Self.hostDisplayName,
            "proto": "\(HostProtocolRules.version)",
            "pair": "required",
            "port": "\(port)",
        ]
        if localAddress != "127.0.0.1" { txt["ip"] = localAddress }
        return txt
    }

    static var hostDisplayName: String {
        Host.current().localizedName ?? "Mac"
    }

    // MARK: - 后台驻留与统计

    /// 服务跑起来后：禁止自动回收、监听唤醒与网络切换，保证后台仍然可连。
    private func activateBackgroundServing() {
        if activityToken == nil {
            activityToken = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiatedAllowingIdleSystemSleep,
                          .suddenTerminationDisabled,
                          .automaticTerminationDisabled],
                reason: "Luma 多端访问：局域网客户端正在使用本机图库"
            )
        }
        if wakeObserver == nil {
            wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.refreshAdvertising(force: true) }
            }
        }
        if pathMonitor == nil {
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { [weak self] path in
                guard path.status == .satisfied else { return }
                Task { @MainActor in self?.refreshAdvertising() }
            }
            monitor.start(queue: DispatchQueue(label: "luma.host.path"))
            pathMonitor = monitor
        }
    }

    private func deactivateBackgroundServing() {
        if let activityToken {
            ProcessInfo.processInfo.endActivity(activityToken)
            self.activityToken = nil
        }
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        pathMonitor?.cancel()
        pathMonitor = nil
    }

    /// 睡眠唤醒 / 换网后 IP 可能变了：只在地址变化或强制时重发广播，避免启动瞬间多播一次。
    private func refreshAdvertising(force: Bool = false) {
        guard isRunning else { return }
        refreshLocalAddress()
        let current = localAddress
        guard force || current != lastAdvertisedIP else { return }
        advertiser?.stop()
        startAdvertising()
        recordEvent(force ? "已从睡眠唤醒，重新广播" : "网络变化，已重新广播")
    }

    private func recordServed(path: String, status: Int, bytes: Int) {
        rollMetricsIfNeeded()
        todayRequestCount += 1
        todayBytes += Int64(bytes)
        if path.hasPrefix("/v1/thumb") {
            todayThumbnailBytes += Int64(bytes)
        } else if path.hasPrefix("/v1/asset") || path.hasPrefix("/v1/video") {
            todayOriginalBytes += Int64(bytes)
        }

        let now = Date().timeIntervalSince1970
        if lastServedEpoch > 0 {
            let delta = max(0.25, now - lastServedEpoch)
            let instant = Double(bytes) / delta
            rateBytesPerSecond = rateBytesPerSecond * 0.55 + instant * 0.45
        } else {
            rateBytesPerSecond = Double(bytes)
        }
        lastServedEpoch = now

        let minute = Int(now / 60)
        if minute != lastSampleMinute {
            let gap = max(1, min(24, minute - lastSampleMinute))
            requestSamples.append(contentsOf: Array(repeating: 0, count: gap))
            if requestSamples.count > 24 {
                requestSamples.removeFirst(requestSamples.count - 24)
            }
            lastSampleMinute = minute
        }
        requestSamples[requestSamples.count - 1] += 1
    }

    /// 统计按本地日归零，不做跨天持久化。
    private func rollMetricsIfNeeded() {
        let start = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
        guard start != metricsDayStart else { return }
        metricsDayStart = start
        todayRequestCount = 0
        todayBytes = 0
        todayThumbnailBytes = 0
        todayOriginalBytes = 0
        rateBytesPerSecond = 0
        requestSamples = Array(repeating: 0, count: 24)
    }

    func recordEvent(_ text: String) {
        let item = HostEventItem(atEpoch: Int(Date().timeIntervalSince1970), text: text)
        recentEvents.insert(item, at: 0)
        if recentEvents.count > 30 {
            recentEvents.removeLast(recentEvents.count - 30)
        }
    }

    // MARK: - 配对

    /// 生成一枚新配对码（旧码作废）。仅在服务已开启时可用。
    @discardableResult
    func makePairingCode() -> HostPairingCode? {
        guard let authService else { return nil }
        let code = authService.makePairingCode()
        pairingCode = code
        return code
    }

    // MARK: - 免输入配对

    /// 还在等用户确认的连接请求；菜单栏与设置页都用它。
    var pendingApprovals: [HostPairApproval] { authService?.pendingApprovals ?? [] }

    func approvePairRequest(_ id: String) {
        let name = pendingApprovals.first { $0.id == id }?.deviceName
        authService?.approvePairRequest(id: id)
        clearApproval(id)
        HostApprovalPanel.shared.dismiss(id: id)
        refreshDevices()
        if let name { recordEvent("「\(name)」已允许连接") }
        showNextApprovalIfNeeded()
    }

    func denyPairRequest(_ id: String) {
        let name = pendingApprovals.first { $0.id == id }?.deviceName
        authService?.denyPairRequest(id: id)
        clearApproval(id)
        HostApprovalPanel.shared.dismiss(id: id)
        if let name { recordEvent("「\(name)」已拒绝") }
        showNextApprovalIfNeeded()
    }

    /// 待审批请求的倒计时读数：浮窗开着时按 30 秒窗口算，否则退回请求自身有效期。
    func approvalSecondsRemaining(_ id: String) -> Int {
        let now = Date()
        if let deadline = approvalDeadlines[id] {
            return max(0, Int(deadline.timeIntervalSince(now).rounded(.up)))
        }
        guard let approval = pendingApprovals.first(where: { $0.id == id }) else { return 0 }
        return max(0, approval.expiresAtEpoch - Int(now.timeIntervalSince1970))
    }

    /// 主窗口还开着吗：关服务时没有窗口就没有任何入口，进程不该继续留着。
    private var hasVisibleMainWindow: Bool {
        NSApp.windows.contains {
            $0.isVisible && $0.styleMask.contains(.titled)
                && !($0 is NSPanel) && $0.sheetParent == nil
        }
    }

    /// 连接请求：登记事件并弹审批浮窗。
    /// 浮窗是审批的唯一入口，不再另发系统通知——两者并排出现是重复的。
    func presentPairApproval(_ approval: HostPairApproval) {
        guard isRunning else { return }
        recordEvent("「\(approval.deviceName)」请求连接，等待确认")
        scheduleExpiryCleanup(approval)
        showNextApprovalIfNeeded()
    }

    /// 到请求自身有效期时收掉待办，避免浮窗背后的请求一直挂着。
    private func scheduleExpiryCleanup(_ approval: HostPairApproval) {
        let delay = max(1, approval.expiresAtEpoch - Int(Date().timeIntervalSince1970) + 1)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self,
                  self.pendingApprovals.contains(where: { $0.id == approval.id })
            else { return }
            self.authService?.denyPairRequest(id: approval.id)
            self.clearApproval(approval.id)
            HostApprovalPanel.shared.dismiss(id: approval.id)
            self.recordEvent("「\(approval.deviceName)」请求已过期")
            self.showNextApprovalIfNeeded()
        }
    }

    /// 串行展示：当前这张卡处理完，再弹队列里的下一条；同一时间只有一张浮窗。
    private func showNextApprovalIfNeeded() {
        guard !HostApprovalPanel.shared.isShowing,
              let next = pendingApprovals.first
        else { return }
        scheduleAutoDeny(next)
        HostApprovalPanel.shared.show(approval: next,
                                      onAllow: { [weak self] in self?.approvePairRequest(next.id) },
                                      onDeny: { [weak self] in self?.denyPairRequest(next.id) })
    }

    private func scheduleAutoDeny(_ approval: HostPairApproval) {
        approvalTasks[approval.id]?.cancel()
        approvalDeadlines[approval.id] = Date().addingTimeInterval(30)
        approvalTasks[approval.id] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(30))
            guard let self, !Task.isCancelled else { return }
            guard self.pendingApprovals.contains(where: { $0.id == approval.id }) else { return }
            self.authService?.denyPairRequest(id: approval.id)
            self.clearApproval(approval.id)
            HostApprovalPanel.shared.dismiss(id: approval.id)
            self.recordEvent("「\(approval.deviceName)」30 秒未确认，已自动拒绝")
            self.showNextApprovalIfNeeded()
        }
    }

    private func clearApproval(_ id: String) {
        approvalTasks[id]?.cancel()
        approvalTasks[id] = nil
        approvalDeadlines[id] = nil
    }

    /// 撤销某台设备的令牌：对方下一次请求即收到 401。
    func revokeDevice(_ id: String) {
        authService?.revoke(deviceID: id) ?? deviceStore.revoke(id: id)
        refreshDevices()
    }

    /// 关闭 / 恢复某台设备的访问：令牌保留，关闭期间对方请求被拒绝。
    func setDevicePaused(_ id: String, _ paused: Bool) {
        authService?.setPaused(deviceID: id, paused) ?? deviceStore.setPaused(id: id, paused: paused)
        refreshDevices()
    }

    /// 重新读设备表；设置页出现与配对完成后都会调用。
    func refreshDevices() {
        pairedDevices = deviceStore.devices().map(\.info)
        // 两个界面（菜单栏 2 秒、设置页 5 秒）都靠这个方法做定时刷新：
        // 一并复核地址，换网后不需要用户重启 App 才能看到新地址。
        refreshLocalAddress()
    }

    /// 配对码落盘目录：Application Support/Luma/Host/Devices.json。
    static func deviceStorageURL() -> URL {
        let base = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("Luma", isDirectory: true)
            .appendingPathComponent("Host", isDirectory: true)
            .appendingPathComponent("Devices.json")
    }

    /// 码表落盘位置：Application Support/Luma/Host/SkillCodes.json。
    static func codeStorageURL() -> URL {
        let base = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("Luma", isDirectory: true)
            .appendingPathComponent("Host", isDirectory: true)
            .appendingPathComponent("SkillCodes.json")
    }

    /// BT 引擎的下载与续传目录：Application Support/Luma/Host/Torrents。
    nonisolated static func torrentStorageDirectory() -> URL {
        let base = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("Luma", isDirectory: true)
            .appendingPathComponent("Host", isDirectory: true)
            .appendingPathComponent("Torrents", isDirectory: true)
    }

    /// rqbit 可执行文件：优先发布包内置，其次 Homebrew；都没有就不启用 BT。
    nonisolated static func torrentExecutableURL() -> URL? {
        #if DEBUG
        // 开发期不装 Homebrew 也能测：显式给一个 rqbit 路径。
        if let override = ProcessInfo.processInfo.environment["LUMA_RQBIT_PATH"],
           FileManager.default.isExecutableFile(atPath: override) {
            return URL(fileURLWithPath: override)
        }
        #endif
        var candidates: [String] = []
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("rqbit").path {
            candidates.append(bundled)
        }
        if let runtime = Bundle.main.resourceURL?
            .appendingPathComponent("Models/Runtimes/rqbit/rqbit").path {
            candidates.append(runtime)
        }
        // 磁力引擎按需下载后放在 Application Support/Luma/Models/Runtimes 下
        // （与 ModelRegistry 的目录口径一致）。
        candidates.append(LibraryPaths.applicationRoot
            .appendingPathComponent("Models/Runtimes/rqbit/rqbit").path)
        candidates += [
            "/opt/homebrew/bin/rqbit",
            "/usr/local/bin/rqbit"
        ]
        return candidates
            .first { FileManager.default.isExecutableFile(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
    }

    // MARK: - 主机信息

    /// `/v1/info` 的数据来源。
    ///
    /// 体量取「当前图库」的读数：系统图库是按范围分页取的，所以分页时用该范围的总数，
    /// 否则用内存里已加载的有效条目数。
    private static func makeSnapshot(store: LibraryStore?, startedAtEpoch: Int) -> HostInfoSnapshot {
        let settings = AppSettings.shared
        let libraryURL = LibraryPaths.containerLibraryURL ?? LibraryPaths.root
        let rawName = libraryURL.deletingPathExtension().lastPathComponent

        let live = store?.photos.filter { $0.deletedAt == nil && !$0.isHidden } ?? []
        // 系统图库分页时 `photos` 还没铺开，统计口径要和 `/v1/query` 的窗口一致。
        let window = store?.loadedWindowPhotos ?? []
        let visible = live.isEmpty && !window.isEmpty ? window : live
        let assetCount: Int
        let videoCount: Int
        // 官方「照片」库按索引统计整库：手机端看到的分页也来自这里，两边口径一致。
        if let index = hostSystemIndex() {
            let all = index.summary(SystemQuery())
            assetCount = all.total
            videoCount = all.videos
        } else {
            if let store, store.isSystemPagedScope {
                assetCount = store.systemWindowTotal
            } else {
                assetCount = live.count
            }
            videoCount = visible.lazy.filter(\.isVideo).count
        }

        return HostInfoSnapshot(
            hostName: Host.current().localizedName ?? "Mac",
            platform: "macOS",
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0",
            libraryName: rawName.isEmpty ? "当前图库" : rawName,
            assetCount: assetCount,
            videoCount: videoCount,
            // 体量也只报开启的模块：关掉的模块不该通过计数被客户端读出来。
            catalogSourceCount: settings.moduleCatalog ? (store?.catalogModel.sources.count ?? 0) : 0,
            televisionPlaylistCount: settings.moduleTelevision ? (store?.tvModel.playlists.count ?? 0) : 0,
            features: HostFeatureFlags(library: true,
                                       cinema: settings.moduleCinema,
                                       catalog: settings.moduleCatalog,
                                       television: settings.moduleTelevision,
                                       cloud: settings.moduleCloud),
            startedAtEpoch: startedAtEpoch)
    }

    // MARK: - 助手

    /// 手机端助手看到的系统提示：这台 Mac 是「拾光主机」，回答只做建议，不假装已经改了什么东西。
    private static func assistantSystemPrompt(context: String) -> String {
        let scene: String
        switch context {
        case "library": scene = "对方正在看图库页（本机照片与主机镜像合并）"
        case "tv": scene = "对方正在看电视页（直播与回看）"
        case "cinema": scene = "对方正在看影院页（网盘与在线影院）"
        case "resource": scene = "对方正在看资源页（多站点聚合搜索）"
        case "me": scene = "对方正在看「我的」页（连接、缓存、外观）"
        default: scene = "对方在手机端"
        }
        return """
        你是「拾光」的助手，跑在这台 Mac 主机上，通过局域网回答 iPhone 上的提问。
        \(scene)。
        要求：
        1. 用简体中文，口语、简短，最多 4 句；
        2. 只给建议与解释，不要声称已经删除、创建或修改了任何内容；
        3. 涉及批量写操作时，明确说「需要你在手机上确认后才会执行」；
        4. 不知道就说不知道，不要编造照片数量、文件名或频道。
        """
    }

    // MARK: - 源清单

    /// 客户端删源：真的删主机自己配置的那一份（并写回本地库），不是只在客户端隐藏。
    /// 返回 false 表示主机上本来就没有这条，客户端按幂等处理。
    private static func deleteSource(store: LibraryStore?, kind: HostSourceKind, id: UUID) -> Bool {
        guard let store else { return false }
        switch kind {
        case .television:
            guard store.tvModel.playlists.contains(where: { $0.id == id }) else { return false }
            store.tvModel.removePlaylist(id)
            return true
        case .cinema, .catalog:
            guard store.catalogModel.sources.contains(where: { $0.id == id }) else { return false }
            store.catalogModel.remove(id)
            return true
        }
    }

    /// 主机上已经配好的源：影院 / 资源 / 电视 / 网盘，外加刮削凭据。
    /// 分类骨架与节目单不在这里下发，客户端自己按需拉。
    ///
    /// 模块开关在这里是硬边界：设置里关掉的模块，数据根本不下发，
    /// 而不是先发给客户端再让它自己隐藏——否则源地址、账号与凭据已经泄漏出去了。
    /// 每次请求都现读设置，所以主机上开关一关，客户端下一次同步就取不到。
    private static func makeSourcesSnapshot(store: LibraryStore?,
                                            startedAtEpoch: Int) -> HostSourcesResponse {
        let all = store?.catalogModel.sources ?? []
        func stripped(_ source: CatalogSource) -> CatalogSource {
            var copy = source
            copy.categories = []
            return copy
        }
        let cinema = all.filter { $0.domain == .networkCinema }.map(stripped)
        let catalog = all.filter { $0.domain == .networkResource }.map(stripped)
        let television = store?.tvModel.playlists ?? []
        let cloud = (store?.cloudModel.mounts ?? []).map { mount in
            HostCloudSource(id: mount.id,
                            kind: mount.kind.rawValue,
                            name: mount.name,
                            baseURL: mount.baseURL,
                            username: mount.username,
                            password: CloudCredentials.password(for: mount.id),
                            trustSelfSigned: mount.trustSelfSigned,
                            lastPath: mount.lastPath)
        }
        let scraper = HostScraperConfig(tmdbAPIKey: CinemaKeychain.value(for: .tmdbAPIKey),
                                        doubanCookie: CinemaKeychain.value(for: .doubanCookie))
        return HostSourcesResponse(cinema: cinema,
                                   catalog: catalog,
                                   television: television,
                                   cloud: cloud,
                                   scraper: scraper,
                                   generatedAtEpoch: startedAtEpoch)
            .gated(cinema: AppModules.isEnabled(AppModule.cinema),
                   catalog: AppModules.isEnabled(AppModule.catalog),
                   television: AppModules.isEnabled(AppModule.television),
                   cloud: AppModules.isEnabled(AppModule.cloud),
                   local: AppModules.isEnabled(AppModule.local))
    }

    // MARK: - 图库读取

    /// 网格里能看到的条目：排除已删除与隐藏，与 `/v1/info` 的体量口径一致。
    private static func livePhotos(store: LibraryStore?) -> [PhotoItem] {
        store?.photos.filter { $0.deletedAt == nil && !$0.isHidden } ?? []
    }

    private static func page(store: LibraryStore?, offset: Int, limit: Int) -> HostAssetPage {
        let live = livePhotos(store: store)
        // 系统图库是分页窗口：`photos` 可能还没铺开，先用「当前已加载的窗口」兜底，
        // 否则手机端会看到「已连接但图库是空的」。
        let window = store?.loadedWindowPhotos ?? []
        let usingWindow = live.isEmpty && !window.isEmpty
        let pool = usingWindow ? window : live
        // 窗口兜底时总数按窗口算，避免客户端一直翻到空页。
        let total = usingWindow
            ? pool.count
            : (store.map { $0.isSystemPagedScope ? $0.systemWindowTotal : pool.count } ?? 0)
        guard offset < pool.count else { return HostAssetPage(items: [], total: total) }

        let end = min(pool.count, offset + limit)
        let items = pool[offset..<end].map(summary(of:))
        return HostAssetPage(items: items, total: total)
    }

    /// 手机看到的分页入口。
    ///
    /// 当前图库是官方「照片」库时，直接按系统索引翻整库：手机看到的是这台 Mac 的完整图库，
    /// 而不是 Mac 界面此刻停在哪一屏，也不依赖界面是否已经打开过图库。
    /// 其它图库仍按本地条目翻页。
    private static func hostPage(store: LibraryStore?, offset: Int, limit: Int) -> HostAssetPage {
        guard let store else { return HostAssetPage(items: [], total: 0) }
        if let index = hostSystemIndex() {
            let query = SystemQuery()
            let photos = index.page(query, offset: offset, limit: limit)
            return HostAssetPage(items: photos.map(summary(of:)),
                                 total: index.summary(query).total)
        }
        return Self.onMain { page(store: store, offset: offset, limit: limit) }
    }

    // MARK: - 侧栏分类（scope）

    /// 与 Mac 侧栏一一对应的分类键：媒体形态沿用 `SystemQueryScope.rawKey`，
    /// 更多项目沿用系统范围，本地存储用 `wechat:<source>` / `wechatMonth:<yyyy-MM>`。
    private static let localMediaScopes: [String: MediaTypeKey] = [
        "videos": .videos,
        "selfies": .selfies,
        "livePhotos": .livePhotos,
        "portraits": .portraits,
        "longExposures": .longExposure,
        "panoramas": .panoramas,
        "timelapses": .timelapse,
        "slowMotion": .slowMotion,
        "cinematics": .cinematic,
        "spatial": .spatial,
        "bursts": .bursts,
        "screenshots": .screenshots,
        "screenRecordings": .screenRecordings,
        "animated": .animated,
        "raws": .raws
    ]

    private static func hostScopedPage(store: LibraryStore?, scope: String?, month: String?,
                                       offset: Int, limit: Int) -> HostAssetPage {
        guard let store else { return HostAssetPage(items: [], total: 0) }

        // 本地存储（微信）：只从已扫描的媒体里按路径归类，和 Mac 侧栏同一套规则。
        if let scope, scope.hasPrefix("wechat") {
            return Self.onMain {
                page(items: wechatPhotos(store: store, scope: scope, month: month),
                     offset: offset, limit: limit)
            }
        }

        // 场景 / 包含文字依赖识别结果，索引里没有，只能走 Store 的已分析数据。
        // 值得重看 / 重复项目 / 地图在官方图库里仍走索引分页（与 `/v1/query` 同一口径），
        // 本地图库才退回 Store 的内存计算。
        if let scope, usesStoreForScope(scope) {
            let matched: HostAssetPage? = Self.onMain {
                guard let item = sidebarItem(for: scope, store: store) else { return nil }
                return page(items: store.photos(for: item), offset: offset, limit: limit)
            }
            if let matched { return matched }
        }

        // 官方「照片」库：分类直接交给系统索引。本机影子库（`store.photos`）对官方库
        // 只是旁挂记录，手机端不应该按它翻页——首页也走索引，和后面的分页口径一致。
        if let index = hostSystemIndex() {
            var query = SystemQuery(scope: systemScope(for: scope))
            if scope == "recentlyViewed" {
                query.viewedCutoff = Date().addingTimeInterval(-7 * 86400)
            }
            if scope == "recentlySaved" {
                query.savedCutoff = Date().addingTimeInterval(-7 * 86400)
            }
            let photos = index.page(query, offset: offset, limit: limit)
            return HostAssetPage(items: photos.map(summary(of:)),
                                 total: index.summary(query).total)
        }

        return Self.onMain {
            page(items: localScopePhotos(store: store, scope: scope),
                 offset: offset, limit: limit)
        }
    }

    /// 该 scope 是否只能从 Store 的内存 / 已分析数据取。
    /// 识别类（场景 / 包含文字）索引里没有；没有系统索引时全部退回 Store。
    private static func usesStoreForScope(_ scope: String) -> Bool {
        scope.hasPrefix("scene:") || scope == "ocr" || hostSystemIndex() == nil
    }

    /// 场景与「更多项目」里那些依赖分析结果的分类：Mac 侧栏怎么取，主机就怎么给。
    /// 返回 nil 表示这个 scope 不归这里管，继续走下面的媒体形态 / 系统索引分支。
    private static func sidebarItem(for scope: String, store: LibraryStore) -> SidebarItem? {
        // 有系统索引时，识别结果按系统库那份取；影子库的本地分析不算数。
        let system = store.isSystemScope || hostSystemIndex() != nil
        switch scope {
        case "revisit": return system ? .systemRevisit : .revisit
        case "duplicates": return system ? .systemDuplicates : .duplicates
        case "ocr": return system ? .systemOcrTexts : .ocrTexts
        case "map": return system ? .systemMap : .map
        default:
            // 拾光本地图库的相簿 / 文件夹（系统图的 id 在索引分支已经处理）。
            if scope.hasPrefix("album-"), let id = UUID(uuidString: String(scope.dropFirst("album-".count))) {
                return .album(id)
            }
            if scope.hasPrefix("folder-"), let id = UUID(uuidString: String(scope.dropFirst("folder-".count))) {
                return .folder(id)
            }
            guard scope.hasPrefix("scene:") else { return nil }
            let id = String(scope.dropFirst("scene:".count))
            guard SceneCatalog.category(id: id) != nil else { return nil }
            return system ? .systemScene(id) : .scene(id)
        }
    }

    private static func systemScope(for key: String?) -> SystemQueryScope {
        guard let key else { return .all }
        // 相簿 / 文件夹：id 形如 `systemAlbum-123`，直接换成系统索引的相簿范围。
        if key.hasPrefix("systemAlbum-"), let id = Int64(key.dropFirst("systemAlbum-".count)) {
            return .album(id)
        }
        if key.hasPrefix("systemFolder-"), let id = Int64(key.dropFirst("systemFolder-".count)) {
            return .folder(id)
        }
        if let media = localMediaScopes[key] {
            switch media {
            case .videos: return .videos
            case .selfies: return .selfies
            case .livePhotos: return .livePhotos
            case .portraits: return .portraits
            case .longExposure: return .longExposures
            case .panoramas: return .panoramas
            case .timelapse: return .timelapses
            case .slowMotion: return .slowMotion
            case .cinematic: return .cinematics
            case .spatial: return .spatial
            case .bursts: return .bursts
            case .screenshots: return .screenshots
            case .screenRecordings: return .screenRecordings
            case .animated: return .animated
            case .raws: return .raws
            }
        }
        switch key {
        case "favorites": return .favorites
        case "hidden": return .hidden
        case "trash": return .trash
        case "edited": return .edited
        case "recentlyViewed": return .recentlyViewed
        case "recentlySaved": return .recentlySaved
        case "imports": return .imports
        case "duplicates": return .duplicates
        case "revisit": return .revisit
        case "withLocation", "map": return .withLocation
        default: return .all
        }
    }

    /// 非官方图库（拾光自己的库）在内存里过滤；口径与 Mac 侧栏一致。
    private static func localScopePhotos(store: LibraryStore, scope: String?) -> [PhotoItem] {
        let all = store.photos
        let live = all.filter { $0.deletedAt == nil && !$0.isHidden }
        guard let scope, scope != "all" else { return live }
        if let media = localMediaScopes[scope] {
            return live.filter { media.matches($0) }
        }
        switch scope {
        case "favorites":
            return live.filter(\.isFavorite)
        case "hidden":
            return all.filter(\.isHidden)
        case "trash":
            return all.filter { $0.deletedAt != nil }
        case "edited":
            return live.filter { $0.hasEdits || $0.editedAt != nil }
        case "recentlyViewed":
            let cutoff = Date().addingTimeInterval(-7 * 86400)
            return live.filter { ($0.viewedAt ?? .distantPast) > cutoff }
        case "recentlySaved":
            let cutoff = Date().addingTimeInterval(-7 * 86400)
            return live.filter { $0.addedAt > cutoff }
        case "imports":
            return live.filter(\.isDeviceImport)
        case "withLocation":
            return live.filter(\.hasLocation)
        default:
            return live
        }
    }

    private static func wechatPhotos(store: LibraryStore, scope: String, month: String?) -> [PhotoItem] {
        let photos = store.cloudModel.scanPhotos
        if scope == "wechatMonth", let month {
            return WeChatLocalCatalog.apply(photos, filter: .month(month))
        }
        if scope == "wechatAll" {
            return WeChatLocalCatalog.apply(photos, filter: nil)
        }
        let raw = scope.hasPrefix("wechat:") ? String(scope.dropFirst("wechat:".count)) : ""
        if let source = WeChatLocalSource(rawValue: raw) {
            return WeChatLocalCatalog.apply(photos, filter: .source(source))
        }
        return WeChatLocalCatalog.apply(photos, filter: nil)
    }

    private static func page(items: [PhotoItem], offset: Int, limit: Int) -> HostAssetPage {
        guard offset < items.count else { return HostAssetPage(items: [], total: items.count) }
        let end = min(items.count, offset + limit)
        return HostAssetPage(items: items[offset..<end].map(summary(of:)), total: items.count)
    }

    /// 某个 scope 的条目数：和 `hostScopedPage` 走同一条分支，保证「侧栏显示多少、
    /// 点进去就是多少」，不会出现有数却翻到空页。
    private static func hostScopeTotal(store: LibraryStore?, scope: String) -> Int {
        guard let store else { return 0 }
        if scope.hasPrefix("wechat") {
            return Self.onMain { wechatPhotos(store: store, scope: scope, month: nil).count }
        }
        if usesStoreForScope(scope) {
            return Self.onMain {
                if let item = sidebarItem(for: scope, store: store) {
                    return store.photos(for: item).count
                }
                return localScopePhotos(store: store, scope: scope).count
            }
        }
        guard let index = hostSystemIndex() else { return 0 }
        var query = SystemQuery(scope: systemScope(for: scope))
        if scope == "recentlyViewed" {
            query.viewedCutoff = Date().addingTimeInterval(-7 * 86400)
        }
        if scope == "recentlySaved" {
            query.savedCutoff = Date().addingTimeInterval(-7 * 86400)
        }
        return index.summary(query).total
    }

    private static func hostLibraryCounts(store: LibraryStore?) -> HostLibraryCounts {
        let wechat = WeChatLocalCatalog.summary(for: store?.cloudModel.scanPhotos ?? [])
        var counts: [String: Int] = [:]
        counts["all"] = hostScopeTotal(store: store, scope: "all")
        for key in localMediaScopes.keys {
            counts[key] = hostScopeTotal(store: store, scope: key)
        }
        for key in ["favorites", "hidden", "trash", "edited", "recentlyViewed",
                    "recentlySaved", "imports", "withLocation",
                    "revisit", "duplicates", "map", "ocr"] {
            counts[key] = hostScopeTotal(store: store, scope: key)
        }
        for category in SceneCatalog.categories {
            counts["scene:\(category.id)"] = hostScopeTotal(store: store, scope: "scene:\(category.id)")
        }
        counts["wechatAll"] = hostScopeTotal(store: store, scope: "wechatAll")
        for source in WeChatLocalSource.allCases {
            counts["wechat:\(source.rawValue)"] = hostScopeTotal(store: store, scope: "wechat:\(source.rawValue)")
        }
        return HostLibraryCounts(
            counts: counts,
            wechatMonths: wechat.months.map { HostMonthCount(month: $0.month, count: $0.count) }
        )
    }

    /// 主机相簿 / 文件夹目录：数量与封面对齐 Mac 相簿页，`id` 同时是分页 scope。
    /// 官方图库读系统索引里的相簿表；拾光本地库读自己的 `albums` / `folders`。
    private static func hostAlbumCatalog(store: LibraryStore?) -> HostAlbumCatalog {
        guard let store else { return HostAlbumCatalog(nodes: []) }
        return Self.onMain {
            var nodes: [HostAlbumNode] = []
            if let index = hostSystemIndex() {
                let counts = index.albumAssetCounts()
                for folder in store.systemFolders {
                    let assetIDs = index.folderAssetIDs(folder.id)
                    nodes.append(HostAlbumNode(id: "systemFolder-\(folder.id)",
                                               name: folder.name,
                                               count: assetIDs.count,
                                               coverID: assetIDs.first?.uuidString,
                                               parentID: folder.parent.map { "systemFolder-\($0)" },
                                               isFolder: true))
                }
                for album in store.systemAlbums {
                    let count = counts[album.id] ?? album.assetIDs.count
                    let cover = index.albumAssetIDs(album.id).first?.uuidString
                    nodes.append(HostAlbumNode(id: "systemAlbum-\(album.id)",
                                               name: album.name,
                                               count: count,
                                               coverID: cover,
                                               parentID: album.parentFolder.map { "systemFolder-\($0)" },
                                               isFolder: false))
                }
            } else {
                for folder in store.folders {
                    let albumIDs = Set(store.albums.filter { $0.folderID == folder.id }.map(\.id))
                    let photos = store.albums.filter { albumIDs.contains($0.id) }.flatMap(\.photoIDs)
                    nodes.append(HostAlbumNode(id: "folder-\(folder.id.uuidString)",
                                               name: folder.name,
                                               count: Set(photos).count,
                                               coverID: photos.first?.uuidString,
                                               parentID: folder.parentID.map { "folder-\($0.uuidString)" },
                                               isFolder: true))
                }
                for album in store.albums {
                    nodes.append(HostAlbumNode(id: "album-\(album.id.uuidString)",
                                               name: album.name,
                                               count: album.photoIDs.count,
                                               coverID: (album.coverPhotoID ?? album.photoIDs.first)?.uuidString,
                                               parentID: album.folderID.map { "folder-\($0.uuidString)" },
                                               isFolder: false))
                }
            }
            return HostAlbumCatalog(nodes: nodes)
        }
    }

    /// 侧栏分类目录：分组、顺序、标题、图标、计数全部由主机决定。
    /// 计数为 0 的条目不下发（工具页这类没有计数的条目 `count == nil`，始终下发），
    /// 客户端只做渲染，不再各自维护一份分类清单。
    private static func hostCategoryCatalog(store: LibraryStore?) -> HostCategoryCatalog {
        let counts = hostLibraryCounts(store: store).counts

        func item(_ id: String, _ title: String, _ icon: String,
                  scope: String? = nil, count: Int?) -> HostCategoryItem? {
            if let count, count <= 0 { return nil }
            return HostCategoryItem(id: id, title: title, icon: icon, scope: scope, count: count)
        }

        var groups: [HostCategoryGroup] = []

        // 相簿数量：官方图库数系统相簿，本地图库数自己的。
        let albumCount = Self.onMain { () -> Int in
            guard let store else { return 0 }
            return hostSystemIndex() != nil ? store.systemAlbums.count : store.albums.count
        }

        // 图库：根入口，空库也保留，否则用户没有落点。相簿数量拿不到时就不带数字，但入口不消失。
        let libraryItems: [HostCategoryItem?] = [
            HostCategoryItem(id: "allPhotos", title: "所有照片",
                             icon: "photo.on.rectangle.angled",
                             scope: "all", count: counts["all"] ?? 0),
            HostCategoryItem(id: "albums", title: "相簿", icon: "rectangle.stack",
                             scope: nil, count: albumCount > 0 ? albumCount : nil)
        ]
        groups.append(HostCategoryGroup(id: "library", title: "图库",
                                        items: libraryItems.compactMap { $0 }))

        groups.append(HostCategoryGroup(id: "media", title: "媒体类型", items: [
            item("videos", "视频", "film", scope: "videos", count: counts["videos"]),
            item("portraits", "人像", "person.crop.rectangle", scope: "portraits", count: counts["portraits"]),
            item("screenshots", "截屏", "camera.viewfinder", scope: "screenshots", count: counts["screenshots"])
        ].compactMap { $0 }))

        groups.append(HostCategoryGroup(id: "more", title: "更多项目", items: [
            item("favorites", "个人收藏", "heart.fill", scope: "favorites", count: counts["favorites"]),
            item("collections", "精选集", "square.stack.3d.up", scope: nil, count: nil),
            item("revisit", "值得重看", "clock.arrow.circlepath", scope: "revisit", count: counts["revisit"]),
            item("duplicates", "重复项目", "square.on.square", scope: "duplicates", count: counts["duplicates"]),
            item("ocr", "包含文字", "text.viewfinder", scope: "ocr", count: counts["ocr"]),
            item("edited", "最近编辑", "wand.and.stars", scope: "edited", count: counts["edited"]),
            item("recentViewed", "最近查看", "eye", scope: "recentlyViewed", count: counts["recentlyViewed"]),
            item("recentSaved", "最近保存", "square.and.arrow.down", scope: "recentlySaved", count: counts["recentlySaved"]),
            item("recent", "最近删除", "trash", scope: nil, count: nil),
            item("imports", "导入项目", "square.and.arrow.down.on.square", scope: "imports", count: counts["imports"]),
            item("hidden", "已隐藏", "eye.slash", scope: "hidden", count: counts["hidden"]),
            item("health", "图库体检", "stethoscope", scope: nil, count: nil),
            item("memories", "回忆", "sparkles.rectangle.stack", scope: nil, count: nil),
            item("librarySettings", "图库设置", "gearshape", scope: nil, count: nil)
        ].compactMap { $0 }))

        groups.append(HostCategoryGroup(id: "smart", title: "智能分类", items: [
            item("people", "人物", "person.2", scope: nil, count: nil),
            item("places", "地点", "mappin.and.ellipse", scope: nil, count: nil),
            item("scenes", "场景", "leaf", scope: nil, count: nil),
            item("keywords", "关键词", "number", scope: nil, count: nil)
        ].compactMap { $0 }))

        groups.append(HostCategoryGroup(id: "local", title: "本地存储", items: [
            item("wechatAll", "微信图片", "message", scope: "wechatAll", count: counts["wechatAll"]),
            item("wechatChatImages", "聊天图片", "photo.on.rectangle",
                 scope: "wechat:chatImages", count: counts["wechat:chatImages"]),
            item("wechatChatVideos", "聊天视频", "video",
                 scope: "wechat:chatVideos", count: counts["wechat:chatVideos"]),
            item("wechatMoments", "朋友圈", "circle.dashed.inset.filled",
                 scope: "wechat:moments", count: counts["wechat:moments"]),
            item("wechatFavorites", "微信收藏", "bookmark",
                 scope: "wechat:favorites", count: counts["wechat:favorites"]),
            item("wechatThumbs", "聊天缩略图", "rectangle.on.rectangle",
                 scope: "wechat:cacheThumbs", count: counts["wechat:cacheThumbs"]),
            item("wechatCovers", "视频封面", "photo",
                 scope: "wechat:videoCovers", count: counts["wechat:videoCovers"])
        ].compactMap { $0 }))

        // 场景目录：只给识别出内容的类，客户端不再自己过滤共享词表。
        let scenes = SceneCatalog.categories.compactMap { category -> HostCategoryItem? in
            item("scene:\(category.id)", category.title, category.icon,
                 scope: "scene:\(category.id)", count: counts["scene:\(category.id)"])
        }

        return HostCategoryCatalog(groups: groups.filter { !$0.items.isEmpty }, scenes: scenes)
    }

    /// 主机自己的系统图库索引：与 Mac 界面是否加载过图库无关，第一次用的时候现开。
    /// 只对官方「照片」库（有 Photos.sqlite）生效，其它图库返回 nil。
    private static let hostIndexLock = NSLock()
    private static var hostIndexCache: (path: String, index: SystemIndex)?

    private static func hostSystemIndex() -> SystemIndex? {
        guard let url = LibraryPaths.containerLibraryURL,
              LibraryPaths.isNativeLibrary(url) else { return nil }
        let path = url.standardizedFileURL.path
        hostIndexLock.lock()
        defer { hostIndexLock.unlock() }
        if let cached = hostIndexCache, cached.path == path { return cached.index }
        hostIndexCache = nil
        // 只为手机翻页与取图服务，不建全文搜索索引。
        guard let index = SystemIndex.openDirect(libraryURL: url, withSearchIndex: false) else { return nil }
        hostIndexCache = (path, index)
        return index
    }

    private static func summary(of photo: PhotoItem) -> HostAssetSummary {
        let wechat = photo.cloudPath.flatMap { WeChatLocalCatalog.classify(path: $0) }
        return HostAssetSummary(id: photo.id.uuidString,
                                name: photo.title ?? photo.originalName,
                                capturedAtEpoch: Int(photo.capturedAt.timeIntervalSince1970),
                                width: photo.pixelWidth,
                                height: photo.pixelHeight,
                                isVideo: photo.isVideo,
                                durationMs: Int((photo.duration ?? 0) * 1000),
                                isFavorite: photo.isFavorite,
                                mediaKind: photo.kind.rawValue,
                                isScreenshot: MediaTypeKey.screenshots.matches(photo),
                                isEdited: photo.hasEdits || photo.editedAt != nil,
                                isHidden: photo.isHidden,
                                addedAtEpoch: Int(photo.addedAt.timeIntervalSince1970),
                                source: photo.source?.rawValue,
                                wechatSource: wechat?.source.rawValue,
                                wechatMonth: wechat?.month)
    }

    /// 缩略图：先走本地 derivative / 现场解码；取不到时交给系统「照片」（iCloud 未下载、
    /// 共享相簿、没有封面帧的视频都靠它兜底）。
    private static func thumbnail(store: LibraryStore?, id: String, pixel: Int) -> Data? {
        guard let photo = photo(store: store, id: id) else { return nil }
        if let image = ImageLoader.gridThumbnail(for: photo, maxPixel: CGFloat(pixel)) {
            return jpegData(from: image)
        }
        guard photo.isSystem, PhotoKitThumbnailProvider.shared.isAvailable else { return nil }
        return photoKitThumbnail(for: photo, pixel: pixel)
    }

    /// 同步等 PhotoKit 交图：调用发生在 HTTP 请求线程，不占主线程。
    private static func photoKitThumbnail(for photo: PhotoItem, pixel: Int) -> Data? {
        final class Box: @unchecked Sendable { var image: NSImage? }
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        Task.detached(priority: .userInitiated) {
            box.image = await PhotoKitThumbnailProvider.shared.thumbnail(for: photo, maxPixel: pixel)
            done.signal()
        }
        guard done.wait(timeout: .now() + 15) == .success, let image = box.image else { return nil }
        return jpegData(from: image)
    }

    private static func photo(store: LibraryStore?, id: String) -> PhotoItem? {
        guard let store, let uuid = UUID(uuidString: id) else { return nil }
        // 系统图库先查主机自己的索引：不必等这一张出现在 Mac 当前的窗口里。
        if let item = hostSystemIndex()?.photo(id: uuid) { return item }
        return Self.onMain { store.photo(id: uuid) }
    }

    /// `/v1/asset/detail`：只给展示字段，不含任何主机路径。
    private static func detail(store: LibraryStore?, id: String) -> HostAssetDetail? {
        guard let photo = photo(store: store, id: id) else { return nil }
        return HostAssetDetail(id: photo.id.uuidString,
                               name: photo.title ?? photo.originalName,
                               capturedAtEpoch: Int(photo.capturedAt.timeIntervalSince1970),
                               addedAtEpoch: Int(photo.addedAt.timeIntervalSince1970),
                               width: photo.pixelWidth,
                               height: photo.pixelHeight,
                               fileSize: photo.fileSize,
                               isVideo: photo.isVideo,
                               durationMs: Int((photo.duration ?? 0) * 1000),
                               isFavorite: photo.isFavorite,
                               rating: photo.rating ?? 0,
                               cameraMake: photo.make,
                               cameraModel: photo.model,
                               lens: photo.lens,
                               placeName: placeName(for: photo),
                               keywords: photo.keywords ?? [])
    }

    /// `/v1/playback`：票据只给相对地址，客户端自己拼主机前缀。
    private static func playbackTicket(store: LibraryStore?, id: String) -> HostPlaybackTicket? {
        guard let photo = photo(store: store, id: id) else { return nil }
        let path = photo.isVideo ? HostProtocolRules.videoPath : HostProtocolRules.assetPath
        // 系统「照片」里的视频要等 PhotoKit 交出素材：换票据时就先热一下，
        // 播放器随后发 Range 请求时通常已经是本地文件，不会卡在首帧上。
        if photo.isVideo {
            let source = LibraryPaths.sourceURL(for: photo)
            if !FileManager.default.fileExists(atPath: source.path) {
                HostSystemVideoFile.prefetch(id: photo.id)
            }
        }
        let expires = Date().addingTimeInterval(TimeInterval(HostProtocolRules.playbackTicketTTLSeconds))
        return HostPlaybackTicket(assetID: photo.id.uuidString,
                                  url: "\(path)?id=\(photo.id.uuidString)",
                                  contentType: contentType(for: LibraryPaths.sourceURL(for: photo)),
                                  expiresAtEpoch: Int(expires.timeIntervalSince1970),
                                  supportsRange: true,
                                  isTranscoded: false)
    }

    /// `/v1/asset` 与 `/v1/video`：可读的本地原片（编辑版优先、库外媒体直接引用）。
    private static func assetFile(store: LibraryStore?, id: String) -> HostAssetFile? {
        guard let photo = photo(store: store, id: id) else { return nil }
        let url = LibraryPaths.sourceURL(for: photo)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return HostAssetFile(path: url.path, contentType: contentType(for: url))
    }

    /// 系统图库视频：文件不在库目录里，向 PhotoKit 要一份能读的原片。
    /// 只有 `/v1/video` 走到这里，仍在请求线程上同步等，主线程不受影响。
    private static func systemVideoFile(store: LibraryStore?, id: String) -> HostAssetFile? {
        guard let photo = Self.onMain({ photo(store: store, id: id) }), photo.isVideo else { return nil }
        guard let url = HostSystemVideoFile.fileURL(for: photo.id) else { return nil }
        return HostAssetFile(path: url.path, contentType: contentType(for: url))
    }

    private static func placeName(for photo: PhotoItem) -> String? {
        let parts = [photo.placeCountry, photo.placeProvince, photo.placeCity,
                     photo.placeDistrict, photo.placePOI]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: " · ")
    }

    private static func contentType(for url: URL) -> String {
        if let type = UTType(filenameExtension: url.pathExtension.lowercased()),
           let mime = type.preferredMIMEType {
            return mime
        }
        return "application/octet-stream"
    }

    private static func jpegData(from image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff)
        else { return nil }
        return bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.82])
    }

    // MARK: - 相册回传

    /// `/v1/imports` 的入库：与手动导入走同一条管线（复制、解析 EXIF、生成缩略图）。
    /// 先按 SHA-256 查重：主机上已有同一内容时直接返回旧条目，不产生副本，
    /// 手机端据此把本地资产标记为「已回传」。
    nonisolated private static func importUploaded(store: LibraryStore?,
                                                   fileURL: URL,
                                                   name: String?,
                                                   takenAt: Int?) -> HostImportResult? {
        guard let store else { return nil }
        let isVideo = VideoFormats.isVideo(fileURL)
        let hashes = PhotoHasher.hashes(for: fileURL, includePerceptual: !isVideo)
        let existing = Self.onMain { store.metadataStore?.contentHashes() ?? [:] }

        if let hash = hashes.sha256, let id = existing[hash] {
            let title = Self.onMain {
                store.photo(id: id).map { $0.title ?? $0.originalName } ?? (name ?? "已存在的照片")
            }
            return HostImportResult(assetID: id.uuidString,
                                    duplicate: true,
                                    title: title,
                                    total: Self.onMain { livePhotos(store: store).count })
        }

        // 系统「照片」图库作为当前图库时，必须走 PhotoKit 新增资产，不能直接写 originals。
        if Self.onMain({ store.isNativeContainer }) {
            Self.onMain { store.runImport(entries: [(fileURL, [])], options: ImportOptions()) }
            // 异步入库：按哈希等它落库，最多 15 秒；等不到就先告诉手机「已接收」。
            for _ in 0..<75 {
                Thread.sleep(forTimeInterval: 0.2)
                if let hash = hashes.sha256,
                   let id = Self.onMain({ store.metadataStore?.contentHashes()[hash] }) {
                    return HostImportResult(assetID: id.uuidString,
                                            duplicate: false,
                                            title: name ?? "已接收",
                                            total: Self.onMain { livePhotos(store: store).count })
                }
            }
            return HostImportResult(assetID: "",
                                    duplicate: false,
                                    title: name ?? "已接收",
                                    total: Self.onMain { livePhotos(store: store).count })
        }

        guard var item = try? ImportService.importFile(fileURL) else { return nil }
        item.contentHash = hashes.sha256
        item.perceptualHash = hashes.perceptualHash
        item.isDeviceImport = true
        if let name, !name.isEmpty { item.originalName = name }
        // 没有 EXIF 拍摄时间时（临时文件创建时间就是此刻），用手机给的拍摄时间兜底。
        if let takenAt, takenAt > 0, abs(item.capturedAt.timeIntervalSinceNow) < 300 {
            item.capturedAt = Date(timeIntervalSince1970: TimeInterval(takenAt))
        }
        Self.onMain {
            store.photos.append(item)
            store.persistImported([item])
            store.save()
        }
        return HostImportResult(assetID: item.id.uuidString,
                                duplicate: false,
                                title: item.displayTitle,
                                total: Self.onMain { livePhotos(store: store).count })
    }

    // MARK: - 局域网地址

    /// 取一个能用的局域网 IPv4：优先 Wi-Fi / 以太网，过滤回环与链路本地。
    ///
    /// 换网后 en0 上可能同时挂着旧网段的残留地址（DHCP 续租、手动配置的副地址），
    /// `getifaddrs` 的返回顺序不保证是新的那条——直接取第一条就会把客户端指到已经不通的网段。
    /// 因此先问路由表「当前出口地址」，它与默认网关同源；取不到再按接口名兜底。
    static func lanIPv4Address() -> String? {
        var candidates: [(name: String, ip: String)] = []
        var head: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&head) == 0, let first = head {
            defer { freeifaddrs(head) }
            for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
                let interface = pointer.pointee
                guard let address = interface.ifa_addr,
                      address.pointee.sa_family == UInt8(AF_INET) else { continue }

                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                guard getnameinfo(address,
                                  socklen_t(address.pointee.sa_len),
                                  &host, socklen_t(host.count),
                                  nil, 0, NI_NUMERICHOST) == 0 else { continue }
                let text = String(cString: host)
                guard !text.isEmpty, text != "0.0.0.0",
                      !text.hasPrefix("127."), !text.hasPrefix("169.254.") else { continue }
                candidates.append((String(cString: interface.ifa_name), text))
            }
        }

        if let primary = primaryIPv4Address(),
           let match = candidates.first(where: { $0.ip == primary }),
           match.name.hasPrefix("en") {
            return match.ip
        }
        if let en0 = candidates.first(where: { $0.name == "en0" }) { return en0.ip }
        if let en = candidates.first(where: { $0.name.hasPrefix("en") }) { return en.ip }
        return candidates.first?.ip
    }

    /// 路由表认为的当前出口地址：对一个 TEST-NET 地址 connect 一个 UDP socket。
    /// 不发包、不联网，只是让系统按当前路由表选出源地址；VPN 抢了默认路由时会落到 utun，
    /// 调用方命中不到 en* 就自动退回按接口名挑。
    private static func primaryIPv4Address() -> String? {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        var target = sockaddr_in()
        target.sin_family = sa_family_t(AF_INET)
        target.sin_port = in_port_t(443).bigEndian
        guard inet_pton(AF_INET, "192.0.2.1", &target.sin_addr) == 1 else { return nil }
        let connected = withUnsafePointer(to: &target) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard connected == 0 else { return nil }

        var local = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let resolved = withUnsafeMutablePointer(to: &local) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &length)
            }
        }
        guard resolved == 0 else { return nil }

        var buffer = [CChar](repeating: 0, count: 16)
        guard inet_ntop(AF_INET, &local.sin_addr, &buffer, socklen_t(buffer.count)) != nil else { return nil }
        return String(cString: buffer)
    }
}