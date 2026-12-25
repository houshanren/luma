package ai.luma.android.mobile

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.outlined.Movie
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import ai.luma.android.core.CatalogItem
import ai.luma.android.core.CatalogSource
import kotlinx.coroutines.delay
import java.time.LocalDate

// 影院首页 / 频道页的视觉层：整屏轮播、栏目导轨、海报卡、频道块与热度条。
// 卡片、角标、字重与 iOS `PhoneCinemaView` / `PhoneChannelBlocks` 对齐。

internal val cinemaDoubanHeaders = mapOf(
    "Referer" to "https://movie.douban.com/",
    "User-Agent" to "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) " +
        "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36",
)

/// 每个频道一套强调色：只染标题下划线、热度条、角标，不动页面底色。
internal fun cinemaChannelTint(kind: CinemaChannelKind): Color = when (kind) {
    CinemaChannelKind.Drama -> MobileBrand.amber
    CinemaChannelKind.Movie -> MobileBrand.danger
    CinemaChannelKind.Variety -> Color(0xFFFF8C6B)
    CinemaChannelKind.Documentary -> Color(0xFF3D9E8C)
    CinemaChannelKind.ShortPlay -> Color(0xFF8C6BFF)
    CinemaChannelKind.Anime -> Color(0xFF5799FF)
    CinemaChannelKind.Kids -> Color(0xFFFFB34D)
    CinemaChannelKind.Sports -> Color(0xFF3DBD80)
    CinemaChannelKind.Concert -> Color(0xFFFF6B9E)
    CinemaChannelKind.Generic -> MobileBrand.gold
}

// MARK: - 封面

@Composable
internal fun CinemaArtwork(card: CinemaCard, modifier: Modifier = Modifier) {
    val headers = card.source?.headers ?: cinemaDoubanHeaders
    Box(modifier.background(Color.Black), contentAlignment = Alignment.Center) {
        // 图没回来时留一个淡淡的片图标，不露一块纯黑。
        Icon(Icons.Outlined.Movie, null, tint = Color.White.copy(alpha = 0.22f), modifier = Modifier.size(22.dp))
        if (card.posterURL.isNotBlank()) {
            LumaImage(card.posterURL, Modifier.fillMaxSize(), headers = headers, contentScale = ContentScale.Crop)
        }
    }
}

// MARK: - 海报卡

@Composable
internal fun CinemaPosterCard(
    card: CinemaCard,
    progressText: String?,
    modifier: Modifier = Modifier,
    titleSize: Int = 10,
) {
    val tokens = Luma.tokens
    val accent = if (card.status == "上新") MobileBrand.gold else MobileBrand.accentOnDark
    Column(modifier) {
        Box(
            Modifier
                .fillMaxWidth()
                .aspectRatio(2f / 3f)
                .clip(RoundedCornerShape(10.dp))
                .border(
                    width = 0.8.dp,
                    brush = Brush.linearGradient(
                        listOf(accent.copy(alpha = 0.55f), Color.White.copy(alpha = 0.06f), accent.copy(alpha = 0.22f)),
                    ),
                    shape = RoundedCornerShape(10.dp),
                )
                .background(tokens.surface2),
        ) {
            CinemaArtwork(card, Modifier.fillMaxSize())
            // 顶部：名次 / N 源 + 评分
            Row(
                Modifier
                    .align(Alignment.TopStart)
                    .fillMaxWidth()
                    .padding(5.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                card.badge?.let { badge ->
                    Text(
                        badge,
                        fontSize = 8.sp,
                        fontWeight = FontWeight.Black,
                        color = Color.White,
                        modifier = Modifier
                            .clip(RoundedCornerShape(3.dp))
                            .background(Color.Black.copy(alpha = 0.55f))
                            .padding(horizontal = 4.dp, vertical = 1.dp),
                    )
                }
                Spacer(Modifier.weight(1f))
                card.rating?.let { rating ->
                    Row(
                        Modifier
                            .clip(CircleShape)
                            .background(Color.Black.copy(alpha = 0.5f))
                            .padding(horizontal = 4.dp, vertical = 1.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Icon(Icons.Filled.Star, null, tint = Color(0xFFFFD15C), modifier = Modifier.size(7.dp))
                        Spacer(Modifier.width(2.dp))
                        Text(rating, fontSize = 8.5.sp, fontWeight = FontWeight.Bold, color = Color(0xFFFFD15C))
                    }
                }
            }
            // 底部：上新 / 完结 / 更新至第 N 集 + 看至第 N 集
            Row(
                Modifier
                    .align(Alignment.BottomStart)
                    .fillMaxWidth()
                    .padding(5.dp),
                verticalAlignment = Alignment.Bottom,
            ) {
                card.status?.let { status ->
                    Text(
                        status,
                        fontSize = 8.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = if (status == "上新") Color.Black.copy(alpha = 0.85f) else Color.White,
                        maxLines = 1,
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(
                                if (status == "上新") {
                                    Brush.horizontalGradient(listOf(MobileBrand.gold, MobileBrand.amber))
                                } else {
                                    Brush.horizontalGradient(listOf(Color.Black.copy(alpha = 0.55f), Color.Black.copy(alpha = 0.55f)))
                                },
                            )
                            .padding(horizontal = 5.dp, vertical = 2.dp),
                    )
                }
                Spacer(Modifier.weight(1f))
                progressText?.let { text ->
                    Text(
                        text,
                        fontSize = 8.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = Color.White.copy(alpha = 0.92f),
                        maxLines = 1,
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(Color.Black.copy(alpha = 0.5f))
                            .padding(horizontal = 5.dp, vertical = 2.dp),
                    )
                }
            }
        }
        Text(
            card.title,
            fontSize = titleSize.sp,
            color = tokens.text,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.padding(top = 4.dp),
        )
    }
}

// MARK: - 栏目导轨

@Composable
internal fun CinemaSectionRail(
    section: CinemaSection,
    compact: Boolean,
    shuffleSeed: Int,
    progress: (CinemaCard) -> String?,
    onOpen: (CinemaCard) -> Unit,
    onShuffle: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val tokens = Luma.tokens
    val cards = remember(section, shuffleSeed) { rotated(section.cards, shuffleSeed) }
    val canShuffle = section.kind == CinemaRailKind.Exclusive || section.kind == CinemaRailKind.ForYou
    Column(modifier.padding(bottom = if (compact) 10.dp else 22.dp)) {
        Row(
            Modifier
                .fillMaxWidth()
                .padding(horizontal = LumaSpace.page, vertical = if (compact) 6.dp else 10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(section.kind.title, fontSize = 17.sp, fontWeight = FontWeight.Bold, color = tokens.text)
            Spacer(Modifier.width(6.dp))
            Text(section.subtitle, fontSize = 10.sp, color = tokens.text4, maxLines = 1)
            Spacer(Modifier.weight(1f))
            if (canShuffle) {
                Text(
                    "换一换",
                    fontSize = 10.5.sp,
                    color = tokens.accent,
                    modifier = Modifier
                        .clip(CircleShape)
                        .clickable { onShuffle() }
                        .padding(horizontal = 6.dp, vertical = 3.dp),
                )
            }
        }
        Column(
            Modifier.padding(horizontal = LumaSpace.page),
            verticalArrangement = Arrangement.spacedBy(if (compact) 4.dp else 12.dp),
        ) {
            cards.chunked(3).forEach { row ->
                Row(horizontalArrangement = Arrangement.spacedBy(if (compact) 3.dp else 10.dp)) {
                    row.forEach { card ->
                        CinemaPosterCard(
                            card = card,
                            progressText = progress(card),
                            modifier = Modifier.weight(1f).clickable { onOpen(card) },
                        )
                    }
                    repeat(3 - row.size) { Spacer(Modifier.weight(1f)) }
                }
            }
        }
    }
}

private fun rotated(cards: List<CinemaCard>, seed: Int): List<CinemaCard> {
    if (seed <= 0 || cards.size <= 1) return cards
    val offset = (seed * 3) % cards.size
    return cards.drop(offset) + cards.take(offset)
}

// MARK: - 整屏轮播

@Composable
internal fun CinemaHeroPager(
    cards: List<CinemaCard>,
    height: Dp,
    onOpen: (CinemaCard) -> Unit,
    modifier: Modifier = Modifier,
) {
    if (cards.isEmpty()) return
    val pager = rememberPagerState { cards.size }
    val current = rememberUpdatedState(pager.currentPage)
    // 6 秒换一张；手一碰就交还控制权，不再抢回来。
    LaunchedEffect(cards.size, pager.isScrollInProgress) {
        if (cards.size <= 1 || pager.isScrollInProgress) return@LaunchedEffect
        while (true) {
            delay(6_000)
            if (pager.isScrollInProgress) return@LaunchedEffect
            val next = (current.value + 1) % cards.size
            pager.animateScrollToPage(next)
        }
    }
    Column(modifier) {
        Box(Modifier.fillMaxWidth().height(height)) {
            HorizontalPager(state = pager, pageSpacing = 0.dp, modifier = Modifier.fillMaxSize()) { page ->
                CinemaHeroCard(cards[page], onOpen)
            }
            if (cards.size > 1) {
                Row(
                    Modifier
                        .align(Alignment.BottomEnd)
                        .padding(end = LumaSpace.page, bottom = 12.dp),
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    repeat(cards.size) { index ->
                        val active = index == pager.currentPage
                        Box(
                            Modifier
                                .height(5.dp)
                                .width(if (active) 12.dp else 5.dp)
                                .clip(CircleShape)
                                .background(if (active) Color.White else Color.White.copy(alpha = 0.35f)),
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun CinemaHeroCard(card: CinemaCard, onOpen: (CinemaCard) -> Unit) {
    Box(
        Modifier
            .fillMaxSize()
            .clickable { onOpen(card) },
    ) {
        CinemaArtwork(card, Modifier.fillMaxSize())
        // 底部溶解：图连同压暗一起化进页面底色，标题与按钮保持清晰。
        Box(
            Modifier
                .fillMaxSize()
                .background(
                    Brush.verticalGradient(
                        0f to Color.Black.copy(alpha = 0.10f),
                        0.34f to Color.Black.copy(alpha = 0.08f),
                        0.70f to Color.Black.copy(alpha = 0.62f),
                        1f to Color.Black.copy(alpha = 0.94f),
                    ),
                ),
        )
        Column(
            Modifier
                .align(Alignment.BottomStart)
                .padding(horizontal = LumaSpace.page)
                .padding(bottom = 30.dp),
        ) {
            Row(horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                if (card.isPlayable) {
                    HeroTag("${maxOf(1, card.sourceCount)} 源可播")
                    HeroTag("跨源合并")
                } else {
                    HeroTag("待找源")
                }
                card.badge?.let { HeroTag(it) }
            }
            Text(
                card.title,
                fontSize = 30.sp,
                fontFamily = FontFamily.Serif,
                fontWeight = FontWeight.Bold,
                color = Color.White,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(top = 10.dp),
            )
            Box(
                Modifier
                    .padding(top = 7.dp)
                    .width(30.dp)
                    .height(1.dp)
                    .background(Color.White.copy(alpha = 0.32f)),
            )
            Text(
                meta(card),
                fontSize = 10.5.sp,
                color = Color.White.copy(alpha = 0.82f),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(top = 7.dp, bottom = 14.dp),
            )
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Row(
                    Modifier
                        .clip(CircleShape)
                        .background(Color.White)
                        .padding(horizontal = 14.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(
                        if (card.isPlayable) Icons.Filled.PlayArrow else Icons.Outlined.Movie,
                        null,
                        tint = Color.Black.copy(alpha = 0.86f),
                        modifier = Modifier.size(13.dp),
                    )
                    Spacer(Modifier.width(4.dp))
                    Text(
                        if (card.isPlayable) "播放" else "找源",
                        fontSize = 12.5.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = Color.Black.copy(alpha = 0.86f),
                    )
                }
                Text(
                    "详情",
                    fontSize = 12.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = Color.White,
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(Color.White.copy(alpha = 0.18f))
                        .padding(horizontal = 12.dp, vertical = 8.dp),
                )
            }
        }
    }
}

@Composable
private fun HeroTag(text: String) {
    Text(
        text,
        fontSize = 9.sp,
        fontWeight = FontWeight.SemiBold,
        color = Color.White,
        modifier = Modifier
            .clip(CircleShape)
            .background(Color.Black.copy(alpha = 0.4f))
            .padding(horizontal = 7.dp, vertical = 3.dp),
    )
}

private fun meta(card: CinemaCard): String {
    val parts = mutableListOf<String>()
    card.source?.name?.takeIf { it.isNotBlank() }?.let { parts += it }
    if (card.note.isNotBlank() && card.note != card.source?.name) parts += card.note
    if (!card.isPlayable) parts += "聚合找源"
    return parts.joinToString(" / ")
}

// MARK: - 推荐页

@Composable
internal fun CinemaRecommendPage(
    home: CinemaHome,
    loading: Boolean,
    hasSources: Boolean,
    compact: Boolean,
    shuffleSeeds: Map<CinemaRailKind, Int>,
    progress: (CinemaCard) -> String?,
    onOpen: (CinemaCard) -> Unit,
    onOpenSources: () -> Unit,
    onShuffle: (CinemaRailKind) -> Unit,
    onRetry: () -> Unit,
    modifier: Modifier = Modifier,
) {
    LazyColumn(
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(bottom = 116.dp),
    ) {
        if (home.hero.isEmpty()) {
            if (loading) {
                item { CinemaHeroPlaceholder(300.dp) }
                item { CinemaPosterSkeletonGrid(rows = 3) }
            } else if (!hasSources) {
                item {
                    PhoneEmptyState(
                        icon = Icons.Outlined.Movie,
                        title = "影院还是空的",
                        message = "接入网盘，或导入 mac 上的影院源；海报、详情与播放都走本端直连。",
                        actionTitle = "接入影院源",
                        onAction = onOpenSources,
                    )
                }
            } else {
                item {
                    PhoneEmptyState(
                        icon = Icons.Outlined.Movie,
                        title = "源里暂时没有可展示的内容",
                        message = "稍后可以重新整理一次，或去「影院源」里检查连接。",
                        actionTitle = "重新整理",
                        onAction = onRetry,
                    )
                }
            }
        } else {
            item {
                CinemaHeroPager(cards = home.hero, height = 300.dp, onOpen = onOpen)
            }
            home.sections.forEach { section ->
                item(key = section.kind.name) {
                    CinemaSectionRail(
                        section = section,
                        compact = compact,
                        shuffleSeed = shuffleSeeds[section.kind] ?: 0,
                        progress = progress,
                        onOpen = onOpen,
                        onShuffle = { onShuffle(section.kind) },
                    )
                }
            }
        }
    }
}

// MARK: - 频道页

@Composable
internal fun CinemaChannelPage(
    kind: CinemaChannelKind,
    home: CinemaChannelHome,
    sections: List<CinemaRail>,
    loading: Boolean,
    compact: Boolean,
    shortCategory: Boolean,
    shortTopics: List<String>,
    shortTopic: String,
    heatDay: LocalDate?,
    sort: String,
    releaseDates: CinemaReleaseDates,
    paging: Set<String>,
    progress: (CinemaCard) -> String?,
    onOpen: (CinemaCard) -> Unit,
    onOpenSource: (CatalogSource) -> Unit,
    onOpenItem: (CatalogSource, CatalogItem) -> Unit,
    onLoadMore: (CinemaRail) -> Unit,
    onPickHeat: (LocalDate?) -> Unit,
    onPickTopic: (String) -> Unit,
    onSort: (String) -> Unit,
    dateTick: Int,
    modifier: Modifier = Modifier,
) {
    val tokens = Luma.tokens
    val tint = cinemaChannelTint(kind)
    val showsHeat = kind == CinemaChannelKind.Drama || kind == CinemaChannelKind.ShortPlay ||
        kind == CinemaChannelKind.Variety || kind == CinemaChannelKind.Anime || kind == CinemaChannelKind.Sports
    val total = sections.sumOf { it.items.size }

    LazyColumn(
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(bottom = 116.dp),
    ) {
        if (home.focus.isNotEmpty()) {
            item {
                CinemaHeroPager(cards = home.focus, height = 300.dp, onOpen = onOpen)
            }
        } else if (loading) {
            item { CinemaHeroPlaceholder(300.dp) }
        }
        if (kind == CinemaChannelKind.ShortPlay) {
            item {
                LazyRow(
                    Modifier.padding(bottom = 6.dp),
                    contentPadding = PaddingValues(horizontal = LumaSpace.page),
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    items(shortTopics.size) { index ->
                        val topic = shortTopics[index]
                        CinemaChipPill(topic, selected = topic == shortTopic) { onPickTopic(topic) }
                    }
                }
            }
        }
        if (home.summary.isNotBlank() || heatDay != null) {
            item {
                Row(
                    Modifier
                        .fillMaxWidth()
                        .padding(horizontal = LumaSpace.page, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Box(Modifier.size(5.dp).clip(CircleShape).background(tint))
                    Spacer(Modifier.width(8.dp))
                    Text(
                        home.summary,
                        fontSize = 11.5.sp,
                        color = tokens.text3,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )
                    if (heatDay != null) {
                        Text(
                            "${heatLabel(heatDay)} ✕",
                            fontSize = 10.5.sp,
                            color = tint,
                            modifier = Modifier
                                .clip(CircleShape)
                                .background(tint.copy(alpha = 0.12f))
                                .clickable { onPickHeat(null) }
                                .padding(horizontal = 8.dp, vertical = 3.dp),
                        )
                    }
                }
            }
        }
        if (showsHeat && home.heat.any { it.count > 0 }) {
            item {
                CinemaHeatStrip(days = home.heat, tint = tint, selected = heatDay, onPick = onPickHeat)
            }
        }
        if (home.blocks.isEmpty()) {
            item {
                if (loading) {
                    CinemaPosterSkeletonGrid(rows = 3)
                } else {
                    PhoneEmptyState(
                        icon = Icons.Outlined.Movie,
                        title = "「${kind.title}」还没有内容",
                        message = "已接入的源没有对应分类，或该类目暂时为空。",
                    )
                }
            }
        } else {
            home.blocks.forEach { block ->
                item(key = block.id) {
                    CinemaChannelBlockSection(
                        block = block,
                        tint = tint,
                        compact = compact,
                        progress = progress,
                        onOpen = onOpen,
                    )
                }
            }
        }
        // 全部：编排在上、全集在下，按源分组一格都不少。
        item(key = "all-header") {
            Column(Modifier.padding(top = 8.dp)) {
                Row(
                    Modifier
                        .fillMaxWidth()
                        .padding(horizontal = LumaSpace.page),
                    verticalAlignment = Alignment.Bottom,
                ) {
                    Text("全部", fontSize = 16.sp, fontWeight = FontWeight.Bold, color = tokens.text)
                    Spacer(Modifier.width(6.dp))
                    Text("按源分组 · $total 部", fontSize = 10.sp, color = tokens.text4)
                }
                CinemaSortBar(
                    sort = sort,
                    onSort = onSort,
                    modifier = Modifier.padding(horizontal = LumaSpace.page, vertical = 8.dp),
                )
            }
        }
        sections.forEach { rail ->
            if (rail.items.isNotEmpty()) {
                item(key = "src-${rail.source.id}") {
                    CinemaSourceBlock(
                        rail = rail,
                        shortCategory = shortCategory,
                        sort = sort,
                        releaseDates = releaseDates,
                        dateTick = dateTick,
                        paging = rail.source.id in paging,
                        onOpenSource = { onOpenSource(rail.source) },
                        onOpenItem = { item -> onOpenItem(rail.source, item) },
                        onLoadMore = { onLoadMore(rail) },
                    )
                }
            }
        }
    }
}

@Composable
private fun CinemaHeatStrip(
    days: List<CinemaHeatDay>,
    tint: Color,
    selected: LocalDate?,
    onPick: (LocalDate?) -> Unit,
) {
    val tokens = Luma.tokens
    val peak = maxOf(1, days.maxOfOrNull { it.count } ?: 1)
    Row(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = LumaSpace.page)
            .padding(vertical = 8.dp)
            .clip(RoundedCornerShape(14.dp))
            .background(tokens.surface2.copy(alpha = 0.7f))
            .padding(horizontal = 10.dp, vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        verticalAlignment = Alignment.Bottom,
    ) {
        days.forEach { day ->
            val isOn = selected == day.day
            Column(
                Modifier
                    .weight(1f)
                    .clip(RoundedCornerShape(6.dp))
                    .clickable { onPick(if (isOn) null else day.day) },
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Text(
                    if (day.count > 0) "${day.count}" else "·",
                    fontSize = 9.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = if (day.count > 0) (if (isOn) tint else tokens.text3) else tokens.text4,
                )
                Box(
                    Modifier
                        .padding(top = 4.dp)
                        .fillMaxWidth(0.55f)
                        .height((6 + 34 * day.count / peak).dp)
                        .clip(RoundedCornerShape(3.dp))
                        .background(if (isOn) tint else tint.copy(alpha = if (day.count > 0) 0.34f else 0.10f)),
                )
                Text(
                    heatLabel(day.day),
                    fontSize = 9.5.sp,
                    fontWeight = if (isOn) FontWeight.SemiBold else FontWeight.Normal,
                    color = if (isOn) tokens.text else tokens.text4,
                    modifier = Modifier.padding(top = 4.dp),
                )
            }
        }
    }
}

internal fun heatLabel(day: LocalDate): String {
    val today = LocalDate.now()
    return when {
        day == today -> "今天"
        day == today.minusDays(1) -> "昨天"
        else -> listOf("周一", "周二", "周三", "周四", "周五", "周六", "周日")[
            (day.dayOfWeek.value - 1).coerceIn(0, 6)
        ]
    }
}

@Composable
private fun CinemaChannelBlockSection(
    block: CinemaChannelBlock,
    tint: Color,
    compact: Boolean,
    progress: (CinemaCard) -> String?,
    onOpen: (CinemaCard) -> Unit,
) {
    val tokens = Luma.tokens
    Column(Modifier.padding(bottom = if (compact) 12.dp else 20.dp)) {
        Row(
            Modifier
                .fillMaxWidth()
                .padding(horizontal = LumaSpace.page, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(block.title, fontSize = 16.sp, fontWeight = FontWeight.Bold, color = tokens.text)
            Spacer(Modifier.width(6.dp))
            Text(block.subtitle, fontSize = 10.sp, color = tokens.text4, maxLines = 1)
            Spacer(Modifier.weight(1f))
            Box(Modifier.width(14.dp).height(2.dp).clip(CircleShape).background(tint.copy(alpha = 0.85f)))
        }
        when (block.style) {
            CinemaBlockStyle.Grid3 -> Column(
                Modifier.padding(horizontal = LumaSpace.page),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                block.cards.chunked(3).forEach { row ->
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        row.forEach { card ->
                            CinemaPosterCard(
                                card = card,
                                progressText = progress(card),
                                modifier = Modifier.weight(1f).clickable { onOpen(card) },
                            )
                        }
                        repeat(3 - row.size) { Spacer(Modifier.weight(1f)) }
                    }
                }
            }
            CinemaBlockStyle.Grid2Wide -> Column(
                Modifier.padding(horizontal = LumaSpace.page),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                block.cards.chunked(2).forEach { row ->
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        row.forEach { card -> WidePosterCard(card, tint, Modifier.weight(1f)) { onOpen(card) } }
                        if (row.size == 1) Spacer(Modifier.weight(1f))
                    }
                }
            }
            CinemaBlockStyle.Immersive -> Column(
                Modifier.padding(horizontal = LumaSpace.page),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                block.cards.forEach { card -> ImmersiveCard(card, tint) { onOpen(card) } }
            }
            CinemaBlockStyle.ShortGrid -> Column(
                Modifier.padding(horizontal = LumaSpace.page),
                verticalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                block.cards.chunked(2).forEach { row ->
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        row.forEach { card -> ShortCard(card, tint, Modifier.weight(1f)) { onOpen(card) } }
                        if (row.size == 1) Spacer(Modifier.weight(1f))
                    }
                }
            }
        }
    }
}

@Composable
private fun WidePosterCard(card: CinemaCard, tint: Color, modifier: Modifier = Modifier, onClick: () -> Unit) {
    val tokens = Luma.tokens
    Column(modifier.clickable { onClick() }) {
        Box(
            Modifier
                .fillMaxWidth()
                .aspectRatio(16f / 10f)
                .clip(RoundedCornerShape(11.dp))
                .border(0.8.dp, tint.copy(alpha = 0.30f), RoundedCornerShape(11.dp))
                .background(tokens.surface2),
        ) {
            CinemaArtwork(card, Modifier.fillMaxSize())
            Box(
                Modifier
                    .fillMaxSize()
                    .background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.62f)))),
            )
            card.rating?.let { rating ->
                Text(
                    rating,
                    fontSize = 9.sp,
                    fontWeight = FontWeight.Bold,
                    color = Color(0xFFFFD15C),
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .padding(7.dp)
                        .clip(CircleShape)
                        .background(Color.Black.copy(alpha = 0.5f))
                        .padding(horizontal = 5.dp, vertical = 2.dp),
                )
            }
        }
        Text(
            card.title,
            fontSize = 12.5.sp,
            fontWeight = FontWeight.SemiBold,
            color = tokens.text,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.padding(top = 5.dp),
        )
        Text(
            card.status ?: card.note,
            fontSize = 9.5.sp,
            color = tokens.text4,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
private fun ImmersiveCard(card: CinemaCard, tint: Color, onClick: () -> Unit) {
    Box(
        Modifier
            .fillMaxWidth()
            .height(196.dp)
            .clip(RoundedCornerShape(14.dp))
            .border(0.8.dp, tint.copy(alpha = 0.28f), RoundedCornerShape(14.dp))
            .clickable { onClick() },
    ) {
        CinemaArtwork(card, Modifier.fillMaxSize())
        Box(
            Modifier
                .fillMaxSize()
                .background(
                    Brush.verticalGradient(
                        0f to Color.Transparent,
                        0.45f to Color.Black.copy(alpha = 0.28f),
                        1f to Color.Black.copy(alpha = 0.86f),
                    ),
                ),
        )
        Column(Modifier.align(Alignment.BottomStart).padding(13.dp)) {
            Text(
                card.title,
                fontSize = 17.sp,
                fontWeight = FontWeight.Bold,
                color = Color.White,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                card.note,
                fontSize = 10.5.sp,
                color = Color.White.copy(alpha = 0.72f),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
private fun ShortCard(card: CinemaCard, tint: Color, modifier: Modifier = Modifier, onClick: () -> Unit) {
    val tokens = Luma.tokens
    Column(modifier.clickable { onClick() }) {
        Box(
            Modifier
                .fillMaxWidth()
                .aspectRatio(3f / 4f)
                .clip(RoundedCornerShape(12.dp))
                .border(0.8.dp, tint.copy(alpha = 0.28f), RoundedCornerShape(12.dp))
                .background(tokens.surface2),
        ) {
            CinemaArtwork(card, Modifier.fillMaxSize())
            Box(
                Modifier
                    .fillMaxSize()
                    .background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.55f)))),
            )
            card.status?.let { status ->
                Text(
                    status,
                    fontSize = 9.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = Color.White,
                    modifier = Modifier
                        .align(Alignment.BottomStart)
                        .padding(8.dp)
                        .clip(CircleShape)
                        .background(Color.Black.copy(alpha = 0.5f))
                        .padding(horizontal = 6.dp, vertical = 3.dp),
                )
            }
            card.rating?.let { rating ->
                Text(
                    rating,
                    fontSize = 9.sp,
                    fontWeight = FontWeight.Bold,
                    color = Color(0xFFFFD15C),
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .padding(8.dp)
                        .clip(CircleShape)
                        .background(Color.Black.copy(alpha = 0.45f))
                        .padding(horizontal = 5.dp, vertical = 2.dp),
                )
            }
        }
        Text(
            card.title,
            fontSize = 12.5.sp,
            fontWeight = FontWeight.SemiBold,
            color = tokens.text,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.padding(top = 6.dp),
        )
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("短剧", fontSize = 9.5.sp, color = tokens.text4)
            if (card.sourceCount > 1) {
                Spacer(Modifier.width(4.dp))
                Text("${card.sourceCount} 源", fontSize = 9.5.sp, color = tint)
            }
        }
    }
}

@Composable
private fun CinemaSortBar(sort: String, onSort: (String) -> Unit, modifier: Modifier = Modifier) {
    val tokens = Luma.tokens
    Row(modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text(
            if (sort == "latest") "各源最新更新在上面" else "按上映日期从新到旧",
            fontSize = 10.5.sp,
            color = tokens.text4,
            modifier = Modifier.weight(1f),
        )
        listOf("latest" to "最新更新", "release" to "按上映").forEach { (value, label) ->
            val active = sort == value
            Text(
                label,
                fontSize = 11.sp,
                fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                color = if (active) tokens.text else tokens.text3,
                modifier = Modifier
                    .clip(CircleShape)
                    .background(if (active) tokens.surface2 else Color.Transparent)
                    .clickable { onSort(value) }
                    .padding(horizontal = 9.dp, vertical = 4.dp),
            )
            Spacer(Modifier.width(4.dp))
        }
    }
}

/// 一个源一段：源名 + 部数 + 「全部」，下面是海报墙与续页。
@Composable
private fun CinemaSourceBlock(
    rail: CinemaRail,
    shortCategory: Boolean,
    sort: String,
    releaseDates: CinemaReleaseDates,
    dateTick: Int,
    paging: Boolean,
    onOpenSource: () -> Unit,
    onOpenItem: (CatalogItem) -> Unit,
    onLoadMore: () -> Unit,
) {
    val tokens = Luma.tokens
    val items = remember(rail, sort, dateTick) { displayItems(rail.items, sort, releaseDates) }
    Column(Modifier.padding(bottom = 14.dp)) {
        Row(
            Modifier
                .fillMaxWidth()
                .padding(horizontal = LumaSpace.page, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                rail.source.name,
                fontSize = 13.sp,
                fontWeight = FontWeight.SemiBold,
                color = tokens.text,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Spacer(Modifier.width(6.dp))
            Text("${items.size} 部", fontSize = 10.5.sp, color = tokens.text4)
            Spacer(Modifier.weight(1f))
            Text(
                "全部",
                fontSize = 11.5.sp,
                color = tokens.accent,
                modifier = Modifier.clip(CircleShape).clickable { onOpenSource() }.padding(horizontal = 6.dp, vertical = 3.dp),
            )
        }
        Column(
            Modifier.padding(horizontal = LumaSpace.page),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            val columns = if (shortCategory) 2 else 3
            items.chunked(columns).forEach { row ->
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    row.forEach { item ->
                        if (shortCategory) {
                            ShortCard(
                                card = item.asCinemaCard(rail.source),
                                tint = Luma.tokens.accent,
                                modifier = Modifier.weight(1f),
                            ) { onOpenItem(item) }
                        } else {
                            CinemaPosterCard(
                                card = item.asCinemaCard(rail.source),
                                progressText = null,
                                modifier = Modifier.weight(1f).clickable { onOpenItem(item) },
                            )
                        }
                    }
                    repeat(columns - row.size) { Spacer(Modifier.weight(1f)) }
                }
            }
        }
        if (rail.hasMore) {
            Box(
                Modifier
                    .fillMaxWidth()
                    .padding(top = 10.dp)
                    .clickable(enabled = !paging) { onLoadMore() },
                contentAlignment = Alignment.Center,
            ) {
                if (paging) {
                    CircularProgressIndicator(color = tokens.accent, strokeWidth = 2.dp, modifier = Modifier.size(18.dp))
                } else {
                    Text("继续加载", fontSize = 11.sp, color = tokens.text3)
                }
            }
        }
    }
}

private fun displayItems(
    items: List<CatalogItem>,
    sort: String,
    releaseDates: CinemaReleaseDates,
): List<CatalogItem> {
    if (sort != "release") return items
    return items.sortedWith { lhs, rhs ->
        val left = releaseDates.dateFor(lhs.title)
            ?: CinemaKey.year(lhs.title)?.let { yearToMs(it) }
            ?: CinemaKey.year(lhs.remark)?.let { yearToMs(it) }
        val right = releaseDates.dateFor(rhs.title)
            ?: CinemaKey.year(rhs.title)?.let { yearToMs(it) }
            ?: CinemaKey.year(rhs.remark)?.let { yearToMs(it) }
        when {
            left == null && right == null -> 0
            left == null -> 1
            right == null -> -1
            else -> right.compareTo(left)
        }
    }
}

private fun yearToMs(year: Int): Long =
    runCatching { LocalDate.of(year, 1, 1).atStartOfDay(java.time.ZoneId.systemDefault()).toInstant().toEpochMilli() }
        .getOrDefault(0L)

internal fun CatalogItem.asCinemaCard(source: CatalogSource): CinemaCard = CinemaCard(
    id = "item|${source.id}|$id",
    kind = CinemaCard.Kind.Playable,
    title = title,
    posterURL = coverURL,
    rating = cinemaRatingText(remark),
    status = cinemaStatus(this),
    note = remark.ifBlank { source.name },
    source = source,
    item = this,
    sourceCount = 1,
)

// MARK: - 骨架 / 占位

@Composable
internal fun CinemaHeroPlaceholder(height: Dp) {
    Box(
        Modifier
            .fillMaxWidth()
            .height(height)
            .background(
                Brush.verticalGradient(
                    listOf(Luma.tokens.surface2, Luma.tokens.surface2.copy(alpha = 0.2f)),
                ),
            ),
    )
}

@Composable
internal fun CinemaPosterSkeletonGrid(rows: Int, columns: Int = 3, modifier: Modifier = Modifier) {
    val tokens = Luma.tokens
    Column(
        modifier.fillMaxWidth().padding(horizontal = LumaSpace.page, vertical = 10.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        repeat(rows) {
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                repeat(columns) {
                    Box(
                        Modifier
                            .weight(1f)
                            .aspectRatio(2f / 3f)
                            .clip(RoundedCornerShape(10.dp))
                            .background(tokens.surface2),
                    )
                }
            }
        }
    }
}

@Composable
internal fun CinemaChipPill(text: String, selected: Boolean, onClick: () -> Unit) {
    val tokens = Luma.tokens
    Text(
        text,
        fontSize = 11.5.sp,
        fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
        color = if (selected) tokens.bg else tokens.text2,
        maxLines = 1,
        modifier = Modifier
            .clip(RoundedCornerShape(8.dp))
            .background(if (selected) tokens.text else tokens.surface2)
            .clickable { onClick() }
            .padding(horizontal = 10.dp, vertical = 6.dp),
    )
}

@Composable
internal fun CinemaCenteredLoading(text: String) {
    Box(Modifier.fillMaxWidth().padding(vertical = 48.dp), contentAlignment = Alignment.Center) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            CircularProgressIndicator(color = Luma.tokens.accent, strokeWidth = 2.dp, modifier = Modifier.size(24.dp))
            Text(text, fontSize = 11.5.sp, color = Luma.tokens.text4, modifier = Modifier.padding(top = 10.dp))
        }
    }
}

@Composable
internal fun CinemaSectionLabel(text: String) {
    Text(
        text,
        fontSize = 10.sp,
        fontWeight = FontWeight.SemiBold,
        color = Luma.tokens.text3,
        modifier = Modifier.padding(horizontal = LumaSpace.page, vertical = 6.dp),
    )
}

@Composable
internal fun CinemaProgressDots(count: Int, active: Int) {
    Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        repeat(count) { index ->
            Box(
                Modifier
                    .height(5.dp)
                    .width(if (index == active) 12.dp else 5.dp)
                    .clip(CircleShape)
                    .background(if (index == active) Luma.tokens.text else Luma.tokens.text4.copy(alpha = 0.35f)),
            )
        }
    }
}

@Composable
internal fun CinemaAmbientWash(tint: Color, height: Dp) {
    Box(
        Modifier
            .fillMaxWidth()
            .height(height)
            .background(
                Brush.verticalGradient(
                    listOf(tint.copy(alpha = 0.16f), tint.copy(alpha = 0.04f), Color.Transparent),
                ),
            ),
    )
}