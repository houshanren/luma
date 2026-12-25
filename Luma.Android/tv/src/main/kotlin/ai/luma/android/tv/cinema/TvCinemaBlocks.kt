package ai.luma.android.tv.cinema

/// 卡片形态决定「这块内容长什么样」：电影是宽幅剧照，短剧是竖屏，动漫/剧集是海报。
enum class CinemaCardShape { Poster, Wide, Vertical }

/// 主推位的四种版式：不同栏目用不同的「一眼看懂」方式。
///
/// - `Billboard`：通栏剧照 + 右下角 4 张下一部缩略图。电影、纪录片、体育、少儿、音乐会用它。
/// - `Marquee`：中间一张主推 + 左右两张压暗侧翼，屏上 3 部、队列 6 部轮换。推荐页用它。
/// - `Picks`：左边大图 + 右侧 3 条竖版候选（带集数），一屏 4 部。剧集、动漫、短剧用它。
/// - `Duo`：左边大图 + 右侧 3 张竖海报信息卡（带一句 remark），一屏 4 部。综艺、脱口秀、游戏、音乐用它。
enum class SpotlightStyle { Billboard, Marquee, Picks, Duo }

/// 每种版式一屏能放几部：导航列数、焦点 clamp 与骨架占位都读这个数。
fun SpotlightStyle.visibleCount(): Int = when (this) {
    SpotlightStyle.Billboard -> 5
    SpotlightStyle.Marquee -> 3
    SpotlightStyle.Picks -> 4
    SpotlightStyle.Duo -> 4
}

/// 影院页面的一块版式。
///
/// 以前每个栏目只有两种脸：推荐页「Hero + 横排」、其余栏目「一面海报墙」。
/// 现在整页由一组异质板块拼出来——同一条纵向列表里既有 16:9 主推、竖版精选条，
/// 也有带名次的榜单行、七列周历、竖排信息流，翻起来像一本杂志而不是一张表格。
sealed interface CinemaBlock {

    val key: String
    val itemCount: Int

    /// 这一块里最新的更新时间：标题旁写「3 小时前」用。榜单没有时间，返回 null。
    val newestAt: Long?

    /// 主推位：版式由栏目决定，`cards` 末尾几张是轮换队列（只换内容，不改版式）。
    data class Spotlight(
        val cards: List<CinemaCard>,
        val style: SpotlightStyle = SpotlightStyle.Picks,
    ) : CinemaBlock {
        override val key: String = "spotlight"
        /// 导航列数只算「屏上真能点到的那几部」，轮换队列不参与焦点。
        override val itemCount: Int get() = minOf(cards.size, style.visibleCount())
        override val newestAt: Long? get() = cards.maxOfOrNull { it.updatedAt ?: 0L }?.takeIf { it > 0 }
    }

    /// 「今晚看什么」：竖版精选条，每张卡下面带一句按规则生成的编辑语。
    data class Pitch(val cards: List<CinemaCard>) : CinemaBlock {
        override val key: String = "pitch"
        override val itemCount: Int get() = cards.size
        override val newestAt: Long? get() = cards.maxOfOrNull { it.updatedAt ?: 0L }?.takeIf { it > 0 }
    }

    /// 榜单行：大号名次 + 海报。条目不一定在本机片库里，点进去先按片名查一次。
    /// `total` 是这份榜单的完整条目数（豆瓣 Top250 就是 250）：比行内展示的多时，
    /// 行尾多一颗「查看全部」，点开进整页榜单。
    data class Rank(val chart: CinemaChart, val total: Int = 0) : CinemaBlock {
        override val key: String get() = "rank:${chart.id}"
        override val itemCount: Int get() = chart.items.size + if (total > chart.items.size) 1 else 0
        override val newestAt: Long? get() = null
    }

    /// 单行横排。`shape` 决定卡片形态：海报 / 16:9 宽卡（院线看板、综艺本期）/ 9:16 竖卡（短剧）。
    data class Rail(
        val title: String,
        val subtitle: String,
        val cards: List<CinemaCard>,
        val shape: CinemaCardShape = CinemaCardShape.Poster,
        val seeAll: Boolean = true,
    ) : CinemaBlock {
        override val key: String get() = "rail:$title"
        override val itemCount: Int get() = cards.size + if (seeAll) 1 else 0
        override val newestAt: Long? get() = cards.maxOfOrNull { it.updatedAt ?: 0L }?.takeIf { it > 0 }
    }

    /// 海报墙：块内自带若干行（每行 `columns` 张），焦点在块内上下左右走。
    /// 电影 / 少儿用它——大格子扫片，一屏能看到十几部。
    data class Grid(
        val title: String,
        val subtitle: String,
        val cards: List<CinemaCard>,
        val columns: Int = 5,
        /// 儿童友好模式：更大的字号与角标。
        val big: Boolean = false,
        val seeAll: Boolean = true,
    ) : CinemaBlock {
        override val key: String get() = "grid:$title"
        override val itemCount: Int get() = cards.size + if (seeAll) 1 else 0
        override val newestAt: Long? get() = cards.maxOfOrNull { it.updatedAt ?: 0L }?.takeIf { it > 0 }
    }

    /// 竖排信息流：一行一部，左侧剧照、右侧片名 + 简介。
    /// 票根（电影速览）/ 资讯时间流 / 体育日程共用它，只是行首那列文字不同。
    data class Stack(
        val title: String,
        val subtitle: String,
        val cards: List<CinemaCard>,
        /// 行首时间：日程 / 资讯用「今天 20:00」这类，没有就留空。
        val showTime: Boolean = false,
    ) : CinemaBlock {
        override val key: String get() = "stack:$title"
        override val itemCount: Int get() = cards.size
        override val newestAt: Long? get() = cards.maxOfOrNull { it.updatedAt ?: 0L }?.takeIf { it > 0 }
    }

    /// 七列周历：一列一天，列内竖排当天更新的剧。电视剧的「排播表」形态。
    data class Week(val days: List<CinemaDay>) : CinemaBlock {
        override val key: String = "week"
        override val itemCount: Int get() = days.sumOf { it.cards.size }
        override val newestAt: Long?
            get() = days.flatMap { it.cards }.maxOfOrNull { it.updatedAt ?: 0L }?.takeIf { it > 0 }
    }
}

data class CinemaDay(val label: String, val cards: List<CinemaCard>)

/// 每个栏目各自的「杂志目录」。
///
/// 两条硬规则贯穿所有栏目：
/// 1. **一页之内一部片只出现一次**（`Budget`）——主推看过的，横排里不再来一遍；
///    某块凑不满就从「还没用过的片」里按该块语义接着挑（高分块继续挑分数高的），
///    而不是把前面已经出现过的再摆一遍。
/// 2. **花絮 / 预告不进精选块**，只留在「最新上架」——那类条目占着主推位但不值得看。
internal object CinemaLayout {

    /// 栏目 → 主推版式。
    ///
    /// 一条硬规则：剧集类必须能看清「更新到第几集」，所以用带文字候选列的 `Picks`；
    /// 电影类看画面，用通栏 `Billboard`；推荐页要「一次给三部、但只有一部是主角」，用灯箱 `Marquee`；
    /// 综艺 / 脱口秀这类「一期一话题」的，用带一句 remark 的 `Duo`。
    fun spotlightStyle(channel: CinemaChannel): SpotlightStyle = when (channel) {
        CinemaChannel.Recommend -> SpotlightStyle.Marquee
        CinemaChannel.Series, CinemaChannel.Anime, CinemaChannel.Short -> SpotlightStyle.Picks
        CinemaChannel.Variety, CinemaChannel.Talk, CinemaChannel.Game, CinemaChannel.Music -> SpotlightStyle.Duo
        else -> SpotlightStyle.Billboard
    }

    fun blocks(
        channel: CinemaChannel,
        home: CinemaHome?,
        cards: List<CinemaCard>,
        charts: List<CinemaChart>,
        /// 真实在映清单（豆瓣正在热映）。空 = 没接通，院线看板退回「最近上线」。
        boxOffice: List<BoxOfficeItem> = emptyList(),
        /// 「查看全部」页重算用：不截断、不去重，得到这一行的完整候选。
        fullRows: Boolean = false,
    ): List<CinemaBlock> {
        val ratings = externalRatings(charts)
        val enriched = cards.map { it.withRating(ratings) }
        val clean = enriched.filterNot { it.isNoise }

        if (channel == CinemaChannel.Recommend) {
            val budget = Budget(fullRows)
            val hero = home?.hero.orEmpty().map { it.withRating(ratings) }
            val out = mutableListOf<CinemaBlock>()
            if (hero.isNotEmpty()) {
                // 屏上 3 部、队列 6 部：灯箱左右两侧轮换时才有东西可换。
                val picked = hero.take(6)
                out += CinemaBlock.Spotlight(picked, SpotlightStyle.Marquee)
                budget.mark(picked)
            }
            val rails = home?.rails.orEmpty()
            // 「今晚看什么」从热播里挑，避开主推位已经占掉的那几张。
            val pitch = budget.take(
                rails.firstOrNull { it.kind == CinemaRailKind.Hot }?.cards.orEmpty().map { it.withRating(ratings) },
                5,
            )
            if (pitch.size >= 3) out += CinemaBlock.Pitch(pitch)
            rankRows(charts, budget, max = 3).forEach { out += it }
            // 榜单里「本机真能播」的交集：比纯榜单更实用，点开就能播。
            // 只取前两张外部榜（本周口碑 / Top250），再多会把页面撑得太长。
            val localPool = (hero + rails.flatMap { it.cards }).map { it.withRating(ratings) }
            val localByTitle = localPool.distinctBy { it.key }.associateBy { normalizeTitle(it.title) }
            charts.filter { it.source != "本机可播" }.take(2).forEach { chart ->
                val matched = chart.items.sortedBy { it.rank }
                    .mapNotNull { item -> localByTitle[normalizeTitle(item.title)] }
                    .distinctBy { it.key }
                val picked = budget.take(matched, 12)
                if (picked.size >= 4) {
                    out += CinemaBlock.Rail(
                        "${chart.title} · 本机可播",
                        "榜单里能直接看的",
                        picked,
                    )
                }
            }
            rails.forEach { rail ->
                val picked = budget.take(rail.cards.map { it.withRating(ratings) }, 16)
                if (picked.size >= 4) out += CinemaBlock.Rail(rail.kind.title, rail.subtitle, picked)
            }
            return out
        }

        if (enriched.isEmpty()) return emptyList()
        val budget = Budget(fullRows)
        val byScore = clean.sortedByDescending { it.shownRating ?: it.score }
        val byTime = clean.sortedByDescending { it.updatedAt ?: 0L }

        val out = mutableListOf<CinemaBlock>()
        // 主推位：各栏目都一样，用口碑 + 热度最高的几张；版式按栏目挑。
        // 取 7 张：屏上最多 5 张，其余进轮换队列。
        if (byScore.size >= 3) {
            out += CinemaBlock.Spotlight(budget.take(byScore, 7), spotlightStyle(channel))
        }

        when (channel) {
            CinemaChannel.Movie -> {
                // 院线看板：真实在映（豆瓣 + TMDB 合并，按上映日期倒序，最多 50 部）。
                // 50 部拆成三行：本周 / 上周 / 更早——一屏先扫「这周上的」，
                // 想再往前翻一行就够，不必横按五十次。
                val localByTitle = clean.distinctBy { it.key }.associateBy { normalizeTitle(it.title) }
                val buckets = listOf(
                    Triple("本周上映", "刚上映的一周", 0..6),
                    Triple("上周上映", "上映 7–13 天", 7..13),
                    Triple("更早上映", "仍在上映", 14..90),
                )
                var rows = 0
                buckets.forEach { (label, subtitle, range) ->
                    val cards = boxOffice.filter { it.days in range }.map { item ->
                        val tag = releaseTag(item.days)
                        localByTitle[normalizeTitle(item.title)]?.copy(remark = "$tag · 可播")
                            ?: metaCard(
                                item.title,
                                item.year,
                                item.cover,
                                item.rating,
                                item.ratingSource,
                                remark = tag,
                            )
                    }
                    val picked = budget.take(cards, 50)
                    if (picked.isNotEmpty()) {
                        rows += 1
                        out += CinemaBlock.Rail(
                            "院线看板 · $label",
                            subtitle,
                            picked,
                            CinemaCardShape.Wide,
                            seeAll = false,
                        )
                    }
                }
                if (rows == 0) {
                    // 没接通 / 搜刮关掉：老实退回「最近上线」，不拿资源站的上传时间冒充院线。
                    out += CinemaBlock.Rail(
                        "院线看板",
                        "暂无院线数据 · 先看最近上线",
                        budget.take(byTime, 6),
                        CinemaCardShape.Wide,
                    )
                }
                rankRows(charts, budget, max = 3).forEach { out += it }
                // 大海报墙：一屏 24 张，扫片最快。源里评分标的少，多数片子没有分，
                // 所以「高分墙」不够 8 部时直接用热度序铺满，不能只露出两三张。
                val wall = rated(clean, 7.0).takeIf { it.size >= 8 } ?: byScore
                out += CinemaBlock.Grid("佳片墙", "按口碑与热度排 · 密排", budget.take(wall, 24), columns = 8)
                // 新片墙：只按时间排的第二面墙，和佳片墙互补。
                out += CinemaBlock.Grid("新片墙", "最近上架 · 密排扫片", budget.take(byTime, 32), columns = 8)
                val high = rated(clean, 7.5)
                if (high.size >= 4) {
                    out += CinemaBlock.Rail("高分电影", "站点评分 7.5 以上", budget.take(high, 16))
                }
                // 票根速览：一行一部，信息最全，留给「挑一部今晚看」的场景。
                out += CinemaBlock.Stack("片单速览", "一行一部 · 评分与简介都在", budget.take(byTime, 18))
                // 特征块不强补：不是多源 / 不是 4K 的片子塞进去反而算骗人。
                val multi = clean.filter { it.sourceCount >= 2 }
                if (multi.size >= 4) {
                    out += CinemaBlock.Rail("多源可播", "几个站同时有", budget.take(multi, 16))
                }
                val ultra = clean.filter { "4K" in it.qualities }
                if (ultra.size >= 4) {
                    out += CinemaBlock.Rail("4K 专区", "源里真标了 4K", budget.take(ultra, 16))
                }
                // 老片与冷门：年份只从 remark 里认，别拿源站上传时间当年份。
                val classic = clean.filter { card ->
                    val year = CinemaBadges.year(card.remark, null) ?: 0
                    year in 1950..2015 && (card.shownRating ?: 0.0) >= 7.0
                }.sortedByDescending { it.shownRating ?: 0.0 }
                if (classic.size >= 4) {
                    out += CinemaBlock.Rail("经典老片", "2015 年前 · 值得重看", budget.take(classic, 16))
                }
                val hidden = clean.filter { it.sourceCount == 1 && (it.shownRating ?: 0.0) >= 7.5 }
                if (hidden.size >= 4) {
                    out += CinemaBlock.Rail("冷门佳片", "只有一个源 · 评分不低", budget.take(hidden, 16))
                }
                // 按源站类型分栏（动作 / 喜剧 / 科幻 …）：换片换累了可以顺着类型翻。
                // 只有片量够的类型才单独成行，凑不满的塞进来只会显得页面在凑数。
                clean.asSequence()
                    .filter { it.typeName.isNotBlank() }
                    .groupBy { it.typeName }
                    .entries
                    .filter { it.value.size >= 10 }
                    .sortedByDescending { it.value.size }
                    .take(4)
                    .forEach { (type, list) ->
                        val picked = budget.take(list.sortedByDescending { it.shownRating ?: it.score }, 16)
                        if (picked.size >= 6) {
                            out += CinemaBlock.Rail(type, "按类型挑 · ${list.size} 部", picked)
                        }
                    }
            }
            CinemaChannel.Series -> {
                // 周历：一列一天。源站没有真正的排播表，就按真实更新时间落到周几，不编。
                out += CinemaBlock.Week(weekDays(clean, budget))
                rankRows(charts, budget, max = 2).forEach { out += it }
                // 补剧榜：完结优先，按集数从多到少，专治「想一口气刷完」。
                val finished = clean.filter { it.statusTag == "完结" }
                    .sortedByDescending { it.episodeCount ?: 0 }
                if (finished.size >= 4) {
                    out += CinemaBlock.Rail("补剧榜", "已完结 · 集数最全", budget.take(finished, 12))
                }
                val high = rated(clean, 8.0)
                if (high.size >= 4) out += CinemaBlock.Rail("高分剧集", "站点评分 8 分以上", budget.take(high, 12))
                out += CinemaBlock.Rail("多集连看", "更新较快", budget.take(byTime, 12))
                val multi = clean.filter { it.sourceCount >= 2 }
                if (multi.size >= 4) {
                    out += CinemaBlock.Rail("多源剧集", "几个站同时有", budget.take(multi, 12))
                }
                val classicTv = clean.filter { card ->
                    val year = CinemaBadges.year(card.remark, null) ?: 0
                    year in 1950..2018 && (card.shownRating ?: 0.0) >= 7.5
                }.sortedByDescending { it.shownRating ?: 0.0 }
                if (classicTv.size >= 4) {
                    out += CinemaBlock.Rail("经典老剧", "2018 年前 · 值得回看", budget.take(classicTv, 12))
                }
            }
            CinemaChannel.Variety -> {
                // 本期大横卡：一行一张 16:9，角标写期数。
                out += CinemaBlock.Rail("本期上新", "按最新一期排", budget.take(byTime, 8), CinemaCardShape.Wide)
                rankRows(charts, budget, max = 2).forEach { out += it }
                // 切片墙：小卡密排，一期里的名场面一眼扫完。
                out += CinemaBlock.Grid("名场面切片", "小卡密排 · 扫一眼就选", budget.take(byScore, 24), columns = 8)
                val high = rated(clean, 8.0)
                if (high.size >= 4) out += CinemaBlock.Rail("高分综艺", "站点评分 8 分以上", budget.take(high, 12))
                val multi = clean.filter { it.sourceCount >= 2 }
                if (multi.size >= 4) {
                    out += CinemaBlock.Rail("多源综艺", "几个站同时有", budget.take(multi, 12))
                }
            }
            CinemaChannel.Anime -> {
                // 季度新番表：连载中在上、已完结在下，像番剧站的季度页。
                val airing = clean.filter { it.statusTag != "完结" }.sortedByDescending { it.updatedAt ?: 0L }
                val done = clean.filter { it.statusTag == "完结" }
                if (airing.size >= 4) {
                    out += CinemaBlock.Rail("本季新番", "连载中", budget.take(airing, 12))
                }
                rankRows(charts, budget, max = 1).forEach { out += it }
                // 追番进度：按更新时间排，卡片底部带「看到 x%」与集数。
                out += CinemaBlock.Rail("追番进度", "按更新时间排 · 看到哪一集都记着", budget.take(byTime, 12))
                if (done.size >= 4) out += CinemaBlock.Rail("已完结", "可以一口气看完", budget.take(done, 12))
                val high = rated(clean, 8.0)
                if (high.size >= 4) {
                    out += CinemaBlock.Rail("高分番剧", "站点评分 8 分以上", budget.take(high, 12))
                }
                val movies = clean.filter { it.title.contains("剧场版") || it.title.contains("电影版") }
                if (movies.size >= 4) {
                    out += CinemaBlock.Rail("剧场版", "可以当电影看", budget.take(movies, 12))
                }
            }
            CinemaChannel.Sports -> {
                // 赛事日程：竖排时间轴，行首是上线时间；没有赛程接口就先按时间排。
                out += CinemaBlock.Stack("赛事日程", "今天 / 本周 · 按时间排", budget.take(byTime, 12), showTime = true)
                rankRows(charts, budget, max = 1).forEach { out += it }
                out += CinemaBlock.Rail("赛事集锦", "精彩回放", budget.take(byScore, 12), CinemaCardShape.Wide)
            }
            CinemaChannel.News -> {
                out += CinemaBlock.Stack("时间流", "最新资讯", budget.take(byTime, 12), showTime = true)
                out += CinemaBlock.Rail("热点视频", "按热度排", budget.take(byScore, 12), CinemaCardShape.Wide)
            }
            CinemaChannel.Kids -> {
                // 少儿：大字号大卡，去掉小角标，防误触。
                out += CinemaBlock.Grid("小朋友专区", "大图大字 · 好点", budget.take(byScore, 16), columns = 4, big = true)
                out += CinemaBlock.Rail("动画精选", "按热度排", budget.take(byScore, 12), CinemaCardShape.Wide)
            }
            CinemaChannel.Short -> {
                // 短剧：9:16 竖卡横排，像刷短视频一样选。
                out += CinemaBlock.Rail("一口气看完", "竖版 · 全集合集", budget.take(byTime, 12), CinemaCardShape.Vertical)
                rankRows(charts, budget, max = 1).forEach { out += it }
                out += CinemaBlock.Rail("甜宠 / 逆袭", "按热度排", budget.take(byScore, 12), CinemaCardShape.Vertical)
                val high = rated(clean, 7.5)
                if (high.size >= 4) {
                    out += CinemaBlock.Rail("高分短剧", "站点评分 7.5 以上", budget.take(high, 12), CinemaCardShape.Vertical)
                }
                val multi = clean.filter { it.sourceCount >= 2 }
                if (multi.size >= 4) {
                    out += CinemaBlock.Rail("多源短剧", "几个站同时有", budget.take(multi, 12), CinemaCardShape.Vertical)
                }
            }
            CinemaChannel.Documentary -> {
                out += CinemaBlock.Rail("专题合集", "深度长片", budget.take(byScore, 6), CinemaCardShape.Wide)
                rankRows(charts, budget, max = 1).forEach { out += it }
                val high = rated(clean, 8.0)
                if (high.size >= 4) out += CinemaBlock.Rail("高分纪录片", "站点评分 8 分以上", budget.take(high, 12))
                out += CinemaBlock.Rail("最新上架", "按更新时间排", budget.take(byTime, 12))
                val multi = clean.filter { it.sourceCount >= 2 }
                if (multi.size >= 4) {
                    out += CinemaBlock.Rail("多源纪录片", "几个站同时有", budget.take(multi, 12))
                }
            }
            CinemaChannel.Concert -> {
                out += CinemaBlock.Rail("现场精选", "按热度排", budget.take(byScore, 8), CinemaCardShape.Wide)
                rankRows(charts, budget, max = 1).forEach { out += it }
                out += CinemaBlock.Rail("最新上架", "按更新时间排", budget.take(byTime, 12))
                val multi = clean.filter { it.sourceCount >= 2 }
                if (multi.size >= 4) {
                    out += CinemaBlock.Rail("多源现场", "几个站同时有", budget.take(multi, 12))
                }
            }
            else -> {
                // 「最新上架」保留全部条目（含花絮 / 预告），其余块只吃干净片单。
                out += CinemaBlock.Rail(
                    "最新上架",
                    "按更新时间排",
                    budget.take(enriched.sortedByDescending { it.updatedAt ?: 0L }, 12),
                )
                rankRows(charts, budget, max = 1).forEach { out += it }
                val high = rated(clean, 7.0)
                if (high.size >= 4) out += CinemaBlock.Rail("高分推荐", "站点评分 7 分以上", budget.take(high, 12))
                val multi = clean.filter { it.sourceCount >= 2 }
                if (multi.size >= 4) out += CinemaBlock.Rail("多源可播", "几个站同时有", budget.take(multi, 12))
            }
        }
        return out.filter {
            it !is CinemaBlock.Rail || it.cards.size >= 4 || it.title.startsWith("院线看板")
        }
            .ifEmpty { listOf(CinemaBlock.Rail("全部影片", "浏览全部", cards.take(12))) }
            .filter { it.itemCount > 0 }
    }

    /// 榜单行：先按原文名次走，剔掉本页上文已经出现过的片，
    /// 再从榜单后半段补满 `size` 条并重排名次。
    ///
    /// 豆瓣榜默认拉 30 条就是为这里留的余量：缺格（1、2、4、7）比重复更难看，
    /// 补位之后「实时热门电影」会自然变成「本院线还没覆盖的热门」，和上文互补。
    private fun rankRows(
        charts: List<CinemaChart>,
        budget: Budget,
        max: Int,
        size: Int = 10,
    ): List<CinemaBlock> = charts.take(max).mapNotNull { chart ->
        val picked = ArrayList<CinemaChartItem>(size)
        for (item in chart.items.sortedBy { it.rank }) {
            if (picked.size >= size) break
            if (!budget.claim(item.title)) continue
            picked += item.copy(rank = picked.size + 1)
        }
        // 补不满一半就整块不摆：只剩三四条的榜看着像坏了。
        if (picked.size < 5) null else CinemaBlock.Rank(chart.copy(items = picked), total = chart.items.size)
    }

    /// 结构锁定：块的数量、种类、顺序都以第一次完整渲染为准。
    ///
    /// 静默刷新回来时只换「同一个 key 的块里的卡片」，不新增块、不删块、不换位置。
    /// 这样页面高度固定，焦点索引不会突然指向另一行，用户也不会看到整页往下跳。
    fun lock(locked: List<CinemaBlock>, computed: List<CinemaBlock>): List<CinemaBlock> {
        if (locked.isEmpty()) return computed
        val fresh = computed.associateBy { it.key }
        return locked.map { old ->
            val now = fresh[old.key]
            // 新数据里这块一张都没有了（源站下架）：保留旧内容，不让它凭空消失。
            if (now == null || now.itemCount == 0) old else now
        }
    }

    /// 标题旁的小字：`共 12 部 · 3 小时前`。榜单没有时间，只写条数。
    fun metaText(block: CinemaBlock, now: Long = System.currentTimeMillis()): String {
        val age = ageLabel(block.newestAt, now)
        return listOfNotNull("共 ${block.itemCount} 部", age).joinToString(" · ")
    }

    /// 推荐页某一行从更大的片池里重算：首页 rails 与行尾「查看全部」共用这一套判定，
    /// 规则只写一份，两处不会漂移（翻页补进来的片也能按同一语义接在该行后面）。
    /// `pool` 是已经聚合过的候选片池，不再按行内展示额度截断。
    fun recommendRailCards(
        kind: CinemaRailKind,
        pool: List<CinemaCard>,
        limit: Int = SEE_ALL_LIMIT,
    ): List<CinemaCard> {
        val now = System.currentTimeMillis()
        val picked = when (kind) {
            CinemaRailKind.MultiSource -> pool.filter { it.sourceCount >= 2 }
            CinemaRailKind.Hot -> pool.sortedByDescending { it.score }
            CinemaRailKind.Latest ->
                pool.filter { (it.updatedAt ?: 0L) >= now - 7 * 86_400_000L }.sortedByDescending { it.updatedAt }
            CinemaRailKind.Rated -> pool.filter { (it.rating ?: 0.0) >= 8.0 }.sortedByDescending { it.rating }
            CinemaRailKind.Fresh ->
                pool.filter { (it.updatedAt ?: 0L) >= now - 3 * 86_400_000L }.sortedByDescending { it.updatedAt }
            CinemaRailKind.Hidden ->
                pool.filter { it.sourceCount == 1 && (it.rating ?: 0.0) >= 7.0 }.sortedByDescending { it.rating }
            CinemaRailKind.Series -> pool.filter { card ->
                card.kind == CinemaKind.Series ||
                    (card.kind == CinemaKind.Unknown && (card.episodeCount ?: 0) > 1)
            }.sortedByDescending { it.score }
            CinemaRailKind.Ultra -> pool.filter { "4K" in it.qualities }.sortedByDescending { it.score }
            CinemaRailKind.Finished ->
                pool.filter { it.statusTag == "完结" && (it.episodeCount ?: 0) >= 8 }
                    .sortedByDescending { it.episodeCount ?: 0 }
            CinemaRailKind.LongSeries ->
                pool.filter { (it.episodeCount ?: 0) >= 30 }.sortedByDescending { it.episodeCount ?: 0 }
            CinemaRailKind.Classic -> pool.filter { card ->
                // 年份从 remark 里认：updatedAt 是源站上传时间，不是上映年。
                val year = CinemaBadges.year(card.remark, null) ?: 0
                year in 1950..2015 && (card.rating ?: 0.0) >= 7.0
            }.sortedByDescending { it.rating ?: 0.0 }
            CinemaRailKind.MoviePick -> pickByChannel(pool, CinemaChannel.Movie)
            CinemaRailKind.SeriesPick -> pickByChannel(pool, CinemaChannel.Series)
            CinemaRailKind.VarietyPick -> pickByChannel(pool, CinemaChannel.Variety)
            CinemaRailKind.AnimePick -> pickByChannel(pool, CinemaChannel.Anime)
            CinemaRailKind.DocPick -> pickByChannel(pool, CinemaChannel.Documentary)
            CinemaRailKind.ShortPick -> pickByChannel(pool, CinemaChannel.Short)
            CinemaRailKind.KidsPick -> pickByChannel(pool, CinemaChannel.Kids)
            CinemaRailKind.ConcertPick -> pickByChannel(pool, CinemaChannel.Concert)
            else -> pool
        }
        return picked.distinctBy { it.key }.take(limit)
    }

    private fun pickByChannel(pool: List<CinemaCard>, channel: CinemaChannel): List<CinemaCard> =
        pool.filter { channel.accepts(it.kind, it.typeName) }.sortedByDescending { it.score }

    private fun ageLabel(at: Long?, now: Long): String? {
        if (at == null || at <= 0L || at > now) return null
        val minutes = (now - at) / 60_000L
        return when {
            minutes < 60 -> "刚刚更新"
            minutes < 24 * 60 -> "${minutes / 60} 小时前"
            minutes < 7 * 24 * 60 -> "${minutes / (24 * 60)} 天前"
            else -> null
        }
    }

    /// 「查看全部」页最多铺多少张：再多遥控器也翻不完，还会把这台机器的列表撑大。
    private const val SEE_ALL_LIMIT = 240

    /// 一页之内的一次性配额：同一部片只让第一块拿走，后面的块自动跳过。
    ///
    /// 判重用「归一化片名」而不是 `card.key`：各源对同一部片的写法不同
    /// （「熊家餐馆2026」/「熊家餐馆」、带不带「第二季」），按 key 判会把它们当成两部片，
    /// 于是同一部剧在相邻两块里各出现一次——这正是用户看到的重复。
    private class Budget(
        /// 「查看全部」页用：不按行内展示额度截断，也不做跨块去重——
        /// 这一页只要把某一行（或某一面墙）能匹配到的条目尽可能铺全。
        private val full: Boolean = false,
    ) {
        private val used = HashSet<String>()

        fun take(pool: List<CinemaCard>, count: Int): List<CinemaCard> {
            if (count <= 0) return emptyList()
            if (full) return pool.distinctBy { it.key }.take(SEE_ALL_LIMIT)
            val out = ArrayList<CinemaCard>(count)
            for (card in pool) {
                if (out.size >= count) break
                if (used.add(dedupeKey(card.title))) out += card
            }
            return out
        }

        fun mark(cards: List<CinemaCard>) {
            cards.forEach { used += dedupeKey(it.title) }
        }

        /// 榜单条目占位：返回 false 表示本页上文已经出现过，这一条要跳过。
        /// 榜单不是卡片，只能走这条按片名的通道，才能和院线 / 墙共用同一份配额。
        fun claim(title: String): Boolean = used.add(dedupeKey(title))
    }

    /// 判重用的片名：去标点、去「第 x 季」、去结尾年份。
    /// 代价是同名的不同年份版本会被并成一部，但比一屏里反复出现同一部剧要好。
    private fun dedupeKey(title: String): String =
        normalizeTitle(title).replace(Regex("""(19|20)\d{2}$"""), "")

    /// 外部评分表：榜单里的片名 → (分数, 来源)。
    /// 豆瓣 / TMDB 的条目和源站条目没有共同 id，只能按片名对齐。
    private fun externalRatings(charts: List<CinemaChart>): Map<String, Pair<Double, String>> {
        if (charts.isEmpty()) return emptyMap()
        val map = HashMap<String, Pair<Double, String>>()
        charts.forEach { chart ->
            // 「本机可播」是拿本地片单现算的兜底榜，不是外部打分，不能当质量基准。
            if (chart.source == "本机可播") return@forEach
            val source = chart.source.ifBlank { "外部" }
            chart.items.forEach { item ->
                val rating = item.rating ?: return@forEach
                val key = normalizeTitle(item.title)
                if (key.isNotEmpty()) map.putIfAbsent(key, rating to source)
            }
        }
        return map
    }

    private fun CinemaCard.withRating(table: Map<String, Pair<Double, String>>): CinemaCard {
        if (externalRating != null) return this
        val hit = table[normalizeTitle(title)] ?: return this
        return copy(externalRating = hit.first, externalSource = hit.second)
    }

    /// 片名归一：去掉标点、空格与「第 x 季」这类尾巴，让「庆余年 第二季」和「庆余年第二季」能对上。
    private fun normalizeTitle(title: String): String =
        title.lowercase()
            .replace(Regex("""[\s·:：,，.。\-—_()（）\[\]【】!！?？'"/、|+&…]"""), "")
            .replace(Regex("""第[一二三四五六七八九十0-9]+季"""), "")

    /// 院线卡角标：刚上映的写「今天上映」，比「上映 0 天」像人话。
    private fun releaseTag(days: Int): String = when (days) {
        0 -> "今天上映"
        1 -> "昨天上映"
        else -> "上映 $days 天"
    }

    private fun rated(cards: List<CinemaCard>, min: Double): List<CinemaCard> =
        cards.filter { (it.shownRating ?: 0.0) >= min }
            .sortedByDescending { it.shownRating ?: 0.0 }
            .take(18)

    /// 按「真实更新时间」落到周一到周日：源站没有排播接口，就不假装知道周几更新，
    /// 只把过去 7 天更新过的剧按星期摆好，列标题写「周一」这种。
    /// 同一天里同一部剧只出现一次，跨天也不重复（周历共用整页配额）。
    private fun weekDays(cards: List<CinemaCard>, budget: Budget): List<CinemaDay> {
        val labels = listOf("周一", "周二", "周三", "周四", "周五", "周六", "周日")
        val buckets = labels.associateWith { mutableListOf<CinemaCard>() }
        val calendar = java.util.Calendar.getInstance()
        cards.sortedByDescending { it.updatedAt ?: 0L }.forEach { card ->
            val at = card.updatedAt ?: return@forEach
            calendar.timeInMillis = at
            // Calendar 的 SUNDAY=1，换成「周一开头」的下标。
            val index = (calendar.get(java.util.Calendar.DAY_OF_WEEK) + 5) % 7
            val bucket = buckets[labels[index]] ?: return@forEach
            if (bucket.size < 4) bucket += card
        }
        // 配额在周历里按列消耗：同一天里不可能重复，跨天靠 updatedAt 天然只落一列。
        return labels.map { label ->
            CinemaDay(label, budget.take(buckets[label].orEmpty(), 4))
        }
    }

    /// 竖版精选条下面那句编辑语：只用片子自带的评分 / 集数 / 更新时间拼，
    /// 不编不存在的卖点——认不出就退回源里的 remark。
    fun pitchLine(card: CinemaCard): String {
        val rating = card.shownRating ?: 0.0
        val episodes = card.episodeCount ?: 0
        return when {
            rating >= 9.0 -> "9 分档 · 值得熬夜"
            rating >= 8.0 -> "口碑不错 · ${String.format(java.util.Locale.US, "%.1f", rating)} 分"
            episodes >= 12 -> "已 ${episodes} 集 · 适合连刷"
            card.statusTag == "新" -> "刚上线 · 趁热看"
            card.sourceCount >= 2 -> "多源可播 · 切换不卡"
            card.qualities.isNotEmpty() -> "${card.qualities.first()} 画质"
            card.remark.isNotBlank() -> card.remark.take(12)
            else -> "编辑推荐"
        }
    }
}