#if os(iOS)
import Foundation
import CryptoKit
import Observation
import LumaDomain

// MARK: - 缓存种类

/// 手机本地缓存分类：缩略图 / 影视封面 / 影视目录 / 网盘预览图。
/// 目录统一在 `Caches/LumaMobile`，可被「我的 › 缓存与清理」整体清理。
package enum MobileCacheKind: String, CaseIterable, Identifiable {
    case thumbnails
    case artworks
    case catalog
    case epg
    case galleryIndex
    case cloudImages

    package var id: String { rawValue }

    package var title: String {
        switch self {
        case .thumbnails: return "图库缩略图"
        case .artworks: return "影视封面"
        case .catalog: return "影视目录"
        case .epg: return "节目单"
        case .galleryIndex: return "图库索引"
        case .cloudImages: return "网盘预览图"
        }
    }

    package var subtitle: String {
        switch self {
        case .thumbnails: return "图库网格与查看器的预解码小图"
        case .artworks: return "资源站海报、频道台标与正文配图"
        case .catalog: return "分类、列表与搜索结果的离线副本"
        case .epg: return "夜航与回看用的 XMLTV 节目表解析结果"
        case .galleryIndex: return "照片条目、拍摄时间与总数，断网也能列出网格"
        case .cloudImages: return "WebDAV 目录里看过的图片"
        }
    }

    package var symbol: String {
        switch self {
        case .thumbnails: return "photo.stack"
        case .artworks: return "photo.on.rectangle.angled"
        case .catalog: return "list.bullet.rectangle"
        case .epg: return "calendar"
        case .galleryIndex: return "square.grid.3x3"
        case .cloudImages: return "externaldrive"
        }
    }

    /// 单个分类的软上限；启动时按最旧优先裁剪。
    package var limitBytes: Int64 {
        switch self {
        case .thumbnails: return 300 * 1024 * 1024
        case .artworks: return 400 * 1024 * 1024
        case .catalog: return 80 * 1024 * 1024
        case .epg: return 60 * 1024 * 1024
        case .galleryIndex: return 20 * 1024 * 1024
        case .cloudImages: return 250 * 1024 * 1024
        }
    }

    package var maxAge: TimeInterval {
        switch self {
        case .thumbnails: return 45 * 24 * 3600
        case .artworks: return 60 * 24 * 3600
        case .catalog: return 14 * 24 * 3600
        case .epg: return 7 * 24 * 3600
        case .galleryIndex: return 30 * 24 * 3600
        case .cloudImages: return 30 * 24 * 3600
        }
    }
}

// MARK: - 单类快照

package struct MobileCacheSnapshot: Equatable {
    package var bytes: Int64 = 0
    package var files: Int = 0
    package var oldest: Date?

    package var isEmpty: Bool { files == 0 || bytes == 0 }
}

package enum MobileCacheFormat {
    package static func bytes(_ value: Int64) -> String {
        guard value > 0 else { return "0 B" }
        return ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }
}

// MARK: - 文件缓存

/// 纯文件操作，全部 `nonisolated`，可以放心在后台线程做统计与裁剪。
package enum MobileCache {
    package static let autoTrimKey = SettingsKeys.mobileCacheAutoTrim

    package nonisolated static var root: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LumaMobile", isDirectory: true)
    }

    package nonisolated static func directory(_ kind: MobileCacheKind) -> URL {
        root.appendingPathComponent(kind.rawValue, isDirectory: true)
    }

    package nonisolated static func ensureDirectories() {
        let fm = FileManager.default
        for kind in MobileCacheKind.allCases {
            try? fm.createDirectory(at: directory(kind), withIntermediateDirectories: true)
        }
    }

    package nonisolated static func hash(_ raw: String) -> String {
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    package nonisolated static func fileURL(_ kind: MobileCacheKind, key: String) -> URL {
        let ext = kind == .catalog ? "json" : "bin"
        return directory(kind).appendingPathComponent(hash(key)).appendingPathExtension(ext)
    }

    // MARK: 读写

    /// 读缓存并刷新 mtime：读取即视为最近使用，裁剪时更晚被清掉。
    package nonisolated static func read(_ kind: MobileCacheKind, key: String) async -> Data? {
        await Task.detached(priority: .utility) {
            let url = fileURL(kind, key: key)
            guard let data = try? Data(contentsOf: url) else { return nil }
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
            return data
        }.value
    }

    package nonisolated static func write(_ kind: MobileCacheKind, key: String, data: Data) async {
        await Task.detached(priority: .utility) {
            ensureDirectories()
            let url = fileURL(kind, key: key)
            try? data.write(to: url, options: .atomic)
        }.value
    }

    package nonisolated static func writeSoon(_ kind: MobileCacheKind, key: String, data: Data) {
        Task.detached(priority: .utility) {
            ensureDirectories()
            let url = fileURL(kind, key: key)
            try? data.write(to: url, options: .atomic)
        }
    }

    package nonisolated static func remove(_ kind: MobileCacheKind, key: String) {
        try? FileManager.default.removeItem(at: fileURL(kind, key: key))
    }

    // MARK: 统计与清理

    package nonisolated static func snapshot(_ kind: MobileCacheKind) -> MobileCacheSnapshot {
        let dir = directory(kind)
        let fm = FileManager.default
        guard let en = fm.enumerator(at: dir,
                                     includingPropertiesForKeys: [.fileSizeKey,
                                                                  .contentModificationDateKey,
                                                                  .isRegularFileKey]) else {
            return MobileCacheSnapshot()
        }
        var result = MobileCacheSnapshot()
        for case let url as URL in en {
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey,
                                                                .contentModificationDateKey,
                                                                .isRegularFileKey]),
                  values.isRegularFile == true else { continue }
            result.files += 1
            result.bytes += Int64(values.fileSize ?? 0)
            if let date = values.contentModificationDate {
                result.oldest = min(result.oldest ?? date, date)
            }
        }
        return result
    }

    package nonisolated static func clear(_ kind: MobileCacheKind) async -> Int64 {
        await Task.detached(priority: .utility) {
            let freed = snapshot(kind).bytes
            let dir = directory(kind)
            let fm = FileManager.default
            if let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                for file in files { try? fm.removeItem(at: file) }
            }
            return freed
        }.value
    }

    package nonisolated static func clearAll() async -> Int64 {
        var freed: Int64 = 0
        for kind in MobileCacheKind.allCases {
            freed += await clear(kind)
        }
        return freed
    }

    // MARK: 启动维护

    /// 启动时跑一次：建目录、按天数与体积裁剪。默认开启，可在「我的」里关掉自动清理。
    package nonisolated static func maintenance() async {
        await Task.detached(priority: .utility) {
            ensureDirectories()
            let defaults = UserDefaults.standard
            let autoTrim = defaults.object(forKey: autoTrimKey) as? Bool ?? true
            for kind in MobileCacheKind.allCases {
                prune(kind, autoTrim: autoTrim)
            }
        }.value
    }

    package nonisolated static func prune(_ kind: MobileCacheKind, autoTrim: Bool) {
        let dir = directory(kind)
        let fm = FileManager.default
        guard let en = fm.enumerator(at: dir,
                                     includingPropertiesForKeys: [.fileSizeKey,
                                                                  .contentModificationDateKey,
                                                                  .isRegularFileKey]) else { return }
        struct Entry { let url: URL; let size: Int64; let date: Date }
        var entries: [Entry] = []
        for case let url as URL in en {
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey,
                                                                .contentModificationDateKey,
                                                                .isRegularFileKey]),
                  values.isRegularFile == true else { continue }
            entries.append(Entry(url: url,
                                 size: Int64(values.fileSize ?? 0),
                                 date: values.contentModificationDate ?? .distantPast))
        }
        guard !entries.isEmpty else { return }

        let now = Date()
        var kept: [Entry] = []
        var total: Int64 = 0
        for entry in entries {
            if autoTrim, now.timeIntervalSince(entry.date) > kind.maxAge {
                try? fm.removeItem(at: entry.url)
            } else {
                kept.append(entry)
                total += entry.size
            }
        }

        guard total > kind.limitBytes else { return }
        kept.sort { $0.date < $1.date }
        let target = Int64(Double(kind.limitBytes) * 0.8)
        for entry in kept where total > target {
            try? fm.removeItem(at: entry.url)
            total -= entry.size
        }
    }
}

// MARK: - 可观察的缓存总览

@MainActor
@Observable
package final class MobileCacheStore {
    package static let shared = MobileCacheStore()

    package private(set) var snapshots: [MobileCacheKind: MobileCacheSnapshot] = [:]
    package private(set) var isRefreshing = false
    package private(set) var lastRefreshed: Date?

    package var totalBytes: Int64 {
        snapshots.values.reduce(0) { $0 + $1.bytes }
    }

    package var totalFiles: Int {
        snapshots.values.reduce(0) { $0 + $1.files }
    }

    package var totalText: String { MobileCacheFormat.bytes(totalBytes) }

    package func snapshot(_ kind: MobileCacheKind) -> MobileCacheSnapshot {
        snapshots[kind] ?? MobileCacheSnapshot()
    }

    package func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        MobileCache.ensureDirectories()
        let result = await Task.detached(priority: .utility) {
            var map: [MobileCacheKind: MobileCacheSnapshot] = [:]
            for kind in MobileCacheKind.allCases {
                map[kind] = MobileCache.snapshot(kind)
            }
            return map
        }.value
        snapshots = result
        lastRefreshed = Date()
    }

    @discardableResult
    package func clear(_ kind: MobileCacheKind) async -> Int64 {
        let freed = await MobileCache.clear(kind)
        await refresh()
        return freed
    }

    @discardableResult
    package func clearAll() async -> Int64 {
        let freed = await MobileCache.clearAll()
        await refresh()
        return freed
    }
}

// MARK: - 图库索引缓存

/// 主机的第一页条目与图库信息：断网时仍能列出网格，缩略图再用磁盘缓存补。
package struct MobileHostSnapshot: Codable {
    package var info: HostInfoResponse?
    package var assets: [HostAssetSummary]
    package var total: Int
    package var savedAt: Date

    package init(info: HostInfoResponse?, assets: [HostAssetSummary], total: Int, savedAt: Date) {
        self.info = info
        self.assets = assets
        self.total = total
        self.savedAt = savedAt
    }
}

package enum MobileHostCache {
    package static func key(hostID: String, pageSize: Int) -> String {
        "host|\(hostID)|first|\(pageSize)"
    }

    package static func store(_ snapshot: MobileHostSnapshot, hostID: String, pageSize: Int) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        MobileCache.writeSoon(.galleryIndex,
                              key: key(hostID: hostID, pageSize: pageSize),
                              data: data)
    }

    package static func load(hostID: String, pageSize: Int) async -> MobileHostSnapshot? {
        guard let data = await MobileCache.read(.galleryIndex,
                                                key: key(hostID: hostID, pageSize: pageSize)),
              let snapshot = try? JSONDecoder().decode(MobileHostSnapshot.self, from: data)
        else { return nil }
        return snapshot
    }
}

// MARK: - 影视目录缓存

/// 资源站列表与分类的离线副本。网络成功就更新，网络失败时回退到最近一次结果。
package enum MobileCatalogCache {
    private struct CachedPage: Codable {
        var items: [CatalogItem]
        var page: Int
        var hasMore: Bool
        var savedAt: Date
    }

    private struct CachedCategories: Codable {
        var items: [CatalogCategory]
        var savedAt: Date
    }

    package static func pageKey(_ source: CatalogSource, route: String, page: Int) -> String {
        "page|\(source.id.uuidString)|\(route)|\(page)"
    }

    package static func categoryKey(_ source: CatalogSource) -> String {
        "categories|\(source.id.uuidString)"
    }

    package static func storePage(_ page: CatalogPage, key: String) {
        // 空页不进缓存：站点偶发限流 / Cloudflare 挑战页会返回 200 但 0 条，
        // 缓存下来会让接下来几次打开都直接显示「还没有内容」。
        guard !page.items.isEmpty else { return }
        let payload = CachedPage(items: page.items, page: page.page, hasMore: page.hasMore, savedAt: Date())
        guard let data = try? JSONEncoder().encode(payload) else { return }
        MobileCache.writeSoon(.catalog, key: key, data: data)
    }

    package static func page(key: String) async -> CatalogPage? {
        guard let data = await MobileCache.read(.catalog, key: key),
              let payload = try? JSONDecoder().decode(CachedPage.self, from: data) else { return nil }
        return CatalogPage(items: payload.items, page: payload.page, hasMore: payload.hasMore)
    }

    package static func storeCategories(_ items: [CatalogCategory], key: String) {
        let payload = CachedCategories(items: items, savedAt: Date())
        guard let data = try? JSONEncoder().encode(payload) else { return }
        MobileCache.writeSoon(.catalog, key: key, data: data)
    }

    package static func categories(key: String) async -> [CatalogCategory]? {
        guard let data = await MobileCache.read(.catalog, key: key),
              let payload = try? JSONDecoder().decode(CachedCategories.self, from: data) else { return nil }
        return payload.items
    }

    // MARK: - 详情内存缓存

    /// 详情页是最高频的入口：返回再进、从搜索与导轨各进一次，都在重复抓同一张 HTML。
    /// `CatalogDetail` 不是 Codable，所以只做进程内内存缓存（5 分钟后过期，过期仍可兜底）。
    private enum DetailCache {
        static let maxAge: TimeInterval = 5 * 60
        private static var entries: [String: (detail: CatalogDetail, savedAt: Date)] = [:]

        static func fresh(_ key: String) -> CatalogDetail? {
            guard let entry = entries[key],
                  Date().timeIntervalSince(entry.savedAt) < maxAge else { return nil }
            return entry.detail
        }

        static func stale(_ key: String) -> CatalogDetail? {
            entries[key]?.detail
        }

        static func store(_ detail: CatalogDetail, key: String) {
            entries[key] = (detail, Date())
        }
    }

    package static func detail(key: String) async -> CatalogDetail? {
        await MainActor.run { DetailCache.fresh(key) }
    }

    package static func staleDetail(key: String) async -> CatalogDetail? {
        await MainActor.run { DetailCache.stale(key) }
    }

    package static func storeDetail(_ detail: CatalogDetail, key: String) async {
        await MainActor.run { DetailCache.store(detail, key: key) }
    }
}
#endif
