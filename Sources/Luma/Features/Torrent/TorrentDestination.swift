import Foundation
import LumaHostCore
import LumaSourceKit
import Observation

/// 新种子的保存位置。
enum TorrentDestinationMode: String, CaseIterable, Identifiable {
    case center
    case library
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .center: return "下载中心"
        case .library: return "图库磁盘"
        case .custom: return "自定义文件夹"
        }
    }

    var symbol: String {
        switch self {
        case .center: return "arrow.down.circle"
        case .library: return "photo.on.rectangle.angled"
        case .custom: return "folder"
        }
    }

    var caption: String {
        switch self {
        case .center: return "默认位置 · 参与自动清理"
        case .library: return "随图库走 · 换库后新下载跟着新库"
        case .custom: return "任意磁盘 · 不参与自动清理"
        }
    }
}

/// 保存位置与「完成后上传」的持久化读数。
///
/// 与 `TorrentCacheSettings` 一样只读写 `UserDefaults`：引擎在后台队列起进程 / 加种子时
/// 也要读它，不能依赖主线程上的 Observable 对象。
enum TorrentDestinationSettings {
    static let modeKey = "luma.torrent.destination.mode"
    static let customPathKey = "luma.torrent.destination.customPath"
    static let cloudEnabledKey = "luma.torrent.deliver.cloudEnabled"
    static let cloudMountKey = "luma.torrent.deliver.mountID"
    static let cloudPathKey = "luma.torrent.deliver.remotePath"
    static let deliveredKey = "luma.torrent.deliver.done"

    static var mode: TorrentDestinationMode {
        TorrentDestinationMode(rawValue: UserDefaults.standard.string(forKey: modeKey) ?? "") ?? .center
    }

    static var customPath: String {
        UserDefaults.standard.string(forKey: customPathKey) ?? ""
    }

    static var cloudEnabled: Bool {
        UserDefaults.standard.object(forKey: cloudEnabledKey) as? Bool ?? false
    }

    static var cloudMountID: UUID? {
        UserDefaults.standard.string(forKey: cloudMountKey).flatMap(UUID.init(uuidString:))
    }

    /// 远程文件夹：空 = 网盘挂载点根目录。
    static var cloudPath: String {
        UserDefaults.standard.string(forKey: cloudPathKey) ?? ""
    }

    /// 新种子的落盘目录；nil 表示继续用引擎默认目录。
    static func folder() -> URL? {
        switch mode {
        case .center:
            return nil
        case .library:
            guard let library = LibraryPaths.containerLibraryURL else { return nil }
            // 与图库同盘：换库后新下载自然跟着新库，旧任务仍留在原库目录。
            return library.appendingPathComponent("Luma/downloads", isDirectory: true)
        case .custom:
            let path = customPath.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !path.isEmpty else { return nil }
            return URL(fileURLWithPath: path, isDirectory: true)
        }
    }

    /// 读目录顺带建好：rqbit 只往已存在的目录里写。
    @discardableResult
    static func ensuringFolder() -> URL? {
        guard let folder = folder() else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// 下载根目录：自定义位置之后，任务文件不再落在引擎默认目录里。
    static func downloadRoot(engine: HostTorrentEngine) -> URL {
        engine.outputFolder ?? engine.downloadsDirectory
    }
}

/// 设置页绑定的保存位置 / 网盘投递开关。
@MainActor
@Observable
final class TorrentDestinationPreferences {
    static let shared = TorrentDestinationPreferences()

    var mode: TorrentDestinationMode {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: TorrentDestinationSettings.modeKey)
            applyToEngine()
        }
    }

    var customPath: String {
        didSet {
            let trimmed = customPath.trimmingCharacters(in: .whitespacesAndNewlines)
            UserDefaults.standard.set(trimmed, forKey: TorrentDestinationSettings.customPathKey)
            applyToEngine()
        }
    }

    /// 下载完成后自动把视频上传到网盘（目前只支持 WebDAV 类挂载）。
    var cloudEnabled: Bool {
        didSet {
            UserDefaults.standard.set(cloudEnabled,
                                      forKey: TorrentDestinationSettings.cloudEnabledKey)
            if cloudEnabled { TorrentDeliveryCenter.shared.start(store: TorrentDeliveryCenter.shared.store) }
        }
    }

    var cloudMountID: UUID? {
        didSet {
            UserDefaults.standard.set(cloudMountID?.uuidString,
                                      forKey: TorrentDestinationSettings.cloudMountKey)
        }
    }

    var cloudPath: String {
        didSet {
            let trimmed = cloudPath.trimmingCharacters(in: .whitespacesAndNewlines)
            UserDefaults.standard.set(trimmed, forKey: TorrentDestinationSettings.cloudPathKey)
        }
    }

    private init() {
        let defaults = UserDefaults.standard
        mode = TorrentDestinationMode(rawValue: defaults.string(forKey: TorrentDestinationSettings.modeKey) ?? "")
            ?? .center
        customPath = defaults.string(forKey: TorrentDestinationSettings.customPathKey) ?? ""
        cloudEnabled = defaults.object(forKey: TorrentDestinationSettings.cloudEnabledKey) as? Bool ?? false
        cloudMountID = defaults.string(forKey: TorrentDestinationSettings.cloudMountKey)
            .flatMap(UUID.init(uuidString:))
        cloudPath = defaults.string(forKey: TorrentDestinationSettings.cloudPathKey) ?? ""
    }

    /// 换位置后立刻作用到已在跑的引擎：只影响之后新加的任务。
    private func applyToEngine() {
        TorrentTaskStore.shared.applyDestination()
    }
}

/// 网盘投递：下完的视频自动上传到指定 WebDAV 挂载点。
///
/// 只上传每个任务里最大的视频文件；本地副本保留，随时还能继续播种、续看。
/// 每 20 秒扫一次，已投递过的种子按 infoHash 记账，不会重复上传。
@MainActor
@Observable
final class TorrentDeliveryCenter {
    static let shared = TorrentDeliveryCenter()

    private(set) var lastMessage: String?
    private(set) var lastError: String?
    private(set) var isUploading = false

    @ObservationIgnored private(set) weak var store: LibraryStore?
    @ObservationIgnored private var polling: Task<Void, Never>?

    private init() {}

    func start(store: LibraryStore?) {
        if let store { self.store = store }
        guard polling == nil else { return }
        polling = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                try? await Task.sleep(nanoseconds: 20_000_000_000)
            }
        }
    }

    /// 设置页的「立即检查已完成」：不等下一次轮询。
    func scanNow() {
        Task { await tick() }
    }

    private func tick() async {
        guard TorrentDestinationSettings.cloudEnabled,
              let mountID = TorrentDestinationSettings.cloudMountID,
              let store,
              let engine = HostTorrentEngine.currentlyRunning,
              !isUploading else { return }

        let root = TorrentDestinationSettings.downloadRoot(engine: engine)
        let items: [HostTorrentItem] = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: (try? engine.items()) ?? [])
            }
        }

        let playing = TorrentPlayback.shared.playingIDs
        let delivered = UserDefaults.standard.dictionary(forKey: TorrentDestinationSettings.deliveredKey)
            as? [String: Double] ?? [:]
        guard let target = items.first(where: {
            $0.finished && !$0.infoHash.isEmpty && delivered[$0.infoHash] == nil
                && !playing.contains($0.id) && $0.primaryVideoFile != nil
        }), let file = target.primaryVideoFile else { return }

        guard let client = store.cloudClient(for: mountID) else {
            lastError = "找不到这个网盘挂载，换一个或重新连接"
            return
        }
        let folder = root.appendingPathComponent(target.name, isDirectory: true)
        let nested = folder.appendingPathComponent(file.name)
        let candidate = FileManager.default.fileExists(atPath: nested.path)
            ? nested
            : root.appendingPathComponent(file.name)
        guard FileManager.default.fileExists(atPath: candidate.path) else { return }

        isUploading = true
        defer { isUploading = false }
        let remoteFolder = TorrentDestinationSettings.cloudPath
        let remote = remoteFolder.isEmpty
            ? file.name
            : remoteFolder.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/" + file.name
        do {
            try await client.upload(path: remote, from: candidate)
            var done = delivered
            done[target.infoHash] = Date().timeIntervalSince1970
            UserDefaults.standard.set(done, forKey: TorrentDestinationSettings.deliveredKey)
            lastMessage = "已上传「\(file.name)」"
            lastError = nil
        } catch WebDAVError.exists {
            // 网盘里已经有同名文件：当作已投递，避免每次轮询都重试。
            var done = delivered
            done[target.infoHash] = Date().timeIntervalSince1970
            UserDefaults.standard.set(done, forKey: TorrentDestinationSettings.deliveredKey)
            lastMessage = "网盘里已有「\(file.name)」，跳过上传"
            lastError = nil
        } catch {
            lastError = "上传失败：\(error.localizedDescription)"
        }
    }
}