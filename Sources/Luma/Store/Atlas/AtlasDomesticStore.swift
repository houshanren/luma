import Foundation
import Observation

/// 国内分区：与海外完全独立的一套状态。
/// 人物、标签、标题索引各自加载，筛选条件只在分区内生效。
@MainActor
@Observable
final class AtlasDomesticStore {
    static let shared = AtlasDomesticStore()

    private(set) var people: [AtlasPerson] = []
    private(set) var tags: [AtlasTagFacet] = []
    private(set) var titles: [AtlasDomesticTitle] = []
    private(set) var titleTotal = 0
    private(set) var isLoading = false
    private(set) var isLoadingTitles = false
    private(set) var selectedTag: String?
    private(set) var selectedTitle: String?
    private(set) var query = ""

    private var generation = 0
    private var titleOffset = 0
    private let titlePageSize = 80
    private let peopleLimit = 240

    func reload(query: String) {
        self.query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        generation &+= 1
        let gen = generation
        let keyword = self.query.isEmpty ? nil : self.query
        let tag = selectedTag
        let title = selectedTitle
        let peopleLimit = self.peopleLimit
        let titleLimit = titlePageSize
        isLoading = true
        Task {
            let payload = await run { db -> ([AtlasPerson], [AtlasDomesticTitle], Int) in
                (db.domesticPeople(keyword: keyword, tag: tag, title: title, limit: peopleLimit),
                 db.domesticTitles(keyword: keyword, offset: 0, limit: titleLimit),
                 db.domesticTitleTotal(keyword: keyword))
            }
            guard gen == generation else { return }
            if let payload {
                people = payload.0
                titles = payload.1
                titleTotal = payload.2
                titleOffset = payload.1.count
            }
            isLoading = false
        }
        loadTagsIfNeeded()
    }

    func loadTagsIfNeeded() {
        guard tags.isEmpty else { return }
        Task {
            let loaded = await run { $0.domesticTagCounts(limit: 120) } ?? []
            if !loaded.isEmpty { tags = loaded }
        }
    }

    func loadMoreTitles() {
        guard !isLoadingTitles, titleOffset < titleTotal else { return }
        isLoadingTitles = true
        let gen = generation
        let keyword = query.isEmpty ? nil : query
        let offset = titleOffset
        let limit = titlePageSize
        Task {
            let loaded = await run { db in
                db.domesticTitles(keyword: keyword, offset: offset, limit: limit)
            } ?? []
            guard gen == generation else { return }
            titles += loaded
            titleOffset += loaded.count
            isLoadingTitles = false
        }
    }

    func selectTag(_ tag: String) {
        selectedTag = selectedTag == tag ? nil : tag
        selectedTitle = nil
        reload(query: query)
    }

    func selectTitle(_ title: String) {
        selectedTitle = selectedTitle == title ? nil : title
        selectedTag = nil
        reload(query: query)
    }

    func clearFilters() {
        guard selectedTag != nil || selectedTitle != nil else { return }
        selectedTag = nil
        selectedTitle = nil
        reload(query: query)
    }

    private func run<T: Sendable>(_ body: @escaping @Sendable (AtlasDatabase) -> T) async -> T? {
        await Task.detached(priority: .userInitiated) {
            let db = AtlasDatabase()
            guard db.isAvailable else { return nil }
            return body(db)
        }.value
    }
}