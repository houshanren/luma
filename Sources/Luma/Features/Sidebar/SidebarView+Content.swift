import SwiftUI
import LumaContentCore
import LumaSourceKit

/// 聚合视角的侧边栏：一级是内容类型（图片 / 视频 / 影院 / 资源 / 电视），
/// 二级只描述内容本身——媒体形态、内容场景、内容理解、时间与整理。
///
/// 这里**不出现来源**：图库、网盘、微信只是内容的存放位置，
/// 要按来源浏览请切到「来源」视角。规则见 docs/design/sidebar-content-aggregate-2026-12.md。
/// 与来源视角共用同一套行组件与分区头：图标列、字号、行高、悬停与选中态完全一致。
extension SidebarView {
    @ViewBuilder
    var contentAggregateSections: some View {
        // 与来源视角一致：模块关掉后对应的一级分区整段消失。
        if showCloudModule || showLocalModule {
            photosAggregateSection
            videosAggregateSection
        }
        if showCloudModule || showCinemaModule {
            cinemaAggregateSection
        }
        if showCatalogModule {
            resourcesAggregateSection
        }
        if showTelevision {
            televisionAggregateSection
        }
    }

    // MARK: - 图片

    @ViewBuilder
    private var photosAggregateSection: some View {
        let axis = SidebarContentAxis.photos
        sectionHeader(axis.title,
                      key: axis.sectionKey,
                      topPadding: 8,
                      isModule: true,
                      navigateTo: .aggregatePhotos(.all))
        if !isCollapsed(axis.sectionKey) {
            let counts = store.aggregateCounts
            aggregateRow(title: "全部图片", icon: "photo.stack", count: counts.photoTotal,
                         active: store.sidebarItem == .aggregatePhotos(.all)) {
                store.navigate(to: .aggregatePhotos(.all))
            }
            ForEach(photoFormRows) { row in
                aggregateFilterRow(row, videos: false)
            }
            if !photoSceneRows.isEmpty {
                aggregateGroupHeader("内容场景", key: "agg.photos.scenes")
                if !isCollapsed("agg.photos.scenes") {
                    ForEach(photoSceneRows) { row in
                        aggregateFilterRow(row, videos: false)
                    }
                    weChatMonthRows(counts: counts)
                }
            }
            if !counts.years(videos: false).isEmpty {
                aggregateGroupHeader("时间", key: "agg.photos.time")
                if !isCollapsed("agg.photos.time") {
                    ForEach(counts.years(videos: false), id: \.self) { year in
                        aggregateRow(title: String(year),
                                     icon: "calendar",
                                     count: store.aggregateCount(year: year, videos: false),
                                     indent: 18,
                                     active: store.sidebarItem == .aggregatePhotos(.year(year))) {
                            store.navigate(to: .aggregatePhotos(.year(year)))
                        }
                    }
                }
            }
            if counts.photoTotal == 0 {
                aggregateHint("图库与接入的存储里还没有图片")
            }
        }
    }

    /// 图片的媒体形态：只列有内容的类型，形态之间是并列关系，不再分组。
    private var photoFormRows: [AggregateFilterRowSpec] {
        let order: [MediaTypeKey] = [.screenshots, .panoramas, .animated, .raws,
                                     .livePhotos, .portraits, .selfies, .bursts, .longExposure]
        return order.compactMap { key in
            let count = store.aggregateMediaCount(key)
            guard count > 0 else { return nil }
            return AggregateFilterRowSpec(id: key.rawValue,
                                          title: key.title,
                                          icon: key.icon,
                                          count: count,
                                          filter: .mediaType(key.rawValue))
        }
    }

    /// 微信目录识别出的内容场景：聊天图片 / 朋友圈 / 微信收藏。
    private var photoSceneRows: [AggregateFilterRowSpec] {
        let order: [WeChatLocalSource] = [.chatImages, .moments, .favorites]
        return order.compactMap { source in
            let count = store.aggregateCount(weChat: source, videos: false)
            guard count > 0 else { return nil }
            return AggregateFilterRowSpec(id: "wx.\(source.rawValue)",
                                          title: source.title,
                                          icon: source.symbol,
                                          count: count,
                                          filter: .weChat(source.rawValue))
        }
    }

    /// 「聊天图片 · 按月」：微信独有的归档月，挂在聊天图片下面。
    @ViewBuilder
    private func weChatMonthRows(counts: AggregatePhotoCounts) -> some View {
        if !counts.weChatMonths.isEmpty {
            let key = "agg.photos.wechat.months"
            SidebarSectionHeader(title: "聊天图片 · 按月（\(counts.weChatMonths.count) 个月）",
                                 collapsed: isCollapsed(key),
                                 active: false,
                                 topPadding: 4,
                                 indent: 18,
                                 isModule: false,
                                 onOpen: nil,
                                 onToggle: {
                                     withAnimation(settings.motion.layout) { toggleSection(key) }
                                 },
                                 menu: { EmptyView() })
            if !isCollapsed(key) {
                ForEach(counts.weChatMonths) { item in
                    aggregateRow(title: item.month,
                                 icon: "calendar",
                                 count: item.count,
                                 indent: 36,
                                 active: store.sidebarItem == .aggregatePhotos(.weChatMonth(item.month))) {
                        store.navigate(to: .aggregatePhotos(.weChatMonth(item.month)))
                    }
                }
            }
        }
    }

    // MARK: - 视频

    @ViewBuilder
    private var videosAggregateSection: some View {
        let axis = SidebarContentAxis.videos
        sectionHeader(axis.title,
                      key: axis.sectionKey,
                      topPadding: 8,
                      isModule: true,
                      navigateTo: .aggregateVideos(.all))
        if !isCollapsed(axis.sectionKey) {
            let counts = store.aggregateCounts
            aggregateRow(title: "全部视频", icon: "video", count: counts.videoTotal,
                         active: store.sidebarItem == .aggregateVideos(.all)) {
                store.navigate(to: .aggregateVideos(.all))
            }
            ForEach(videoFormRows) { row in
                aggregateFilterRow(row, videos: true)
            }
            let durationRows = VideoDurationBucket.allCases.compactMap { bucket -> AggregateFilterRowSpec? in
                let count = store.aggregateCount(duration: bucket)
                guard count > 0 else { return nil }
                return AggregateFilterRowSpec(id: bucket.rawValue, title: bucket.title,
                                              icon: "timer", count: count,
                                              filter: .duration(bucket.rawValue))
            }
            if !durationRows.isEmpty {
                aggregateGroupHeader("时长", key: "agg.videos.duration")
                if !isCollapsed("agg.videos.duration") {
                    ForEach(durationRows) { row in
                        aggregateFilterRow(row, videos: true, indent: 18)
                    }
                }
            }
            let resolutionRows = VideoResolutionBucket.allCases.compactMap { bucket -> AggregateFilterRowSpec? in
                let count = store.aggregateCount(resolution: bucket)
                guard count > 0 else { return nil }
                return AggregateFilterRowSpec(id: bucket.rawValue, title: bucket.title,
                                              icon: "4k.tv", count: count,
                                              filter: .resolution(bucket.rawValue))
            }
            if !resolutionRows.isEmpty {
                aggregateGroupHeader("画质", key: "agg.videos.quality")
                if !isCollapsed("agg.videos.quality") {
                    ForEach(resolutionRows) { row in
                        aggregateFilterRow(row, videos: true, indent: 18)
                    }
                }
            }
            if !counts.years(videos: true).isEmpty {
                aggregateGroupHeader("时间", key: "agg.videos.time")
                if !isCollapsed("agg.videos.time") {
                    ForEach(counts.years(videos: true), id: \.self) { year in
                        aggregateRow(title: String(year),
                                     icon: "calendar",
                                     count: store.aggregateCount(year: year, videos: true),
                                     indent: 18,
                                     active: store.sidebarItem == .aggregateVideos(.year(year))) {
                            store.navigate(to: .aggregateVideos(.year(year)))
                        }
                    }
                }
            }
            if counts.videoTotal == 0 {
                aggregateHint("图库与接入的存储里还没有视频")
            }
        }
    }

    /// 视频的形态：录屏 / 聊天视频 / 慢动作 / 延时 / 电影效果 / 空间。
    private var videoFormRows: [AggregateFilterRowSpec] {
        var rows: [AggregateFilterRowSpec] = []
        for key in [MediaTypeKey.screenRecordings, .slowMotion, .timelapse, .cinematic, .spatial] {
            let count = store.aggregateMediaCount(key)
            guard count > 0 else { continue }
            rows.append(AggregateFilterRowSpec(id: key.rawValue, title: key.title,
                                               icon: key.icon, count: count,
                                               filter: .mediaType(key.rawValue)))
        }
        let chatVideos = store.aggregateCount(weChat: .chatVideos, videos: true)
        if chatVideos > 0 {
            rows.insert(AggregateFilterRowSpec(id: "wx.chatVideos",
                                               title: WeChatLocalSource.chatVideos.title,
                                               icon: WeChatLocalSource.chatVideos.symbol,
                                               count: chatVideos,
                                               filter: .weChat(WeChatLocalSource.chatVideos.rawValue)),
                        at: min(1, rows.count))
        }
        return rows
    }

    // MARK: - 影院

    /// 影院是字段最全的一档：二级直接复用影院自己的筛选枚举（形态 / 观看 / 年代 / 类型 / 评分 / 片长 / 画质 / 规格 / 地区）。
    @ViewBuilder
    private var cinemaAggregateSection: some View {
        let axis = SidebarContentAxis.cinema
        sectionHeader(axis.title,
                      key: axis.sectionKey,
                      topPadding: 8,
                      isModule: true,
                      navigateTo: .cloudCinemaAll,
                      beforeNavigate: { applyCinemaFacet(nil) })
        if !isCollapsed(axis.sectionKey) {
            let facets = store.cinemaFacetCounts()
            aggregateRow(title: "全部影片",
                         icon: "film.stack",
                         count: facets.total,
                         active: store.sidebarItem == .cloudCinemaAll && cinemaFacetSelection == nil,
                         help: "全部网盘里刮削出的电影与剧集") {
                applyCinemaFacet(nil)
            }
            if facets.movies > 0 {
                aggregateRow(title: "电影", icon: "film", count: facets.movies,
                             active: cinemaFacetSelection == "kind:movie") {
                    applyCinemaFacet("kind:movie")
                }
            }
            if facets.series > 0 {
                aggregateRow(title: "电视剧", icon: "tv", count: facets.series,
                             active: cinemaFacetSelection == "kind:tv") {
                    applyCinemaFacet("kind:tv")
                }
            }
            ForEach(CinemaWatchFilter.allCases) { option in
                let count = facets.watch[option] ?? 0
                if count > 0 {
                    aggregateRow(title: option.title, icon: cinemaWatchSymbol(option), count: count,
                                 active: cinemaFacetSelection == "watch:\(option.rawValue)") {
                        applyCinemaFacet("watch:\(option.rawValue)")
                    }
                }
            }
            cinemaYearRows(facets)
            cinemaGenreRows(facets)
            if !facets.ratings.isEmpty {
                aggregateGroupHeader("评分", key: "agg.cinema.ratings")
                if !isCollapsed("agg.cinema.ratings") {
                    ForEach(CinemaRatingFilter.allCases) { option in
                        let count = facets.ratings[option] ?? 0
                        if count > 0 {
                            aggregateRow(title: option.title, icon: "star", count: count, indent: 18,
                                         active: cinemaFacetSelection == "rating:\(option.rawValue)") {
                                applyCinemaFacet("rating:\(option.rawValue)")
                            }
                        }
                    }
                }
            }
            if !facets.runtimes.isEmpty {
                aggregateGroupHeader("片长", key: "agg.cinema.runtimes")
                if !isCollapsed("agg.cinema.runtimes") {
                    ForEach(CinemaRuntimeFilter.allCases) { option in
                        let count = facets.runtimes[option] ?? 0
                        if count > 0 {
                            aggregateRow(title: option.title, icon: "clock", count: count, indent: 18,
                                         active: cinemaFacetSelection == "runtime:\(option.rawValue)") {
                                applyCinemaFacet("runtime:\(option.rawValue)")
                            }
                        }
                    }
                }
            }
            if !facets.resolutions.isEmpty {
                aggregateGroupHeader("画质", key: "agg.cinema.resolutions")
                if !isCollapsed("agg.cinema.resolutions") {
                    ForEach(CinemaResolutionFilter.allCases) { option in
                        let count = facets.resolutions[option] ?? 0
                        if count > 0 {
                            aggregateRow(title: option.title, icon: "4k.tv", count: count, indent: 18,
                                         active: cinemaFacetSelection == "resolution:\(option.rawValue)") {
                                applyCinemaFacet("resolution:\(option.rawValue)")
                            }
                        }
                    }
                }
            }
            if !facets.specs.isEmpty {
                aggregateGroupHeader("规格", key: "agg.cinema.specs")
                if !isCollapsed("agg.cinema.specs") {
                    ForEach(CinemaSpecFilter.allCases) { option in
                        let count = facets.specs[option] ?? 0
                        if count > 0 {
                            aggregateRow(title: option.title, icon: "sparkles.tv", count: count, indent: 18,
                                         active: cinemaFacetSelection == "spec:\(option.rawValue)") {
                                applyCinemaFacet("spec:\(option.rawValue)")
                            }
                        }
                    }
                }
            }
            cinemaCountryRows(facets)
            aggregateRow(title: "在线影院",
                         icon: "play.rectangle.on.rectangle",
                         count: catalog.enabledCinemaSources.count,
                         active: store.sidebarItem == .networkCinema && store.networkCinemaSourceID == nil,
                         help: "全部在线影视源（苹果 CMS 等）") {
                store.networkCinemaSourceID = nil
                store.navigate(to: .networkCinema)
            }
            if facets.total == 0 {
                aggregateHint("接入的存储里还没有刮削出的影片")
            }
        }
    }

    @ViewBuilder
    private func cinemaYearRows(_ facets: CinemaFacetCounts) -> some View {
        if !facets.years.isEmpty {
            aggregateGroupHeader("年代", key: "agg.cinema.years")
            if !isCollapsed("agg.cinema.years") {
                ForEach(facets.years.prefix(20)) { item in
                    aggregateRow(title: item.name, icon: "calendar", count: item.count, indent: 18,
                                 active: cinemaFacetSelection == "year:\(item.name)") {
                        applyCinemaFacet("year:\(item.name)")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func cinemaGenreRows(_ facets: CinemaFacetCounts) -> some View {
        if !facets.genres.isEmpty {
            aggregateGroupHeader("类型", key: "agg.cinema.genres")
            if !isCollapsed("agg.cinema.genres") {
                ForEach(facets.genres.prefix(20)) { item in
                    aggregateRow(title: item.name, icon: "theatermasks", count: item.count, indent: 18,
                                 active: cinemaFacetSelection == "genre:\(item.name)") {
                        applyCinemaFacet("genre:\(item.name)")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func cinemaCountryRows(_ facets: CinemaFacetCounts) -> some View {
        if !facets.countries.isEmpty {
            aggregateGroupHeader("地区", key: "agg.cinema.countries")
            if !isCollapsed("agg.cinema.countries") {
                ForEach(facets.countries.prefix(20)) { item in
                    aggregateRow(title: item.name, icon: "globe", count: item.count, indent: 18,
                                 active: cinemaFacetSelection == "country:\(item.name)") {
                        applyCinemaFacet("country:\(item.name)")
                    }
                }
            }
        }
    }

    private func cinemaWatchSymbol(_ filter: CinemaWatchFilter) -> String {
        switch filter {
        case .unwatched: return "circle"
        case .inProgress: return "play.circle"
        case .finished: return "checkmark.circle"
        }
    }

    /// 当前选中的影院二级项：所有筛选组里恰好只有一项被选中时返回它的键，否则 nil。
    private var cinemaFacetSelection: String? {
        guard store.cinemaTypeFilterID == nil,
              store.cinemaLanguages.isEmpty,
              store.cinemaSmartHighRated == false,
              store.cinemaSmartRecent == false,
              store.cinemaFavoritesOnly == false,
              store.cinemaActiveListID == nil else { return nil }
        let groups = [store.cinemaYears.count, store.cinemaGenres.count,
                      store.cinemaKindFilters.count, store.cinemaCountries.count,
                      store.cinemaRuntimeFilters.count, store.cinemaRatingFilters.count,
                      store.cinemaResolutions.count, store.cinemaSpecFilters.count,
                      store.cinemaWatchFilters.count]
        guard groups.reduce(0, +) == 1 else { return nil }
        if let year = store.cinemaYears.first { return "year:\(year)" }
        if let genre = store.cinemaGenres.first { return "genre:\(genre)" }
        if let kind = store.cinemaKindFilters.first { return "kind:\(kind.rawValue)" }
        if let country = store.cinemaCountries.first { return "country:\(country)" }
        if let runtime = store.cinemaRuntimeFilters.first { return "runtime:\(runtime.rawValue)" }
        if let rating = store.cinemaRatingFilters.first { return "rating:\(rating.rawValue)" }
        if let resolution = store.cinemaResolutions.first { return "resolution:\(resolution.rawValue)" }
        if let spec = store.cinemaSpecFilters.first { return "spec:\(spec.rawValue)" }
        if let watch = store.cinemaWatchFilters.first { return "watch:\(watch.rawValue)" }
        return nil
    }

    /// 点影院二级行：先清空所有组，再只设这一项，然后进入聚合影院。
    /// `nil` 表示「全部影片」。
    private func applyCinemaFacet(_ selection: String?) {
        store.cinemaYears = []
        store.cinemaGenres = []
        store.cinemaKindFilters = []
        store.cinemaCountries = []
        store.cinemaLanguages = []
        store.cinemaTypeFilterID = nil
        store.cinemaRuntimeFilters = []
        store.cinemaRatingFilters = []
        store.cinemaResolutions = []
        store.cinemaSpecFilters = []
        store.cinemaWatchFilters = []
        store.cinemaSmartHighRated = false
        store.cinemaSmartRecent = false
        store.cinemaFavoritesOnly = false
        store.cinemaActiveListID = nil
        if let selection {
            let parts = selection.split(separator: ":", maxSplits: 1).map(String.init)
            let value = parts.count > 1 ? parts[1] : ""
            switch parts.first {
            case "year": if let year = Int(value) { store.cinemaYears = [year] }
            case "genre": store.cinemaGenres = [value]
            case "kind": if let kind = CinemaMediaKind(rawValue: value) { store.cinemaKindFilters = [kind] }
            case "country": store.cinemaCountries = [value]
            case "runtime":
                if let option = CinemaRuntimeFilter(rawValue: value) { store.cinemaRuntimeFilters = [option] }
            case "rating":
                if let option = CinemaRatingFilter(rawValue: value) { store.cinemaRatingFilters = [option] }
            case "resolution":
                if let option = CinemaResolutionFilter(rawValue: value) { store.cinemaResolutions = [option] }
            case "spec":
                if let option = CinemaSpecFilter(rawValue: value) { store.cinemaSpecFilters = [option] }
            case "watch":
                if let option = CinemaWatchFilter(rawValue: value) { store.cinemaWatchFilters = [option] }
            default: break
            }
        }
        store.navigate(to: .cloudCinemaAll)
    }

    // MARK: - 资源

    /// 资源：形态优先（视频 / 图集 / 综合），站点作为「提供方」放在形态下面。
    /// 内容类型（电影 / 剧集 / 动漫 …）要先把各站栏目归一化，见设计文档 §5.4。
    @ViewBuilder
    private var resourcesAggregateSection: some View {
        let axis = SidebarContentAxis.resources
        sectionHeader(axis.title,
                      key: axis.sectionKey,
                      topPadding: 8,
                      isModule: true,
                      navigateTo: .catalogSources)
        if !isCollapsed(axis.sectionKey) {
            let descriptors = catalogSourceDescriptors
            if descriptors.isEmpty {
                aggregateHint("还没有接入网络资源")
            } else {
                aggregateRow(title: "全部资源", icon: "play.rectangle.on.rectangle",
                             count: descriptors.count,
                             active: store.sidebarItem == .catalogSources,
                             help: "全部网络资源") {
                    store.navigate(to: .catalogSources)
                }
                let categoryByID = Dictionary(uniqueKeysWithValues: catalog.sources.map {
                    ($0.id, $0.kind.siteCategory)
                })
                ForEach(CatalogSiteCategory.displayOrder, id: \.self) { category in
                    let group = descriptors.filter { descriptor in
                        guard let id = descriptor.id.uuidValue else { return category == .video }
                        return (categoryByID[id] ?? .video) == category
                    }
                    if !group.isEmpty {
                        let key = "agg.resources.form.\(category.rawValue)"
                        aggregateGroupHeader(category.title, key: key, count: group.count)
                        if !isCollapsed(key) {
                            catalogSiteGroupRows(group, category: category)
                                .padding(.top, 1)
                        }
                    }
                }
            }
        }
    }

    // MARK: - 电视

    /// 电视：内容类型 / 地区 / 收藏 / 最近观看，全部来自频道自己的字段；
    /// 源只在末尾作为「换源」入口。计数取合并后的频道墙（同名频道只算一个）。
    @ViewBuilder
    private var televisionAggregateSection: some View {
        let axis = SidebarContentAxis.television
        sectionHeader(axis.title,
                      key: axis.sectionKey,
                      topPadding: 8,
                      isModule: true,
                      navigateTo: .iptv,
                      active: store.sidebarItem == .iptv && tv.focusedPlaylistID == nil,
                      beforeNavigate: { applyTVFilter(.all) })
        if !isCollapsed(axis.sectionKey) {
            if tv.playlists.isEmpty {
                aggregateHint("还没有接入电视源")
            } else {
                let channels = tv.aggregatedChannels
                aggregateRow(title: "全部频道",
                             icon: "dot.radiowaves.left.and.right",
                             count: channels.count,
                             active: store.sidebarItem == .iptv && tv.focusedPlaylistID == nil
                                 && tv.groupFilter == nil && tv.provinceFilter == nil
                                 && tv.countryFilter == nil && tv.quickFilter == nil,
                             help: "全部电视源的频道墙") {
                    applyTVFilter(.all)
                }
                let categoryRows = tvCategoryCounts(channels)
                if !categoryRows.isEmpty {
                    aggregateGroupHeader("内容类型", key: "agg.tv.categories")
                    if !isCollapsed("agg.tv.categories") {
                        ForEach(categoryRows) { item in
                            aggregateRow(title: item.title, icon: "tv", count: item.count, indent: 18,
                                         active: tv.groupFilter == item.title && tv.focusedPlaylistID == nil) {
                                applyTVFilter(.category(item.title))
                            }
                        }
                    }
                }
                let countryRows = tvCountryCounts(channels)
                if !countryRows.isEmpty {
                    aggregateGroupHeader("地区", key: "agg.tv.countries")
                    if !isCollapsed("agg.tv.countries") {
                        ForEach(countryRows) { item in
                            aggregateRow(title: item.title, icon: "globe", count: item.count, indent: 18,
                                         active: tv.countryFilter == item.title && tv.focusedPlaylistID == nil) {
                                applyTVFilter(.country(item.title))
                            }
                        }
                    }
                }
                if !tv.favoriteIDs.isEmpty {
                    aggregateRow(title: "收藏频道", icon: "star", count: tv.favoriteIDs.count,
                                 active: tv.quickFilter == .favorites && tv.focusedPlaylistID == nil) {
                        applyTVFilter(.favorites)
                    }
                }
                if !tv.recentIDs.isEmpty {
                    aggregateRow(title: "最近观看", icon: "clock.arrow.circlepath", count: tv.recentIDs.count,
                                 active: tv.quickFilter == .recent && tv.focusedPlaylistID == nil) {
                        applyTVFilter(.recent)
                    }
                }
                let sourcesKey = "agg.tv.sources"
                aggregateGroupHeader("换源", key: sourcesKey)
                if !isCollapsed(sourcesKey) {
                    ForEach(tv.playlists) { playlist in
                        tvSourceRow(playlist, categories: [])
                    }
                }
            }
        }
    }

    private func tvCategoryCounts(_ channels: [TVChannel]) -> [TVFacetBucket] {
        var counts: [String: Int] = [:]
        for channel in channels {
            let group = channel.group.trimmingCharacters(in: .whitespaces)
            guard !group.isEmpty else { continue }
            counts[group, default: 0] += 1
        }
        return counts.keys
            .sorted { TVGrouping.rank($0) < TVGrouping.rank($1) }
            .map { TVFacetBucket(title: $0, count: counts[$0] ?? 0) }
    }

    private func tvCountryCounts(_ channels: [TVChannel]) -> [TVFacetBucket] {
        var counts: [String: Int] = [:]
        for channel in channels {
            counts[TVCountries.country(for: channel), default: 0] += 1
        }
        return counts.keys
            .sorted { TVCountries.rank($0) < TVCountries.rank($1) }
            .map { TVFacetBucket(title: $0, count: counts[$0] ?? 0) }
    }

    private enum TVFacetSelection {
        case all
        case category(String)
        case country(String)
        case favorites
        case recent
    }

    /// 点电视二级行：清空所有筛选、聚焦全部源，再设这一项。
    private func applyTVFilter(_ selection: TVFacetSelection) {
        tv.focusAllSources()
        tv.setGroupingMode(.category)
        tv.groupFilter = nil
        tv.provinceFilter = nil
        tv.countryFilter = nil
        tv.regionFilter = nil
        tv.quickFilter = nil
        switch selection {
        case .all:
            break
        case .category(let group):
            tv.groupFilter = group
        case .country(let country):
            tv.countryFilter = country
        case .favorites:
            tv.quickFilter = .favorites
        case .recent:
            tv.quickFilter = .recent
        }
        tv.setHubTab(.channels)
        store.navigate(to: .iptv)
    }

    // MARK: - 行

    /// 聚合视角的一行：与来源视角的分类行共用组件，图标保持单色，只有选中行用强调色。
    private func aggregateRow(title: String,
                              icon: String,
                              count: Int?,
                              indent: CGFloat = 0,
                              active: Bool,
                              help: String? = nil,
                              action: @escaping () -> Void) -> some View {
        SidebarCategoryRow(icon: icon,
                           title: title,
                           iconColor: .secondary,
                           trailingIcon: nil,
                           count: count,
                           isActive: active,
                           helpText: help ?? title,
                           leadingIndent: 8 + indent,
                           action: action)
    }

    /// 聚合视角的二级分组头：默认收起，点标题开合。
    private func aggregateGroupHeader(_ title: String, key: String, count: Int? = nil) -> some View {
        SidebarSectionHeader(title: count.map { "\(title)（\($0)）" } ?? title,
                             collapsed: isCollapsed(key),
                             active: false,
                             topPadding: 8,
                             indent: 8,
                             isModule: false,
                             onOpen: nil,
                             onToggle: {
                                 withAnimation(settings.motion.layout) { toggleSection(key) }
                             },
                             menu: { EmptyView() })
    }

    /// 一行「可筛选的二级分类」：图片 / 视频共用。
    private func aggregateFilterRow(_ row: AggregateFilterRowSpec,
                                    videos: Bool,
                                    indent: CGFloat = 0) -> some View {
        let item: SidebarItem = videos ? .aggregateVideos(row.filter) : .aggregatePhotos(row.filter)
        return aggregateRow(title: row.title,
                            icon: row.icon,
                            count: row.count,
                            indent: indent,
                            active: store.sidebarItem == item) {
            store.navigate(to: item)
        }
    }

    /// 分区里的空态提示：一句话说明为什么还没有内容，不额外加按钮。
    private func aggregateHint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10.5))
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 12)
            .padding(.vertical, 3)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// 聚合视角的一行二级分类：标题、图标、数量与筛选条件。
private struct AggregateFilterRowSpec: Identifiable {
    let id: String
    let title: String
    let icon: String
    let count: Int
    let filter: AggregateFilter
}

/// 聚合电视的一个维度取值（内容类型 / 国家地区）与它的频道数。
private struct TVFacetBucket: Identifiable {
    let title: String
    let count: Int

    var id: String { title }
}