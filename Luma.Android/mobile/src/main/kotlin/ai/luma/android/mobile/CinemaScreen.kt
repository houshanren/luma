package ai.luma.android.mobile

import android.view.ViewGroup
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.VerticalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.VolumeOff
import androidx.compose.material.icons.filled.VolumeUp
import androidx.compose.material.icons.outlined.BarChart
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.LocalFireDepartment
import androidx.compose.material.icons.outlined.Menu
import androidx.compose.material.icons.outlined.Movie
import androidx.compose.material.icons.outlined.NewReleases
import androidx.compose.material.icons.outlined.Person
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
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
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.hls.HlsMediaSource
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import ai.luma.android.core.CatalogCategory
import ai.luma.android.core.CatalogDetail
import ai.luma.android.core.CatalogEpisode
import ai.luma.android.core.CatalogItem
import ai.luma.android.core.CatalogProviders
import ai.luma.android.core.CatalogSource
import ai.luma.android.core.CatalogStreamInfo
import ai.luma.android.core.TMDb
import ai.luma.android.core.TMDbCast
import ai.luma.android.core.TMDbPerson
import ai.luma.android.core.TMDbPersonDetail
import ai.luma.android.core.WebSupport
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.withTimeoutOrNull
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.util.Locale

internal sealed interface CinemaRoute {
    data object Home : CinemaRoute
    data class Detail(val source: CatalogSource, val item: CatalogItem) : CinemaRoute
    data class Browse(val title: String, val source: CatalogSource, val category: CatalogCategory?) : CinemaRoute
    data class Hot(val items: List<Pair<CatalogSource, CatalogItem>>) : CinemaRoute
    /// 跨源聚合：同名影片在各站点上的条目，一眼看清哪个源有、哪条更全。
    data class Aggregate(
        val title: String,
        val entries: List<Pair<CatalogSource, CatalogItem>>,
    ) : CinemaRoute
    /// TMDB 人物页：从搜索结果的「人物」分区进来。
    data class Person(val id: Int, val name: String) : CinemaRoute
}

/// 拉一个影院源的首页：单源 12 秒封顶；成功写缓存，失败记一次冷却。
internal suspend fun loadHomeRail(
    app: LumaApp,
    context: android.content.Context,
    source: CatalogSource,
): CinemaRail {
    val prefs = app.cinemaSourcePrefs
    val key = prefs.key(source.id, source.baseURL)
    val provider = CatalogProviders.provider(source.kind)
        ?: return CinemaRail(source, error = "这个站点类型还没有适配")
    return try {
        val page = withTimeout(12_000L) { provider.home(source, 1) }
        prefs.recordSuccess(key)
        CinemaHomeCache.save(context, source.id, page)
        CinemaRail(source, page.items, page = page.page, hasMore = page.hasMore)
    } catch (timeout: TimeoutCancellationException) {
        prefs.recordFailure(key)
        CinemaRail(source, error = "连接超时")
    } catch (cancel: CancellationException) {
        throw cancel
    } catch (error: Throwable) {
        // 失败落一次冷却：连续两次失败会在 5–30 分钟内跳过这个源，别每次冷启动都撞。
        prefs.recordFailure(key)
        CinemaRail(source, error = error.message ?: "读取失败")
    }
}

internal suspend fun searchAll(sources: List<CatalogSource>, keyword: String): List<Pair<CatalogSource, CatalogItem>> =
    withContext(Dispatchers.IO) {
        coroutineScope {
            sources.map { source ->
                async {
                    val provider = CatalogProviders.provider(source.kind) ?: return@async emptyList()
                    runCatching { provider.search(source, keyword, 1).items }
                        .getOrDefault(emptyList())
                        .map { source to it }
                }
            }.awaitAll().flatten()
        }
    }

/// 合并条目：同一部片在各源的所有 (源, 条目)，默认展示更新最晚的一条。
internal data class MergedItem(val entries: List<Pair<CatalogSource, CatalogItem>>) {
    val item: CatalogItem
        get() = entries.maxByOrNull { it.second.publishedAtMs ?: 0L }?.second ?: entries.first().second
    val source: CatalogSource get() = entries.first().first
    val sourceCount: Int get() = entries.size
    val latest: Long? get() = item.publishedAtMs

    /// 点击时优先取指定来源的那条；没有就退回默认条目。
    fun pairFor(sourceID: String?): Pair<CatalogSource, CatalogItem> {
        if (sourceID != null) {
            entries.firstOrNull { it.first.id == sourceID }?.let { return it }
        }
        return source to item
    }
}

/// 首页：竖滑视频流。停在当前页时自动解析线路并静音播放，
/// 翻页即取消上一页解析；离开 Home（组件被移出组合）时释放播放器。
@androidx.annotation.OptIn(UnstableApi::class)
@Composable
internal fun CinemaVideoFeed(
    app: LumaApp,
    items: List<MergedItem>,
    onOpenDetail: (CatalogSource, CatalogItem) -> Unit,
) {
    if (items.isEmpty()) {
        PhoneEmptyState(Icons.Outlined.Movie, "首页还没有内容", "站点还没返回内容，稍后再试。")
        return
    }
    val context = LocalContext.current
    val pagerState = rememberPagerState { items.size }
    var muted by remember { mutableStateOf(true) }
    var isPlaying by remember { mutableStateOf(false) }
    // -1 表示当前页还没有出流 / 没有失败；翻页即清零，封面先顶在前面。
    var readyPage by remember { mutableIntStateOf(-1) }
    var errorPage by remember { mutableIntStateOf(-1) }
    var activePage by remember { mutableIntStateOf(0) }

    // 只属于首页 feed 的一个播放器，默认静音；不和详情页 / app.play 的全局播放器共用。
    val player = remember(context) {
        ExoPlayer.Builder(context).build().apply {
            volume = 0f
            playWhenReady = false
        }
    }

    DisposableEffect(player) {
        val listener = object : Player.Listener {
            override fun onIsPlayingChanged(playing: Boolean) {
                isPlaying = playing
            }

            override fun onPlayerError(error: PlaybackException) {
                readyPage = -1
                errorPage = activePage
                isPlaying = false
            }
        }
        player.addListener(listener)
        onDispose {
            player.removeListener(listener)
            // 离开 Home 就释放，绝不把 feed 播放器留到详情页。
            runCatching { player.release() }
        }
    }

    // 只在页面停稳后解析：拖动过程中不反复发请求。
    val page = pagerState.settledPage
    // 拖动期间先藏起 SurfaceView，只留封面，避免滑动时画面撕裂。
    val scrolling = pagerState.isScrollInProgress
    val entry = items.getOrNull(page)
    LaunchedEffect(page, entry?.source?.id, entry?.item?.id) {
        // 翻页先收掉上一页：LaunchedEffect 重启会取消上一页的解析协程。
        activePage = page
        readyPage = -1
        errorPage = -1
        player.pause()
        player.stop()
        player.clearMediaItems()
        val target = entry ?: return@LaunchedEffect
        // 8 秒拿不到可播地址 / 第一帧就判失败，保留封面并给一句换源提示。
        val ok = withTimeoutOrNull(8_000L) {
            val resolved = resolveFeedStream(target) ?: return@withTimeoutOrNull false
            val (source, stream) = resolved
            val headers = stream.headers.ifEmpty { source.headers }
            val dataSource = DefaultHttpDataSource.Factory()
                .setUserAgent(headers["User-Agent"] ?: WebSupport.userAgent)
                .setDefaultRequestProperties(headers)
                .setAllowCrossProtocolRedirects(true)
            player.setMediaSource(
                if (stream.isHLS || stream.url.contains(".m3u8", ignoreCase = true)) {
                    HlsMediaSource.Factory(dataSource)
                        .createMediaSource(MediaItem.fromUri(stream.url))
                } else {
                    ProgressiveMediaSource.Factory(dataSource)
                        .createMediaSource(MediaItem.fromUri(stream.url))
                },
            )
            player.volume = if (muted) 0f else 1f
            player.prepare()
            player.playWhenReady = true
            // 等第一帧：READY 之前一直让封面留在前面。
            while (player.playbackState != Player.STATE_READY) {
                if (player.playerError != null) return@withTimeoutOrNull false
                delay(120)
            }
            true
        } ?: false
        if (!ok) {
            errorPage = page
            player.pause()
        } else {
            readyPage = page
        }
    }

    fun toggleMute() {
        muted = !muted
        player.volume = if (muted) 0f else 1f
    }

    fun togglePlay() {
        if (player.playbackState == Player.STATE_ENDED) player.seekTo(0)
        if (player.isPlaying) player.pause() else player.play()
    }

    VerticalPager(
        state = pagerState,
        modifier = Modifier.fillMaxSize(),
    ) { index ->
        val item = items[index]
        CinemaVideoPage(
            entry = item,
            index = index,
            total = items.size,
            player = player,
            active = index == page && !scrolling,
            ready = index == page && readyPage == index,
            failed = index == page && errorPage == index,
            muted = muted,
            isPlaying = isPlaying,
            onTap = { togglePlay() },
            onDoubleTap = { toggleMute() },
            onToggleMute = { toggleMute() },
            onOpenDetail = { onOpenDetail(item.source, item.item) },
        )
    }
}

/// 取一条能播的线路：默认来源的详情页 + 第一个非预告剧集，再换成真实播放地址。
private suspend fun resolveFeedStream(entry: MergedItem): Pair<CatalogSource, CatalogStreamInfo>? =
    withContext(Dispatchers.IO) {
        // 取与卡片展示同一条（更新时间最晚）的「源 + 条目」，避免拿错源的 id。
        val (source, item) = entry.entries.maxByOrNull { it.second.publishedAtMs ?: 0L }
            ?: entry.entries.first()
        val provider = CatalogProviders.provider(source.kind) ?: return@withContext null
        val detail = runCatching { provider.detail(source, item.id) }.getOrElse { error ->
            // 翻页取消任务时要把取消异常继续抛出去，不能被 runCatching 吞掉。
            if (error is CancellationException) throw error
            return@withContext null
        }
        val episode = detail.episodes.firstOrNull { episode ->
            val name = episode.name.orEmpty()
            !name.contains("预告") && !name.contains("花絮")
        } ?: detail.episodes.firstOrNull() ?: return@withContext null
        val stream = runCatching { provider.stream(source, episode) }.getOrElse { error ->
            if (error is CancellationException) throw error
            return@withContext null
        }
        source to stream
    }

/// 单页视频卡：封面兜底 + 出流后叠 PlayerView；底部标题 / 按钮，右侧竖排操作。
@androidx.annotation.OptIn(UnstableApi::class)
@Composable
private fun CinemaVideoPage(
    entry: MergedItem,
    index: Int,
    total: Int,
    player: Player,
    active: Boolean,
    ready: Boolean,
    failed: Boolean,
    muted: Boolean,
    isPlaying: Boolean,
    onTap: () -> Unit,
    onDoubleTap: () -> Unit,
    onToggleMute: () -> Unit,
    onOpenDetail: () -> Unit,
) {
    val meta = buildList {
        if (entry.sourceCount > 1) add("${entry.sourceCount} 个源")
        add(entry.source.name)
        entry.item.remark.takeIf { it.isNotBlank() }?.let { add(it) }
        entry.item.typeName.takeIf { it.isNotBlank() }?.let { add(it) }
    }.joinToString(" · ")
    Box(Modifier.fillMaxSize().background(Color.Black)) {
        // 封面永远垫在最底下：没出第一帧之前就是它，避免白屏 / 黑屏闪烁。
        LumaImage(entry.item.coverURL, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
        if (active && ready) {
            AndroidView(
                factory = { viewContext ->
                    PlayerView(viewContext).apply {
                        this.player = player
                        useController = false
                        setShowBuffering(PlayerView.SHOW_BUFFERING_NEVER)
                        setBackgroundColor(android.graphics.Color.BLACK)
                        resizeMode = AspectRatioFrameLayout.RESIZE_MODE_ZOOM
                        layoutParams = ViewGroup.LayoutParams(
                            ViewGroup.LayoutParams.MATCH_PARENT,
                            ViewGroup.LayoutParams.MATCH_PARENT,
                        )
                    }
                },
                update = { view0 -> view0.player = player },
                modifier = Modifier.fillMaxSize(),
            )
        }
        // 上下黑渐变：顶部计数与底部标题压得住画面。
        Box(
            Modifier
                .fillMaxSize()
                .background(
                    Brush.verticalGradient(
                        0f to Color(0x99000000),
                        0.24f to Color.Transparent,
                        0.58f to Color.Transparent,
                        1f to Color(0xD9000000),
                    ),
                ),
        )
        // 画面手势层：单击播放 / 暂停，双击切静音；按钮在它上面，不受影响。
        Box(
            Modifier
                .fillMaxSize()
                .pointerInput(Unit) {
                    detectTapGestures(
                        onTap = { onTap() },
                        onDoubleTap = { onDoubleTap() },
                    )
                },
        )
        Text(
            "第 ${index + 1} / $total 部",
            fontSize = 10.sp,
            fontWeight = FontWeight.SemiBold,
            color = Color.White,
            modifier = Modifier
                .align(Alignment.TopEnd)
                .padding(top = 54.dp, end = 14.dp)
                .clip(CircleShape)
                .background(Color(0x99000000))
                .padding(horizontal = 9.dp, vertical = 4.dp),
        )
        if (failed) {
            Box(
                Modifier
                    .align(Alignment.Center)
                    .padding(horizontal = 24.dp)
                    .clip(RoundedCornerShape(16.dp))
                    .background(Color.Black.copy(alpha = 0.58f))
                    .padding(horizontal = 16.dp, vertical = 12.dp),
            ) {
                Text(
                    "这条线路暂时播不了 · 点详情换源",
                    fontSize = 12.5.sp,
                    color = Color.White.copy(alpha = 0.92f),
                )
            }
        }
        if (active && ready && !isPlaying) {
            Box(
                Modifier
                    .align(Alignment.Center)
                    .size(64.dp)
                    .clip(CircleShape)
                    .background(Color.Black.copy(alpha = 0.34f)),
                contentAlignment = Alignment.Center,
            ) {
                Icon(Icons.Filled.PlayArrow, "播放", tint = Color.White, modifier = Modifier.size(34.dp))
            }
        }
        // 底部信息让开底部导航胶囊（约 110dp）。
        Column(
            Modifier
                .align(Alignment.BottomStart)
                .padding(start = 18.dp, end = 92.dp, bottom = 112.dp),
        ) {
            Text(
                entry.item.title,
                fontSize = 20.sp,
                fontWeight = FontWeight.Bold,
                color = Color.White,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            if (meta.isNotBlank()) {
                Text(
                    meta,
                    fontSize = 11.5.sp,
                    color = Color.White.copy(alpha = 0.78f),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.padding(top = 4.dp),
                )
            }
            Row(
                modifier = Modifier.padding(top = 10.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                VideoPill(text = "详情", filled = true, onClick = onOpenDetail)
                VideoPill(
                    text = if (muted) "取消静音" else "静音",
                    icon = if (muted) Icons.Filled.VolumeOff else Icons.Filled.VolumeUp,
                    onClick = onToggleMute,
                )
            }
        }
        // 右侧竖排：播放 / 暂停、详情。
        Column(
            Modifier
                .align(Alignment.BottomEnd)
                .padding(end = 10.dp, bottom = 110.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            VideoRailButton(
                icon = if (isPlaying) Icons.Filled.Pause else Icons.Filled.PlayArrow,
                label = if (isPlaying) "暂停" else "播放",
                onClick = onTap,
            )
            VideoRailButton(
                icon = Icons.Outlined.Info,
                label = "详情",
                onClick = onOpenDetail,
            )
        }
    }
}

/// 底部胶囊按钮：白底为主操作，半透明为次操作。
@Composable
private fun VideoPill(
    text: String,
    onClick: () -> Unit,
    filled: Boolean = false,
    icon: ImageVector? = null,
) {
    Row(
        Modifier
            .clip(CircleShape)
            .background(if (filled) Color.White else Color.White.copy(alpha = 0.18f))
            .clickable { onClick() }
            .padding(horizontal = 14.dp, vertical = 7.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        if (icon != null) {
            Icon(
                icon,
                contentDescription = null,
                tint = if (filled) Color.Black else Color.White,
                modifier = Modifier.size(13.dp),
            )
        }
        Text(
            text,
            fontSize = 12.5.sp,
            fontWeight = FontWeight.SemiBold,
            color = if (filled) Color.Black else Color.White,
        )
    }
}

/// 右侧竖排圆形按钮。
@Composable
private fun VideoRailButton(
    icon: ImageVector,
    label: String,
    onClick: () -> Unit,
) {
    Column(
        Modifier
            .clip(RoundedCornerShape(14.dp))
            .clickable { onClick() }
            .padding(horizontal = 6.dp, vertical = 6.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Box(
            Modifier
                .size(44.dp)
                .clip(CircleShape)
                .background(Color.Black.copy(alpha = 0.28f)),
            contentAlignment = Alignment.Center,
        ) {
            Icon(icon, label, tint = Color.White, modifier = Modifier.size(22.dp))
        }
        Text(
            label,
            fontSize = 9.sp,
            color = Color.White.copy(alpha = 0.82f),
            modifier = Modifier.padding(top = 4.dp),
        )
    }
}

/// 3 列海报网格：2:3 封面，圆角 8dp，间距 8 / 10；可带一行通栏标题。
private fun titleKey(title: String): String = M3UPlainKey.of(title)

private object M3UPlainKey {
    fun of(title: String): String = title.lowercase()
        .replace(Regex("[\\s·:：\\-—_（）()\\[\\]【】]"), "")
}

@Composable
internal fun CinemaSearchResults(
    results: List<Pair<CatalogSource, CatalogItem>>,
    people: List<TMDbPerson>,
    onOpen: (CatalogSource, CatalogItem) -> Unit,
    onAggregate: (String, List<Pair<CatalogSource, CatalogItem>>) -> Unit,
    onPerson: (TMDbPerson) -> Unit,
) {
    val tokens = Luma.tokens
    if (results.isEmpty() && people.isEmpty()) {
        PhoneEmptyState(Icons.Filled.Search, "没有搜索结果", "换个片名或演员名再试一次。")
        return
    }
    // 同名结果合并：多源时进跨源聚合页，单源直接进详情。
    val grouped = remember(results) {
        results.groupBy { titleKey(it.second.title) }.values.toList()
    }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 110.dp)) {
        // 「人物」排在片名之前：搜演员名时，人比同名片更可能是想看的那一条。
        if (people.isNotEmpty()) {
            item(key = "people-title") {
                Text(
                    "人物",
                    fontSize = 10.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = tokens.text3,
                    modifier = Modifier.padding(
                        start = LumaSpace.page,
                        end = LumaSpace.page,
                        top = 8.dp,
                        bottom = 2.dp,
                    ),
                )
            }
            items(people.take(3), key = { "person-${it.id}" }) { person ->
                CinemaPersonRow(person = person, onOpen = { onPerson(person) })
            }
        }
        items(grouped.size) { index ->
            val entries = grouped[index]
            val first = entries.first()
            val sourceCount = entries.map { it.first.id }.distinct().size
            Row(
                Modifier
                    .fillMaxWidth()
                    .clickable {
                        if (entries.size > 1) {
                            onAggregate(first.second.title, entries)
                        } else {
                            onOpen(first.first, first.second)
                        }
                    }
                    .padding(horizontal = LumaSpace.page, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Box(
                    Modifier
                        .size(width = 46.dp, height = 62.dp)
                        .clip(RoundedCornerShape(6.dp))
                        .background(tokens.surface2),
                ) {
                    LumaImage(first.second.coverURL, Modifier.fillMaxSize())
                }
                Spacer(Modifier.width(10.dp))
                Column(Modifier.weight(1f)) {
                    Text(
                        first.second.title,
                        fontSize = 13.5.sp,
                        color = tokens.text,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    val line = buildString {
                        append(first.first.name)
                        if (first.second.remark.isNotBlank()) append(" · ${first.second.remark}")
                        if (sourceCount > 1) append(" · $sourceCount 个源")
                    }
                    Text(
                        line,
                        fontSize = 10.5.sp,
                        color = tokens.text3,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                if (sourceCount > 1) {
                    Text(
                        "$sourceCount 源 ›",
                        fontSize = 10.5.sp,
                        color = tokens.accent,
                        modifier = Modifier.padding(start = 6.dp),
                    )
                }
            }
        }
    }
}

/// 搜索结果里的一个人：44dp 圆头像，没有照片就用姓名首字兜底。
@Composable
private fun CinemaPersonRow(person: TMDbPerson, onOpen: () -> Unit) {
    val tokens = Luma.tokens
    Row(
        Modifier
            .fillMaxWidth()
            .clickable { onOpen() }
            .padding(horizontal = LumaSpace.page, vertical = 7.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            Modifier
                .size(44.dp)
                .clip(CircleShape)
                .background(tokens.accentSoft),
            contentAlignment = Alignment.Center,
        ) {
            val photo = TMDb.image(person.profilePath, "w185")
            if (photo != null) {
                LumaImage(photo, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
            } else {
                Text(
                    person.name.take(1),
                    fontSize = 17.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = tokens.accent,
                )
            }
        }
        Spacer(Modifier.width(10.dp))
        Column(Modifier.weight(1f)) {
            Text(
                person.name,
                fontSize = 13.5.sp,
                color = tokens.text,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            val known = person.knownFor?.takeIf { it.isNotBlank() }
            if (known != null) {
                Text(
                    known,
                    fontSize = 10.5.sp,
                    color = tokens.text3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        Text("›", fontSize = 14.sp, color = tokens.text4)
    }
}

/// TMDB 人物页：资料卡 + 全部作品；点作品回首页用片名重新聚合搜索。
@Composable
internal fun CinemaPersonPage(
    app: LumaApp,
    id: Int,
    name: String,
    onBack: () -> Unit,
    onSearchTitle: (String) -> Unit,
) {
    val tokens = Luma.tokens
    val key = remember { app.clientPrefs.tmdbKey }
    var detail by remember(id) { mutableStateOf<TMDbPersonDetail?>(null) }
    var loading by remember(id) { mutableStateOf(key.isNotBlank()) }
    var bioExpanded by remember(id) { mutableStateOf(false) }

    LaunchedEffect(id, key) {
        if (key.isBlank()) {
            loading = false
            return@LaunchedEffect
        }
        loading = true
        // 网络与解析都在 TMDb 内部切到 IO；失败返回 null，交给界面显示空态。
        detail = TMDb.person(key, id)
        loading = false
    }

    BackHandler { onBack() }
    val loaded = detail

    Column(Modifier.fillMaxSize().background(tokens.bg)) {
        PageHeader(loaded?.name ?: name, onBack)
        LazyVerticalGrid(
            columns = GridCells.Fixed(3),
            contentPadding = PaddingValues(
                start = LumaSpace.page,
                end = LumaSpace.page,
                top = 6.dp,
                bottom = 110.dp,
            ),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
            modifier = Modifier.fillMaxSize(),
        ) {
            item(span = { GridItemSpan(maxLineSpan) }) {
                CinemaPersonHero(
                    name = loaded?.name ?: name,
                    detail = loaded,
                    loading = loading,
                    expanded = bioExpanded,
                    onToggleBio = { bioExpanded = !bioExpanded },
                )
            }
            when {
                loading -> item(span = { GridItemSpan(maxLineSpan) }) {
                    Column(
                        Modifier
                            .fillMaxWidth()
                            .padding(vertical = 36.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                    ) {
                        androidx.compose.material3.CircularProgressIndicator(
                            color = tokens.accent,
                            strokeWidth = 2.dp,
                            modifier = Modifier.size(24.dp),
                        )
                        Spacer(Modifier.height(10.dp))
                        Text("正在读取作品列表…", fontSize = 11.5.sp, color = tokens.text4)
                    }
                }
                loaded == null -> item(span = { GridItemSpan(maxLineSpan) }) {
                    if (key.isBlank()) {
                        PhoneEmptyState(
                            icon = Icons.Outlined.Person,
                            title = "还没配置 TMDB",
                            message = "在「我的 › 刮削与资料」里填上 TMDB Key，这里会显示简介与全部作品。",
                        )
                    } else {
                        PhoneEmptyState(
                            icon = Icons.Outlined.Person,
                            title = "没有找到这位演员",
                            message = "TMDB 里没有这位演员的资料，或这次没连上。",
                        )
                    }
                }
                loaded.credits.isEmpty() -> item(span = { GridItemSpan(maxLineSpan) }) {
                    PhoneEmptyState(
                        icon = Icons.Outlined.Movie,
                        title = "没有找到作品",
                        message = "TMDB 里这位演员还没有登记作品。",
                    )
                }
                else -> {
                    item(span = { GridItemSpan(maxLineSpan) }) {
                        Text(
                            "${loaded.credits.size} 部作品",
                            fontSize = 10.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = tokens.text3,
                            modifier = Modifier.padding(top = 6.dp),
                        )
                    }
                    items(loaded.credits.size) { index ->
                        val credit = loaded.credits[index]
                        Column(Modifier.clickable { onSearchTitle(credit.title) }) {
                            Box(
                                Modifier
                                    .fillMaxWidth()
                                    .aspectRatio(2f / 3f)
                                    .clip(RoundedCornerShape(9.dp))
                                    .background(tokens.surface2),
                            ) {
                                LumaImage(TMDb.image(credit.posterPath, "w342"), Modifier.fillMaxSize())
                            }
                            Text(
                                credit.title,
                                fontSize = 11.sp,
                                color = tokens.text,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.padding(top = 4.dp),
                            )
                            Text(
                                credit.year.orEmpty(),
                                fontSize = 9.5.sp,
                                color = tokens.text4,
                                maxLines = 1,
                                modifier = Modifier.padding(top = 1.dp),
                            )
                        }
                    }
                }
            }
        }
    }
}

/// 人物资料卡：头像、姓名、事实行（生日 · 出生地）与可展开的简介。
@Composable
private fun CinemaPersonHero(
    name: String,
    detail: TMDbPersonDetail?,
    loading: Boolean,
    expanded: Boolean,
    onToggleBio: () -> Unit,
) {
    val tokens = Luma.tokens
    Column(Modifier.fillMaxWidth()) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(
                Modifier
                    .size(96.dp)
                    .clip(CircleShape)
                    .background(tokens.accentSoft),
                contentAlignment = Alignment.Center,
            ) {
                val photo = TMDb.image(detail?.profilePath, "w185")
                if (photo != null) {
                    LumaImage(photo, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                } else {
                    Text(
                        (detail?.name ?: name).take(1),
                        fontSize = 30.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = tokens.accent,
                    )
                }
            }
            Spacer(Modifier.width(14.dp))
            Column(Modifier.weight(1f)) {
                Text(
                    detail?.name ?: name,
                    fontSize = 21.sp,
                    fontWeight = FontWeight.Bold,
                    color = tokens.text,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
                val facts = buildList {
                    detail?.birthday?.takeIf { it.isNotBlank() }?.let { add(prettyPersonDate(it)) }
                    detail?.placeOfBirth?.takeIf { it.isNotBlank() }?.let { add(it) }
                }
                if (facts.isNotEmpty()) {
                    Text(
                        facts.joinToString(" · "),
                        fontSize = 11.5.sp,
                        color = tokens.text3,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.padding(top = 6.dp),
                    )
                }
                Text(
                    if (loading) "正在读取资料…" else "${detail?.credits?.size ?: 0} 部作品",
                    fontSize = 10.5.sp,
                    color = tokens.text4,
                    modifier = Modifier.padding(top = 6.dp),
                )
            }
        }
        val bio = detail?.biography.orEmpty()
        if (bio.isNotBlank()) {
            Text(
                bio,
                fontSize = 12.sp,
                color = tokens.text2,
                lineHeight = 18.sp,
                maxLines = if (expanded) Int.MAX_VALUE else 4,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = 13.dp)
                    .clickable { onToggleBio() },
            )
        }
    }
}

/// TMDB 生日是 `1980-01-02`：人物页按中文习惯显示，格式不认识就原样返回。
private fun prettyPersonDate(raw: String): String {
    val parts = raw.split("-")
    if (parts.size != 3) return raw
    val month = parts[1].toIntOrNull() ?: return raw
    val day = parts[2].toIntOrNull() ?: return raw
    return "${parts[0]} 年 $month 月 $day 日"
}

/// 跨源聚合页：同名影片按站点分组，点任意一张进该源详情。
@Composable
internal fun CinemaAggregatePage(
    app: LumaApp,
    title: String,
    entries: List<Pair<CatalogSource, CatalogItem>>,
    onBack: () -> Unit,
    onOpen: (CatalogSource, CatalogItem) -> Unit,
) {
    val tokens = Luma.tokens
    BackHandler { onBack() }
    val grouped = remember(entries) {
        entries.groupBy { it.first.id }.values.toList()
            .sortedBy { it.first().first.name }
    }
    Column(Modifier.fillMaxSize().background(tokens.bg)) {
        PageHeader(title, onBack)
        Column(Modifier.padding(horizontal = LumaSpace.page)) {
            Text(
                "跨源聚合",
                fontSize = 10.sp,
                fontWeight = FontWeight.SemiBold,
                color = tokens.text3,
            )
            Text(
                "${grouped.size} 个源 · 共 ${entries.size} 条",
                fontSize = 11.5.sp,
                color = tokens.text2,
                modifier = Modifier.padding(top = 3.dp, bottom = 8.dp),
            )
        }
        LazyColumn(contentPadding = PaddingValues(bottom = 110.dp)) {
            grouped.forEach { group ->
                val source = group.first().first
                item(key = "src-${source.id}") {
                    Row(
                        Modifier
                            .fillMaxWidth()
                            .padding(horizontal = LumaSpace.page, vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Box(
                            Modifier
                                .size(6.dp)
                                .clip(CircleShape)
                                .background(tokens.accent),
                        )
                        Spacer(Modifier.width(6.dp))
                        Text(
                            source.name,
                            fontSize = 13.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = tokens.text,
                        )
                        Spacer(Modifier.width(6.dp))
                        Text("${group.size} 条", fontSize = 10.sp, color = tokens.text4)
                    }
                }
                items(group.chunked(3)) { row ->
                    Row(
                        Modifier.padding(horizontal = LumaSpace.page),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        row.forEach { (src, item) ->
                            Column(
                                Modifier
                                    .weight(1f)
                                    .clickable { onOpen(src, item) },
                            ) {
                                Box(
                                    Modifier
                                        .fillMaxWidth()
                                        .aspectRatio(2f / 3f)
                                        .clip(RoundedCornerShape(8.dp))
                                        .background(tokens.surface2),
                                ) {
                                    LumaImage(item.coverURL, Modifier.fillMaxSize())
                                }
                                Text(
                                    item.remark.ifBlank { item.title },
                                    fontSize = 10.sp,
                                    color = tokens.text3,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.padding(top = 4.dp),
                                )
                            }
                        }
                        repeat(3 - row.size) { Spacer(Modifier.weight(1f)) }
                    }
                    Spacer(Modifier.height(10.dp))
                }
            }
            item {
                Text(
                    "只列出搜索命中的站点；同一部片在不同源上的集数可能不同。",
                    fontSize = 10.5.sp,
                    color = tokens.text4,
                    modifier = Modifier.padding(horizontal = LumaSpace.page, vertical = 10.dp),
                )
            }
        }
    }
}

// MARK: - 详情

/// 选集分组：有季号按季，剩余每 50 集一段；集数不多时就是单独一组。
private data class CatalogEpisodeGroup(
    val key: String,
    val title: String,
    val episodes: List<CatalogEpisode>,
)

/// 剧集名里的季号：兼容「第 2 季 / Season 2 / S02」三种写法。
private val catalogSeasonRegex =
    Regex("第\\s*(\\d+)\\s*季|season\\s*(\\d+)|S(\\d+)", RegexOption.IGNORE_CASE)

private fun catalogSeasonOf(name: String?): Int? {
    val match = catalogSeasonRegex.find(name.orEmpty()) ?: return null
    val digits = match.groupValues.drop(1).firstOrNull { it.isNotBlank() } ?: return null
    return digits.toIntOrNull()?.takeIf { it > 0 }
}

private fun catalogEpisodeGroups(episodes: List<CatalogEpisode>): List<CatalogEpisodeGroup> {
    if (episodes.isEmpty()) return emptyList()
    if (episodes.size <= 12) return listOf(CatalogEpisodeGroup("all", "全部", episodes))

    val seasons = linkedMapOf<Int, MutableList<CatalogEpisode>>()
    val rest = mutableListOf<CatalogEpisode>()
    episodes.forEach { episode ->
        val season = catalogSeasonOf(episode.name)
        if (season == null) rest += episode else seasons.getOrPut(season) { mutableListOf() } += episode
    }

    val groups = mutableListOf<CatalogEpisodeGroup>()
    seasons.entries.sortedBy { it.key }.forEach { (season, list) ->
        groups += CatalogEpisodeGroup("s$season", "第 $season 季", list)
    }
    rest.chunked(50).forEach { chunk ->
        val first = chunk.first().index
        val last = chunk.last().index
        groups += CatalogEpisodeGroup(
            key = "r$first",
            title = if (first == last) "$first" else "$first–$last",
            episodes = chunk,
        )
    }
    return groups
}

/// 状态胶囊文案：完结状态、总集数、更新日，站点给了才显示。
private fun catalogStatusLabels(detail: CatalogDetail): List<String> = buildList {
    when (detail.isEnd) {
        true -> add("已完结")
        false -> add("连载中")
        null -> Unit
    }
    detail.totalEpisodes?.takeIf { it > 0 }?.let { add("共 $it 集") }
    detail.updateWeekday.trim().takeIf { it.isNotEmpty() }?.let { weekday ->
        add(if (weekday.startsWith("每周")) "$weekday 更新" else "每周 $weekday 更新")
    }
}

private fun catalogScoreText(score: Double): String = String.format(Locale.US, "%.1f", score)

@Composable
fun CatalogDetailPage(
    app: LumaApp,
    source: CatalogSource,
    item: CatalogItem,
    trailKind: String = "cinema",
    onOpenPerson: ((Int, String) -> Unit)? = null,
    onBack: () -> Unit,
) {
    val tokens = Luma.tokens
    var detail by remember(item.id) { mutableStateOf<CatalogDetail?>(null) }
    var error by remember(item.id) { mutableStateOf<String?>(null) }
    var loading by remember(item.id) { mutableStateOf(true) }
    var expanded by remember(item.id) { mutableStateOf(false) }
    var groupKey by remember(item.id) { mutableStateOf<String?>(null) }
    var descending by remember(item.id) { mutableStateOf(false) }
    var stillAt by remember(item.id) { mutableStateOf<Int?>(null) }
    var cast by remember(item.id) { mutableStateOf<List<TMDbCast>>(emptyList()) }
    val scope = rememberCoroutineScope()

    val trailKey = "catalog:${source.id}:${item.id}"
    val episodes = detail?.episodes.orEmpty()
    val groups = remember(episodes) { catalogEpisodeGroups(episodes) }
    // 续看记录：同 key 的足迹里存着上次看到的集与进度。
    val resume = app.trailEntries.firstOrNull { it.key == trailKey }
    val resumeEpisode = resume?.index?.takeIf { it in episodes.indices }?.let { episodes[it] }

    BackHandler(enabled = stillAt == null) { onBack() }
    // 全屏看剧照时收起底部胶囊栏，离开页面时还原。
    LaunchedEffect(stillAt != null) { app.immersive = stillAt != null }
    DisposableEffect(Unit) { onDispose { app.immersive = false } }

    LaunchedEffect(item.id) {
        withContext(Dispatchers.IO) {
            val provider = CatalogProviders.provider(source.kind)
            if (provider == null) {
                error = "这个站点类型还没有适配"
            } else {
                runCatching { provider.detail(source, item.id) }
                    .onSuccess { detail = it }
                    .onFailure { error = it.message ?: "详情读取失败" }
            }
        }
        loading = false
    }

    // 演职员：用片名 + 年份找 TMDB，再取前 20 位演员；没有 Key 或失败就静默隐藏。
    LaunchedEffect(item.id, detail, app.clientPrefs.tmdbKey) {
        val key = app.clientPrefs.tmdbKey
        val loaded = detail
        if (key.isBlank() || loaded == null) {
            cast = emptyList()
            return@LaunchedEffect
        }
        val year = loaded.releaseDate.take(4).takeIf { it.length == 4 }
            ?: item.publishedAtMs?.let {
                java.time.Instant.ofEpochMilli(it).atZone(java.time.ZoneId.systemDefault()).year.toString()
            }
        cast = withContext(Dispatchers.IO) {
            val title = TMDb.searchTitle(key, item.title, year) ?: return@withContext emptyList()
            TMDb.cast(key, title.id, title.mediaType)
        }
    }

    // 播放入口：队列按详情里的自然顺序，startIndex 用当前集在全量里的位置。
    fun playEpisode(episode: CatalogEpisode) {
        val provider = CatalogProviders.provider(source.kind)
        if (provider == null) {
            app.showToast("这个站点类型还没有适配")
            return
        }
        val queue = detail?.episodes.orEmpty()
        val startIndex = queue.indexOfFirst { it.index == episode.index }.coerceAtLeast(0)
        scope.launch {
            runCatching { provider.stream(source, episode) }
                .onSuccess { stream ->
                    app.play(
                        PlayRequest(
                            title = item.title,
                            subtitle = episode.title,
                            url = stream.url,
                            headers = stream.headers,
                            isHLS = stream.isHLS,
                            episodes = queue.map { PlayEpisode(it.title, it.url) },
                            startIndex = startIndex,
                            info = PlayInfo(
                                title = item.title,
                                coverURL = item.coverURL,
                                synopsis = detail?.synopsis?.takeIf { it.isNotBlank() },
                                facts = detail?.facts?.map { it.label to it.value }.orEmpty(),
                            ),
                            progressKey = trailKey,
                            sourceID = source.id,
                            sourceName = source.name,
                            kind = trailKind,
                            coverURL = item.coverURL,
                        ),
                    )
                }
                .onFailure { app.showToast(it.message ?: "播放地址解析失败") }
        }
    }

    Box(Modifier.fillMaxSize().background(tokens.bg)) {
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 110.dp)) {
            item {
                CatalogDetailHero(item = item, detail = detail, sourceName = source.name, onBack = onBack)
            }
            item {
                if (loading) {
                    Box(Modifier.fillMaxWidth().padding(20.dp), contentAlignment = Alignment.Center) {
                        androidx.compose.material3.CircularProgressIndicator(
                            color = tokens.accent, strokeWidth = 2.dp, modifier = Modifier.size(22.dp),
                        )
                    }
                }
                error?.let {
                    Text(it, fontSize = 12.sp, color = tokens.danger,
                        modifier = Modifier.padding(horizontal = LumaSpace.page, vertical = 10.dp))
                }
            }
            detail?.let { loaded ->
                item { CatalogDetailMeta(loaded) }
            }
            item {
                // 简介：一句话简介优先，其次长简介；默认 4 行，点按展开。
                val text = detail?.blurb?.takeIf { it.isNotBlank() }
                    ?: detail?.synopsis?.takeIf { it.isNotBlank() }
                if (text != null) {
                    Column(Modifier.padding(horizontal = LumaSpace.page, vertical = 6.dp)) {
                        Text(
                            text,
                            fontSize = 12.5.sp,
                            lineHeight = 16.sp,
                            color = tokens.text2,
                            maxLines = if (expanded) Int.MAX_VALUE else 4,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.clickable { expanded = !expanded },
                        )
                        if (expanded || text.length > 60) {
                            Text(
                                if (expanded) "收起" else "展开简介",
                                fontSize = 10.5.sp,
                                color = tokens.accent,
                                modifier = Modifier
                                    .padding(top = 4.dp)
                                    .clickable { expanded = !expanded },
                            )
                        }
                    }
                }
            }
            item {
                if (episodes.isNotEmpty()) {
                    Row(
                        Modifier.fillMaxWidth().padding(horizontal = LumaSpace.page, vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Row(
                            Modifier
                                .clip(RoundedCornerShape(13.dp))
                                .background(tokens.accent)
                                .clickable { playEpisode(resumeEpisode ?: episodes.first()) }
                                .padding(horizontal = 16.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Icon(Icons.Filled.PlayArrow, null, tint = Color.White, modifier = Modifier.size(16.dp))
                            Spacer(Modifier.width(6.dp))
                            Column {
                                Text(
                                    if (resumeEpisode != null) "继续第 ${resumeEpisode.index} 集" else "播放",
                                    fontSize = 13.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    color = Color.White,
                                )
                                Text(
                                    (resumeEpisode ?: episodes.first()).title,
                                    fontSize = 10.sp,
                                    color = Color.White.copy(alpha = 0.78f),
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                    }
                }
            }
            item {
                val tags = detail?.tags.orEmpty()
                if (tags.isNotEmpty()) {
                    Column(Modifier.padding(top = 6.dp)) {
                        Text(
                            "标签",
                            fontSize = 11.sp,
                            fontWeight = FontWeight.Bold,
                            color = tokens.text4,
                            modifier = Modifier.padding(horizontal = LumaSpace.page),
                        )
                        LazyRow(
                            contentPadding = PaddingValues(horizontal = LumaSpace.page, vertical = 6.dp),
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            items(tags) { tag ->
                                Text(
                                    tag,
                                    fontSize = 11.sp,
                                    color = tokens.text2,
                                    modifier = Modifier
                                        .clip(CircleShape)
                                        .background(tokens.surface2)
                                        .clickable { app.showToast("标签 · $tag") }
                                        .padding(horizontal = 10.dp, vertical = 5.dp),
                                )
                            }
                        }
                    }
                }
            }
            item {
                // 演职员：横向圆角头像，点人进入人物页。
                if (cast.isNotEmpty()) {
                    Column(Modifier.padding(top = 6.dp)) {
                        Row(
                            Modifier.fillMaxWidth().padding(horizontal = LumaSpace.page),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text("演职员", fontSize = 11.sp, fontWeight = FontWeight.Bold, color = tokens.text4)
                            Text(" · ${cast.size} 位", fontSize = 10.5.sp, color = tokens.text4)
                        }
                        LazyRow(
                            contentPadding = PaddingValues(horizontal = LumaSpace.page, vertical = 6.dp),
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            items(cast.size) { index ->
                                val person = cast[index]
                                Column(
                                    Modifier
                                        .width(62.dp)
                                        .clickable(enabled = onOpenPerson != null) {
                                            onOpenPerson?.invoke(person.id, person.name)
                                        },
                                    horizontalAlignment = Alignment.CenterHorizontally,
                                ) {
                                    Box(
                                        Modifier
                                            .size(52.dp)
                                            .clip(CircleShape)
                                            .background(tokens.surface2),
                                        contentAlignment = Alignment.Center,
                                    ) {
                                        val avatar = TMDb.image(person.profilePath)
                                        if (avatar != null) {
                                            LumaImage(avatar, Modifier.fillMaxSize())
                                        } else {
                                            Text(
                                                person.name.take(1),
                                                fontSize = 16.sp,
                                                fontWeight = FontWeight.SemiBold,
                                                color = tokens.text3,
                                            )
                                        }
                                    }
                                    Text(
                                        person.name,
                                        fontSize = 10.5.sp,
                                        color = tokens.text2,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                        modifier = Modifier.padding(top = 4.dp),
                                    )
                                    person.character?.takeIf { it.isNotBlank() }?.let { role ->
                                        Text(
                                            role,
                                            fontSize = 9.sp,
                                            color = tokens.text4,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
            item {
                val stills = detail?.stills.orEmpty()
                if (stills.isNotEmpty()) {
                    Column(Modifier.padding(top = 6.dp)) {
                        Row(
                            Modifier.fillMaxWidth().padding(horizontal = LumaSpace.page),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text("剧照", fontSize = 11.sp, fontWeight = FontWeight.Bold, color = tokens.text4)
                            Text(" · ${stills.size} 张", fontSize = 10.5.sp, color = tokens.text4)
                        }
                        LazyRow(
                            contentPadding = PaddingValues(horizontal = LumaSpace.page, vertical = 6.dp),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            items(stills.size) { index ->
                                Box(
                                    Modifier
                                        .width(220.dp)
                                        .aspectRatio(16f / 9f)
                                        .clip(RoundedCornerShape(10.dp))
                                        .background(tokens.surface2)
                                        .clickable { stillAt = index },
                                ) {
                                    LumaImage(stills[index], Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                                }
                            }
                        }
                    }
                }
            }
            item {
                // 资料：两列 key-value，同 label 只保留第一条。
                val facts = detail?.facts.orEmpty().distinctBy { it.label }
                if (facts.isNotEmpty()) {
                    Column(Modifier.padding(horizontal = LumaSpace.page, vertical = 8.dp)) {
                        facts.chunked(2).forEach { row ->
                            Row(Modifier.fillMaxWidth().padding(vertical = 3.dp)) {
                                row.forEach { fact ->
                                    Column(Modifier.weight(1f)) {
                                        Text(fact.label, fontSize = 9.5.sp, color = tokens.text4)
                                        Text(fact.value, fontSize = 11.5.sp, color = tokens.text2, maxLines = 2,
                                            overflow = TextOverflow.Ellipsis)
                                    }
                                }
                                if (row.size == 1) Spacer(Modifier.weight(1f))
                            }
                        }
                    }
                }
            }
            if (!loading && error == null && detail != null && episodes.isEmpty()) {
                item {
                    Text(
                        "这个站点没有提供可播放的剧集",
                        fontSize = 12.sp,
                        color = tokens.text4,
                        modifier = Modifier.padding(horizontal = LumaSpace.page, vertical = 14.dp),
                    )
                }
            }
            item {
                if (episodes.isNotEmpty()) {
                    val selected = groups.firstOrNull { it.key == groupKey } ?: groups.firstOrNull()
                    Column(Modifier.padding(top = 8.dp)) {
                        Row(
                            Modifier.fillMaxWidth().padding(horizontal = LumaSpace.page, vertical = 6.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text("选集", fontSize = 14.sp, fontWeight = FontWeight.Bold, color = tokens.text)
                            Text(" · 共 ${episodes.size} 集", fontSize = 10.5.sp, color = tokens.text4)
                            if (resumeEpisode != null) {
                                Text(
                                    " · 上次看到第 ${resumeEpisode.index} 集",
                                    fontSize = 10.5.sp,
                                    color = tokens.accent,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.weight(1f, fill = false),
                                )
                            } else {
                                Spacer(Modifier.weight(1f))
                            }
                            Spacer(Modifier.width(8.dp))
                            Text(
                                if (descending) "倒序" else "正序",
                                fontSize = 11.sp,
                                color = tokens.text2,
                                modifier = Modifier
                                    .clip(RoundedCornerShape(7.dp))
                                    .background(tokens.surface2)
                                    .clickable { descending = !descending }
                                    .padding(horizontal = 9.dp, vertical = 4.dp),
                            )
                        }
                        if (groups.size > 1) {
                            LazyRow(
                                contentPadding = PaddingValues(horizontal = LumaSpace.page),
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                                modifier = Modifier.padding(bottom = 8.dp),
                            ) {
                                items(groups) { group ->
                                    val active = group.key == selected?.key
                                    Text(
                                        group.title,
                                        fontSize = 11.sp,
                                        color = if (active) tokens.accent else tokens.text2,
                                        modifier = Modifier
                                            .clip(CircleShape)
                                            .background(if (active) tokens.accentSoft else tokens.surface2)
                                            .clickable { groupKey = group.key }
                                            .padding(horizontal = 12.dp, vertical = 6.dp),
                                    )
                                }
                            }
                        }
                        if (selected != null) {
                            val shown = if (descending) selected.episodes.reversed() else selected.episodes
                            Column(Modifier.padding(horizontal = LumaSpace.page)) {
                                shown.chunked(6).forEach { row ->
                                    Row(
                                        Modifier.fillMaxWidth().padding(vertical = 3.dp),
                                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                                    ) {
                                        row.forEach { episode ->
                                            val current = resumeEpisode?.index == episode.index
                                            Box(
                                                Modifier
                                                    .weight(1f)
                                                    .aspectRatio(1f)
                                                    .clip(RoundedCornerShape(8.dp))
                                                    .background(if (current) tokens.accentSoft else tokens.surface2)
                                                    .clickable { playEpisode(episode) },
                                                contentAlignment = Alignment.Center,
                                            ) {
                                                Text(
                                                    episode.name ?: "${episode.index}",
                                                    fontSize = 10.5.sp,
                                                    color = if (current) tokens.accent else tokens.text2,
                                                    maxLines = 1,
                                                    overflow = TextOverflow.Ellipsis,
                                                )
                                            }
                                        }
                                        repeat(6 - row.size) { Spacer(Modifier.weight(1f)) }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        // 页内全屏剧照：黑底、左右翻页、点按关闭、顶栏页码。
        stillAt?.let { start ->
            val stills = detail?.stills.orEmpty()
            if (stills.isNotEmpty()) {
                CatalogStillViewer(urls = stills, startIndex = start, onClose = { stillAt = null })
            }
        }
    }
}

@Composable
private fun CatalogDetailHero(
    item: CatalogItem,
    detail: CatalogDetail?,
    sourceName: String,
    onBack: () -> Unit,
) {
    val tokens = Luma.tokens
    val backdrop = detail?.backdropURL?.takeIf { it.isNotBlank() } ?: item.coverURL
    val aka = detail?.aka?.takeIf { it.isNotBlank() }
        ?: listOfNotNull(item.remark.takeIf { it.isNotBlank() }, sourceName).joinToString(" · ")
    Box(Modifier.fillMaxWidth().height(292.dp)) {
        LumaImage(backdrop, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
        Box(
            Modifier
                .fillMaxSize()
                .background(
                    Brush.verticalGradient(
                        colorStops = arrayOf(
                            0f to Color(0x400A0B0D),
                            0.45f to Color.Transparent,
                            0.78f to tokens.bg.copy(alpha = 0.86f),
                            1f to tokens.bg,
                        ),
                    ),
                ),
        )
        Box(
            Modifier
                .padding(top = 40.dp, start = LumaSpace.page)
                .size(32.dp)
                .clip(CircleShape)
                .background(Color(0x66000000))
                .clickable { onBack() },
            contentAlignment = Alignment.Center,
        ) {
            Text("‹", fontSize = 19.sp, color = Color.White)
        }
        Column(
            Modifier
                .align(Alignment.BottomStart)
                .fillMaxWidth()
                .padding(horizontal = LumaSpace.page)
                .padding(bottom = 8.dp),
        ) {
            Text(
                item.title,
                fontSize = 24.sp,
                fontWeight = FontWeight.Bold,
                color = tokens.text,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            if (aka.isNotBlank()) {
                Text(
                    aka,
                    fontSize = 11.sp,
                    color = tokens.text3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.padding(top = 4.dp),
                )
            }
        }
    }
}

@Composable
private fun CatalogDetailMeta(detail: CatalogDetail) {
    val tokens = Luma.tokens
    val score = detail.doubanScore ?: detail.rating
    val statuses = catalogStatusLabels(detail)
    if (score == null && statuses.isEmpty()) return
    Column(Modifier.fillMaxWidth().padding(horizontal = LumaSpace.page, vertical = 4.dp)) {
        if (score != null) {
            Row(
                Modifier.fillMaxWidth().padding(top = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                CatalogScoreRing(score)
                Spacer(Modifier.width(10.dp))
                Column(Modifier.weight(1f)) {
                    Text(
                        if (detail.doubanScore != null) "豆瓣评分" else "站点评分",
                        fontSize = 9.5.sp,
                        color = tokens.text4,
                    )
                    val notes = buildList {
                        detail.ratingCount?.takeIf { it > 0 }?.let { add("$it 人评分") }
                        val siteRating = detail.rating
                        if (detail.doubanScore != null && siteRating != null) {
                            add("站点 ${catalogScoreText(siteRating)}")
                        }
                        if (isEmpty()) add("满分 10 分")
                    }
                    Text(
                        notes.joinToString(" · "),
                        fontSize = 11.sp,
                        color = tokens.text2,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }
        if (statuses.isNotEmpty()) {
            Row(
                Modifier.fillMaxWidth().padding(top = 9.dp),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                statuses.forEach { label ->
                    Text(
                        label,
                        fontSize = 10.sp,
                        color = tokens.accent,
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(tokens.accentSoft)
                            .padding(horizontal = 8.dp, vertical = 3.dp),
                    )
                }
            }
        }
    }
}

/// 38dp 评分圆环：按 score/10 描一段弧，从 −90° 起画。
@Composable
private fun CatalogScoreRing(score: Double) {
    val tokens = Luma.tokens
    val ratio = (score / 10.0).coerceIn(0.0, 1.0).toFloat()
    Box(Modifier.size(38.dp), contentAlignment = Alignment.Center) {
        Canvas(Modifier.fillMaxSize()) {
            val stroke = 2.6.dp.toPx()
            val inset = stroke / 2f
            val arcSize = Size(size.width - stroke, size.height - stroke)
            drawArc(
                color = tokens.line2,
                startAngle = -90f,
                sweepAngle = 360f,
                useCenter = false,
                topLeft = Offset(inset, inset),
                size = arcSize,
                style = Stroke(width = stroke),
            )
            if (ratio > 0f) {
                drawArc(
                    color = tokens.accent,
                    startAngle = -90f,
                    sweepAngle = 360f * ratio,
                    useCenter = false,
                    topLeft = Offset(inset, inset),
                    size = arcSize,
                    style = Stroke(width = stroke, cap = StrokeCap.Round),
                )
            }
        }
        Text(
            catalogScoreText(score),
            fontSize = 12.sp,
            fontWeight = FontWeight.Bold,
            color = tokens.text,
        )
    }
}

/// 页内全屏剧照查看：黑底、左右翻页、点按关闭、顶栏页码。
@Composable
private fun CatalogStillViewer(urls: List<String>, startIndex: Int, onClose: () -> Unit) {
    if (urls.isEmpty()) return
    BackHandler { onClose() }
    val pager = rememberPagerState(initialPage = startIndex.coerceIn(0, urls.lastIndex)) { urls.size }
    Box(Modifier.fillMaxSize().background(Color.Black)) {
        HorizontalPager(state = pager, modifier = Modifier.fillMaxSize()) { page ->
            Box(
                Modifier.fillMaxSize().clickable { onClose() },
                contentAlignment = Alignment.Center,
            ) {
                LumaImage(urls[page], Modifier.fillMaxSize(), contentScale = ContentScale.Fit)
            }
        }
        Row(
            Modifier
                .fillMaxWidth()
                .padding(top = 40.dp, start = LumaSpace.page, end = LumaSpace.page),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(
                Modifier
                    .size(32.dp)
                    .clip(CircleShape)
                    .background(Color(0x66000000))
                    .clickable { onClose() },
                contentAlignment = Alignment.Center,
            ) {
                Icon(Icons.Outlined.Close, "关闭", tint = Color.White, modifier = Modifier.size(16.dp))
            }
            Spacer(Modifier.weight(1f))
            Text(
                "${pager.currentPage + 1} / ${urls.size}",
                fontSize = 12.sp,
                color = Color.White,
                modifier = Modifier
                    .clip(CircleShape)
                    .background(Color(0x66000000))
                    .padding(horizontal = 10.dp, vertical = 4.dp),
            )
        }
    }
}

// MARK: - 浏览 / 榜单

@Composable
internal fun CinemaBrowsePage(
    app: LumaApp,
    route: CinemaRoute.Browse,
    onOpen: (CatalogSource, CatalogItem) -> Unit,
    onBack: () -> Unit,
) {
    val tokens = Luma.tokens
    var list by remember(route.title, route.source.id) { mutableStateOf<List<CatalogItem>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var page by remember { mutableIntStateOf(1) }
    var hasMore by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    suspend fun load(next: Int) {
        withContext(Dispatchers.IO) {
            val provider = CatalogProviders.provider(route.source.kind)
            if (provider == null) {
                error = "这个站点类型还没有适配"
                return@withContext
            }
            runCatching {
                if (route.category != null) provider.category(route.source, route.category, next)
                else provider.home(route.source, next)
            }.onSuccess {
                list = if (next == 1) it.items else list + it.items
                page = next
                hasMore = it.hasMore
            }.onFailure { error = it.message ?: "读取失败" }
        }
        loading = false
    }

    LaunchedEffect(route) { load(1) }
    BackHandler { onBack() }
    Column(Modifier.fillMaxSize().background(tokens.bg)) {
        PageHeader(route.title, onBack)
        if (loading && list.isEmpty()) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                androidx.compose.material3.CircularProgressIndicator(
                    color = tokens.accent, strokeWidth = 2.dp, modifier = Modifier.size(24.dp),
                )
            }
            return
        }
        LazyVerticalGrid(
            columns = GridCells.Fixed(3),
            contentPadding = PaddingValues(start = 10.dp, end = 10.dp, top = 4.dp, bottom = 110.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            items(list.size) { index ->
                val item = list[index]
                Column(Modifier.clickable { onOpen(route.source, item) }) {
                    Box(
                        Modifier
                            .fillMaxWidth()
                            .aspectRatio(2f / 3f)
                            .clip(RoundedCornerShape(8.dp))
                            .background(tokens.surface2),
                    ) {
                        LumaImage(item.coverURL, Modifier.fillMaxSize())
                    }
                    Text(item.title, fontSize = 11.sp, color = tokens.text2, maxLines = 1,
                        overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 4.dp))
                }
            }
            if (hasMore) {
                item {
                    Box(
                        Modifier
                            .fillMaxWidth()
                            .padding(vertical = 14.dp)
                            .clickable { loading = true; app.scope.launch { load(page + 1) } },
                        contentAlignment = Alignment.Center,
                    ) {
                        Text("加载更多", fontSize = 12.sp, color = tokens.accent)
                    }
                }
            }
        }
        error?.let {
            Text(it, fontSize = 11.sp, color = tokens.danger,
                modifier = Modifier.padding(horizontal = LumaSpace.page))
        }
    }
}

@Composable
internal fun CinemaHotPage(
    app: LumaApp,
    entries: List<Pair<CatalogSource, CatalogItem>>,
    onBack: () -> Unit,
    onOpen: (CatalogSource, CatalogItem) -> Unit,
) {
    val tokens = Luma.tokens
    BackHandler { onBack() }
    Column(Modifier.fillMaxSize().background(tokens.bg)) {
        PageHeader("完整榜单", onBack)
        LazyVerticalGrid(
            columns = GridCells.Fixed(3),
            contentPadding = PaddingValues(start = 10.dp, end = 10.dp, bottom = 110.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
        items(entries.size) { index ->
            val (source, item) = entries[index]
            Column(Modifier.clickable { onOpen(source, item) }) {
                Box(
                    Modifier
                        .fillMaxWidth()
                        .aspectRatio(2f / 3f)
                        .clip(RoundedCornerShape(8.dp))
                        .background(tokens.surface2),
                ) {
                    LumaImage(item.coverURL, Modifier.fillMaxSize())
                    Text(
                        "${index + 1}",
                        fontSize = 10.sp,
                        fontWeight = FontWeight.Bold,
                        color = Color.White,
                        modifier = Modifier
                            .padding(5.dp)
                            .clip(RoundedCornerShape(4.dp))
                            .background(Color(0x99000000))
                            .padding(horizontal = 4.dp, vertical = 1.dp),
                    )
                }
                Text(item.title, fontSize = 11.sp, color = tokens.text2, maxLines = 1,
                    overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 4.dp))
            }
        }
        }
    }
}