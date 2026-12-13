import Foundation
import LumaHostCore
import Observation

/// 磁力搜索页的状态源：查询、七组筛选、排序结果与播放。
///
/// 网络请求走 `TorrentSearchService`（与主机 `/v1/torrent/search` 同一实现），
/// 排序 / 筛选 / 折叠全是纯函数，输入不变时结果稳定。
@MainActor
@Observable
final class TorrentSearchModel {
    static let shared = TorrentSearchModel()

    var query = ""
    /// nil = 全部源；否则是某个源的 id。
    var sourceFilter: String?
    var filters = TorrentSearchFilters() {
        didSet { rerank() }
    }

    private(set) var hits: [TorrentSearchHit] = []
    private(set) var groups: [TorrentVersionGroup] = []
    private(set) var errors: [TorrentSearchSourceError] = []
    private(set) var isLoading = false
    private(set) var hasSearched = false
    /// 已经翻到第几页（从 1 开始）。
    private(set) var page = 1
    /// 上一页还有结果：结果列表底部据此显示「加载更多」。
    private(set) var hasMore = false
    private(set) var isLoadingMore = false
    /// 最近搜成功的关键词：搜索页空态里当「发现」入口。
    private(set) var recentQueries = TorrentSearchHistory.load()

    @ObservationIgnored private let service = TorrentSearchService()
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var debounceTask: Task<Void, Never>?

    private init() {}

    var sourceOptions: [TorrentSearchSourceInfo] {
        service.availableSources()
    }

    var isEmptyResult: Bool {
        hasSearched && !isLoading && groups.isEmpty
    }

    /// 输入防抖 300ms。
    func scheduleSearch() {
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            await self?.search()
        }
    }

    func search() async {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        searchTask?.cancel()
        guard !keyword.isEmpty else {
            hits = []
            groups = []
            errors = []
            hasSearched = false
            isLoading = false
            hasMore = false
            page = 1
            return
        }
        isLoading = true
        page = 1
        let sources = TorrentPreferences.shared.customSources
        let sourceID = sourceFilter
        let task = Task { [weak self] in
            guard let self else { return }
            let response = await self.service.search(query: keyword,
                                                     sources: sources,
                                                     sourceID: sourceID,
                                                     page: 1)
            guard !Task.isCancelled else { return }
            self.hits = response.hits
            self.errors = response.errors
            self.isLoading = false
            self.hasSearched = true
            // 这一页有没有东西，决定底部还要不要「加载更多」。
            self.hasMore = !response.hits.isEmpty
            if !response.hits.isEmpty {
                TorrentSearchHistory.add(keyword)
                self.recentQueries = TorrentSearchHistory.load()
            }
            self.rerank()
        }
        searchTask = task
        await task.value
    }

    /// 列表滚到底时接着取下一页，结果追加在已有列表后面。
    func loadMore() async {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty, hasSearched, hasMore,
              !isLoading, !isLoadingMore else { return }
        isLoadingMore = true
        let next = page + 1
        let sources = TorrentPreferences.shared.customSources
        let sourceID = sourceFilter
        let response = await service.search(query: keyword,
                                            sources: sources,
                                            sourceID: sourceID,
                                            page: next)
        guard !Task.isCancelled else {
            isLoadingMore = false
            return
        }
        page = next
        isLoadingMore = false
        hasMore = !response.hits.isEmpty
        guard !response.hits.isEmpty else { return }
        append(response.hits, errors: response.errors)
    }

    /// 追加新一页：同一 infoHash / 同源同标题只留一条，避免翻页时重复。
    private func append(_ incoming: [TorrentSearchHit], errors newErrors: [TorrentSearchSourceError]) {
        var seenHashes = Set(hits.compactMap { $0.infoHash?.lowercased() })
        var seenTitles = Set(hits.map { "\($0.sourceID ?? "")|\($0.title.lowercased())" })
        var merged = hits
        for hit in incoming {
            if let hash = hit.infoHash?.lowercased(), !hash.isEmpty {
                guard seenHashes.insert(hash).inserted else { continue }
            } else {
                let key = "\(hit.sourceID ?? "")|\(hit.title.lowercased())"
                guard seenTitles.insert(key).inserted else { continue }
            }
            merged.append(hit)
        }
        hits = merged
        let known = Set(errors.map(\.sourceID))
        errors += newErrors.filter { !known.contains($0.sourceID) }
        rerank()
    }

    func clear() {
        query = ""
        hits = []
        groups = []
        errors = []
        hasSearched = false
        isLoading = false
        hasMore = false
        page = 1
    }

    /// 偏好 / 中字权重改了之后重排，不重新请求。
    func rerank() {
        let preferences = TorrentPreferences.shared
        let ranked = TorrentSearchRanking.rank(hits,
                                               query: query,
                                               filters: filters,
                                               preference: preferences.preference,
                                               chineseSubFirst: preferences.chineseSubFirst)
        groups = TorrentSearchRanking.group(ranked)
    }

    // MARK: - 播放 / 加入任务

    func play(_ hit: TorrentSearchHit, in store: LibraryStore) {
        open(hit, in: store, playNow: true)
    }

    /// 「加入任务」：只建下载任务，不打断当前正在看的内容。
    func addToTasks(_ hit: TorrentSearchHit, in store: LibraryStore) {
        open(hit, in: store, playNow: false)
    }

    private func open(_ hit: TorrentSearchHit, in store: LibraryStore, playNow: Bool) {
        if let magnet = hit.magnet, magnet.lowercased().hasPrefix("magnet:?") {
            if playNow {
                TorrentPlayback.shared.play(magnet: magnet, in: store)
            } else {
                TorrentPlayback.shared.add(magnet: magnet, in: store)
            }
            return
        }
        guard let url = hit.torrentURL else {
            store.showToast("这条结果没有可用的种子地址")
            return
        }
        store.showToast(playNow ? "正在取回种子…" : "正在取回种子，准备加入下载…")
        Task {
            do {
                var request = URLRequest(url: url)
                request.timeoutInterval = 15
                let (data, response) = try await URLSession.shared.data(for: request)
                if let http = response as? HTTPURLResponse,
                   !(200...299).contains(http.statusCode) {
                    throw TorrentSearchPlaybackError.http(http.statusCode)
                }
                guard data.count <= 8 * 1024 * 1024 else {
                    throw TorrentSearchPlaybackError.tooLarge
                }
                let temporary = FileManager.default.temporaryDirectory
                    .appendingPathComponent("luma-search-\(UUID().uuidString).torrent")
                try data.write(to: temporary)
                if playNow {
                    TorrentPlayback.shared.play(torrentFile: temporary, in: store)
                } else {
                    TorrentPlayback.shared.add(torrentFile: temporary, in: store)
                }
            } catch {
                store.showToast("种子下载失败：\(error.localizedDescription)")
            }
        }
    }

    // MARK: - 最近搜索

    /// 点「最近搜索」chip：写入关键词并立刻搜一次。
    func run(_ keyword: String) {
        query = keyword
        Task { await search() }
    }

    func clearHistory() {
        TorrentSearchHistory.clear()
        recentQueries = []
    }
}

/// 最近搜索：只记成功的关键词，最多 8 条，重复搜同一个词会提到最前。
enum TorrentSearchHistory {
    private static let key = "luma.torrent.searchHistory"
    private static let limit = 8

    static func load() -> [String] {
        UserDefaults.standard.stringArray(forKey: key) ?? []
    }

    static func add(_ keyword: String) {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var list = load().filter { $0.caseInsensitiveCompare(trimmed) != .orderedSame }
        list.insert(trimmed, at: 0)
        if list.count > limit { list = Array(list.prefix(limit)) }
        UserDefaults.standard.set(list, forKey: key)
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

private enum TorrentSearchPlaybackError: LocalizedError {
    case http(Int)
    case tooLarge

    var errorDescription: String? {
        switch self {
        case .http(let code): return "HTTP \(code)"
        case .tooLarge: return "种子文件超过 8 MB"
        }
    }
}