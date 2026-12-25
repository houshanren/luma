#if os(iOS)
import Foundation
import Observation
import LumaDomain
import LumaRemoteClient

#if canImport(UIKit)
import UIKit
#endif

/// 本机在主机设备表里显示的名字。
///
/// iOS 16 起 `UIDevice.current.name` 不再返回用户在「设置 › 通用 › 关于本机」里起的名字
/// （那需要专门的 entitlement），真机上只会得到「iPhone」。所以允许在「我的 › 设备状态」
/// 里自己起一个，记在本机偏好里，配对时随请求发给主机。
public enum MobileDeviceName {
    public static let storageKey = "luma.device.name"

    public static var current: String {
        let custom = UserDefaults.standard.string(forKey: storageKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let custom, !custom.isEmpty { return custom }
        #if canImport(UIKit)
        let system = UIDevice.current.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return system.isEmpty ? "iPhone" : system
        #else
        return "iPhone"
        #endif
    }
}

/// 客户端状态机：配对 → 读信息 → 翻页 → 取缩略图。
///
/// 只保存「当前主机」一份状态：同一时刻只连一台主机，换主机等于重新配对。
@MainActor
@Observable
public final class MobileHostModel {

    public enum Stage: Equatable {
        case unpaired
        case pairing
        case ready
        case failed(String)
    }

    public private(set) var stage: Stage = .unpaired
    public private(set) var host: PairedHost?
    public private(set) var info: HostInfoResponse?
    public private(set) var assets: [HostAssetSummary] = []
    public private(set) var thumbnails: [String: UIImage] = [:]
    public private(set) var total = 0
    /// 当前列表来自磁盘快照（断网或主机暂时不可达），界面据此标注「离线缓存」。
    public private(set) var isOfflineSnapshot = false
    /// 主机这次是否真的连上了：只有拿到主机信息 / 图库才算。
    /// `stage == .ready` 只是「配对信息还在」，断网时同样是 ready，不能当在线用。
    public private(set) var isOnline = false
    /// 主机上配置好的源：影院 / 资源 / 电视 / 网盘与刮削凭据。
    /// 主机在线时手机按它为主展示，离线就退回本机源。
    package private(set) var hostSources: HostSourcesResponse?
    /// 免输入配对进行中：界面拿它在手机上显示与 Mac 相同的验证码。
    public private(set) var pairingPrompt: PairingPrompt?

    /// 与当前主机的协议兼容情况。没连上主机时按兼容处理——离线不该弹升级提示。
    public var hostCompatibility: HostCompatibility.Status {
        info?.compatibility ?? .compatible
    }

    /// 主机是否开放了某个能力。没拿到主机信息时一律不隐瞒入口，等连上再收。
    public func hostEnables(_ capability: HostCapability) -> Bool {
        info?.hostEnables(capability) ?? true
    }

    /// 一次性提示：断链、兜底之类的事只弹一次，根视图收到后转成 toast。
    public private(set) var notice: HostNotice?

    public struct HostNotice: Identifiable, Equatable {
        public let id = UUID()
        public var text: String
    }

    /// 等待用户在 Mac 上确认的那一次配对。
    public struct PairingPrompt: Equatable {
        public var hostName: String
        public var deviceName: String
        public var verifyCode: String
        public var expiresAtEpoch: Int

        public func remainingSeconds(now: Date = Date()) -> Int {
            max(0, expiresAtEpoch - Int(now.timeIntervalSince1970))
        }
    }

    private let devicePrefix: String
    private let deviceKind: HostDeviceKind
    private let pageSize: Int
    private var token: String?
    /// 后台补缩略图的任务：不参与加载态，换页时取消上一批。
    private var thumbnailTask: Task<Void, Never>?
    /// 正在向主机要数据。界面用它区分「还在读」和「真的没有」：
    /// 主机慢半拍时先给骨架，而不是立刻显示空状态。
    public private(set) var isLoading = false
    /// 正在轮询的配对任务：取消时连轮询一起停。
    private var pairingTask: Task<Void, Never>?
    /// 上次成功拉到主机源清单的时间：进资源页 / 回前台按它做节流。
    @ObservationIgnored private var lastSourcesSyncAt = Date.distantPast
    /// 上次成功读到图库的时间：切回页签时按它决定要不要悄悄重读。
    @ObservationIgnored private var lastSyncedAt = Date.distantPast

    public init(devicePrefix: String, deviceKind: HostDeviceKind, pageSize: Int = 60) {
        self.devicePrefix = devicePrefix
        self.deviceKind = deviceKind
        self.pageSize = pageSize
        Self.active = self
    }

    /// 当前 App 唯一的主机状态机：源清单删除要回调它把主机那份真正删掉。
    package static weak var active: MobileHostModel?

    public var deviceID: String { PairingStore.deviceID(prefix: devicePrefix) }

    public var client: HostClient? {
        guard let host else { return nil }
        return HostClient(endpoint: host.endpoint, deviceID: deviceID, token: token)
    }

    public var statusText: String {
        switch stage {
        case .unpaired: return "还没有配对主机"
        case .pairing: return "正在连接…"
        case .failed(let message): return HostErrorMapper.text(message)
        case .ready:
            let state = isOnline ? "已连接" : "离线缓存"
            guard let info else { return "已配对 · \(state)" }
            return "\(info.hostName) · \(info.libraryName) · \(info.assetCount) 项 · \(state)"
        }
    }

    /// 给界面用的一枚状态词：离线时绝不显示「已连接」。
    public var connectionLabel: String {
        if isOnline { return "在线" }
        if host != nil { return "离线" }
        return "未连接"
    }

    // MARK: - 生命周期

    public func restore() {
        host = PairingStore.loadHost()
        token = PairingStore.loadToken()
        // 先按「还没连上」起步：只有真正拿到主机信息才点亮在线。
        isOnline = false
        guard host != nil, token != nil else {
            stage = .unpaired
            autoPairForSmokeTest()
            return
        }
        stage = .ready
        isLoading = true
        Task {
            // 先把上次的条目与缩略图端上来，界面立刻有内容；再去主机要最新一版。
            // 冷启动不把「离线」标出来，避免联网成功时横幅闪一下。
            defer { isLoading = false }
            _ = await restoreSnapshot(markingOffline: false)
            guard let client else { return }
            await load(client: client, allowRediscovery: true)
        }
    }

    private func publish(_ text: String) {
        notice = HostNotice(text: text)
    }

    /// 联调钩子：`make smoke-ios` 通过模拟器环境变量注入地址与配对码，免去手工点击。
    /// 只在 Debug 构建里生效，正式包不会走这条路径。
    private func autoPairForSmokeTest() {
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        guard let address = environment["LUMA_DEV_PAIR_ADDRESS"],
              let code = environment["LUMA_DEV_PAIR_CODE"]
        else { return }
        Task { await pair(address: address, code: code, deviceName: "iOS 模拟器") }
        #endif
    }

    // MARK: - 配对

    public func pair(address: String, code: String, deviceName: String) async {
        guard let endpoint = HostEndpoint.parse(address) else {
            stage = .failed("地址格式不对，示例：192.168.1.20:8790")
            return
        }
        guard code.count == 6, code.allSatisfy({ $0.isNumber }) else {
            stage = .failed("配对码是 6 位数字，在主机设置里生成")
            return
        }

        stage = .pairing
        do {
            let response = try await HostClient.pair(endpoint: endpoint,
                                                     code: code,
                                                     deviceID: deviceID,
                                                     deviceName: deviceName,
                                                     kind: deviceKind)
            let paired = PairedHost(endpoint: endpoint,
                                    hostID: response.hostID,
                                    hostName: response.hostName,
                                    kind: deviceKind.rawValue)
            PairingStore.saveHost(paired)
            PairingStore.saveToken(response.token)
            host = paired
            token = response.token
            stage = .ready
            await refresh()
        } catch {
            stage = .failed(error.localizedDescription)
        }
    }

    // MARK: - 免输入配对（附近的主机）

    /// 选中局域网里发现的一台主机：发请求 → Mac 弹确认 → 轮询拿令牌。
    ///
    /// 手机上只显示一个与 Mac 相同的 6 位验证码，用来核对「点允许的是我」；
    /// 用户不需要输入任何东西。
    public func pairWithApproval(host discovered: DiscoveredHost, deviceName: String) async {
        stage = .pairing
        let clientToken = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        do {
            let pending = try await HostClient.requestPair(endpoint: discovered.endpoint,
                                                           deviceID: deviceID,
                                                           deviceName: deviceName,
                                                           kind: deviceKind,
                                                           clientToken: clientToken)
            pairingPrompt = PairingPrompt(hostName: pending.hostName,
                                          deviceName: deviceName,
                                          verifyCode: pending.verifyCode,
                                          expiresAtEpoch: pending.expiresAtEpoch)

            let deadline = Date().addingTimeInterval(TimeInterval(max(20, pending.expiresAtEpoch - Int(Date().timeIntervalSince1970))))
            while Date() < deadline {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { break }
                let status = try await HostClient.pairStatus(endpoint: discovered.endpoint,
                                                             requestID: pending.requestID,
                                                             clientToken: clientToken)
                switch status.state {
                case .pending:
                    continue
                case .approved:
                    guard let pair = status.pair else {
                        throw HostClientError.status(500, "主机没有返回令牌")
                    }
                    finishPairing(pair: pair, endpoint: discovered.endpoint)
                    pairingPrompt = nil
                    return
                case .denied:
                    pairingPrompt = nil
                    stage = .failed("已拒绝这次连接")
                    return
                case .expired:
                    pairingPrompt = nil
                    stage = .failed("确认超时，请在 Mac 上点「允许」后重试")
                    return
                case .unknown:
                    pairingPrompt = nil
                    stage = .failed("请求已失效，请重新连接")
                    return
                }
            }
            pairingPrompt = nil
            if Task.isCancelled { return }
            if case .ready = stage { return }
            stage = .failed("等待 Mac 确认超时")
        } catch {
            pairingPrompt = nil
            if Task.isCancelled { return }
            stage = .failed(error.localizedDescription)
        }
    }

    /// 界面入口：切到后台任务，界面随时可以取消。
    public func startPairing(host: DiscoveredHost, deviceName: String) {
        pairingTask?.cancel()
        pairingTask = Task { [weak self] in
            await self?.pairWithApproval(host: host, deviceName: deviceName)
        }
    }

    /// 用户放弃等待：手机这边立刻退出等待，Mac 上的那条请求会自然过期。
    public func cancelPairing() {
        pairingTask?.cancel()
        pairingTask = nil
        pairingPrompt = nil
        if case .pairing = stage { stage = .unpaired }
    }

    private func finishPairing(pair: HostPairResponse, endpoint: HostEndpoint) {
        let paired = PairedHost(endpoint: endpoint,
                                hostID: pair.hostID,
                                hostName: pair.hostName,
                                kind: deviceKind.rawValue)
        PairingStore.saveHost(paired)
        PairingStore.saveToken(pair.token)
        host = paired
        token = pair.token
        stage = .ready
        Task { await refresh() }
    }

    public func unpair() {
        PairingStore.clear()
        thumbnailTask?.cancel()
        thumbnailTask = nil
        host = nil
        token = nil
        info = nil
        assets = []
        thumbnails = [:]
        total = 0
        isOfflineSnapshot = false
        isOnline = false
        stage = .unpaired
        hostSources = nil
        MobileSourceStore.shared.applyHostSnapshot(nil)
    }

    // MARK: - 读取

    public func refresh() async {
        guard let client, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        await load(client: client, allowRediscovery: true)
    }

    /// 只刷新源清单：进资源页、App 回到前台时调用，不动图库条目与缩略图。
    /// 15 秒内重复调用直接跳过，切页签或来回切前后台不会连发请求。
    public func refreshSources() async {
        guard let client else { return }
        guard Date().timeIntervalSince(lastSourcesSyncAt) > 15 else { return }
        await syncHostSources(client: client)
    }

    /// 切回图库 / 影院时的轻刷新：主机在线、且距上次成功同步超过 `interval` 才真的重读。
    /// 不弹骨架、不打扰，只是把 Mac 上新加的内容悄悄补进来。
    public func refreshIfStale(_ interval: TimeInterval = 45) async {
        guard client != nil, isOnline, !isLoading else { return }
        guard Date().timeIntervalSince(lastSyncedAt) > interval else { return }
        await refresh()
    }

    /// 首屏读取。连不上时先按主机身份重新发现（Mac 换了 IP 也能自己接上），
    /// 再退到本机快照。
    private func load(client: HostClient, allowRediscovery: Bool) async {
        do {
            let fresh = try await client.info()
            info = fresh
            // 版本对不上时继续按现有格式读（多数情况还能用），但要明确告诉用户该升哪一端。
            if let message = HostCompatibility.message(fresh.compatibility) {
                publish(message)
            }
            let page = try await client.query(offset: 0, limit: pageSize)
            assets = page.items
            total = page.total
            stage = .ready
            isOfflineSnapshot = false
            isOnline = true
            lastSyncedAt = Date()
            await syncHostSources(client: client)
            if let host {
                MobileHostCache.store(MobileHostSnapshot(info: info,
                                                         assets: page.items,
                                                         total: page.total,
                                                         savedAt: Date()),
                                      hostID: host.hostID,
                                      pageSize: pageSize)
            }

            // 缩略图不挡首屏：网络不稳时一张图能等到超时，
            // 等齐了再结束加载态，页面就会一直停在骨架上，看着像卡死。
            startThumbnails(page.items, client: client)
        } catch let error as HostClientError {
            if case .unauthorized = error {
                // 令牌失效：保留配对记录（换签名 / 主机重启都可能出现一次 401），
                // 清掉的话用户下次进来又得从头扫一次码；这里只提示重新配对。
                isOnline = false
                stage = .failed("令牌失效 · 请在「我的 › 主机」重新配对")
                publish("令牌失效 · 请重新配对主机")
            } else if allowRediscovery, await rediscoverEndpoint(), let fresh = self.client {
                await load(client: fresh, allowRediscovery: false)
            } else if await restoreSnapshot() {
                publish("连不上主机 · 已切到本机缓存")
                return
            } else {
                isOnline = false
                stage = .failed(error.localizedDescription)
                publish("连不上主机 · \(error.localizedDescription)")
            }
        } catch {
            if await restoreSnapshot() {
                publish("网络断了 · 已切到本机缓存")
                return
            }
            isOnline = false
            stage = .failed(error.localizedDescription)
            publish("网络断了 · \(error.localizedDescription)")
        }
    }

    /// 同步主机的源清单：主机为主、本机为辅。
    /// 顺手采纳主机的刮削凭据与网盘挂载，主机的配置在手机上直接能用。
    private func syncHostSources(client: HostClient) async {
        guard let snapshot = try? await client.sources() else { return }
        lastSourcesSyncAt = Date()
        hostSources = snapshot
        MobileSourceStore.shared.applyHostSnapshot(snapshot)
        MobileScrapeConfig.adoptHostConfig(snapshot.scraper)
        MobileCloudStore.shared.applyHostMounts(snapshot.cloud)
    }

    /// 删除主机上的一条源：真调主机接口删掉，再把本机缓存的快照裁掉，列表立即更新。
    /// 失败（离线 / 旧版主机）就抛出去，界面降级为「本机隐藏」并如实说明没有同步。
    package func deleteHostSource(kind: HostSourceKind, id: UUID) async throws {
        guard let client else { throw HostClientError.transport("主机不在线") }
        _ = try await client.deleteSource(kind: kind, id: id)
        guard var snapshot = hostSources else { return }
        switch kind {
        case .cinema: snapshot.cinema.removeAll { $0.id == id }
        case .catalog: snapshot.catalog.removeAll { $0.id == id }
        case .television: snapshot.television.removeAll { $0.id == id }
        }
        hostSources = snapshot
        MobileSourceStore.shared.applyHostSnapshot(snapshot)
    }

    /// 主机换了 IP 的常见场景：按 hostID 在局域网里重新找，找到就更新地址再读一次。
    private func rediscoverEndpoint() async -> Bool {
        guard let host else { return false }
        let discovery = HostDiscovery.shared
        discovery.start()
        defer { discovery.stop() }
        for _ in 0..<6 {
            if let found = discovery.host(id: host.hostID) {
                var updated = host
                updated.endpoint = found.endpoint
                updated.hostName = found.name
                PairingStore.saveHost(updated)
                self.host = updated
                return true
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
        return false
    }

    /// 再翻一页：大库滚动到底部时调用。
    public func loadMore() async {
        guard let client, !isLoading, assets.count < total else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let page = try await client.query(offset: assets.count, limit: pageSize)
            let known = Set(assets.map(\.id))
            assets.append(contentsOf: page.items.filter { !known.contains($0.id) })
            startThumbnails(page.items, client: client)
        } catch {
            // 翻页失败不清空已有内容；离线快照下继续用已缓存的部分。
            if !isOfflineSnapshot {
                publish("加载更多失败 · 先看看已经加载的")
            } else {
                publish("网还没回来 · 仍是本机缓存")
            }
        }
    }

    /// 列表拉不到时的兜底：上次的条目、总数与缩略图都在本机，网格照常能看。
    private func restoreSnapshot(markingOffline: Bool = true) async -> Bool {
        guard let host,
              let snapshot = await MobileHostCache.load(hostID: host.hostID, pageSize: pageSize),
              !snapshot.assets.isEmpty else { return false }
        info = snapshot.info
        assets = snapshot.assets
        total = snapshot.total
        stage = .ready
        isOfflineSnapshot = markingOffline
        isOnline = false
        if markingOffline {
            // 主机失联：源清单退回本机自己配置的那份。
            hostSources = nil
            MobileSourceStore.shared.applyHostSnapshot(nil)
        }
        for asset in snapshot.assets where thumbnails[asset.id] == nil {
            await loadThumbnailFromDisk(asset)
        }
        return true
    }

    /// 主机缩略图边长：3 列网格在 3x 屏上一格约 390px，取 480 才不发虚。
    private nonisolated static let thumbPixel = 480

    private func loadThumbnailFromDisk(_ asset: HostAssetSummary) async {
        let key = "\(host?.hostID ?? "unknown")|\(asset.id)|\(Self.thumbPixel)"
        guard let data = await MobileCache.read(.thumbnails, key: key),
              let image = UIImage(data: data) else { return }
        thumbnails[asset.id] = image
    }

    /// 缩略图批量铺开：6 张并发，一页 60 张不用排一分钟队才慢慢出图。
    /// 先读磁盘再走网络，磁盘命中时重开 App 也能立刻看到照片。
    /// 缩略图放到后台慢慢补：新一页来了先取消上一批，避免切页时白白排队。
    private func startThumbnails(_ list: [HostAssetSummary], client: HostClient) {
        thumbnailTask?.cancel()
        thumbnailTask = Task { @MainActor [weak self] in
            await self?.loadThumbnails(list, client: client)
        }
    }

    private func loadThumbnails(_ list: [HostAssetSummary], client: HostClient) async {
        let hostID = host?.hostID ?? "unknown"
        let pending = list.filter { thumbnails[$0.id] == nil }
        guard !pending.isEmpty else { return }
        // 最多 6 路并发：再多就会和播放抢带宽；解码放到子任务里，主线程只收结果。
        await withTaskGroup(of: (String, UIImage?).self) { group in
            var iterator = pending.makeIterator()
            for _ in 0..<min(6, pending.count) {
                guard let asset = iterator.next() else { break }
                group.addTask { (asset.id, await Self.thumbnailImage(asset, hostID: hostID, client: client)) }
            }
            for await (id, image) in group {
                guard !Task.isCancelled else { return }
                if let image {
                    thumbnails[id] = image
                }
                if let asset = iterator.next() {
                    group.addTask { (asset.id, await Self.thumbnailImage(asset, hostID: hostID, client: client)) }
                }
            }
        }
    }

    private nonisolated static func thumbnailImage(_ asset: HostAssetSummary,
                                                   hostID: String,
                                                   client: HostClient) async -> UIImage? {
        let key = "\(hostID)|\(asset.id)|\(thumbPixel)"
        if let data = await MobileCache.read(.thumbnails, key: key) {
            return UIImage(data: data)
        }
        guard let data = try? await client.thumbnail(id: asset.id, pixel: thumbPixel) else { return nil }
        await MobileCache.write(.thumbnails, key: key, data: data)
        return UIImage(data: data)
    }
}
#endif
