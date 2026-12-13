import Foundation

// 搜索结果的三层排序与七组筛选。
//
// 全部是纯函数，不碰网络与 UI：主机侧（/v1/torrent/search）与 Mac 页面共用同一份，
// 排序结果可单测。默认权重顺序：可播性 > 匹配度 > 中字 > 清晰度 > 体积。

// MARK: - 基础枚举

public enum TorrentSortPreference: String, Codable, CaseIterable, Sendable {
    /// 画质优先（默认）：2160p 做种不足 5 时压不过 1080p。
    case quality
    /// 速度优先：只看做种数，清晰度次级。
    case speed
    /// 体积优先：同清晰度取最小。
    case size
}

public enum TorrentMediaKind: String, Codable, CaseIterable, Sendable, Hashable {
    case movie, series, other
}

public enum TorrentResolution: String, Codable, CaseIterable, Sendable, Hashable {
    case uhd4k, hd1080, hd720, other

    var rank: Int {
        switch self {
        case .uhd4k: return 3
        case .hd1080: return 2
        case .hd720: return 1
        case .other: return 0
        }
    }
}

public enum TorrentCodec: String, Codable, CaseIterable, Sendable, Hashable {
    case h264, h265, av1, other
}

public enum TorrentAudioLanguage: String, Codable, CaseIterable, Sendable, Hashable {
    /// 中文字幕
    case chineseSub
    /// 国语 / 国配
    case mandarin
    /// 原声
    case original
}

public enum TorrentSizeBand: String, Codable, CaseIterable, Sendable, Hashable {
    case small, medium, large, huge

    public static func band(for bytes: Int64) -> TorrentSizeBand? {
        guard bytes > 0 else { return nil }
        let gb = 1024.0 * 1024 * 1024
        switch Double(bytes) / gb {
        case ..<1: return .small
        case ..<5: return .medium
        case ..<20: return .large
        default: return .huge
        }
    }
}

public enum TorrentSeedFloor: Int, Codable, CaseIterable, Sendable {
    case one = 1
    case five = 5
    case twenty = 20
}

// MARK: - 筛选条件

public struct TorrentSearchFilters: Codable, Sendable, Equatable {
    public var kinds: Set<TorrentMediaKind> = []
    public var resolutions: Set<TorrentResolution> = []
    public var codecs: Set<TorrentCodec> = []
    public var languages: Set<TorrentAudioLanguage> = []
    public var sizeBands: Set<TorrentSizeBand> = []
    public var seedFloor: TorrentSeedFloor?
    /// 排除枪版 / 样张 / 合集：默认开启。
    public var excludeCam = true
    public var excludeSample = true
    public var excludePack = true

    public init() {}

    /// 是否一条筛选都没设（用于「清除筛选」按钮的可用态）。
    public var isEmpty: Bool {
        kinds.isEmpty && resolutions.isEmpty && codecs.isEmpty && languages.isEmpty
            && sizeBands.isEmpty && seedFloor == nil
            && !excludeCam && !excludeSample && !excludePack
    }
}

// MARK: - 内联语法

/// 搜索框内联语法解析结果：
/// `星际穿越 1080p 2014 -cam seeders:>10`。
public struct TorrentInlineQuery: Sendable, Equatable {
    public var freeText = ""
    public var excluded: [String] = []
    public var resolutions: Set<TorrentResolution> = []
    public var year: Int?
    public var minSeeders: Int?

    public init() {}
}

// MARK: - 命中特征

public struct TorrentHitTraits: Sendable, Equatable {
    public var kind: TorrentMediaKind
    public var resolution: TorrentResolution
    public var codec: TorrentCodec
    public var language: TorrentAudioLanguage
    public var sizeBand: TorrentSizeBand?
    public var isCam: Bool
    public var isSample: Bool
    public var isPack: Bool
    public var hasChineseSub: Bool
    public var titleKey: String
}

// MARK: - 排序结果

public struct TorrentRankedHit: Sendable, Equatable, Identifiable {
    public var id: String { hit.id }
    public let hit: TorrentSearchHit
    public let traits: TorrentHitTraits
    /// 2 = 秒开（≥20 做种），1 = 可播 / 未测速，0 = 慢（1–4 做种）。
    public let playability: Int
    public let matchScore: Double

    public var playabilityLabel: String {
        switch playability {
        case 2: return "秒开"
        case 0: return "慢"
        default: return "可播"
        }
    }
}

/// 同片多版本折叠：最佳版本 + 其它版本。
public struct TorrentVersionGroup: Sendable, Equatable, Identifiable {
    public var id: String { key }
    public let key: String
    public let best: TorrentRankedHit
    public let alternatives: [TorrentRankedHit]

    public init(key: String, best: TorrentRankedHit, alternatives: [TorrentRankedHit]) {
        self.key = key
        self.best = best
        self.alternatives = alternatives
    }
}

// MARK: - 入口

public enum TorrentSearchRanking {

    /// 解析内联语法。
    public static func parseInline(_ text: String) -> TorrentInlineQuery {
        var result = TorrentInlineQuery()
        var free: [String] = []
        for raw in text.split(whereSeparator: { $0.isWhitespace }) {
            let token = String(raw)
            let lower = token.lowercased()
            if lower.hasPrefix("-"), lower.count > 1 {
                result.excluded.append(String(lower.dropFirst()))
                continue
            }
            if let resolution = resolutionToken(lower) {
                result.resolutions.insert(resolution)
                continue
            }
            if lower.hasPrefix("year:"), let year = Int(lower.dropFirst(5)), (1900...2100).contains(year) {
                result.year = year
                continue
            }
            if lower.hasPrefix("seeders:"), let value = seedersValue(String(lower.dropFirst(8))) {
                result.minSeeders = value
                continue
            }
            if lower.hasPrefix("seed:"), let value = seedersValue(String(lower.dropFirst(5))) {
                result.minSeeders = value
                continue
            }
            if lower.count == 4, let year = Int(lower), (1900...2100).contains(year) {
                result.year = year
                continue
            }
            free.append(token)
        }
        result.freeText = free.joined(separator: " ")
        return result
    }

    /// 排序 + 过滤。返回按「可播性 → 匹配度 → 中字 → 偏好」排好的列表。
    public static func rank(_ hits: [TorrentSearchHit],
                            query: String,
                            filters: TorrentSearchFilters,
                            preference: TorrentSortPreference,
                            chineseSubFirst: Bool = true) -> [TorrentRankedHit] {
        let inline = parseInline(query)
        let tokens = inline.freeText
            .lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
        let queryEpisode = detectEpisode(inline.freeText.lowercased())

        var ranked: [TorrentRankedHit] = []
        for hit in hits {
            let traits = traits(for: hit)
            guard passes(hit: hit, traits: traits, filters: filters, inline: inline) else { continue }
            let match = matchScore(hit: hit, traits: traits, tokens: tokens,
                                   year: inline.year, episode: queryEpisode)
            ranked.append(TorrentRankedHit(hit: hit,
                                           traits: traits,
                                           playability: playability(for: hit),
                                           matchScore: match))
        }

        ranked.sort { a, b in
            if a.playability != b.playability { return a.playability > b.playability }
            if a.matchScore != b.matchScore { return a.matchScore > b.matchScore }
            if chineseSubFirst, a.traits.hasChineseSub != b.traits.hasChineseSub {
                return a.traits.hasChineseSub
            }
            let pa = preferenceScore(a, preference: preference)
            let pb = preferenceScore(b, preference: preference)
            if pa != pb { return pa > pb }
            let sa = a.hit.seeders ?? -1
            let sb = b.hit.seeders ?? -1
            if sa != sb { return sa > sb }
            let da = a.hit.publishedAt ?? .distantPast
            let db = b.hit.publishedAt ?? .distantPast
            if da != db { return da > db }
            return a.hit.sizeBytes < b.hit.sizeBytes
        }
        return ranked
    }

    /// 同片多版本折叠。best 已经是最优版本，alternatives 保持排序顺序。
    public static func group(_ ranked: [TorrentRankedHit],
                             alternativesLimit: Int = 6) -> [TorrentVersionGroup] {
        var order: [String] = []
        var buckets: [String: [TorrentRankedHit]] = [:]
        for item in ranked {
            let key = item.traits.titleKey.isEmpty ? item.hit.id : item.traits.titleKey
            if buckets[key] == nil {
                order.append(key)
                buckets[key] = []
            }
            buckets[key]?.append(item)
        }
        return order.compactMap { key in
            guard let list = buckets[key], let best = list.first else { return nil }
            return TorrentVersionGroup(key: key,
                                       best: best,
                                       alternatives: Array(list.dropFirst().prefix(alternativesLimit)))
        }
    }

    // MARK: - 特征识别

    public static func traits(for hit: TorrentSearchHit) -> TorrentHitTraits {
        let lower = hit.title.lowercased()
        let tokens = Set(lower.split { !$0.isLetter && !$0.isNumber }.map(String.init))

        let resolution: TorrentResolution
        if lower.contains("2160p") || tokens.contains("4k") || lower.contains("uhd") {
            resolution = .uhd4k
        } else if lower.contains("1080p") {
            resolution = .hd1080
        } else if lower.contains("720p") {
            resolution = .hd720
        } else {
            resolution = .other
        }

        let codec: TorrentCodec
        if lower.contains("av1") {
            codec = .av1
        } else if lower.contains("x265") || lower.contains("h265") || lower.contains("h.265") || lower.contains("hevc") {
            codec = .h265
        } else if lower.contains("x264") || lower.contains("h264") || lower.contains("h.264") || lower.contains("avc") {
            codec = .h264
        } else {
            codec = .other
        }

        let chineseMarkers = ["中字", "中英", "简繁", "中文字幕", "chs", "cht", "双语", "内封", "内嵌"]
        let hasChineseSub = chineseMarkers.contains { lower.contains($0) }
        let language: TorrentAudioLanguage
        if lower.contains("国语") || lower.contains("国配") || lower.contains("mandarin") {
            language = .mandarin
        } else if hasChineseSub {
            language = .chineseSub
        } else {
            language = .original
        }

        let isCam = tokens.contains("cam") || tokens.contains("ts") || tokens.contains("tc")
            || tokens.contains("telesync") || tokens.contains("telecine") || lower.contains("枪版")
        let isSample = tokens.contains("sample") || tokens.contains("trailer") || lower.contains("样张")
        let isPack = tokens.contains("pack") || tokens.contains("collection") || lower.contains("合集")
            || lower.contains("全季") || lower.contains("全集")

        let kind: TorrentMediaKind
        if let declared = hit.kind {
            kind = declared
        } else {
            let hasSeriesMarker = detectEpisode(lower) != nil
                || lower.contains("season") || lower.contains("episode") || lower.contains("全季")
                || lower.contains("全集")
            if hasSeriesMarker {
                kind = .series
            } else if resolution != .other || codec != .other || detectYear(lower) != nil {
                kind = .movie
            } else {
                kind = .other
            }
        }

        return TorrentHitTraits(kind: kind,
                                resolution: resolution,
                                codec: codec,
                                language: language,
                                sizeBand: TorrentSizeBand.band(for: hit.sizeBytes),
                                isCam: isCam,
                                isSample: isSample,
                                isPack: isPack,
                                hasChineseSub: hasChineseSub,
                                titleKey: titleKey(for: hit.title))
    }

    // MARK: - 内部

    private static func resolutionToken(_ token: String) -> TorrentResolution? {
        switch token {
        case "4k", "2160p", "uhd": return .uhd4k
        case "1080p", "1080i": return .hd1080
        case "720p": return .hd720
        default: return nil
        }
    }

    private static func seedersValue(_ text: String) -> Int? {
        var value = text
        if value.hasPrefix(">=") { value = String(value.dropFirst(2)) }
        else if value.hasPrefix(">") { value = String(value.dropFirst()) }
        guard let number = Int(value) else { return nil }
        return number
    }

    private static func passes(hit: TorrentSearchHit,
                               traits: TorrentHitTraits,
                               filters: TorrentSearchFilters,
                               inline: TorrentInlineQuery) -> Bool {
        // 0 做种默认隐藏；未知做种放行。
        if let seeders = hit.seeders, seeders == 0 { return false }
        if filters.excludeCam, traits.isCam { return false }
        if filters.excludeSample, traits.isSample { return false }
        if filters.excludePack, traits.isPack { return false }
        if !filters.kinds.isEmpty, !filters.kinds.contains(traits.kind) { return false }
        if !filters.resolutions.isEmpty, !filters.resolutions.contains(traits.resolution) { return false }
        if !filters.codecs.isEmpty, !filters.codecs.contains(traits.codec) { return false }
        if !filters.languages.isEmpty, !filters.languages.contains(traits.language) { return false }
        if !filters.sizeBands.isEmpty {
            guard let band = traits.sizeBand, filters.sizeBands.contains(band) else { return false }
        }
        if let floor = filters.seedFloor {
            guard let seeders = hit.seeders, seeders >= floor.rawValue else { return false }
        }
        // 内联语法
        if !inline.resolutions.isEmpty, !inline.resolutions.contains(traits.resolution) { return false }
        if let year = inline.year, detectYear(hit.title.lowercased()) != year { return false }
        if let minSeeders = inline.minSeeders {
            guard let seeders = hit.seeders, seeders >= minSeeders else { return false }
        }
        let lowerTitle = hit.title.lowercased()
        for term in inline.excluded where !term.isEmpty {
            if lowerTitle.contains(term) { return false }
        }
        return true
    }

    private static func matchScore(hit: TorrentSearchHit,
                                   traits: TorrentHitTraits,
                                   tokens: [String],
                                   year: Int?,
                                   episode: String?) -> Double {
        let lowerTitle = hit.title.lowercased()
        var score = 0.0
        if !tokens.isEmpty {
            let matched = tokens.filter { lowerTitle.contains($0) }.count
            score += Double(matched) / Double(tokens.count)
        } else {
            score = 1
        }
        if let year, lowerTitle.contains(String(year)) { score += 0.4 }
        if let episode, lowerTitle.contains(episode) { score += 0.3 }
        if traits.isSample || traits.isPack { score -= 0.5 }
        return score
    }

    private static func playability(for hit: TorrentSearchHit) -> Int {
        guard let seeders = hit.seeders else { return 1 }
        if seeders >= 20 { return 2 }
        if seeders >= 5 { return 1 }
        return 0
    }

    private static func preferenceScore(_ item: TorrentRankedHit,
                                        preference: TorrentSortPreference) -> Double {
        switch preference {
        case .quality:
            var score = Double(item.traits.resolution.rank)
            if item.traits.resolution == .uhd4k, (item.hit.seeders ?? 0) < 5 {
                // 4K 没有做种时压不过 1080p：能顺畅看比清晰度重要。
                score = 1.5
            }
            return score
        case .speed:
            return Double(min(item.hit.seeders ?? 0, 200))
        case .size:
            let gb = max(0.01, Double(item.hit.sizeBytes) / (1024 * 1024 * 1024))
            return Double(item.traits.resolution.rank) * 10 - gb
        }
    }

    private static func detectYear(_ lower: String) -> Int? {
        // 取第一个 19xx / 20xx 的四位数字。
        let characters = Array(lower)
        guard characters.count >= 4 else { return nil }
        var index = 0
        while index + 3 < characters.count {
            let slice = String(characters[index...(index + 3)])
            if slice.allSatisfy(\.isNumber), let year = Int(slice), (1900...2100).contains(year) {
                let beforeOK = index == 0 || !characters[index - 1].isNumber
                let afterOK = index + 4 == characters.count || !characters[index + 4].isNumber
                if beforeOK && afterOK { return year }
            }
            index += 1
        }
        return nil
    }

    /// 识别 `S01E02` / `第 2 集` / `EP02`。
    private static func detectEpisode(_ lower: String) -> String? {
        let patterns = [#"s\d{1,2}e\d{1,3}"#, #"ep\d{1,3}"#, #"第\s*\d{1,3}\s*集"#]
        for pattern in patterns {
            if let range = lower.range(of: pattern, options: .regularExpression) {
                return String(lower[range])
            }
        }
        return nil
    }

    private static let dropTokens: Set<String> = [
        "2160p", "1080p", "1080i", "720p", "480p", "4k", "uhd",
        "x264", "x265", "h264", "h265", "hevc", "avc", "av1",
        "bluray", "blu", "ray", "webrip", "webdl", "web", "dl", "hdrip", "bdrip",
        "remux", "hdtv", "amzn", "nf", "dts", "aac", "ac3", "truehd", "atmos",
        "10bit", "8bit", "hdr", "dovi", "dv", "proper", "repack", "extended",
        "remastered", "directors", "cut", "uncut", "internal", "complete",
        "中字", "中英", "简繁", "字幕", "中文字幕", "国语", "国配", "双语", "内封", "内嵌",
        "chs", "cht", "mandarin", "dubbed", "subs", "sub"
    ]

    /// 折叠用的标题键：去掉清晰度 / 编码 / 压制组等噪声，保留片名与年份。
    static func titleKey(for title: String) -> String {
        var text = title
        // 去扩展名与常见括号内容。
        if let dot = text.lastIndex(of: "."), text.distance(from: dot, to: text.endIndex) <= 5 {
            text = String(text[..<dot])
        }
        for pair in [("(", ")"), ("[", "]"), ("（", "）"), ("【", "】")] {
            while let start = text.range(of: pair.0), let end = text.range(of: pair.1, range: start.upperBound..<text.endIndex) {
                text.removeSubrange(start.lowerBound..<end.upperBound)
            }
        }
        let tokens = text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let kept = tokens.filter { !dropTokens.contains($0) && !$0.isEmpty }
        return kept.joined(separator: " ")
    }
}