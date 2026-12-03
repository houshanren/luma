import Foundation
import LumaDomain

/// 内容渲染：把工具结果里「能看的」东西抽成模块内容卡。
/// 影院竖版海报、资源与频道横版卡；照片仍走缩略图条，避免重复。
extension LibraryStore {
    /// 一次工具结果最多展示 8 条，避免回答被卡片淹没。
    private static let previewLimit = 8

    func aiResultPreviews(for call: AIToolCall,
                          args: [String: Any],
                          result: AIToolExecution) -> [AIResultPreview] {
        let domain = Self.aiPreviewDomain(for: call, args: args)
        guard domain != .photo else { return [] }
        guard let data = result.json.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }

        var previews: [AIResultPreview] = []
        // 影院检索没有关键词时，先给一张匹配概览：已匹配 / 未匹配的占比。
        let query = (args["query"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if domain == .cinema, query.isEmpty, let stats = Self.cinemaMatchStats(root) {
            previews.append(stats)
        }

        var items: [[String: Any]] = []
        Self.collectPreviewItems(from: root, into: &items)
        var seen = Set<String>()
        for item in items {
            guard let title = Self.previewTitle(item), !title.isEmpty else { continue }
            let key = domain.rawValue + "|" + title
            guard seen.insert(key).inserted else { continue }
            let kind = Self.previewKind(domain: domain, item: item)
            previews.append(AIResultPreview(domain: domain,
                                            title: title,
                                            subtitle: Self.previewSubtitle(item),
                                            imageURL: Self.previewImage(item),
                                            targetID: Self.previewID(item),
                                            sourceID: Self.string(item["source_id"]),
                                            kind: kind,
                                            badge: Self.previewBadge(item, kind: kind),
                                            metaRows: Self.previewMetaRows(kind: kind, item: item),
                                            progress: Self.previewProgress(item)))
            if previews.count >= Self.previewLimit { break }
        }
        return previews
    }

    /// 点击结果卡：跳到对应模块，能定位到具体条目时直接把详情带过去。
    func openAIPreview(_ preview: AIResultPreview) {
        switch preview.domain {
        case .cinema:
            openCinemaPreview(preview)
        case .networkCinema:
            openAINetworkCinemaPreview(preview)
        case .catalog:
            openAICatalogPreview(preview)
        case .tv:
            sidebarItem = .iptv
        case .photo:
            if let id = preview.photoID {
                openViewer(id)
            }
        }
    }

    /// 网络资源结果卡：直接进入所属源的该条目详情，而不是只停在资源总览。
    private func openAICatalogPreview(_ preview: AIResultPreview) {
        guard let resolved = aiCatalogItem(for: preview) else {
            sidebarItem = .catalogSources
            return
        }
        // 进入频道页会重置内联详情，必须走「待打开条目」由页面自己消费。
        catalogModel.pendingInlineItem = resolved.item
        catalogModel.focus(resolved.sourceID)
        navigate(to: .catalogSource(resolved.sourceID))
    }

    /// 网络影院结果卡：切到条目的源与电影 / 剧集分页，并带上详情。
    private func openAINetworkCinemaPreview(_ preview: AIResultPreview) {
        guard let resolved = aiCatalogItem(for: preview),
              let source = catalogModel.cinemaSources.first(where: { $0.id == resolved.sourceID }) else {
            sidebarItem = .networkCinema
            return
        }
        let isTV = NetworkCinemaModel.guessIsTV(resolved.item)
        networkCinemaSourceID = resolved.sourceID
        networkCinemaTab = isTV ? .shows : .movies
        networkCinemaPendingItem = NetworkCinemaItem(source: source,
                                                    item: resolved.item,
                                                    isTV: isTV)
        navigate(to: .networkCinema)
    }

    /// 结果卡只带条目 id 与来源 UUID：回到 AI 检索缓存或当前列表里取完整条目。
    private func aiCatalogItem(for preview: AIResultPreview) -> (sourceID: UUID, item: CatalogItem)? {
        guard let sourceRaw = preview.sourceID,
              let sourceID = UUID(uuidString: sourceRaw),
              let itemID = preview.targetID else { return nil }
        if let hit = aiCatalogCandidates["\(sourceRaw)|\(itemID)"] { return hit }
        for hit in aiUnifiedSearchHits {
            switch hit.payload {
            case .catalogItem(let sid, let item) where item.id == itemID:
                return (sid, item)
            case .networkCinemaItem(let sid, let item, _) where item.id == itemID:
                return (sid, item)
            default:
                continue
            }
        }
        if let item = catalogModel.items.first(where: { $0.id == itemID }) {
            return (sourceID, item)
        }
        if let item = catalogModel.inlineDetailItem, item.id == itemID {
            return (sourceID, item)
        }
        return nil
    }

    /// 照片结果「在网格中查看」：回到照片所属图库的网格，选中这批结果并定位到第一张。
    func revealAIPhotosInGrid(_ ids: [UUID]) {
        guard let first = ids.first else { return }
        if localPhoto(id: first) != nil {
            navigate(to: .library)
        } else if systemPhoto(id: first) != nil || isSystemPhotoID(first) {
            navigate(to: .systemLibrary)
        } else if cloudPhoto(id: first) != nil,
                  let mount = currentCloudMountID ?? cloudMounts.first?.id {
            navigate(to: .cloudMount(mount))
        } else {
            return
        }
        selection = Set(ids)
        selectionAnchorID = first
        // 页面刚切过去时照片窗口可能还在重建，下一拍再定位。
        DispatchQueue.main.async { [weak self] in
            self?.revealInWindow(first)
        }
    }

    // MARK: - 落点

    /// 影院结果卡：影片进影片详情、剧集进剧集详情，找不到条目才退回影院首页。
    private func openCinemaPreview(_ preview: AIResultPreview) {
        guard let raw = preview.targetID else {
            navigate(to: .cinema)
            return
        }
        if let uuid = UUID(uuidString: raw),
           let (scope, entry) = cinemaEntryMatch(uuid) {
            activateCinemaScope(scope)
            navigate(to: cinemaSidebarItem(for: scope))
            pendingCinemaDetail = .entry(entry)
            return
        }
        if let (scope, series) = cinemaSeriesMatch(raw) {
            activateCinemaScope(scope)
            navigate(to: cinemaSidebarItem(for: scope))
            pendingCinemaDetail = .series(series)
            return
        }
        navigate(to: .cinema)
    }

    private func cinemaSidebarItem(for scope: CinemaScope) -> SidebarItem {
        switch scope {
        case .local: return .cinema
        case .mount(let id): return .cloudCinema(id)
        case .allMounts: return .cloudCinemaAll
        }
    }

    /// 先查当前影院，再查其它网盘影院：AI 检索可能跨作用域。
    private func cinemaScopesForLookup() -> [CinemaScope] {
        [cinemaActiveScope] + cinemaIndexes.keys.filter { $0 != cinemaActiveScope }
    }

    private func cinemaEntryMatch(_ id: UUID) -> (CinemaScope, CinemaEntry)? {
        for scope in cinemaScopesForLookup() {
            if let entry = cinemaEntries(for: scope)[id] { return (scope, entry) }
        }
        return nil
    }

    private func cinemaSeriesMatch(_ seriesID: String) -> (CinemaScope, CinemaSeries)? {
        for scope in cinemaScopesForLookup() {
            guard let sample = cinemaEntries(for: scope).values.first(where: {
                $0.kind == .tv && cinemaSeriesKey(for: $0) == seriesID
            }) else { continue }
            // 未识别的剧单独聚合，按样本条目的匹配状态取对应那一套。
            if let series = cinemaSeries(for: scope, matched: sample.matched)
                .first(where: { $0.id == seriesID }) {
                return (scope, series)
            }
        }
        return nil
    }

    // MARK: - 解析

    /// 能力面：search / operate / play 先用参数判断归属模块，再退回旧工具名规则。
    static func aiPreviewDomain(for call: AIToolCall, args: [String: Any]) -> AIResultDomain {
        switch call.name {
        case "search":
            let sources = Set(AILibraryTools.stringArray(args["sources"]).map { $0.lowercased() })
            let kinds = Set(AILibraryTools.stringArray(args["kinds"]).map { $0.lowercased() })
            if sources.contains("tv") || kinds.contains("channel") || kinds.contains("program") {
                return .tv
            }
            if sources.contains("network_cinema") || kinds.contains("network_cinema") {
                return .networkCinema
            }
            if sources.contains("catalog") || kinds.contains("catalog_item") {
                return .catalog
            }
            if sources.contains("cinema") || sources.contains("metadata")
                || !kinds.isDisjoint(with: ["cinema", "movie", "series", "candidate"]) {
                return .cinema
            }
            return .photo
        case "operate":
            let id = LibraryStore.aiActionID(for: call)
            if id.hasPrefix("tv.") { return .tv }
            if id.hasPrefix("network_cinema.") { return .networkCinema }
            if id.hasPrefix("catalog.") { return .catalog }
            if id.hasPrefix("cinema.") { return .cinema }
            return .photo
        case "play":
            guard let target = AILibraryTools.string(args["target"]),
                  let ref = AIRef(rawValue: target) else { return .photo }
            switch ref.kind {
            case .channel, .program, .tvSource: return .tv
            case .cinema, .series: return .cinema
            case .catalog: return .catalog
            case .networkCinema, .networkCinemaSource: return .networkCinema
            default: return .photo
            }
        default:
            return aiPreviewDomain(for: call.name)
        }
    }

    static func aiPreviewDomain(for name: String) -> AIResultDomain {
        if name.contains("network_cinema") { return .networkCinema }
        if name.hasPrefix("tv_") || name.contains("_tv_") { return .tv }
        if name.contains("catalog") { return .catalog }
        if name.contains("cinema") { return .cinema }
        if name == "resume_watching" { return .cinema }
        return .photo
    }

    private static let previewArrayKeys: Set<String> = [
        "items", "results", "list", "movies", "series", "channels",
        "candidates", "videos", "entries", "matches", "records", "programs"
    ]

    /// 只装上下文、不属于结果本身的容器，递归时直接跳过，避免把影院名渲染成一张卡。
    private static let ignoredContainerKeys: Set<String> = ["scope", "meta", "stats"]

    private static let titleKeys = [
        "title", "name", "display_name", "displayName", "filename",
        "original_name", "channel_name", "show_title"
    ]

    private static func collectPreviewItems(from object: Any,
                                            into items: inout [[String: Any]],
                                            depth: Int = 0) {
        guard depth < 3, items.count < 60 else { return }
        if let dict = object as? [String: Any] {
            if previewTitle(dict) != nil {
                items.append(dict)
            }
            for (key, value) in dict {
                if ignoredContainerKeys.contains(key) { continue }
                if let array = value as? [Any] {
                    if previewArrayKeys.contains(key) {
                        // 节目单的频道名挂在父级，向下补进每条节目，卡片才能显示「频道 · 时段」。
                        let parentChannel = string(dict["channel"])
                        for element in array {
                            guard var item = element as? [String: Any] else { continue }
                            if key == "programs", item["channel_name"] == nil, let parentChannel {
                                item["channel_name"] = parentChannel
                            }
                            if previewTitle(item) != nil {
                                items.append(item)
                            } else {
                                collectPreviewItems(from: item, into: &items, depth: depth + 1)
                            }
                        }
                    } else {
                        collectPreviewItems(from: value, into: &items, depth: depth + 1)
                    }
                } else if let nested = value as? [String: Any] {
                    collectPreviewItems(from: nested, into: &items, depth: depth + 1)
                }
            }
            return
        }
        if let array = object as? [Any] {
            for element in array {
                collectPreviewItems(from: element, into: &items, depth: depth + 1)
            }
        }
    }

    private static func string(_ any: Any?) -> String? {
        switch any {
        case let value as String:
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        case let value as NSNumber:
            return value.stringValue
        default:
            return nil
        }
    }

    private static func int(_ any: Any?) -> Int? {
        switch any {
        case let value as Int:
            return value
        case let value as Double:
            return Int(value)
        case let value as NSNumber:
            return value.intValue
        case let value as String:
            return Int(value)
        default:
            return nil
        }
    }

    private static func bool(_ any: Any?) -> Bool? {
        switch any {
        case let value as Bool:
            return value
        case let value as NSNumber:
            return value.boolValue
        case let value as String:
            return value == "true" || value == "1"
        default:
            return nil
        }
    }

    private static func previewTitle(_ item: [String: Any]) -> String? {
        for key in titleKeys {
            if let value = string(item[key]) { return value }
        }
        return nil
    }

    private static func previewSubtitle(_ item: [String: Any]) -> String {
        var parts: [String] = []
        if let start = string(item["start"]), let end = string(item["end"]) {
            let time = "\(start)–\(end)"
            if let channel = string(item["channel_name"]) ?? string(item["channel"]) {
                parts.append("\(channel) · \(time)")
            } else {
                parts.append(time)
            }
        }
        if let year = string(item["year"]) {
            parts.append(year)
        }
        if let season = string(item["season"]), let episode = string(item["episode"]) {
            parts.append("S\(season)E\(episode)")
        } else if let episode = string(item["episode"]) {
            parts.append("第 \(episode) 集")
        }
        if let rating = item["rating"] as? Double, rating > 0 {
            parts.append(String(format: "★ %.1f", rating))
        } else if let rating = item["rating"] as? Int, rating > 0 {
            parts.append("★ \(rating)")
        }
        if parts.isEmpty, let kind = string(item["type"]) ?? string(item["kind"]) {
            parts.append(kind)
        }
        if parts.isEmpty, let group = string(item["group"]) ?? string(item["source"]) {
            parts.append(group)
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - 版式数据

    private static func previewKind(domain: AIResultDomain,
                                    item: [String: Any]) -> AIResultPreviewKind? {
        if string(item["start"]) != nil || string(item["end"]) != nil { return .program }
        if domain == .tv || domain == .catalog { return .channel }
        // 只有带季 / 集总数的聚合结果才是剧集卡；单集仍按影片卡展示海报与元数据。
        if item["season_count"] != nil || item["episode_count"] != nil { return .series }
        if domain == .cinema || domain == .networkCinema { return .movie }
        return nil
    }

    private static func previewBadge(_ item: [String: Any],
                                     kind: AIResultPreviewKind?) -> String? {
        switch kind {
        case .program?:
            if bool(item["live"]) == true { return "直播" }
            return bool(item["catch_up"]) == true ? "回看" : "节目"
        case .series?:
            return "剧集"
        case .movie?:
            return string(item["kind"]) == "tv" ? "剧集" : "影片"
        default:
            return nil
        }
    }

    private static func previewMetaRows(kind: AIResultPreviewKind?,
                                        item: [String: Any]) -> [AIResultMetaRow]? {
        var rows: [AIResultMetaRow] = []
        switch kind {
        case .movie?:
            if let matched = bool(item["matched"]) {
                rows.append(AIResultMetaRow(key: "匹配",
                                            value: matched ? "已匹配" : "未匹配",
                                            tone: matched ? .ok : .warn))
            }
            if let resolution = string(item["resolution"]) {
                rows.append(AIResultMetaRow(key: "片源", value: resolution))
            }
            if let folder = string(item["folder"]) {
                rows.append(AIResultMetaRow(key: "位置", value: folder))
            }
            if let state = string(item["watch_state"]) {
                rows.append(AIResultMetaRow(key: "状态",
                                            value: watchTitle(state),
                                            tone: watchTone(state)))
            }
        case .series?:
            var scale: [String] = []
            if let seasons = int(item["season_count"]), seasons > 0 {
                scale.append("\(seasons) 季")
            }
            if let episodes = int(item["episode_count"]), episodes > 0 {
                scale.append("\(episodes) 集")
            }
            if !scale.isEmpty {
                rows.append(AIResultMetaRow(key: "规模", value: scale.joined(separator: " · ")))
            }
            if let state = string(item["watch_state"]) {
                rows.append(AIResultMetaRow(key: "状态",
                                            value: watchTitle(state),
                                            tone: watchTone(state)))
            }
        case .channel?:
            if let group = string(item["group"]) {
                rows.append(AIResultMetaRow(key: "分组", value: group))
            }
            if let quality = string(item["quality"]) {
                rows.append(AIResultMetaRow(key: "清晰度", value: quality))
            }
            if let region = string(item["region"]) {
                rows.append(AIResultMetaRow(key: "地区", value: region))
            }
            if let source = string(item["source"]) {
                rows.append(AIResultMetaRow(key: "来源", value: source))
            }
        default:
            break
        }
        return rows.isEmpty ? nil : Array(rows.prefix(4))
    }

    private static func previewProgress(_ item: [String: Any]) -> Double? {
        if let percent = int(item["progress_percent"]), percent > 0 {
            return min(1, Double(percent) / 100)
        }
        if let percent = int(item["percent"]), percent > 0 {
            return min(1, Double(percent) / 100)
        }
        return nil
    }

    private static func watchTitle(_ raw: String) -> String {
        switch raw {
        case "finished": return "已看完"
        case "inProgress": return "进行中"
        default: return "未看"
        }
    }

    private static func watchTone(_ raw: String) -> AIResultTone {
        switch raw {
        case "finished": return .normal
        case "inProgress": return .ok
        default: return .warn
        }
    }

    /// 影院检索总览：总量、已匹配、未匹配。
    private static func cinemaMatchStats(_ root: [String: Any]) -> AIResultPreview? {
        guard let total = int(root["total"]), total > 0 else { return nil }
        let matched = min(total, int(root["matched"]) ?? 0)
        let unmatched = max(0, int(root["unmatched"]) ?? (total - matched))
        guard unmatched > 0 else { return nil }
        var stats = [AIResultStat(label: "已匹配",
                                  value: "\(matched)",
                                  fraction: Double(matched) / Double(total),
                                  tone: .ok)]
        stats.append(AIResultStat(label: "未匹配",
                                  value: "\(unmatched)",
                                  fraction: Double(unmatched) / Double(total),
                                  tone: .warn))
        return AIResultPreview(domain: .cinema,
                               title: "影院匹配概览",
                               subtitle: "共 \(total) 个视频",
                               kind: .stats,
                               stats: stats)
    }

    private static let imageKeys = [
        "poster_url", "posterURL", "poster", "artwork_url", "artworkURL",
        "cover", "cover_url", "logo", "logo_url", "image", "image_url"
    ]

    private static func previewImage(_ item: [String: Any]) -> String? {
        for key in imageKeys {
            guard let raw = string(item[key]) else { continue }
            if raw.hasPrefix("http://") || raw.hasPrefix("https://") {
                return raw
            }
            if raw.hasPrefix("/") {
                return URL(fileURLWithPath: raw).absoluteString
            }
        }
        return nil
    }

    private static func previewID(_ item: [String: Any]) -> String? {
        for key in ["id", "item_id", "series_id", "uuid", "target_id", "channel_id", "photo_id"] {
            if let value = string(item[key]) { return value }
        }
        return nil
    }
}
