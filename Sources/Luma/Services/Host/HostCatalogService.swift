import Foundation
import LumaDomain
import LumaHostCore
import LumaSourceKit

/// `/v1/catalog/*`：主机替客户端算一次筛选。
///
/// 规则只有一份（`CatalogBrowseEngine`）：
/// - Mac / iPhone / iPad 在端上直接跑这一份；
/// - Android / Windows 不重写匹配，调用这里拿同一口径的结果；
/// - 主机离线时 Swift 端照常本地跑，不做第二套分支。
///
/// 主机只读：不写库、不改源配置，结果也不落盘。
final class HostCatalogService {

    static let taxonomyPath = "/v1/catalog/taxonomy"
    static let filterPath = "/v1/catalog/filter"

    private let sources: () -> [CatalogSource]
    private let categoryCache = HostCatalogCategoryCache()

    init(sources: @escaping () -> [CatalogSource]) {
        self.sources = sources
    }

    func register(on server: HostHTTPServer) {
        // 条件词表：Android / Windows 启动时拉一次，之后本地即可展开同义词。
        server.route("GET", Self.taxonomyPath) { _ in
            .json(CatalogTaxonomy.default)
        }
        server.route("POST", Self.filterPath) { [weak self] request in
            guard let self else { return .error(500, "service released") }
            return self.handleFilter(request)
        }
    }

    private func handleFilter(_ request: HostHTTPRequest) -> HostHTTPResponse {
        guard let query = request.decodeBody(CatalogFilterQuery.self) else {
            return .error(400, "请求体不是合法的筛选条件")
        }
        guard !query.terms.isEmpty else {
            return .json(CatalogBrowseResult(query: query,
                                             items: [],
                                             hits: [],
                                             rawCount: 0,
                                             sourceCount: 0,
                                             generatedAtEpoch: Int(Date().timeIntervalSince1970)))
        }

        let list = sources().filter(\.isEnabled)
        let cache = categoryCache
        let box = HostCatalogBox()
        let semaphore = DispatchSemaphore(value: 0)

        Task {
            let results = await withTaskGroup(of: CatalogBrowseEngine.SourceResult.self) { group in
                for source in list {
                    group.addTask {
                        guard let provider = CatalogProviders.provider(for: source.kind) else {
                            return CatalogBrowseEngine.SourceResult(source: source,
                                                                   items: [],
                                                                   hits: [],
                                                                   rawCount: 0)
                        }
                        let categories = await cache.categories(for: source, provider: provider)
                        return await CatalogBrowseEngine.browse(source: source,
                                                                provider: provider,
                                                                query: query,
                                                                categories: categories)
                    }
                }
                var all: [CatalogBrowseEngine.SourceResult] = []
                for await result in group { all.append(result) }
                return all
            }
            box.result = CatalogBrowseEngine.merge(results, query: query)
            semaphore.signal()
        }

        // 服务线程是同步的：这里等后台跑完，超时直接告诉客户端换本端直连。
        if semaphore.wait(timeout: .now() + 30) == .timedOut {
            return .error(504, "主机筛选超时，改由本机直连")
        }
        guard let result = box.result else {
            return .error(502, "筛选没有拿到结果")
        }
        return .json(result)
    }
}

private final class HostCatalogBox: @unchecked Sendable {
    var result: CatalogBrowseResult?
}

/// 分类树缓存：站点分类很少变，十分钟内复用，避免每次筛选都重新抓一遍。
private actor HostCatalogCategoryCache {
    private var store: [UUID: (date: Date, categories: [CatalogCategory])] = [:]
    private let ttl: TimeInterval = 600

    func categories(for source: CatalogSource, provider: CatalogProvider) async -> [CatalogCategory] {
        if let hit = store[source.id], Date().timeIntervalSince(hit.date) < ttl {
            return hit.categories
        }
        let live = (try? await provider.categories(source: CatalogProviders.enrich(source))) ?? []
        if !live.isEmpty { store[source.id] = (Date(), live) }
        return live
    }
}