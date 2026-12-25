package ai.luma.android.tv

/// 演职员：详情页里的一排头像 + 点进去的人物作品页。
/// 头像优先用 TMDB 真照片（「我的 → 搜刮」里配了 Key 才有），没有就用首字母圆片兜底。

import ai.luma.android.core.CatalogFact
import ai.luma.android.tv.cinema.CinemaCard
import ai.luma.android.tv.cinema.CinemaKind
import ai.luma.android.tv.cinema.TvCinemaRepository
import ai.luma.android.tv.cinema.TvDouban
import ai.luma.android.tv.cinema.TvTmdbPeople
import ai.luma.android.tv.settings.meClickable
import ai.luma.android.tv.theme.LocalTvPalette
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
import androidx.compose.foundation.horizontalScroll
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
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.compositeOver
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch


internal data class CastMember(val name: String, val role: String)

/// 从详情 facts 里拆姓名：各站写法是「张三、李四 / 王五」，也带「饰 xxx」的尾巴。
internal fun castOf(facts: List<CatalogFact>, limit: Int = 14): List<CastMember> {
    val roles = listOf(
        "主演" to "主演",
        "演员" to "主演",
        "导演" to "导演",
        "编剧" to "编剧",
    )
    val out = LinkedHashMap<String, CastMember>()
    for ((label, role) in roles) {
        val raw = facts.firstOrNull { it.label == label }?.value ?: continue
        raw.split('、', '/', ',', '，', ';', '；')
            .map { it.substringBefore('饰').trim() }
            .filter { it.isNotEmpty() && it.length <= 12 }
            .filter { it !in CAST_PLACEHOLDERS }
            .forEach { name -> out.putIfAbsent(name, CastMember(name, role)) }
    }
    return out.values.take(limit)
}

/// 各站常用的占位名：不是演员，别画成圆片。
private val CAST_PLACEHOLDERS = setOf("暂无", "未知", "无", "待定", "不详", "其他", "null", "none", "-", "—")

@Composable
internal fun CastAvatar(
    member: CastMember,
    photo: String?,
    focused: Boolean,
    size: Int = 46,
    showName: Boolean = true,
    onClick: (() -> Unit)? = null,
) {
    val palette = LocalTvPalette.current
    // 头像可能来自 TMDB，也可能来自豆瓣 credits：豆瓣图床要先落本地。
    val photoModel = rememberRemoteImage(photo)
    Column(
        Modifier
            .width((size + 16).dp)
            .clip(RoundedCornerShape(10.dp))
            .background(if (focused) palette.accentSoft else Color.Transparent)
            .then(if (onClick != null) Modifier.meClickable(onClick) else Modifier)
            .padding(vertical = 4.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Box(
            Modifier
                .size(size.dp)
                .clip(CircleShape)
                .background(palette.accent.copy(alpha = 0.13f).compositeOver(palette.surface))
                .border(
                    width = if (focused) 2.5.dp else 1.dp,
                    color = if (focused) palette.accent else palette.line,
                    shape = CircleShape,
                ),
            contentAlignment = Alignment.Center,
        ) {
            if (photoModel != null) {
                AsyncImage(
                    model = photoModel,
                    contentDescription = member.name,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize().clip(CircleShape),
                )
            } else {
                Text(
                    member.name.take(1),
                    fontSize = (size * 0.38f).sp,
                    fontWeight = FontWeight.SemiBold,
                    color = palette.accent,
                )
            }
        }
        if (showName) {
            Text(
                member.name,
                fontSize = 8.5.sp,
                color = if (focused) palette.text else palette.text2,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                textAlign = TextAlign.Center,
                modifier = Modifier.padding(top = 3.dp, start = 2.dp, end = 2.dp),
            )
        }
    }
}

/// 详情页左栏的演职员横排：上下键进出，左右扫人，OK 打开作品列表。
@Composable
internal fun CastRail(
    members: List<CastMember>,
    photos: Map<String, String?>,
    focused: Boolean,
    index: Int,
    onPick: (Int) -> Unit,
) {
    if (members.isEmpty()) return
    val palette = LocalTvPalette.current
    val scroll = rememberScrollState()
    val itemPx = with(androidx.compose.ui.platform.LocalDensity.current) { 62.dp.toPx() }
    // 焦点走到画面外的头像时把那一排滚进来：14 个演员在 300dp 的左栏里放不下。
    LaunchedEffect(focused, index) {
        if (focused) {
            val target = ((index - 1).coerceAtLeast(0) * itemPx).toInt().coerceAtMost(scroll.maxValue)
            runCatching { scroll.animateScrollTo(target) }
        }
    }
    Row(
        Modifier.fillMaxWidth().horizontalScroll(scroll),
        horizontalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        members.forEachIndexed { memberIndex, member ->
            CastAvatar(
                member = member,
                photo = photos[member.name],
                focused = focused && memberIndex == index,
                onClick = { onPick(memberIndex) },
            )
        }
    }
}

/// 人物的作品列表：站内有就站内优先（点开就能播），站内没有才用 TMDB 的作品补。
@Composable
internal fun TvPersonPage(
    name: String,
    role: String,
    photo: String? = null,
    repo: TvCinemaRepository,
    people: TvTmdbPeople,
    douban: TvDouban,
    /// 豆瓣人物 id：演职员表里顺手带过来的，有它就不必再按姓名猜。
    celebrityId: String? = null,
    onOpenWork: (CinemaCard) -> Unit,
    /// 站内没有的作品：直接进详情，先铺资料、后台各源找片。第二个参数是资料出处（「豆瓣」/「TMDB」）。
    onOpenMeta: (TvTmdbPeople.Work, String) -> Unit = { _, _ -> },
    onBack: () -> Unit,
) {
    val palette = LocalTvPalette.current
    val columns = 7
    /// 一页 20 部：豆瓣这个接口单页最多只给 20 条，光标的滑到底再补下一页。
    val pageSize = 20
    var face by remember(name) { mutableStateOf(photo) }
    var siteCards by remember(name) { mutableStateOf<List<CinemaCard>>(emptyList()) }
    var tmdbWorks by remember(name) { mutableStateOf<List<TvTmdbPeople.Work>>(emptyList()) }
    /// 作品来源：有用豆瓣人物 id 就先问豆瓣（中文片名全），没有再退 TMDB。
    var worksSource by remember(name) { mutableStateOf("TMDB") }
    var loading by remember(name) { mutableStateOf(true) }
    var loadingMore by remember(name) { mutableStateOf(false) }
    var pageStart by remember(name) { mutableIntStateOf(0) }
    /// 豆瓣给的作品总数：翻页按它收口，而不是按「这页有没有满」。
    var workTotal by remember(name) { mutableIntStateOf(0) }
    var hasMore by remember(name) { mutableStateOf(false) }
    /// 作品分类：0 全部 / 1 电影 / 2 剧集。人物页最容易迷路的点就是影剧混在一起。
    var kindFilter by remember(name) { mutableIntStateOf(0) }
    /// 焦点区：0 分类条 / 1 作品栅格。
    var zone by remember(name) { mutableIntStateOf(1) }
    var cursor by remember(name) { mutableIntStateOf(0) }
    /// TMDB 作品回站内匹配到的卡片：键是 TMDB 的片名。
    var matched by remember(name) { mutableStateOf<Map<String, CinemaCard>>(emptyMap()) }
    var matchDone by remember(name) { mutableIntStateOf(0) }
    var matchTotal by remember(name) { mutableIntStateOf(0) }
    val focus = remember { FocusRequester() }
    val gridState = rememberLazyGridState()
    val scope = rememberCoroutineScope()
    val doubanId = remember(name, celebrityId) { celebrityId?.trim().orEmpty() }

    LaunchedEffect(name, celebrityId) {
        loading = true
        if (face == null) face = runCatching { people.photo(name) }.getOrNull()
        // 作品表优先。站内按人名搜只会命中「片名里含这个名字」的杂项（合集 / 解说 / 同名片），
        // 以前它非空就把豆瓣 / TMDB 的作品整块顶掉，人物页常常变成一屏不相干的片。
        // 首屏连拉两页（40 部）：一页只有 20 条，只拉一页首屏下半是空的，看着像「就这么多」。
        val collected = mutableListOf<TvTmdbPeople.Work>()
        var total = 0
        if (doubanId.isNotEmpty()) {
            repeat(2) {
                val page = runCatching { douban.works(doubanId, pageSize, collected.size) }.getOrNull()
                    ?: return@repeat
                if (page.total > 0) total = page.total
                if (page.works.isEmpty()) return@repeat
                collected += page.works
                if (total in 1..collected.size) return@repeat
            }
        }
        worksSource = if (collected.isNotEmpty()) "豆瓣" else "TMDB"
        tmdbWorks = collected.ifEmpty {
            runCatching { people.works(name, 60) }.getOrDefault(emptyList())
        }
        workTotal = total
        pageStart = collected.size
        hasMore = collected.isNotEmpty() && (total <= 0 || pageStart < total)
        siteCards = if (tmdbWorks.isEmpty()) {
            runCatching { repo.search(name) }.getOrDefault(emptyList())
        } else {
            emptyList()
        }
        loading = false
    }

    /// 补下一页：只在豆瓣作品上生效（TMDB 的 combined_credits 一次就给全）。
    fun loadMore() {
        if (!hasMore || loadingMore || doubanId.isEmpty()) return
        loadingMore = true
        scope.launch {
            val next = runCatching { douban.works(doubanId, pageSize, pageStart) }.getOrNull()
            if (next == null || next.works.isEmpty()) {
                hasMore = false
            } else {
                tmdbWorks = (tmdbWorks + next.works).distinctBy { it.title to (it.year ?: 0) }
                // 起始偏移按服务端真实返回的条数推进：它不保证每页给满 20 条。
                pageStart += next.works.size
                if (next.total > 0) workTotal = next.total
                hasMore = workTotal <= 0 || pageStart < workTotal
            }
            loadingMore = false
        }
    }

    // 人物作品以 TMDB 为准，但先回站内按中文名匹配一轮：
    // 命中的直接显示成可播卡片（点开就是真实详情），没命中的才走资料卡。
    // 并发 3、每个最多 6 秒：首屏 40 部也要一轮匹配完，否则后半屏一直挂着「仅资料」。
    LaunchedEffect(name, tmdbWorks) {
        if (tmdbWorks.isEmpty()) return@LaunchedEffect
        // 只匹配还没匹配过的：翻页补进来的新作品接着匹配，已命中的不重复问。
        val targets = tmdbWorks.filterNot { matched.containsKey(it.title) }.take(48)
        if (targets.isEmpty()) return@LaunchedEffect
        matchTotal = targets.size
        matchDone = 0
        targets.chunked(3).forEach { chunk ->
            chunk.map { work ->
                async(Dispatchers.IO) {
                    val kind = if (work.kind == "tv") CinemaKind.Series else CinemaKind.Movie
                    // 把预算交给 findCard 自己收口：外面再套超时会在到点时取消整轮，
                    // 已经拿到的命中也会一起丢掉。
                    val found = repo.findCard(work.title, kind, budgetMs = 6_000)
                    work.title to found
                }
            }.awaitAll().forEach { (title, found) ->
                if (found != null) matched = matched + (title to found)
            }
            matchDone = (matchDone + chunk.size).coerceAtMost(targets.size)
        }
    }

    // 匹配到的排前面会边匹配边换位，光标底下的人随时变成另一部片——
    // 人物页先求「位置稳」，可播与否靠卡片本身（可播卡 vs 资料卡）区分。
    val ordered = remember(tmdbWorks) { tmdbWorks }
    // 电影 / 剧集分开看：演员页最常见的诉求是「他演过哪些电影」，
    // 混在一格里时用户还得自己一张张认角标。
    val movieCount = remember(ordered) { ordered.count { it.kind != "tv" } }
    val tvCount = remember(ordered) { ordered.count { it.kind == "tv" } }
    val visibleWorks = remember(ordered, kindFilter) {
        when (kindFilter) {
            1 -> ordered.filter { it.kind != "tv" }
            2 -> ordered.filter { it.kind == "tv" }
            else -> ordered
        }
    }
    val matching = tmdbWorks.isNotEmpty() && matchDone < matchTotal

    // 切分类才回到第一行。补页（visibleWorks.size 变大）不能顺手把滚动条拉回顶部，
    // 否则刚滑到第三行、补进下一页就整个跳回开头，看着像「翻不动」。
    LaunchedEffect(kindFilter) {
        cursor = 0
        runCatching { gridState.scrollToItem(0) }
    }
    LaunchedEffect(visibleWorks.size) {
        cursor = cursor.coerceIn(0, (visibleWorks.size - 1).coerceAtLeast(0))
    }
    // 快到底就补下一页：留两行余量，滑过去时新一页已经在手里。
    LaunchedEffect(cursor, visibleWorks.size, hasMore) {
        if (visibleWorks.isNotEmpty() && cursor >= visibleWorks.size - columns * 2) loadMore()
    }

    LaunchedEffect(Unit) {
        delay(120)
        runCatching { focus.requestFocus() }
    }
    // 光标换行才滚动：LazyVerticalGrid 的 animateScrollToItem 收的是「格子序号」，
    // 以前传的是行号（cursor / columns），算出来的序号永远落在第一行，第三行怎么按都不出来。
    LaunchedEffect(cursor) {
        runCatching { gridState.animateScrollToItem(cursor / columns * columns) }
    }
    BackHandler { onBack() }

    fun openCurrent() {
        if (siteCards.isNotEmpty()) {
            siteCards.getOrNull(cursor)?.let(onOpenWork)
            return
        }
        val work = visibleWorks.getOrNull(cursor) ?: return
        // 已经匹配到站内：直接进真实详情；没匹配到就进资料卡，详情页后台继续找。
        matched[work.title]?.let { onOpenWork(it) } ?: onOpenMeta(work, worksSource)
    }

    Box(
        Modifier
            .fillMaxSize()
            .background(palette.bg)
            .focusRequester(focus)
            .focusable()
            .onPreviewKeyEvent { event ->
                if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                val count = if (siteCards.isNotEmpty()) siteCards.size else visibleWorks.size
                when (event.key) {
                    Key.Back -> { onBack(); true }
                    Key.DirectionLeft -> {
                        if (zone == 0) kindFilter = (kindFilter - 1).coerceAtLeast(0)
                        else if (cursor > 0) cursor -= 1
                        true
                    }
                    Key.DirectionRight -> {
                        if (zone == 0) kindFilter = (kindFilter + 1).coerceAtMost(2)
                        else if (cursor < count - 1) cursor += 1
                        true
                    }
                    Key.DirectionUp -> {
                        if (zone == 1 && cursor - columns < 0) zone = 0
                        else if (zone == 1) cursor -= columns
                        true
                    }
                    Key.DirectionDown -> {
                        if (zone == 0) zone = 1
                        else if (cursor + columns < count) cursor += columns
                        true
                    }
                    Key.DirectionCenter, Key.Enter -> {
                        if (zone == 0) zone = 1 else openCurrent()
                        true
                    }
                    else -> false
                }
            },
    ) {
        CinemaAmbient()
        Column(Modifier.fillMaxSize().padding(26.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                CastAvatar(
                    member = CastMember(name, role),
                    photo = face,
                    focused = false,
                    size = 64,
                    showName = false,
                )
                Spacer(Modifier.width(14.dp))
                Column {
                    Text(name, fontSize = 24.sp, fontWeight = FontWeight.Bold, color = palette.text)
                    Text(
                        listOfNotNull(
                            role.takeIf { it.isNotBlank() },
                            when {
                                siteCards.isNotEmpty() -> "站内 ${siteCards.size} 部"
                                tmdbWorks.isNotEmpty() -> buildString {
                                    append("$worksSource ${workTotal.coerceAtLeast(tmdbWorks.size)} 部")
                                    when {
                                        matching -> append(" · 正在回站内匹配 $matchDone/$matchTotal")
                                        matched.isNotEmpty() -> append(" · 站内可播 ${matched.size}")
                                        else -> append(" · 站内暂无")
                                    }
                                }
                                loading -> "正在找作品"
                                else -> "暂无作品"
                            },
                        ).joinToString(" · "),
                        fontSize = 11.sp,
                        color = palette.text3,
                        modifier = Modifier.padding(top = 4.dp),
                    )
                }
            }
            Spacer(Modifier.height(12.dp))

            // 分类条：全部 / 电影 / 剧集。↑ 到第一行就能进来，←→ 切换，↓ 回作品。
            if (siteCards.isEmpty() && tmdbWorks.isNotEmpty()) {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    listOf(
                        "全部 ${ordered.size}",
                        "电影 $movieCount",
                        "剧集 $tvCount",
                    ).forEachIndexed { index, label ->
                        val on = index == kindFilter
                        val focused = zone == 0 && on
                        Text(
                            label,
                            fontSize = 12.sp,
                            fontWeight = if (on) FontWeight.SemiBold else FontWeight.Normal,
                            color = when {
                                focused -> palette.bg
                                on -> palette.accent
                                else -> palette.text2
                            },
                            modifier = Modifier
                                .background(
                                    when {
                                        focused -> palette.accent
                                        on -> palette.accentSoft
                                        else -> palette.surface
                                    },
                                    RoundedCornerShape(9.dp),
                                )
                                .border(
                                    if (focused) 2.dp else 1.dp,
                                    if (focused) palette.accent else palette.line,
                                    RoundedCornerShape(9.dp),
                                )
                                .meClickable {
                                    zone = 0
                                    kindFilter = index
                                }
                                .padding(horizontal = 13.dp, vertical = 6.dp),
                        )
                    }
                    if (loadingMore) {
                        Spacer(Modifier.width(4.dp))
                        CircularProgressIndicator(
                            color = palette.accent,
                            strokeWidth = 2.dp,
                            modifier = Modifier.size(16.dp),
                        )
                    } else if (hasMore) {
                        Text(
                            "↓ 还更多 · 已载 ${tmdbWorks.size}" +
                                (workTotal.takeIf { it > 0 }?.let { "/$it" } ?: ""),
                            fontSize = 9.sp,
                            color = palette.text3,
                        )
                    }
                }
                Spacer(Modifier.height(12.dp))
            }

            when {
                loading -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(color = palette.accent, strokeWidth = 2.dp)
                }

                siteCards.isNotEmpty() -> LazyVerticalGrid(
                    columns = GridCells.Fixed(columns),
                    state = gridState,
                    contentPadding = PaddingValues(bottom = 24.dp),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                    modifier = Modifier.fillMaxSize(),
                ) {
                    itemsIndexed(siteCards) { index, card ->
                        PosterCard(
                            card = card,
                            selected = index == cursor,
                            onClick = { onOpenWork(card) },
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                }

                visibleWorks.isNotEmpty() -> LazyVerticalGrid(
                    columns = GridCells.Fixed(columns),
                    state = gridState,
                    contentPadding = PaddingValues(bottom = 24.dp),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                    modifier = Modifier.fillMaxSize(),
                ) {
                    itemsIndexed(visibleWorks, key = { _, work -> "${work.title}|${work.year}" }) { index, work ->
                        val card = matched[work.title]
                        Box(Modifier.fillMaxWidth()) {
                            if (card != null) {
                                // 站内匹配到：按可播卡片显示，点开就是真实详情。
                                PosterCard(
                                    card = card,
                                    selected = index == cursor,
                                    onClick = { onOpenWork(card) },
                                    modifier = Modifier.fillMaxWidth(),
                                )
                            } else {
                                TmdbWorkCard(
                                    work = work,
                                    selected = index == cursor,
                                    status = if (matching) "匹配中" else "仅资料",
                                ) { onOpenMeta(work, worksSource) }
                            }
                            // 类型角标：电影 / 剧集一眼分清，不用靠片名猜。
                            Text(
                                if (work.kind == "tv") "剧集" else "电影",
                                fontSize = 8.sp,
                                color = Color.White,
                                modifier = Modifier
                                    .align(Alignment.BottomEnd)
                                    .padding(end = 6.dp, bottom = 6.dp)
                                    .background(
                                        if (work.kind == "tv") palette.accent.copy(alpha = 0.85f)
                                        else Color.Black.copy(alpha = 0.58f),
                                        RoundedCornerShape(4.dp),
                                    )
                                    .padding(horizontal = 4.dp, vertical = 1.dp),
                            )
                        }
                    }
                }

                else -> Text(
                    when (kindFilter) {
                        1 -> "这位还没有电影作品。"
                        2 -> "这位还没有剧集作品。"
                        else -> "影院源里没找到这位的作品。"
                    },
                    fontSize = 11.sp,
                    color = palette.text3,
                )
            }
        }
    }
}

@Composable
private fun TmdbWorkCard(
    work: TvTmdbPeople.Work,
    selected: Boolean,
    /// 「匹配中」「仅资料」：站内匹配结果由上层统一算好，卡片自己不再发请求。
    status: String,
    onClick: () -> Unit,
) {
    val palette = LocalTvPalette.current
    // 豆瓣作品的海报带 Referer 才让取，统一先落本地再交给 Coil。
    val poster = rememberRemoteImage(work.poster)
    Column(
        Modifier
            .clip(RoundedCornerShape(11.dp))
            .border(
                width = if (selected) 2.dp else 1.dp,
                color = if (selected) palette.accent else palette.line,
                shape = RoundedCornerShape(11.dp),
            )
            .meClickable(onClick)
            .padding(3.dp),
    ) {
        Box(
            Modifier
                .fillMaxWidth()
                .aspectRatio(2f / 3f)
                .clip(RoundedCornerShape(8.dp))
                .background(palette.surface),
        ) {
            if (poster != null) {
                AsyncImage(
                    model = poster,
                    contentDescription = work.title,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize(),
                )
            }
            Box(
                Modifier
                    .align(Alignment.BottomCenter)
                    .fillMaxWidth()
                    .height(46.dp)
                    .background(
                        Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.82f))),
                    ),
            )
            Text(
                work.title,
                fontSize = 10.sp,
                fontWeight = FontWeight.SemiBold,
                color = Color.White,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.align(Alignment.BottomStart).padding(6.dp),
            )
        }
        Text(
            buildList {
                work.year?.toString()?.let(::add)
                work.rating?.let { add("★" + String.format(java.util.Locale.US, "%.1f", it)) }
                add(status)
            }.joinToString(" · "),
            fontSize = 8.sp,
            color = palette.text3,
            modifier = Modifier.padding(start = 3.dp, top = 3.dp, bottom = 2.dp),
        )
    }
}