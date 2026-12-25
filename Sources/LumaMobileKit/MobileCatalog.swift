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
            let live = try await withLoginRetry(source) {
                try await provider.categories(source: enriched($0))
            }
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

    /// 站点热门标签：黄果这类站点把标签单独放在首页，作为分类之外的第三级筛选。
    package static func tags(_ source: CatalogSource) async throws -> [CatalogCategory] {
        guard let provider = provider(for: source) else { throw SourceError.unavailable("这个站点类型还没有适配") }
        return try await withLoginRetry(source) { src in
            try await provider.tags(source: enriched(src))
        }
    }

    package static func home(_ source: CatalogSource, page: Int) async throws -> CatalogPage {
        guard let provider = provider(for: source) else { throw SourceError.unavailable("这个站点类型还没有适配") }
        let key = MobileCatalogCache.pageKey(source, route: "home", page: page)
        do {
            let result = newestFirst(try await withLoginRetry(source) { src in
                try await retryingEmpty(page: page) {
                    try await provider.home(source: enriched(src), page: page)
                }
            })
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
            let raw = try await withLoginRetry(source) { src in
                try await retryingEmpty(page: page) {
                    try await provider.category(source: enriched(src),
                                                category: category,
                                                sort: sort,
                                                page: page)
                }
            }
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
            let result = try await withLoginRetry(source) {
                try await provider.search(source: enriched($0), keyword: keyword, page: page)
            }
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
            let live = try await withLoginRetry(source) {
                try await provider.detail(source: enriched($0), itemID: item.id)
            }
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
        return try await withLoginRetry(source) {
            try await provider.stream(source: enriched($0), episode: episode)
        }
    }

    // MARK: - 空页自动重取

    /// 首屏拿到空页时自动重取两次（400ms / 1.2s 退避）。
    ///
    /// 站点限流或 Cloudflare 挑战页被当成正常响应时，URLSession 侧看不到异常，
    /// 解析出来就是 0 条，界面会直接落成「还没有内容」。重取期间调用方一直在加载态，
    /// 用户看到的是「正在加载 / 正在拾光」，而不是先闪一下空态。
    /// 返回空页时也会被 `MobileCatalogCache.storePage` 挡掉，不会污染缓存。
    private static func retryingEmpty(page: Int,
                                      _ fetch: () async throws -> CatalogPage) async throws -> CatalogPage {
        var result = try await fetch()
        guard page == 1 else { return result }
        var attempt = 0
        while result.items.isEmpty, attempt < 2, !Task.isCancelled {
            attempt += 1
            try? await Task.sleep(nanoseconds: attempt == 1 ? 400_000_000 : 1_200_000_000)
            guard !Task.isCancelled else { break }
            result = try await fetch()
        }
        return result
    }

    // MARK: - 登录态自动续期

    /// 请求撞上登录墙时：带现有 Cookie 静默续期一次，成功就用新 Cookie 重试同一次请求。
    ///
    /// 只处理「本来就有 Cookie、但被站点判定失效」的情况：
    /// - 没有 Cookie 的源不重试——没有登录态可续，直接让界面提示去登录；
    /// - 每个源 5 分钟内只续一次，站点真的注销了不会把请求拖成循环；
    /// - 续期拿不到鉴权 Cookie（会话确实过期）就不重试，等用户重新登录。
    private static func withLoginRetry<T>(_ source: CatalogSource,
                                          _ operation: (CatalogSource) async throws -> T) async throws -> T {
        await MobileCookieRenewal.renewInBackgroundIfNeeded(source)
        do {
            return try await operation(source)
        } catch {
            guard isLoginWall(error),
                  let renewed = await MobileCookieRenewal.renewed(source) else { throw error }
            return try await operation(renewed)
        }
    }

    /// 登录墙 / 403：与普通网络故障区分。
    /// 有些站点（如 Discuz 论坛）不抛结构化错误，而是在文案里写「需要登录 / Cookie 已失效」，
    /// 这类也按登录墙处理，给一次续期机会。
    private static func isLoginWall(_ error: Error) -> Bool {
        guard let catalogError = error as? CatalogError else { return false }
        switch catalogError {
        case .authRequired:
            return true
        case .http(let status):
            return status == 401 || status == 403
        case .unavailable(let detail):
            let text = (detail ?? "").lowercased()
            return text.contains("登录") || text.contains("登錄") || text.contains("cookie")
        default:
            return false
        }
    }

    package static func coverData(_ source: CatalogSource, urlString: String) async throws -> Data? {
        guard let provider = provider(for: source), !urlString.isEmpty else { return nil }
        return try? await provider.coverData(source: enriched(source), urlString: urlString)
    }

    // MARK: - 筛选 / 频道 / 榜单
    //
    // 规则只有一份（`CatalogBrowseEngine`）：Mac 主机、iPhone、iPad 都走它；
    // Android / Windows 调主机 `/v1/catalog/*`，拿到的也是同一口径的结果。

    /// 一条跨源结果：带原始源与条目，界面点开时直接走详情，不用回头再查。
    package struct MobileBrowseEntry: Identifiable {
        package var id: String { resultID }
        package var resultID: String
        package var source: CatalogSource
        package var item: CatalogItem
        package var score: Int
        package var coverage: Int
    }

    /// 一次筛选的产物：`entries` 已排序去重，`result` 里带命中解释与统计。
    package struct BrowseOutcome {
        package var entries: [MobileBrowseEntry]
        package var result: CatalogBrowseResult
    }

    /// 条件词表：地区 / 类型 / 必看都在这里，界面不要各自再写一份。
    package static var taxonomy: CatalogTaxonomy { .default }

    /// 跨源筛选：分类命中优先，分类没结果再退回关键词搜索；最后按标题归一、去重、排序。
    package static func browse(sources: [CatalogSource],
                               query: CatalogFilterQuery,
                               taxonomy: CatalogTaxonomy = .default) async -> BrowseOutcome {
        let targets = sources.filter { $0.isEnabled && isSupported($0) }
        let empty = CatalogBrowseResult(query: query,
                                        items: [],
                                        hits: [],
                                        rawCount: 0,
                                        sourceCount: 0,
                                        generatedAtEpoch: Int(Date().timeIntervalSince1970))
        guard !query.terms.isEmpty, !targets.isEmpty else {
            return BrowseOutcome(entries: [], result: empty)
        }

        let results = await withTaskGroup(of: CatalogBrowseEngine.SourceResult.self) { group in
            for source in targets {
                group.addTask {
                    guard let provider = CatalogProviders.provider(for: source.kind) else {
                        return CatalogBrowseEngine.SourceResult(source: source,
                                                               items: [],
                                                               hits: [],
                                                               rawCount: 0)
                    }
                    var categories = await MobileCatalogClient.cachedCategories(source) ?? []
                    if categories.isEmpty {
                        categories = (try? await MobileCatalogClient.categories(source)) ?? []
                    }
                    return await CatalogBrowseEngine.browse(source: source,
                                                            provider: provider,
                                                            query: query,
                                                            taxonomy: taxonomy,
                                                            categories: categories)
                }
            }
            var all: [CatalogBrowseEngine.SourceResult] = []
            for await result in group { all.append(result) }
            return all
        }

        let merged = CatalogBrowseEngine.mergeDetailed(results, query: query)
        var entries: [MobileBrowseEntry] = []
        for item in merged.result.items {
            guard let pair = merged.pairs[item.id] else { continue }
            entries.append(MobileBrowseEntry(resultID: item.id,
                                             source: pair.source,
                                             item: pair.item,
                                             score: item.score,
                                             coverage: item.coverage))
        }
        return BrowseOutcome(entries: entries, result: merged.result)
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
    /// 关键词模式下这一轨的搜索词：站点没有这一档分类时（演唱会在多数采集站里就属于这种），
    /// 续页要靠它接着搜，各站第 2 页起是不同条目。
    package var keyword: String?

    package var id: String { source.id.uuidString }

    package init(source: CatalogSource,
                 items: [CatalogItem] = [],
                 error: String? = nil,
                 page: Int = 1,
                 hasMore: Bool = false,
                 category: CatalogCategory? = nil,
                 keyword: String? = nil) {
        self.source = source
        self.items = items
        self.error = error
        self.page = page
        self.hasMore = hasMore
        self.category = category
        self.keyword = keyword
    }
}

/// 封面缓存：内存 + 磁盘。key 带源 id，避免不同站点的同路径封面互相覆盖。
/// 磁盘放在 `Caches/LumaMobile/artworks`，可在「我的 › 缓存与清理」里清掉。
@MainActor
package final class MobileArtworkCache {
    package static let shared = MobileArtworkCache()
    private let cache = NSCache<NSString, UIImage>()
    /// 每张封面的平均色：页面用它铺一层同色氛围，轮播和下面是同一个色场。
    private let colorCache = NSCache<NSString, UIColor>()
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
           let image = await Self.decode(data, maxPixel: 720) {
            cache.setObject(image, forKey: memoryKey, cost: data.count)
            return image
        }

        if let running = inflight[diskKey] { return await running.value }
        let task = Task<UIImage?, Never> {
            guard let data = try? await MobileCatalogClient.coverData(source, urlString: urlString) else {
                return nil
            }
            await MobileCache.write(.artworks, key: diskKey, data: data)
            return await Self.decode(data, maxPixel: 720)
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

    /// 封面的平均色：缩到 1×1 取一个像素，按地址缓存；拿不到图就返回 nil。
    package func averageColor(for source: CatalogSource, urlString: String) async -> UIColor? {
        let key = "\(source.id.uuidString)|\(urlString)" as NSString
        if let hit = colorCache.object(forKey: key) { return hit }
        guard let image = await image(for: source, urlString: urlString),
              let color = Self.averageColor(of: image) else { return nil }
        colorCache.setObject(color, forKey: key)
        return color
    }

    package func averageColor(forURL urlString: String) async -> UIColor? {
        let key = "plain|\(urlString)" as NSString
        if let hit = colorCache.object(forKey: key) { return hit }
        guard let image = await image(forURL: urlString),
              let color = Self.averageColor(of: image) else { return nil }
        colorCache.setObject(color, forKey: key)
        return color
    }

    private static func averageColor(of image: UIImage) -> UIColor? {
        guard let cgImage = image.cgImage else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(data: &pixel,
                                      width: 1,
                                      height: 1,
                                      bitsPerComponent: 8,
                                      bytesPerRow: 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .medium
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return UIColor(red: CGFloat(pixel[0]) / 255,
                       green: CGFloat(pixel[1]) / 255,
                       blue: CGFloat(pixel[2]) / 255,
                       alpha: 1)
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
           let image = await Self.decode(data, maxPixel: maxPixel) {
            cache.setObject(image, forKey: memoryKey, cost: data.count)
            return image
        }

        if let running = inflight[diskKey] { return await running.value }
        let task = Task<UIImage?, Never> {
            guard let data = await Self.loadLogoData(urlString) else { return nil }
            await MobileCache.write(.artworks, key: diskKey, data: data)
            return await Self.decode(data, maxPixel: maxPixel)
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
        // 旧台标站（live.fanmingming.com / .cn）已下线，统一换到 jsDelivr 镜像。
        let urlString = TVLogoURL.normalized(urlString)
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? trimmed
        guard let url = URL(string: trimmed) ?? URL(string: encoded) else { return nil }
        var headers = ["Accept": "image/*,image/webp,*/*"]
        if let host = url.host, host.contains("douban") {
            // 豆瓣图床只认 movie.douban.com 的 Referer，同源 Referer 会 403。
            headers["Referer"] = "https://movie.douban.com/"
            headers["User-Agent"] = MobileDouban.userAgent
        } else if let scheme = url.scheme, let host = url.host {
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
    private nonisolated static func downsample(_ data: Data, maxPixel: CGFloat) -> UIImage? {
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

    /// 解码放到后台线程：这个类整个是 `@MainActor`，直接解就是主线程啃图，
    /// 切页时十几张封面同时回来会直接掉帧。主线程只留 NSCache 的存取。
    @MainActor
    private static func decode(_ data: Data, maxPixel: CGFloat) async -> UIImage? {
        await DecodeGate.shared.acquire()
        let image = await Task.detached(priority: .userInitiated) {
            downsample(data, maxPixel: maxPixel)
        }.value
        await DecodeGate.shared.release()
        return image
    }
}

/// 同时最多解 4 张：解码让出主线程不等于可以无限并发，CPU 打满一样掉帧。
private actor DecodeGate {
    static let shared = DecodeGate(limit: 4)

    private let limit: Int
    private var active = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(limit: Int) {
        self.limit = limit
    }

    func acquire() async {
        if active < limit {
            active += 1
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        // 名额直接交给下一个等待者，不做「先减再加」，避免中间被插队超限。
        if waiters.isEmpty {
            active -= 1
        } else {
            waiters.removeFirst().resume()
        }
    }
}

// MARK: - Cookie 续期

/// 需要登录的站点：Cookie 快过期或请求被登录墙拦下时，用隐藏 WebView 带着现有登录态静默续期。
/// 与 mac 的 `CatalogBrowserModel.beginSilentCookieRefresh` 同一套口径：
/// 5 分钟冷却、续不到鉴权 Cookie 就不覆盖。
@MainActor
package enum MobileCookieRenewal {
    /// 每个源上次尝试续期的时间：站点真的注销后，不要每个请求都跑一次 WebView。
    private static var attempts: [UUID: Date] = [:]
    private static let cooldown: TimeInterval = 5 * 60

    /// 续期并写回源清单；没有 Cookie、冷却中、续期后登录态丢了都返回 nil。
    package static func renewed(_ source: CatalogSource) async -> CatalogSource? {
        guard source.kind.mayRequireLogin,
              let cookie = source.cookie?.trimmingCharacters(in: .whitespacesAndNewlines),
              !cookie.isEmpty else { return nil }
        // 刚续过、但视图手里还是旧副本：直接用源清单里的新 Cookie 重试，不再跑一次 WebView。
        if let current = MobileSourceStore.shared.source(id: source.id),
           let fresh = current.cookie?.trimmingCharacters(in: .whitespacesAndNewlines),
           !fresh.isEmpty, fresh != cookie {
            var updated = source
            updated.cookie = fresh
            updated.cookieExpiresAt = current.cookieExpiresAt
            return updated
        }
        if let last = attempts[source.id], Date().timeIntervalSince(last) < cooldown { return nil }
        attempts[source.id] = Date()
        guard let result = await CatalogCookieRefreshGate.shared.refresh(source: source),
              result.cookie != source.cookie else { return nil }
        MobileSourceStore.shared.applyRefreshedCookie(sourceID: source.id,
                                                      cookie: result.cookie,
                                                      expiresAt: result.expiresAt)
        var updated = source
        updated.cookie = result.cookie
        updated.cookieExpiresAt = result.expiresAt
        return updated
    }

    /// 快过期 / 已过期：发请求前先在后台续一次，下一屏就不用先撞一次登录墙。
    package static func renewInBackgroundIfNeeded(_ source: CatalogSource) {
        switch source.cookieState {
        case .expiringSoon, .expired:
            Task { _ = await renewed(source) }
        case .notRequired, .missing, .valid:
            break
        }
    }
}
#endif