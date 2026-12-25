package ai.luma.android.mobile

import ai.luma.android.core.CatalogCategory
import ai.luma.android.core.CatalogItem
import ai.luma.android.core.CatalogSource
import ai.luma.android.core.TrailEntry
import android.content.Context
import java.time.LocalDate
import java.util.Locale

// 在线影院的数据编排：全部在本机计算，不发请求。
// 与 iOS `MobileCinemaHomeBuilder` / `MobileChannelHomeBuilder` 同一套口径，
// 聚合、轮播、栏目、频道配方都只读已经拉回来的导轨。

/// 片名归一：跨源合并同一部片时剪掉括号、季数、年份与画质标记。
internal object CinemaKey {
    fun of(title: String): String = title.lowercase()
        .replace(Regex("[\\s·:：\\-—_（）()\\[\\]【】]"), "")

    /// 从片名 / 备注里取四位年份。
    fun year(text: String?): Int? {
        val match = Regex("(?<!\\d)(19|20)\\d{2}(?!\\d)").find(text.orEmpty()) ?: return null
        return match.value.toIntOrNull()
    }
}

/// 一条跨源导轨：本站某个源的首页 / 分类 / 搜索结果。
internal data class CinemaRail(
    val source: CatalogSource,
    val items: List<CatalogItem> = emptyList(),
    val error: String? = null,
    val page: Int = 1,
    val hasMore: Boolean = false,
    val category: CatalogCategory? = null,
    val keyword: String? = null,
)

/// 影院首页的一张卡：可播条目，或只有片名与海报的外部榜单条目。
internal data class CinemaCard(
    val id: String,
    val kind: Kind,
    val title: String,
    val posterURL: String,
    val badge: String? = null,
    val rating: String? = null,
    val status: String? = null,
    val note: String = "",
    val source: CatalogSource? = null,
    val item: CatalogItem? = null,
    val sourceCount: Int = 1,
) {
    enum class Kind { Playable, External }

    val isPlayable: Boolean get() = kind == Kind.Playable
}

/// 首页栏目。
internal enum class CinemaRailKind(val title: String) {
    MultiSource("多源精选"),
    Exclusive("专属推荐"),
    ForYou("猜你喜欢"),
    Hot("热播榜"),
    Latest("最新榜"),
    Rated("高分榜"),
    DoubanTop("豆瓣榜"),
    TmdbTop("TMDB 高分"),
    Trending("热搜"),
}

internal data class CinemaSection(
    val kind: CinemaRailKind,
    val subtitle: String,
    val cards: List<CinemaCard>,
)

internal data class CinemaHome(
    val hero: List<CinemaCard> = emptyList(),
    val sections: List<CinemaSection> = emptyList(),
)

/// 外部榜单条目（豆瓣 / TMDB）：只有片名、海报与评分。
internal data class CinemaHotItem(
    val id: String,
    val title: String,
    val posterURL: String,
    val rating: String? = null,
    val isTV: Boolean? = null,
    val note: String = "",
)

// MARK: - 首屏编排

internal object CinemaHomeBuilder {

    private data class Aggregate(
        var item: CatalogItem,
        var source: CatalogSource,
        val sources: MutableSet<String>,
        var bestRank: Int,
        var score: Double,
        var newest: Long?,
        val categoryKeys: MutableSet<String>,
    ) {
        val key: String get() = CinemaKey.of(item.title)
        val rating: Double? get() = cinemaRatingValue(item.remark)
    }

    fun build(
        rails: List<CinemaRail>,
        douban: List<CinemaHotItem> = emptyList(),
        tmdb: List<CinemaHotItem> = emptyList(),
        doubanTop: List<CinemaHotItem> = emptyList(),
        tmdbTop: List<CinemaHotItem> = emptyList(),
        watched: List<TrailEntry> = emptyList(),
        searchWords: List<String> = emptyList(),
        heroLimit: Int = 8,
        railLimit: Int = 9,
        railMinimum: Int = 6,
    ): CinemaHome {
        val all = aggregate(rails)
        if (all.isEmpty()) return CinemaHome()
        val hero = buildHero(all, douban, tmdb, heroLimit)
        val heroKeys = hero.map { it.id }.toSet()
        val sections = buildSections(
            all = all,
            douban = douban,
            doubanTop = doubanTop,
            tmdbTop = tmdbTop,
            watched = watched,
            searchWords = searchWords,
            heroKeys = heroKeys,
            limit = railLimit,
            minimum = railMinimum,
        )
        return CinemaHome(hero = hero, sections = sections)
    }

    /// 只做跨源聚合、不做首屏编排：频道页要把同一批卡片按自己的配方重排。
    fun aggregateCards(rails: List<CinemaRail>): List<CinemaCard> = aggregate(rails).map { entry ->
        playableCard(entry, badge = if (entry.sources.size >= 2) "${entry.sources.size} 源" else null)
    }

    // MARK: 跨源聚合

    private fun aggregate(rails: List<CinemaRail>): List<Aggregate> {
        val map = linkedMapOf<String, Aggregate>()
        rails.forEach { rail ->
            rail.items.take(30).forEachIndexed { index, item ->
                val key = CinemaKey.of(item.title)
                if (key.length < 2) return@forEachIndexed
                val rankBonus = maxOf(0, 12 - index).toDouble()
                val categoryKey = item.typeId.takeIf { it.isNotBlank() }?.let { "${rail.source.id}|$it" }
                    ?: item.typeName.takeIf { it.isNotBlank() }?.let { "${rail.source.id}|$it" }
                val existing = map[key]
                if (existing != null) {
                    existing.sources += rail.source.id
                    existing.bestRank = minOf(existing.bestRank, index)
                    existing.score += rankBonus
                    // 代表条目优先用有封面的那条，点进详情才不会空图。
                    if (existing.item.coverURL.isEmpty() && item.coverURL.isNotEmpty()) {
                        existing.item = item
                        existing.source = rail.source
                    }
                    val date = item.publishedAtMs
                    if (date != null && date > (existing.newest ?: Long.MIN_VALUE)) existing.newest = date
                    categoryKey?.let { existing.categoryKeys += it }
                } else {
                    map[key] = Aggregate(
                        item = item,
                        source = rail.source,
                        sources = mutableSetOf(rail.source.id),
                        bestRank = index,
                        score = rankBonus,
                        newest = item.publishedAtMs,
                        categoryKeys = categoryKey?.let { mutableSetOf(it) } ?: mutableSetOf(),
                    )
                }
            }
        }

        val now = System.currentTimeMillis()
        map.values.forEach { entry ->
            // 覆盖源数是最强的「全网热」信号，其次才是名次与新鲜度。
            entry.score += (entry.sources.size - 1) * 30.0
            entry.newest?.let { date ->
                val days = (now - date) / 86_400_000.0
                when {
                    days <= 1 -> entry.score += 12
                    days <= 3 -> entry.score += 8
                    days <= 7 -> entry.score += 4
                }
            }
        }
        return map.values.sortedWith(
            compareByDescending<Aggregate> { it.score }
                .thenByDescending { it.newest ?: Long.MIN_VALUE }
                .thenBy { it.bestRank },
        )
    }

    // MARK: 轮播

    private fun buildHero(
        all: List<Aggregate>,
        douban: List<CinemaHotItem>,
        tmdb: List<CinemaHotItem>,
        limit: Int,
    ): List<CinemaCard> {
        val cards = mutableListOf<CinemaCard>()
        val seen = mutableSetOf<String>()
        fun append(card: CinemaCard) {
            if (cards.size >= limit) return
            if (seen.add(card.id)) cards += card
        }

        // 多源重合排最前：这一类点开就能播，是唯一「可验证的热」。
        all.filter { it.sources.size >= 2 }.forEach { append(playableCard(it, badge = null)) }
        douban.forEach { if (cards.size < limit) append(externalOrPlayable(it, all, "豆瓣热门")) }
        tmdb.forEach { if (cards.size < limit) append(externalOrPlayable(it, all, "TMDB 周榜")) }
        all.sortedByDescending { it.newest ?: Long.MIN_VALUE }.forEach { append(playableCard(it, null)) }
        all.forEach { append(playableCard(it, null)) }
        return cards
    }

    private fun externalOrPlayable(item: CinemaHotItem, all: List<Aggregate>, note: String): CinemaCard {
        val key = CinemaKey.of(item.title)
        all.firstOrNull { it.key == key }?.let { return playableCard(it, null) }
        return CinemaCard(
            id = "external|${item.id}",
            kind = CinemaCard.Kind.External,
            title = item.title,
            posterURL = item.posterURL,
            rating = item.rating,
            status = "待找源",
            note = "$note · 待找源",
            sourceCount = 0,
        )
    }

    private fun playableCard(entry: Aggregate, badge: String?): CinemaCard = CinemaCard(
        id = "play|${entry.key}",
        kind = CinemaCard.Kind.Playable,
        title = entry.item.title,
        posterURL = entry.item.coverURL,
        badge = badge,
        rating = entry.rating?.let { String.format(Locale.US, "%.1f", it) },
        status = cinemaStatus(entry.item),
        note = entry.item.remark.ifBlank { entry.source.name },
        source = entry.source,
        item = entry.item,
        sourceCount = entry.sources.size,
    )

    // MARK: 栏目

    private fun buildSections(
        all: List<Aggregate>,
        douban: List<CinemaHotItem>,
        doubanTop: List<CinemaHotItem>,
        tmdbTop: List<CinemaHotItem>,
        watched: List<TrailEntry>,
        searchWords: List<String>,
        heroKeys: Set<String>,
        limit: Int,
        minimum: Int,
    ): List<CinemaSection> {
        val used = heroKeys.toMutableSet()
        val sections = mutableListOf<CinemaSection>()

        fun take(kind: CinemaRailKind, subtitle: String, pool: List<CinemaCard>, numbered: Boolean = false) {
            val picked = mutableListOf<CinemaCard>()
            val seen = mutableSetOf<String>()
            for (card in pool) {
                if (card.id in used || !seen.add(card.id)) continue
                picked += card
                if (picked.size >= limit) break
            }
            // 不足一栏下限时允许与前几栏重复，保证每栏至少 6 条，不露残缺卡。
            if (picked.size < minimum) {
                for (card in pool) {
                    if (!seen.add(card.id)) continue
                    picked += card
                    if (picked.size >= limit) break
                }
            }
            if (picked.size < minimum) return
            val cards = if (numbered) picked.mapIndexed { index, card -> card.copy(badge = "${index + 1}") } else picked
            used += cards.map { it.id }
            sections += CinemaSection(kind, subtitle, cards)
        }

        // 热搜：本机搜索词命中片名，再用豆瓣热门补位。
        val trending = mutableListOf<CinemaCard>()
        val trendingSeen = mutableSetOf<String>()
        searchWords.take(10).forEach { word ->
            val key = CinemaKey.of(word)
            if (key.length < 2) return@forEach
            val hit = all.firstOrNull { it.key.contains(key) || key.contains(it.key) } ?: return@forEach
            val card = playableCard(hit, "搜过")
            if (trendingSeen.add(card.id)) trending += card
        }
        douban.forEach { item ->
            val card = externalOrPlayable(item, all, "豆瓣热门")
            if (trendingSeen.add(card.id)) trending += card
            if (trending.size >= limit) return@forEach
        }
        take(CinemaRailKind.Trending, "你在搜的 + 豆瓣热门", trending)

        take(CinemaRailKind.DoubanTop, "豆瓣评分榜", cardList(doubanTop, all, "豆瓣榜"))

        val multi = all.filter { it.sources.size >= 2 }
        take(CinemaRailKind.MultiSource, "几个源同时推", multi.map { playableCard(it, "${it.sources.size} 源") })

        val taste = buildTaste(all, watched, searchWords)
        val exclusivePool = multi.ifEmpty { all }
        take(
            CinemaRailKind.Exclusive,
            if (taste.hasSignal) "多源里挑你会看的" else "多源里分最高的",
            exclusivePool.sortedByDescending { taste.score(it) }.map { playableCard(it, null) },
        )

        take(CinemaRailKind.ForYou, taste.subtitle, taste.pool)

        val recentCutoff = System.currentTimeMillis() - 7 * 86_400_000L
        take(
            CinemaRailKind.Hot,
            "按全网热度",
            all.filter { it.newest == null || it.newest!! >= recentCutoff }.map { playableCard(it, null) },
            numbered = true,
        )
        take(
            CinemaRailKind.Latest,
            "近 7 天更新",
            all.filter { (it.newest ?: Long.MIN_VALUE) >= recentCutoff }
                .sortedByDescending { it.newest ?: Long.MIN_VALUE }
                .map { playableCard(it, null) },
        )
        take(
            CinemaRailKind.Rated,
            "站点评分 8 分以上",
            all.filter { (it.rating ?: 0.0) >= 8 }
                .sortedByDescending { it.rating ?: 0.0 }
                .map { playableCard(it, null) },
        )
        take(CinemaRailKind.TmdbTop, "TMDB 评分榜", cardList(tmdbTop, all, "TMDB 高分"))
        return sections
    }

    private fun cardList(items: List<CinemaHotItem>, all: List<Aggregate>, note: String): List<CinemaCard> {
        val seen = mutableSetOf<String>()
        return items.mapNotNull { item ->
            val card = externalOrPlayable(item, all, note)
            if (seen.add(card.id)) card else null
        }
    }

    // MARK: 猜你喜欢

    private class Taste(
        val subtitle: String,
        val hasSignal: Boolean,
        val pool: List<CinemaCard>,
        val score: (Aggregate) -> Double,
    )

    /// 只用端上真实拿得到的数据：同源同分类、搜索词命中、同源；已看过降权但不剔除。
    private fun buildTaste(all: List<Aggregate>, watched: List<TrailEntry>, searchWords: List<String>): Taste {
        val watchedKeys = mutableSetOf<String>()
        val watchedSources = mutableSetOf<String>()
        val watchedCategories = mutableSetOf<String>()
        watched.take(12).forEach { progress ->
            watchedKeys += CinemaKey.of(progress.title)
            if (progress.sourceID.isNotBlank()) watchedSources += progress.sourceID
            all.firstOrNull { it.source.id == progress.sourceID && it.item.id == progress.itemID }
                ?.let { watchedCategories += it.categoryKeys }
        }
        val words = searchWords.take(8).map { CinemaKey.of(it) }.filter { it.length >= 2 }

        fun preference(entry: Aggregate): Double {
            var score = 0.0
            if (watchedCategories.isNotEmpty() && watchedCategories.any { it in entry.categoryKeys }) score += 6
            words.forEachIndexed { index, word ->
                if (entry.key.contains(word) || word.contains(entry.key)) {
                    score += (8 - index) * 0.8
                    return@forEachIndexed
                }
            }
            if (entry.source.id in watchedSources) score += 1.5
            if (entry.key in watchedKeys) score -= 4
            score += entry.score * 0.01 + (entry.rating ?: 0.0) * 0.05
            return score
        }

        val hasSignal = watchedCategories.isNotEmpty() || watchedKeys.isNotEmpty() || words.isNotEmpty()
        return Taste(
            subtitle = if (hasSignal) "按你看过的题材" else "高分新片先看",
            hasSignal = hasSignal,
            pool = all.sortedByDescending { preference(it) }.map { playableCard(it, null) },
            score = ::preference,
        )
    }
}

// MARK: - 频道

/// 影院里的常规频道：共用一套骨架，差异只在配方。
internal enum class CinemaChannelKind(val title: String, val aliases: List<String>) {
    Drama("电视剧", listOf("电视剧", "连续剧", "剧集")),
    Movie("电影", listOf("电影")),
    Variety("综艺", listOf("综艺")),
    Documentary("纪录片", listOf("纪录片", "记录片", "纪实")),
    ShortPlay("短剧", listOf("短剧", "微短剧", "漫剧", "爽剧")),
    Anime("动漫", listOf("动漫", "动画", "番剧")),
    Kids("少儿", listOf("少儿", "儿童", "亲子", "儿歌")),
    Sports("体育", listOf("体育", "体院", "赛事", "足球", "篮球", "NBA")),
    Concert("演唱会", listOf("演唱会", "音乐现场", "演出", "晚会")),
    Generic("", emptyList());

    companion object {
        fun match(category: String): CinemaChannelKind? {
            val name = category.trim()
            if (name.isEmpty()) return null
            entries.firstOrNull { it.aliases.contains(name) }?.let { return it }
            return entries.firstOrNull { kind ->
                kind != Generic && kind.aliases.any { name.contains(it) }
            }
        }
    }
}

internal data class CinemaHeatDay(val day: LocalDate, val count: Int)

internal enum class CinemaBlockStyle { Grid3, Grid2Wide, Immersive, ShortGrid }

internal data class CinemaChannelBlock(
    val id: String,
    val title: String,
    val subtitle: String,
    val style: CinemaBlockStyle,
    val cards: List<CinemaCard>,
)

internal data class CinemaChannelHome(
    val focus: List<CinemaCard> = emptyList(),
    val summary: String = "",
    val heat: List<CinemaHeatDay> = emptyList(),
    val blocks: List<CinemaChannelBlock> = emptyList(),
    val total: Int = 0,
)

internal object CinemaChannelHomeBuilder {

    fun build(
        kind: CinemaChannelKind,
        cards: List<CinemaCard>,
        doubanTop: List<CinemaHotItem> = emptyList(),
        heatDay: LocalDate? = null,
        today: LocalDate = LocalDate.now(),
        focusLimit: Int = 4,
        blockLimit: Int = 9,
        blockMinimum: Int = 3,
    ): CinemaChannelHome {
        val all = cards.filter { it.title.isNotEmpty() }
        val heat = heat(all, today)
        if (all.isEmpty()) return CinemaChannelHome(heat = heat)

        val scoped = heatDay?.let { day -> all.filter { publishedDay(it.item) == day } } ?: all
        val scored = scoped.sortedWith(
            compareByDescending<CinemaCard> { score(it) }
                .thenByDescending { it.item?.publishedAtMs ?: Long.MIN_VALUE }
                .thenBy { it.title },
        )

        val used = mutableSetOf<String>()
        val focus = pick(scored, focusLimit, 0, used) { it.isPlayable && it.posterURL.isNotEmpty() }

        val blocks = mutableListOf<CinemaChannelBlock>()
        fun add(id: String, title: String, subtitle: String, style: CinemaBlockStyle, pool: List<CinemaCard>) {
            val picked = pick(pool, blockLimit, blockMinimum, used) { true }
            if (picked.isEmpty()) return
            blocks += CinemaChannelBlock(id, title, subtitle, style, picked)
        }

        when (kind) {
            CinemaChannelKind.Drama -> {
                add("drama.ongoing", "正在连载", "更新得最勤的在前", CinemaBlockStyle.Grid3,
                    scored.filter { cinemaAirState(it.item?.remark).ongoing })
                add("drama.ended", "已完结", "可以一口气看完", CinemaBlockStyle.Grid3,
                    scored.filter { cinemaAirState(it.item?.remark).ended })
                add("drama.douban", "豆瓣高分", "站内能播的优先", CinemaBlockStyle.Grid3,
                    doubanCards(doubanTop, scored))
            }
            CinemaChannelKind.ShortPlay -> {
                add("short.ended", "完结 · 一口气看完", "不用等更新", CinemaBlockStyle.ShortGrid,
                    scored.filter { cinemaAirState(it.item?.remark).ended })
                add("short.ongoing", "连载中", "还在更，先追这些", CinemaBlockStyle.ShortGrid,
                    scored.filter { cinemaAirState(it.item?.remark).ongoing })
                add("short.all", "全部短剧", "${scoped.size} 部", CinemaBlockStyle.ShortGrid, scored)
            }
            CinemaChannelKind.Movie -> {
                add("movie.douban", "豆瓣高分", "站内能播的优先", CinemaBlockStyle.Grid2Wide,
                    doubanCards(doubanTop, scored))
                add("movie.all", "全部电影", "按更新与口碑排", CinemaBlockStyle.Grid2Wide, scored)
            }
            CinemaChannelKind.Variety -> {
                add("variety.episodes", "追更中", "更新到第几期都在这", CinemaBlockStyle.Grid3,
                    scored.filter { cinemaAirState(it.item?.remark).ongoing })
                add("variety.all", "全部综艺", "按更新与口碑排", CinemaBlockStyle.Grid3, scored)
            }
            CinemaChannelKind.Documentary -> add("doc.all", "慢慢看", "自然 · 历史 · 美食 · 人文",
                CinemaBlockStyle.Immersive, scored)
            CinemaChannelKind.Anime -> {
                add("anime.ongoing", "新番连载", "更新得最勤的在前", CinemaBlockStyle.Grid3,
                    scored.filter { cinemaAirState(it.item?.remark).ongoing })
                add("anime.ended", "已完结", "补番不用等", CinemaBlockStyle.Grid3,
                    scored.filter { cinemaAirState(it.item?.remark).ended })
                add("anime.kids", "少儿向", "奥特曼 · 佩奇 · 汪汪队", CinemaBlockStyle.Grid3,
                    scored.filter { isKidsFacing(it.title) })
                add("anime.douban", "豆瓣高分", "站内能播的优先", CinemaBlockStyle.Grid3,
                    doubanCards(doubanTop, scored))
            }
            CinemaChannelKind.Kids -> {
                add("kids.latest", "最近更新", "近 7 天上的新片", CinemaBlockStyle.Grid2Wide,
                    scored.filter { isRecent(it.item?.publishedAtMs, today) })
                add("kids.all", "全部少儿", "${scoped.size} 部", CinemaBlockStyle.Grid2Wide, scored)
            }
            CinemaChannelKind.Sports -> {
                add("sports.latest", "最近更新", "刚结束的排前面", CinemaBlockStyle.Grid2Wide,
                    scored.filter { isRecent(it.item?.publishedAtMs, today) })
                add("sports.all", "全部体育", "${scoped.size} 部", CinemaBlockStyle.Grid2Wide, scored)
            }
            CinemaChannelKind.Concert -> add("concert.all", "全部演唱会", "现场为大图让路",
                CinemaBlockStyle.Immersive, scored)
            CinemaChannelKind.Generic -> {
                add("generic.latest", "最近更新", "近 7 天上的新片", CinemaBlockStyle.Grid3,
                    scored.filter { isRecent(it.item?.publishedAtMs, today) })
                add("generic.all", "全部", "${scoped.size} 部", CinemaBlockStyle.Grid3, scored)
            }
        }

        return CinemaChannelHome(
            focus = focus,
            summary = summary(kind, scoped, heat),
            heat = heat,
            blocks = blocks,
            total = scoped.size,
        )
    }

    private fun score(card: CinemaCard): Double {
        var value = maxOf(1, card.sourceCount) * 30.0
        if (card.isPlayable) value += 12
        if (card.posterURL.isNotEmpty()) value += 6
        card.rating?.toDoubleOrNull()?.let { value += it }
        return value
    }

    private fun pick(
        pool: List<CinemaCard>,
        limit: Int,
        minimum: Int,
        used: MutableSet<String>,
        accept: (CinemaCard) -> Boolean,
    ): List<CinemaCard> {
        val first = mutableListOf<CinemaCard>()
        val fallback = mutableListOf<CinemaCard>()
        val seen = mutableSetOf<String>()
        for (card in pool) {
            if (!accept(card) || !seen.add(card.id)) continue
            if (card.id in used) fallback += card else first += card
            if (first.size >= limit) break
        }
        val result = first.toMutableList()
        if (result.size < minimum) {
            fallback.forEach { card ->
                if (result.size >= limit) return@forEach
                if (result.none { it.id == card.id }) result += card
            }
        }
        used += result.map { it.id }
        return result
    }

    /// 豆瓣高分榜按片名归一匹配：只在「当前频道已加载」的片里挑，不越界。
    private fun doubanCards(top: List<CinemaHotItem>, cards: List<CinemaCard>): List<CinemaCard> {
        if (top.isEmpty()) return emptyList()
        val byKey = mutableMapOf<String, CinemaCard>()
        cards.forEach { card -> byKey.putIfAbsent(CinemaKey.of(card.title), card) }
        val result = mutableListOf<CinemaCard>()
        top.forEach { item ->
            val card = byKey[CinemaKey.of(item.title)] ?: return@forEach
            if (result.none { it.id == card.id }) result += card
        }
        return result
    }

    private fun heat(cards: List<CinemaCard>, today: LocalDate): List<CinemaHeatDay> {
        val buckets = linkedMapOf<LocalDate, Int>()
        for (offset in 6 downTo 0) buckets[today.minusDays(offset.toLong())] = 0
        cards.forEach { card ->
            val day = publishedDay(card.item) ?: return@forEach
            if (buckets.containsKey(day)) buckets[day] = (buckets[day] ?: 0) + 1
        }
        return buckets.map { (day, count) -> CinemaHeatDay(day, count) }
    }

    private fun summary(kind: CinemaChannelKind, scoped: List<CinemaCard>, heat: List<CinemaHeatDay>): String {
        val week = heat.sumOf { it.count }
        val ongoing = scoped.count { cinemaAirState(it.item?.remark).ongoing }
        val ended = scoped.count { cinemaAirState(it.item?.remark).ended }
        return when (kind) {
            CinemaChannelKind.Drama, CinemaChannelKind.Anime -> listOfNotNull(
                "近 7 天更新 $week 部",
                if (ongoing > 0) "连载 $ongoing" else null,
                if (ended > 0) "完结 $ended" else null,
            ).joinToString(" · ")
            CinemaChannelKind.ShortPlay -> "${scoped.size} 部 · 完结 $ended 部"
            CinemaChannelKind.Variety -> listOfNotNull(
                "近 7 天更新 $week 期",
                if (ongoing > 0) "追更中 $ongoing 档" else null,
            ).joinToString(" · ")
            CinemaChannelKind.Documentary -> "${scoped.size} 部 · 慢慢看"
            CinemaChannelKind.Movie -> "${scoped.size} 部 · 近 7 天新增 $week"
            CinemaChannelKind.Kids -> "${scoped.size} 部 · 大图点着方便"
            CinemaChannelKind.Sports -> listOfNotNull(
                "近 7 天更新 $week 部",
                if (ongoing > 0) "追更 $ongoing" else null,
            ).joinToString(" · ")
            CinemaChannelKind.Concert -> "${scoped.size} 场 · 现场优先"
            CinemaChannelKind.Generic -> "${scoped.size} 部 · 近 7 天新增 $week"
        }
    }

    private val kidsKeywords = listOf(
        "奥特曼", "小猪佩奇", "佩奇", "汪汪队", "熊出没", "超级飞侠", "宝宝巴士",
        "儿歌", "童谣", "巧虎", "猪猪侠", "喜羊羊", "小马宝莉", "萌鸡小队",
        "布鲁可", "巴啦啦", "爱探险的朵拉", "托马斯", "海底小纵队", "迷你特工队",
        "贝乐虎", "碰碰狐", "大耳朵图图", "舒克和贝塔", "葫芦娃", "大头儿子",
    )

    private fun isKidsFacing(title: String): Boolean =
        title.isNotEmpty() && kidsKeywords.any { title.contains(it) }

    private fun isRecent(ms: Long?, today: LocalDate): Boolean {
        val date = ms ?: return false
        val day = java.time.Instant.ofEpochMilli(date)
            .atZone(java.time.ZoneId.systemDefault()).toLocalDate()
        return !day.isBefore(today.minusDays(7)) && !day.isAfter(today)
    }
}

// MARK: - 备注解析

internal fun publishedDay(item: CatalogItem?): LocalDate? {
    val ms = item?.publishedAtMs ?: return null
    return java.time.Instant.ofEpochMilli(ms).atZone(java.time.ZoneId.systemDefault()).toLocalDate()
}

/// 海报底部的状态角标：上新 > 完结 > 更新进度。
internal fun cinemaStatus(item: CatalogItem, now: Long = System.currentTimeMillis()): String? {
    val date = item.publishedAtMs
    if (date != null && now - date < 2 * 86_400_000L) return "上新"
    val text = item.remark
    if (text.contains("完结") || text.contains("全集")) return "完结"
    Regex("更新至[^·|,，\\s]*").find(text)?.let { return it.value }
    Regex("全\\s*\\d+\\s*集").find(text)?.let { return it.value }
    Regex("第\\s*\\d+\\s*期").find(text)?.let { return it.value }
    return null
}

/// 站点 remark 里的评分（「8.3 分」），拿不到就是 null。
internal fun cinemaRatingValue(remark: String): Double? {
    val match = Regex("\\d+(?:\\.\\d+)?\\s*分").find(remark) ?: return null
    return match.value.replace("分", "").trim().toDoubleOrNull()
}

internal fun cinemaRatingText(remark: String): String? {
    val value = cinemaRatingValue(remark) ?: return null
    return String.format(Locale.US, "%.1f", value)
}

internal data class CinemaAirState(val ended: Boolean, val ongoing: Boolean)

/// 只读字面能证明的状态，读不出来不猜。
internal fun cinemaAirState(remark: String?): CinemaAirState {
    val text = remark.orEmpty().trim()
    if (text.isEmpty()) return CinemaAirState(false, false)
    val ended = text.contains("完结") || text.contains("全集")
    if (ended) return CinemaAirState(ended = true, ongoing = false)
    val updating = Regex("更新至\\s*第?\\s*\\d+\\s*[集期]").containsMatchIn(text) ||
        Regex("第\\s*\\d+\\s*[集期]").containsMatchIn(text) ||
        text.contains("连载") || text.contains("更新中")
    return CinemaAirState(ended = false, ongoing = updating)
}

// MARK: - 本机偏好

/// 影院的本机偏好：频道条、首页排版、排序、搜索历史。
class CinemaPrefs(context: Context) {

    private val prefs = context.applicationContext.getSharedPreferences("luma.cinema", Context.MODE_PRIVATE)

    /// 固定频道：不能删，永远按这个顺序排在最前。
    val pinnedChannels = listOf("推荐", "电视剧", "电影", "短剧", "综艺")

    /// 频道面板里可以补充的频道。
    val extraChannels = listOf(
        "动漫", "纪录片", "少儿", "体育", "演唱会", "知识", "音乐", "资讯", "游戏", "AI短剧", "人文", "生活",
    )

    /// 特色频道：点了直接用这个词搜全站。
    val specialChannels = listOf(
        "4K 专区" to "4K",
        "系列片" to "系列",
        "演员合集" to "合集",
        "获奖片单" to "获奖",
        "冷门佳片" to "冷门",
    )

    var category: String
        get() = prefs.getString("category", feedKey) ?: feedKey
        set(value) = prefs.edit().putString("category", value).apply()

    var density: String
        get() = prefs.getString("density", "compact") ?: "compact"
        set(value) = prefs.edit().putString("density", value).apply()

    var sort: String
        get() = prefs.getString("sort", "latest") ?: "latest"
        set(value) = prefs.edit().putString("sort", value).apply()

    /// 我的频道（展示名）：固定项永远在最前，其余按存下来的顺序。
    fun channels(): List<String> {
        val raw = prefs.getString("channels", "") ?: ""
        val parts = raw.split("|").map { it.trim() }.filter { it.isNotEmpty() }
        val source = parts.ifEmpty { pinnedChannels }
        return (pinnedChannels + source.filterNot { it in pinnedChannels }).distinct()
    }

    fun saveChannels(list: List<String>) {
        prefs.edit().putString("channels", list.joinToString("|")).apply()
    }

    fun searchHistory(): List<String> =
        (prefs.getString("searchHistory", "") ?: "")
            .split("\n").map { it.trim() }.filter { it.isNotEmpty() }

    fun recordSearch(term: String) {
        val text = term.trim()
        if (text.isEmpty()) return
        val next = (listOf(text) + searchHistory().filterNot { it.equals(text, ignoreCase = true) }).take(20)
        prefs.edit().putString("searchHistory", next.joinToString("\n")).apply()
    }

    companion object {
        const val feedKey = "__feed"
        const val feedTitle = "首页"
        const val allTitle = "综合"
    }
}