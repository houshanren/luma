#if os(iOS)
import Foundation
import UIKit
import ImageIO
import LumaContentCore
import LumaDomain
import LumaSourceKit

/// iPhone / iPad 共用同一套站点解析层（`LumaSourceKit`）：
/// 分类、列表、详情、剧集、封面解密、播放地址解析全部只写一份。
/// 这里只做三件事：把源交给 provider、把错误转成中文、把封面缓存进内存。
package enum MobileCatalogClient {
    package static func provider(for source: CatalogSource) -> CatalogProvider? {
        CatalogProviders.provider(for: source.kind)
    }

    package static func isSupported(_ source: CatalogSource) -> Bool {
        provider(for: source) != nil
    }

    /// 旧源补上站点新增的一二级分类，和 mac 打开时做的是同一件事。
    package static func enriched(_ source: CatalogSource) -> CatalogSource {
        CatalogProviders.enrich(source)
    }

    package static func categories(_ source: CatalogSource) async throws -> [CatalogCategory] {
        guard let provider = provider(for: source) else { throw SourceError.unavailable("这个站点类型还没有适配") }
        let key = MobileCatalogCache.categoryKey(source)
        do {
            let live = try await provider.categories(source: enriched(source))
            if !live.isEmpty { MobileCatalogCache.storeCategories(live, key: key) }
            return live
        } catch {
            if let cached = await MobileCatalogCache.categories(key: key), !cached.isEmpty {
                return cached
            }
            throw error
        }
    }

    /// 上次缓存的分类树：先铺界面，网络结果回来再替换（与 mac 的「缓存优先」一致）。
    package static func cachedCategories(_ source: CatalogSource) async -> [CatalogCategory]? {
        await MobileCatalogCache.categories(key: MobileCatalogCache.categoryKey(source))
    }

    package static func home(_ source: CatalogSource, page: Int) async throws -> CatalogPage {
        guard let provider = provider(for: source) else { throw SourceError.unavailable("这个站点类型还没有适配") }
        let key = MobileCatalogCache.pageKey(source, route: "home", page: page)
        do {
            let result = newestFirst(try await provider.home(source: enriched(source), page: page))
            MobileCatalogCache.storePage(result, key: key)
            return result
        } catch {
            if let cached = await MobileCatalogCache.page(key: key) { return cached }
            throw error
        }
    }

    package static func cachedHome(_ source: CatalogSource, page: Int) async -> CatalogPage? {
        await MobileCatalogCache.page(key: MobileCatalogCache.pageKey(source, route: "home", page: page))
    }

    package static func category(_ source: CatalogSource,
                                 category: CatalogCategory,
                                 sort: CatalogSort = .latest,
                                 page: Int) async throws -> CatalogPage {
        guard let provider = provider(for: source) else { throw SourceError.unavailable("这个站点类型还没有适配") }
        let key = MobileCatalogCache.pageKey(source,
                                            route: "category|\(category.id)|\(sort.rawValue)",
                                            page: page)
        do {
            let raw = try await provider.category(source: enriched(source),
                                                    category: category,
                                                    sort: sort,
                                                    page: page)
            // 「最新」由本端兜底排序；「最热」保留站点自己的推荐顺序。
            let result = sort == .latest ? newestFirst(raw) : raw
            MobileCatalogCache.storePage(result, key: key)
            return result
        } catch {
            if let cached = await MobileCatalogCache.page(key: key) { return cached }
            throw error
        }
    }

    package static func cachedCategory(_ source: CatalogSource,
                                       category: CatalogCategory,
                                       sort: CatalogSort = .latest,
                                       page: Int) async -> CatalogPage? {
        await MobileCatalogCache.page(key: MobileCatalogCache.pageKey(source,
                                                                     route: "category|\(category.id)|\(sort.rawValue)",
                                                                     page: page))
    }

    package static func search(_ source: CatalogSource, keyword: String, page: Int) async throws -> CatalogPage {
        guard let provider = provider(for: source) else { throw SourceError.unavailable("这个站点类型还没有适配") }
        let key = MobileCatalogCache.pageKey(source, route: "search|\(keyword)", page: page)
        do {
            let result = try await provider.search(source: enriched(source), keyword: keyword, page: page)
            MobileCatalogCache.storePage(result, key: key)
            return result
        } catch {
            if let cached = await MobileCatalogCache.page(key: key) { return cached }
            throw error
        }
    }

    package static func detail(_ source: CatalogSource, item: CatalogItem) async throws -> CatalogDetail {
        guard let provider = provider(for: source) else { throw SourceError.unavailable("这个站点类型还没有适配") }
        let key = "\(source.id.uuidString)|\(item.id)"
        if let cached = await MobileCatalogCache.detail(key: key) {
            return cached
        }
        do {
            let live = try await provider.detail(source: enriched(source), itemID: item.id)
            await MobileCatalogCache.storeDetail(live, key: key)
            return live
        } catch {
            // 抓详情偶尔会超时：有缓存就先给旧的，别让页面变成空白。
            if let cached = await MobileCatalogCache.staleDetail(key: key) {
                return cached
            }
            throw error
        }
    }

    package static func stream(_ source: CatalogSource, episode: CatalogEpisode) async throws -> CatalogStream {
        guard let provider = provider(for: source) else { throw SourceError.unavailable("这个站点类型还没有适配") }
        return try await provider.stream(source: enriched(source), episode: episode)
    }

    package static func coverData(_ source: CatalogSource, urlString: String) async throws -> Data? {
        guard let provider = provider(for: source), !urlString.isEmpty else { return nil }
        return try? await provider.coverData(source: enriched(source), urlString: urlString)
    }

    /// 分类树展开成一维，供界面的二级 chips 使用（含分组节点自身）。
    package static func flatten(_ categories: [CatalogCategory]) -> [CatalogCategory] {
        var result: [CatalogCategory] = []
        for category in categories {
            result.append(category)
            if let children = category.children { result.append(contentsOf: children) }
        }
        return result
    }

    /// 所有列表统一「最新的在上面」：
    /// 有更新时间的按时间倒序，没有时间的保持站点原本的顺序（稳定排序，不打乱站点推荐位）。
    package static func newestFirst(_ page: CatalogPage) -> CatalogPage {
        CatalogPage(items: newestFirst(page.items), page: page.page, hasMore: page.hasMore)
    }

    package static func newestFirst(_ items: [CatalogItem]) -> [CatalogItem] {
        guard items.contains(where: { $0.publishedAt != nil }) else { return items }
        return items.enumerated().sorted { lhs, rhs in
            let left = lhs.element.publishedAt
            let right = rhs.element.publishedAt
            if left == nil, right == nil { return lhs.offset < rhs.offset }
            if left == nil { return false }
            if right == nil { return true }
            return left! > right!
        }.map(\.element)
    }
}

// MARK: - 影院导轨模型

/// 影院首屏一轨 = 一个站点。续页状态与分类一起放在这里，
/// 热播聚合也直接吃这份数据（不再额外发请求）。
package struct CinemaRail: Identifiable {
    package let source: CatalogSource
    package var items: [CatalogItem] = []
    package var error: String?
    /// 当前翻到第几页、还能不能继续续页（与 mac 的按源自动续页一致）。
    package var page: Int = 1
    package var hasMore: Bool = false
    /// 分类模式下这一轨对应的站点分类，续页时继续用它。
    package var category: CatalogCategory?

    package var id: String { source.id.uuidString }

    package init(source: CatalogSource,
                 items: [CatalogItem] = [],
                 error: String? = nil,
                 page: Int = 1,
                 hasMore: Bool = false,
                 category: CatalogCategory? = nil) {
        self.source = source
        self.items = items
        self.error = error
        self.page = page
        self.hasMore = hasMore
        self.category = category
    }
}

/// 封面缓存：内存 + 磁盘。key 带源 id，避免不同站点的同路径封面互相覆盖。
/// 磁盘放在 `Caches/LumaMobile/artworks`，可在「我的 › 缓存与清理」里清掉。
@MainActor
package final class MobileArtworkCache {
    package static let shared = MobileArtworkCache()
    private let cache = NSCache<NSString, UIImage>()
    /// 同一张封面被多张卡片同时请求时只发一次网络：列表首屏能省掉一大半请求。
    private var inflight: [String: Task<UIImage?, Never>] = [:]

    package init() {
        cache.totalCostLimit = 160 * 1024 * 1024
        cache.countLimit = 600
    }

    package func image(for source: CatalogSource, urlString: String) async -> UIImage? {
        guard !urlString.isEmpty else { return nil }
        let memoryKey = "\(source.id.uuidString)|\(urlString)" as NSString
        if let hit = cache.object(forKey: memoryKey) { return hit }

        let diskKey = "artwork|\(source.id.uuidString)|\(urlString)"
        if let data = await MobileCache.read(.artworks, key: diskKey),
           let image = Self.downsample(data, maxPixel: 720) {
            cache.setObject(image, forKey: memoryKey, cost: data.count)
            return image
        }

        if let running = inflight[diskKey] { return await running.value }
        let task = Task<UIImage?, Never> {
            guard let data = try? await MobileCatalogClient.coverData(source, urlString: urlString) else {
                return nil
            }
            await MobileCache.write(.artworks, key: diskKey, data: data)
            return Self.downsample(data, maxPixel: 720)
        }
        inflight[diskKey] = task
        let image = await task.value
        inflight[diskKey] = nil
        if let image {
            cache.setObject(image, forKey: memoryKey, cost: image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0)
        }
        return image
    }

    /// 频道 logo 这类普通外链没有源，直接走 `MobileHTTP`；同样落磁盘。
    package func image(forURL urlString: String) async -> UIImage? {
        await plainImage(urlString, keyPrefix: "plain", maxPixel: 480)
    }

    /// 横向剧照（TMDB backdrop）：要铺满整张轮播卡，按更大的像素解码，
    /// 和台标分开缓存，别让一张 1440 的图去顶掉一串小 logo 的额度。
    package func backdrop(forURL urlString: String) async -> UIImage? {
        await plainImage(urlString, keyPrefix: "backdrop", maxPixel: 1440)
    }

    private func plainImage(_ urlString: String,
                            keyPrefix: String,
                            maxPixel: CGFloat) async -> UIImage? {
        guard !urlString.isEmpty else { return nil }
        let memoryKey = "\(keyPrefix)|\(urlString)" as NSString
        if let hit = cache.object(forKey: memoryKey) { return hit }

        let diskKey = "\(keyPrefix)|\(urlString)"
        if let data = await MobileCache.read(.artworks, key: diskKey),
           let image = Self.downsample(data, maxPixel: maxPixel) {
            cache.setObject(image, forKey: memoryKey, cost: data.count)
            return image
        }

        if let running = inflight[diskKey] { return await running.value }
        let task = Task<UIImage?, Never> {
            guard let data = await Self.loadLogoData(urlString) else { return nil }
            await MobileCache.write(.artworks, key: diskKey, data: data)
            return Self.downsample(data, maxPixel: maxPixel)
        }
        inflight[diskKey] = task
        let image = await task.value
        inflight[diskKey] = nil
        if let image {
            cache.setObject(image, forKey: memoryKey, cost: image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0)
        }
        return image
    }

    /// 台标大多是 http 外链，部分站还会拦热链：带一个同源 Referer 再取一次；
    /// 仍失败就把 http 换成 https 再试，别让一张图空着。
    private static func loadLogoData(_ urlString: String) async -> Data? {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? trimmed
        guard let url = URL(string: trimmed) ?? URL(string: encoded) else { return nil }
        var headers = ["Accept": "image/*,image/webp,*/*"]
        if let scheme = url.scheme, let host = url.host {
            headers["Referer"] = "\(scheme)://\(host)/"
        }
        if let data = try? await MobileHTTP.data(url, headers: headers) { return data }
        if url.scheme?.lowercased() == "http",
           var upgraded = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            upgraded.scheme = "https"
            if let https = upgraded.url, let data = try? await MobileHTTP.data(https, headers: headers) {
                return data
            }
        }
        return nil
    }

    /// 按显示尺寸降采样：海报卡最大也就 360pt，不再把整张原图解码进内存。
    /// 这是在 iPhone 上把首屏拉起来的关键一步。
    private static func downsample(_ data: Data, maxPixel: CGFloat) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return UIImage(data: data)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return UIImage(data: data)
        }
        return UIImage(cgImage: cgImage)
    }
}
#endif