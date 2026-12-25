package ai.luma.android.tv

import ai.luma.android.core.CatalogDetail
import ai.luma.android.core.CatalogEpisode
import ai.luma.android.core.CatalogFact
import ai.luma.android.core.CatalogStreamInfo
import ai.luma.android.core.TrailEntry
import ai.luma.android.core.TrailEpisode
import ai.luma.android.core.TrailStore
import ai.luma.android.tv.cinema.CinemaBadges
import ai.luma.android.tv.cinema.CinemaCard
import ai.luma.android.tv.cinema.CinemaHit
import ai.luma.android.tv.cinema.CinemaKind
import ai.luma.android.tv.cinema.FindSourceEntry
import ai.luma.android.tv.cinema.FindSourceState
import ai.luma.android.tv.cinema.META_SOURCE_ID
import ai.luma.android.tv.cinema.TvCinemaFavoriteStore
import ai.luma.android.tv.cinema.TvCinemaProgressStore
import ai.luma.android.tv.cinema.TvCinemaRepository
import ai.luma.android.tv.cinema.TvCinemaSourcesStore
import ai.luma.android.tv.cinema.TvCinemaUpdateStore
import ai.luma.android.tv.cinema.TvChartImage
import ai.luma.android.tv.cinema.TvDouban
import ai.luma.android.tv.cinema.TvMetaExtra
import ai.luma.android.tv.cinema.TvMetaSupplement
import ai.luma.android.tv.cinema.TvTmdbPeople
import ai.luma.android.tv.cinema.formatDuration
import ai.luma.android.tv.data.TvDiag
import ai.luma.android.tv.data.TvWatchNextSync
import ai.luma.android.tv.data.TvPrefs
import ai.luma.android.tv.player.TvPlayerEpisode
import ai.luma.android.tv.player.TvPlayerSource
import ai.luma.android.tv.player.TvPlayerSurface
import ai.luma.android.tv.settings.meClickable
import ai.luma.android.tv.theme.LocalTvFontScale
import ai.luma.android.tv.theme.LocalTvPalette
import ai.luma.android.tv.theme.TvPalette
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.animation.Crossfade
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.State
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.compositeOver
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.nativeKeyCode
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.selects.select
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/// 详情页按 720 高的设计稿落版；运行时按屏幕高度重算 density，
/// 宽度跟随实际屏幕铺满（1080p / 4K / 宽屏都不留黑边）。
private const val DESIGN_HEIGHT = 720f
private const val GRID_COLUMNS = 6
private const val TAB_SIZE = 50

/// 没测过的源按「中等」排：不能因为未知就排到已测的慢源后面。
private const val UNKNOWN_LATENCY_RANK = 1_500L

/// 资料丰富度低于这个分（满分约 100）就算「薄」：这时才考虑为了资料自动换源。
private const val RICH_ENOUGH = 60
/// 换源门槛：新源至少要高这么多分，避免 61 分换 63 分那种无意义跳动。
private const val RICH_GAP = 15

/// 每条来源的解析结果。以前只有「有集数 / 没集数」两种说法，
/// 用户分不清是站点没上片还是请求失败，只能反复换源试。
internal enum class SourceProbe {
    /// 还没轮到 / 正在解析。
    Pending,
    /// 拿到了可播集数。
    Ready,
    /// 详情回来了，但播放列表是空的：站点有这个条目却没给片源（多为还没上片）。
    Empty,
    /// 详情没拿到：超时、被拦、连接失败。
    Failed,
}

/// 骨架屏共用一条微光时钟：只在页面根部建一次，所有占位块按同一相位扫光，
/// 看起来像一整块正在加载的版式，而不是几十个各自乱闪的小方块。
private val LocalShimmerPhase = staticCompositionLocalOf<State<Float>> { mutableStateOf(0f) }

@Composable
private fun Modifier.skeletonBlock(
    palette: TvPalette,
    shape: Shape = RoundedCornerShape(8.dp),
    base: Color = palette.surface2,
    hi: Color = palette.surface3,
    /// 相位偏移（0–1）：同一屏里错开一点，扫光像波浪一样依次过，而不是所有块一起闪。
    offset: Float = 0f,
): Modifier {
    val phase = LocalShimmerPhase.current
    return this
        .clip(shape)
        .background(base)
        .drawBehind {
            val band = size.width * 0.9f
            if (band <= 0f) return@drawBehind
            val x = phase.value * size.width - band + offset * size.width
            drawRect(
                brush = Brush.linearGradient(
                    colors = listOf(Color.Transparent, hi.copy(alpha = 0.92f), Color.Transparent),
                    start = Offset(x, 0f),
                    end = Offset(x + band, size.height),
                ),
            )
        }
}

/// 剧照上的占位：hero 区永远是深色底，所以不能直接用随主题变白的 surface 色。
@Composable
private fun HeroBar(
    width: androidx.compose.ui.unit.Dp,
    height: androidx.compose.ui.unit.Dp,
    radius: androidx.compose.ui.unit.Dp = height / 2,
    offset: Float = 0f,
) {
    Box(
        Modifier.width(width).height(height).skeletonBlock(
            LocalTvPalette.current,
            RoundedCornerShape(radius),
            base = Color.White.copy(alpha = 0.10f),
            hi = Color.White.copy(alpha = 0.22f),
            offset = offset,
        ),
    )
}

@Composable
private fun SkeletonLine(
    palette: TvPalette,
    width: androidx.compose.ui.unit.Dp,
    height: androidx.compose.ui.unit.Dp = 9.dp,
    modifier: Modifier = Modifier,
) {
    Box(
        modifier
            .width(width)
            .height(height)
            .skeletonBlock(palette, RoundedCornerShape(height / 2)),
    )
}

/// 块级骨架闸门（数据驱动）：
/// - 数据到了立刻出内容：不做最短驻留，不拿骨架压住已经有值的块。
/// - 超过 150ms 还没到才铺骨架：缓存命中 / 秒回时不闪灰块。
/// - 出过一次内容就不再回骨架：换源刷新时宁可留着旧内容，也不闪回灰块。
@Composable
private fun skeletonGate(ready: Boolean, resetKey: Any?): Boolean {
    var placeholder by remember(resetKey) { mutableStateOf(false) }
    var hadContent by remember(resetKey) { mutableStateOf(false) }
    LaunchedEffect(resetKey, ready) {
        if (ready) {
            hadContent = true
            placeholder = false
            return@LaunchedEffect
        }
        if (hadContent) return@LaunchedEffect
        // 宽限期内到就别铺了：这一块可能只是组合晚了一帧。
        delay(150)
        if (!ready) placeholder = true
    }
    return placeholder
}

/// 固定高度的块级槽位：骨架 / 内容 / 空槽三种状态占的高度完全一致。
/// 详情页里所有「可能没有」的异步块都走这里——数据到达、或者最终确实没有，
/// 下面的内容都不会跟着上下移动。
@Composable
private fun BlockSlot(
    height: androidx.compose.ui.unit.Dp,
    ready: Boolean,
    hasContent: Boolean,
    settled: Boolean,
    label: String,
    placeholder: @Composable () -> Unit,
    content: @Composable () -> Unit,
) {
    // 至少留这么高（和骨架同高），但不再写死上限：大字号下胶囊 / 第二块评分要能完整露出来，
    // 不能再像以前那样在 110dp 处一刀裁掉半行。
    Box(Modifier.fillMaxWidth().heightIn(min = height)) {
        when {
            // 最终确实没有内容：只留空槽，不塌、不把下面的内容顶上来。
            settled && !hasContent -> Unit
            skeletonGate(ready, label) -> placeholder()
            hasContent -> FadeUp(label) { content() }
        }
    }
}

/// 内容首次出现时淡入（只改透明度，不做位移）。
@Composable
private fun FadeUp(label: String, content: @Composable () -> Unit) {
    val alpha = remember(label) { androidx.compose.animation.core.Animatable(0f) }
    LaunchedEffect(label) {
        alpha.animateTo(1f, tween(180))
    }
    Box(
        Modifier.graphicsLayer {
            this.alpha = alpha.value
        },
    ) {
        content()
    }
}

/// 影院详情：顶部整幅剧照 + 底部左资料右选集/推荐。
/// 遥控焦点自己管：0 操作条 / 1 来源 / 2 内容 / 3 演职员 / 4 同站热播 / 5 季·分段·类型页签 / 6 返回。
@Composable
internal fun TvCinemaDetailScreen(
    card: CinemaCard,
    repo: TvCinemaRepository,
    firstFocus: FocusRequester,
    onBack: () -> Unit,
    onChanged: () -> Unit,
    onOpenPerson: (CastMember, String?, String?) -> Unit = { _, _, _ -> },
    /// 同系列 / 相似推荐点开：交给外壳按片名回查影院源，再推进新的详情页。
    /// 带上类型（电影 / 剧集），避免同名电影版和剧版被当成同一部。
    onOpenTitle: (String, Int?, CinemaKind) -> Unit = { _, _, _ -> },
    /// 推荐 / 演职员作品点开：交给外壳构造资料卡并直接进详情（先铺资料，后台各源找片）。
    onOpenMeta: (TvTmdbPeople.Work) -> Unit = {},
    /// 资料卡在后台找到了可播版本：外壳把当前路由换成真实卡片，选集立刻可用。
    onResolved: (CinemaCard) -> Unit = {},
    onPlayerActive: (Boolean) -> Unit = {},
    /// 每 +1 把焦点抢回详情页：顶栏藏在详情页下面时，「我的」关掉后没人还焦点。
    refocusSignal: Int = 0,
    /// 搜索里按 OK「现在就看」：落地就排好播放意图，第一份可播集数回来立刻起播。
    autoPlay: Boolean = false,
) {
    val palette = LocalTvPalette.current
    val context = LocalContext.current
    val tvFontScale = LocalTvFontScale.current
    val prefs = remember { TvPrefs(context) }
    val favorites = remember { TvCinemaFavoriteStore(context) }
    val progressStore = remember { TvCinemaProgressStore(context) }
    val people = remember(context) { TvTmdbPeople(context) }
    val doubanApi = remember(context) { TvDouban(context) }
    val supplement = remember(context) { TvMetaSupplement(context) }
    val sourcesStore = remember(context) { TvCinemaSourcesStore(context) }
    val updateStore = remember(context) { TvCinemaUpdateStore(context) }
    /// 上次打开时的集数与来源：本次静默刷新回来后据此算「较上次打开 +N 集」。
    /// 必须在下面 `updateStore.note(...)` 写盘之前读出来，所以放在组合期而不是 effect 里。
    val lastSeen = remember(card.key) { runCatching { updateStore.find(card.key) }.getOrNull() }

    var photos by remember(card.key) { mutableStateOf<Map<String, String?>>(emptyMap()) }
    var hits by remember(card.key) { mutableStateOf(card.hits) }
    // sourceIndex = 光标停在哪条源；activeIndex = 已解析并显示选集的那条源。
    var sourceIndex by remember(card.key) { mutableIntStateOf(0) }
    var activeIndex by remember(card.key) { mutableIntStateOf(0) }
    var loadedSourceId by remember(card.key) { mutableStateOf<String?>(null) }
    var detail by remember(card.key) { mutableStateOf<CatalogDetail?>(null) }
    var loading by remember(card.key) { mutableStateOf(true) }
    var error by remember(card.key) { mutableStateOf<String?>(null) }
    var favorite by remember(card.key) {
        mutableStateOf(
            if (card.metaOnly) favorites.contains(META_SOURCE_ID, card.key)
            else favorites.contains(card.primary.sourceId, card.primary.itemId),
        )
    }
    /// 资料卡：没有可播源，改为预约（和收藏分开记）。
    var reserved by remember(card.key) { mutableStateOf(favorites.contains("wish", card.key)) }
    /// 资料卡各源找片的进度：正在找 / 已问 N 个源。
    var findingSource by remember(card.key) { mutableStateOf(false) }
    /// 两轮自动重试之间的等待：界面据此写「稍后自动再试」。
    var awaitingRetry by remember(card.key) { mutableStateOf(false) }
    var sourceAttempt by remember(card.key) { mutableIntStateOf(0) }
    /// 找源扫描带：每条源的名字与实时状态。找源期间铺满来源区，结束后保留最终结果。
    var scanNet by remember(card.key) { mutableStateOf<Map<String, FindSourceEntry>>(emptyMap()) }
    /// 下一轮自动重试的时间点与剩余秒数：结束态要明确告诉用户「什么时候再试」。
    var retryDeadline by remember(card.key) { mutableStateOf(0L) }
    var retryLeft by remember(card.key) { mutableIntStateOf(0) }
    /// 本轮找源开始时间：UI 侧兜底看门狗用，任何情况下都不让「正在找」永久挂着。
    var findingSince by remember(card.key) { mutableStateOf(0L) }
    var playing by remember { mutableStateOf<PlayRequest?>(null) }
    /// 豆瓣预告片直链：走应用内播放器，不跳浏览器。
    var trailerUrl by remember(card.key) { mutableStateOf<String?>(null) }
    /// 非空 = 正在选预告 / 花絮（豆瓣一次给了多支）。
    var trailerList by remember(card.key) { mutableStateOf<List<TvDouban.Trailer>>(emptyList()) }
    var zone by remember(card.key) { mutableIntStateOf(0) }
    var buttonIndex by remember(card.key) { mutableIntStateOf(0) }
    var cursor by remember(card.key) { mutableIntStateOf(0) }
    var castIndex by remember(card.key) { mutableIntStateOf(0) }
    var pickIndex by remember(card.key) { mutableIntStateOf(0) }
    var chipIndex by remember(card.key) { mutableIntStateOf(0) }
    var seasonIndex by remember(card.key) { mutableIntStateOf(0) }
    var movieCursor by remember(card.key) { mutableIntStateOf(0) }
    var jumpOpen by remember { mutableStateOf(false) }
    var jumpBuffer by remember { mutableStateOf("") }
    var progress by remember(card.key) {
        // 深链/续播进来的那条源未必是速度最快的那条：先按源找，再按片名兜底。
        mutableStateOf(
            if (card.metaOnly) {
                progressStore.findByTitle(card.title, card.kind)
            } else {
                progressStore.find(card.primary.sourceId, card.primary.itemId)
                    ?: progressStore.findByTitle(card.title, card.kind)
            },
        )
    }
    var tmdb by remember(card.key) { mutableStateOf<TvTmdbPeople.TitleInfo?>(null) }
    var tmdbChecked by remember(card.key) { mutableStateOf(false) }
    var douban by remember(card.key) { mutableStateOf<TvDouban.Info?>(null) }
    var episodeInfo by remember(card.key) {
        mutableStateOf<Map<Int, TvTmdbPeople.EpisodeInfo>>(emptyMap())
    }
    /// 补充源（优酷 / B 站 / 爱奇艺 / AniList / TVmaze）的结果：先落状态，界面下一阶段再消费。
    var extra by remember(card.key) { mutableStateOf<TvMetaExtra?>(null) }
    var pendingPlay by remember(card.key) { mutableStateOf(false) }
    // 从搜索「直接播放」进来：等同于点了一次「立即播放」，详情一到就起播。
    LaunchedEffect(card.key) {
        if (autoPlay) pendingPlay = true
    }
    var switchNote by remember(card.key) { mutableStateOf<String?>(null) }
    var collection by remember(card.key) { mutableStateOf<List<TvTmdbPeople.Work>>(emptyList()) }
    var similar by remember(card.key) { mutableStateOf<List<TvTmdbPeople.Work>>(emptyList()) }
    /// 豆瓣推荐：没有 TMDB Key / TMDB 没命中时的右栏兜底，避免「站内暂无同类型推荐」。
    var doubanRecs by remember(card.key) { mutableStateOf<List<TvTmdbPeople.Work>>(emptyList()) }
    /// 豆瓣剧照（16:9）：没有 TMDB 时填头图轮播、分集缩略图与剧照墙。
    var doubanStills by remember(card.key) { mutableStateOf<List<TvDouban.Photo>>(emptyList()) }
    /// 豆瓣演职员（带头像）：TMDB 没 Key 时演员头像全靠它。
    var doubanCredits by remember(card.key) { mutableStateOf<List<TvDouban.Credit>>(emptyList()) }
    /// 豆瓣热评一句：英雄区右侧的评论列要用它。热评拉不到时整列只留评分与条数。
    var hotQuotes by remember(card.key) { mutableStateOf<List<TvDouban.Quote>>(emptyList()) }
    /// 用户点「重新匹配」时 +1：所有匹配类 effect 都把它当 key，重新发一轮请求。
    var refreshTick by remember(card.key) { mutableIntStateOf(0) }
    /// 每条来源的解析状态：来源条上的角标与「选集为空」的原因文案都读它。
    var probes by remember(card.key) { mutableStateOf<Map<String, SourceProbe>>(emptyMap()) }
    /// 用户点「重试解析」时 +1：只重取当前这条源，不动其它状态。
    var detailTick by remember(card.key) { mutableIntStateOf(0) }
    var handledDetailTick by remember(card.key) { mutableIntStateOf(0) }

    val rootFocus = firstFocus
    // 详情页铺开时下面的片单被整段换掉，焦点会先掉回顶栏（落在搜索按钮上），
    // 这时按 OK 会去开搜索而不是播片。用实际焦点状态判断「抢回来了没有」，没抢到就再补。
    var rootFocused by remember(card.key) { mutableStateOf(false) }
    val sourceScroll = rememberScrollState()
    val castScroll = rememberScrollState()
    val pickScroll = rememberScrollState()
    val leftScroll = rememberScrollState()
    val chipScroll = rememberScrollState()
    val gridState = rememberLazyListState()
    val workState = rememberLazyListState()

    fun startEpisode(hit: CinemaHit?, episode: CatalogEpisode?, index: Int) {
        if (hit == null || episode == null) return
        playing = PlayRequest(
            hit = hit,
            episode = episode,
            index = index,
            startMs = progress?.let { if (it.episodeIndex == index) it.positionMs else 0L } ?: 0L,
            attempt = 0,
        )
    }

    fun toggleFavorite() {
        val wire = hits.getOrNull(activeIndex) ?: card.primary
        favorite = favorites.toggle(
            TvCinemaFavoriteStore.Item(
                sourceId = if (card.metaOnly) META_SOURCE_ID else wire.sourceId,
                sourceName = if (card.metaOnly) card.externalSource.ifBlank { "资料" } else wire.sourceName,
                itemId = if (card.metaOnly) card.key else wire.itemId,
                title = card.title,
                cover = card.cover,
                remark = card.remark,
                savedAt = System.currentTimeMillis(),
            ),
        )
        onChanged()
    }

    /// 资料卡专用：预约和收藏分开存，站内上架前先占个位。
    fun toggleReserve() {
        reserved = favorites.toggle(
            TvCinemaFavoriteStore.Item(
                sourceId = "wish",
                sourceName = "预约",
                itemId = card.key,
                title = card.title,
                cover = card.cover,
                remark = card.remark,
                savedAt = System.currentTimeMillis(),
            ),
        )
        onChanged()
    }

    DisposableEffect(Unit) { onDispose { onPlayerActive(false) } }
    LaunchedEffect(playing != null, trailerUrl != null) {
        onPlayerActive(playing != null || trailerUrl != null)
    }

    // 搜刮总开关 + TMDB Key：关掉或没 Key 就完全不碰 TMDB，也不让界面提 TMDB。
    val scrapeEnabled = remember { prefs.scrapeEnabled }
    val hasTmdbKey = scrapeEnabled && remember { prefs.tmdbKey.isNotBlank() }

    // 其它源：等详情先回来再补，避免和详情抢那 2 个抓取名额（这是详情页变慢的主因）。
    var sourcesMerged by remember(card.key) { mutableStateOf(false) }
    /// 这次是用 7 天内的旧详情铺的：全源竞速整段跳过，只静默刷当前源与两条快源。
    var usedStale by remember(card.key) { mutableStateOf(false) }
    LaunchedEffect(card.key, loadedSourceId) {
        if (card.metaOnly) return@LaunchedEffect
        if (sourcesMerged || loadedSourceId == null) return@LaunchedEffect
        sourcesMerged = true
        // 上次已经搜过一遍且没过期：来源条直接用上次的多源列表，不再全站重搜。
        val snapshot = runCatching { sourcesStore.load(card.key) }.getOrNull()
        if (snapshot != null) {
            val enabled = runCatching { repo.sources() }.getOrNull().orEmpty()
                .mapTo(HashSet()) { it.id.ifBlank { it.baseURL } }
            val known = hits.map { it.sourceId }.toSet()
            // 源可能已经被删 / 禁用：快照里的旧源不再并进来源条。
            val extra = snapshot.hits.filter { it.sourceId in enabled && it.sourceId !in known }
            if (extra.isNotEmpty()) hits = (hits + extra).distinctBy { it.sourceId }
            return@LaunchedEffect
        }
        val others = runCatching {
            repo.otherSources(
                card.title,
                card.primary.sourceId,
                // 竞速已经拿到的集数直接复用，别的源不再重复抓详情。
                hits.mapNotNull { hit -> hit.episodeCount?.let { hit.sourceId to it } }.toMap(),
                // 同名电影版不能当成剧集的备用源。
                kind = card.kind,
            )
        }.getOrDefault(emptyList())
        if (others.isNotEmpty()) {
            val merged = (hits + others).distinctBy { it.sourceId }
            hits = merged
            // 已经渲染好的那条源保持不动：合并来源只补选项，不能把当前画面顶掉重新解析。
            val loadedIndex = merged.indexOfFirst { it.sourceId == loadedSourceId }
            val resumeIndex = merged.indexOfFirst { it.sourceId == progress?.sourceId }
            val fastest = merged.filter { it.latencyMs != null }.minByOrNull { it.latencyMs!! }
            val pick = when {
                loadedIndex >= 0 -> loadedIndex
                resumeIndex >= 0 -> resumeIndex
                else -> fastest?.let { merged.indexOf(it).coerceAtLeast(0) } ?: 0
            }
            sourceIndex = pick
            activeIndex = pick
        }
        // 多源列表落盘：下次重开直接用，不再全站重搜。
        runCatching { sourcesStore.save(card.key, hits) }
    }

    // 每个来源回来的集数立刻回填：来源条不用等切换就能显示集数。
    fun applyEpisodeCount(hit: CinemaHit, count: Int) {
        if (count <= 0) return
        hits = hits.map { if (it.sourceId == hit.sourceId) it.copy(episodeCount = count) else it }
        probes = probes + (hit.sourceId to SourceProbe.Ready)
    }

    /// 记录一条源的解析结果：0 集 ≠ 请求失败，两种文案不一样。
    fun markProbe(sourceId: String, state: SourceProbe) {
        probes = probes + (sourceId to state)
    }

    // 某条源的详情到了：立刻铺页面；观看记录、收藏、光标都按这条源重算。
    fun applyDetail(hit: CinemaHit, index: Int, loaded: CatalogDetail) {
        detail = loaded
        error = null
        loadedSourceId = hit.sourceId
        activeIndex = index
        sourceIndex = index
        applyEpisodeCount(hit, loaded.episodes.size)
        // 有页面没片源：记成 Empty，界面据此写「这条源还没上片」而不是「解析失败」。
        markProbe(hit.sourceId, if (loaded.episodes.isEmpty()) SourceProbe.Empty else SourceProbe.Ready)
        // 进度与收藏都是「按源 + 条目」存的：换源后要跟着换，不能拿上一条源的记录。
        // 这条源没看过时按片名取回上次的位置，续播集号与进度条不至于突然空掉。
        val record = runCatching { progressStore.find(hit.sourceId, hit.itemId) }.getOrNull()
            ?: runCatching { progressStore.findByTitle(card.title, card.kind) }.getOrNull()
        progress = record
        favorite = favorites.contains(hit.sourceId, hit.itemId)
        cursor = when {
            record != null && record.episodeIndex in 1..loaded.episodes.size -> record.episodeIndex - 1
            // 日期片单（综艺 / 每日更新）没有观看记录时落在最新一集：打开就是最近更新那条。
            else -> datedLanding(loaded.episodes)
                ?: cursor.coerceIn(0, (loaded.episodes.size - 1).coerceAtLeast(0))
        }
        loading = false
        switchNote = null
    }

    // 首次进入：所有来源并发解析，谁先给出可播集数就先用谁铺页面。
    // 候选按「续播源 → 实测延迟低 → 集数多」排序，2 个交互名额先给最可能用的源。
    // 整轮 16s 封顶；第一条能播的详情一到，其余请求立刻取消。
    var raceDone by remember(card.key) { mutableStateOf(false) }
    var raceTotal by remember(card.key) { mutableIntStateOf(0) }
    var raceFinished by remember(card.key) { mutableIntStateOf(0) }
    LaunchedEffect(card.key) {
        loading = true
        error = null
        // 资料卡没有可播源：不跑解析竞速，交给下面的「各源找片」。
        if (card.metaOnly) {
            loading = false
            raceDone = true
            return@LaunchedEffect
        }
        // 上次的多源列表：补进来源条，重开时不必再等一轮全站搜索。
        runCatching { sourcesStore.load(card.key) }.getOrNull()?.let { snapshot ->
            val enabled = runCatching { repo.sources() }.getOrNull().orEmpty()
                .mapTo(HashSet()) { it.id.ifBlank { it.baseURL } }
            val known = hits.map { it.sourceId }.toSet()
            val extra = snapshot.hits.filter { it.sourceId in enabled && it.sourceId !in known }
            if (extra.isNotEmpty()) hits = (hits + extra).distinctBy { it.sourceId }
        }
        val candidates = hits
        if (candidates.isEmpty()) {
            loading = false
            error = "没有可用的来源"
            raceDone = true
            return@LaunchedEffect
        }
        // 失败源一次算好，比较器里不再反复读偏好。
        val demoted = candidates.map { it.sourceId }.filter { repo.isSourceDemoted(it) }.toSet()
        // 延迟排序：详情实测 > 搜索实测 > 已存源站延迟 > 未知按中等。
        // 源管理里已经测出 5–6 秒的源必须排到最后，不能让它们先占交互名额。
        val latencyRank = candidates.associate { hit ->
            hit.sourceId to (
                repo.detailLatency(hit.sourceId)
                    ?: hit.latencyMs
                    ?: repo.sourceLatency(hit.sourceId)
                    ?: UNKNOWN_LATENCY_RANK
                )
        }
        val order = candidates.indices.sortedWith(
            compareByDescending<Int> { candidates[it].sourceId == progress?.sourceId }
                .thenBy { candidates[it].sourceId in demoted }
                .thenBy { latencyRank[candidates[it].sourceId] ?: UNKNOWN_LATENCY_RANK }
                .thenByDescending { candidates[it].episodeCount ?: 0 },
        )
        // 旧详情先铺：7 天内的快照直接当本次详情用，不再把所有源重抓一遍。
        // 集数交给后面的静默刷新（当前源 + 两条快源），用户看到的是「秒开 + 悄悄更新」。
        val stale = order.firstNotNullOfOrNull { index ->
            repo.staleDetailWithAge(candidates[index])?.let { index to it }
        }
        if (stale != null) {
            val hitIndex = stale.first
            val (snapshot, age) = stale.second
            applyDetail(candidates[hitIndex], hitIndex, snapshot)
            usedStale = true
            raceTotal = order.size
            raceFinished = order.size
            // 其它源只用卡片上已知的集数，不猜、也不标「解析中」。
            order.forEach { index ->
                val hit = candidates[index]
                if (hit.sourceId != loadedSourceId && (hit.episodeCount ?: 0) > 0) {
                    markProbe(hit.sourceId, SourceProbe.Ready)
                }
            }
            switchNote = "已显示${when {
                age >= 86_400_000L -> "${age / 86_400_000L} 天前的详情"
                age >= 3_600_000L -> "${age / 3_600_000L} 小时前的详情"
                else -> "上次的详情"
            }} · 正在后台更新集数"
            raceDone = true
            return@LaunchedEffect
        }
        raceTotal = order.size
        raceFinished = 0
        // 竞速开始：先把每条源的角标置成「解析中」，别让来源条上的旧集数误导判断。
        order.forEach { markProbe(candidates[it].sourceId, SourceProbe.Pending) }
        val only = candidates.singleOrNull()
        val onlyRank = only?.let { latencyRank[it.sourceId] } ?: 0L
        switchNote = when {
            // 只有一个来源且已知很慢：把等待原因说清楚，别只写「正在解析」。
            only != null && onlyRank >= 3_000 ->
                "「${only.sourceName}」实测约 ${onlyRank / 1000}s · 正在等它返回"
            else -> "正在并发解析 ${order.size} 个来源 · 先到先播"
        }
        var fallback: Pair<Int, CatalogDetail>? = null
        // 首条一到就先铺（不为资料让人干等），其余源继续跑完并把详情收在这里打分。
        val scored = mutableListOf<Triple<CinemaHit, CatalogDetail, Int>>()
        var shownScore = -1
        var autoShownId: String? = null
        withTimeoutOrNull(16_000) {
            coroutineScope {
                val jobs = order.map { index ->
                    async(Dispatchers.IO) {
                        // 单条源不再自己套 8s：repo 内部是拿到交互名额后才计时 10s，
                        // 外层再套一层会把「排队等名额」也算成超时，第 3 条起可能一次都没发出。
                        // 0 集先当可疑结果：repo 会清掉这条缓存、再要一次，仍为空才算「没片源」。
                        val loaded = try {
                            repo.detailWithRetry(candidates[index])
                        } catch (cancelled: CancellationException) {
                            throw cancelled
                        } catch (failed: Throwable) {
                            TvDiag.add(
                                "影院详情",
                                "${candidates[index].sourceName} · ${failed.message ?: "请求失败"}",
                            )
                            null
                        }
                        index to loaded
                    }
                }
                val pending = jobs.indices.toMutableList()
                while (pending.isNotEmpty()) {
                    val jobIndex = select<Int> {
                        pending.forEach { i -> jobs[i].onAwait { i } }
                    }
                    pending.remove(jobIndex)
                    val (hitIndex, loaded) = jobs[jobIndex].await()
                    raceFinished += 1
                    if (loaded == null) {
                        TvDiag.add("影院详情", "${candidates[hitIndex].sourceName} · 没取到详情")
                        markProbe(candidates[hitIndex].sourceId, SourceProbe.Failed)
                        if (detail == null) switchNote = "已解析 $raceFinished/$raceTotal · 继续等先到先播"
                        continue
                    }
                    val hit = candidates[hitIndex]
                    applyEpisodeCount(hit, loaded.episodes.size)
                    if (loaded.episodes.isEmpty()) {
                        markProbe(hit.sourceId, SourceProbe.Empty)
                        if (fallback == null) fallback = hitIndex to loaded
                        if (detail == null) switchNote = "已解析 $raceFinished/$raceTotal · 继续等有集数的源"
                        continue
                    }
                    val score = richness(loaded)
                    if (detail == null) {
                        applyDetail(hit, hitIndex, loaded)
                        autoShownId = hit.sourceId
                        shownScore = score
                        switchNote = null
                    } else if (hit.sourceId == loadedSourceId) {
                        // 同一条源的刷新：只更新集数，不动光标与播放意图。
                        if (playing == null) {
                            detail = loaded
                            cursor = cursor.coerceIn(0, loaded.episodes.lastIndex)
                        }
                        shownScore = score
                    } else {
                        // 不是当前显示的源：只回填集数，详情留到最后统一比资料。
                        scored += Triple(hit, loaded, score)
                    }
                }
                jobs.forEach { it.cancel() }
            }
        }
        // 分档切换：当前资料太薄、后面又有一条明显更全的，才自动换一次。
        // 用户已经手动换源、或已经在播，就一律不动 —— 不能把正在看的东西顶掉。
        if (playing == null && autoShownId != null && loadedSourceId == autoShownId &&
            // 光标已经挪到别的来源（用户正在对比）时也不动。
            sourceIndex == activeIndex
        ) {
            val currentScore = shownScore.takeIf { it >= 0 } ?: detail?.let { richness(it) } ?: 0
            val best = scored
                .filter { it.first.sourceId != loadedSourceId }
                .maxByOrNull { it.third }
            if (best != null && currentScore < RICH_ENOUGH && best.third >= currentScore + RICH_GAP) {
                val index = hits.indexOfFirst { it.sourceId == best.first.sourceId }
                if (index >= 0) {
                    val keepCursor = cursor
                    applyDetail(best.first, index, best.second)
                    // 换源保留原集号：applyDetail 会按观看记录重新定位。
                    cursor = keepCursor.coerceIn(0, best.second.episodes.lastIndex)
                    switchNote = "「${best.first.sourceName}」资料更全 · 已自动切过去"
                }
            }
        }
        // 全都没集数（或整轮超时）：至少把先回来的那条详情铺出来，让用户能换源而不是对着骨架等。
        if (detail == null) {
            fallback?.let { (hitIndex, loaded) -> applyDetail(candidates[hitIndex], hitIndex, loaded) }
        }
        if (detail == null) {
            loading = false
            pendingPlay = false
            error = "所有来源都没取到详情 · 按「重试解析」再来一次"
            switchNote = null
        }
        raceDone = true
    }

    // 用旧详情铺屏之后：只在后台刷「当前源 + 两条实测最快的源」的集数。
    // 走巡检闸门（1 并发），不占交互名额；集数变了原地换选集，页面不闪、不切源。
    LaunchedEffect(card.key, usedStale) {
        if (!usedStale || card.metaOnly) return@LaunchedEffect
        val activeId = hits.getOrNull(activeIndex)?.sourceId
        val targets = buildList {
            hits.getOrNull(activeIndex)?.let { add(it) }
            hits.filterNot { it.sourceId == activeId }
                .sortedBy { it.latencyMs ?: repo.sourceLatency(it.sourceId) ?: Long.MAX_VALUE }
                .take(2)
                .forEach { add(it) }
        }.distinctBy { it.sourceId }
        for (hit in targets) {
            val loaded = runCatching { repo.refreshDetail(hit) }.getOrNull() ?: continue
            if (loaded.episodes.isEmpty()) continue
            applyEpisodeCount(hit, loaded.episodes.size)
            // 当前显示的源：只换选集数据与集数，不动光标，也不打断正在播的那一集。
            if (hit.sourceId == loadedSourceId && playing == null) {
                detail = loaded
                cursor = cursor.coerceIn(0, loaded.episodes.lastIndex)
            }
        }
        // 刷新后的集数一并落盘：下次打开第一眼就是最新。
        runCatching { sourcesStore.save(card.key, hits) }
    }

    // 只有一个来源时再全站搜一次：别的站也许有同一部片、字段更全的条目。
    // 走 findCard（宽限窗口 + 轮转覆盖），不直接用 search：后者是 awaitAll，
    // 外层超时一取消会把已经命中的结果一起丢掉，正是「找到 1 个就不找了」的来源。
    LaunchedEffect(card.key, raceDone) {
        if (card.metaOnly || !raceDone) return@LaunchedEffect
        // 旧快照已经有完整的多源列表：这条再搜一次是纯浪费。
        if (usedStale) return@LaunchedEffect
        if (hits.size != 1) return@LaunchedEffect
        if (card.title.isBlank()) return@LaunchedEffect
        val found = runCatching {
            // 外层留 2 秒余量：findCard 自己会在 12 秒预算内带着已有命中返回。
            withTimeoutOrNull(14_000) { repo.findCard(card.title, card.kind, allowLoose = false) }
        }.getOrNull()
        val extra = found?.hits.orEmpty()
            .filter { hit -> hits.none { it.sourceId == hit.sourceId } }
        if (extra.isEmpty()) return@LaunchedEffect
        hits = (hits + extra).distinctBy { it.sourceId }
        // 合并只补选项：光标和已解析的那条源都保持在原位。
        val keep = hits.indexOfFirst { it.sourceId == loadedSourceId }
        if (keep >= 0) {
            sourceIndex = keep
            activeIndex = keep
        }
        switchNote = "全站又搜到 ${extra.size} 个来源 · 可按「换源」对比"
    }

    // 资料卡：一进页面就各源找片，不等用户再点一次。
    // 没找到就按 20s / 1min / 3min 退避自动再试；离开页面即取消，用户点「重试找源」则立刻重来。
    var resolvedEarly by remember(card.key) { mutableStateOf(false) }
    LaunchedEffect(card.key, sourceAttempt) {
        if (!card.metaOnly) return@LaunchedEffect
        val waits = longArrayOf(0L, 20_000L, 60_000L, 180_000L)
        for ((round, wait) in waits.withIndex()) {
            if (wait > 0) {
                awaitingRetry = true
                retryDeadline = System.currentTimeMillis() + wait
                delay(wait)
                retryDeadline = 0L
            }
            awaitingRetry = false
            findingSource = true
            findingSince = System.currentTimeMillis()
            scanNet = emptyMap()
            switchNote = null
            // 只认「同一部」：站内有《余生有你一世欢喜》这种加长标题时，
            // 不能拿它替换掉正在显示的《余生有你》资料页（那会把电影切成 1 集短剧）。
            val found = runCatching {
                repo.findCard(
                    card.title,
                    card.kind,
                    allowLoose = false,
                    onSource = { id, name, state ->
                        withContext(Dispatchers.Main.immediate) {
                            scanNet = scanNet + (id to FindSourceEntry(id, name, state))
                        }
                    },
                    // 第一个命中就换成可播卡：选集 / 播放立刻可用，不用等剩下的源把超时走完。
                    // 其余源继续在后台问，命中的会由「全站又搜到」那条 effect 并回来。
                    onFirstHit = { early ->
                        withContext(Dispatchers.Main.immediate) {
                            if (!resolvedEarly) {
                                resolvedEarly = true
                                switchNote = "已找到可播源 · 其余来源仍在后台补"
                                onResolved(early)
                            }
                        }
                    },
                )
            }.getOrNull()
            findingSource = false
            if (found != null) {
                if (!resolvedEarly) onResolved(found)
                return@LaunchedEffect
            }
            if (round == waits.lastIndex) {
                switchNote = "已问完全部来源 · 仍无可播源 · 可按「重试找源」再试"
            }
        }
    }

    // UI 兜底看门狗：repo 内部就算被底层 socket 卡住，界面也不能永远停在「正在找」。
    // 20 秒没结束就放掉按钮，用户可以直接再按一次（会取消这一轮）。
    LaunchedEffect(findingSource, findingSince) {
        if (!findingSource) return@LaunchedEffect
        delay(20_000)
        if (findingSource && System.currentTimeMillis() - findingSince >= 20_000) {
            findingSource = false
            switchNote = "找源超时 · 按「重试找源」再试"
        }
    }

    // 重试倒计时：找源结束后明确告诉用户「多少秒后自动再试」，而不是一直挂着“正在找”。
    LaunchedEffect(awaitingRetry, retryDeadline) {
        if (!awaitingRetry || retryDeadline <= 0L) {
            retryLeft = 0
            return@LaunchedEffect
        }
        while (true) {
            val left = ((retryDeadline - System.currentTimeMillis()).coerceAtLeast(0L) / 1_000L).toInt()
            retryLeft = left
            if (left <= 0) break
            delay(500)
        }
    }

    // 倒计时写在按钮右侧：电影资料卡没有右侧空态面板，sourceNote 在那里看不到。
    LaunchedEffect(awaitingRetry, retryLeft, scanNet) {
        if (!awaitingRetry) return@LaunchedEffect
        val entries = scanNet.values
        val asks = entries.count { it.state != FindSourceState.Skipped }
        val done = entries.count {
            it.state == FindSourceState.Hit || it.state == FindSourceState.Empty ||
                it.state == FindSourceState.Failed
        }
        switchNote = "${retryLeft}s 后自动再试 · 已问 $done/$asks · 按 OK 立即重试"
    }

    // 用户换源：只解析当前指的那条；失败 / 空集数就退回已渲染的源，
    // 不让页面停在骨架或空墙上，也把「正在解析」的按钮状态收掉。
    LaunchedEffect(activeIndex, raceDone, detailTick) {
        if (card.metaOnly) return@LaunchedEffect
        if (!raceDone) return@LaunchedEffect
        val hit = hits.getOrNull(activeIndex) ?: return@LaunchedEffect
        // 「重试解析」会 +1：同一条源也要真的重取一次，不能被「已经加载过」挡掉。
        val forced = detailTick != handledDetailTick
        if (!forced && hit.sourceId == loadedSourceId) return@LaunchedEffect
        handledDetailTick = detailTick
        loading = true
        error = null
        markProbe(hit.sourceId, SourceProbe.Pending)
        val keepCursor = cursor
        // 15s 预算包含排队等交互名额；repo 内部拿到名额后还有自己的 10s 网络超时。
        // 0 集会在 repo 里清缓存重取一次，仍为空才认作「这条源没片源」。
        val loaded = try {
            // 「重试解析」要真的重取：旧快照可能已经放了几天，不能被 20 分钟缓存挡回去。
            withTimeoutOrNull(15_000) { repo.detailWithRetry(hit, force = forced) }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (failed: Throwable) {
            TvDiag.add("影院详情", "换源 ${hit.sourceName} · ${failed.message ?: "请求失败"}")
            null
        }
        if (loaded == null) {
            TvDiag.add("影院详情", "换源 ${hit.sourceName} · 超时或空详情")
            markProbe(hit.sourceId, SourceProbe.Failed)
            loading = false
            pendingPlay = false
            val back = hits.indexOfFirst { it.sourceId == loadedSourceId }
            if (back >= 0 && back != activeIndex) {
                switchNote = "「${hit.sourceName}」解析超时，已切回原来源"
                sourceIndex = back
                activeIndex = back
            } else {
                error = "详情没取回来 · 按「重试解析」再来一次"
                switchNote = null
            }
            return@LaunchedEffect
        }
        applyEpisodeCount(hit, loaded.episodes.size)
        if (loaded.episodes.isEmpty()) {
            markProbe(hit.sourceId, SourceProbe.Empty)
            loading = false
            pendingPlay = false
            val back = hits.indexOfFirst { it.sourceId == loadedSourceId }
            if (back >= 0 && back != activeIndex) {
                switchNote = "「${hit.sourceName}」没有可播放的集数，已切回原来源"
                sourceIndex = back
                activeIndex = back
            } else {
                detail = loaded
                cursor = 0
                switchNote = "这条源有页面但没给播放地址"
            }
            return@LaunchedEffect
        }
        applyDetail(hit, activeIndex, loaded)
        // 换源保留原集号：applyDetail 会按观看记录定位，这里再覆盖回用户当前集。
        cursor = keepCursor.coerceIn(0, loaded.episodes.lastIndex)
    }

    val episodes = detail?.episodes.orEmpty()
    // 只解析到 1 集的剧集也要按剧集处理：片名里的「第 N 季 / S5」和 remark 里的「集」都算证据。
    val seasonMarker = Regex("""第\s*[0-9一二三四五六七八九十]+\s*季""").containsMatchIn(card.title) ||
        Regex("""(?i)(?:^|[^a-z])s\d{1,2}(?:[^a-z]|$)""").containsMatchIn(card.title)
    // 源站分类树已经标成剧集的，哪怕只解析到 1 集也按剧集处理：这条最可靠，
    // 否则《三体》这类条目会拿电影接口去搜资料，把同名电影的海报贴过来。
    val isSeries = card.kind == CinemaKind.Series || episodes.size > 1 || (tmdb?.isTV == true) ||
        (card.episodeCount ?: 0) > 1 || card.remark.contains("集") || seasonMarker ||
        // 站点只给了一条播放地址、但外部资料明确是多集：也要按剧集处理，
        // 否则用户点了很多次换源也看不到选集（短剧 / 单线路源最常见）。
        (detail?.totalEpisodes ?: 0) > 1 || (douban?.episodes ?: 0) > 1 || (extra?.episodes ?: 0) > 1
    // 类型是从源站分类树确认来的：补资料时不再「先试一种、没有就换另一种」，
    // 电影版和剧版同名时那一步会把两边资料串在一起。
    val kindKnown = card.kind != CinemaKind.Unknown

    // 追剧基线：进详情就把「这条源有多少集」记成已知，首页「追剧更新」据此算多出来的集数。
    // 只记剧集（电影没有集数可追），也不记只有资料的卡。
    val baselineHit = hits.getOrNull(activeIndex) ?: card.primary
    /// 「较上次打开新更了 N 集」：只有还停在上次那条源上才算，
    /// 换到一条集数本来就更多的源不算新更（否则每次换源都会假装有更新）。
    val newSince = if (
        lastSeen != null && lastSeen.seenCount > 0 &&
        (lastSeen.seenSourceId.isBlank() || lastSeen.seenSourceId == baselineHit.sourceId) &&
        episodes.size > lastSeen.seenCount
    ) {
        episodes.size - lastSeen.seenCount
    } else {
        0
    }
    LaunchedEffect(card.key, isSeries, episodes.size, activeIndex) {
        if (!isSeries || episodes.isEmpty() || card.metaOnly) return@LaunchedEffect
        withContext(Dispatchers.IO) {
            updateStore.note(
                key = card.key,
                title = card.title,
                cover = card.cover,
                sourceId = baselineHit.sourceId,
                sourceName = baselineHit.sourceName,
                itemId = baselineHit.itemId,
                remark = card.remark,
                count = episodes.size,
            )
        }
    }

    // TMDB / 豆瓣都只做后台补全：首屏详情不等它们，播放也不受影响。
    // 先给站点详情 1.2 秒，拿到集数线索后再判「剧 / 影」，避免拿电影接口搜剧。
    LaunchedEffect(card.key, isSeries, detail != null, refreshTick) {
        if (!hasTmdbKey) {
            // 没配 Key / 关了搜刮：直接收掉「加载中」骨架，一次请求都不发。
            tmdb = null
            tmdbChecked = true
            return@LaunchedEffect
        }
        if (tmdb != null && tmdb?.isTV == isSeries) {
            tmdbChecked = true
            return@LaunchedEffect
        }
        // 资料卡没有站内详情可等，直接开始补资料。
        if (detail == null && !card.metaOnly) delay(1_200)
        // 这是后台补全，最多等 10 秒；失败 / 没匹配由客户端自己落 10 分钟负缓存。
        val meta = runCatching {
            withTimeoutOrNull(10_000) {
                people.title(
                    card.title,
                    card.year,
                    isSeries,
                    episodeCount = episodes.size,
                    strictType = kindKnown,
                    // 「重新匹配」要真的再问一次：失败缓存不该拦着用户手动重试。
                    force = refreshTick > 0,
                )
            }
        }.getOrNull()
        if (meta != null) tmdb = meta
        tmdbChecked = true
    }

    // 豆瓣和 TMDB 并行：不等 TMDB 的年份，避免慢的那一路把评分也拖没。
    // 站点自带 `vod_douban_id` 时直接按 ID 取，跳过搜索，命中率最高。
    LaunchedEffect(card.key, isSeries, detail != null, detail?.doubanId, refreshTick) {
        if (!scrapeEnabled) {
            douban = null
            return@LaunchedEffect
        }
        if (detail == null && !card.metaOnly) delay(1_200)
        val siteId = detail?.doubanId?.takeIf { it.isNotBlank() }
        douban = runCatching {
            withTimeoutOrNull(10_000) {
                // 站点 ID 取不到（条目被合并 / 删除）时再退回按片名搜。
                siteId?.let { doubanApi.byId(it, isSeries, strictType = kindKnown) }
                    ?: doubanApi.match(
                        card.title,
                        card.year,
                        isSeries,
                        episodeCount = episodes.size,
                        strictType = kindKnown,
                    )
            }
        }.getOrNull() ?: douban
    }

    // 豆瓣剧照 + 演职员：两个接口并行，互相不拖。TMDB 有图时只用来补空位。
    LaunchedEffect(douban?.subjectId, isSeries, refreshTick) {
        val id = douban?.subjectId
        if (!scrapeEnabled || id.isNullOrBlank()) {
            doubanStills = emptyList()
            doubanCredits = emptyList()
            return@LaunchedEffect
        }
        if (doubanStills.isNotEmpty() && doubanCredits.isNotEmpty()) return@LaunchedEffect
        coroutineScope {
            val stillsJob = async {
                runCatching { withTimeoutOrNull(8_000) { doubanApi.stills(id, isSeries) } }.getOrNull().orEmpty()
            }
            val creditsJob = async {
                runCatching { withTimeoutOrNull(8_000) { doubanApi.credits(id, isSeries) } }.getOrNull().orEmpty()
            }
            doubanStills = stillsJob.await()
            doubanCredits = creditsJob.await()
        }
    }

    // 豆瓣热评：单独一路请求，不拖评分 / 剧照；拿不到「评论」分区就只显示评分与条数。
    LaunchedEffect(douban?.subjectId, refreshTick) {
        val id = douban?.subjectId
        if (!scrapeEnabled || id.isNullOrBlank()) {
            hotQuotes = emptyList()
            return@LaunchedEffect
        }
        hotQuotes = runCatching {
            withTimeoutOrNull(7_000) { doubanApi.hotQuotes(id, isSeries, 3) }
        }.getOrNull().orEmpty()
    }

    // 头图素材：TMDB / 源站横图优先，其次豆瓣剧照（豆瓣图要带 Referer，先落本地）。
    // 放在这里是因为「剧照墙」要做成可聚焦的一排，需要页面知道一共有几张。
    var doubanShotFiles by remember(doubanStills) { mutableStateOf<List<java.io.File>>(emptyList()) }
    LaunchedEffect(doubanStills) {
        doubanShotFiles = if (doubanStills.isEmpty()) {
            emptyList()
        } else {
            withContext(Dispatchers.IO) {
                doubanStills.take(6).mapNotNull { TvChartImage.cached(context, it.large) }
            }
        }
    }
    // 选集缩略图的现场：只在进页面时记一行，确认「封面 / 海报 / 豆瓣剧照」到底缺哪一环。
    LaunchedEffect(card.key, tmdb?.poster, card.cover, doubanStills.size) {
        TvDiag.add(
            "选集图",
            "cover=${card.cover.take(70)} poster=${(tmdb?.poster ?: "-").take(50)} 豆瓣剧照=${doubanStills.size}",
        )
    }
    val heroShots: List<Any> = remember(
        tmdb?.backdrops,
        tmdb?.backdrop,
        detail?.backdropURL,
        detail?.stills,
        doubanShotFiles,
    ) {
        // 图片来源规则：TMDB 有横图就以 TMDB 为准，不掺源站 / 豆瓣；
        // 不足 3 张（剧照墙要摆 3 张）才按「源站 → 豆瓣」补，补够 3 张为止。
        val fromTmdb = tmdb?.backdrops.orEmpty().filter { it.isNotBlank() }.ifEmpty {
            listOfNotNull(tmdb?.backdrop?.takeIf { it.isNotBlank() })
        }.take(6)
        val fromSite = buildList {
            detail?.backdropURL?.takeIf { it.isNotBlank() }?.let(::add)
            addAll(detail?.stills.orEmpty().filter { it.isNotBlank() })
        }.distinct().filterNot { it in fromTmdb }
        if (fromTmdb.isEmpty()) {
            (fromSite + doubanShotFiles).distinct().take(6)
        } else {
            val need = (3 - fromTmdb.size).coerceAtLeast(0)
            val fillSite = fromSite.take(need)
            val fillDouban = doubanShotFiles.take((need - fillSite.size).coerceAtLeast(0))
            (fromTmdb + fillSite + fillDouban).distinct().take(6)
        }
    }
    // 剧照墙焦点：zone 7，从操作条按「上」进入，左右翻图，OK 切头图。
    // 墙上只摆 3 张，光标也只在 0..2 之间走，不会停在看不见的第 4 张上。
    val wallLastIndex = minOf(heroShots.size, 3).coerceAtLeast(1) - 1
    var shotIndex by remember(card.key) { mutableIntStateOf(0) }
    var heroPick by remember(card.key) { mutableIntStateOf(0) }

    // 电影右栏：同系列优先，没有同系列再拉相似推荐。
    LaunchedEffect(tmdb?.tmdbId, tmdb?.collectionId, isSeries) {
        if (!hasTmdbKey || isSeries) {
            collection = emptyList()
            similar = emptyList()
            return@LaunchedEffect
        }
        val id = tmdb?.tmdbId ?: 0
        if (id <= 0) return@LaunchedEffect
        val collectionId = tmdb?.collectionId ?: 0
        collection = if (collectionId > 0) {
            runCatching { withTimeoutOrNull(9_000) { people.collection(collectionId) } }.getOrNull().orEmpty()
                .filter { it.title.trim() != card.title.trim() }
        } else {
            emptyList()
        }
        // 电影右栏只要「推荐」：同系列也算推荐的一部分，没有相似片时才拿系列兜底。
        similar = if (id > 0) {
            runCatching { withTimeoutOrNull(9_000) { people.similar(id, false) } }.getOrNull().orEmpty()
                .filter { it.title.trim() != card.title.trim() }
        } else {
            emptyList()
        }
        movieCursor = 0
    }

    // 豆瓣推荐：电影右栏在 TMDB 缺失时也能有内容（豆瓣「喜欢这部的人也喜欢」）。
    LaunchedEffect(douban?.subjectId, isSeries, refreshTick) {
        val id = douban?.subjectId
        if (isSeries || !scrapeEnabled || id.isNullOrBlank() || doubanRecs.isNotEmpty()) {
            if (isSeries) doubanRecs = emptyList()
            return@LaunchedEffect
        }
        doubanRecs = runCatching {
            withTimeoutOrNull(8_000) { doubanApi.recommendations(id, false) }
        }.getOrNull().orEmpty().filter { it.title.trim() != card.title.trim() }
        if (doubanRecs.isNotEmpty()) movieCursor = 0
    }

    val seasons = remember(episodes, isSeries) { if (isSeries) seasonBlocks(episodes) else emptyList() }
    val visible = if (seasons.isEmpty()) {
        episodes.indices.toList()
    } else {
        seasons.getOrNull(seasonIndex)?.indices.orEmpty()
    }
    val pages = visible.chunked(TAB_SIZE)
    // 综艺 / 纪录片这类按日期更新的片单：分页 tab 换成「年份」，最近的年份排最前。
    // 单季之外（多季）不掺年份，免得两种 tab 混在一起。
    val yearChips = remember(visible, episodes, seasons) {
        if (seasons.isEmpty()) yearBlocks(visible, episodes) else null
    }
    val pageIndex = pages.indexOfFirst { cursor in it }.coerceAtLeast(0)
    val pageItems = pages.getOrNull(pageIndex).orEmpty()
    // 集数很少时不要留 5 格的空位：3 集就 3 列，卡片自然变大；1–2 集也按 3 列封顶，
// 避免单片被拉成一整块巨幅缩略图。
    val gridColumns = when {
        pageItems.isEmpty() -> GRID_COLUMNS
        pageItems.size >= GRID_COLUMNS -> GRID_COLUMNS
        pageItems.size == 4 -> 4
        else -> 3
    }

    // 单集资料：按当前季拉一次 TMDB，切季自动重拉。
    val seasonNumber = seasons.getOrNull(seasonIndex)?.number ?: tmdb?.defaultSeason ?: 1
    LaunchedEffect(tmdb?.tmdbId, seasonNumber, isSeries) {
        val id = tmdb?.tmdbId ?: 0
        if (id <= 0 || !isSeries) return@LaunchedEffect
        episodeInfo = runCatching {
            withTimeoutOrNull(9_000) { people.episodes(id, seasonNumber) }
        }.getOrNull().orEmpty()
    }

    // 补充源：只在 TMDB 没给出分集资料时启动，按类型只调一个。
    LaunchedEffect(
        card.key,
        tmdb?.tmdbId,
        douban?.subjectId,
        isSeries,
        episodes.size,
        episodeInfo.isEmpty(),
        detail != null,
        refreshTick,
    ) {
        // 不再要求「已解析出多集」：短剧常常只有一条线路源，卡这个门槛会让补充源永不启动。
        if (!scrapeEnabled || !isSeries) return@LaunchedEffect
        if (extra != null || episodeInfo.isNotEmpty() || detail == null) return@LaunchedEffect
        val aliases = buildList {
            addAll(douban?.aka.orEmpty())
            tmdb?.originalTitle?.takeIf { it.isNotBlank() }?.let(::add)
        }.distinct().take(4)
        extra = supplement.resolve(
            card = card,
            episodes = episodes.size,
            facts = detail?.facts.orEmpty(),
            aliases = aliases,
            originalLanguage = tmdb?.originalLanguage.orEmpty(),
            hasTmdbEpisodeTitles = episodeInfo.isNotEmpty(),
        )
    }

    /// 单集资料：TMDB 优先，其次补充源（B 站 / 爱奇艺 / TVmaze）。
    fun episodeInfoAt(index: Int): TvTmdbPeople.EpisodeInfo? {
        val block = seasons.getOrNull(seasonIndex)
        val position = if (block != null) block.indices.indexOf(index) else index
        if (position < 0) return null
        episodeInfo[position + 1]?.let { return it }
        val number = position + 1
        val title = extra?.episodeTitles?.get(number).orEmpty()
        val still = extra?.episodeStills?.get(number)
        if (title.isBlank() && still == null) return null
        return TvTmdbPeople.EpisodeInfo(name = title, overview = "", still = still)
    }

    // 豆瓣剧照没有「第几集」的概念：剧照够就按序一一对应；
    // 只够一半时按序循环（每张最多用 2 次）；连一半都不到就不硬凑，交给封面兜底。
    fun doubanStillAt(index: Int): String? {
        if (doubanStills.isEmpty()) return null
        if (episodes.size <= doubanStills.size) return doubanStills.getOrNull(index)?.normal
        if (episodes.size > doubanStills.size * 2) return null
        return doubanStills[index % doubanStills.size].normal
    }

    fun moveCursor(delta: Int) {
        if (visible.isEmpty()) return
        val position = visible.indexOf(cursor).coerceAtLeast(0)
        cursor = visible[(position + delta).coerceIn(0, visible.lastIndex)]
    }

    fun moveRow(delta: Int) {
        if (visible.isEmpty()) return
        val position = visible.indexOf(cursor).coerceAtLeast(0)
        cursor = visible[(position + delta * gridColumns).coerceIn(0, visible.lastIndex)]
    }

    fun switchSource(step: Int) {
        if (hits.size <= 1) {
            switchNote = "只有一个来源"
            return
        }
        val next = ((activeIndex + step) % hits.size + hits.size) % hits.size
        if (next == activeIndex) return
        sourceIndex = next
        activeIndex = next
        switchNote = "正在切换到 ${hits[next].sourceName}…"
    }

    fun playCurrent() {
        // 正在解析（首次进入或换源）：先排好意图，别拿上一条源的旧集数起播。
        if (loading) {
            pendingPlay = true
            return
        }
        val episode = episodes.getOrNull(cursor)
        if (episode != null) {
            pendingPlay = false
            startEpisode(hits.getOrNull(activeIndex), episode, cursor + 1)
            return
        }
        // 详情已经确认没有集数：不再空等，直接提示换源。
        if (detail != null) {
            switchNote = "这个来源没有可播放的集数，换个来源试试"
            return
        }
        // 秒播：详情还在路上，先记下意图；第一条能播的源回来就自动开播。
        pendingPlay = true
    }

    // 演员：主演按 TMDB → 源站 → 豆瓣 逐级降级；导演 / 编剧也用 TMDB crew 优先（带职务）。
    val cast = remember(detail, tmdb, douban, doubanCredits) {
        val siteFacts = detail?.facts.orEmpty()
        // 豆瓣 credits 带职务与头像：源站只给了 5 个人时，用它把名单补齐。
        val leads = tmdb?.cast.orEmpty().take(8)
            .map { CastMember(it.name, "主演") }
            .ifEmpty { castOf(siteFacts.filter { it.label == "主演" || it.label == "演员" }).take(8) }
            .ifEmpty { doubanCredits.filter { it.role == "演员" }.take(8).map { CastMember(it.name, "主演") } }
            .ifEmpty { douban?.actors.orEmpty().take(8).map { CastMember(it, "主演") } }
        val crew = tmdb?.crew.orEmpty().take(4).map { CastMember(it.name, it.role) }
            .ifEmpty { castOf(siteFacts.filter { it.label == "导演" || it.label == "编剧" }, limit = 4) }
            .ifEmpty {
                doubanCredits.filter { it.role == "导演" || it.role == "编剧" }
                    .take(4).map { CastMember(it.name, it.role) }
            }
        (leads + crew).distinctBy { it.name }.take(14)
    }
    // 豆瓣人物 id：人物页拿到它就能直接列作品，不用再按姓名去搜（同名的太多了）。
    val celebrityIds = remember(doubanCredits) {
        doubanCredits.filter { it.id.isNotBlank() }.associate { it.name to it.id }
    }
    // 头像：TMDB credits 自带 profile_path（同一次请求就回来了）→ 豆瓣 credits（一次请求）→ 首字圆片。
    // 以前这里给每个演员再发一次 search/person，最多 10 个并发、中文名命中率还低，纯属浪费。
    LaunchedEffect(cast, tmdb?.cast, doubanCredits) {
        if (cast.isEmpty()) {
            photos = emptyMap()
            return@LaunchedEffect
        }
        val fromTmdb = tmdb?.cast.orEmpty()
            .mapNotNull { credit ->
                credit.profile?.takeIf { it.isNotBlank() }?.let { credit.name to it }
            }
            .toMap()
        val fromDouban = doubanCredits.filter { it.avatar.isNotBlank() }.associate { it.name to it.avatar }
        photos = cast.mapNotNull { member ->
            val url = fromTmdb[member.name] ?: fromDouban[member.name]
            if (url.isNullOrBlank()) null else member.name to url
        }.toMap()
    }
    if (castIndex > cast.lastIndex) castIndex = cast.lastIndex.coerceAtLeast(0)

    // 左栏兜底推荐：没有演职员资料（自制短剧 / 冷门条目）时，用已缓存的片单填「同站热播」。
    // 零外部请求，纯本地计算，避免左栏一整块空白。电影右栏的最后一级兜底也用它。
    var localPicks by remember(card.key) { mutableStateOf<List<CinemaCard>>(emptyList()) }
    LaunchedEffect(card.key) {
        if (localPicks.isNotEmpty()) return@LaunchedEffect
        localPicks = withContext(Dispatchers.IO) {
            runCatching {
                val home = repo.cachedHome() ?: return@runCatching emptyList()
                val pool = (home.rails.flatMap { it.cards } + home.hero)
                    .filter { it.key != card.key }
                val sameType = pool.filter { it.typeName.isNotBlank() && it.typeName == card.typeName }
                val sameSource = pool.filter { candidate ->
                    candidate.hits.any { it.sourceId == card.primary.sourceId }
                }
                (sameType + sameSource + pool).distinctBy { it.key }.take(10)
            }.getOrDefault(emptyList())
        }
    }
    // 演职员和同站热播各占一条固定轨道（zone 3 / 4），互不顶替：
    // 演职员资料还没回来时那条只画骨架，下面那条一直用本地缓存顶着。
    if (pickIndex > localPicks.lastIndex) pickIndex = localPicks.lastIndex.coerceAtLeast(0)
    val castSettled = detail != null && tmdbChecked
    // 演职员那条轨道什么时候存在：还在等资料（画骨架）或者已经有真人。
    val castRailActive = !castSettled || cast.isNotEmpty()

    // 右栏推荐顺序：TMDB 相似 → TMDB 同系列 → 豆瓣推荐 → 站内同类型。
    // 一路都没有才会显示空态，所以没配 TMDB Key 时右栏也不会是一句「暂无推荐」。
    val works = similar.ifEmpty { collection }.ifEmpty { doubanRecs }.ifEmpty {
        localPicks.map {
            TvTmdbPeople.Work(
                title = it.title,
                year = it.year,
                poster = it.cover.takeIf { cover -> cover.isNotBlank() },
                kind = "movie",
                rating = it.shownRating,
            )
        }
    }
    val worksSource = when {
        similar.isNotEmpty() -> "TMDB 相似"
        collection.isNotEmpty() -> "TMDB 同系列"
        doubanRecs.isNotEmpty() -> "豆瓣推荐"
        works.isNotEmpty() -> "站内同类型"
        else -> ""
    }
    if (movieCursor > works.lastIndex) movieCursor = works.lastIndex.coerceAtLeast(0)

    // 打开详情后，把这部片会用到的图一次性落盘：头图 / 剧照 / 人物头像 / 全部分集图 / 推荐海报。
    // 只预取「这一部」的图，首页栏目图在滑到时装；预取走低优先级，不抢当前可见图的带宽。
    LaunchedEffect(
        card.key,
        photos,
        episodeInfo,
        extra,
        tmdb?.backdrops,
        tmdb?.poster,
        detail?.stills,
        detail?.backdropURL,
        card.cover,
        doubanStills,
        works,
        playing != null,
    ) {
        if (playing != null) return@LaunchedEffect
        delay(1_500)
        val urls = buildList {
            heroShots.forEach { shot -> if (shot is String && shot.isNotBlank()) add(shot) }
            tmdb?.backdrops.orEmpty().filter { it.isNotBlank() }.let(::addAll)
            tmdb?.backdrop?.takeIf { it.isNotBlank() }?.let(::add)
            tmdb?.poster?.takeIf { it.isNotBlank() }?.let(::add)
            detail?.backdropURL?.takeIf { it.isNotBlank() }?.let(::add)
            detail?.stills.orEmpty().filter { it.isNotBlank() }.let(::addAll)
            card.cover.takeIf { it.isNotBlank() }?.let(::add)
            photos.values.filterNotNull().filter { it.isNotBlank() }.let(::addAll)
            doubanStills.forEach { photo ->
                photo.large.takeIf { it.isNotBlank() }?.let(::add)
                photo.normal.takeIf { it.isNotBlank() }?.let(::add)
            }
            extra?.episodeStills?.values.orEmpty().filter { it.isNotBlank() }.let(::addAll)
            episodeInfo.values.forEach { info -> info.still?.takeIf { it.isNotBlank() }?.let(::add) }
            works.forEach { work -> work.poster?.takeIf { it.isNotBlank() }?.let(::add) }
        }
        ai.luma.android.tv.cinema.TvImageStore.prefetch(context, urls)
    }

    val playLabel = when {
        pendingPlay && episodes.isEmpty() -> "正在解析 · 马上播放"
        progress != null && progress!!.episodeIndex > 0 ->
            if (isSeries && episodes.size > 1) "继续播放 · 第${episodeNo(progress!!.episodeIndex)}集" else "继续播放"
        episodes.isNotEmpty() && isSeries && episodes.size > 1 -> "播放 · 第${episodeNo(cursor + 1)}集"
        episodes.isNotEmpty() -> "立即播放"
        else -> "立即播放"
    }

    // 资料卡没有可播源：把找源进度说清楚，按钮直接重试。
    // 计数直接读扫描带：repo 的回调是按「真的开始问 / 问完」报的，比外层进度准。
    val scanEntries = scanNet.values.toList()
    val scanCompleted = scanEntries.count {
        it.state == FindSourceState.Hit || it.state == FindSourceState.Empty ||
            it.state == FindSourceState.Failed
    }
    val scanTotal = scanEntries.size
    // 不支持搜索的源不算「该问没问」，分母要把它们扣掉。
    val scanAsks = (scanTotal - scanEntries.count { it.state == FindSourceState.Skipped }).coerceAtLeast(0)
    val sourceNote = when {
        findingSource -> if (scanAsks > 0) {
            "正在各源里找这部片 · 已问 $scanCompleted/$scanAsks"
        } else {
            "正在读取源…"
        }
        awaitingRetry -> buildString {
            append(
                if (scanAsks > 0 && scanCompleted >= scanAsks) {
                    "已问完全部 $scanAsks 个源 · 均无可播源"
                } else if (scanAsks > 0) {
                    "本轮已问 $scanCompleted/$scanAsks 个源 · 未找到可播源"
                } else {
                    "暂时没找到可播源"
                },
            )
            append(if (retryLeft > 0) " · ${retryLeft}s 后自动再试" else " · 稍后自动再试")
            append(" · 按 OK 立即重试")
        }
        scanAsks > 0 && scanCompleted >= scanAsks ->
            "已问完全部 $scanAsks 个源 · 仍无可播源 · 按「重试找源」再试"
        scanAsks > 0 -> "本轮已问 $scanCompleted/$scanAsks 个源 · 仍无可播源 · 按「重试找源」再试"
        else -> "站内暂时没有可播源 · 先收藏 / 预约，稍后再点「重试找源」"
    }

    // 详情已经回来但一条可播集数都没有（或所有源都没取到详情）：主按钮、空态标题与原因说明都要换一套。
    // 0 集 ≠ 请求失败：前者是站点没给片源，后者还能重试，混在一起用户只会反复换源。
    val emptySource = !card.metaOnly && !loading && episodes.isEmpty() &&
        (detail != null || probes.values.any { it == SourceProbe.Failed })
    val emptyProbe = when {
        probes.values.any { it == SourceProbe.Empty } -> SourceProbe.Empty
        probes.values.any { it == SourceProbe.Failed } -> SourceProbe.Failed
        else -> probes[hits.getOrNull(activeIndex)?.sourceId]
    }
    val emptyTitle = when {
        card.metaOnly -> "站内暂时没有可播源"
        emptyProbe == SourceProbe.Empty -> "这条源还没上片"
        emptyProbe == SourceProbe.Failed -> "详情没取回来"
        else -> "这个源没有可播放的集数"
    }
    val emptyNote = when (emptyProbe) {
        SourceProbe.Empty -> "站点有这个条目，但播放列表是空的（多是还没上片）· 按「去其它源找」看看别的站有没有"
        SourceProbe.Failed -> "源站超时或被拦，没拿到详情 · 按「重试解析」再来一次"
        else -> null
    }

    val actions = buildList {
        if (card.metaOnly) {
            add(
                DetailAction(if (findingSource) "正在各源找…" else "重试找源", "⟳", primary = true) {
                    // 正在找的时候再按会改变 effect 的 key，把这一轮直接取消重来——
                    // 用户越急着连点，越是从第一个源重新开始，永远跑不完一轮。
                    if (!findingSource) {
                        zone = 0
                        buttonIndex = 0
                        sourceAttempt += 1
                    }
                },
            )
        } else if (emptySource) {
            // 详情拿到了但没有任何可播集数：主按钮换成跨源找片，
            // 而不是让用户对着「立即播放」反复按、只得到一句「换个来源试试」。
            add(DetailAction("去其它源找", "↗", primary = true) {
                zone = 0
                buttonIndex = 0
                onOpenTitle(card.title, card.year, card.kind)
            })
        } else {
            add(DetailAction(playLabel, "▶", primary = true) { zone = 0; buttonIndex = 0; playCurrent() })
        }
        // 预告片统一用豆瓣直链：TMDB 只给 YouTube key，国内电视打不开。
        // 豆瓣返回多支时按「预告 / 花絮」分组：多支就开一个小面板挑，一支直接播。
        val trailerItems = buildList {
            val all = douban?.trailers.orEmpty()
            val mains = all.filter { !it.isFeaturette }
            val extras = all.filter { it.isFeaturette }
            if (mains.isNotEmpty()) add(Triple(if (mains.size > 1) "预告 ${mains.size}" else "预告片", "▷", mains))
            if (extras.isNotEmpty()) add(Triple(if (extras.size > 1) "花絮 ${extras.size}" else "花絮", "▷", extras))
            if (isEmpty()) {
                douban?.trailer?.takeIf { it.startsWith("http") }?.let {
                    add(Triple("预告片", "▷", listOf(TvDouban.Trailer("预告片", it))))
                }
            }
        }
        trailerItems.forEach { (label, icon, list) ->
            add(
                DetailAction(label, icon) {
                    if (list.size == 1) trailerUrl = list.first().url else trailerList = list
                },
            )
        }
        add(DetailAction(if (favorite) "已收藏" else "收藏", if (favorite) "✓" else "♡") { toggleFavorite() })
        if (card.metaOnly) {
            add(DetailAction(if (reserved) "已预约" else "预约", if (reserved) "✓" else "◷") { toggleReserve() })
        }
        if (!card.metaOnly && isSeries && episodes.size > 1) {
            add(DetailAction("跳集", "⌨") { jumpOpen = true; jumpBuffer = "" })
        }
        if (!card.metaOnly) {
            add(DetailAction("换源", "⇄") { switchSource(1) })
        }
        // 当前这条源「有页面没片源」或「详情没取回来」：给一次只重取它的机会，不必退出重进。
        if (!card.metaOnly && !loading &&
            (emptySource || probes[hits.getOrNull(activeIndex)?.sourceId] == SourceProbe.Failed)
        ) {
            add(DetailAction("重试解析", "⟳") {
                detailTick += 1
                switchNote = "正在重新解析这条来源"
            })
        }
        // 资料不全时才给「重新匹配」：清掉这部片的外部资料缓存，真的重新抓一轮。
        if (scrapeEnabled && (tmdb == null || douban == null)) {
            add(DetailAction("重新匹配", "⟳") {
                runCatching { people.clearMatch(card.title) }
                runCatching { doubanApi.clearMatch(card.title) }
                // 按 id 存的字段缓存也要作废，否则按了按钮还是读到 7 天前那份，页面毫无变化。
                tmdb?.tmdbId?.takeIf { it > 0 }?.let { runCatching { people.clearSeasonCache(it) } }
                douban?.subjectId?.takeIf { it.isNotBlank() }?.let {
                    runCatching { doubanApi.clearSubjectCache(it) }
                }
                runCatching { supplement.clearMisses() }
                tmdb = null
                tmdbChecked = false
                douban = null
                doubanRecs = emptyList()
                doubanStills = emptyList()
                doubanCredits = emptyList()
                extra = null
                refreshTick += 1
                switchNote = "正在重新匹配资料"
            })
        }
    }
    val safeButton = buttonIndex.coerceIn(0, actions.lastIndex.coerceAtLeast(0))

    val chips = buildList {
        if (isSeries) {
            seasons.forEachIndexed { index, season ->
                add(
                    ChipData("第 ${season.number} 季", index == seasonIndex) {
                        seasonIndex = index
                        cursor = season.indices.firstOrNull() ?: 0
                    },
                )
            }
            if (yearChips != null) {
                // 日期片单：按年份分 tab，最近的年份在最前面，点一下落到那年最新一集。
                yearChips.forEach { (year, indices) ->
                    add(ChipData(year.toString(), cursor in indices) { cursor = indices.last() })
                }
            } else {
                pages.forEachIndexed { index, page ->
                    if (pages.size > 1) add(
                        ChipData("${page.first() + 1}–${page.last() + 1}", index == pageIndex) {
                            cursor = page.first()
                        },
                    )
                }
            }
            if (episodes.size > 1) add(ChipData("跳集", false) { jumpOpen = true; jumpBuffer = "" })
        }
    }
    val currentChip = when {
        seasons.isNotEmpty() -> seasonIndex.coerceIn(0, seasons.lastIndex)
        yearChips != null -> yearChips.indexOfFirst { cursor in it.second }.coerceAtLeast(0)
        else -> pages.indexOfFirst { cursor in it }.coerceAtLeast(0)
    }
    if (chipIndex > chips.lastIndex) chipIndex = chips.lastIndex.coerceAtLeast(0)

    // 秒播：第一条能播的详情一回来就开始播（优先上次看到的那一集）。
    // key 带上 detail：换到另一条源时集数可能恰好相同，只用 size 会漏触发。
    LaunchedEffect(detail, loadedSourceId, pendingPlay) {
        if (!pendingPlay) return@LaunchedEffect
        val playable = detail?.episodes.orEmpty()
        if (playable.isEmpty()) return@LaunchedEffect
        pendingPlay = false
        val target = ((progress?.episodeIndex ?: (cursor + 1)) - 1).coerceIn(0, playable.lastIndex)
        cursor = target
        startEpisode(hits.getOrNull(activeIndex), playable.getOrNull(target), target + 1)
    }

    // 详情一到就预热续播集的播放地址：按下播放少一次请求。
    // 等竞速结束再预热，避免拿旧缓存里的过期集地址；失败/取消都不影响正式播放。
    LaunchedEffect(detail, loadedSourceId, raceDone) {
        if (!raceDone) return@LaunchedEffect
        val current = detail ?: return@LaunchedEffect
        if (current.episodes.isEmpty()) return@LaunchedEffect
        val hit = hits.getOrNull(activeIndex) ?: return@LaunchedEffect
        val target = ((progress?.episodeIndex ?: 1) - 1).coerceIn(0, current.episodes.lastIndex)
        val episode = current.episodes.getOrNull(target) ?: return@LaunchedEffect
        repo.prefetchStream(hit, episode)
    }

    LaunchedEffect(playing, jumpOpen, refocusSignal) {
        // 补抢焦点：首帧挂载、详情换入、播放器退出这几个时机都可能还落在顶栏上；
        // 详情页上关掉「我的」也一样（顶栏藏在下面，没有入口可还）。
        repeat(10) { attempt ->
            kotlinx.coroutines.delay(if (attempt == 0) 80L else 150L)
            if (rootFocused) return@LaunchedEffect
            runCatching { rootFocus.requestFocus() }
        }
    }
    LaunchedEffect(cursor, pageItems) {
        val row = pageItems.indexOf(cursor).coerceAtLeast(0) / gridColumns
        runCatching { gridState.animateScrollToItem(row) }
    }
    LaunchedEffect(movieCursor) { runCatching { workState.animateScrollToItem(movieCursor) } }

    BackHandler {
        when {
            trailerList.isNotEmpty() -> trailerList = emptyList()
            jumpOpen -> jumpOpen = false
            else -> onBack()
        }
    }

    if (trailerUrl != null) {
        // 返回键只收预告片，不退出详情页。
        BackHandler { trailerUrl = null }
        TvPlayerSurface(
            url = trailerUrl!!,
            headers = mapOf(
                "Referer" to "https://movie.douban.com/",
                "User-Agent" to "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) " +
                    "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
            ),
            isLive = false,
            title = "${card.title} · 预告片",
            subtitle = "豆瓣预告片",
            onBack = { trailerUrl = null },
            onFatalFailure = {
                trailerUrl = null
                switchNote = "预告片播放失败，可能已过期"
            },
        )
        return
    }

    if (playing != null) {
        val request = playing!!
        CinemaPlayer(
            request = request,
            card = card,
            detail = detail,
            hits = hits,
            repo = repo,
            prefs = prefs,
            progressStore = progressStore,
            favorites = favorites,
            onChanged = onChanged,
            // 播放层里换了源：详情页跟着切，退出播放后选集 / 来源条 / 续播记录都对齐。
            onSourceSwitched = { hit, count ->
                val index = hits.indexOfFirst { it.sourceId == hit.sourceId }
                if (index >= 0) {
                    applyEpisodeCount(hit, count)
                    sourceIndex = index
                    activeIndex = index
                }
            },
            onBack = {
                playing = null
                // 资料卡的 primary 是虚拟源（itemId 为空），按源查必然落空，直接按片名取。
                progress = if (card.metaOnly) {
                    progressStore.findByTitle(card.title, card.kind)
                } else {
                    progressStore.find(card.primary.sourceId, card.primary.itemId)
                        ?: progressStore.findByTitle(card.title, card.kind)
                }
                favorite = favorites.contains(
                    hits.getOrNull(activeIndex)?.sourceId ?: card.primary.sourceId,
                    hits.getOrNull(activeIndex)?.itemId ?: card.primary.itemId,
                )
            },
        )
        return
    }

    // 浅色下详情页用一层极浅灰做底，白色卡片才「浮」得起来；深色仍是暗房底。
    val pageBg = if (palette.dark) palette.bg else Color(0xFFF4F5F7)
    BoxWithConstraints(Modifier.fillMaxSize().background(pageBg)) {
        // 屏幕像素 → 设计单位：按高度对齐 720 设计稿，宽度跟随实际屏幕。
        // 之前取宽高较小值再居中，宽屏电视上左右会留黑边；现在整页铺满。
        val scale = (constraints.maxHeight / DESIGN_HEIGHT).coerceIn(0.5f, 4f)
        val shimmer = rememberInfiniteTransition(label = "skeleton").animateFloat(
            initialValue = -1f,
            targetValue = 2f,
            animationSpec = infiniteRepeatable(
                animation = tween(durationMillis = 2200, easing = LinearEasing),
                repeatMode = RepeatMode.Restart,
            ),
            label = "shimmer",
        )
        CompositionLocalProvider(
            LocalDensity provides Density(scale, tvFontScale),
            LocalShimmerPhase provides shimmer,
        ) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Box(
                    Modifier
                        .fillMaxSize()
                        .focusRequester(rootFocus)
                        .onFocusChanged { rootFocused = it.hasFocus }
                        .focusable()
                        .onPreviewKeyEvent { event ->
                            if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                            if (event.key == Key.Back) {
                                if (jumpOpen) {
                                    jumpOpen = false
                                    jumpBuffer = ""
                                } else {
                                    onBack()
                                }
                                return@onPreviewKeyEvent true
                            }
                            if (jumpOpen) {
                                val digit = digitOf(event.key)
                                return@onPreviewKeyEvent when {
                                    digit != null -> {
                                        jumpBuffer = (jumpBuffer + digit).take(4)
                                        true
                                    }
                                    event.key == Key.Backspace || event.key == Key.Delete -> {
                                        jumpBuffer = jumpBuffer.dropLast(1)
                                        true
                                    }
                                    event.key == Key.DirectionCenter || event.key == Key.Enter -> {
                                        val target = jumpBuffer.toIntOrNull()
                                        if (target != null && target in 1..episodes.size) {
                                            cursor = target - 1
                                            startEpisode(hits.getOrNull(activeIndex), episodes[target - 1], target)
                                        }
                                        jumpOpen = false
                                        jumpBuffer = ""
                                        true
                                    }
                                    else -> false
                                }
                            }
                            when (event.key) {
                                Key.DirectionUp -> {
                                    when (zone) {
                                        // 按钮行上方是简介（可展开时），再往上是剧照墙。
                                        0 -> if (heroShots.size > 1) {
                                            zone = 7
                                            shotIndex = heroPick.coerceIn(0, wallLastIndex)
                                        }
                                        1 -> zone = 0
                                        2 -> when {
                                            isSeries && visible.indexOf(cursor) >= gridColumns -> moveRow(-1)
                                            isSeries && chips.isNotEmpty() -> {
                                                zone = 5
                                                chipIndex = currentChip
                                            }
                                            !isSeries && chips.isNotEmpty() -> {
                                                zone = 5
                                                chipIndex = currentChip
                                            }
                                            else -> zone = 1
                                        }
                                        3 -> zone = 0
                                        4 -> zone = if (castRailActive) 3 else 0
                                        5 -> zone = 1
                                        6 -> zone = 0
                                        7 -> zone = 0
                                    }
                                    true
                                }
                                Key.DirectionDown -> {
                                    when (zone) {
                                        0 -> zone = if (hits.isEmpty()) 2 else 1
                                        1 -> {
                                            activeIndex = sourceIndex
                                            zone = 2
                                        }
                                        2 -> if (isSeries) moveRow(1)
                                        3 -> zone = if (localPicks.isNotEmpty()) 4 else 1
                                        4 -> zone = 2
                                        5 -> zone = 2
                                        6 -> zone = 0
                                        7 -> zone = 0
                                    }
                                    true
                                }
                                Key.DirectionLeft -> {
                                    when (zone) {
                                        0 -> if (safeButton == 0) zone = 6 else buttonIndex = (safeButton - 1).coerceAtLeast(0)
                                        1 -> if (sourceIndex > 0) {
                                            sourceIndex -= 1
                                        } else {
                                            zone = when {
                                                castRailActive -> 3
                                                localPicks.isNotEmpty() -> 4
                                                else -> 1
                                            }
                                        }
                                        2 -> if (!isSeries) {
                                            if (movieCursor > 0) movieCursor -= 1 else zone = when {
                                                castRailActive -> 3
                                                localPicks.isNotEmpty() -> 4
                                                else -> 1
                                            }
                                        } else {
                                            val position = visible.indexOf(cursor).coerceAtLeast(0)
                                            if (position % gridColumns == 0) {
                                                zone = when {
                                                    castRailActive -> 3
                                                    localPicks.isNotEmpty() -> 4
                                                    else -> 1
                                                }
                                            } else {
                                                moveCursor(-1)
                                            }
                                        }
                                        3 -> castIndex = (castIndex - 1).coerceAtLeast(0)
                                        4 -> pickIndex = (pickIndex - 1).coerceAtLeast(0)
                                        5 -> chipIndex = (chipIndex - 1).coerceAtLeast(0)
                                        6 -> zone = 0
                                        7 -> shotIndex = (shotIndex - 1).coerceAtLeast(0)
                                    }
                                    true
                                }
                                Key.DirectionRight -> {
                                    when (zone) {
                                        0 -> buttonIndex = (safeButton + 1).coerceAtMost(actions.lastIndex)
                                        1 -> sourceIndex = (sourceIndex + 1).coerceAtMost(hits.lastIndex.coerceAtLeast(0))
                                        2 -> if (!isSeries) {
                                            movieCursor = (movieCursor + 1).coerceAtMost(works.lastIndex.coerceAtLeast(0))
                                        } else {
                                            moveCursor(1)
                                        }
                                        3 -> if (castIndex < cast.lastIndex) castIndex += 1 else zone = 2
                                        4 -> if (pickIndex < localPicks.lastIndex) pickIndex += 1 else zone = 2
                                        5 -> chipIndex = (chipIndex + 1).coerceAtMost(chips.lastIndex.coerceAtLeast(0))
                                        6 -> zone = 0
                                        7 -> shotIndex = (shotIndex + 1).coerceAtMost(wallLastIndex)
                                    }
                                    true
                                }
                                Key.DirectionCenter, Key.Enter -> {
                                    when (zone) {
                                        0 -> actions.getOrNull(safeButton)?.run?.invoke()
                                        1 -> {
                                            activeIndex = sourceIndex
                                            zone = 2
                                        }
                                        2 -> if (isSeries) {
                                            val episode = episodes.getOrNull(cursor)
                                            if (episode != null) {
                                                startEpisode(hits.getOrNull(activeIndex), episode, cursor + 1)
                                            } else {
                                                pendingPlay = true
                                            }
                                        } else {
                                            // 电影右栏只有「推荐」：OK 直接打开同类型片；
                                            // 站内没有的走仅资料落地页，不再按了没反应。
                                            works.getOrNull(movieCursor)?.let(onOpenMeta)
                                        }
                                        3 -> cast.getOrNull(castIndex)?.let { onOpenPerson(it, photos[it.name], celebrityIds[it.name]) }
                                        4 -> localPicks.getOrNull(pickIndex)?.let {
                                            onOpenTitle(it.title, it.year, it.kind)
                                        }
                                        5 -> chips.getOrNull(chipIndex)?.run?.invoke()
                                        6 -> onBack()
                                        7 -> heroPick = shotIndex
                                    }
                                    true
                                }
                                // 菜单键不再兼职「跳集」：它固定是「我的」（长按四宫格），
                                // 跳集走操作条与季 / 分段旁的「跳集」胶囊。
                                else -> false
                            }
                        },
                ) {
                    // 滚动步长按设计单位换算：这里已经在自定义 density 里，1080p / 4K 一致。
                    val sourceStep = with(LocalDensity.current) { 118.dp.toPx() }.toInt()
                    val castStep = with(LocalDensity.current) { 70.dp.toPx() }.toInt()
                    val pickStep = with(LocalDensity.current) { 70.dp.toPx() }.toInt()
                    val chipStep = with(LocalDensity.current) { 92.dp.toPx() }.toInt()
                    LaunchedEffect(sourceIndex) {
                        // 不光走到来源条里才滚：按「换源」按钮切源时，也要让选中的那颗留在视野里。
                        runCatching {
                            sourceScroll.animateScrollTo((sourceIndex * sourceStep).coerceAtMost(sourceScroll.maxValue))
                        }
                    }
                    LaunchedEffect(castIndex, zone) {
                        if (zone != 3) return@LaunchedEffect
                        runCatching {
                            castScroll.animateScrollTo((castIndex * castStep).coerceAtMost(castScroll.maxValue))
                        }
                    }
                    LaunchedEffect(pickIndex, zone) {
                        if (zone != 4) return@LaunchedEffect
                        runCatching {
                            pickScroll.animateScrollTo((pickIndex * pickStep).coerceAtMost(pickScroll.maxValue))
                        }
                    }
                    // 左栏竖滚跟着焦点走：演职员看顶部，同类接档看底部。
                    LaunchedEffect(zone, leftScroll.maxValue) {
                        when (zone) {
                            3 -> runCatching { leftScroll.animateScrollTo(0) }
                            4 -> runCatching { leftScroll.animateScrollTo(leftScroll.maxValue) }
                        }
                    }
                    LaunchedEffect(chipIndex, zone) {
                        if (zone != 5) return@LaunchedEffect
                        runCatching {
                            chipScroll.animateScrollTo((chipIndex * chipStep).coerceAtMost(chipScroll.maxValue))
                        }
                    }

                    // 整页铺满：宽屏 / 4K 上不再按 1280 定宽居中，左右不留黑边。
                    Column(
                        Modifier
                            .fillMaxSize()
                            .background(palette.surface),
                    ) {
                    DetailHero(
                        card = card,
                        tmdb = tmdb,
                        douban = douban,
                        doubanStills = doubanStills,
                        quotes = hotQuotes,
                        heroShots = heroShots,
                        heroPick = heroPick,
                        focusedShot = if (zone == 7) shotIndex else null,
                        dataSources = listOfNotNull(
                            "TMDB".takeIf { tmdb != null },
                            "豆瓣".takeIf { douban != null },
                            extra?.source?.takeIf { it.isNotBlank() },
                        ).distinct(),
                        extra = extra,
                        detail = detail,
                        /// 详情与外部资料都不再等了：某块最终没有内容时据此收掉骨架，而不是一直闪。
                        settled = !loading && tmdbChecked,
                        metaSettled = tmdbChecked,
                        isSeries = isSeries,
                        episodeCount = episodes.size,
                        progress = progress,
                        actions = actions,
                        focusedButton = if (zone == 0) safeButton else -1,
                        backFocused = zone == 6,
                        onBack = onBack,
                        hits = hits,
                        /// 各源近期失败样本（失败次数 / 样本数）：来源行据此标出不稳的线路。
                        sourceSamples = hits.associate { it.sourceId to repo.recentFailures(it.sourceId) },
                        /// 资料卡的扫描带：命中在最前，没命中的（无片 / 超时）排到最后。
                        scanEntries = scanEntries.sortedWith(
                            compareBy<FindSourceEntry> {
                                when (it.state) {
                                    FindSourceState.Hit -> 0
                                    FindSourceState.Asking -> 1
                                    FindSourceState.Queued -> 2
                                    FindSourceState.Empty -> 3
                                    FindSourceState.Failed -> 4
                                    FindSourceState.Skipped -> 5
                                }
                            }.thenBy { it.name },
                        ),
                        scanCompleted = scanCompleted,
                        scanTotal = scanAsks,
                        scanFinding = findingSource,
                        sourceProbes = probes,
                        sourceIndex = sourceIndex,
                        sourceFocused = zone == 1,
                        activeIndex = activeIndex,
                        sourceScrollState = sourceScroll,
                        switchNote = switchNote,
                        onSourceClick = { index ->
                            zone = 1
                            sourceIndex = index
                        },
                        onAction = { action ->
                            zone = 0
                            action.run()
                        },
                    )

                    Box(Modifier.fillMaxWidth().height(1.dp).background(palette.line))
                    Row(
                        Modifier
                            .fillMaxWidth()
                            .weight(1f)
                            .padding(horizontal = 22.dp, vertical = 9.dp),
                        horizontalArrangement = Arrangement.spacedBy(32.dp),
                    ) {
                        DetailLeftRail(
                            cast = cast,
                            photos = photos,
                            castLoading = cast.isEmpty() && !castSettled,
                            loading = loading,
                            focusedCast = if (zone == 3) castIndex else -1,
                            castScrollState = castScroll,
                            picks = localPicks,
                            focusedPick = if (zone == 4) pickIndex else -1,
                            pickScrollState = pickScroll,
                            leftScrollState = leftScroll,
                            onPickClick = { index ->
                                zone = 4
                                pickIndex = index
                                localPicks.getOrNull(index)?.let { onOpenTitle(it.title, it.year, it.kind) }
                            },
                            onCastClick = { index ->
                                zone = 3
                                castIndex = index
                                cast.getOrNull(index)?.let { onOpenPerson(it, photos[it.name], celebrityIds[it.name]) }
                            },
                            isSeries = isSeries,
                            card = card,
                            episode = episodes.getOrNull(cursor),
                            episodeNumber = cursor + 1,
                            episodeInfo = if (isSeries) episodeInfoAt(cursor) else null,
                            fallbackStill = doubanStillAt(cursor),
                            progress = progress,
                            episodeCount = episodes.size,
                            watchedCount = progress?.episodeIndex ?: 0,
                            sourceCount = hits.size,
                            facts = detail?.facts.orEmpty(),
                            tmdb = tmdb,
                        )

                        if (isSeries) {
                            SeriesPanel(
                                chipScrollState = chipScroll,
                                chips = chips,
                                chipIndex = chipIndex,
                                chipFocused = zone == 5,
                                onChip = { index ->
                                    zone = 5
                                    chipIndex = index
                                    chips.getOrNull(index)?.run?.invoke()
                                },
                                // 缓存里已经有集数就直接铺真格子；还在解析才走骨架。
                                loading = loading && episodes.isEmpty(),
                                expectedCount = card.primary.episodeCount ?: 0,
                                error = when {
                                    card.metaOnly && episodes.isEmpty() -> sourceNote
                                    episodes.isEmpty() -> emptyNote ?: error
                                    else -> error
                                },
                                emptyTitle = emptyTitle,
                                episodes = episodes,
                                page = pageItems,
                                columns = gridColumns,
                                pageIndex = pageIndex,
                                pageCount = pages.size,
                                cursor = cursor,
                                focused = zone == 2,
                                recordIndex = progress?.episodeIndex,
                                recordPercent = progress?.percent ?: 0f,
                                seasonLabel = seasons.getOrNull(seasonIndex)?.label,
                                // 集卡兜底图：优先 TMDB 横图（裁 16:9 好看），其次海报、最后源站竖版。
                                // 源站竖版被裁成 16:9 只剩顶部一条深色，看起来就像没图。
                                cover = tmdb?.backdrops?.firstOrNull { it.isNotBlank() }
                                    ?: tmdb?.poster?.takeIf { it.isNotBlank() }
                                    ?: card.cover,
                                newSince = newSince,
                                stillOf = { index -> episodeInfoAt(index)?.still ?: doubanStillAt(index) },
                                titleOf = { index ->
                                    episodeDisplayTitle(episodes.getOrNull(index)?.name, episodeInfoAt(index)?.name)
                                },
                                onPick = { index ->
                                    cursor = index
                                    startEpisode(hits.getOrNull(activeIndex), episodes.getOrNull(index), index + 1)
                                },
                                gridState = gridState,
                                modifier = Modifier.weight(1f).fillMaxHeight(),
                            )
                        } else {
                            MoviePanel(
                                chipScrollState = chipScroll,
                                chips = chips,
                                chipIndex = chipIndex,
                                chipFocused = zone == 5,
                                onChip = { index ->
                                    zone = 5
                                    chipIndex = index
                                    chips.getOrNull(index)?.run?.invoke()
                                },
                                works = works,
                                loading = works.isEmpty() && hasTmdbKey && !tmdbChecked,
                                sourceLabel = worksSource,
                                cursor = movieCursor,
                                focused = zone == 2,
                                workState = workState,
                                onWorkClick = { index ->
                                    movieCursor = index
                                    works.getOrNull(index)?.let(onOpenMeta)
                                },
                                onCheckAvailable = { title ->
                                    // 右栏只出现在电影详情：这里只认电影，同名剧版不算「可播」。
                                    // 光标每停一张就查一次，预算收紧到 6 秒，别让右栏占着找源闸门。
                                    runCatching { repo.findCard(title, CinemaKind.Movie, budgetMs = 6_000) }.getOrNull() != null
                                },
                                modifier = Modifier.weight(1f).fillMaxHeight(),
                            )
                        }
                    }
                    }

                    if (jumpOpen) {
                        JumpPanel(
                            buffer = jumpBuffer,
                            total = episodes.size,
                            onCancel = {
                                jumpOpen = false
                                jumpBuffer = ""
                            },
                        )
                    }
                    if (trailerList.isNotEmpty()) {
                        TrailerPanel(
                            title = "预告 / 花絮",
                            trailers = trailerList,
                            onPick = { url ->
                                trailerList = emptyList()
                                trailerUrl = url
                            },
                            onCancel = { trailerList = emptyList() },
                        )
                    }
                }
            }
        }
    }
}

// ---------------------------------------------------------------- 顶部

/// 简介正文：先清洗，再「中文优先、字数最多」，都太短才按 TMDB → 豆瓣 → 补充源 → 源站 取第一条。
/// 页面层（按键判断）和 hero（画面）共用这一份，避免「看着能展开、按了没反应」。
private fun heroSynopsisText(
    tmdb: TvTmdbPeople.TitleInfo?,
    douban: TvDouban.Info?,
    extra: TvMetaExtra?,
    detail: CatalogDetail?,
): String {
    // 顺序就是「都太短 / 都不是中文」时的兜底顺序。
    val candidates = listOf(
        tmdb?.overview.orEmpty(),
        douban?.intro.orEmpty(),
        extra?.overview.orEmpty(),
        detail?.synopsis.orEmpty(),
        detail?.blurb.orEmpty(),
    ).map(::cleanSynopsis).filter { it.isNotBlank() }
    if (candidates.isEmpty()) return ""
    // 中文优先：TMDB 对日剧 / 外语片常只给原文简介，不能因为「更长」就把英文原文顶上去。
    val chinese = candidates.filter { chineseRatio(it) >= 0.3 }
    val pool = chinese.ifEmpty { candidates }
    val longest = pool.maxByOrNull { it.length }.orEmpty()
    // 都只有一句话时不比长度：tagline 不该顶掉完整的剧情简介。
    val chosen = if (longest.length < 40) candidates.first() else longest
    return if (chosen.length > SYNOPSIS_MAX) chosen.take(SYNOPSIS_MAX).trimEnd() + "…" else chosen
}

private const val SYNOPSIS_MAX = 600

/// 简介清洗：去 HTML 残留、展开/收起按钮、网址，以及采集站整行的灌水说明。
private fun cleanSynopsis(raw: String): String {
    val text = raw
        .replace(Regex("<[^>]+>"), " ")
        .replace("&nbsp;", " ")
        .replace(Regex("""(?i)https?://\S+"""), " ")
        .replace(Regex("""(?i)(?:www\.)\S+"""), " ")
        .replace(Regex("""(?:展开全部|展开全文|查看全部|查看更多|收起)"""), " ")
        .replace(Regex("""[ \t\u00a0]+"""), " ")
        .replace(Regex("""\n{2,}"""), "\n")
    return text.lines()
        .map { it.trim() }
        .filter { line ->
            line.isNotEmpty() &&
                !line.contains("下载地址") &&
                !line.contains("本片由") &&
                !line.contains("本站") &&
                !line.contains("转载请注明") &&
                !line.contains("百度网盘")
        }
        .joinToString("\n")
        .trim()
}

/// 汉字占比：只用来判断「这段是不是中文」，不做语言识别。
private fun chineseRatio(text: String): Double {
    var total = 0
    var han = 0
    for (ch in text) {
        if (ch.isWhitespace()) continue
        total++
        if (ch in '\u4e00'..'\u9fff') han++
    }
    return if (total == 0) 0.0 else han.toDouble() / total
}

@Composable
private fun DetailHero(
    card: CinemaCard,
    tmdb: TvTmdbPeople.TitleInfo?,
    douban: TvDouban.Info?,
    doubanStills: List<TvDouban.Photo>,
    /// 豆瓣热评：放在 hero 右侧的评论竖列里，最多两条。
    quotes: List<TvDouban.Quote>,
    /// 头图素材（String = 直链，File = 已落盘的豆瓣图）：页面统一算好，剧照墙要用它的数量。
    heroShots: List<Any>,
    /// 剧照墙里按 OK 选中的那张，用来立刻切头图。
    heroPick: Int,
    /// 剧照墙当前焦点（null 表示没在墙里），画高亮框。
    focusedShot: Int?,
    /// 资料出处：TMDB / 豆瓣 / 优酷…，显示在资料行末尾。
    dataSources: List<String>,
    extra: TvMetaExtra?,
    detail: CatalogDetail?,
    /// 详情与外部资料都不再等了：缺内容的块据此收掉骨架。
    settled: Boolean,
    /// TMDB 已经试过（有结果或失败）：剧照墙占位据此退场，避免「占位 → 空白 → 图」。
    metaSettled: Boolean,
    isSeries: Boolean,
    episodeCount: Int,
    progress: TvCinemaProgressStore.Record?,
    actions: List<DetailAction>,
    focusedButton: Int,
    backFocused: Boolean,
    onBack: () -> Unit,
    hits: List<CinemaHit>,
    /// 资料卡找源的扫描带：每条源的名字与状态，已按「命中 → 问询中 → 待问 → 无片 → 超时」排好。
    scanEntries: List<FindSourceEntry>,
    scanCompleted: Int,
    scanTotal: Int,
    scanFinding: Boolean,
    /// 各源近期失败样本：来源行的红色标签用它，页面统一查好再传，避免每个格子各查一遍。
    sourceSamples: Map<String, Pair<Int, Int>?>,
    /// 各源解析结果：来源条上直接标「12 集 / 无片源 / 超时」，点之前就知道该换谁。
    sourceProbes: Map<String, SourceProbe>,
    sourceIndex: Int,
    sourceFocused: Boolean,
    activeIndex: Int,
    sourceScrollState: androidx.compose.foundation.ScrollState,
    switchNote: String?,
    onSourceClick: (Int) -> Unit,
    onAction: (DetailAction) -> Unit,
) {
    val palette = LocalTvPalette.current
    val context = LocalContext.current
    // 豆瓣图床会拦没有 Referer 的请求（实测 418）：先落本地再交给 Coil，和榜单封面同一套。
    var doubanPosterFile by remember(douban?.poster) { mutableStateOf<java.io.File?>(null) }
    LaunchedEffect(douban?.poster) {
        val url = douban?.poster.orEmpty()
        doubanPosterFile = if (url.isBlank()) {
            null
        } else {
            withContext(Dispatchers.IO) { TvChartImage.cached(context, url) }
        }
    }
    // 头图轮播：素材由页面统一算好（TMDB / 源站 / 豆瓣剧照），这里只负责展示与选片。
    // 一张 16:9 都没有：走竖版头图模式（模糊铺底 + 完整竖版海报卡）。
    val portraitHero = heroShots.isEmpty()
    // 头图只在进页面时淡入一次，不等任何数据：卡片自带的封面本来就到得很早。
    val bgAlpha = remember(card.key) { androidx.compose.animation.core.Animatable(0f) }
    LaunchedEffect(card.key) { bgAlpha.animateTo(1f, tween(280)) }
    val heroFade = Modifier.graphicsLayer { alpha = bgAlpha.value }
    fun shotModel(shot: Any, width: Int, height: Int): Any =
        if (shot is java.io.File) shot else posterRequest(context, shot.toString(), width, height)
    // 剧照墙最多摆 3 张：轮播、圆点、墙上的图共用同一个列表，
    // 否则会出现「4 个点、3 张图」这种对不上的情况。
    val wallShots = heroShots.take(3)
    var heroIndex by remember(tmdb?.tmdbId, wallShots.size) { mutableIntStateOf(0) }
    // 剧照墙按 OK 选的那张：立刻切过去，并停止自动轮播 6 秒后又被顶走。
    LaunchedEffect(heroPick) {
        if (wallShots.isNotEmpty()) heroIndex = heroPick.coerceIn(0, wallShots.lastIndex)
    }
    val autoPlayShots = focusedShot == null
    if (wallShots.size > 1 && autoPlayShots) {
        LaunchedEffect(wallShots) {
            while (true) {
                delay(6_000)
                heroIndex = (heroIndex + 1) % wallShots.size
            }
        }
    }
    val heroPoster: Any? = when {
        !tmdb?.poster.isNullOrBlank() -> posterRequest(context, tmdb!!.poster!!, 340, 510)
        doubanPosterFile != null -> doubanPosterFile
        card.cover.isNotBlank() -> posterRequest(context, card.cover, 340, 510)
        else -> null
    }
    val heroBackdrop: Any? = when {
        wallShots.isNotEmpty() -> shotModel(wallShots[heroIndex % wallShots.size], 1280, 446)
        else -> heroPoster
    }
    val backScale by androidx.compose.animation.core.animateFloatAsState(
        targetValue = if (backFocused) 1.08f else 1f,
        animationSpec = tween(160),
        label = "backScale",
    )
    val facts = detail?.facts.orEmpty()
    fun fact(vararg labels: String): String? =
        labels.firstNotNullOfOrNull { label -> facts.firstOrNull { it.label == label }?.value }
    // 类型：TMDB > 豆瓣 > 源站，英文类型先转中文，去重后最多三枚。
    val genres = (tmdb?.genres.orEmpty() + douban?.genres.orEmpty() + castGenres(detail))
        .map(::genreLabel)
        .distinct()
        .take(3)
    val year = tmdb?.year ?: douban?.year?.takeIf { it > 0 } ?: card.year
    val meta = listOfNotNull(
        tmdb?.originalTitle?.takeIf { it.isNotBlank() && it != card.title },
        year?.toString(),
        tmdb?.runtime?.let { "$it 分钟" }
            ?: detail?.duration?.takeIf { it.isNotBlank() && !isSeries },
        if (isSeries) (episodeCount.takeIf { it > 0 } ?: detail?.totalEpisodes)?.let { "全 $it 集" } else null,
        card.qualities.joinToString(" · ").takeIf { it.isNotBlank() },
    ).joinToString(" · ")
    // 源站片名和豆瓣条目经常对不上（同名不同剧）：年/集数对不上时只保留评分，
    // 不再把「全 11 集 / 45 分钟」这种明显矛盾的信息摆到 hero 上。
    val doubanTrusted = douban != null &&
        (douban.year <= 0 || card.year == null || kotlin.math.abs(douban.year - card.year!!) <= 1) &&
        (douban.episodes <= 0 || episodeCount <= 1 ||
            kotlin.math.abs(douban.episodes - episodeCount) <= maxOf(2, episodeCount / 4)) &&
        run {
            val region = fact("地区").orEmpty()
            region.isBlank() || douban.countries.isEmpty() ||
                douban.countries.any { it.contains(region) || region.contains(it) }
        }
    // 平台的门槛只看年份：在播剧的集数天然和豆瓣「全 N 集」对不上，
    // 按集数连坐会把「腾讯视频」这种完全正确的信息一起丢掉。
    val doubanMetaTrusted = douban != null && douban.year > 0 && card.year != null &&
        kotlin.math.abs(douban.year - card.year!!) <= 1
    // 简介正文：清洗后按「中文优先 + 字数最多」算好了，这里直接用，不再单独抢豆瓣那版。
    val synopsis = heroSynopsisText(tmdb, douban, extra, detail)
    // ★2 基础信息：四行，每行一个主题、互不重复。
    // 1 年份·集数·地区 / 2 平台·语言·时长 / 3 评分·人数·短评 / 4 又名·榜单·资料源。
    val regionText = fact("地区") ?: douban?.countries?.firstOrNull()?.takeIf { it.isNotBlank() }
    val episodeText = if (isSeries) {
        douban?.episodeNote?.takeIf { it.isNotBlank() }
            ?: (episodeCount.takeIf { it > 0 } ?: detail?.totalEpisodes)?.let { "全 $it 集" }
    } else {
        null
    }
    val platformText = (if (doubanMetaTrusted) douban?.platform?.takeIf { it.isNotBlank() } else null)
        ?: tmdb?.networks.orEmpty().take(2).joinToString(" / ").takeIf { it.isNotBlank() }
        ?: extra?.platforms?.firstOrNull()?.takeIf { it.isNotBlank() }
    val languageText = fact("语言")
        ?: douban?.languages?.take(2)?.joinToString("/")?.takeIf { it.isNotBlank() }
    val durationText = when {
        tmdb?.runtime != null ->
            if (isSeries) "每集 ${tmdb.runtime} 分钟" else "片长 ${tmdb.runtime} 分钟"
        else -> douban?.durations?.firstOrNull()?.takeIf { it.isNotBlank() }
            ?.let { if (isSeries) "$it/集" else it }
    }
    val akaText = fact("又名") ?: detail?.aka?.takeIf { it.isNotBlank() }
        ?: douban?.aka?.firstOrNull()?.takeIf { it.isNotBlank() }
    // 主分只留一个（TMDB > 豆瓣 > 第三方），同一页不出现三个分数互相打架。
    // 源站自带的 rating 大多不准（实测有 1.0 这种），不放进这块大字号徽章，
    // 宁可整块不出现，也不要挂一个一眼就假的分。
    val tmdbScore = tmdb?.score?.takeIf { it > 0.0 }
    val doubanScore = douban?.score?.takeIf { it > 0.0 } ?: detail?.doubanScore?.takeIf { it > 0.0 }
    // 榜单 / 资料卡本身自带外部分（豆瓣、TMDB）：外部两路还没回来时先用它顶上，
    // 别让用户打开详情先看到一片「没分」，过两秒才冒出来。
    val cardExternalScore = card.externalRating?.takeIf { it > 0.0 }
    val cardExternalLabel = card.externalSource.ifBlank { "豆瓣" }
    val extraScore = extra?.score?.takeIf { it > 0.0 }
    val tmdbVotes = tmdb?.votes?.takeIf { it > 0 }
    val doubanVotes = douban?.votes?.takeIf { it > 0 }
    // 主分按「样本量」定，不按来源顺序：TMDB 只有 2 个人打分时，
    // 不该顶掉豆瓣 5.6 万人的 8.5 —— 50 人是「能看」的下限，低于它就只当参考分。
    val tmdbHasWeight = (tmdbVotes ?: 0) >= 50
    val primaryScore = when {
        tmdbScore != null && doubanScore == null ->
            Triple("TMDB", Color(0xFF45B9DD), tmdbScore to tmdbVotes)
        doubanScore != null && tmdbScore == null ->
            Triple("豆瓣", Color(0xFF4AA96A), doubanScore to doubanVotes)
        tmdbScore != null && doubanScore != null ->
            if (tmdbHasWeight) Triple("TMDB", Color(0xFF45B9DD), tmdbScore to tmdbVotes)
            else Triple("豆瓣", Color(0xFF4AA96A), doubanScore to doubanVotes)
        extraScore != null -> Triple(extra.source, Color(0xFFF59E0B), extraScore to null)
        cardExternalScore != null ->
            Triple(cardExternalLabel, Color(0xFF4AA96A), cardExternalScore to null)
        else -> null
    }
    // 两边都有分时，另一个当「副牌」并排显示：主牌大一号，副牌窄一点，各自带自己的人数。
    val secondaryScore = when {
        tmdbScore == null || doubanScore == null -> null
        primaryScore?.first == "TMDB" -> Triple("豆瓣", Color(0xFF4AA96A), doubanScore to doubanVotes)
        else -> Triple("TMDB", Color(0xFF45B9DD), tmdbScore to tmdbVotes)
    }
    // 基础信息（方案 B · 关键事实条）：
    // 评分牌 + 两行「小标题 / 值」事实块 + 一行补充信息 + 一行状态胶囊。
    // 每个块一个小标题，能横着扫；字段按重要性从左上到右下递减，重复项（年份/集数）不再重复出现。
    val honorText = if (doubanTrusted) douban?.honor?.takeIf { it.isNotBlank() } else null
    val regionCell = listOfNotNull(regionText, languageText).joinToString(" · ")
    // 首播：豆瓣 pubdate 优先（通常是完整日期），其次源站 releaseDate；只留到日。
    val releaseText = (douban?.pubdate?.takeIf { it.isNotBlank() }
        ?: detail?.releaseDate?.takeIf { it.isNotBlank() })?.take(10)
    // 导演：豆瓣主创优先，源站 facts 兜底；只放前两位，第三个开始归「演职员」块。
    val directorText = (if (doubanTrusted) douban?.directors?.take(2)?.joinToString(" / ") else null)
        ?.takeIf { it.isNotBlank() }
        ?: fact("导演")
    // 季 / 系列：多季才写「第 N 季 · 共 M 季」；单季剧写「第 N 季」；电影有系列名时写系列名。
    val seriesText = when {
        tmdb != null && tmdb.seasons.size > 1 ->
            "第 ${tmdb.defaultSeason} 季 · 共 ${tmdb.seasons.size} 季"
        tmdb?.collectionName?.isNotBlank() == true -> tmdb.collectionName
        tmdb?.isTV == true -> "第 ${tmdb.defaultSeason} 季"
        else -> null
    }
    // 资料卡的 hits 里只有一条虚拟源（meta），不能算「1 个来源」：
    // 那会让用户以为已经找到源、只是在等，实际可播源是 0。
    val playableSources = if (card.metaOnly) 0 else hits.count { it.sourceId != META_SOURCE_ID }
    val qualityText = listOfNotNull(
        card.qualities.joinToString("/").takeIf { it.isNotBlank() },
        "${playableSources} 个来源".takeIf { playableSources > 0 },
    ).joinToString(" · ")
    // 补充行：资料源 / 榜单荣誉 / 标签，一行压暗，读不到也不影响上面的判断。
    val metaTail = listOfNotNull(
        dataSources.takeIf { it.isNotEmpty() }?.let { "资料 ${it.joinToString("+")}" },
        honorText?.let { "榜单 · $it" },
        detail?.tags?.take(3)?.joinToString("/")?.takeIf { it.isNotBlank() }?.let { "标签 $it" },
    ).joinToString(" · ")
    val scoreComments = (if (doubanTrusted) douban?.commentCount else null)?.takeIf { it > 0 }
    // 胶囊：集数 > 连载状态 > 更新频率 > 短剧 / 资料源集数差异。
    val statusChips = buildList {
        episodeText?.let { add(it) }
        if (isSeries) {
            detail?.isEnd?.let { add(if (it) "已完结" else "连载中") }
            detail?.updateWeekday?.takeIf { it.isNotBlank() }?.let { add("每周 $it 更新") }
            if (extra?.isMiniDrama == true) add("短剧")
        }
        if (isSeries && extra != null && extra.episodes > 0 && episodeCount > 0 &&
            extra.episodes != episodeCount &&
            kotlin.math.abs(extra.episodes - episodeCount) > maxOf(2, episodeCount / 20)
        ) {
            add("${extra.source} 全 ${extra.episodes} 集")
        }
    }
    val factsReady = regionCell.isNotBlank() || primaryScore != null || metaTail.isNotBlank()
    // hero 固定 452dp（中档）：骨架即终态，数据到达只换内容、不改高度。
    // 结构：封面 152 + 标题槽 60 + 事实条 110 + 简介 5 行 90 + 评论 32。
    // 比 500 矮 48dp，正好把下方选集多换回一行；所有块行数仍是定值，整页零位移。
    // clipToBounds 是必须的：竖版底图会模糊，溢出边界时会在 hero 下沿留下一条色带。
    Box(
        Modifier
            .fillMaxWidth()
            .height(452.dp)
            .clipToBounds()
            .background(palette.surface),
    ) {
        // 底图全幅铺满：左栏文字直接压在图上，靠左侧强渐变保证对比。
        // 以前图从 620dp 才开始，图的渐隐和左区渐变之间会露出一条 25dp 的暗带，
        // 看起来就是一道硬边；全幅之后骨架与真图同一个几何，不再换版。
        Box(Modifier.matchParentSize()) {
            Crossfade(
                targetState = heroBackdrop,
                modifier = Modifier.matchParentSize(),
                animationSpec = tween(240),
                label = "heroBackdrop",
            ) { backdrop ->
                if (backdrop != null) {
                    AsyncImage(
                        model = backdrop,
                        contentDescription = card.title,
                        contentScale = ContentScale.Crop,
                        alignment = Alignment.Center,
                        modifier = Modifier
                            .fillMaxSize()
                            // 竖版海报全幅裁成一条认不出细节，模糊成色块当底；不再单贴一张竖版大图。
                            .then(
                                if (portraitHero && android.os.Build.VERSION.SDK_INT >= 31) {
                                    Modifier.blur(26.dp)
                                } else if (portraitHero) {
                                    Modifier.alpha(0.6f)
                                } else {
                                    Modifier
                                },
                            )
                            .then(heroFade),
                    )
                } else {
                    Box(Modifier.fillMaxSize().background(palette.surface2))
                }
            }
        }
        // 左侧压暗：文字最右到 600dp（约 0.63），那一带仍有 0.7 左右的黑，白字不会糊；
        // 0.70 之后快速放开，让画面从文字底下自然透出来。
        Box(
            Modifier.matchParentSize().background(
                Brush.horizontalGradient(
                    0.0f to Color(0xFF171A21).copy(alpha = 0.96f),
                    0.40f to Color(0xFF101318).copy(alpha = 0.92f),
                    0.58f to Color(0xFF0A0B0E).copy(alpha = 0.80f),
                    0.70f to Color(0xFF0A0B0E).copy(alpha = 0.55f),
                    0.84f to Color(0xFF0A0B0E).copy(alpha = 0.18f),
                    1.0f to Color.Transparent,
                ),
            ),
        )
        // 图片侧压暗：右区放缩略图与轮播指示，压住一点保证可读。
        Box(
            Modifier.matchParentSize().background(
                Brush.horizontalGradient(
                    0.0f to Color.Transparent,
                    0.62f to Color.Transparent,
                    0.74f to Color.Black.copy(alpha = 0.16f),
                    1.0f to Color.Black.copy(alpha = 0.34f),
                ),
            ),
        )
        // 上下压暗；底部收到 0.62，避免 hero 下沿出现一条比页面更亮的横带。
        Box(
            Modifier.matchParentSize().background(
                Brush.verticalGradient(
                    0.0f to Color.Black.copy(alpha = 0.12f),
                    0.42f to Color.Transparent,
                    0.84f to Color.Black.copy(alpha = 0.34f),
                    1.0f to Color.Black.copy(alpha = 0.58f),
                ),
            ),
        )

        // 轮播指示：和墙上那几张一一对应，点几个就是几张图。
        if (wallShots.size > 1) {
            Row(
                Modifier
                    .align(Alignment.BottomEnd)
                    .padding(end = 26.dp, bottom = 16.dp),
                horizontalArrangement = Arrangement.spacedBy(5.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                repeat(wallShots.size) { index ->
                    Box(
                        Modifier
                            .size(4.dp)
                            .clip(CircleShape)
                            .background(
                                Color.White.copy(
                                    alpha = if (index == heroIndex % wallShots.size) 0.92f else 0.28f,
                                ),
                            ),
                    )
                }
            }
        }

        // 剧照墙：右下角固定 3 格（104×58），有几张摆几张，不够的留空槽。
        // 骨架即终态：不再「先铺 3 个占位、数据少了就整块消失」。
        // 一张横图都没有时不摆这排，右下角保持空，也不改挂竖版大图。
        if (!portraitHero) {
            Row(
                Modifier
                    .align(Alignment.BottomEnd)
                    .padding(end = 26.dp, bottom = 34.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                repeat(3) { index ->
                    val shot = wallShots.getOrNull(index)
                    val current = shot != null && index == heroIndex % wallShots.size
                    val focused = shot != null && focusedShot == index
                    Box(
                        Modifier
                            .width(104.dp)
                            .height(58.dp)
                            .clip(RoundedCornerShape(4.dp))
                            .background(if (shot == null) Color.White.copy(alpha = 0.06f) else Color.Transparent)
                            .border(
                                width = if (focused) 3.dp else if (current) 2.dp else 1.dp,
                                color = when {
                                    focused -> palette.accent
                                    current -> Color.White.copy(alpha = 0.92f)
                                    shot == null -> Color.White.copy(alpha = 0.10f)
                                    else -> Color.White.copy(alpha = 0.28f)
                                },
                                shape = RoundedCornerShape(4.dp),
                            ),
                    ) {
                        if (shot != null) {
                            AsyncImage(
                                model = shotModel(shot, 156, 88),
                                contentDescription = card.title,
                                contentScale = ContentScale.Crop,
                                modifier = Modifier.fillMaxSize(),
                            )
                        } else if (!metaSettled) {
                            // 资料还在拉：空槽里放呼吸条，避免右下角一片死黑。
                            HeroBar(96.dp, 50.dp, 4.dp, offset = 0.06f * index)
                        }
                    }
                }
            }
        }

        // ★2 左栏：600 面板，顶部零留白；基础信息全部放在海报右侧。
        // 和底部操作区同宽（都从 12 起、到 612 收），上下两块的右边界对齐。
        // fillMaxHeight + 末尾 weight 空白：内容比 hero 矮时把余量吃掉，按钮永远不会被挤到外面。
        Column(
            Modifier
                .padding(start = 12.dp, top = 20.dp, bottom = 20.dp)
                .width(600.dp)
                .fillMaxHeight(),
        ) {
            Row {
                // 尺寸只由版式决定、不随数据变化：剧照/海报比例后到时这一块不改宽高，
                // hero 里其余内容就不会被重新排版（配合下面固定高度的槽位，做到零位移）。
                val posterWidth = 112.dp
                val posterHeight = 152.dp
                Box(
                    Modifier
                        .width(posterWidth)
                        .height(posterHeight)
                        .shadow(18.dp, RoundedCornerShape(9.dp))
                        .clip(RoundedCornerShape(9.dp))
                        .background(palette.surface2)
                        .border(1.dp, Color.White.copy(alpha = 0.22f), RoundedCornerShape(9.dp)),
                ) {
                    if (heroPoster != null) {
                        AsyncImage(
                            model = heroPoster,
                            contentDescription = card.title,
                            // 竖版短剧封面是 9:16：放进 2:3 的框里用 Fit 完整显示，
                            // 不再为了「看起来大」把框改成 124dp —— 那会在剧照到达时缩一次。
                            contentScale = if (portraitHero) ContentScale.Fit else ContentScale.Crop,
                            modifier = Modifier.fillMaxSize(),
                        )
                    }
                }
                Column(Modifier.padding(start = 16.dp).width(480.dp)) {
                    // 有 TMDB 标题字就用图（中文优先，其次英文）；没有才退回文字标题。
                    // 透明 PNG 铺在横图上，比一行大字更像正式海报。
                    // 标题槽位固定 60dp：文字换标题字、标题字后到，都不改变这一行的高度。
                    val logo = tmdb?.logo?.takeIf { it.isNotBlank() }
                    // 标题槽位至少 60dp：大字号下两行标题不会被裁掉半截。
                    Box(Modifier.heightIn(min = 60.dp), contentAlignment = Alignment.CenterStart) {
                        androidx.compose.animation.AnimatedContent(
                            targetState = logo,
                            transitionSpec = {
                                fadeIn(tween(220)).togetherWith(fadeOut(tween(150)))
                            },
                            label = "heroTitle",
                        ) { titleLogo ->
                            if (titleLogo != null) {
                                AsyncImage(
                                    model = titleLogo,
                                    contentDescription = card.title,
                                    contentScale = ContentScale.Fit,
                                    alignment = Alignment.CenterStart,
                                    modifier = Modifier
                                        .height(58.dp)
                                        .widthIn(max = 480.dp),
                                )
                            } else {
                                Text(
                                    card.title,
                                    fontSize = 24.sp,
                                    lineHeight = 29.sp,
                                    fontWeight = FontWeight.Bold,
                                    color = Color.White,
                                    maxLines = 2,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                    }
                    // 基础信息（方案 B）：评分牌 + 两行「小标题 / 值」事实条 + 一行补充 + 一行胶囊。
                    // 槽位 110dp 写死：30 + 36 + 19 + 25，数据到达只换文字，不换高度。
                    val accentChips = statusChips.size
                    BlockSlot(
                        height = 110.dp,
                        ready = factsReady || settled,
                        hasContent = factsReady,
                        settled = settled,
                        label = "heroFacts",
                        placeholder = {
                            Row(Modifier.padding(top = 4.dp)) {
                                // 骨架按「上下双牌」预留：96×40 两块竖排，分数到达时只填内容、不改高度。
                                Column(
                                    Modifier.padding(end = 10.dp),
                                    verticalArrangement = Arrangement.spacedBy(4.dp),
                                ) {
                                    HeroBar(96.dp, 40.dp, 10.dp)
                                    HeroBar(96.dp, 40.dp, 10.dp, offset = 0.03f)
                                }
                                Column {
                                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                        repeat(4) { index ->
                                            HeroBar(74.dp, 11.dp, 5.dp, offset = 0.02f * index)
                                        }
                                    }
                                    Row(
                                        Modifier.padding(top = 17.dp),
                                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                                    ) {
                                        repeat(4) { index ->
                                            HeroBar(74.dp, 11.dp, 5.dp, offset = 0.06f * index)
                                        }
                                    }
                                    Box(Modifier.padding(top = 8.dp)) {
                                        HeroBar(300.dp, 9.dp, 4.dp, offset = 0.10f)
                                    }
                                    Row(
                                        Modifier.padding(top = 9.dp),
                                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                                    ) {
                                        listOf(58.dp, 46.dp, 46.dp).forEachIndexed { index, width ->
                                            HeroBar(width, 19.dp, 9.dp, offset = 0.04f * index)
                                        }
                                    }
                                }
                            }
                        },
                        content = {
                            Row(Modifier.padding(top = 4.dp)) {
                                // 评分牌：豆瓣与 TMDB 一上一下，两块各自带自己的人数。
                                // 两块都在时压成 50dp 高（110dp 槽位放得下），只有一块时保持原尺寸。
                                val stacked = secondaryScore != null
                                Column(Modifier.padding(end = 10.dp)) {
                                    primaryScore?.let { score ->
                                        RatingBadge(
                                            label = score.first,
                                            color = score.second,
                                            score = score.third.first,
                                            votes = score.third.second,
                                            comments = scoreComments.takeIf { score.first == "豆瓣" },
                                            width = 96.dp,
                                            dense = stacked,
                                        )
                                    }
                                    secondaryScore?.let { score ->
                                        RatingBadge(
                                            label = score.first,
                                            color = score.second,
                                            score = score.third.first,
                                            votes = score.third.second,
                                            comments = scoreComments.takeIf { score.first == "豆瓣" },
                                            width = 96.dp,
                                            dense = true,
                                            modifier = Modifier.padding(top = 4.dp),
                                        )
                                    }
                                }
                                Column(Modifier.weight(1f)) {
                                    // 第一行：作品是谁、在哪播、多长、什么时候上（越靠前越重要）
                                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                        HeroFact("地区 · 语言", regionCell, Modifier.weight(1.4f))
                                        HeroFact("平台", platformText.orEmpty(), Modifier.weight(1f))
                                        HeroFact("时长", durationText.orEmpty(), Modifier.weight(1f))
                                        HeroFact("首播", releaseText.orEmpty(), Modifier.weight(1.1f), highlight = true)
                                    }
                                    // 第二行：谁做的、原名、几季、什么画质
                                    Row(
                                        Modifier.padding(top = 6.dp),
                                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                                    ) {
                                        HeroFact("导演", directorText.orEmpty(), Modifier.weight(1.2f))
                                        HeroFact("又名", akaText.orEmpty(), Modifier.weight(1.2f))
                                        HeroFact("季 / 系列", seriesText.orEmpty(), Modifier.weight(1.2f))
                                        HeroFact("画质 · 来源", qualityText, Modifier.weight(1.1f))
                                    }
                                    // 补充行：资料源 / 榜单 / 标签。至少 13dp，字号大时跟着长，不再被裁。
                                    Box(
                                        Modifier.padding(top = 6.dp).fillMaxWidth().heightIn(min = 13.dp),
                                    ) {
                                        if (metaTail.isNotBlank()) {
                                            Text(
                                                metaTail,
                                                fontSize = 10.sp,
                                                color = Color.White.copy(alpha = 0.46f),
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis,
                                            )
                                        }
                                    }
                                    // 胶囊：集数 / 连载状态 / 更新频率 / 短剧用强调色，类型用中性色。
                                    // 行高跟着字号走（至少 19dp）：以前写死 19dp + 裁剪，大字号会压掉半行。
                                    Row(
                                        Modifier
                                            .padding(top = 6.dp)
                                            .fillMaxWidth()
                                            .heightIn(min = 19.dp),
                                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                    ) {
                                        (statusChips + genres).distinct().take(4)
                                            .forEachIndexed { index, label ->
                                                val accent = index < accentChips
                                                Text(
                                                    label,
                                                    fontSize = 10.5.sp,
                                                    color = if (accent) {
                                                        palette.accent
                                                    } else {
                                                        Color.White.copy(alpha = 0.78f)
                                                    },
                                                    maxLines = 1,
                                                    modifier = Modifier
                                                        .background(
                                                            if (accent) {
                                                                palette.accent.copy(alpha = 0.14f)
                                                            } else {
                                                                Color.White.copy(alpha = 0.10f)
                                                            },
                                                            RoundedCornerShape(999.dp),
                                                        )
                                                        .border(
                                                            1.dp,
                                                            if (accent) {
                                                                palette.accent.copy(alpha = 0.36f)
                                                            } else {
                                                                Color.White.copy(alpha = 0.16f)
                                                            },
                                                            RoundedCornerShape(999.dp),
                                                        )
                                                        .padding(horizontal = 8.dp, vertical = 2.dp),
                                                )
                                            }
                                    }
                                }
                            }
                        },
                    )
                }
            }
            // 简介：常驻全展开，不折叠、不占遥控器焦点。
            // 内容已按「中文优先 + 字数最多」选好，一次说完。
            val synopsisShown = synopsis
            // 简介占位固定高（行高 18sp）：简介短到只有两行时也占满这块，
            // 评论区不会跟着往上跳 —— 文字在框内顶部对齐，多出来的留白当作呼吸位。
            // 资料卡要摆两行扫描带（12 个源），简介收一行给它腾高度，hero 总高不变。
            val synopsisLines = if (card.metaOnly) 4 else 5
            val synopsisHeight = with(LocalDensity.current) { 18.sp.toDp() } * synopsisLines
            Box(Modifier.padding(top = 10.dp).width(600.dp).height(synopsisHeight)) {
                if (synopsisShown.isBlank() && !settled) {
                    // 骨架 = 终态：同样 5 行、同样的 18dp 行高，只是没有字。
                    val dotAlpha by rememberInfiniteTransition(label = "synopsisDot").animateFloat(
                        initialValue = 0.2f,
                        targetValue = 0.9f,
                        animationSpec = infiniteRepeatable(
                            animation = tween(900, easing = LinearEasing),
                            repeatMode = RepeatMode.Reverse,
                        ),
                        label = "synopsisDotAlpha",
                    )
                    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        listOf(0.95f, 0.90f, 0.86f, 0.64f).forEachIndexed { index, ratio ->
                            HeroBar(560.dp * ratio, 12.dp, 5.dp, offset = 0.03f * index)
                        }
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            HeroBar(300.dp, 12.dp, 5.dp, offset = 0.15f)
                            Box(
                                Modifier.padding(start = 8.dp).size(6.dp).clip(CircleShape)
                                    .background(palette.accent.copy(alpha = dotAlpha)),
                            )
                        }
                    }
                } else {
                    Text(
                        synopsisShown,
                        fontSize = 11.5.sp,
                        lineHeight = 18.sp,
                        color = Color.White.copy(alpha = 0.66f),
                        // 固定行数：长了就省略（不折叠、不占焦点），骨架与终态同高。
                        maxLines = synopsisLines,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            // 热评只需要片名 + 年份对得上：连载中 / 只上架前几集时集数常对不上，
            // 不能拿 doubanTrusted 那么严的条件把整句评论也挡掉。
            val quoteTrusted = douban != null &&
                (douban.year <= 0 || card.year == null ||
                    kotlin.math.abs(douban.year - card.year!!) <= 1)
            // 两条评论常驻：资料已经搬到标题下方，这里只留评论，不占遥控器焦点。
            // 固定两行高：有短评是两条，没有就一行「暂无短评」+ 一行留白，
            // 这样评论区在数据前后同高，不把下面的操作区往上顶。
            Column(
                Modifier.padding(top = 8.dp).width(600.dp).height(34.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                val shownQuotes = if (quoteTrusted) quotes else emptyList()
                if (shownQuotes.isEmpty()) {
                    Text(
                        if (settled) "暂无短评" else "正在读取短评…",
                        fontSize = 11.sp,
                        color = Color.White.copy(alpha = 0.46f),
                    )
                } else {
                    shownQuotes.take(2).forEach { quote ->
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Box(
                                Modifier.width(2.dp).height(11.dp)
                                    .background(
                                        palette.accent.copy(alpha = 0.72f),
                                        RoundedCornerShape(1.dp),
                                    ),
                            )
                            Text(
                                "“${quote.text}”",
                                fontSize = 11.5.sp,
                                color = Color.White.copy(alpha = 0.88f),
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f, fill = false).padding(start = 7.dp),
                            )
                            if (quote.author.isNotBlank()) {
                                Text(
                                    "—— ${quote.author}",
                                    fontSize = 10.sp,
                                    color = Color.White.copy(alpha = 0.42f),
                                    maxLines = 1,
                                    modifier = Modifier.padding(start = 6.dp),
                                )
                            }
                        }
                    }
                }
            }
            // 电影的续播进度：跟着信息走，不占操作区（操作区固定两行，高度恒定）。
            // 没看过就不出现 —— 「片长」已经在基础信息第二行，这里不再重复。
            if (!isSeries && progress != null) {
                Row(
                    Modifier.padding(top = 10.dp).width(600.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Text(
                        "上次看到 ${formatDuration(progress.positionMs)}" +
                            (if (progress.durationMs > 0) " / ${formatDuration(progress.durationMs)}" else ""),
                        fontSize = 10.5.sp,
                        color = Color.White.copy(alpha = 0.58f),
                        maxLines = 1,
                    )
                    Box(
                        Modifier.weight(1f).height(4.dp).clip(RoundedCornerShape(2.dp))
                            .background(Color.White.copy(alpha = 0.20f)),
                    ) {
                        Box(
                            Modifier.fillMaxWidth(progress.percent.coerceIn(0f, 1f)).fillMaxHeight()
                                .background(palette.accent),
                        )
                    }
                    Text(
                        if (progress.durationMs > progress.positionMs) {
                            "剩 ${formatDuration(progress.durationMs - progress.positionMs)}"
                        } else {
                            "${(progress.percent * 100).toInt()}%"
                        },
                        fontSize = 10.5.sp,
                        color = Color.White.copy(alpha = 0.44f),
                    )
                }
            }
            // 给底部操作区让位：按钮 32 + 来源行（上间距 10 + 胶囊 32）= 74，再留 10 的呼吸位。
            // 用 weight 而不是写死 84dp：hero 降到 452 后余量会变，weight 自己吸收，不会压到按钮。
            Spacer(Modifier.weight(1f))
            }

        // 底部操作区：按钮一行、来源一行，右边界 560（灯箱左缘），不遮住右下剧照墙。
        Column(
            Modifier
                .align(Alignment.BottomStart)
                .padding(start = 12.dp, bottom = 18.dp)
                .width(600.dp),
        ) {
            // 按钮行：卡片自带「播放 / 收藏 / 换源」，第一帧就能点，不等网络。
            Row(
                horizontalArrangement = Arrangement.spacedBy(9.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                actions.forEachIndexed { index, action ->
                    HeroButton(
                        label = action.label,
                        icon = action.icon,
                        primary = action.primary,
                        focused = focusedButton == index,
                        onClick = { onAction(action) },
                    )
                }
                // 换源提示放在按钮右侧：来源条是横向滚动的，写在行尾会被滚出屏幕。
                switchNote?.let {
                    Text(
                        it,
                        fontSize = 10.sp,
                        color = palette.accent,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.padding(start = 8.dp).widthIn(max = 260.dp),
                    )
                }
            }
            // 来源行：资料卡阶段没有可播源，改为「扫描带」——把可搜索的源全摆出来，
            // 两行装下 12 个，命中在前、没命中的（无片 / 超时）排到最后。
            if (card.metaOnly) {
                SourceScanRoster(
                    entries = scanEntries,
                    completed = scanCompleted,
                    total = scanTotal,
                    finding = scanFinding,
                )
            } else {
                // 「来源 N」固定在左边不动，只让右边的源 chip 横向滚动。
                // 以前整行一起滚，往后翻源时标签先被滚没了，看不出这一段是什么。
                Row(
                    Modifier.fillMaxWidth().padding(top = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    SourceCountTag(count = hits.size)
                    Spacer(Modifier.width(8.dp))
                    Row(
                        Modifier.weight(1f).horizontalScroll(sourceScrollState),
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        hits.forEachIndexed { index, hit ->
                            val sample = sourceSamples[hit.sourceId]
                            SourceChipItem(
                                hit = hit,
                                fastest = hit.latencyMs != null && hit.latencyMs == hits.filter { it.latencyMs != null }.minOfOrNull { it.latencyMs!! },
                                fullest = (hit.episodeCount ?: 0) > 0 && hit.episodeCount == hits.maxOfOrNull { it.episodeCount ?: 0 },
                                failures = sample?.first ?: 0,
                                attempts = sample?.second ?: 0,
                                probe = sourceProbes[hit.sourceId],
                                selected = index == activeIndex,
                                focused = sourceFocused && index == sourceIndex,
                                onClick = { onSourceClick(index) },
                                /// 源一多就把延迟 / 角标收掉，尽量把更多源塞进一屏。
                                compact = hits.size > 6,
                            )
                        }
                    }
                }
            }
        }
        // 返回：贴在剧照左上角的小圆键，不再单占一行面包屑。
        // 遥控返回键仍是主路径，这颗按钮只是给「不知道按哪个键」的人一个看得见的落点。
        Box(
            Modifier
                .align(Alignment.TopStart)
                .padding(start = 17.dp, top = 7.dp)
                .size(32.dp)
                .graphicsLayer { scaleX = backScale; scaleY = backScale }
                .shadow(if (backFocused) 14.dp else 6.dp, CircleShape)
                .clip(CircleShape)
                // 焦点态用「白底 + 强调色描边」而不是强调色实底：强调色若是石墨灰，
                // 实底圆片贴在暗剧照上根本看不出焦点。
                .background(if (backFocused) Color.White.copy(alpha = 0.96f) else Color.Black.copy(alpha = 0.35f))
                .border(
                    if (backFocused) 2.dp else 1.dp,
                    if (backFocused) palette.accent else Color.White.copy(alpha = 0.30f),
                    CircleShape,
                )
                .meClickable(onBack),
            contentAlignment = Alignment.Center,
        ) {
            Text(
                "‹",
                fontSize = 19.sp,
                fontWeight = FontWeight.SemiBold,
                color = if (backFocused) Color(0xFF0B0C10) else Color.White,
                modifier = Modifier.offset(y = (-1).dp),
            )
        }
    }
}

/// 基础信息的一个事实块：上面一行小标题（灰、9sp），下面一行值（白、12sp、单行省略）。
/// 高度固定 30dp（12 + 1 + 17），没有值时显示「—」，四列并排的高度永远一致。
@Composable
private fun HeroFact(
    label: String,
    value: String,
    modifier: Modifier = Modifier,
    highlight: Boolean = false,
) {
    Column(modifier) {
        Text(
            label,
            fontSize = 9.sp,
            lineHeight = 12.sp,
            color = Color.White.copy(alpha = 0.40f),
            maxLines = 1,
        )
        val shown = value.takeIf { it.isNotBlank() }
        Text(
            shown ?: "—",
            fontSize = 12.sp,
            lineHeight = 17.sp,
            // 缺字段时用「—」占位并压到很暗：格子在，但不抢读。
            color = when {
                shown == null -> Color.White.copy(alpha = 0.26f)
                highlight -> Color(0xFFFFD7AD)
                else -> Color.White.copy(alpha = 0.92f)
            },
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.padding(top = 1.dp),
        )
    }
}



@Composable
private fun HeroButton(
    label: String,
    icon: String,
    primary: Boolean,
    focused: Boolean,
    onClick: () -> Unit,
) {
    val palette = LocalTvPalette.current
    val background = if (primary) palette.accent else Color.White.copy(alpha = 0.10f)
    val foreground = if (primary) palette.accentInk else Color.White
    Row(
        Modifier
            .height(32.dp)
            .clip(RoundedCornerShape(10.dp))
            .background(background)
            .border(
                if (focused) 2.dp else 1.dp,
                when {
                    primary && focused -> palette.bg
                    primary -> Color.Transparent
                    focused -> palette.accent
                    else -> Color.White.copy(alpha = 0.18f)
                },
                RoundedCornerShape(10.dp),
            )
            .meClickable(onClick)
            .padding(horizontal = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(7.dp),
    ) {
        Text(icon, fontSize = 12.sp, color = foreground)
        Text(
            label,
            fontSize = 12.5.sp,
            fontWeight = FontWeight.SemiBold,
            color = foreground,
            maxLines = 1,
        )
    }
}

/// 「来源 N」固定标签：一枚窄胶囊，上面一行小字「来源」，下面压一个大号数字。
/// 固定在源 chip 左侧不随横向滚动移动，往后翻源也知道这一段是什么。
@Composable
private fun SourceCountTag(count: Int) {
    val palette = LocalTvPalette.current
    Column(
        Modifier
            .width(46.dp)
            .height(32.dp)
            .clip(RoundedCornerShape(10.dp))
            .background(Color.White.copy(alpha = 0.07f))
            .border(1.dp, Color.White.copy(alpha = 0.14f), RoundedCornerShape(10.dp)),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        Text(
            "来源",
            fontSize = 8.sp,
            lineHeight = 9.sp,
            letterSpacing = 0.6.sp,
            color = Color.White.copy(alpha = 0.50f),
            maxLines = 1,
        )
        Text(
            count.toString(),
            fontSize = 13.sp,
            lineHeight = 14.sp,
            fontWeight = FontWeight.SemiBold,
            color = palette.accentInk,
            maxLines = 1,
        )
    }
}

/// 资料卡的「扫描带」：把所有可搜索的源按 6 列 × 最多 2 行摆出来，
/// 命中 / 问询中在前，没命中的（无片 / 超时）排到最后。
/// 用两行而不是横向滚动：12 个源一屏全在，用户不用猜「后面还有没有」。
@Composable
private fun SourceScanRoster(
    entries: List<FindSourceEntry>,
    completed: Int,
    total: Int,
    finding: Boolean,
) {
    val palette = LocalTvPalette.current
    // 低频呼吸：问询中的点与描边共用同一条时钟，不做逐帧动画。
    var pulse by remember { mutableStateOf(1f) }
    LaunchedEffect(finding) {
        if (!finding) {
            pulse = 1f
            return@LaunchedEffect
        }
        while (true) {
            pulse = 0.38f
            delay(650)
            pulse = 1f
            delay(650)
        }
    }
    // 最多铺两行 12 格：再多就会把 hero 顶出去。计数标签仍按总数显示。
    val rows = entries.take(12).chunked(6)
    val rowCount = rows.size.coerceAtLeast(1)
    val rowHeight = 22.dp
    val tagHeight = rowHeight * rowCount + 6.dp * (rowCount - 1)
    Row(
        Modifier.fillMaxWidth().padding(top = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        ScanCountTag(completed = completed, total = total, height = tagHeight)
        Spacer(Modifier.width(8.dp))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            if (rows.isEmpty()) {
                Row(
                    Modifier.fillMaxWidth().height(rowHeight),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Box(
                        Modifier
                            .size(5.dp)
                            .background(palette.accent.copy(alpha = pulse), CircleShape),
                    )
                    Spacer(Modifier.width(7.dp))
                    Text(
                        "正在读取源…",
                        fontSize = 9.5.sp,
                        color = Color.White.copy(alpha = 0.55f),
                        maxLines = 1,
                    )
                }
            } else {
                rows.forEach { row ->
                    Row(
                        Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        row.forEach { entry ->
                            ScanChip(
                                entry = entry,
                                pulse = pulse,
                                finding = finding,
                                modifier = Modifier.weight(1f),
                            )
                        }
                        repeat(6 - row.size) { Spacer(Modifier.weight(1f)) }
                    }
                }
            }
        }
    }
}

/// 扫描带的计数标签：来源 / 已问 N/M / 底部一条 2dp 进度。
@Composable
private fun ScanCountTag(completed: Int, total: Int, height: Dp) {
    val palette = LocalTvPalette.current
    Column(
        Modifier
            .width(46.dp)
            .height(height)
            .clip(RoundedCornerShape(10.dp))
            .background(Color.White.copy(alpha = 0.07f))
            .border(1.dp, Color.White.copy(alpha = 0.14f), RoundedCornerShape(10.dp)),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        Text(
            "来源",
            fontSize = 8.sp,
            lineHeight = 9.sp,
            letterSpacing = 0.6.sp,
            color = Color.White.copy(alpha = 0.50f),
            maxLines = 1,
        )
        Text(
            if (total > 0) "$completed/$total" else "—",
            fontSize = 11.sp,
            lineHeight = 13.sp,
            fontWeight = FontWeight.SemiBold,
            color = palette.accentInk,
            maxLines = 1,
        )
        Spacer(Modifier.height(3.dp))
        Box(
            Modifier
                .width(30.dp)
                .height(2.dp)
                .clip(RoundedCornerShape(1.dp))
                .background(Color.White.copy(alpha = 0.16f)),
        ) {
            val ratio = if (total > 0) (completed.toFloat() / total).coerceIn(0f, 1f) else 0f
            Box(
                Modifier
                    .fillMaxWidth(ratio)
                    .fillMaxHeight()
                    .background(palette.accent),
            )
        }
    }
}

/// 扫描带的一格：状态点 + 源名 + 状态字。命中用强调色，无片 / 超时压暗，问询中呼吸。
@Composable
private fun ScanChip(
    entry: FindSourceEntry,
    pulse: Float,
    finding: Boolean,
    modifier: Modifier = Modifier,
) {
    val palette = LocalTvPalette.current
    val hit = entry.state == FindSourceState.Hit
    // 一轮结束后还在「问询 / 待问」的源，其实是被预算截断没问完，显示成「未问」更诚实。
    val unasked = !finding &&
        (entry.state == FindSourceState.Queued || entry.state == FindSourceState.Asking)
    val asking = entry.state == FindSourceState.Asking && finding
    val failed = entry.state == FindSourceState.Failed
    val dim = entry.state == FindSourceState.Empty || entry.state == FindSourceState.Queued ||
        entry.state == FindSourceState.Skipped || unasked
    val accent = when {
        failed -> Color(0xFFE8A05A)
        hit || asking -> palette.accent
        else -> Color.White.copy(alpha = 0.30f)
    }
    val label = when {
        unasked -> "未问"
        entry.state == FindSourceState.Hit -> "有源"
        entry.state == FindSourceState.Asking -> "问询"
        entry.state == FindSourceState.Queued -> "待问"
        entry.state == FindSourceState.Empty -> "无片"
        entry.state == FindSourceState.Skipped -> "不可搜"
        else -> "超时"
    }
    Row(
        modifier
            .height(22.dp)
            .clip(RoundedCornerShape(7.dp))
            .background(
                if (hit) palette.accent.copy(alpha = 0.15f) else Color(0xFF101318).copy(alpha = 0.55f),
            )
            .border(
                1.dp,
                if (asking) palette.accent.copy(alpha = pulse) else accent.copy(alpha = if (dim) 0.35f else 0.55f),
                RoundedCornerShape(7.dp),
            )
            .padding(horizontal = 7.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        Box(
            Modifier
                .size(5.dp)
                .background(accent.copy(alpha = if (asking) pulse else 1f), CircleShape),
        )
        Text(
            entry.name,
            fontSize = 9.sp,
            fontWeight = if (hit) FontWeight.SemiBold else FontWeight.Normal,
            color = if (hit) palette.accent else Color.White.copy(alpha = if (dim) 0.45f else 0.86f),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        Text(
            label,
            fontSize = 8.sp,
            color = if (failed) Color(0xFFE8A05A) else accent.copy(alpha = if (dim) 0.55f else 0.9f),
            maxLines = 1,
        )
    }
}

@Composable
private fun SourceChipItem(
    hit: CinemaHit,
    fastest: Boolean,
    fullest: Boolean,
    /// 近期详情请求的失败次数 / 样本数：样本够了才标出来，别让偶发一次失败吓人。
    failures: Int,
    attempts: Int,
    /// 这条源的解析结果：有集数 / 有页面没片源 / 超时没取到。
    probe: SourceProbe? = null,
    selected: Boolean,
    focused: Boolean,
    /// 源一多就收成紧凑胶囊：去掉延迟 / 最快最全角标，尽量一屏多摆几个。
    compact: Boolean = false,
    onClick: () -> Unit,
) {
    val palette = LocalTvPalette.current
    val tag = when {
        compact -> null
        fastest && fullest -> "最快 · 最全"
        fastest -> "最快"
        fullest -> "最全"
        else -> null
    }
    Row(
        Modifier
            .height(32.dp)
            .clip(RoundedCornerShape(10.dp))
            .background(if (selected) palette.accentSoft else Color(0xFF101318).copy(alpha = 0.66f))
            .border(
                if (focused) 2.dp else 1.dp,
                when {
                    focused || selected -> palette.accent
                    else -> Color.White.copy(alpha = 0.30f)
                },
                RoundedCornerShape(10.dp),
            )
            .meClickable(onClick)
            .padding(horizontal = if (compact) 7.dp else 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(if (compact) 4.dp else 5.dp),
    ) {
        Text(
            hit.sourceName,
            fontSize = if (compact) 10.5.sp else 11.5.sp,
            fontWeight = FontWeight.Medium,
            color = if (selected) palette.accent else Color.White,
            maxLines = 1,
        )
        tag?.let {
            Text(it, fontSize = 9.sp, color = palette.accent, maxLines = 1)
        }
        // 解析结果直接标在胶囊上：点之前就能看出这条源是「有片」还是「白跑」。
        when (probe) {
            SourceProbe.Ready -> hit.episodeCount?.takeIf { it > 0 }?.let {
                Text("$it 集", fontSize = 9.5.sp, color = Color.White.copy(alpha = 0.70f), maxLines = 1)
            }
            SourceProbe.Empty -> Text(if (compact) "空" else "无片源", fontSize = 9.sp, color = Color(0xFFE8A05A), maxLines = 1)
            SourceProbe.Failed -> Text("超时", fontSize = 9.sp, color = Color(0xFFE8A05A), maxLines = 1)
            SourceProbe.Pending -> Text(if (compact) "解析" else "解析中", fontSize = 9.sp, color = Color.White.copy(alpha = 0.45f), maxLines = 1)
            null -> Unit
        }
        if (!compact) {
            hit.latencyMs?.let {
                Text("${it}ms", fontSize = 9.5.sp, color = Color.White.copy(alpha = 0.76f))
            }
            // 失败偏多才提示：一条飘红的源，用户点之前就知道要留个心。
            if (attempts >= 3 && failures >= 2) {
                Text(
                    "失败 $failures/$attempts",
                    fontSize = 9.sp,
                    color = Color(0xFFE8A05A),
                    maxLines = 1,
                )
            }
        }
    }
}

// ---------------------------------------------------------------- 左栏

@Composable
private fun DetailLeftRail(
    cast: List<CastMember>,
    photos: Map<String, String?>,
    castLoading: Boolean,
    /// 详情 / 集数是否还在解析：本集卡片据此画骨架。
    loading: Boolean,
    focusedCast: Int,
    castScrollState: androidx.compose.foundation.ScrollState,
    picks: List<CinemaCard>,
    focusedPick: Int,
    pickScrollState: androidx.compose.foundation.ScrollState,
    /// 左栏自己竖滚：演职员 + 追剧 + 接档三块在 720 设计高度里放不下。
    leftScrollState: androidx.compose.foundation.ScrollState,
    onPickClick: (Int) -> Unit,
    onCastClick: (Int) -> Unit,
    isSeries: Boolean,
    card: CinemaCard,
    episode: CatalogEpisode?,
    episodeNumber: Int,
    episodeInfo: TvTmdbPeople.EpisodeInfo?,
    fallbackStill: String?,
    progress: TvCinemaProgressStore.Record?,
    episodeCount: Int,
    watchedCount: Int,
    sourceCount: Int,
    facts: List<CatalogFact>,
    tmdb: TvTmdbPeople.TitleInfo?,
) {
    val palette = LocalTvPalette.current
    // 左栏按「演职员 → 追剧（仅剧集）→ 同类接档」排：先看关于这部片，再看接下来看什么。
    // 电影不再有「影片资料」卡：那些字段已经并进 hero 的事实条，重复展示反而像是两个信息源。
    // 整栏可竖滚：演职员 + 追剧 + 接档三块在 720 设计高度里放不下，焦点换轨时由外层带过去。
    Column(Modifier.width(330.dp).fillMaxHeight().verticalScroll(leftScrollState)) {
        // 演职员块常驻：解析中铺骨架、有数据铺头像、确实没有就写一行「暂无」。
        // 三种状态高度一致，解析完成时下面的「追剧 / 同类接档」不会整体上移。
        run {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    "演职员",
                    fontSize = 13.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = palette.text,
                )
                if (castLoading) {
                    SkeletonLine(palette, 54.dp, 8.dp, Modifier.padding(start = 7.dp))
                } else {
                    // 主演和主创分开数：hero 上不再重复「导演 / 编剧 / 主演」那行，这里要一次交代清楚。
                    val leadCount = cast.count { it.role == "主演" }
                    val crewCount = cast.size - leadCount
                    Text(
                        when {
                            leadCount > 0 && crewCount > 0 ->
                                "  主演 $leadCount · 主创 $crewCount"
                            cast.isNotEmpty() -> "  共 ${cast.size} 人"
                            else -> "  暂无演职员资料"
                        },
                        fontSize = 10.5.sp,
                        color = palette.text3,
                    )
                }
                Spacer(Modifier.weight(1f))
                if (cast.isNotEmpty()) {
                    Text("OK 看作品", fontSize = 10.sp, color = palette.text3)
                }
            }
            Row(
                Modifier
                    .fillMaxWidth()
                    .height(92.dp)
                    .horizontalScroll(castScrollState)
                    .padding(top = 9.dp),
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                if (castLoading) {
                    repeat(5) { CastSkeleton() }
                } else if (cast.isNotEmpty()) {
                    val crewStart = cast.indexOfFirst { it.role != "主演" }
                    cast.take(14).forEachIndexed { index, member ->
                        // 主演与主创之间插一条竖线：同一个横轨，但一眼能分开。
                        if (index == crewStart && crewStart > 0) {
                            Box(
                                Modifier
                                    .padding(horizontal = 6.dp)
                                    .width(1.dp)
                                    .height(52.dp)
                                    .background(palette.text.copy(alpha = 0.12f)),
                            )
                        }
                        CastBubble(
                            member = member,
                            photo = photos[member.name],
                            focused = focusedCast == index,
                            onClick = { onCastClick(index) },
                        )
                    }
                }
            }
        }

        if (isSeries) {
            // 追剧面板：追剧点阵 + 本集放映票 + 更新节奏，全部本地数据，不发新请求。
            val name = cleanEpisodeName(episode?.name).ifBlank { cleanEpisodeName(episodeInfo?.name) }
            val record = progress?.takeIf { it.episodeIndex == episodeNumber }
            val waiting = episode == null && loading
            // 集数还没回来时用源站预估的总集数，点阵不空成 0/0。
            val seasonTotal = episodeCount.takeIf { it > 0 } ?: card.primary.episodeCount ?: 0
            val seen = watchedCount.coerceIn(0, seasonTotal.coerceAtLeast(0))
            val updateLine = remember(card.remark, card.updatedAt) {
                val at = card.updatedAt ?: 0L
                when {
                    card.remark.contains("完结") -> "已完结 · 全集可播"
                    at > 0L -> {
                        val minutes = (System.currentTimeMillis() - at) / 60_000L
                        when {
                            minutes < 60 -> "刚刚更新"
                            minutes < 24 * 60 -> "${minutes / 60} 小时前更新"
                            minutes < 30L * 24 * 60 -> "${minutes / (24 * 60)} 天前更新"
                            else -> card.remark.takeIf { it.isNotBlank() } ?: "全集可播"
                        }
                    }
                    else -> card.remark.takeIf { it.isNotBlank() } ?: "全集可播"
                }
            }
            // 与「演职员 / 同类接档」同款段落头：标题 + 计数 + 右侧一行状态。
            Row(Modifier.padding(top = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(
                    "追剧",
                    fontSize = 13.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = palette.text,
                )
                Text(
                    when {
                        waiting -> "  正在解析集数"
                        seasonTotal > 0 ->
                            "  $seen/$seasonTotal 集 · 还剩 ${(seasonTotal - seen).coerceAtLeast(0)} 集"
                        else -> "  等待集数"
                    },
                    fontSize = 10.5.sp,
                    color = palette.text3,
                    maxLines = 1,
                )
                Spacer(Modifier.weight(1f))
                Text(updateLine, fontSize = 10.sp, color = palette.text3, maxLines = 1)
            }
            Column(
                Modifier
                    .fillMaxWidth()
                    .padding(top = 8.dp)
                    .clip(RoundedCornerShape(14.dp))
                    .background(palette.surface)
                    .border(1.dp, palette.line, RoundedCornerShape(14.dp))
                    .padding(horizontal = 12.dp, vertical = 10.dp),
            ) {
                // 胶片刻度：一集一格。比一排圆点更贴合影院，也不会在 30 集时糊成一片。
                // 集数没到时也用预估总集数把刻度铺上：卡片高度不随数据变化，
                // 下面的「同类接档」不会在解析完之后往下跳一截。
                // 胶片刻度常驻 14dp：集数没回来时画一排空齿孔，
                // 数据到了原地变实心，卡片高度不随数据变化。
                if (seasonTotal > 0) {
                    EpisodeTicks(
                        total = seasonTotal,
                        watched = seen,
                        current = (episodeNumber - 1).coerceIn(0, seasonTotal - 1),
                    )
                } else {
                    Row(
                        Modifier.fillMaxWidth().height(14.dp),
                        horizontalArrangement = Arrangement.spacedBy(2.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        repeat(12) {
                            Box(
                                Modifier.weight(1f).fillMaxHeight(0.6f)
                                    .clip(RoundedCornerShape(1.dp))
                                    .background(palette.line.copy(alpha = 0.55f)),
                            )
                        }
                    }
                }
                Spacer(Modifier.height(9.dp))

                Row(Modifier.padding(top = 9.dp), verticalAlignment = Alignment.Top) {
                    // 本集剧照：TMDB 有就放一张 16:9 小图，没有就退回封面裁切。
                    val shot = episodeInfo?.still?.takeIf { it.isNotBlank() }
                        ?: fallbackStill?.takeIf { it.isNotBlank() }
                        ?: tmdb?.backdrops?.firstOrNull { it.isNotBlank() }
                        ?: tmdb?.poster?.takeIf { it.isNotBlank() }
                        ?: card.cover.takeIf { it.isNotBlank() }
                    val localShot = rememberRemoteImage(shot)
                    Box(
                        Modifier
                            .width(96.dp)
                            .aspectRatio(16f / 9f)
                            .clip(RoundedCornerShape(8.dp))
                            .background(palette.surface3)
                            .border(1.dp, palette.line, RoundedCornerShape(8.dp)),
                    ) {
                        if (localShot == null) {
                            val isDouban = shot?.contains("doubanio") == true
                            if (isDouban && card.cover.isNotBlank()) {
                                // 豆瓣图还没落盘：先用剧集封面顶上，别留一块灰。
                                AsyncImage(
                                    model = posterRequest(LocalContext.current, card.cover, 400, 225),
                                    contentDescription = null,
                                    contentScale = ContentScale.Crop,
                                    modifier = Modifier.fillMaxSize(),
                                )
                            } else {
                                Box(Modifier.fillMaxSize().skeletonBlock(palette, RoundedCornerShape(8.dp)))
                            }
                        } else {
                            AsyncImage(
                                model = localShot,
                                contentDescription = null,
                                contentScale = ContentScale.Crop,
                                modifier = Modifier.fillMaxSize(),
                            )
                        }
                }
                Spacer(Modifier.width(10.dp))
                Column(Modifier.weight(1f)) {
                    // 集号与集名合一行：省下来的高度全给简介。
                    if (waiting) {
                        SkeletonLine(palette, 180.dp, 10.dp)
                        SkeletonLine(palette, 240.dp, 8.dp, Modifier.padding(top = 7.dp))
                        SkeletonLine(palette, 180.dp, 8.dp, Modifier.padding(top = 5.dp))
                    } else {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(
                                listOfNotNull(
                                    if (episode == null) "正在解析本集" else "第${episodeNo(episodeNumber)}集",
                                    name.takeIf { it.isNotBlank() },
                                ).joinToString(" · "),
                                fontSize = 12.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = palette.text,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f, fill = false),
                            )
                            if (episode != null) {
                                Text(
                                    "本集",
                                    fontSize = 8.5.sp,
                                    color = palette.accent,
                                    modifier = Modifier
                                        .padding(start = 6.dp)
                                        .border(1.dp, palette.accent.copy(alpha = 0.6f), RoundedCornerShape(4.dp))
                                        .padding(horizontal = 4.dp, vertical = 1.dp),
                                )
                            }
                        }
                        // 本集简介给全，不截断也不再压成两行：左栏本来就能竖滚。
                        // 资料源没给就整行不留 —— 空占位和「没有简介」的提示语都比留白更像故障。
                        val episodeOverview = episodeInfo?.overview?.takeIf { it.isNotBlank() }
                        if (episodeOverview != null) {
                            Text(
                                episodeOverview,
                                fontSize = 10.sp,
                                lineHeight = 15.sp,
                                color = palette.text3,
                                modifier = Modifier.padding(top = 4.dp),
                            )
                        } else if (episode == null) {
                            Text(
                                "解析完成后显示本集标题与简介。",
                                fontSize = 10.sp,
                                lineHeight = 15.sp,
                                color = palette.text3,
                                modifier = Modifier.padding(top = 4.dp),
                            )
                        }
                        if (record != null && record.positionMs > 0) {
                            val percent = if (record.durationMs > 0) {
                                (record.positionMs.toFloat() / record.durationMs * 100).toInt().coerceIn(1, 99)
                            } else {
                                0
                            }
                            Text(
                                "上次看到 ${formatDuration(record.positionMs)}" +
                                    if (percent > 0) " · $percent%" else "",
                                fontSize = 9.5.sp,
                                color = palette.accent,
                                modifier = Modifier.padding(top = 4.dp),
                            )
                        }
                    }
                }
            }
            }
        }
        // 电影不再铺「影片资料」卡：导演 / 地区 / 语言 / 画质 / 来源都已经上移到 hero 的事实条，
        // 左轨只留演职员和同站热播，避免同一页出现两份一模一样的资料。

        // 同类接档放在最后：先看「关于这部片」（演职员 / 追剧 / 资料），再看「接下来看什么」。
        if (picks.isNotEmpty()) {
            Row(
                Modifier.padding(top = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    if (isSeries) "同类接档" else "同站热播",
                    fontSize = 13.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = palette.text,
                )
                Text(
                    "  同类型 ${picks.size} 部 ›",
                    fontSize = 10.5.sp,
                    color = palette.text3,
                )
                Spacer(Modifier.weight(1f))
                Text("OK 看详情", fontSize = 10.sp, color = palette.text3)
            }
            // 海报默认收起，只留标题行：三块同时铺开会超出左栏高度；焦点进来再展开，
            // 外层同时把左栏滚到底，展开的这一排正好落在视口里。
            if (focusedPick >= 0) {
                Row(
                    Modifier
                        .fillMaxWidth()
                        .height(112.dp)
                        .horizontalScroll(pickScrollState)
                        .padding(top = 9.dp),
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    picks.take(10).forEachIndexed { index, pick ->
                        LocalPickTile(
                            pick = pick,
                            focused = focusedPick == index,
                            onClick = { onPickClick(index) },
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun CastBubble(
    member: CastMember,
    photo: String?,
    focused: Boolean,
    onClick: () -> Unit,
) {
    val palette = LocalTvPalette.current
    val photoModel = rememberRemoteImage(photo)
    val scale by androidx.compose.animation.core.animateFloatAsState(
        targetValue = if (focused) 1.06f else 1f,
        animationSpec = tween(160),
        label = "castScale",
    )
    Column(
        Modifier
            .width(64.dp)
            .clip(RoundedCornerShape(12.dp))
            .background(if (focused) palette.accentSoft else Color.Transparent)
            .border(
                width = if (focused) 1.dp else 0.dp,
                color = if (focused) palette.accent.copy(alpha = 0.55f) else Color.Transparent,
                shape = RoundedCornerShape(12.dp),
            )
            .meClickable(onClick)
            .padding(vertical = 5.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Box(
            Modifier
                .size(56.dp)
                .graphicsLayer { scaleX = scale; scaleY = scale }
                .shadow(if (focused) 14.dp else 2.dp, CircleShape)
                .clip(CircleShape)
                // 没照片时不再按名字哈希随机上色：一排五个互不相干的色块最扎眼。
                // 统一用强调色的低透明度底 + 强调色首字，一排看过去是同一个体系。
                // 先合成到底色上：半透明会让后面的投影透出来，圆片边缘会露成多边形。
                .background(palette.accent.copy(alpha = 0.13f).compositeOver(palette.surface))
                .border(
                    width = if (focused) 2.dp else 1.dp,
                    color = if (focused) palette.accent else palette.line,
                    shape = CircleShape,
                ),
            contentAlignment = Alignment.Center,
        ) {
            // 首字常驻在最底层：头像还在下载（或下载失败）时至少有一个字，不会是灰圆。
            Text(
                member.name.take(1),
                fontSize = 19.sp,
                fontWeight = FontWeight.SemiBold,
                color = palette.accent,
            )
            if (photoModel != null) {
                AsyncImage(
                    model = photoModel,
                    contentDescription = member.name,
                    contentScale = ContentScale.Crop,
                    alignment = Alignment.TopCenter,
                    modifier = Modifier.fillMaxSize().clip(CircleShape),
                )
            }
        }
        Text(
            member.name,
            fontSize = 10.sp,
            fontWeight = if (focused) FontWeight.SemiBold else FontWeight.Medium,
            color = if (focused) palette.text else palette.text2,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            textAlign = TextAlign.Center,
            modifier = Modifier.padding(top = 6.dp, start = 3.dp, end = 3.dp),
        )
        Text(
            member.role,
            fontSize = 8.5.sp,
            color = if (focused) palette.accent else palette.text3,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/// 追剧刻度：一集一格，像胶片边缘的齿孔。已看实心、当前集高亮、未看留灰。
/// 集数太多时按比例采样到 30 格，不把左栏撑成一堵墙。
@Composable
private fun EpisodeTicks(total: Int, watched: Int, current: Int) {
    val palette = LocalTvPalette.current
    val slots = total.coerceIn(1, 30)
    val perSlot = total.toFloat() / slots
    val currentSlot = ((current + 1) / perSlot).toInt().coerceIn(0, slots - 1)
    Row(
        Modifier.fillMaxWidth().height(14.dp),
        horizontalArrangement = Arrangement.spacedBy(2.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        for (slot in 0 until slots) {
            val startEpisode = (slot * perSlot).toInt()
            val isCurrent = slot == currentSlot
            val seen = startEpisode < watched
            Box(
                Modifier
                    .weight(1f)
                    .fillMaxHeight(if (isCurrent) 1f else 0.6f)
                    .clip(RoundedCornerShape(1.dp))
                    .background(
                        when {
                            isCurrent -> palette.accent
                            seen -> palette.accent.copy(alpha = 0.45f)
                            else -> palette.line
                        },
                    ),
            )
        }
    }
}

/// 左栏「同站热播」小卡：没有演职员资料时占住这条轨道，点开走影院源内跳转。
@Composable
private fun LocalPickTile(
    pick: CinemaCard,
    focused: Boolean,
    onClick: () -> Unit,
) {
    val palette = LocalTvPalette.current
    val context = LocalContext.current
    Column(
        Modifier
            .width(64.dp)
            .clip(RoundedCornerShape(12.dp))
            .background(if (focused) palette.accentSoft else Color.Transparent)
            .border(
                width = if (focused) 1.dp else 0.dp,
                color = if (focused) palette.accent.copy(alpha = 0.55f) else Color.Transparent,
                shape = RoundedCornerShape(12.dp),
            )
            .meClickable(onClick)
            .padding(vertical = 5.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Box(
            Modifier
                .width(56.dp)
                .height(80.dp)
                .shadow(if (focused) 12.dp else 2.dp, RoundedCornerShape(6.dp))
                .clip(RoundedCornerShape(6.dp))
                .background(palette.surface3)
                .border(
                    width = if (focused) 2.dp else 1.dp,
                    color = if (focused) palette.accent else palette.line,
                    shape = RoundedCornerShape(6.dp),
                ),
        ) {
            if (pick.cover.isNotBlank()) {
                AsyncImage(
                    model = posterRequest(context, pick.cover, 112, 160),
                    contentDescription = pick.title,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }
        Text(
            pick.title,
            fontSize = 10.sp,
            fontWeight = if (focused) FontWeight.SemiBold else FontWeight.Medium,
            color = if (focused) palette.text else palette.text2,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            textAlign = TextAlign.Center,
            modifier = Modifier.padding(top = 6.dp, start = 3.dp, end = 3.dp),
        )
        Text(
            pick.metaLine.ifBlank { pick.remark },
            fontSize = 8.5.sp,
            color = if (focused) palette.accent else palette.text3,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

// ---------------------------------------------------------------- 选集

@Composable
private fun CastSkeleton() {
    val palette = LocalTvPalette.current
    Column(
        Modifier.width(64.dp).padding(vertical = 5.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Box(Modifier.size(56.dp).skeletonBlock(palette, CircleShape))
        Box(
            Modifier.padding(top = 7.dp).width(40.dp).height(7.dp)
                .skeletonBlock(palette, RoundedCornerShape(4.dp)),
        )
        Box(
            Modifier.padding(top = 4.dp).width(26.dp).height(6.dp)
                .skeletonBlock(palette, RoundedCornerShape(3.dp)),
        )
    }
}

@Composable
private fun SeriesPanel(
    chipScrollState: androidx.compose.foundation.ScrollState,
    chips: List<ChipData>,
    chipIndex: Int,
    chipFocused: Boolean,
    onChip: (Int) -> Unit,
    loading: Boolean,
    expectedCount: Int,
    error: String?,
    /// 空态标题：普通源是「这个源没有可播放的集数」，资料卡是「站内暂时没有可播源」。
    emptyTitle: String = "这个源没有可播放的集数",
    episodes: List<CatalogEpisode>,
    page: List<Int>,
    columns: Int,
    pageIndex: Int,
    pageCount: Int,
    cursor: Int,
    focused: Boolean,
    recordIndex: Int?,
    recordPercent: Float,
    seasonLabel: String?,
    cover: String,
    /// 较上次打开新更了几集：0 = 没有。选集标题后面显示胶囊，新集卡右上角标「新」。
    newSince: Int = 0,
    stillOf: (Int) -> String?,
    titleOf: (Int) -> String,
    onPick: (Int) -> Unit,
    gridState: LazyListState,
    modifier: Modifier = Modifier,
) {
    val palette = LocalTvPalette.current
    // 选集骨架同样晚 250ms 再出现：进详情时集数常常已经在缓存里，
    // 先闪一片胶片占位再换成真卡，比空等 250ms 难看得多。
    var skeletonShown by remember(loading) { mutableStateOf(false) }
    LaunchedEffect(loading) {
        if (!loading) {
            skeletonShown = false
            return@LaunchedEffect
        }
        delay(250)
        if (loading) skeletonShown = true
    }
    Column(modifier) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("选集", fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = palette.text)
            Text(
                // 提示并进这一行：加载态不再单独多出一行，骨架和真实网格从同一高度开始。
                if (loading) {
                    "  正在解析集数" + (expectedCount.takeIf { it > 0 }?.let { " · 预估 $it 集" } ?: "") +
                        (recordIndex?.takeIf { it > 0 }?.let { " · 解析完自动播 第${episodeNo(it)}集" }
                            ?: " · 好了自动开始")
                } else {
                    "  共 ${episodes.size} 集" +
                        (seasonLabel?.let { " · $it" } ?: "") +
                        (if (pageCount > 1) " · 第 ${pageIndex + 1}/$pageCount 段" else "") +
                        (recordIndex?.takeIf { it > 0 }?.let { " · 已看 $it 集" } ?: "")
                },
                fontSize = 10.5.sp,
                color = palette.text3,
            )
            if (!loading && newSince > 0) {
                Text(
                    "较上次打开 +$newSince 集",
                    fontSize = 9.5.sp,
                    color = palette.accent,
                    maxLines = 1,
                    modifier = Modifier
                        .padding(start = 8.dp)
                        .border(1.dp, palette.accent.copy(alpha = 0.55f), RoundedCornerShape(999.dp))
                        .padding(horizontal = 6.dp, vertical = 1.dp),
                )
            }
            Spacer(Modifier.weight(1f))
            // 季 / 分段 / 跳集跟标题同一行右对齐：单独占一行时只剩一个胶囊，看着像掉队了。
            if (chips.isNotEmpty()) {
                Row(
                    Modifier.padding(start = 12.dp).horizontalScroll(chipScrollState),
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    chips.forEachIndexed { index, chip ->
                        DetailPill(
                            label = chip.label,
                            chosen = chip.chosen,
                            focused = chipFocused && chipIndex == index,
                            onClick = { onChip(index) },
                        )
                    }
                }
            }
        }
        when {
            loading -> {
                // 宽限期内什么都不铺：缓存命中时这一屏根本不该出现占位。
                if (skeletonShown) {
                // 与真实选集墙同构：两行五列、同样 16:9、同样集号/标题/时长的位置，
                // 只把影像和文字换成长条占位，数据一到不位移。
                Column(
                    // 和真实网格同一个起始高度（真实网格是 padding(top = 6.dp)）。
                    Modifier.fillMaxWidth().padding(top = 6.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    repeat(2) { row ->
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            repeat(columns) { column ->
                                EpisodeSkeleton(
                                    queued = row == 0 && column == 0,
                                    // 没有观看记录时默认从第 1 集排队，和主按钮一致。
                                    queueIndex = recordIndex?.takeIf { it > 0 } ?: 1,
                                    modifier = Modifier.weight(1f),
                                )
                            }
                        }
                    }
                }
                }
            }
            episodes.isEmpty() -> {
                Column(Modifier.fillMaxWidth().padding(top = 18.dp)) {
                    Text(emptyTitle, fontSize = 12.sp, color = palette.text)
                    Text(
                        error ?: "左右切换上面的来源，或换一部片。",
                        fontSize = 10.5.sp,
                        color = palette.text3,
                        modifier = Modifier.padding(top = 4.dp),
                    )
                }
            }
            else -> LazyColumn(
                state = gridState,
                // 3 行 × 6 列：行距收到 6dp，正好把信息卡下半截填满。
                modifier = Modifier.fillMaxWidth().weight(1f).padding(top = 6.dp),
                contentPadding = PaddingValues(bottom = 6.dp),
            ) {
                items((page.size + columns - 1) / columns) { row ->
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        for (column in 0 until columns) {
                            val index = page.getOrNull(row * columns + column)
                            if (index == null) {
                                Spacer(Modifier.weight(1f))
                            } else {
                                EpisodeTile(
                                    index = index,
                                    title = titleOf(index),
                                    still = stillOf(index),
                                    isNew = newSince > 0 && index + 1 > episodes.size - newSince,
                                    focused = focused && index == cursor,
                                    watchedPercent = when {
                                        recordIndex == null || recordIndex <= 0 -> null
                                        index + 1 == recordIndex -> recordPercent
                                        index + 1 < recordIndex -> 1f
                                        else -> null
                                    },
                                    cover = cover,
                                    onClick = { onPick(index) },
                                    modifier = Modifier.weight(1f),
                                )
                            }
                        }
                    }
                    Spacer(Modifier.height(6.dp))
                }
            }
        }
    }
}

// ---------------------------------------------------------------- 电影

@Composable
private fun MoviePanel(
    chipScrollState: androidx.compose.foundation.ScrollState,
    chips: List<ChipData>,
    chipIndex: Int,
    chipFocused: Boolean,
    onChip: (Int) -> Unit,
    works: List<TvTmdbPeople.Work>,
    loading: Boolean,
    /// 推荐来源：TMDB 相似 / TMDB 同系列 / 豆瓣推荐 / 站内同类型。空串表示一路都没拿到。
    sourceLabel: String,
    cursor: Int,
    focused: Boolean,
    workState: LazyListState,
    onWorkClick: (Int) -> Unit,
    /// 光标停到某部推荐片时才回查影院源：有来源就标「站内可播」，没有就标「仅资料」。
    onCheckAvailable: suspend (String) -> Boolean,
    modifier: Modifier = Modifier,
) {
    val palette = LocalTvPalette.current
    Column(modifier) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                "推荐",
                fontSize = 13.sp,
                fontWeight = FontWeight.SemiBold,
                color = palette.text,
            )
            Text(
                when {
                    sourceLabel.isBlank() -> "  站内暂无同类型推荐"
                    loading -> "  正在聚合"
                    else -> "  $sourceLabel · ${works.size} 部"
                },
                fontSize = 10.5.sp,
                color = palette.text3,
            )
            Spacer(Modifier.weight(1f))
            Row(
                Modifier.padding(start = 12.dp).horizontalScroll(chipScrollState),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                chips.forEachIndexed { index, chip ->
                    DetailPill(
                        label = chip.label,
                        chosen = chip.chosen,
                        focused = chipFocused && chipIndex == index,
                        onClick = { onChip(index) },
                    )
                }
            }
        }
        when {
            loading -> Column(Modifier.fillMaxWidth().padding(top = 10.dp)) {
                Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                    repeat(5) { WorkSkeleton() }
                }
                Row(
                    Modifier.padding(top = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Box(Modifier.size(6.dp).clip(CircleShape).background(palette.accent))
                    Text("正在按类型聚合同类片…", fontSize = 10.sp, color = palette.text3)
                }
            }
            works.isEmpty() -> Column(Modifier.fillMaxWidth().padding(top = 16.dp)) {
                Text("暂时没有可推荐的片", fontSize = 12.sp, color = palette.text)
                Text(
                    if (sourceLabel.isNotBlank()) {
                        "换一个类型再看，或稍后回来：推荐会按热度自动补上。"
                    } else {
                        "换一个类型再看，或稍后回来。"
                    },
                    fontSize = 10.5.sp,
                    color = palette.text3,
                    modifier = Modifier.padding(top = 4.dp),
                )
            }
            else -> LazyRow(
                state = workState,
                modifier = Modifier.fillMaxWidth().padding(top = 10.dp),
                horizontalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                itemsIndexed(works.take(24)) { index, work ->
                    WorkTile(
                        work = work,
                        focused = focused && index == cursor,
                        onCheckAvailable = onCheckAvailable,
                        onClick = { onWorkClick(index) },
                    )
                }
            }
        }
    }
}

@Composable
private fun WorkSkeleton() {
    val palette = LocalTvPalette.current
    Column(Modifier.width(150.dp)) {
        Box(
            Modifier.width(150.dp).height(172.dp)
                .skeletonBlock(palette, RoundedCornerShape(10.dp)),
        )
        Box(
            Modifier.padding(top = 8.dp).width(96.dp).height(9.dp)
                .skeletonBlock(palette, RoundedCornerShape(5.dp)),
        )
        Box(
            Modifier.padding(top = 5.dp).width(52.dp).height(7.dp)
                .skeletonBlock(palette, RoundedCornerShape(4.dp)),
        )
    }
}

@Composable
private fun WorkTile(
    work: TvTmdbPeople.Work,
    focused: Boolean,
    onCheckAvailable: suspend (String) -> Boolean,
    onClick: () -> Unit,
) {
    val palette = LocalTvPalette.current
    // 豆瓣推荐的海报要带 Referer，统一走 rememberRemoteImage。
    val posterModel = rememberRemoteImage(work.poster)
    // 只有光标停上来时才回查影院源，避免一屏 24 张卡片同时发请求。
    var available by remember(work.title) { mutableStateOf<Boolean?>(null) }
    LaunchedEffect(focused) {
        if (focused && available == null) {
            available = runCatching { onCheckAvailable(work.title) }.getOrNull()
        }
    }
    Column(Modifier.width(150.dp).meClickable(onClick)) {
        Box(
            Modifier
                .width(150.dp)
                .height(172.dp)
                .clip(RoundedCornerShape(10.dp))
                .background(palette.surface3)
                .border(
                    if (focused) 2.dp else 1.dp,
                    if (focused) palette.accent else palette.line,
                    RoundedCornerShape(10.dp),
                ),
        ) {
            if (posterModel != null) {
                AsyncImage(
                    model = posterModel,
                    contentDescription = work.title,
                    contentScale = ContentScale.Crop,
                    alignment = Alignment.TopCenter,
                    modifier = Modifier.fillMaxSize(),
                )
            }
            Box(
                Modifier.fillMaxSize().background(
                    Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.74f))),
                ),
            )
            work.year?.let {
                Text(
                    it.toString(),
                    fontSize = 9.sp,
                    color = Color.White,
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .padding(7.dp)
                        .background(Color.Black.copy(alpha = 0.45f), RoundedCornerShape(4.dp))
                        .padding(horizontal = 5.dp, vertical = 1.dp),
                )
            }
            work.rating?.let {
                Text(
                    String.format(java.util.Locale.US, "★ %.1f", it),
                    fontSize = 10.sp,
                    fontWeight = FontWeight.Bold,
                    color = Color.White,
                    modifier = Modifier.align(Alignment.BottomStart).padding(8.dp),
                )
            }
        }
        Text(
            work.title,
            fontSize = 11.sp,
            fontWeight = FontWeight.SemiBold,
            color = if (focused) palette.accent else palette.text,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.padding(top = 6.dp),
        )
        Text(
            when (available) {
                true -> "站内可播"
                false -> "仅资料"
                null -> if (work.kind == "tv") "剧集" else "电影"
            },
            fontSize = 9.5.sp,
            color = when (available) {
                true -> palette.ok
                false -> palette.text3
                null -> palette.text3
            },
            modifier = Modifier.padding(top = 2.dp),
        )
    }
}

// ---------------------------------------------------------------- 单集卡

/// 解析中的单集卡：形状、圆角、角标、标题行都跟 EpisodeTile 对齐，
/// 只有影像是微光占位；排队的那一格用强调色描边 + 真集号 + 播放键。
@Composable
private fun EpisodeSkeleton(
    queued: Boolean,
    queueIndex: Int?,
    modifier: Modifier = Modifier,
) {
    val palette = LocalTvPalette.current
    val shape = RoundedCornerShape(10.dp)
    Box(modifier.aspectRatio(16f / 9f).skeletonBlock(palette, shape)) {
        if (queued) {
            Box(Modifier.fillMaxSize().background(palette.bg.copy(alpha = 0.38f)))
            Box(Modifier.fillMaxSize().border(1.dp, palette.accent, shape))
            Box(
                Modifier.align(Alignment.Center).size(28.dp).clip(CircleShape)
                    .background(Color.White.copy(alpha = 0.92f)),
                contentAlignment = Alignment.Center,
            ) {
                Text("▶", fontSize = 10.sp, color = Color(0xFF0B0C10))
            }
            Text(
                "首选",
                fontSize = 8.5.sp,
                color = palette.accent,
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .padding(8.dp)
                    .background(palette.accentSoft, RoundedCornerShape(999.dp))
                    .border(1.dp, palette.accent, RoundedCornerShape(999.dp))
                    .padding(horizontal = 5.dp, vertical = 1.dp),
            )
        }
        if (queued && queueIndex != null) {
            Text(
                "第${episodeNo(queueIndex)}集",
                fontSize = 9.sp,
                fontWeight = FontWeight.Bold,
                color = palette.accent,
                modifier = Modifier
                    .padding(8.dp)
                    .background(palette.accentSoft, RoundedCornerShape(5.dp))
                    .border(1.dp, palette.accent, RoundedCornerShape(5.dp))
                    .padding(horizontal = 5.dp, vertical = 1.dp),
            )
        } else {
            Box(
                Modifier.padding(8.dp).width(38.dp).height(14.dp)
                    .skeletonBlock(palette, RoundedCornerShape(5.dp)),
            )
        }
        // 卡面只留集名：单集简介在左栏「追剧」卡里已经能看全，横排卡再压一行灰字只是噪音。
        Column(
            Modifier.align(Alignment.BottomStart).fillMaxWidth().padding(9.dp),
        ) {
            Box(Modifier.fillMaxWidth(0.56f).height(8.dp).skeletonBlock(palette, RoundedCornerShape(4.dp)))
        }
    }
}

@Composable
private fun EpisodeTile(
    index: Int,
    title: String,
    still: String?,
    focused: Boolean,
    watchedPercent: Float?,
    cover: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    /// 这次打开才发现的新集：右上角标一个「新」。
    isNew: Boolean = false,
) {
    val palette = LocalTvPalette.current
    val context = LocalContext.current
    // 封面请求必须 remember：每帧新建 ImageRequest 会让 Coil 不断取消重来，
    // 表现就是「图闪过一下又没了」。底层是渐变，加载失败也不会露出纯灰块。
    val coverModel = remember(cover) {
        if (cover.isBlank()) null else posterRequest(context, cover, 400, 225)
    }
    val tileHue = ((index * 47) % 360).toFloat()
    Box(
        modifier
            .aspectRatio(16f / 9f)
            .clip(RoundedCornerShape(10.dp))
            .background(
                Brush.linearGradient(
                    listOf(
                        Color.hsv(tileHue, 0.28f, 0.30f),
                        Color.hsv((tileHue + 40f) % 360f, 0.34f, 0.14f),
                    ),
                ),
            )
            .border(
                if (focused) 2.dp else 1.dp,
                if (focused) palette.accent else palette.line,
                RoundedCornerShape(10.dp),
            )
            .meClickable(onClick),
    ) {
        when {
            !still.isNullOrBlank() -> {
                // 豆瓣剧照要带 Referer：落本地后再画。没落盘完成时先退回剧集封面，
                // 不能画成一块空灰 —— 一页 30 集同时下载，空白会持续好几秒。
                val model = rememberRemoteImage(still)
                if (index == 0) {
                    LaunchedEffect(still, cover, model) {
                        TvDiag.add(
                            "选集图",
                            "tile0 still=${still?.take(64) ?: "-"} ok=${model != null} cover=${cover.take(48)}",
                        )
                    }
                }
                when {
                    model != null -> AsyncImage(
                        model = model,
                        contentDescription = null,
                        contentScale = ContentScale.Crop,
                        alignment = Alignment.TopCenter,
                        modifier = Modifier.fillMaxSize(),
                        onSuccess = {
                            if (index == 0) TvDiag.add("选集图", "剧照画上去了")
                        },
                        onError = {
                            if (index == 0) {
                                TvDiag.add("选集图", "剧照解码失败：${it.result.throwable.message ?: "unknown"}")
                            }
                        },
                    )
                    coverModel != null -> AsyncImage(
                        model = coverModel,
                        contentDescription = null,
                        contentScale = ContentScale.Crop,
                        // 横图居中裁；竖版也能露出人物主体，不再只剩头顶一条。
                        alignment = Alignment.Center,
                        modifier = Modifier.fillMaxSize(),
                        onSuccess = {
                            if (index == 0) TvDiag.add("选集图", "兜底封面加载成功")
                        },
                        onError = {
                            if (index == 0) {
                                TvDiag.add(
                                    "选集图",
                                    "兜底封面失败：${it.result.throwable.message ?: "unknown"}",
                                )
                            }
                        },
                    )
                    else -> {
                        // 兜底：连封面都没有时给一块渐变，不留纯色空块。
                        val hue = ((index * 47) % 360).toFloat()
                        Box(
                            Modifier.fillMaxSize().background(
                                Brush.linearGradient(
                                    listOf(
                                        Color.hsv(hue, 0.30f, 0.34f),
                                        Color.hsv((hue + 40f) % 360f, 0.36f, 0.16f),
                                    ),
                                ),
                            ),
                        )
                    }
                }
            }
            coverModel != null -> AsyncImage(
                model = coverModel,
                contentDescription = null,
                contentScale = ContentScale.Crop,
                // 竖版海报裁成 16:9 时居中取人物主体，顶部对齐只会露出深色的一条。
                alignment = Alignment.Center,
                modifier = Modifier.fillMaxSize(),
                onSuccess = {
                    if (index == 0) TvDiag.add("选集图", "封面画上去了")
                },
                onError = {
                    if (index == 0) {
                        TvDiag.add("选集图", "封面解码失败：${it.result.throwable.message ?: "unknown"}")
                    }
                },
            )
            else -> {
                val hue = ((index * 47) % 360).toFloat()
                Box(
                    Modifier.fillMaxSize().background(
                        Brush.linearGradient(
                            listOf(
                                Color.hsv(hue, 0.30f, 0.34f),
                                Color.hsv((hue + 40f) % 360f, 0.36f, 0.16f),
                            ),
                        ),
                    ),
                )
            }
        }
        Box(
            Modifier.matchParentSize().background(
                Brush.verticalGradient(
                    listOf(Color.Transparent, Color.Black.copy(alpha = 0.82f)),
                    0.35f,
                ),
            ),
        )
        Text(
            "第${episodeNo(index + 1)}集",
            fontSize = 9.5.sp,
            fontWeight = FontWeight.SemiBold,
            color = Color(0xFF0B0C10),
            modifier = Modifier
                .align(Alignment.TopStart)
                .padding(7.dp)
                .background(Color.White.copy(alpha = 0.92f), RoundedCornerShape(5.dp))
                .padding(horizontal = 5.dp, vertical = 1.dp),
        )
        if (title.isNotBlank()) {
            // 集卡只画集名一行；简介留给左栏，标题也不再折行。
            Text(
                title,
                fontSize = 11.sp,
                fontWeight = FontWeight.SemiBold,
                color = Color.White,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier
                    .align(Alignment.BottomStart).fillMaxWidth()
                    .padding(horizontal = 8.dp, vertical = 6.dp),
            )
        }
        if (watchedPercent != null) {
            if (watchedPercent < 0.99f) {
                Text(
                    "看到 ${(watchedPercent * 100).toInt()}%",
                    fontSize = 9.sp,
                    color = Color.White,
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .padding(7.dp)
                        .background(Color.Black.copy(alpha = 0.52f), RoundedCornerShape(999.dp))
                        .padding(horizontal = 6.dp, vertical = 0.5.dp),
                )
            }
            Box(
                Modifier
                    .align(Alignment.BottomCenter)
                    .fillMaxWidth()
                    .height(3.dp)
                    .background(Color.White.copy(alpha = 0.22f)),
            ) {
                Box(
                    Modifier
                        .fillMaxWidth(watchedPercent.coerceIn(0f, 1f))
                        .fillMaxHeight()
                        .background(palette.accent),
                )
            }
        }
        if (isNew) {
            Text(
                "新",
                fontSize = 9.sp,
                fontWeight = FontWeight.SemiBold,
                color = Color(0xFF0B0C10),
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .padding(7.dp)
                    .background(palette.accent, RoundedCornerShape(5.dp))
                    .padding(horizontal = 5.dp, vertical = 1.dp),
            )
        }
        if (focused) {
            Box(
                Modifier.align(Alignment.Center).size(34.dp).clip(CircleShape)
                    .background(Color.White.copy(alpha = 0.94f)),
                contentAlignment = Alignment.Center,
            ) {
                Text("▶", fontSize = 12.sp, color = Color(0xFF0B0C10))
            }
        }
    }
}

// ---------------------------------------------------------------- 通用件

@Composable
private fun DetailPill(
    label: String,
    chosen: Boolean,
    focused: Boolean,
    onClick: () -> Unit,
) {
    val palette = LocalTvPalette.current
    Text(
        label,
        fontSize = 10.5.sp,
        fontWeight = if (chosen || focused) FontWeight.SemiBold else FontWeight.Normal,
        color = when {
            focused -> palette.accentInk
            chosen -> palette.accent
            else -> palette.text2
        },
        modifier = Modifier
            .background(
                when {
                    focused -> palette.accent
                    chosen -> palette.accentSoft
                    else -> palette.surface2
                },
                RoundedCornerShape(8.dp),
            )
            .border(
                if (focused) 2.dp else 1.dp,
                when {
                    focused || chosen -> palette.accent
                    else -> palette.line
                },
                RoundedCornerShape(8.dp),
            )
            .meClickable(onClick)
            .padding(horizontal = 9.dp, vertical = 4.dp),
    )
}

private fun compactCount(value: Int): String =
    if (value >= 10_000) String.format(java.util.Locale.US, "%.1f 万", value / 10_000f) else "%,d".format(value)

/// 评分牌：平台与分数放在同一行——左边品牌色小牌，中间一道细光，右边大字分数，下面一行人数。
/// 上下两块并排时压矮一档，字号两档一致，避免两块高度不一致把后面顶歪。
@Composable
private fun RatingBadge(
    label: String,
    color: Color,
    score: Double,
    votes: Int?,
    comments: Int?,
    width: Dp,
    compact: Boolean = false,
    /// 上下两牌并排展示时压矮一档：110dp 的槽位要同时放得下两块。
    dense: Boolean = false,
    modifier: Modifier = Modifier,
) {
    Column(
        modifier
            .width(width)
            .clip(RoundedCornerShape(10.dp))
            .background(color.copy(alpha = if (compact) 0.10f else 0.14f))
            .border(1.dp, color.copy(alpha = if (compact) 0.26f else 0.42f), RoundedCornerShape(10.dp))
            .padding(horizontal = 7.dp, vertical = if (dense) 3.dp else 4.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            // 平台牌：品牌色的小胶囊，和右边的分数一眼分得开。
            Box(
                Modifier
                    .clip(RoundedCornerShape(5.dp))
                    .background(color.copy(alpha = 0.20f))
                    .border(1.dp, color.copy(alpha = 0.48f), RoundedCornerShape(5.dp))
                    .padding(horizontal = 4.dp, vertical = 1.dp),
            ) {
                Text(
                    label,
                    fontSize = if (dense) 10.sp else 10.5.sp,
                    lineHeight = if (dense) 12.sp else 13.sp,
                    letterSpacing = 0.3.sp,
                    color = color,
                    maxLines = 1,
                )
            }
            Spacer(Modifier.width(5.dp))
            // 中间一道细光：把「平台」和「分数」分开，比一条实线轻。
            Box(
                Modifier
                    .width(1.dp)
                    .height(if (dense) 11.dp else 14.dp)
                    .background(
                        Brush.verticalGradient(
                            listOf(Color.Transparent, color.copy(alpha = 0.55f), Color.Transparent),
                        ),
                    ),
            )
            Spacer(Modifier.width(5.dp))
            Text(
                String.format(java.util.Locale.US, "%.1f", score),
                fontSize = if (dense) 18.sp else 22.sp,
                lineHeight = if (dense) 20.sp else 24.sp,
                fontWeight = FontWeight.Bold,
                color = if (compact) Color.White.copy(alpha = 0.88f) else Color.White,
                maxLines = 1,
            )
        }
        Text(
            listOfNotNull(
                votes?.let { "${compactCount(it)} 人" },
                comments?.let { "${compactCount(it)} 短评" },
            ).joinToString(" · ").ifBlank { "评分" },
            fontSize = 9.5.sp,
            lineHeight = 12.sp,
            color = Color.White.copy(alpha = 0.60f),
            maxLines = 1,
            modifier = Modifier.padding(top = if (dense) 1.dp else 2.dp),
        )
    }
}

/// 集号统一成「第N集」，N 用阿拉伯数字：和设计稿一致，三位数也不会把卡片撑开。
private fun episodeNo(value: Int): String = if (value > 0) value.toString() else "1"

/// 源站集名常是「第 4 集」「EP04」：去掉编号只留真正的标题。
private fun cleanEpisodeName(raw: String?): String {
    val text = raw?.trim().orEmpty()
    if (text.isEmpty()) return ""
    // 纯数字的集名（源站常见「01」「02」）没有信息量，直接当没有标题。
    if (text.matches(Regex("""\d{1,4}"""))) return ""
    return text
        .replace(Regex("""(?i)^(第\s*[0-9一二三四五六七八九十百]+\s*[集话]|E\s*P?\s*\d+|S\d+\s*E\d+)\s*[·:：\-]?\s*"""), "")
        .trim()
}

private fun episodeDisplayTitle(sourceName: String?, tmdbName: String?): String {
    val source = cleanEpisodeName(sourceName)
    if (source.isNotBlank()) return source
    return cleanEpisodeName(tmdbName)
}

/// 资料丰富度（满分约 100）：只比「源站能给的」——简介、演职员、集名、图、基础字段、可播性。
/// 豆瓣 / TMDB 的资料跟换哪个源无关，所以不参与打分，否则换来换去分都一样。
private fun richness(detail: CatalogDetail): Int {
    var score = 0
    val synopsis = detail.synopsis.trim()
    if (synopsis.isNotEmpty()) {
        score += 20
        if (synopsis.length >= 60) score += 6
        if (synopsis.length >= 200) score += 6
    }
    val people = detail.facts
        .filter { it.label == "主演" || it.label == "演员" || it.label == "导演" }
        .sumOf { fact -> fact.value.split('、', '/', ',', '，', '|').count { it.isNotBlank() } }
    score += minOf(people, 8) * 3
    if (detail.episodes.isNotEmpty()) {
        val named = detail.episodes.count { cleanEpisodeName(it.name).isNotBlank() }
        score += 6 + named * 12 / detail.episodes.size
    }
    if (detail.item.coverURL.isNotBlank()) score += 6
    if (detail.backdropURL.isNotBlank() || detail.stills.isNotEmpty()) score += 6
    val labels = detail.facts.map { it.label }.toSet()
    score += listOf("地区", "语言", "年份", "片长").count { it in labels } * 2
    if ("类型" in labels || detail.tags.isNotEmpty()) score += 2
    // 可播性：集数 > 0 并且详情确实解析成功，各 6 分。
    if (detail.episodes.isNotEmpty()) score += 12
    return score
}

private fun digitOf(key: Key): String? {
    val code = key.nativeKeyCode
    return if (code in 7..16) (code - 7).toString() else null
}

private data class PlayRequest(
    val hit: CinemaHit,
    val episode: CatalogEpisode,
    val index: Int,
    val startMs: Long,
    val attempt: Int,
)

private data class DetailAction(
    val label: String,
    val icon: String,
    val primary: Boolean = false,
    val run: () -> Unit,
)

private data class ChipData(val label: String, val chosen: Boolean, val run: () -> Unit)

private data class SeasonBlock(val number: Int, val label: String, val indices: List<Int>)

private fun seasonBlocks(episodes: List<CatalogEpisode>): List<SeasonBlock> {
    if (episodes.size < 2) return emptyList()
    val numbers = episodes.map { seasonNumberOf(it.name.orEmpty()) }
    if (numbers.count { it != null } * 2 < episodes.size) return emptyList()
    val distinct = numbers.filterNotNull().distinct()
    if (distinct.size <= 1) return emptyList()
    val blocks = LinkedHashMap<Int, MutableList<Int>>()
    var last: Int? = null
    numbers.forEachIndexed { index, number ->
        val season = number ?: last ?: distinct.first()
        last = season
        blocks.getOrPut(season) { mutableListOf() }.add(index)
    }
    return blocks.entries.sortedBy { it.key }.map { (season, indices) ->
        SeasonBlock(season, "第 $season 季", indices)
    }
}

/// 按日期命名的片单（`20221102期` / `2022-11-02` / `2022年11月2日`）按年份分组。
/// 返回 null 表示这不是日期片单，调用方继续用「1–50 / 51–100」分页。
/// 每组内部的顺序保持源站原始顺序，只把「最近的年份」放到最前面。
private fun yearBlocks(visible: List<Int>, episodes: List<CatalogEpisode>): List<Pair<Int, List<Int>>>? {
    if (visible.size < 30) return null
    val dated = visible.mapNotNull { index ->
        episodeYear(episodes.getOrNull(index)?.name.orEmpty())?.let { index to it }
    }
    // 不到八成带日期就当成普通分集，别把「第 12 期」误当成年份。
    if (dated.size * 10 < visible.size * 8) return null
    val years = dated.map { it.second }.distinct()
    if (years.size < 2) return null
    return years.sortedDescending().map { year ->
        year to dated.filter { it.second == year }.map { it.first }
    }
}

/// 日期片单没有观看记录时的落点：最新年份里的最新一集。
/// 返回 null 表示不是日期片单，调用方沿用原来的「第 1 集」。
private fun datedLanding(episodes: List<CatalogEpisode>): Int? {
    if (seasonBlocks(episodes).isNotEmpty()) return null
    return yearBlocks(episodes.indices.toList(), episodes)?.firstOrNull()?.second?.lastOrNull()
}

private fun episodeYear(name: String): Int? {
    // 20221102 / 2022-11-02 / 2022.11.2 / 2022年11月2日：年月日齐全才算。
    Regex("((?:19|20)\\d{2})(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\\d|3[01])")
        .find(name)?.groupValues?.getOrNull(1)?.toIntOrNull()?.let { return it }
    Regex("((?:19|20)\\d{2})\\s*[-/.年]\\s*(?:0?[1-9]|1[0-2])")
        .find(name)?.groupValues?.getOrNull(1)?.toIntOrNull()?.let { return it }
    return null
}

private fun seasonNumberOf(name: String): Int? {
    Regex("(?i)\\bS(\\d{1,2})\\s*E\\d{1,4}\\b")
        .find(name)?.groupValues?.getOrNull(1)?.toIntOrNull()?.let { return it }
    Regex("第\\s*([0-9]{1,2}|[一二三四五六七八九十]{1,3})\\s*季")
        .find(name)?.groupValues?.getOrNull(1)?.let { return chineseNumber(it) }
    Regex("(?i)season\\s*(\\d{1,2})")
        .find(name)?.groupValues?.getOrNull(1)?.toIntOrNull()?.let { return it }
    return null
}

private fun chineseNumber(raw: String): Int? {
    raw.toIntOrNull()?.let { return it }
    val digits = mapOf(
        '一' to 1, '二' to 2, '三' to 3, '四' to 4,
        '五' to 5, '六' to 6, '七' to 7, '八' to 8, '九' to 9,
    )
    return when {
        raw == "十" -> 10
        raw.length == 3 && raw[1] == '十' ->
            (digits[raw[0]] ?: return null) * 10 + (digits[raw[2]] ?: return null)
        raw.length == 2 && raw[0] == '十' -> 10 + (digits[raw[1]] ?: return null)
        raw.length == 2 && raw[1] == '十' -> (digits[raw[0]] ?: return null) * 10
        raw.length == 1 -> digits[raw[0]]
        else -> null
    }
}

/// 源站「类型」那一行拆成标签：动作 / 犯罪 / 悬疑。
private fun castGenres(detail: CatalogDetail?): List<String> =
    detail?.facts.orEmpty()
        .firstOrNull { it.label == "类型" }
        ?.value
        ?.split('/', '、', '，', ',')
        ?.map { it.trim() }
        ?.filter { it.isNotEmpty() }
        .orEmpty()

/// TMDB 在部分条目上只给英文类型（`Sci-Fi & Fantasy`），和中文类型混排很突兀。
/// 常见工种的一张对照表，查不到就原样显示 —— 宁可有英文，也不瞎翻。
private val GENRE_ZH = mapOf(
    "action" to "动作",
    "action & adventure" to "动作冒险",
    "adventure" to "冒险",
    "animation" to "动画",
    "comedy" to "喜剧",
    "crime" to "犯罪",
    "documentary" to "纪录",
    "drama" to "剧情",
    "family" to "家庭",
    "fantasy" to "奇幻",
    "history" to "历史",
    "horror" to "恐怖",
    "kids" to "儿童",
    "music" to "音乐",
    "mystery" to "悬疑",
    "news" to "新闻",
    "reality" to "真人秀",
    "romance" to "爱情",
    "science fiction" to "科幻",
    "sci-fi & fantasy" to "科幻奇幻",
    "soap" to "肥皂剧",
    "talk" to "脱口秀",
    "thriller" to "惊悚",
    "tv movie" to "电视电影",
    "war" to "战争",
    "war & politics" to "战争政治",
    "western" to "西部",
)

private fun genreLabel(raw: String): String {
    val text = raw.trim()
    if (text.isEmpty()) return text
    // 已经是中文（或含中文）就不动：豆瓣 / 源站给的就是中文。
    if (text.any { it in '\u4e00'..'\u9fff' }) return text
    return GENRE_ZH[text.lowercase()] ?: text
}

@Composable
private fun JumpPanel(buffer: String, total: Int, onCancel: () -> Unit) {
    val palette = LocalTvPalette.current
    Box(
        Modifier
            .fillMaxSize()
            .background(Color.Black.copy(alpha = 0.6f))
            .meClickable(onCancel),
        contentAlignment = Alignment.Center,
    ) {
        Column(
            Modifier
                .background(palette.surface, RoundedCornerShape(14.dp))
                .border(1.dp, palette.line, RoundedCornerShape(14.dp))
                .padding(22.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Text("跳到第几集", fontSize = 12.sp, color = palette.text3)
            Text(
                buffer.ifBlank { "—" },
                fontSize = 34.sp,
                fontWeight = FontWeight.Bold,
                color = palette.accent,
                modifier = Modifier.padding(vertical = 8.dp),
            )
            Text("数字键输入 · OK 起播 · 返回取消（共 $total 集）", fontSize = 9.sp, color = palette.text3)
        }
    }
}

/// 多支预告 / 花絮的选择面板：豆瓣一次给好几支时，先在列表里挑一支再播。
@Composable
private fun TrailerPanel(
    title: String,
    trailers: List<TvDouban.Trailer>,
    onPick: (String) -> Unit,
    onCancel: () -> Unit,
) {
    val palette = LocalTvPalette.current
    var cursor by remember(trailers) { mutableIntStateOf(0) }
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }
    Box(
        Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.62f)),
        contentAlignment = Alignment.Center,
    ) {
        Column(
            Modifier
                .width(540.dp)
                .focusRequester(focus)
                .focusable()
                .onPreviewKeyEvent { event ->
                    if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                    when (event.key) {
                        Key.Back, Key.Menu -> { onCancel(); true }
                        Key.DirectionUp -> { if (cursor > 0) cursor -= 1; true }
                        Key.DirectionDown -> { if (cursor < trailers.lastIndex) cursor += 1; true }
                        Key.DirectionCenter, Key.Enter -> {
                            trailers.getOrNull(cursor)?.let { onPick(it.url) }
                            true
                        }
                        else -> false
                    }
                }
                .background(palette.surface, RoundedCornerShape(14.dp))
                .border(1.dp, palette.line, RoundedCornerShape(14.dp))
                .padding(20.dp),
        ) {
            Text("$title · ${trailers.size} 支", fontSize = 13.sp, fontWeight = FontWeight.Bold, color = palette.text)
            trailers.forEachIndexed { index, trailer ->
                val chosen = index == cursor
                Text(
                    "${index + 1}. ${trailer.title}",
                    fontSize = 11.sp,
                    color = if (chosen) palette.accent else palette.text2,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(top = 6.dp)
                        .background(
                            if (chosen) palette.accentSoft else Color.Transparent,
                            RoundedCornerShape(8.dp),
                        )
                        .border(
                            if (chosen) 1.dp else 0.dp,
                            if (chosen) palette.accent else Color.Transparent,
                            RoundedCornerShape(8.dp),
                        )
                        .meClickable {
                            cursor = index
                            onPick(trailer.url)
                        }
                        .padding(horizontal = 10.dp, vertical = 7.dp),
                )
            }
            Text(
                "↑↓ 选择 · OK 播放 · 返回取消",
                fontSize = 9.sp,
                color = palette.text3,
                modifier = Modifier.padding(top = 10.dp),
            )
        }
    }
}

/// 点播播放层：解析地址 → 播 → 落进度 → 自动下一集 / 失败换源。
/// 播放中的「选集 / 详情 / 切换片源」由播放层自己的悬浮面板处理，回调到这里换集换源。
@Composable
private fun CinemaPlayer(
    request: PlayRequest,
    card: CinemaCard,
    detail: CatalogDetail?,
    hits: List<CinemaHit>,
    repo: TvCinemaRepository,
    prefs: TvPrefs,
    progressStore: TvCinemaProgressStore,
    favorites: TvCinemaFavoriteStore,
    onChanged: () -> Unit,
    /// 播放层里换了源：把新源回写给详情页，退出播放后页面与选集跟播放时保持一致。
    onSourceSwitched: (CinemaHit, Int) -> Unit = { _, _ -> },
    onBack: () -> Unit,
) {
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    var current by remember { mutableStateOf(request) }
    var url by remember { mutableStateOf<String?>(null) }
    var headers by remember { mutableStateOf<Map<String, String>>(emptyMap()) }
    var failure by remember { mutableStateOf<String?>(null) }
    // 切源成功后浮一下提示：面板一收、画面往往和之前一模一样，不给反馈就像没切。
    var notice by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(notice) {
        if (notice != null) {
            delay(2_600)
            notice = null
        }
    }
    // 详情页已经把剧集解析好了：播放层直接用，不再多打一次详情接口。
    var episodes by remember { mutableStateOf(detail?.episodes.orEmpty()) }
    var switching by remember { mutableStateOf(false) }
    val playUrl = url

    // 详情可能比播放层晚一拍到（深链进来）：到了就把剧集补给它。
    LaunchedEffect(detail) {
        if (episodes.isEmpty()) episodes = detail?.episodes.orEmpty()
    }

    // 解析地址期间还没有播放层接管按键：返回键在这里收掉。
    BackHandler(enabled = playUrl == null) { onBack() }

    // 秒播的后半段：这一集起播后，后台先把下一集地址解析好；
    // 连播时直接换流，不用再等一次「正在解析播放地址」。
    var prefetch by remember { mutableStateOf<Pair<String, CatalogStreamInfo>?>(null) }
    LaunchedEffect(current.hit.sourceId, current.episode.url, playUrl) {
        if (playUrl == null) return@LaunchedEffect
        val next = episodes.getOrNull(current.index) ?: return@LaunchedEffect
        if (prefetch?.first == next.url) return@LaunchedEffect
        val info = runCatching { repo.stream(current.hit, next) }.getOrNull() ?: return@LaunchedEffect
        prefetch = next.url to info
    }

    LaunchedEffect(current.hit.sourceId, current.episode.url, current.attempt) {
        failure = null
        // 后台已经解析过这一集：直接用，省掉一次起播等待。
        val cached = prefetch?.takeIf { it.first == current.episode.url }?.second
        val stream = cached ?: runCatching { repo.stream(current.hit, current.episode) }.getOrNull()
        if (stream == null) {
            // 拿不到地址就把播放层撤掉，交给失败页的「换源 / 返回」。
            url = null
            failure = "${current.hit.sourceName} 这条线路没取到地址"
            TvDiag.add("点播失败", "${card.title} · ${current.hit.sourceName} · ${current.episode.title}")
        } else {
            url = stream.url
            headers = stream.headers
        }
    }

    // 足迹（观看记录）写盘比续播进度贵得多：TrailStore 每次都要整库解码 + 重新编码。
    // 只在换集或满 60 秒时写一次，避免看长剧时每 15 秒卡一下。
    var trailKey by remember { mutableStateOf("") }
    var trailAt by remember { mutableStateOf(0L) }
    // 最近一次上报的播放位置：换源 / 起播失败自动换源时用它续接，别把进度打回这一集开头。
    var lastPositionMs by remember { mutableStateOf(current.startMs) }
    // 最近一次上报的片长：整部播完时要靠它把这一集标成「已看完」。
    var lastDurationMs by remember { mutableStateOf(0L) }

    fun saveProgress(positionMs: Long, durationMs: Long) {
        lastPositionMs = positionMs.coerceAtLeast(0L)
        progressStore.save(
            TvCinemaProgressStore.Record(
                sourceId = current.hit.sourceId,
                sourceName = current.hit.sourceName,
                itemId = current.hit.itemId,
                title = card.title,
                cover = card.cover,
                remark = card.remark,
                episodeIndex = current.index,
                episodeName = current.episode.title,
                episodeUrl = current.episode.url,
                positionMs = positionMs,
                durationMs = durationMs,
                episodeCount = episodes.size,
                updatedAt = System.currentTimeMillis(),
                kind = card.kind.name,
            ),
        )
        // 同时写进「观看记录」：影院与电视共用一份足迹，我的里一眼能看到从哪继续。
        if (durationMs <= 0) return
        val now = System.currentTimeMillis()
        val key = "${current.hit.sourceId}|${current.episode.url}"
        if (key == trailKey && now - trailAt < 60_000L) return
        trailKey = key
        trailAt = now
        runCatching {
            TrailStore(context).record(
                TrailEntry(
                    key = "cinema:${card.key}",
                    kind = "cinema",
                    sourceID = current.hit.sourceId,
                    sourceName = current.hit.sourceName,
                    itemID = current.hit.itemId,
                    title = card.title,
                    subtitle = current.episode.title,
                    coverURL = card.cover,
                    url = current.episode.url,
                    episodes = episodes.take(400).map { TrailEpisode(it.title, it.url) },
                    index = current.index,
                    positionMs = positionMs,
                    durationMs = durationMs,
                    isLive = false,
                    updatedAt = now,
                ),
            )
        }
        // 桌面 Play Next 跟着足迹走：位置更新就同步一次，退出时桌面看到的是最新一档。
        TvWatchNextSync.request(context)
    }

    /// 换到另一个站点：先按同一集号在新源里找剧集，再带着当前进度重新解析。
    fun switchSource(target: CinemaHit, keepPositionMs: Long, durationMs: Long) {
        if (switching) return
        switching = true
        scope.launch {
            val list = runCatching { repo.episodes(target) }.getOrDefault(emptyList())
            val targetEpisode = list.getOrNull(current.index - 1) ?: list.firstOrNull()
            if (targetEpisode != null) {
                if (list.isNotEmpty()) episodes = list
                current = current.copy(
                    hit = target,
                    episode = targetEpisode,
                    startMs = keepPositionMs,
                    attempt = current.attempt + 1,
                )
                lastPositionMs = keepPositionMs
                notice = "已切到 ${target.sourceName} · ${targetEpisode.title}"
                onSourceSwitched(target, list.size)
                TvDiag.add("切换片源", "${card.title} → ${target.sourceName} · ${targetEpisode.title}")
            } else {
                // 新源连剧集都解析不到：把失败摆到台面上，别让旧画面造成「已经切过去」的错觉。
                url = null
                failure = "${target.sourceName} 没解析到剧集，换一个站点试试"
                TvDiag.add("切源失败", "${card.title} · ${target.sourceName}")
            }
            switching = false
        }
    }

    fun switchToNextSource(): Boolean {
        val index = hits.indexOfFirst { it.sourceId == current.hit.sourceId }
        val next = hits.getOrNull(index + 1) ?: return false
        switchSource(next, lastPositionMs, 0L)
        return true
    }

    var favoriteNow by remember(current.hit.sourceId, current.hit.itemId) {
        mutableStateOf(favorites.contains(current.hit.sourceId, current.hit.itemId))
    }
    fun toggleFavorite(): Boolean {
        val wire = current.hit
        val next = favorites.toggle(
            TvCinemaFavoriteStore.Item(
                sourceId = wire.sourceId,
                sourceName = wire.sourceName,
                itemId = wire.itemId,
                title = card.title,
                cover = card.cover,
                remark = card.remark,
                savedAt = System.currentTimeMillis(),
            ),
        )
        favoriteNow = next
        onChanged()
        return next
    }

    if (playUrl == null) {
        Box(Modifier.fillMaxSize().background(Color.Black), contentAlignment = Alignment.Center) {
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                if (failure == null) {
                    CircularProgressIndicator(color = LocalTvPalette.current.accent, strokeWidth = 2.dp)
                    Text("正在解析播放地址…", fontSize = 11.sp, color = Color.Gray, modifier = Modifier.padding(top = 10.dp))
                } else {
                    Text(failure ?: "", fontSize = 12.sp, color = Color(0xFFE0A0A0))
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.padding(top = 12.dp)) {
                        Text(
                            "换下一个源",
                            fontSize = 11.sp,
                            color = Color.Black,
                            modifier = Modifier
                                .background(Color.White, RoundedCornerShape(8.dp))
                                .meClickable {
                                    if (!switchToNextSource()) {
                                        failure = "所有源都没拿到地址，返回换一部"
                                    }
                                }
                                .padding(horizontal = 10.dp, vertical = 6.dp),
                        )
                        Text(
                            "返回",
                            fontSize = 11.sp,
                            color = Color.White,
                            modifier = Modifier
                                .border(1.dp, Color.White, RoundedCornerShape(8.dp))
                                .meClickable(onBack)
                                .padding(horizontal = 10.dp, vertical = 6.dp),
                        )
                    }
                }
            }
        }
        return
    }

    val nextIndex = current.index + 1
    // 下一集：播完先给倒计时；最后一集播完标成看完、交代一句再回详情。
    fun playNext() {
        scope.launch {
            val next = episodes.getOrNull(nextIndex)
            if (next == null) {
                // 全剧终：按「看完」落盘（position = duration），
                // 这样「继续观看」与桌面 Play Next 都不会再挂着这部；「观看记录」里仍留一条。
                val duration = lastDurationMs
                if (duration > 0L) {
                    // 绕过 60 秒节流：整部播完这一笔必须写进去。
                    trailKey = ""
                    saveProgress(duration, duration)
                } else {
                    progressStore.remove(current.hit.sourceId, current.hit.itemId)
                }
                notice = if (episodes.size > 1) "本剧已播完 · 已标为看完" else "已播完 · 已标为看完"
                TvDiag.add("全剧终", "${card.title} · ${current.episode.title}")
                // 让这句提示露一次再退出，不然片尾一闪就回详情页了。
                delay(1_800)
                onBack()
                return@launch
            }
            saveProgress(0L, 0L)
            current = current.copy(
                episode = next,
                index = nextIndex,
                startMs = 0L,
                attempt = current.attempt + 1,
            )
            TvDiag.add("自动连播", "${card.title} → ${next.title}")
        }
    }
    val fastestId = hits.filter { it.latencyMs != null }.minByOrNull { it.latencyMs!! }?.sourceId
    val fullestId = hits.filter { (it.episodeCount ?: 0) > 0 }.maxByOrNull { it.episodeCount!! }?.sourceId
    val failSamples = hits.associate { it.sourceId to repo.recentFailures(it.sourceId) }
    // 一键最优的口径：延迟打底，集数全的往前挪一点，近期失败多的往后退。
    // 失败率折算成毫秒惩罚（全失败 ≈ 多等 4 秒）；集数最多抵消 1 秒，
    // 别让「集多但慢」压过「快且够看」。
    fun sourceScore(hit: CinemaHit): Long {
        val (failures, total) = failSamples[hit.sourceId] ?: (0 to 0)
        val latency = hit.latencyMs
            ?: repo.detailLatency(hit.sourceId)
            ?: repo.sourceLatency(hit.sourceId)
            ?: 2_500L
        val penalty = if (total > 0) failures * 4_000L / total else 0L
        val coverage = ((hit.episodeCount ?: 0) * 25L).coerceAtMost(1_000L)
        return latency + penalty - coverage
    }
    val bestSourceId = hits.minByOrNull { sourceScore(it) }?.sourceId
    val vodSources = hits.map { hit ->
        val sample = failSamples[hit.sourceId]
        TvPlayerSource(
            id = hit.sourceId,
            name = hit.sourceName,
            detail = listOfNotNull(
                hit.episodeCount?.let { "$it 集" },
                hit.latencyMs?.let { "${it}ms" },
            ).joinToString(" · ").ifBlank { "线路未知" },
            badge = when {
                hit.sourceId == fastestId && hit.sourceId == fullestId -> "最快 · 最全"
                hit.sourceId == fastestId -> "最快"
                hit.sourceId == fullestId -> "最全"
                else -> null
            },
            selected = hit.sourceId == current.hit.sourceId,
            failures = sample?.first ?: 0,
            attempts = sample?.second ?: 0,
            best = hit.sourceId == bestSourceId,
        )
    }

    Box(Modifier.fillMaxSize()) {
        TvPlayerSurface(
            url = playUrl,
        headers = headers,
        isLive = false,
        title = "${card.title} · ${current.episode.title}",
        subtitle = current.hit.sourceName,
        onBack = onBack,
        onFatalFailure = {
            // 起播失败：先换下一个源；没有源了再把失败交给用户。
            if (!switchToNextSource()) TvDiag.add("点播失败", "${card.title} 所有源都失败")
        },
        // 源站吐片慢（单次缓冲 ≥800ms 且只有一条线路）：不重播，只提示切源。
        onSlowLine = { _, cost ->
            notice = "这条片源偏慢（单次卡 ${String.format(java.util.Locale.CHINA, "%.1f", cost / 1000.0)} 秒），可在「换源」里换一条"
        },
        startPositionMs = current.startMs,
        onProgress = { position, duration ->
            if (duration > 0L) lastDurationMs = duration
            saveProgress(position, duration)
        },
        nextEpisodeLabel = episodes.getOrNull(nextIndex)?.title,
        onPlayNext = { playNext() },
        onEnded = { playNext() },
        vodEpisodes = episodes.map { TvPlayerEpisode(it.index, it.title) },
        vodEpisodeIndex = current.index,
        onPickEpisode = { index, positionMs, durationMs ->
            saveProgress(positionMs, durationMs)
            val target = episodes.getOrNull(index - 1)
            if (target != null) {
                // 换集等于换一条流：先撤掉播放层，重新解析时给「正在解析」的明确反馈。
                lastPositionMs = 0L
                url = null
                current = current.copy(episode = target, index = index, startMs = 0L, attempt = current.attempt + 1)
                TvDiag.add("选集", "${card.title} → ${target.title}")
            }
        },
        vodSources = vodSources,
        onPickSource = { sourceId, positionMs, durationMs ->
            val target = hits.firstOrNull { it.sourceId == sourceId }
            if (target != null && target.sourceId != current.hit.sourceId) {
                saveProgress(positionMs, durationMs)
                switchSource(target, positionMs, durationMs)
            }
        },
        vodCover = card.cover.takeIf { it.isNotBlank() },
        vodRating = card.rating,
        vodRemark = card.remark,
        vodFacts = detail?.facts?.map { it.label to it.value }.orEmpty(),
        vodSynopsis = detail?.synopsis.orEmpty(),
        favorite = favoriteNow,
        onToggleFavorite = { toggleFavorite() },
        scalePercent = prefs.pictureScale,
        nightMode = prefs.nightMode,
        subtitleSize = prefs.subtitleSize,
        pictureFitOverride = prefs.pictureFit,
        pictureMode = prefs.pictureMode,
        )
        // 切源提示：面板收起后画面常常和之前一模一样，这一行是「确实换了」的唯一凭据。
        notice?.let { hint ->
            Text(
                hint,
                fontSize = 12.sp,
                fontWeight = FontWeight.Medium,
                color = Color.White,
                modifier = Modifier
                    .align(Alignment.TopCenter)
                    .padding(top = 76.dp)
                    .background(Color(0xCC0B0E13), RoundedCornerShape(999.dp))
                    .border(
                        1.dp,
                        LocalTvPalette.current.accent.copy(alpha = 0.65f),
                        RoundedCornerShape(999.dp),
                    )
                    .padding(horizontal = 16.dp, vertical = 7.dp),
            )
        }
    }
}