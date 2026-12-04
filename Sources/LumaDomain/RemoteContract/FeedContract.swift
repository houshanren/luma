import Foundation

// MARK: - 首页信息流契约（单集流 / 推荐口径）
//
// 「首页」一屏一集，上下滑继续刷；「推荐」还是原来的频道聚合页。
// 这条流的内容与排序口径只在这里定一次：
// - iOS / iPad / Mac 复用 `LumaSourceKit/CatalogFeedEngine` 的同一份实现；
// - Android / Windows 不重写规则，直接调主机的 `/v1/feed`；
// - 客户端不认识的新枚举值一律按「其它」处理，新增字段只加不改。
//
// 这里只放 DTO，不放站点解析细节，也不放主机路径与凭据。

/// 一条流里这一段怎么来的：决定界面上写「整集 / 精彩片段 / 预告」。
// @wire
public enum FeedClipReason: String, Codable, Hashable {
    /// 短剧整集：一集往往就是 60–120 秒，直接从头播。
    case fullEpisode
    /// 长剧跳过片头后的第一段：默认 75 秒片头 + 60 秒正片。
    case introSkip
    /// 站点自带的预告 / 花絮，直接当一段播。
    case trailer
    /// 用弹幕或热度曲线定位到的峰值段。
    case highlight
}

/// 一条流要播的那一段：从哪一秒开始、播多久。`durationSeconds == 0` 表示「播到结尾」。
// @wire
public struct FeedClip: Codable, Hashable {
    public var startSeconds: Double
    public var durationSeconds: Double
    public var reason: FeedClipReason

    public init(startSeconds: Double = 0,
                durationSeconds: Double = 0,
                reason: FeedClipReason = .fullEpisode) {
        self.startSeconds = startSeconds
        self.durationSeconds = durationSeconds
        self.reason = reason
    }
}

/// 一条流卡片。`id` 到集粒度：同一部剧的不同集是不同卡片。
// @wire
public struct FeedItem: Codable, Hashable, Identifiable {
    /// 稳定 id：`标题键|年份|集号`，换源之后仍然是同一张卡。
    public var id: String
    /// 实际播放用的源 id。
    public var sourceID: String
    public var sourceName: String
    /// 条目在原站点里的 id。
    public var itemID: String
    public var title: String
    public var coverURL: String
    /// 从 1 开始的集号；电影类固定为 1。
    public var episodeIndex: Int
    /// 站点给的集标题；没有时界面自己写「第 N 集」。
    public var episodeTitle: String
    public var totalEpisodes: Int
    /// 站点备注：更新到第几集、简介摘要，界面压在标题下面一行。
    public var remark: String
    /// 这一段播哪里。
    public var clip: FeedClip
    /// 竖屏短剧：决定卡片用整屏竖排信息还是横屏遮幅。
    public var isShort: Bool
    /// 多站覆盖数：1 表示只有一个源有。
    public var coverage: Int
    /// 0–100 的推荐分，口径见 `CatalogFeedEngine`。
    public var score: Int
    public var updatedAtEpoch: Int

    public init(id: String,
                sourceID: String,
                sourceName: String,
                itemID: String,
                title: String,
                coverURL: String,
                episodeIndex: Int,
                episodeTitle: String,
                totalEpisodes: Int,
                remark: String,
                clip: FeedClip,
                isShort: Bool,
                coverage: Int,
                score: Int,
                updatedAtEpoch: Int) {
        self.id = id
        self.sourceID = sourceID
        self.sourceName = sourceName
        self.itemID = itemID
        self.title = title
        self.coverURL = coverURL
        self.episodeIndex = episodeIndex
        self.episodeTitle = episodeTitle
        self.totalEpisodes = totalEpisodes
        self.remark = remark
        self.clip = clip
        self.isShort = isShort
        self.coverage = coverage
        self.score = score
        self.updatedAtEpoch = updatedAtEpoch
    }
}

/// 用户对一张卡的反馈。排序只用这些信号，不需要云端画像。
// @wire
public enum FeedSignalKind: String, Codable, Hashable {
    /// 卡片出现过（用于「看过」降权）。
    case impression
    /// 真正开始播了。
    case start
    /// 播到这一段结尾。
    case finish
    case like
    case favorite
    /// 快速划过：停留很短就滑走。
    case skip
    /// 明确的「不感兴趣」。
    case notInterested
    /// 点开了详情 / 选集。
    case openDetail
}

// @wire
public struct FeedSignal: Codable, Hashable {
    public var itemID: String
    public var sourceID: String
    public var kind: FeedSignalKind
    /// 这张卡实际看了多久，`skip` 与 `finish` 都用它判断。
    public var watchedSeconds: Double
    /// 这一段本身多长（秒）：完播率 = `watchedSeconds / clipDuration`。
    /// 短剧整集、直播这类拿不到段长的留空，排序改按「看了几秒」判断。
    public var clipDuration: Double?
    public var atEpoch: Int

    public init(itemID: String,
                sourceID: String,
                kind: FeedSignalKind,
                watchedSeconds: Double = 0,
                clipDuration: Double? = nil,
                atEpoch: Int = Int(Date().timeIntervalSince1970)) {
        self.itemID = itemID
        self.sourceID = sourceID
        self.kind = kind
        self.watchedSeconds = watchedSeconds
        self.clipDuration = clipDuration
        self.atEpoch = atEpoch
    }
}

/// 一次取流请求。`cursor` 由上一页原样带回，客户端不解释。
// @wire
public struct FeedRequest: Codable, Hashable {
    public var cursor: String
    public var limit: Int
    /// 只要竖屏短剧；关掉之后长剧片段才会进来。
    public var shortOnly: Bool
    /// 是否混入长剧的「跳过片头」片段。
    public var mixLongDramas: Bool
    /// 只在这些源里找；空数组表示全部已接入的源。
    public var sourceIDs: [String]

    public init(cursor: String = "",
                limit: Int = 12,
                shortOnly: Bool = false,
                mixLongDramas: Bool = true,
                sourceIDs: [String] = []) {
        self.cursor = cursor
        self.limit = limit
        self.shortOnly = shortOnly
        self.mixLongDramas = mixLongDramas
        self.sourceIDs = sourceIDs
    }
}

/// 一页流。`sourceCount` 用来说明这一页聚到了几个源。
// @wire
public struct FeedPage: Codable, Hashable {
    public var items: [FeedItem]
    public var cursor: String
    public var hasMore: Bool
    public var sourceCount: Int
    public var generatedAtEpoch: Int

    public init(items: [FeedItem],
                cursor: String,
                hasMore: Bool,
                sourceCount: Int,
                generatedAtEpoch: Int) {
        self.items = items
        self.cursor = cursor
        self.hasMore = hasMore
        self.sourceCount = sourceCount
        self.generatedAtEpoch = generatedAtEpoch
    }
}