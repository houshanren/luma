#if os(iOS)
import Darwin
import Foundation
import Observation
import LumaDomain
import LumaRemoteClient

// MARK: - 回传队列

/// 本机相册 → 主机的回传队列。
///
/// - 只传原图 / 原片：读数走 `PHAssetResource`，编辑副本不参与；
/// - 主机按 SHA-256 内容哈希幂等入库，重复回传只返回已有条目，不会产生副本；
/// - 本机留一份账本（`localIdentifier → 主机资产 id`），图库合并显示时据此去重。
@MainActor
@Observable
package final class MobileUploadQueue {

    package static let shared = MobileUploadQueue()

    package enum Phase: Equatable {
        case queued
        case uploading
        case done
        case duplicate
        case failed(String)

        package var isFinished: Bool { self == .done || self == .duplicate }
    }

    package struct Item: Identifiable, Equatable {
        package let asset: MobileLocalAsset
        package var phase: Phase = .queued
        package var id: String { asset.id }
    }

    /// 当前扫描到的本机资产（含上传中的状态）。
    package private(set) var items: [Item] = []
    /// 已回传 / 主机上已存在的本机资产 id。
    package private(set) var syncedIDs: Set<String> = []
    package private(set) var isScanning = false
    package private(set) var isRunning = false
    package private(set) var currentName = ""
    package private(set) var completed = 0
    package private(set) var total = 0
    package private(set) var lastMessage: String?

    /// 本机账本：`localIdentifier → 主机资产 id`；系统图库模式入库异步时为空串。
    private var ledger: [String: String] = [:]
    private var task: Task<Void, Never>?

    private static let ledgerKey = "luma.upload.ledger.v1"

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.ledgerKey),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            ledger = decoded
        }
        syncedIDs = Set(ledger.keys)
    }

    // MARK: - 派生读数

    package var pendingItems: [Item] { items.filter { !$0.phase.isFinished } }
    package var pendingAssets: [MobileLocalAsset] { pendingItems.map(\.asset) }
    package var pendingCount: Int { pendingItems.count }
    package var syncedCount: Int { ledger.count }
    package var progress: Double { total > 0 ? Double(completed) / Double(total) : 0 }

    /// 图库合并显示用：本机资产 → 主机条目 id（可能为空串，表示已上传但主机异步入库）。
    package func hostID(forLocalID id: String) -> String? { ledger[id] }

    // MARK: - 扫描

    /// 扫一遍本机相册，只留下还没回传的。
    package func scan() {
        guard !isScanning else { return }
        let local = MobileLocalLibrary.shared
        guard local.access.canRead else {
            items = []
            return
        }
        isScanning = true
        defer { isScanning = false }
        let all = local.allAssetSnapshots()
        items = all
            .filter { !syncedIDs.contains($0.id) }
            .map { Item(asset: $0) }
    }

    /// 打开 App / 回到图库时自动续传：尊重「自动回传」「仅 Wi-Fi」两个开关。
    package func autoStart(model: MobileHostModel) async {
        guard !isRunning, model.isOnline, model.client != nil else { return }
        let defaults = UserDefaults.standard
        let auto = defaults.object(forKey: SettingsKeys.mobileAutoUpload) as? Bool ?? true
        guard auto else { return }
        let wifiOnly = defaults.object(forKey: SettingsKeys.mobileWiFiOnly) as? Bool ?? true
        if wifiOnly, !Self.isOnWiFi { return }
        scan()
        let pending = pendingAssets
        guard !pending.isEmpty else { return }
        start(assets: pending, model: model)
    }

    // MARK: - 上传

    package func start(assets: [MobileLocalAsset], model: MobileHostModel) {
        guard !isRunning, !assets.isEmpty else { return }
        guard let client = model.client else {
            lastMessage = "还没连接主机，先在图库顶部连接 Mac。"
            return
        }
        isRunning = true
        total = assets.count
        completed = 0
        currentName = ""
        lastMessage = nil
        for asset in assets { setPhase(.queued, for: asset.id) }

        task = Task { @MainActor [weak self] in
            guard let self else { return }
            var uploaded = 0
            var duplicated = 0
            var failed = 0
            for asset in assets {
                if Task.isCancelled { break }
                self.currentName = asset.name
                self.setPhase(.uploading, for: asset.id)
                guard let export = await MobileLocalLibrary.shared.exportOriginal(for: asset) else {
                    self.setPhase(.failed("读不到原片"), for: asset.id)
                    failed += 1
                    self.completed += 1
                    continue
                }
                do {
                    let result = try await client.importFile(
                        at: export.url,
                        name: export.filename,
                        takenAtEpoch: Int(asset.capturedAt.timeIntervalSince1970)
                    )
                    try? FileManager.default.removeItem(at: export.url)
                    self.record(asset: asset, hostID: result.assetID)
                    self.setPhase(result.duplicate ? .duplicate : .done, for: asset.id)
                    if result.duplicate { duplicated += 1 } else { uploaded += 1 }
                } catch {
                    try? FileManager.default.removeItem(at: export.url)
                    self.setPhase(.failed(Self.shortMessage(error)), for: asset.id)
                    failed += 1
                }
                self.completed += 1
            }
            let cancelled = Task.isCancelled
            self.isRunning = false
            self.currentName = ""
            self.task = nil
            if cancelled {
                self.lastMessage = "已停止回传，已完成 \(self.completed) 项"
            } else {
                self.lastMessage = "回传完成：新增 \(uploaded) 张"
                    + (duplicated > 0 ? "，已存在 \(duplicated) 张" : "")
                    + (failed > 0 ? "，失败 \(failed) 张" : "")
                // 回传完拉一次主机：新条目与缩略图立刻出现在图库里。
                await model.refresh()
            }
        }
    }

    package func cancel() {
        task?.cancel()
    }

    // MARK: - 私有

    private func record(asset: MobileLocalAsset, hostID: String) {
        ledger[asset.id] = hostID
        syncedIDs.insert(asset.id)
        if let data = try? JSONEncoder().encode(ledger) {
            UserDefaults.standard.set(data, forKey: Self.ledgerKey)
        }
    }

    private func setPhase(_ phase: Phase, for id: String) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].phase = phase
    }

    private static func shortMessage(_ error: Error) -> String {
        if let hostError = error as? HostClientError, case .transport = hostError {
            return "网络中断"
        }
        if let hostError = error as? HostClientError, case .unauthorized = hostError {
            return "令牌失效"
        }
        return "上传失败"
    }

    /// 当前是否在 Wi-Fi 上：iOS 的 Wi-Fi 接口固定是 en0，蜂窝是 pdp_ip0。
    package static var isOnWiFi: Bool {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return false }
        defer { freeifaddrs(head) }
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let address = pointer.pointee.ifa_addr,
                  address.pointee.sa_family == UInt8(AF_INET) else { continue }
            if String(cString: pointer.pointee.ifa_name) == "en0" { return true }
        }
        return false
    }
}
#endif
