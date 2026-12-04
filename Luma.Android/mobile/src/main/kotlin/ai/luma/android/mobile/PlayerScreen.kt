package ai.luma.android.mobile

import android.app.Activity
import android.content.Context
import android.content.pm.ActivityInfo
import android.view.ViewGroup
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.material.icons.filled.SkipPrevious
import androidx.compose.material.icons.outlined.AspectRatio
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.List
import androidx.compose.material.icons.outlined.LockOpen
import androidx.compose.material.icons.outlined.ScreenRotation
import androidx.compose.material.icons.outlined.Speed
import androidx.compose.material.icons.outlined.VolumeOff
import androidx.compose.material.icons.outlined.VolumeUp
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLifecycleOwner
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import ai.luma.android.core.EPGProgram
import kotlinx.coroutines.delay
import java.util.Locale
import kotlin.math.abs

/// 全局播放层：与 iOS 的 `MobilePlaybackCenter` + 独立播放窗口同一职责，
/// 铺在根视图最上面，覆盖任何页签与二级页。
@Composable
fun PlayerOverlay(app: LumaApp) {
    val request = app.playRequest ?: return
    PlayerScreen(app = app, request = request, onClose = { app.stopPlayback() })
}

private enum class PlayerPanel { None, Episodes, Info, Guide, Lines, Speed }

private enum class DragMode { None, Seek, Volume, Brightness }

@androidx.annotation.OptIn(UnstableApi::class)
@Composable
private fun PlayerScreen(app: LumaApp, request: PlayRequest, onClose: () -> Unit) {
    val context = LocalContext.current
    val activity = context as? Activity
    val view = LocalView.current
    val lifecycleOwner = LocalLifecycleOwner.current
    val prefs = remember { context.getSharedPreferences("luma.playback", Context.MODE_PRIVATE) }

    val episodes = remember(request) { request.episodes }
    var index by remember(request.url) {
        mutableIntStateOf(request.startIndex.coerceIn(0, maxOf(0, episodes.size - 1)))
    }
    fun urlAt(i: Int): String = episodes.getOrNull(i)?.url ?: request.url
    var currentUrl by remember(request.url) { mutableStateOf(urlAt(index)) }
    var currentHeaders by remember(request.url) { mutableStateOf(request.headers) }

    var isPlaying by remember { mutableStateOf(false) }
    var isBuffering by remember { mutableStateOf(true) }
    var durationMs by remember { mutableLongStateOf(0L) }
    var positionMs by remember { mutableLongStateOf(0L) }
    var errorText by remember { mutableStateOf<String?>(null) }
    var speed by remember { mutableFloatStateOf(1f) }
    var muted by remember { mutableStateOf(false) }
    var fillScreen by remember { mutableStateOf(false) }
    var locked by remember { mutableStateOf(false) }
    var showChrome by remember { mutableStateOf(true) }
    var panel by remember { mutableStateOf(PlayerPanel.None) }
    var resumeHint by remember { mutableStateOf<String?>(null) }
    var hudText by remember { mutableStateOf<String?>(null) }
    var seekFraction by remember { mutableFloatStateOf(-1f) }
    var dragMode by remember { mutableStateOf(DragMode.None) }
    var landscape by remember { mutableStateOf(true) }
    var infoExpanded by remember { mutableStateOf(false) }
    var guidePrograms by remember(request.url) { mutableStateOf(request.guide) }

    val resumeKey = buildString {
        append(request.progressKey ?: request.url)
        if (episodes.isNotEmpty()) append("#").append(index)
    }

    // 进入播放器就进全屏：隐藏系统栏，退出时恢复。
    DisposableEffect(Unit) {
        val controller = activity?.let { WindowCompat.getInsetsController(it.window, view) }
        controller?.hide(WindowInsetsCompat.Type.systemBars())
        controller?.systemBarsBehavior =
            WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        onDispose {
            controller?.show(WindowInsetsCompat.Type.systemBars())
            activity?.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
        }
    }

    val player = remember(currentUrl) {
        val dataSource = DefaultHttpDataSource.Factory()
            .setUserAgent(
                currentHeaders["User-Agent"]
                    ?: "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/124.0 Mobile Safari/537.36",
            )
            .setDefaultRequestProperties(currentHeaders)
            .setAllowCrossProtocolRedirects(true)
        ExoPlayer.Builder(context)
            .setMediaSourceFactory(DefaultMediaSourceFactory(dataSource))
            .build()
            .apply {
                setMediaItem(MediaItem.fromUri(currentUrl))
                prepare()
                playWhenReady = true
            }
    }

    DisposableEffect(player) {
        val listener = object : Player.Listener {
            override fun onIsPlayingChanged(playing: Boolean) {
                isPlaying = playing
            }

            override fun onPlaybackStateChanged(state: Int) {
                isBuffering = state == Player.STATE_BUFFERING
                when (state) {
                    Player.STATE_READY -> {
                        errorText = null
                        if (!isPlaying && player.playWhenReady) isPlaying = true
                    }
                    Player.STATE_ENDED -> {
                        prefs.edit().remove("pos:$resumeKey").apply()
                        if (index + 1 < episodes.size) {
                            index += 1
                            currentUrl = urlAt(index)
                            currentHeaders = request.headers
                            showChrome = true
                        }
                    }
                }
            }

            override fun onPlayerError(error: PlaybackException) {
                errorText = error.message ?: "这条线路暂时播不了"
                isBuffering = false
            }
        }
        player.addListener(listener)
        onDispose {
            runCatching { prefs.edit().putLong("pos:$resumeKey", player.currentPosition).apply() }
            // 收摊前落一条足迹：关掉播放器也能在「我的 › 观看足迹」里接着走。
            runCatching { app.recordTrail(request.copy(startIndex = index), player.currentPosition.coerceAtLeast(0), durationMs) }
            player.removeListener(listener)
            player.release()
        }
    }

    // 位置 / 时长：250ms 一次，够拖动条与时间标签用，也不至于每帧都读播放器。
    LaunchedEffect(player) {
        while (true) {
            positionMs = player.currentPosition.coerceAtLeast(0)
            durationMs = player.duration.takeIf { it != C.TIME_UNSET }?.coerceAtLeast(0) ?: 0
            isBuffering = player.playbackState == Player.STATE_BUFFERING
            delay(250)
        }
    }

    // 续播：时长就绪后只补一次，避免每次缓冲回来都跳。
    var resumeApplied by remember(resumeKey) { mutableStateOf(false) }
    LaunchedEffect(durationMs, resumeKey) {
        if (resumeApplied || durationMs <= 0) return@LaunchedEffect
        resumeApplied = true
        val saved = prefs.getLong("pos:$resumeKey", 0L)
        if (saved in 5_000 until (durationMs - 5_000)) {
            player.seekTo(saved)
            resumeHint = "已为你续播 ${clock(saved)}"
        }
    }
    LaunchedEffect(resumeHint) {
        if (resumeHint != null) {
            delay(2600)
            resumeHint = null
        }
    }
    LaunchedEffect(player, isPlaying) {
        if (!isPlaying) return@LaunchedEffect
        while (true) {
            delay(2_000)
            prefs.edit().putLong("pos:$resumeKey", player.currentPosition).apply()
            val position = player.currentPosition.coerceAtLeast(0)
            if (position > 2_000 || request.kind == "tv") {
                app.recordTrail(request.copy(startIndex = index), position, durationMs)
            }
        }
    }

    // 控制条自动收起：面板打开、拖动进度、锁定时不收。
    LaunchedEffect(showChrome, panel, dragMode) {
        if (showChrome && panel == PlayerPanel.None && dragMode == DragMode.None && !locked) {
            delay(4_000)
            showChrome = false
        }
    }
    LaunchedEffect(hudText) {
        if (hudText != null) {
            delay(900)
            hudText = null
        }
    }

    fun bumpChrome() {
        showChrome = true
    }

    fun seekTo(ms: Long) {
        player.seekTo(ms.coerceIn(0, maxOf(0, durationMs)))
        positionMs = player.currentPosition
        bumpChrome()
    }

    fun flashHud(text: String) {
        hudText = text
    }

    fun togglePlay() {
        if (player.isPlaying) player.pause() else player.play()
        bumpChrome()
    }

    fun skip(seconds: Int) {
        seekTo(player.currentPosition + seconds * 1000L)
        flashHud(if (seconds > 0) "快进 ${seconds} 秒" else "快退 ${-seconds} 秒")
    }

    fun switchEpisode(next: Int) {
        if (next !in episodes.indices) return
        index = next
        currentUrl = urlAt(next)
        currentHeaders = request.headers
        panel = PlayerPanel.None
        showChrome = true
    }

    fun switchLine(line: PlayLine) {
        if (line.url == currentUrl) return
        currentUrl = line.url
        currentHeaders = line.headers
        panel = PlayerPanel.None
        showChrome = true
    }

    fun toggleOrientation() {
        landscape = !landscape
        activity?.requestedOrientation = if (landscape) {
            ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
        } else {
            ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
        }
        bumpChrome()
    }

    BackHandler {
        if (panel != PlayerPanel.None) {
            panel = PlayerPanel.None
            showChrome = true
        } else if (locked) {
            locked = false
            showChrome = true
        } else {
            onClose()
        }
    }

    DisposableEffect(lifecycleOwner) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_STOP) {
                prefs.edit().putLong("pos:$resumeKey", player.currentPosition).apply()
                player.pause()
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }

    val nowProgram = remember(guidePrograms) {
        val now = System.currentTimeMillis()
        guidePrograms.firstOrNull { now in it.startMs until it.endMs }
    }

    Box(Modifier.fillMaxSize().background(Color(0xFF0A0B0D))) {
        AndroidView(
            factory = { viewContext ->
                PlayerView(viewContext).apply {
                    this.player = player
                    useController = false
                    setShowBuffering(PlayerView.SHOW_BUFFERING_NEVER)
                    setBackgroundColor(android.graphics.Color.BLACK)
                    layoutParams = ViewGroup.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT,
                        ViewGroup.LayoutParams.MATCH_PARENT,
                    )
                    resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
                }
            },
            update = { view0 ->
                view0.resizeMode = if (fillScreen) {
                    AspectRatioFrameLayout.RESIZE_MODE_FILL
                } else {
                    AspectRatioFrameLayout.RESIZE_MODE_FIT
                }
            },
            modifier = Modifier.fillMaxSize(),
        )

        // 手势层：单击显隐控制条、双击左右快退快进、上下滑亮度 / 音量、横滑进度。
        Box(
            Modifier
                .fillMaxSize()
                .pointerInput(locked) {
                    if (locked) return@pointerInput
                    detectTapGestures(
                        onTap = {
                            if (panel == PlayerPanel.None) showChrome = !showChrome
                        },
                        onDoubleTap = { offset ->
                            val third = size.width / 3f
                            when {
                                offset.x < third -> skip(-10)
                                offset.x > third * 2 -> skip(10)
                                else -> togglePlay()
                            }
                        },
                    )
                }
                .pointerInput(locked, durationMs) {
                    if (locked) return@pointerInput
                    var accumulated = Offset.Zero
                    var startPosition = 0L
                    var startVolume = 1f
                    detectDragGestures(
                        onDragStart = {
                            accumulated = Offset.Zero
                            dragMode = DragMode.None
                            startPosition = player.currentPosition
                            startVolume = player.volume
                        },
                        onDragEnd = {
                            if (dragMode == DragMode.Seek && durationMs > 0 && seekFraction >= 0f) {
                                seekTo((durationMs * seekFraction).toLong())
                            }
                            dragMode = DragMode.None
                            seekFraction = -1f
                        },
                        onDragCancel = {
                            dragMode = DragMode.None
                            seekFraction = -1f
                        },
                        onDrag = { change, amount ->
                            accumulated += amount
                            if (dragMode == DragMode.None) {
                                dragMode = when {
                                    abs(accumulated.x) > abs(accumulated.y) && durationMs > 0 -> DragMode.Seek
                                    change.position.x > size.width / 2f -> DragMode.Volume
                                    else -> DragMode.Brightness
                                }
                            }
                            when (dragMode) {
                                DragMode.Seek -> {
                                    val base = if (durationMs > 0) startPosition.toFloat() / durationMs else 0f
                                    seekFraction = (base + accumulated.x / size.width).coerceIn(0f, 1f)
                                    positionMs = (durationMs * seekFraction).toLong()
                                }
                                DragMode.Volume -> {
                                    player.volume = (startVolume - accumulated.y / size.height).coerceIn(0f, 1f)
                                    flashHud("音量 ${(player.volume * 100).toInt()}%")
                                }
                                DragMode.Brightness -> {
                                    val window = activity?.window
                                    if (window != null) {
                                        val current = window.attributes.screenBrightness.takeIf { it >= 0 } ?: 0.5f
                                        val value = (current - accumulated.y / size.height).coerceIn(0.05f, 1f)
                                        window.attributes = window.attributes.apply { screenBrightness = value }
                                        flashHud("亮度 ${(value * 100).toInt()}%")
                                    }
                                }
                                DragMode.None -> Unit
                            }
                            change.consume()
                        },
                    )
                },
        )

        if (isBuffering && errorText == null) {
            Column(
                Modifier
                    .align(Alignment.Center)
                    .clip(RoundedCornerShape(14.dp))
                    .background(Color(0x73000000))
                    .padding(horizontal = 18.dp, vertical = 14.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                androidx.compose.material3.CircularProgressIndicator(
                    color = Color.White,
                    strokeWidth = 2.dp,
                    modifier = Modifier.size(22.dp),
                )
                Text(
                    "正在缓冲…",
                    fontSize = 11.5.sp,
                    color = Color.White.copy(alpha = 0.72f),
                    modifier = Modifier.padding(top = 9.dp),
                )
            }
        }

        hudText?.let {
            Text(
                it,
                fontSize = 13.sp,
                fontWeight = FontWeight.SemiBold,
                color = Color.White,
                modifier = Modifier
                    .align(Alignment.Center)
                    .clip(RoundedCornerShape(10.dp))
                    .background(Color(0xB3000000))
                    .padding(horizontal = 14.dp, vertical = 8.dp),
            )
        }

        seekFraction.takeIf { it >= 0f && durationMs > 0 }?.let { fraction ->
            Text(
                "${clock((durationMs * fraction).toLong())} / ${clock(durationMs)}",
                fontSize = 13.sp,
                fontWeight = FontWeight.SemiBold,
                color = Color.White,
                modifier = Modifier
                    .align(Alignment.Center)
                    .clip(RoundedCornerShape(10.dp))
                    .background(Color(0xB3000000))
                    .padding(horizontal = 14.dp, vertical = 8.dp),
            )
        }

        resumeHint?.let {
            Text(
                it,
                fontSize = 11.5.sp,
                color = Color.White,
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .padding(bottom = 150.dp)
                    .clip(CircleShape)
                    .background(Color(0xA6000000))
                    .padding(horizontal = 12.dp, vertical = 6.dp),
            )
        }

        errorText?.let { message ->
            Column(
                Modifier
                    .align(Alignment.Center)
                    .padding(horizontal = 28.dp)
                    .clip(RoundedCornerShape(16.dp))
                    .background(Color(0xE61A1A1C))
                    .padding(18.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Text("这条线路暂时播不了", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
                Text(
                    message,
                    fontSize = 11.sp,
                    color = Color.White.copy(alpha = 0.62f),
                    textAlign = TextAlign.Center,
                    modifier = Modifier.padding(top = 6.dp),
                )
                Text(
                    "重试",
                    fontSize = 12.5.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = Color.White,
                    modifier = Modifier
                        .padding(top = 14.dp)
                        .clip(CircleShape)
                        .background(MobileBrand.amber)
                        .clickable {
                            errorText = null
                            player.prepare()
                            player.play()
                        }
                        .padding(horizontal = 20.dp, vertical = 8.dp),
                )
            }
        }

        if (!locked && showChrome && panel == PlayerPanel.None) {
            PlayerChrome(
                request = request,
                title = episodes.getOrNull(index)?.let { "${request.title} · ${it.title}" } ?: request.title,
                subtitle = request.channelSubtitle ?: request.subtitle,
                nowProgram = nowProgram,
                isPlaying = isPlaying,
                positionMs = if (seekFraction >= 0f) (durationMs * seekFraction).toLong() else positionMs,
                durationMs = durationMs,
                seekFraction = seekFraction,
                speed = speed,
                muted = muted,
                fillScreen = fillScreen,
                hasInfo = request.info != null,
                hasEpisodes = episodes.size > 1,
                hasGuide = guidePrograms.isNotEmpty(),
                hasLines = request.lines.size > 1,
                onClose = onClose,
                onTogglePlay = { togglePlay() },
                onPrevious = {
                    if (episodes.size > 1) switchEpisode(index - 1)
                },
                onNext = {
                    if (episodes.size > 1) switchEpisode(index + 1)
                },
                onSeek = { fraction -> seekTo((durationMs * fraction).toLong()) },
                onSeekPreview = { fraction -> seekFraction = fraction },
                onPanel = { target ->
                    panel = if (panel == target) PlayerPanel.None else target
                    bumpChrome()
                },
                onSpeed = { value ->
                    speed = value
                    player.setPlaybackSpeed(value)
                    panel = PlayerPanel.None
                    bumpChrome()
                },
                onFill = {
                    fillScreen = !fillScreen
                    bumpChrome()
                },
                onMute = {
                    muted = !muted
                    player.volume = if (muted) 0f else 1f
                    bumpChrome()
                },
                onRotate = { toggleOrientation() },
                onLock = {
                    locked = true
                    showChrome = false
                },
            )
        }

        if (locked) {
            Box(
                Modifier
                    .align(Alignment.TopEnd)
                    .padding(top = 44.dp, end = 20.dp)
                    .size(40.dp)
                    .clip(CircleShape)
                    .background(Color(0x66000000))
                    .clickable {
                        locked = false
                        showChrome = true
                    },
                contentAlignment = Alignment.Center,
            ) {
                Icon(Icons.Outlined.LockOpen, "解锁", tint = Color.White, modifier = Modifier.size(18.dp))
            }
        }

        when (panel) {
            PlayerPanel.Episodes -> EpisodePanel(
                episodes = episodes,
                current = index,
                title = request.title,
                onSelect = { switchEpisode(it) },
                onClose = {
                    panel = PlayerPanel.None
                    showChrome = true
                },
            )
            PlayerPanel.Info -> request.info?.let { info ->
                InfoPanel(
                    info = info,
                    expanded = infoExpanded,
                    onExpand = { infoExpanded = !infoExpanded },
                    onClose = {
                        panel = PlayerPanel.None
                        showChrome = true
                    },
                )
            }
            PlayerPanel.Guide -> GuidePanel(
                channelName = request.channelName ?: request.title,
                programs = guidePrograms,
                onClose = {
                    panel = PlayerPanel.None
                    showChrome = true
                },
            )
            PlayerPanel.Lines -> LinesPanel(
                lines = request.lines,
                currentURL = currentUrl,
                onSelect = { switchLine(it) },
                onClose = {
                    panel = PlayerPanel.None
                    showChrome = true
                },
            )
            PlayerPanel.Speed -> SpeedPanel(
                speed = speed,
                onSelect = { value ->
                    speed = value
                    player.setPlaybackSpeed(value)
                    panel = PlayerPanel.None
                    showChrome = true
                },
            )
            PlayerPanel.None -> Unit
        }
    }
}

// MARK: - 控制层

@Composable
private fun PlayerChrome(
    request: PlayRequest,
    title: String,
    subtitle: String?,
    nowProgram: EPGProgram?,
    isPlaying: Boolean,
    positionMs: Long,
    durationMs: Long,
    seekFraction: Float,
    speed: Float,
    muted: Boolean,
    fillScreen: Boolean,
    hasInfo: Boolean,
    hasEpisodes: Boolean,
    hasGuide: Boolean,
    hasLines: Boolean,
    onClose: () -> Unit,
    onTogglePlay: () -> Unit,
    onPrevious: () -> Unit,
    onNext: () -> Unit,
    onSeek: (Float) -> Unit,
    onSeekPreview: (Float) -> Unit,
    onPanel: (PlayerPanel) -> Unit,
    onSpeed: (Float) -> Unit,
    onFill: () -> Unit,
    onMute: () -> Unit,
    onRotate: () -> Unit,
    onLock: () -> Unit,
) {
    Box(Modifier.fillMaxSize()) {
        // 上下的薄渐变：保证白字在亮画面上也读得清，但不盖深色板。
        Box(
            Modifier
                .fillMaxSize()
                .background(
                    Brush.verticalGradient(
                        0f to Color.Black.copy(alpha = 0.42f),
                        0.25f to Color.Transparent,
                        0.7f to Color.Transparent,
                        1f to Color.Black.copy(alpha = 0.62f),
                    ),
                ),
        )
        Column(Modifier.fillMaxSize().padding(horizontal = 14.dp, vertical = 10.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Box(
                    Modifier
                        .size(36.dp)
                        .clickable { onClose() },
                    contentAlignment = Alignment.Center,
                ) {
                    Text("⌄", fontSize = 22.sp, color = Color.White)
                }
                Spacer(Modifier.width(6.dp))
                Column(Modifier.weight(1f)) {
                    Text(
                        title,
                        fontSize = 14.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = Color.White,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    val second = when {
                        nowProgram != null -> "${nowProgram.title} · ${clock(nowProgram.startMs)}–${clock(nowProgram.endMs)}"
                        !subtitle.isNullOrBlank() -> subtitle
                        else -> null
                    }
                    if (second != null) {
                        Text(
                            second,
                            fontSize = 10.5.sp,
                            color = Color.White.copy(alpha = 0.6f),
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
                ChromeIcon(Icons.Outlined.ScreenRotation, "横竖屏") { onRotate() }
                ChromeIcon(Icons.Filled.Lock, "锁定") { onLock() }
            }

            Spacer(Modifier.weight(1f))

            Row(
                Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.Center,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                if (hasEpisodes) {
                    RoundSkipButton(Icons.Filled.SkipPrevious, enabled = true) { onPrevious() }
                    Spacer(Modifier.width(22.dp))
                }
                Box(
                    Modifier
                        .size(64.dp)
                        .clip(CircleShape)
                        .background(Color.White.copy(alpha = 0.12f))
                        .clickable { onTogglePlay() },
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        if (isPlaying) Icons.Filled.Pause else Icons.Filled.PlayArrow,
                        if (isPlaying) "暂停" else "播放",
                        tint = Color.White,
                        modifier = Modifier.size(30.dp),
                    )
                }
                if (hasEpisodes) {
                    Spacer(Modifier.width(22.dp))
                    RoundSkipButton(Icons.Filled.SkipNext, enabled = true) { onNext() }
                }
            }

            Spacer(Modifier.weight(1f))

            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    clock(positionMs),
                    fontSize = 11.5.sp,
                    color = Color.White.copy(alpha = 0.75f),
                    fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace,
                    modifier = Modifier.width(52.dp),
                )
                Timeline(
                    fraction = if (seekFraction >= 0f) seekFraction else {
                        if (durationMs > 0) (positionMs.toFloat() / durationMs).coerceIn(0f, 1f) else 0f
                    },
                    enabled = durationMs > 0,
                    onSeek = onSeek,
                    onPreview = onSeekPreview,
                    modifier = Modifier.weight(1f),
                )
                Text(
                    if (durationMs > 0) clock(durationMs) else "直播",
                    fontSize = 11.5.sp,
                    color = Color.White.copy(alpha = 0.75f),
                    fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace,
                    textAlign = TextAlign.End,
                    modifier = Modifier.width(52.dp),
                )
            }

            Spacer(Modifier.height(4.dp))

            Row(Modifier.fillMaxWidth()) {
                if (hasInfo) {
                    DockButton(Icons.Outlined.Info, "详情", tint = MobileBrand.gold) {
                        onPanel(PlayerPanel.Info)
                    }
                }
                if (hasEpisodes) {
                    DockButton(Icons.Outlined.List, "选集") { onPanel(PlayerPanel.Episodes) }
                }
                DockButton(
                    Icons.Outlined.Speed,
                    if (speed == 1f) "倍速" else "${trimSpeed(speed)}× 倍速",
                    active = speed != 1f,
                ) { onPanel(PlayerPanel.Speed) }
                DockButton(
                    Icons.Outlined.AspectRatio,
                    if (fillScreen) "适应" else "铺满",
                    active = fillScreen,
                ) { onFill() }
                DockButton(
                    if (muted) Icons.Outlined.VolumeOff else Icons.Outlined.VolumeUp,
                    if (muted) "取消静音" else "音量",
                    active = muted,
                ) { onMute() }
                if (hasGuide) {
                    DockButton(Icons.Outlined.List, "节目单") { onPanel(PlayerPanel.Guide) }
                }
                if (hasLines) {
                    DockButton(Icons.Outlined.List, "换源") { onPanel(PlayerPanel.Lines) }
                }
            }
        }
    }
}

@Composable
private fun ChromeIcon(icon: ImageVector, description: String, onClick: () -> Unit) {
    Box(
        Modifier
            .size(34.dp)
            .clickable { onClick() },
        contentAlignment = Alignment.Center,
    ) {
        Icon(icon, description, tint = Color.White.copy(alpha = 0.92f), modifier = Modifier.size(17.dp))
    }
}

@Composable
private fun RoundSkipButton(icon: ImageVector, enabled: Boolean, onClick: () -> Unit) {
    Box(
        Modifier
            .size(34.dp)
            .clip(CircleShape)
            .background(Color.White.copy(alpha = 0.12f))
            .clickable(enabled = enabled) { onClick() },
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            icon,
            null,
            tint = Color.White.copy(alpha = if (enabled) 0.92f else 0.26f),
            modifier = Modifier.size(16.dp),
        )
    }
}

@Composable
private fun RowScope.DockButton(
    icon: ImageVector,
    label: String,
    active: Boolean = false,
    tint: Color? = null,
    onClick: () -> Unit,
) {
    Column(
        Modifier
            .weight(1f)
            .clickable { onClick() }
            .padding(vertical = 2.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Icon(
            icon,
            label,
            tint = if (active) MobileBrand.gold else (tint ?: Color.White.copy(alpha = 0.88f)),
            modifier = Modifier.size(15.dp),
        )
        Spacer(Modifier.height(3.dp))
        Text(
            label,
            fontSize = 9.sp,
            color = if (active) MobileBrand.gold else Color.White.copy(alpha = 0.72f),
            maxLines = 1,
        )
    }
}

/// 进度条：暮金轨道 + 白色拇指；点一下跳转，横向拖动跟随。
@Composable
private fun Timeline(
    fraction: Float,
    enabled: Boolean,
    onSeek: (Float) -> Unit,
    onPreview: (Float) -> Unit,
    modifier: Modifier = Modifier,
) {
    var width by remember { mutableFloatStateOf(1f) }
    var dragging by remember { mutableStateOf(false) }
    var dragFraction by remember { mutableFloatStateOf(-1f) }
    Box(
        modifier
            .height(24.dp)
            .pointerInput(enabled) {
                if (!enabled) return@pointerInput
                detectTapGestures { offset ->
                    val value = (offset.x / width).coerceIn(0f, 1f)
                    onSeek(value)
                }
            }
            .pointerInput(enabled) {
                if (!enabled) return@pointerInput
                detectDragGestures(
                    onDragStart = {
                        dragging = true
                        dragFraction = -1f
                    },
                    onDragEnd = {
                        dragging = false
                        onSeek(if (dragFraction >= 0f) dragFraction else fraction)
                        dragFraction = -1f
                    },
                    onDragCancel = {
                        dragging = false
                        dragFraction = -1f
                    },
                    onDrag = { change, _ ->
                        if (width > 0) {
                            val value = (change.position.x / width).coerceIn(0f, 1f)
                            dragFraction = value
                            onPreview(value)
                        }
                        change.consume()
                    },
                )
            },
        contentAlignment = Alignment.CenterStart,
    ) {
        val shown = if (dragging && dragFraction >= 0f) dragFraction else fraction
        androidx.compose.foundation.Canvas(Modifier.fillMaxSize()) {
            width = size.width
            val trackHeight = 3.5.dp.toPx()
            val y = size.height / 2
            drawRoundRect(
                color = Color.White.copy(alpha = 0.22f),
                topLeft = Offset(0f, y - trackHeight / 2),
                size = androidx.compose.ui.geometry.Size(size.width, trackHeight),
                cornerRadius = androidx.compose.ui.geometry.CornerRadius(trackHeight / 2),
            )
            drawRoundRect(
                brush = Brush.horizontalGradient(listOf(MobileBrand.gold, MobileBrand.amber)),
                topLeft = Offset(0f, y - trackHeight / 2),
                size = androidx.compose.ui.geometry.Size(size.width * shown, trackHeight),
                cornerRadius = androidx.compose.ui.geometry.CornerRadius(trackHeight / 2),
            )
            val knob = if (dragging) 15.dp.toPx() else 10.dp.toPx()
            val x = (size.width * shown).coerceIn(0f, size.width)
            drawCircle(Color.White, radius = knob / 2, center = Offset(x, y))
        }
    }
}

// MARK: - 面板

@Composable
private fun PanelCard(
    onClose: () -> Unit,
    content: @Composable () -> Unit,
) {
    Box(
        Modifier
            .fillMaxSize()
            .background(Color.Black.copy(alpha = 0.42f))
            .clickable { onClose() },
        contentAlignment = Alignment.BottomCenter,
    ) {
        Column(
            Modifier
                .padding(horizontal = 16.dp)
                .padding(bottom = 14.dp)
                .fillMaxWidth()
                .clip(RoundedCornerShape(18.dp))
                .background(Color(0xDB000000))
                .clickable(enabled = false) {}
                .padding(14.dp),
        ) {
            content()
        }
    }
}

@Composable
private fun EpisodePanel(
    episodes: List<PlayEpisode>,
    current: Int,
    title: String,
    onSelect: (Int) -> Unit,
    onClose: () -> Unit,
) {
    PanelCard(onClose) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text("选集", fontSize = 14.sp, fontWeight = FontWeight.Bold, color = Color.White)
                Text(
                    "正在播 ${episodes.getOrNull(current)?.title ?: "第 ${current + 1} 集"} · 共 ${episodes.size} 集",
                    fontSize = 10.5.sp,
                    color = Color.White.copy(alpha = 0.55f),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            RoundSkipButton(Icons.Filled.SkipPrevious, enabled = current > 0) { onSelect(current - 1) }
            Spacer(Modifier.width(6.dp))
            RoundSkipButton(Icons.Filled.SkipNext, enabled = current < episodes.lastIndex) { onSelect(current + 1) }
            Spacer(Modifier.width(6.dp))
            Box(
                Modifier
                    .size(30.dp)
                    .clip(CircleShape)
                    .background(Color.White.copy(alpha = 0.12f))
                    .clickable { onClose() },
                contentAlignment = Alignment.Center,
            ) {
                Icon(Icons.Filled.Close, "关闭", tint = Color.White.copy(alpha = 0.8f),
                    modifier = Modifier.size(13.dp))
            }
        }
        Spacer(Modifier.height(12.dp))
        LazyVerticalGrid(
            columns = GridCells.Fixed(5),
            horizontalArrangement = Arrangement.spacedBy(7.dp),
            verticalArrangement = Arrangement.spacedBy(7.dp),
            contentPadding = PaddingValues(vertical = 2.dp),
            modifier = Modifier.heightIn(max = 160.dp),
        ) {
            items(episodes.size) { i ->
                val active = i == current
                Box(
                    Modifier
                        .height(44.dp)
                        .clip(RoundedCornerShape(10.dp))
                        .background(if (active) Color.White else Color.White.copy(alpha = 0.10f))
                        .clickable { onSelect(i) },
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        "${i + 1}",
                        fontSize = 14.sp,
                        fontWeight = if (active) FontWeight.Bold else FontWeight.Medium,
                        color = if (active) Color.Black else Color.White.copy(alpha = 0.92f),
                    )
                }
            }
        }
    }
}

@Composable
private fun InfoPanel(
    info: PlayInfo,
    expanded: Boolean,
    onExpand: () -> Unit,
    onClose: () -> Unit,
) {
    PanelCard(onClose) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(info.title, fontSize = 15.sp, fontWeight = FontWeight.Bold, color = Color.White,
                maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
            Box(
                Modifier
                    .size(30.dp)
                    .clip(CircleShape)
                    .background(Color.White.copy(alpha = 0.12f))
                    .clickable { onClose() },
                contentAlignment = Alignment.Center,
            ) {
                Icon(Icons.Filled.Close, "关闭", tint = Color.White.copy(alpha = 0.8f),
                    modifier = Modifier.size(13.dp))
            }
        }
        Row(Modifier.padding(top = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            info.rating?.let {
                Text(it, fontSize = 12.sp, fontWeight = FontWeight.Bold, color = MobileBrand.gold)
                Spacer(Modifier.width(8.dp))
            }
            info.duration?.let {
                Text(it, fontSize = 10.5.sp, color = Color.White.copy(alpha = 0.55f))
            }
        }
        info.synopsis?.takeIf { it.isNotBlank() }?.let { synopsis ->
            Text(
                synopsis,
                fontSize = 12.sp,
                color = Color.White.copy(alpha = 0.78f),
                maxLines = if (expanded) Int.MAX_VALUE else 3,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(top = 8.dp).clickable { onExpand() },
            )
        }
        if (info.facts.isNotEmpty()) {
            Column(Modifier.padding(top = 8.dp)) {
                info.facts.chunked(2).forEach { row ->
                    Row(Modifier.fillMaxWidth().padding(vertical = 2.dp)) {
                        row.forEach { (label, value) ->
                            Column(Modifier.weight(1f)) {
                                Text(label, fontSize = 9.5.sp, color = Color.White.copy(alpha = 0.45f))
                                Text(value, fontSize = 11.5.sp, color = Color.White.copy(alpha = 0.82f),
                                    maxLines = 2, overflow = TextOverflow.Ellipsis)
                            }
                        }
                        if (row.size == 1) Spacer(Modifier.weight(1f))
                    }
                }
            }
        }
        if (info.cast.isNotEmpty()) {
            Text("主演 · ${info.cast.joinToString(" / ")}",
                fontSize = 11.sp, color = Color.White.copy(alpha = 0.6f),
                maxLines = 2, overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(top = 8.dp))
        }
        if (info.tags.isNotEmpty()) {
            LazyRow(Modifier.padding(top = 8.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                items(info.tags) { tag ->
                    Text(
                        tag,
                        fontSize = 10.sp,
                        color = Color.White.copy(alpha = 0.7f),
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(Color.White.copy(alpha = 0.10f))
                            .padding(horizontal = 8.dp, vertical = 3.dp),
                    )
                }
            }
        }
    }
}

@Composable
private fun GuidePanel(channelName: String, programs: List<EPGProgram>, onClose: () -> Unit) {
    val now = System.currentTimeMillis()
    PanelCard(onClose) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text("节目单", fontSize = 14.sp, fontWeight = FontWeight.Bold, color = Color.White)
                Text(channelName, fontSize = 10.5.sp, color = Color.White.copy(alpha = 0.55f))
            }
            Box(
                Modifier
                    .size(30.dp)
                    .clip(CircleShape)
                    .background(Color.White.copy(alpha = 0.12f))
                    .clickable { onClose() },
                contentAlignment = Alignment.Center,
            ) {
                Icon(Icons.Filled.Close, "关闭", tint = Color.White.copy(alpha = 0.8f),
                    modifier = Modifier.size(13.dp))
            }
        }
        if (programs.isEmpty()) {
            Text(
                "这个频道暂时没有节目单。",
                fontSize = 11.5.sp,
                color = Color.White.copy(alpha = 0.5f),
                modifier = Modifier.padding(vertical = 18.dp),
            )
            return@PanelCard
        }
        LazyColumn(Modifier.heightIn(max = 230.dp).padding(top = 10.dp)) {
            items(programs, key = { it.id }) { program ->
                val live = now in program.startMs until program.endMs
                Row(
                    Modifier
                        .fillMaxWidth()
                        .padding(vertical = 7.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column(Modifier.width(44.dp)) {
                        Text(
                            clock(program.startMs),
                            fontSize = 10.5.sp,
                            color = if (live) MobileBrand.gold else Color.White.copy(alpha = 0.55f),
                            fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace,
                        )
                        Text(
                            clock(program.endMs),
                            fontSize = 9.sp,
                            color = Color.White.copy(alpha = 0.3f),
                            fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace,
                        )
                    }
                    Text(
                        program.title,
                        fontSize = 12.5.sp,
                        fontWeight = if (live) FontWeight.SemiBold else FontWeight.Normal,
                        color = if (live) Color.White else Color.White.copy(alpha = 0.75f),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (live) {
                        Spacer(Modifier.width(6.dp))
                        Text(
                            "正在播",
                            fontSize = 9.sp,
                            color = MobileBrand.gold,
                            modifier = Modifier
                                .clip(CircleShape)
                                .background(MobileBrand.gold.copy(alpha = 0.18f))
                                .padding(horizontal = 6.dp, vertical = 1.dp),
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun LinesPanel(
    lines: List<PlayLine>,
    currentURL: String,
    onSelect: (PlayLine) -> Unit,
    onClose: () -> Unit,
) {
    PanelCard(onClose) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("换源", fontSize = 14.sp, fontWeight = FontWeight.Bold, color = Color.White,
                modifier = Modifier.weight(1f))
            Box(
                Modifier
                    .size(30.dp)
                    .clip(CircleShape)
                    .background(Color.White.copy(alpha = 0.12f))
                    .clickable { onClose() },
                contentAlignment = Alignment.Center,
            ) {
                Icon(Icons.Filled.Close, "关闭", tint = Color.White.copy(alpha = 0.8f),
                    modifier = Modifier.size(13.dp))
            }
        }
        LazyColumn(Modifier.heightIn(max = 230.dp).padding(top = 8.dp)) {
            items(lines.size) { i ->
                val line = lines[i]
                val active = line.url == currentURL || line.title == currentURL
                Row(
                    Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(9.dp))
                        .clickable { onSelect(line) }
                        .padding(horizontal = 8.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        line.sourceName,
                        fontSize = 9.5.sp,
                        color = Color.White.copy(alpha = 0.45f),
                        modifier = Modifier.width(64.dp),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        line.title,
                        fontSize = 12.5.sp,
                        color = if (active) MobileBrand.gold else Color.White.copy(alpha = 0.86f),
                        modifier = Modifier.weight(1f),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        if (active) "正在用" else "切换",
                        fontSize = 10.5.sp,
                        color = if (active) MobileBrand.gold else Color.White.copy(alpha = 0.5f),
                    )
                }
            }
        }
    }
}

@Composable
private fun SpeedPanel(speed: Float, onSelect: (Float) -> Unit) {
    Box(
        Modifier
            .fillMaxSize()
            .background(Color.Black.copy(alpha = 0.42f))
            .clickable { },
        contentAlignment = Alignment.BottomCenter,
    ) {
        Column(
            Modifier
                .padding(horizontal = 16.dp)
                .padding(bottom = 108.dp)
                .clip(RoundedCornerShape(16.dp))
                .background(Color(0xDB000000))
                .padding(14.dp),
        ) {
            Text("播放速度", fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
            Spacer(Modifier.height(8.dp))
            Row {
                listOf(0.5f, 0.75f, 1f, 1.25f, 1.5f, 2f).forEach { value ->
                    val active = speed == value
                    Text(
                        if (value == 1f) "正常" else "${trimSpeed(value)}×",
                        fontSize = 12.sp,
                        fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                        color = if (active) Color.Black else Color.White.copy(alpha = 0.85f),
                        modifier = Modifier
                            .padding(end = 6.dp)
                            .clip(CircleShape)
                            .background(if (active) MobileBrand.gold else Color.White.copy(alpha = 0.10f))
                            .clickable { onSelect(value) }
                            .padding(horizontal = 12.dp, vertical = 7.dp),
                    )
                }
            }
        }
    }
}

// MARK: - 小工具

private fun clock(ms: Long): String {
    val total = (ms / 1000).coerceAtLeast(0)
    val hours = total / 3600
    val minutes = (total % 3600) / 60
    val seconds = total % 60
    return if (hours > 0) {
        String.format(Locale.US, "%d:%02d:%02d", hours, minutes, seconds)
    } else {
        String.format(Locale.US, "%02d:%02d", minutes, seconds)
    }
}

private fun trimSpeed(value: Float): String =
    if (value == value.toInt().toFloat()) value.toInt().toString() else value.toString().trimEnd('0').trimEnd('.')