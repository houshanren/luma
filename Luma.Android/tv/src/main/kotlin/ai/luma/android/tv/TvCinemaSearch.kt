package ai.luma.android.tv

import ai.luma.android.tv.cinema.CinemaCard
import ai.luma.android.tv.cinema.CinemaChartItem
import ai.luma.android.tv.cinema.TvBilibili
import ai.luma.android.tv.cinema.TvCinemaRepository
import ai.luma.android.tv.cinema.TvDouban
import ai.luma.android.tv.cinema.TvMetaExtra
import ai.luma.android.tv.cinema.TvTmdbPeople
import ai.luma.android.tv.cinema.TvYouku
import ai.luma.android.tv.input.TvInputCandidate
import ai.luma.android.tv.input.TvInputDeck
import ai.luma.android.tv.input.TvInputKind
import ai.luma.android.tv.input.TvInputSpec
import ai.luma.android.tv.input.TvInputTier
import ai.luma.android.tv.input.rememberTvInputAnchor
import ai.luma.android.tv.input.tvInputAnchor
import ai.luma.android.tv.settings.meClickable
import ai.luma.android.tv.theme.LocalTvPalette
import android.content.Context
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/// 影院搜索用到的外部资料源：豆瓣 / TMDB / 优酷 / B站。
/// 只在这里各建一次，避免每敲一个字都重建客户端。
internal class CinemaSearchSources(context: Context) {
    val douban = TvDouban(context)
    val tmdb = TvTmdbPeople(context)
    val youku = TvYouku(context)
    val bili = TvBilibili(context)
}

/// 搜索分栏。
private enum class SearchTab(val label: String) {
    Site("站内"),
    Douban("豆瓣"),
    Tmdb("TMDB"),
    Youku("优酷"),
    Bili("B站"),
}

/// 影院搜索：按源分栏铺结果。
///
/// - 「站内」走仓库的十源并发 + 同名归并，点开直接进可播详情；
/// - 豆瓣 / TMDB / 优酷 / B站 只给资料与出处，点开也直接进详情（资料卡）：
///   先铺片名 / 海报 / 评分，后台各源找片，找到就变成可播详情。
@Composable
internal fun TvCinemaSearchOverlay(
    repo: TvCinemaRepository,
    sources: CinemaSearchSources,
    onOpen: (CinemaCard) -> Unit,
    onOpenMeta: (CinemaChartItem) -> Unit,
    onClose: () -> Unit,
) {
    val palette = LocalTvPalette.current
    val scope = rememberCoroutineScope()
    val columns = 6

    var query by remember { mutableStateOf("") }
    var searching by remember { mutableStateOf(false) }
    var searched by remember { mutableStateOf(false) }
    var tab by remember { mutableStateOf(SearchTab.Site) }
    var siteCards by remember { mutableStateOf<List<CinemaCard>>(emptyList()) }
    var doubanHits by remember { mutableStateOf<List<TvMetaExtra>>(emptyList()) }
    var tmdbHits by remember { mutableStateOf<List<TvMetaExtra>>(emptyList()) }
    var youkuHits by remember { mutableStateOf<List<TvMetaExtra>>(emptyList()) }
    var biliHits by remember { mutableStateOf<List<TvMetaExtra>>(emptyList()) }
    // 0 = 输入框（左右切分栏），1 = 结果格。
    var area by remember { mutableIntStateOf(0) }
    var keyboard by remember { mutableStateOf(false) }
    val cursors = remember { mutableStateMapOf<Int, Int>() }
    val searchAnchor = rememberTvInputAnchor()

    val inputFocus = remember { FocusRequester() }
    val gridFocus = remember { FocusRequester() }
    val listState = rememberLazyListState()

    fun metasOf(target: SearchTab): List<TvMetaExtra> = when (target) {
        SearchTab.Site -> emptyList()
        SearchTab.Douban -> doubanHits
        SearchTab.Tmdb -> tmdbHits
        SearchTab.Youku -> youkuHits
        SearchTab.Bili -> biliHits
    }

    fun countOf(target: SearchTab): Int =
        if (target == SearchTab.Site) siteCards.size else metasOf(target).size

    val cursor = (cursors[tab.ordinal] ?: 0).coerceIn(0, (countOf(tab) - 1).coerceAtLeast(0))
    fun setCursor(value: Int) {
        cursors[tab.ordinal] = value.coerceIn(0, (countOf(tab) - 1).coerceAtLeast(0))
    }

    BackHandler { if (keyboard) keyboard = false else onClose() }

    LaunchedEffect(Unit) {
        delay(120)
        runCatching { inputFocus.requestFocus() }
    }
    LaunchedEffect(keyboard) {
        if (!keyboard) {
            runCatching { (if (area == 1) gridFocus else inputFocus).requestFocus() }
        }
    }
    LaunchedEffect(tab) { runCatching { listState.scrollToItem(0) } }

    // 输入停一下再查：遥控输入法逐字上屏，别每敲一个字母就把所有源都拉一遍。
    // 五个源并行，谁先回来先铺谁那一栏，不互相拖。
    LaunchedEffect(query) {
        val keyword = query.trim()
        if (keyword.isEmpty()) {
            siteCards = emptyList()
            doubanHits = emptyList()
            tmdbHits = emptyList()
            youkuHits = emptyList()
            biliHits = emptyList()
            cursors.clear()
            searched = false
            searching = false
            return@LaunchedEffect
        }
        delay(650)
        searching = true
        searched = true
        cursors.clear()
        try {
            coroutineScope {
                launch {
                    siteCards = runCatching { repo.search(keyword) }.getOrDefault(emptyList())
                }
                launch {
                    doubanHits = runCatching {
                        withTimeoutOrNull(8_000) { sources.douban.subjects(keyword) }
                    }.getOrNull().orEmpty()
                }
                launch {
                    tmdbHits = runCatching {
                        withTimeoutOrNull(8_000) { sources.tmdb.subjects(keyword) }
                    }.getOrNull().orEmpty()
                }
                launch {
                    youkuHits = runCatching {
                        withTimeoutOrNull(8_000) { sources.youku.subjects(keyword) }
                    }.getOrNull().orEmpty()
                }
                launch {
                    biliHits = runCatching {
                        withTimeoutOrNull(8_000) { sources.bili.subjects(keyword) }
                    }.getOrNull().orEmpty()
                }
            }
        } finally {
            // 用户改了关键词 / 退出搜索会把这里取消，`searching` 必须一起收掉，
            // 否则「查询中…」会一直挂在那儿，空态提示也永远不出现。
            searching = false
        }
    }

    LaunchedEffect(tab, cursor, area) {
        if (area == 1 && countOf(tab) > 0) {
            runCatching { listState.animateScrollToItem(cursor / columns + 1) }
        }
    }

    fun moveColumn(delta: Int) {
        val count = countOf(tab)
        if (count <= 0) return
        setCursor(cursor + delta)
    }

    fun moveRow(delta: Int) {
        val count = countOf(tab)
        if (count <= 0) return
        val next = cursor + delta * columns
        if (next in 0 until count) setCursor(next)
    }

    fun moveTab(delta: Int) {
        val all = SearchTab.entries
        tab = all[(tab.ordinal + delta).coerceIn(0, all.lastIndex)]
    }

    fun openCurrent() {
        if (tab == SearchTab.Site) {
            siteCards.getOrNull(cursor)?.let(onOpen)
        } else {
            metasOf(tab).getOrNull(cursor)?.let { onOpenMeta(it.toChartItem()) }
        }
    }

    Box(
        Modifier
            .fillMaxSize()
            .background(palette.bg)
            .focusable()
            .onPreviewKeyEvent { event ->
                if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                if (keyboard) {
                    return@onPreviewKeyEvent if (event.key == Key.Back) {
                        keyboard = false
                        true
                    } else {
                        false
                    }
                }
                when (event.key) {
                    Key.Back -> {
                        onClose()
                        true
                    }
                    Key.Menu -> {
                        keyboard = true
                        true
                    }
                    Key.DirectionDown -> {
                        when (area) {
                            0 -> if (countOf(tab) > 0) {
                                area = 1
                                runCatching { gridFocus.requestFocus() }
                            }
                            else -> moveRow(1)
                        }
                        true
                    }
                    Key.DirectionUp -> {
                        when (area) {
                            1 -> if (cursor < columns) {
                                area = 0
                                runCatching { inputFocus.requestFocus() }
                            } else {
                                moveRow(-1)
                            }
                            else -> Unit
                        }
                        true
                    }
                    Key.DirectionLeft -> {
                        when (area) {
                            0 -> moveTab(-1)
                            else -> moveColumn(-1)
                        }
                        true
                    }
                    Key.DirectionRight -> {
                        when (area) {
                            0 -> moveTab(1)
                            else -> moveColumn(1)
                        }
                        true
                    }
                    Key.DirectionCenter, Key.Enter -> {
                        when (area) {
                            0 -> keyboard = true
                            else -> openCurrent()
                        }
                        true
                    }
                    else -> false
                }
            },
    ) {
        Column(Modifier.fillMaxSize().padding(horizontal = 12.dp, vertical = 18.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("搜索影院", fontSize = 20.sp, fontWeight = FontWeight.Bold, color = palette.text)
                Spacer(Modifier.width(12.dp))
                Text(
                    "站内 · 豆瓣 · TMDB · 优酷 · B站 · 左右切栏 · ↓ 进结果",
                    fontSize = 10.sp,
                    color = palette.text3,
                )
            }
            Spacer(Modifier.height(12.dp))
            Row(
                Modifier
                    .fillMaxWidth()
                    .then(Modifier.tvInputAnchor(searchAnchor))
                    .border(
                        1.dp,
                        if (area == 0) palette.accent else palette.line,
                        RoundedCornerShape(10.dp),
                    )
                    .background(palette.surface, RoundedCornerShape(10.dp))
                    .padding(horizontal = 14.dp, vertical = 11.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Box(Modifier.weight(1f)) {
                    // 只读字段：OK / 菜单键打开底部输入台，中文片名可以用手机扫码打。
                    Box(
                        Modifier
                            .fillMaxWidth()
                            .focusRequester(inputFocus)
                            .focusable()
                            .onPreviewKeyEvent { event ->
                                if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                                when (event.key) {
                                    Key.DirectionCenter, Key.Enter, Key.Menu -> {
                                        keyboard = true
                                        true
                                    }
                                    else -> false
                                }
                            },
                    ) {
                        Text(
                            query.ifEmpty { "输入片名，例如 流浪地球 / 繁花" },
                            fontSize = 15.sp,
                            color = if (query.isEmpty()) palette.text3 else palette.text,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.fillMaxWidth().padding(vertical = 1.dp),
                        )
                    }
                }
                if (searching) {
                    Text("查询中…", fontSize = 10.sp, color = palette.accent)
                }
                if (query.isNotEmpty()) {
                    Spacer(Modifier.width(10.dp))
                    Text(
                        "清空",
                        fontSize = 10.sp,
                        color = palette.text2,
                        modifier = Modifier
                            .background(palette.bg, RoundedCornerShape(999.dp))
                            .meClickable {
                                query = ""
                                area = 0
                                scope.launch { runCatching { inputFocus.requestFocus() } }
                            }
                            .padding(horizontal = 10.dp, vertical = 3.dp),
                    )
                }
            }
            Spacer(Modifier.height(10.dp))

            // 分栏标签：在输入框里左右切栏，每栏自己的光标独立记。
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                SearchTab.entries.forEach { entry ->
                    val chosen = entry == tab
                    val focused = area == 0 && chosen
                    val count = countOf(entry)
                    Text(
                        if (searching && count == 0) entry.label else "${entry.label} $count",
                        fontSize = 11.5.sp,
                        fontWeight = if (chosen) FontWeight.SemiBold else FontWeight.Normal,
                        color = when {
                            focused -> palette.accentInk
                            chosen -> palette.accent
                            else -> palette.text2
                        },
                        maxLines = 1,
                        modifier = Modifier
                            .background(
                                when {
                                    focused -> palette.accent
                                    chosen -> palette.accentSoft
                                    else -> palette.surface
                                },
                                RoundedCornerShape(999.dp),
                            )
                            .border(
                                if (focused) 2.dp else 1.dp,
                                when {
                                    chosen -> palette.accent
                                    else -> palette.line
                                },
                                RoundedCornerShape(999.dp),
                            )
                            .meClickable {
                                area = 0
                                tab = entry
                            }
                            .padding(horizontal = 12.dp, vertical = 5.dp),
                    )
                }
            }
            Spacer(Modifier.height(10.dp))

            val count = countOf(tab)
            when {
                searched && !searching && count == 0 -> CinemaNotice(
                    title = "「${tab.label}」里没搜到「$query」",
                    body = if (tab == SearchTab.Site) {
                        "换「豆瓣 / TMDB / 优酷 / B站」栏看看，或换个片名再试。"
                    } else {
                        "换个分栏或片名再试；这一栏只收影视条目，不含书 / 音乐 / 花絮。"
                    },
                    action = null,
                    onAction = {},
                )
                query.isBlank() -> CinemaCentered(palette.accent, "输入片名开始搜索")
                else -> {
                    Text(
                        "${tab.label} · $count 个结果 · OK 进入",
                        fontSize = 10.sp,
                        color = palette.text3,
                        modifier = Modifier.padding(bottom = 6.dp),
                    )
                    LazyColumn(
                        state = listState,
                        modifier = Modifier.fillMaxSize().focusRequester(gridFocus),
                        contentPadding = PaddingValues(bottom = 20.dp),
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        item { }
                        items((count + columns - 1) / columns) { rowIndex ->
                            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                for (column in 0 until columns) {
                                    val index = rowIndex * columns + column
                                    if (index >= count) {
                                        Spacer(Modifier.width(118.dp))
                                        continue
                                    }
                                    val selected = area == 1 && index == cursor
                                    if (tab == SearchTab.Site) {
                                        val card = siteCards.getOrNull(index) ?: continue
                                        PosterCard(
                                            card = card,
                                            selected = selected,
                                            onClick = { onOpen(card) },
                                        )
                                    } else {
                                        val hit = metasOf(tab).getOrNull(index) ?: continue
                                        MetaCard(
                                            hit = hit,
                                            selected = selected,
                                            onClick = { onOpenMeta(hit.toChartItem()) },
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        if (keyboard) {
            TvInputDeck(
                spec = TvInputSpec(
                    key = "cinema.search",
                    title = "搜索影院",
                    hint = "站内 · 豆瓣 · TMDB · 优酷 · B站 分栏查",
                    kind = TvInputKind.Search,
                    tier = TvInputTier.Medium,
                    maxLength = 24,
                    candidates = { typed ->
                        (
                            siteCards.map { it.title } +
                                listOf(doubanHits, tmdbHits, youkuHits, biliHits).flatten().map { it.title }
                            )
                            .filter { typed.isNotBlank() && it.contains(typed, true) }
                            .distinct()
                            .take(8)
                            .map { TvInputCandidate(it) }
                    },
                    hitCount = { typed ->
                        val all = siteCards.size + doubanHits.size + tmdbHits.size + youkuHits.size + biliHits.size
                        if (typed.isBlank()) all else {
                            siteCards.count { it.title.contains(typed, true) } +
                                listOf(doubanHits, tmdbHits, youkuHits, biliHits)
                                    .sumOf { list -> list.count { it.title.contains(typed, true) } }
                        }
                    },
                ),
                initial = query,
                anchor = searchAnchor.bounds,
                onCancel = { keyboard = false },
                onConfirm = {
                    query = it.trim()
                    area = 0
                    keyboard = false
                },
            )
        }
    }
}

/// 资料源的一条搜索结果：海报 + 片名 + 年份 / 评分 / 集数。
/// 豆瓣图要带 Referer，统一走 rememberRemoteImage（先落盘再交给 Coil）。
@Composable
private fun MetaCard(
    hit: TvMetaExtra,
    selected: Boolean,
    onClick: () -> Unit,
) {
    val palette = LocalTvPalette.current
    val poster = rememberRemoteImage(hit.poster)
    Column(Modifier.width(118.dp).meClickable(onClick)) {
        Box(
            Modifier
                .width(118.dp)
                .height(172.dp)
                .background(palette.surface3, RoundedCornerShape(9.dp))
                .border(
                    if (selected) 2.dp else 1.dp,
                    if (selected) palette.accent else palette.line,
                    RoundedCornerShape(9.dp),
                ),
        ) {
            if (poster != null) {
                AsyncImage(
                    model = poster,
                    contentDescription = hit.title,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize(),
                )
            } else {
                Text(
                    hit.title.take(1),
                    fontSize = 30.sp,
                    fontWeight = FontWeight.Bold,
                    color = palette.text3,
                    modifier = Modifier.align(Alignment.Center),
                )
            }
            Text(
                hit.source,
                fontSize = 8.5.sp,
                color = androidx.compose.ui.graphics.Color.White,
                modifier = Modifier
                    .align(Alignment.TopStart)
                    .padding(6.dp)
                    .background(
                        androidx.compose.ui.graphics.Color.Black.copy(alpha = 0.55f),
                        RoundedCornerShape(4.dp),
                    )
                    .padding(horizontal = 4.dp, vertical = 1.dp),
            )
        }
        Text(
            hit.title,
            fontSize = 10.sp,
            fontWeight = FontWeight.SemiBold,
            color = if (selected) palette.accent else palette.text,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.padding(top = 5.dp),
        )
        Text(
            buildList {
                hit.year?.let { add(it.toString()) }
                hit.score?.let { add(String.format(java.util.Locale.US, "★ %.1f", it)) }
                if (hit.episodes > 1) add("${hit.episodes} 集")
                add("仅资料")
            }.joinToString(" · "),
            fontSize = 8.5.sp,
            color = palette.text3,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/// 搜索结果 → 详情骨架页的数据：只有片名 / 年份 / 封面 / 评分 / 出处，
/// 落地页会把它铺成一整页资料，并在后台回站内找可播源。
private fun TvMetaExtra.toChartItem(): CinemaChartItem = CinemaChartItem(
    rank = 0,
    title = title,
    meta = listOfNotNull(
        year?.toString(),
        episodes.takeIf { it > 1 }?.let { "$it 集" },
        region.takeIf { it.isNotBlank() },
        genres.firstOrNull()?.takeIf { it.isNotBlank() },
    ).joinToString(" · "),
    cover = poster.orEmpty(),
    rating = score,
    badge = source,
    isTV = isTV ?: (episodes > 1),
)