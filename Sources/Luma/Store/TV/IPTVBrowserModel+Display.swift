import Foundation
import LumaContentCore
import LumaSourceKit

extension IPTVBrowserModel {
    // MARK: - 展示

    /// 三种分组方式在「全部源」和单个源里都可用：
    /// 省份模式对海外频道退回按类型分组，不会把它们塞进某个省。
    var effectiveGroupingMode: TVGroupingMode { groupingMode }

    func setGroupingMode(_ mode: TVGroupingMode) {
        guard groupingMode != mode else { return }
        groupingMode = mode
        groupFilter = nil
        provinceFilter = nil
        countryFilter = nil
    }

    /// 频道的聚合分区：央视 / 省份 / 其他。
    func section(for channel: TVChannel) -> String {
        if channel.region != .mainland { return channel.group }
        return channel.province ?? TVProvinces.section(for: channel.name)
    }

    /// 当前焦点源的频道数；没有焦点时为所有已启用源之和（同名频道只保留一份）。
    var channelsForFocusedSource: [TVChannel] {
        if let cached = focusedChannelsCache,
           cached.id == focusedPlaylistID,
           cached.revision == channelRevision {
            return cached.list
        }
        let list: [TVChannel]
        if let focusedPlaylistID {
            // 单源视图也按统一的频道顺序排：台号与「全部源」视图保持同一套编号。
            list = TVChannelOrder.sorted(channels.filter { $0.playlistID == focusedPlaylistID })
        } else {
            list = aggregatedChannels
        }
        focusedChannelsCache = (focusedPlaylistID, channelRevision, list)
        return list
    }

    /// 聚合频道墙：同名频道只保留一份。
    /// 「默认最优源」开启时同名不同画质（高清 / 4K）也并成一条，并保留画质最高的那条；
    /// 关闭时只并完全相同的台名，按源顺序优先。
    ///
    /// 合并规则与 iPhone / iPad 共用 `TVChannelWall.merge`：三条端现在连
    /// 「回看模板借补」「台标借补」「线路并集」都一致，不再各写一套。
    var aggregatedChannels: [TVChannel] {
        let mergeQualityVariants = prefersBestSource
        if let cached = aggregatedCache, aggregatedCachePrefersBest == mergeQualityVariants {
            return cached
        }
        let list = TVChannelWall.merge([channels],
                                       preferred: preferredPlaylistID,
                                       bestQuality: mergeQualityVariants)
        aggregatedCache = list
        aggregatedCachePrefersBest = mergeQualityVariants
        return list
    }

    var aggregateChannelCount: Int { aggregatedChannels.count }

    /// 聚合时判断同名频道：忽略大小写、空格与标点，`CCTV-1` 与 `CCTV1` 视为同一台。
    static func aggregationKey(_ name: String) -> String {
        name.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    var visibleChannels: [TVChannel] {
        let signature = visibleSignature
        guard signature != visibleCacheKey else { return visibleCache }
        visibleCache = computeVisibleChannels()
        visibleCacheKey = signature
        return visibleCache
    }

    /// 只让真正影响频道集合的输入失效：默认浏览不随收藏、最近观看或 EPG 重算。
    var visibleSignature: String {
        let hasProgramSearch = !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasWindowSearch = !windowSearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        var signature = "\(channelRevision)|\(hasProgramSearch ? epgRevision : -1)|\(focusedPlaylistID?.uuidString ?? "-")"
            + "|\(regionFilter?.rawValue ?? "-")|\(groupFilter ?? "-")|\(provinceFilter ?? "-")"
            + "|\(countryFilter ?? "-")|\(effectiveGroupingMode.rawValue)|\(quickFilter?.rawValue ?? "-")|\(searchText)"
            + "|w:\(hasWindowSearch ? windowSearchText : "-")"
        if quickFilter == .favorites { signature += "|\(favoriteIDs.sorted().joined(separator: ","))" }
        if quickFilter == .recent { signature += "|\(recentIDs.joined(separator: ","))" }
        return signature
    }

    /// 夜航还依赖节目内容，即使当前频道集合不变也必须随 EPG 失效。
    var tonightDataSignature: String { "\(visibleSignature)|epg:\(epgRevision)" }

    /// 单个频道是否命中关键词：频道名 / 分组归属优先，其次看当前节目单。
    private func channelMatches(_ channel: TVChannel, query: String, tokens: [String]) -> Bool {
        if TVSearchQuery.matchesChannelIdentity(channel, tokens: tokens) { return true }
        return programs(for: channel).contains {
            $0.title.localizedCaseInsensitiveContains(query)
        }
    }

    func computeVisibleChannels() -> [TVChannel] {
        let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let searchTokens = TVSearchQuery.tokens(keyword)
        // 顶栏「窗口内」的关键词和页内搜索同源：频道名 / 归属 / 节目名都算命中。
        let windowKeyword = windowSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let windowTokens = TVSearchQuery.tokens(windowKeyword)
        let mode = effectiveGroupingMode
        let filtered = channelsForFocusedSource.filter { channel in
            if let regionFilter, channel.region != regionFilter { return false }
            switch mode {
            case .province:
                if let provinceFilter, section(for: channel) != provinceFilter { return false }
            case .country:
                if let countryFilter, TVCountries.country(for: channel) != countryFilter { return false }
            case .category:
                if let groupFilter, channel.group != groupFilter { return false }
            }
            // 搜索同时覆盖频道名、分组 / 省份归属与节目名：
            // 用户可能只记得「新闻联播」，也可能直接按「上海」找本地台（东方卫视等）。
            // 页内搜索与顶栏「窗口内」搜索同时生效时取交集。
            if !keyword.isEmpty, !channelMatches(channel, query: keyword, tokens: searchTokens) {
                return false
            }
            if !windowKeyword.isEmpty, !channelMatches(channel, query: windowKeyword, tokens: windowTokens) {
                return false
            }
            return true
        }
        guard let quickFilter else { return filtered }
        switch quickFilter {
        case .favorites:
            return filtered.filter { favoriteIDs.contains($0.id) }
        case .recent:
            let byID = Dictionary(uniqueKeysWithValues: filtered.map { ($0.id, $0) })
            return recentIDs.compactMap { byID[$0] }
        }
    }

    /// 频道号：清单里写死 `tvg-chno` 的优先用它——Mac / iPhone / iPad / 电视读的是同一个号，
    /// 加台、并台、换源都不会让老台号漂；只有用户自接的第三方源（没写台号）才按列表位置算。
    func channelNumber(for channel: TVChannel) -> Int {
        if let value = channel.channelNumberValue { return value }
        let key = "\(channelRevision)-\(focusedPlaylistID?.uuidString ?? "-")"
        guard key != channelNumberIndexKey else { return channelNumberIndex[channel.id] ?? 0 }
        var index: [String: Int] = [:]
        for (offset, item) in channelsForFocusedSource.enumerated() where index[item.id] == nil {
            index[item.id] = offset + 1
        }
        channelNumberIndex = index
        channelNumberIndexKey = key
        return channelNumberIndex[channel.id] ?? 0
    }

    /// 台卡上显示的号：清单写的是 `05+` 就显示 `05+`（折成 05 会和 CCTV-5 撞号）。
    func channelNumberLabel(for channel: TVChannel) -> String {
        channel.channelNumberLabel ?? String(format: "%02d", channelNumber(for: channel))
    }

    /// 地方台面板的「所在地置顶」：先读缓存，过期后再探测一次。
    /// 进频道页时调一次即可，失败不影响面板（只是不置顶）。
    func loadHomeRegionIfNeeded() {
        guard homeProvince == nil, !isLoadingHomeRegion else { return }
        if let cached = TVHomeRegion.cached { homeProvince = cached }
        guard homeProvince == nil else { return }
        isLoadingHomeRegion = true
        Task { @MainActor in
            defer { isLoadingHomeRegion = false }
            homeProvince = await TVHomeRegion.detectIfNeeded()
        }
    }

    var groupedChannels: [(group: String, channels: [TVChannel])] {
        let list = visibleChannels
        guard visibleCacheKey != groupedCacheKey else { return groupedCache }
        let result: [(group: String, channels: [TVChannel])]
        switch effectiveGroupingMode {
        case .category:
            let grouped = Dictionary(grouping: list, by: \.group)
            result = TVChannelWall.groupOrder(grouped)
                .map { ($0, grouped[$0] ?? []) }
        case .province:
            let grouped = Dictionary(grouping: list, by: { section(for: $0) })
            // 省份顺序按清单（台号）排：直辖市在前、再按省份、最后港澳台，
            // 和电视端的地方台面板是同一个顺序。
            result = TVChannelWall.groupOrder(grouped)
                .map { key in
                    let channels = grouped[key] ?? []
                    // 组内沿用清单行序（省台 → 省会 → 地市 → 区县已经写进行序）；
                    // 没有台号的第三方源才按「卫视优先 + 台名」兜底。
                    guard !channels.allSatisfy({ $0.channelNumberValue != nil }) else {
                        return (key, channels)
                    }
                    let sorted = channels.sorted { left, right in
                        let leftSatellite = TVProvinces.isSatellite(left.name)
                        let rightSatellite = TVProvinces.isSatellite(right.name)
                        if leftSatellite != rightSatellite { return leftSatellite }
                        return left.name.localizedStandardCompare(right.name) == .orderedAscending
                    }
                    return (key, sorted)
                }
        case .country:
            let grouped = Dictionary(grouping: list, by: { TVCountries.country(for: $0) })
            result = grouped.keys.sorted { TVCountries.rank($0) < TVCountries.rank($1) }
                .map { ($0, TVChannelOrder.sorted(grouped[$0] ?? [])) }
        }
        groupedCache = result
        groupedCacheKey = visibleCacheKey
        return result
    }

    /// 频道墙上「筛选胶囊」的可选项，跟随当前分组方式。
    /// 「按国家」固定列出全部国家 / 地区：源里暂时没有的也保留入口，
    /// 换源或补源之后不用重新找位置。
    var filterOptions: [String] {
        let scoped = regionFilter.map { region in
            channelsForFocusedSource.filter { $0.region == region }
        } ?? channelsForFocusedSource
        switch effectiveGroupingMode {
        case .category:
            let grouped = Dictionary(grouping: scoped, by: \.group)
            return TVChannelWall.groupOrder(grouped)
        case .province:
            let sections = TVChannelWall.groupOrder(Dictionary(grouping: scoped, by: { section(for: $0) }))
            // 所在地省份置顶：地方台面板第一颗就是「我在的省」，和电视端一致。
            // 面板不再给「全部」胶囊，所以这里把所在地从原来的位置挪到最前，其余顺序不动。
            guard let home = homeProvince, let index = sections.firstIndex(of: home) else {
                return sections
            }
            guard index > 0 else { return sections }
            var ordered = sections
            ordered.remove(at: index)
            ordered.insert(home, at: 0)
            return ordered
        case .country:
            return TVCountries.order
        }
    }

    var totalChannelCount: Int { channels.count }
}
