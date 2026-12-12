package ai.luma.android.tv.cinema

/// TV 影院的展示模型：一部片 = 一条 `CinemaCard`，里面挂着若干个源上的同一部片。
/// 与 iOS `MobileCinemaCard` 同义，但只保留 TV 端真要画出来的字段。

data class CinemaHit(
    val sourceId: String,
    val sourceName: String,
    val itemId: String,
    val title: String,
    val cover: String,
    val remark: String,
    val episodeCount: Int? = null,
    /// 实测延迟（多源栏里标「最快」用）。
    val latencyMs: Long? = null,
)

data class CinemaCard(
    val key: String,
    val title: String,
    val cover: String,
    val remark: String,
    val rating: Double?,
    val updatedAt: Long?,
    val hits: List<CinemaHit>,
    val score: Double,
    /// 豆瓣 / TMDB 这类外部打分。源站评分大多缺失或不准，页面上优先用它。
    val externalRating: Double? = null,
    /// 外部评分的来源名（「豆瓣」「TMDB」），角标上要写清楚是谁打的分。
    val externalSource: String = "",
    /// 源站分类名（`type_name`）：推荐页按类型分栏要用它，缓存里也要存。
    val typeName: String = "",
    /// 电影 / 剧集：由源站分类树（`type_id` → 父级）解析出来，比详情页从集数反推可靠。
    /// 同一部片的不同来源类型一致时才会被归并成一张卡。
    val kind: CinemaKind = CinemaKind.Unknown,
    /// 只有外部资料、还没有可播源（豆瓣 / TMDB / 优酷 / B站 搜索栏与榜单条目）。
    /// 详情页先铺片名 / 海报 / 评分，再在后台各源找片；找到后外壳会换成真实卡片。
    /// 这类卡的 `hits` 里只有一条虚拟源（`sourceId = "meta"`），不能拿去解析播放地址。
    val metaOnly: Boolean = false,
    /// 追剧更新：比用户已知集数多出来的集数。只有首页「追剧更新」那一行的卡会带。
    val freshEpisodes: Int = 0,
) {
    val sourceCount: Int get() = hits.size

    /// 主源。理论上不会空（聚合层已经把空 hits 的卡丢掉、缓存读盘也跳过），
    /// 但详情页 / 收藏都直接读 `primary.sourceId`，这里留一个兜底，宁可降级也不要崩。
    val primary: CinemaHit
        get() = hits.firstOrNull() ?: CinemaHit(
            sourceId = META_SOURCE_ID,
            sourceName = "资料",
            itemId = "",
            title = title,
            cover = cover,
            remark = remark,
        )

    /// 评分统一走这里：有外部评分就用外部，没有才退回源站自己的。
    val shownRating: Double? get() = externalRating ?: rating
    val shownRatingSource: String get() = if (externalRating != null) externalSource else ""
    val badge: String
        get() = when {
            sourceCount >= 3 -> "$sourceCount 源"
            sourceCount == 2 -> "双源"
            else -> remark
        }

    /// 角标：只从源给的 remark 里认，认不出来就不显示（不猜画质）。
    val qualities: List<String> by lazy { CinemaBadges.qualities(remark) }

    /// 年份：优先用源里的发布时间，其次从 remark 里认四位年份。
    val year: Int? by lazy { CinemaBadges.year(remark, updatedAt) }

    /// 集数：先看各源详情回填的集数，再从 remark 的「更新至 N 集」里认。
    val episodeCount: Int? by lazy {
        hits.mapNotNull { it.episodeCount }.maxOrNull() ?: CinemaBadges.episodes(remark)
    }

    /// 更新进度：`全24集` / `更新至12集`。频道卡靠它区分「完结」和「连载到第几集」。
    val episodeTag: String? by lazy { CinemaBadges.progress(remark) }

    /// 海报卡第二行：`2026 · 更新至40集`、`2026 · 全24集`、`2026 · 40 集`。
    val metaLine: String by lazy {
        val remarkText = remark.trim().takeIf { text ->
            text.isNotEmpty() && text.length <= 10 && CinemaBadges.episodes(text) == null
        }
        listOfNotNull(
            year?.toString(),
            episodeTag ?: episodeCount?.takeIf { it > 1 }?.let { "$it 集" },
            remarkText,
        ).joinToString(" · ")
    }

    /// 状态角标：「新」（3 天内更新）/「完结」/「连载」，同样只从 remark 与时间推。
    val statusTag: String? by lazy {
        when {
            remark.contains("完结") || CinemaBadges.isComplete(remark) -> "完结"
            (updatedAt ?: 0L) >= System.currentTimeMillis() - 3 * 86_400_000L -> "新"
            (episodeCount ?: 0) > 1 -> "连载"
            else -> null
        }
    }

    /// 花絮 / 预告这类条目：不进精选块，只留在「最新上架」。
    val isNoise: Boolean by lazy { CinemaBadges.isNoise(title) }

    /// 卡片角上只留硬信号：多源、4K（或其它画质）、新。最多两个，不堆字。
    val hardBadges: List<String> by lazy {
        buildList {
            // 「新 +3」比「新」有用：直接说出多了几集，也优先占位。
            if (freshEpisodes > 0) add("新 +$freshEpisodes")
            if (sourceCount >= 2) add("多源")
            qualities.firstOrNull()?.let { add(it) }
            if (freshEpisodes <= 0 && statusTag == "新" && size < 2) add("新")
        }.take(2)
    }
}

/// 找源扫描带：每条源在「各源找片」过程中的实时状态。
/// `Queued` = 还没轮到，`Asking` = 正在问，`Hit` = 找到同一个片名，
/// `Empty` = 回话了但没这部片，`Failed` = 超时 / 请求失败，
/// `Skipped` = 这个源不支持关键词搜索（接口忽略 `wd`），这轮不会问它。
enum class FindSourceState { Queued, Asking, Hit, Empty, Failed, Skipped }

/// 扫描带上的一格：源 id、名字与当前状态。
data class FindSourceEntry(
    val id: String,
    val name: String,
    val state: FindSourceState,
)

/// 资料卡里那条虚拟源的 id：详情页据此判断「不用去解析播放地址」。
const val META_SOURCE_ID = "meta"

/// 构造一张「只有资料、还没有可播源」的卡。
/// 详情页拿到它就能直接打开：先铺片名 / 海报 / 评分，后台再各源找片。
/// `hits` 里放一条虚拟源，是为了让 `primary`、收藏、进度这些按「源 + 条目」写的逻辑不用改。
fun metaCard(
    title: String,
    year: Int?,
    cover: String,
    rating: Double?,
    source: String,
    remark: String = "",
    isTV: Boolean = false,
): CinemaCard {
    val cleanTitle = title.trim()
    val badge = source.ifBlank { "资料" }
    // 调用方常把整条资料行原样传进来（「2024 · 12 集 · 美国」），它自己就带年份；
    // 再拼一次会变成「2024 · 2024 · 12 集 · 美国」。
    val head = year?.toString()?.takeIf { y -> !remark.trim().startsWith(y) }
    val meta = listOfNotNull(head, remark.takeIf { it.isNotBlank() }).joinToString(" · ")
    return CinemaCard(
        key = TvCinemaRepository.mergeKey(cleanTitle),
        title = cleanTitle,
        cover = cover,
        remark = meta.ifBlank { "仅资料" },
        rating = null,
        updatedAt = null,
        hits = listOf(
            CinemaHit(
                sourceId = META_SOURCE_ID,
                sourceName = badge,
                itemId = "",
                title = cleanTitle,
                cover = cover,
                remark = meta,
            ),
        ),
        score = 0.0,
        externalRating = rating,
        externalSource = badge,
        typeName = "",
        kind = if (isTV) CinemaKind.Series else CinemaKind.Movie,
        metaOnly = true,
    )
}

/// 从 remark 里识别画质、年份与集数。各站写法很杂（`HD`、`更新至40集`、`全12集`、`60fps`），
/// 这里只做提取，识别不到就返回空，界面上不显示角标。
internal object CinemaBadges {

    private val QUALITY = listOf(
        "4K" to Regex("""4K|2160P""", RegexOption.IGNORE_CASE),
        "DV" to Regex("""DV|杜比视界|Dolby\s*Vision""", RegexOption.IGNORE_CASE),
        "HDR" to Regex("""HDR""", RegexOption.IGNORE_CASE),
        "60fps" to Regex("""60\s*fps""", RegexOption.IGNORE_CASE),
        "50fps" to Regex("""50\s*fps""", RegexOption.IGNORE_CASE),
        "蓝光" to Regex("""蓝光|BluRay|Blu-ray|BD""", RegexOption.IGNORE_CASE),
    )

    private val YEAR = Regex("""(?:19|20)\d{2}""")
    private val EPISODES = Regex("""(?:更新至|更至|全|共)?\s*第?\s*(\d{1,4})\s*集""")
    /// 带前缀的写法才拿来当「更新进度」用：光有「12 集」分不清是总集数还是更新到第几集。
    private val PROGRESS = Regex("""(更新至|更至|全|共)\s*第?\s*(\d{1,4})\s*集""")

    fun qualities(remark: String): List<String> =
        QUALITY.filter { it.second.containsMatchIn(remark) }.map { it.first }.take(2)

    /// remark 里的年份才是上映 / 首播年；`updatedAt` 是源站的更新时间，
    /// 老片重上架会变成今年，拿它查 TMDB 必然 0 条，所以只作为兜底。
    fun year(remark: String, updatedAt: Long?): Int? {
        YEAR.find(remark)?.value?.toIntOrNull()?.takeIf { it in 1900..2100 }?.let { return it }
        val fromDate = updatedAt?.takeIf { it > 0 }?.let {
            java.util.Calendar.getInstance().apply { timeInMillis = it }.get(java.util.Calendar.YEAR)
        }
        return fromDate?.takeIf { it in 1900..2100 }
    }

    fun episodes(remark: String): Int? =
        EPISODES.find(remark)?.groupValues?.getOrNull(1)?.toIntOrNull()?.takeIf { it in 1..9999 }

    /// 「全 24 集」→ `全24集`；「更新至第 12 集」→ `更新至12集`。认不出前缀就返回 null。
    /// 卡片上空间很小，这里不加空格，和源站写法保持一致。
    fun progress(remark: String): String? {
        val match = PROGRESS.find(remark) ?: return null
        val count = match.groupValues[2].toIntOrNull()?.takeIf { it in 1..9999 } ?: return null
        return when (match.groupValues[1]) {
            "全", "共" -> "全${count}集"
            else -> "更新至${count}集"
        }
    }

    /// 「全 46 集」这种写法说明已经完结；「更新至 24 集」不是。
    fun isComplete(remark: String): Boolean =
        Regex("""(?:全|完结)\s*\d{0,4}\s*集""").containsMatchIn(remark) || remark.contains("全集")

    /// 花絮类条目：源站把它们和正片混在一个列表里，占着主推位却不值得看。
    /// 只在「精选」类板块里筛掉，最新上架仍然保留（有人就是来追预告的）。
    private val NOISE = Regex(
        """预告|花絮|片花|解说|枪版|抢先|抢先版|TS版|TC版|HDTS|幕后|删减片段|片段合集""",
        RegexOption.IGNORE_CASE,
    )

    fun isNoise(title: String): Boolean = NOISE.containsMatchIn(title)
}

enum class CinemaRailKind(val title: String) {
    Continue("继续观看"),
    MultiSource("多源精选"),
    Hot("热播榜"),
    Latest("最近更新"),
    Rated("高分片"),
    Favorite("我的收藏"),
    Fresh("刚刚上新"),
    Hidden("冷门高口碑"),
    Series("多集连看"),
    Ultra("4K 专区"),
    Channel("按分类"),
    MoviePick("电影精选"),
    SeriesPick("剧集精选"),
    VarietyPick("综艺精选"),
    AnimePick("动漫精选"),
    DocPick("纪录片精选"),
    ShortPick("短剧精选"),
    KidsPick("少儿精选"),
    ConcertPick("现场精选"),
    Finished("已完结好剧"),
    Classic("经典老片"),
    LongSeries("长篇连看"),
}

data class CinemaRail(val kind: CinemaRailKind, val subtitle: String, val cards: List<CinemaCard>)

data class CinemaHome(
    val hero: List<CinemaCard>,
    val rails: List<CinemaRail>,
    val failedSources: Int,
)

/// 一条片子是电影还是剧集。
///
/// 只回答这一个问题：同名电影版与剧版是两部片，不能被归并成一张卡，
/// 详情页补资料时也不能拿电影接口去搜剧。解析不到就是 `Unknown`，交给后续证据继续判。
enum class CinemaKind { Movie, Series, Unknown }

/// 顶部分类。`keywords` 用来在源自带分类里找对应的节点：
/// 各站命名不统一（「电影片」「电影」「连续剧」「电视剧」），按关键词匹配比按 id 硬编码稳。
enum class CinemaChannel(val label: String, val keywords: List<String>) {
    Recommend("推荐", emptyList()),
    Movie("电影", listOf("电影")),
    Series("电视剧", listOf("电视剧", "连续剧", "剧集")),
    Variety("综艺", listOf("综艺")),
    Anime("动漫", listOf("动漫", "动画")),
    Short("短剧", listOf("短剧")),
    Documentary("纪录片", listOf("纪录", "记录")),
    Sports("体育", listOf("体育")),
    Concert("演唱会", listOf("演唱会", "音乐现场")),
    Kids("少儿", listOf("少儿", "儿童", "亲子")),
    Music("音乐", listOf("音乐", "MV")),
    News("资讯", listOf("资讯", "新闻")),
    Game("游戏", listOf("游戏", "电竞")),
    Talk("解说", listOf("解说", "影评", "说电影")),
    ;

    /// 哪些栏目开放地区筛选。短剧 / 体育 / 少儿 / 演唱会 / 音乐 / 资讯 / 游戏 / 解说 不开放：
    /// 源站这些分类要么没有地区子节点，要么「内地 / 港台」这类划分和影视地区的语义对不上，
    /// 硬筛只会把整栏筛空。
    val regionCapable: Boolean
        get() = when (this) {
            Movie, Series, Variety, Anime, Documentary -> true
            else -> false
        }

    /// 首页混合列表里，这条片子算不算这个栏目。
    /// 站点分类命名不统一，靠 `type_name` 里的词判断；认不出来的一律不进（宁可少，不要串）。
    ///
    /// 电影 / 电视剧必须互斥：源站把电影类型写成「喜剧片」「剧情片」，
    /// 这类名字既带「片」又带「剧」，只看关键词会让同一部片在两个频道各出现一次，
    /// 所以剧集这边先排掉一切带「片」的分类。
    fun accepts(typeName: String): Boolean {
        val name = typeName.trim()
        if (name.isEmpty()) return false
        return when (this) {
            Recommend -> true
            // 源站里「电影」经常直接叫电影（不含「片」），旧规则会把整站电影漏掉。
            // 解说 / 预告 / 花絮 / 专题虽然也带「片」或「电影」，但不能进电影频道。
            Movie -> (name.contains("电影") || name.contains("片")) &&
                listOf(
                    "动漫", "动画", "综艺", "纪录", "记录", "专题", "体育", "短剧",
                    "解说", "影评", "说电影", "预告", "花絮", "片花", "片单", "片库",
                    "宣传片", "资讯", "游戏", "少儿", "儿童", "亲子",
                ).none { name.contains(it) }

            // 「短剧」也带「剧」，但它有独立频道，不能混进电视剧。
            // 另外三类容易串进来：电影类型（喜剧片 / 剧情片，带「片」）、
            // 有自己归属的（漫剧 → 动漫、爽剧 → 短剧、剧场版 → 动漫）、
            // 以及根本不是正片的（剧照 / 剧评 / 剧集解说 / 预告花絮）。
            // 「剧情 / 喜剧」这类裸类型名两边都可能用，光看名字分不清，不算剧集。
            Series -> (name.contains("剧") || name.contains("连续")) &&
                name !in AMBIGUOUS_GENRES &&
                listOf(
                    "片", "短剧", "漫剧", "爽剧", "剧场版", "动漫", "动画",
                    "少儿", "儿童", "解说", "影评", "预告", "花絮", "剧照", "剧评",
                ).none { name.contains(it) }

            Variety -> listOf("综艺", "晚会", "脱口秀", "真人秀", "选秀").any { name.contains(it) }
            Anime -> listOf("动漫", "动画", "漫剧", "剧场版").any { name.contains(it) }
            // 短剧题材：不少短剧源把「现代都市 / 女频恋爱 / 古装仙侠 / 年代穿越」
            // 跟「短剧」并列成子分类，名字里根本没有「剧」字，只能按题材词认。
            // 带「片 / 剧 / 电影 / 综艺」的一律不收——那些是电影、剧集或综艺分类，
            // 收了就会和电影频道、电视剧频道重复。
            Short -> listOf("短剧", "爽剧").any { name.contains(it) } ||
                (
                    listOf(
                        "都市", "恋爱", "仙侠", "穿越", "逆袭", "赘婿", "豪门",
                        "重生", "战神", "萌宝", "神医", "复仇", "种田", "年代",
                    ).any { name.contains(it) } &&
                        listOf("片", "电影", "剧", "综艺", "动漫", "动画", "纪录", "少儿", "儿童")
                            .none { name.contains(it) }
                    )
            Documentary -> name.contains("纪录") || name.contains("记录") || name.contains("专题")
            Sports -> listOf("体育", "足球", "篮球", "网球", "斯诺克", "赛事").any { name.contains(it) }
            Concert -> name.contains("演唱会") || name.contains("音乐现场")
            Kids -> listOf("少儿", "儿童", "亲子", "幼教", "儿歌", "早教").any { name.contains(it) }
            Music -> !name.contains("演唱会") && listOf("音乐", "MV", "歌舞").any { name.contains(it) }
            News -> listOf("资讯", "新闻", "时事").any { name.contains(it) }
            Game -> listOf("游戏", "电竞").any { name.contains(it) }
            Talk -> listOf("解说", "影评", "说电影").any { name.contains(it) }
        }
    }

    /// 已经知道类型（来自源站分类树）时以它为准；类型不明才退回类型名。
    /// 已知是电影 / 剧集却要进另一个频道，一律拒绝——这正是同名电影串进剧集频道的入口。
    fun accepts(kind: CinemaKind, typeName: String): Boolean {
        if (this == Recommend) return true
        if (kind != CinemaKind.Unknown) {
            return when (this) {
                Movie -> kind == CinemaKind.Movie
                Series -> kind == CinemaKind.Series
                else -> false
            }
        }
        return accepts(typeName)
    }

    companion object {
        /// 这些名字只描述了题材，无法说明是电影还是剧集。
        private val AMBIGUOUS_GENRES = setOf("剧情", "喜剧", "悲剧", "闹剧", "歌剧", "舞剧", "话剧")

        fun fromLabel(label: String?): CinemaChannel =
            entries.firstOrNull { it.label == label } ?: Recommend
    }
}

/// 类型名 → 电影 / 剧集。两条规则同时命中或都不命中就返回 `Unknown`，不猜。
internal object CinemaKinds {

    fun ofTypeName(typeName: String): CinemaKind {
        val name = typeName.trim()
        if (name.isEmpty()) return CinemaKind.Unknown
        val movie = CinemaChannel.Movie.accepts(name)
        val series = CinemaChannel.Series.accepts(name)
        return when {
            movie && !series -> CinemaKind.Movie
            series && !movie -> CinemaKind.Series
            else -> CinemaKind.Unknown
        }
    }
}

/// 分类页的筛选：类型按「子分类标题」跨源对齐（各站的类型 id 不一样），
/// 地区 / 年份 / 排序直接透传给苹果 CMS 的接口参数。
data class CinemaFilter(
    val type: String? = null,
    val area: String? = null,
    val year: Int? = null,
    val order: CinemaOrder = CinemaOrder.Latest,
) {
    val isDefault: Boolean
        get() = type == null && area == null && year == null && order == CinemaOrder.Latest
}

enum class CinemaOrder(val label: String, val api: String) {
    Latest("最新", "time"),
    Hot("最热", "hits"),
    Rated("评分", "score"),
}

/// 某一频道里「源站真实存在」的筛选项：类型 = 各源子分类标题的并集，
/// 地区 = 从这些标题里能识别出来的地区词（不硬塞源里没有的地区）。
data class CinemaFilters(
    val types: List<String> = emptyList(),
    val areas: List<String> = emptyList(),
    val years: List<Int> = emptyList(),
) {
    val isEmpty: Boolean get() = types.isEmpty() && areas.isEmpty()
}

/// TMDB / 豆瓣共用的片名归一与候选打分。
///
/// 源站片名常带「国语 / 更新至第 N 集 /（2024）」这类尾巴，直接拿去搜命中率很低；
/// 搜回来的候选也不能直接取第一条，否则同名不同片会串资料。两边用同一套规则，
/// 保证「谁先回来」不会改变匹配结果。
internal object TvTitleMatch {

    private val BRACKETED = Regex("""[（(\[【][^）)\]】]*[）)\]】]""")
    private val QUALITY = Regex(
        """(?i)(?:4K|2160P|1080P|720P|HDTV|WEB-?DL|WEBRip|BluRay|Blu-ray|HDR|60fps)""",
    )
    private val LANGUAGE = Regex(
        """(?:国语|粤语|英语|日语|韩语|中字|中英字幕|双语|高清|超清|蓝光|未删减|完整版|加长版|导演剪辑版|TV版)""",
    )
    private val PROGRESS = Regex("""(?:更新至|更至|全|共)\s*\d{1,4}\s*集""")
    private val EPISODE = Regex("""(?i)\bS\d{1,2}E\d{1,4}\b""")
    private val SEPARATOR = Regex("""[\s\-_·:：|/\\]+""")

    /// 去掉附加信息，只留可搜索的片名；清完为空就退回原文。
    fun clean(raw: String): String {
        val text = raw
            .replace(BRACKETED, " ")
            .replace(QUALITY, " ")
            .replace(LANGUAGE, " ")
            .replace(PROGRESS, " ")
            .replace(EPISODE, " ")
            .replace(SEPARATOR, " ")
            .trim()
        return text.ifBlank { raw.trim() }
    }

    /// 片名里的季号：第 5 季 / 第五季 / Season 5 / S5。认不出返回 null。
    fun seasonOf(raw: String): Int? {
        Regex("""第\s*([0-9]{1,2}|[一二三四五六七八九十]{1,3})\s*季""").find(raw)
            ?.groupValues?.getOrNull(1)?.let { return it.toIntOrNull() ?: cnToInt(it) }
        Regex("""(?i)season\s*(\d{1,2})""").find(raw)
            ?.groupValues?.getOrNull(1)?.toIntOrNull()?.let { return it }
        Regex("""(?i)(?:^|[^a-z])s(\d{1,2})(?:[^a-z]|$)""").find(raw)
            ?.groupValues?.getOrNull(1)?.toIntOrNull()?.let { return it }
        return null
    }

    private fun cnToInt(raw: String): Int? {
        val digits = mapOf(
            '一' to 1, '二' to 2, '三' to 3, '四' to 4, '五' to 5,
            '六' to 6, '七' to 7, '八' to 8, '九' to 9,
        )
        return when {
            raw == "十" -> 10
            raw.length == 2 && raw[0] == '十' -> 10 + (digits[raw[1]] ?: return null)
            raw.length == 2 && raw[1] == '十' -> (digits[raw[0]] ?: return null) * 10
            raw.length == 3 && raw[1] == '十' ->
                (digits[raw[0]] ?: return null) * 10 + (digits[raw[2]] ?: return null)
            raw.length == 1 -> digits[raw[0]]
            else -> null
        }
    }

    /// 去掉季号，用于「第二季搜不到就退回去搜整部」。
    /// 两个片名是否「同一个」：都过一遍 clean 再比，忽略标点、空格与大小写。
    fun sameTitle(a: String, b: String): Boolean {
        val x = comparable(clean(a))
        val y = comparable(clean(b))
        return x.isNotEmpty() && x == y
    }

    /// 忽略季号的「同一部」判断：「听谁在唱歌第二季」和「听，谁在唱歌」是同一部剧，
    /// 季号只是这一季的标记，不是另一部片。
    fun sameBaseTitle(a: String, b: String): Boolean {
        val x = comparable(withoutSeason(a))
        val y = comparable(withoutSeason(b))
        return x.isNotEmpty() && x == y
    }

    /// 只用于比较的归一：删掉标点、符号与空白，并统一大小写。
    /// 源站写「听谁在唱歌」，TMDB 写「听，谁在唱歌」——差一个逗号其实是同一部片，
    /// 之前按原文比会直接判成没匹配。
    private val COMPARE_NOISE = Regex("""[\s\p{P}\p{S}]+""")

    private fun comparable(raw: String): String = raw.lowercase().replace(COMPARE_NOISE, "")

    fun withoutSeason(raw: String): String {
        val text = raw
            .replace(Regex("""第\s*[0-9一二三四五六七八九十]{1,3}\s*季"""), " ")
            .replace(Regex("""(?i)season\s*\d{1,2}"""), " ")
            .replace(Regex("""(?i)(?:^|[^a-z])s\d{1,2}(?:[^a-z]|$)"""), " ")
        return clean(text)
    }

    /// 冒号 / 间隔号之前的副标题，用于「片名：副标题」这种源站写法。
    fun beforeSubtitle(raw: String): String {
        val cut = raw.indexOfFirst { it in "：:·—" }
        return if (cut >= 2) clean(raw.substring(0, cut)) else ""
    }

    /// 候选打分：名字完全一致 8 分；包含关系 4 分；季号 / 类型 / 年份各 3 分；有评分人数 2 分。
    ///
    /// 季号冲突、年份差 2 年以上、名字对不上时直接判 0 分（当没匹配），
    /// 宁可少一块资料，也不要把另一部片的海报和简介贴过来。
    fun score(
        candidate: String,
        originalCandidate: String,
        title: String,
        querySeason: Int?,
        year: Int?,
        candidateYear: Int?,
        candidateSeason: Int?,
        candidateIsTV: Boolean?,
        isTV: Boolean,
        votes: Int,
        minScore: Int = 6,
    ): Int {
        val cleaned = comparable(clean(title))
        if (cleaned.isEmpty()) return 0
        // 去掉季号的名字：「听谁在唱歌第二季」→「听谁在唱歌」。
        // TMDB 把季收在详情里（整部剧一条），所以去掉季号后同名就是同一部，季留给详情阶段核。
        val base = comparable(withoutSeason(title))
        val names = listOf(candidate, originalCandidate).map { comparable(it) }.filter { it.isNotEmpty() }
        val exact = names.any { it == cleaned }
        val baseExact = !exact && base.isNotEmpty() && base != cleaned && names.any { it == base }
        val contains = !exact && !baseExact && names.any {
            it.contains(cleaned) || cleaned.contains(it) || it.contains(base) || base.contains(it)
        }
        if (!exact && !baseExact && !contains) return 0
        if (querySeason != null && candidateSeason != null && querySeason != candidateSeason) return 0
        // 片名带季号、候选没季号：必须有年份兜底，避免第二季拿第一季的资料；
        // 但「去掉季号后完全同名」时放行，季是否存在留到详情阶段核对。
        if (querySeason != null && candidateSeason == null && !baseExact &&
            (year == null || candidateYear != year)
        ) {
            return 0
        }
        // 片名完全一致时，年份只作为加分项：源站的「年份」经常是上架时间，不能因此否掉正确的片。
        // 只有「包含关系」才用年份硬拦，避免把《流浪地球 2》当成《流浪地球》。
        if (!exact && !baseExact && year != null && candidateYear != null &&
            kotlin.math.abs(year - candidateYear) > 1
        ) {
            return 0
        }
        val yearAligned = year != null && candidateYear == year
        val seasonAligned = querySeason != null && candidateSeason == querySeason
        // 只是「包含」时，必须有年份或季号对上：「流浪地球」不能认成「流浪地球 2」。
        if (!exact && !baseExact && !yearAligned && !seasonAligned) return 0
        var score = when {
            exact -> 8
            baseExact -> 7
            else -> 4
        }
        if (querySeason != null && candidateSeason == querySeason) score += 3
        if (candidateIsTV != null && candidateIsTV == isTV) score += 3
        if (year != null && candidateYear == year) score += 3
        if (votes > 0) score += 2
        return if (score >= minScore) score else 0
    }
}

/// 集数校验：源站集数与候选条目的集数对不上时，默认不允许覆盖资料。
///
/// 分级信任（误伤更小）：
/// 1. 同名 + 年份对得上 → 直接放行。同名同年极难撞车，短剧「源站 7 集 / 豆瓣 24 集」
///    这种是同一部的不同剪辑版，不该整条丢掉。
/// 2. 源站还没解析出集数，或候选没有集数（电影 / 综艺单集）。
/// 3. 相差不超过 max(2, 5%)。
/// 4. 片名带季号，候选给的是整部（多季累计），只取本季。
internal object TvEpisodeCheck {

    fun ok(
        siteCount: Int,
        candidateCount: Int,
        season: Int?,
        sameTitleAndYear: Boolean = false,
    ): Boolean {
        if (sameTitleAndYear) return true
        if (siteCount <= 1 || candidateCount <= 0) return true
        val tolerance = maxOf(2, siteCount / 20)
        if (kotlin.math.abs(siteCount - candidateCount) <= tolerance) return true
        // 季分割：第二季 12 集 vs 整部 36 集，季号能对上就放行。
        if (season != null) return true
        // 合辑 / 分段：36 与 12、24 这类整除关系也算同一条目。
        if (candidateCount % siteCount == 0 || siteCount % candidateCount == 0) return true
        return false
    }
}