package ai.luma.android.mobile

import android.Manifest
import android.app.Activity
import android.app.PictureInPictureParams
import android.content.Context
import android.content.Intent
import android.content.pm.ActivityInfo
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Rect
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Rational
import android.view.PixelCopy
import android.view.ViewGroup
import android.view.WindowManager
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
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
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.material.icons.filled.SkipPrevious
import androidx.compose.material.icons.outlined.AspectRatio
import androidx.compose.material.icons.outlined.Cast
import androidx.compose.material.icons.outlined.GraphicEq
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.List
import androidx.compose.material.icons.outlined.Palette
import androidx.compose.material.icons.outlined.LockOpen
import androidx.compose.material.icons.outlined.PictureInPictureAlt
import androidx.compose.material.icons.outlined.ScreenRotation
import androidx.compose.material.icons.outlined.Speed
import androidx.compose.material.icons.outlined.Subtitles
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
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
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
import androidx.core.content.ContextCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.media3.common.C
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.TrackGroup
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.util.UnstableApi
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import ai.luma.android.core.EPGProgram
import ai.luma.android.core.TVChannelHealth
import ai.luma.android.core.TVCatchUpMemory
import ai.luma.android.core.TVLineBlocklist
import ai.luma.android.core.TVLineMemory
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.abs

/// 全局播放层：与 iOS 的 `MobilePlaybackCenter` + 独立播放窗口同一职责，
/// 铺在根视图最上面，覆盖任何页签与二级页。
@Composable
fun PlayerOverlay(app: LumaApp) {
    val request = app.playRequest ?: return
    PlayerScreen(app = app, request = request, onClose = { app.stopPlayback() })
}

private enum class PlayerPanel { None, Episodes, Info, Guide, Lines, Speed, Tracks, Marks, Audio, Picture, Cast }

private enum class DragMode { None, Seek, Volume, Brightness }

/// 画幅：适应 / 铺满 / 拉伸。
private enum class AspectMode(val label: String) {
    Fit("适应"), Fill("铺满"), Stretch("拉伸");

    fun next(): AspectMode = entries[(ordinal + 1) % entries.size]
}

/// 画中画状态：播放器在 Stack 上时允许 Home 自动进入 PiP。
object LumaPip {
    var active by mutableStateOf(false)
    var inPip by mutableStateOf(false)

    fun enter(activity: Activity?) {
        if (activity == null || Build.VERSION.SDK_INT < 26) return
        runCatching {
            activity.enterPictureInPictureMode(
                PictureInPictureParams.Builder()
                    .setAspectRatio(Rational(16, 9))
                    .build(),
            )
        }
    }
}

private data class TrackChoice(
    val group: TrackGroup,
    val index: Int,
    val label: String,
)

private fun audioChoices(player: Player): List<TrackChoice> =
    player.currentTracks.groups
        .filter { it.type == C.TRACK_TYPE_AUDIO }
        .flatMap { group ->
            (0 until group.mediaTrackGroup.length).map { index ->
                val format = group.mediaTrackGroup.getFormat(index)
                TrackChoice(
                    group = group.mediaTrackGroup,
                    index = index,
                    label = format.label
                        ?: format.language?.uppercase(Locale.ROOT)
                        ?: "音轨 ${index + 1}",
                )
            }
        }

private fun textChoices(player: Player): List<TrackChoice> =
    player.currentTracks.groups
        .filter { it.type == C.TRACK_TYPE_TEXT }
        .flatMap { group ->
            (0 until group.mediaTrackGroup.length).map { index ->
                val format = group.mediaTrackGroup.getFormat(index)
                TrackChoice(
                    group = group.mediaTrackGroup,
                    index = index,
                    label = format.label
                        ?: format.language?.uppercase(Locale.ROOT)
                        ?: "字幕 ${index + 1}",
                )
            }
        }

private fun isChoiceSelected(player: Player, type: Int, choice: TrackChoice): Boolean {
    val group = player.currentTracks.groups.firstOrNull {
        it.type == type && it.mediaTrackGroup == choice.group
    } ?: return false
    return group.isTrackSelected(choice.index)
}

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
    var speed by remember { mutableFloatStateOf(prefs.getFloat("speed", 1f)) }
    var muted by remember { mutableStateOf(false) }
    var aspect by remember {
        mutableStateOf(
            AspectMode.entries.firstOrNull { it.name == prefs.getString("aspect", null) } ?: AspectMode.Fit,
        )
    }
    var tracksVersion by remember { mutableIntStateOf(0) }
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
    var playerView by remember { mutableStateOf<PlayerView?>(null) }
    var previewFrame by remember { mutableStateOf<Bitmap?>(null) }
    /// 当前流的分辨率 / 码率：换源面板显示，与 TV 端信号页同一口径。
    var mediaMeta by remember { mutableStateOf<String?>(null) }
    /// 电视直播 / 回看的频道 id：频道健康、错台标记与回看记忆都用它。
    val tvChannelID = remember(request.progressKey) {
        request.progressKey
            ?.takeIf { it.startsWith("tv:") }
            ?.removePrefix("tv:")
            ?.substringBefore(":")
            ?.takeIf { it.isNotBlank() }
    }
    // 播完下一集倒计时：null = 没有在倒数；token 只用来重启倒计时，不随秒数变化。
    var nextCountdown by remember { mutableStateOf<Int?>(null) }
    var nextToken by remember { mutableIntStateOf(0) }

    // 投屏：附近电视来自 DLNA 搜索；投上以后本地播放器暂停，控制条接管远端。
    var castDevice by remember { mutableStateOf<CastDevice?>(null) }
    var castDevices by remember { mutableStateOf<List<CastDevice>>(emptyList()) }
    var castLast by remember { mutableStateOf(CastStore.last(context)) }
    var castScanning by remember { mutableStateOf(false) }
    var castBusy by remember { mutableStateOf(false) }
    var castError by remember { mutableStateOf<String?>(null) }
    var castPaused by remember { mutableStateOf(false) }
    val castScope = rememberCoroutineScope()

    // 拖动进度时抓一帧当前画面做预览（TV 端同款），节流 250ms，松手清掉。
    fun capturePreview() {
        if (Build.VERSION.SDK_INT < 26) return
        val target = playerView ?: return
        val window = activity?.window ?: return
        if (target.width <= 0 || target.height <= 0) return
        val location = IntArray(2)
        target.getLocationInWindow(location)
        val rect = Rect(location[0], location[1], location[0] + target.width, location[1] + target.height)
        runCatching {
            val bitmap = Bitmap.createBitmap(target.width, target.height, Bitmap.Config.ARGB_8888)
            PixelCopy.request(window, rect, bitmap, { result ->
                previewFrame = if (result == PixelCopy.SUCCESS) {
                    Bitmap.createScaledBitmap(bitmap, 240, 135, true)
                } else {
                    null
                }
            }, Handler(Looper.getMainLooper()))
        }
    }
    LaunchedEffect(seekFraction) {
        if (seekFraction < 0f) {
            previewFrame = null
        } else {
            delay(250)
            capturePreview()
        }
    }

    val resumeKey = buildString {
        append(request.progressKey ?: request.url)
        if (episodes.isNotEmpty()) append("#").append(index)
    }

    // 片头 / 片尾：按整部剧的记忆键存秒数，起播与临近片尾时各用一次。
    var introSeconds by remember(resumeKey) {
        mutableIntStateOf(prefs.getInt("intro:$resumeKey", 0))
    }
    var outroSeconds by remember(resumeKey) {
        mutableIntStateOf(prefs.getInt("outro:$resumeKey", 0))
    }
    var introApplied by remember(currentUrl, resumeKey) { mutableStateOf(false) }
    var outroApplied by remember(currentUrl, resumeKey) { mutableStateOf(false) }

    // 线路自动切换：60 秒窗口内最多 3 次，避免慢源之间来回弹。
    var lineSwitchAt by remember { mutableLongStateOf(0L) }
    var lineSwitchCount by remember { mutableIntStateOf(0) }
    var readyAt by remember(currentUrl) { mutableLongStateOf(0L) }
    var frozenCount by remember(currentUrl) { mutableIntStateOf(0) }

    fun failover(reason: String) {
        PlaybackDiag.log("failover", "$reason · $currentUrl")
        if (request.lines.size <= 1) {
            errorText = reason
            isBuffering = false
            return
        }
        val now = System.currentTimeMillis()
        if (now - lineSwitchAt > 60_000) lineSwitchCount = 0
        if (lineSwitchCount >= 3) {
            errorText = "线路都不太稳定 · 稍后再试或手动换源"
            isBuffering = false
            return
        }
        val indexNow = request.lines.indexOfFirst { it.url == currentUrl }
        val next = request.lines.getOrNull((indexNow + 1).mod(request.lines.size)) ?: return
        lineSwitchAt = now
        lineSwitchCount += 1
        currentUrl = next.url
        currentHeaders = next.headers.ifEmpty { request.headers }
        errorText = null
        panel = PlayerPanel.None
        showChrome = true
        app.showToast("线路异常 · 已切到 ${next.title}")
    }

    // 进入播放器就进全屏：隐藏系统栏，退出时恢复。
    DisposableEffect(Unit) {
        PlaybackDiag.attach(context)
        PlaybackDiag.log("open", request.title)
        val controller = activity?.let { WindowCompat.getInsetsController(it.window, view) }
        controller?.hide(WindowInsetsCompat.Type.systemBars())
        controller?.systemBarsBehavior =
            WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        // 播放期间保持亮屏，退出时清掉，不影响系统其它页面。
        activity?.window?.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        onDispose {
            controller?.show(WindowInsetsCompat.Type.systemBars())
            activity?.window?.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            activity?.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
        }
    }

    // 播放器与媒体会话由 PlaybackEngine 单例持有：换线路 / 选集只重装 MediaSource，
    // 播放器、监听器与会话都不重建，Activity 退出后服务还能接着播。
    val player = remember { PlaybackEngine.player(context) }

    // 恢复上次的倍速（画幅已在上面的状态里恢复）。
    LaunchedEffect(player) { player.setPlaybackSpeed(speed) }

    // 听感增强：三档预设挂在播放器的 audio session 上，退出播放器时释放。
    // 换片 / 换引擎后 session 会变，监听 audioSessionId 重新挂载。
    val enhancer = remember { AudioEnhancer() }
    var enhanceMode by remember {
        mutableStateOf(
            AudioEnhanceMode.entries.firstOrNull { it.name == prefs.getString("enhance", null) }
                ?: AudioEnhanceMode.Off,
        )
    }
    DisposableEffect(player) {
        enhancer.setMode(enhanceMode)
        enhancer.attach(player.audioSessionId)
        val listener = object : Player.Listener {
            override fun onAudioSessionIdChanged(audioSessionId: Int) {
                enhancer.attach(audioSessionId)
            }
        }
        player.addListener(listener)
        onDispose {
            player.removeListener(listener)
            enhancer.release()
        }
    }
    LaunchedEffect(enhanceMode) { enhancer.setMode(enhanceMode) }

    // 画质档：GL 调色只作用于画面。个别解码器 / HDR 片源不支持时静默回原色。
    var pictureTone by remember {
        mutableStateOf(
            PictureTone.entries.firstOrNull { it.name == prefs.getString("picture", null) }
                ?: PictureTone.Natural,
        )
    }
    LaunchedEffect(pictureTone) {
        runCatching { player.setVideoEffects(PictureToneEffect.effects(pictureTone)) }
    }

    // 片源：按当前线路的请求头装片并起播；电视直播走 LiveHlsRelay，点播走 VodPrefetchRelay。
    LaunchedEffect(currentUrl, currentHeaders) {
        PlaybackEngine.setSource(currentUrl, currentHeaders, live = request.kind == "tv")
        // 投屏中：本地只留一个暂停的会话，声音交给电视。
        if (castDevice != null) player.pause()
    }

    // 进入播放器就拉起播放服务：退到后台 / 划掉任务后继续播放，
    // 系统媒体通知与锁屏控制由 MediaSessionService 默认实现提供。
    // 这里用 startService 而不是 startForegroundService：慢源起播可能超过 5 秒，
    // 前台化交给 Media3 在真正开始播放时完成，避免 ForegroundServiceDidNotStartInTime 崩溃。
    LaunchedEffect(Unit) {
        runCatching { context.startService(Intent(context, LumaPlaybackService::class.java)) }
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
                        readyAt = System.currentTimeMillis()
                        frozenCount = 0
                        PlaybackDiag.log("ready", currentUrl)
                        // 电视直播：记频道成功与当前可用线路，列表下次默认用它。
                        if (request.kind == "tv") {
                            val channelID = tvChannelID
                            if (channelID != null) {
                                TVChannelHealth.recordSuccess(channelID)
                                TVLineMemory.record(channelID, currentUrl, 0)
                                // 回看真的出画了：这个源认 catchup，下次点击不再等探测。
                                if (request.channelSubtitle == "回看") {
                                    TVCatchUpMemory.remember(channelID, true)
                                }
                            }
                        }
                        if (!isPlaying && player.playWhenReady) isPlaying = true
                    }
                    Player.STATE_ENDED -> {
                        PlaybackDiag.log("ended", currentUrl)
                        prefs.edit().remove("pos:$resumeKey").apply()
                        // 播完不硬切下一集：留 8 秒倒计时，给「取消 / 立即播放」两个出口。
                        if (index + 1 < episodes.size) {
                            nextCountdown = 8
                            nextToken += 1
                            showChrome = true
                        }
                    }
                }
            }

            override fun onPlayerError(error: PlaybackException) {
                PlaybackDiag.log("error", error.errorCodeName + " · " + (error.message ?: ""))
                if (request.kind == "tv") {
                    tvChannelID?.let { TVChannelHealth.recordFailure(it) }
                    // 回看被源明确拒绝（4xx/5xx）：记成「不支持回看」，下次点击直接说明。
                    // 超时 / 断网不算源的错，不写档案，避免把能回看的台误标。
                    if (request.channelSubtitle == "回看" && tvChannelID != null &&
                        error.errorCodeName.contains("BAD_HTTP_STATUS")
                    ) {
                        TVCatchUpMemory.remember(tvChannelID, false)
                    }
                }
                // 有备用线路时自动顺延；单线路才把错误文案留在界面上。
                failover(error.message ?: "这条线路暂时播不了")
            }

            override fun onTracksChanged(tracks: Tracks) {
                tracksVersion += 1
            }
        }
        player.addListener(listener)
        onDispose {
            runCatching { prefs.edit().putLong("pos:$resumeKey", player.currentPosition).apply() }
            // 收摊前落一条足迹：关掉播放器也能在「我的 › 观看足迹」里接着走。
            runCatching { app.recordTrail(request.copy(startIndex = index), player.currentPosition.coerceAtLeast(0), durationMs) }
            player.removeListener(listener)
            // 播放器 / 媒体会话归 PlaybackEngine 与前台服务所有，这里只摘监听器，
            // 真正的释放由退出播放器时的 closePlayer() 统一处理。
        }
    }

    // 位置 / 时长：250ms 一次，够拖动条与时间标签用，也不至于每帧都读播放器。
    LaunchedEffect(player) {
        var lastPosition = -1L
        while (true) {
            positionMs = player.currentPosition.coerceAtLeast(0)
            durationMs = player.duration.takeIf { it != C.TIME_UNSET }?.coerceAtLeast(0) ?: 0
            isBuffering = player.playbackState == Player.STATE_BUFFERING
            // 分辨率 / 码率：换源面板上用一行字告诉用户「现在到底是不是高清」。
            val size = player.videoSize
            mediaMeta = if (size.height > 0) {
                buildString {
                    append(size.width).append('×').append(size.height)
                    player.videoFormat?.bitrate?.takeIf { it > 0 }?.let {
                        append(" · ").append(it / 1000).append(" kbps")
                    }
                }
            } else {
                null
            }
            // 画面在播但位置连续 12 秒不动：先回原位重试，再一次就换线。
            if (player.isPlaying && positionMs > 0 && positionMs == lastPosition) {
                frozenCount += 1
                if (frozenCount == 48) {
                    PlaybackDiag.log("frozen", currentUrl)
                    if (request.kind != "tv") {
                        // 点播先原位重试；再卡 12 秒才换线。
                        player.seekTo(positionMs)
                        player.play()
                    } else {
                        failover("画面卡住")
                    }
                } else if (frozenCount == 96) {
                    failover("画面卡住")
                }
            } else {
                lastPosition = positionMs
                if (frozenCount != 0 && player.isPlaying) frozenCount = 0
            }
            delay(250)
        }
    }

    // 起播看门狗：12 秒还没 READY 且有备用线路时自动切下一条。
    LaunchedEffect(currentUrl) {
        delay(12_000)
        if (player.playbackState != Player.STATE_READY && errorText == null) {
            failover("起播超时")
        }
    }
    // 断网恢复：只在确实失败/卡住时重试当前线路，正常播放不打断。
    DisposableEffect(Unit) {
        val manager = context.getSystemService(ConnectivityManager::class.java)
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                if (errorText != null && request.url.isNotBlank()) {
                    PlaybackDiag.log("network", "恢复 · 重试当前线路")
                    PlaybackEngine.setSource(currentUrl, currentHeaders, live = request.kind == "tv")
                }
            }
        }
        runCatching {
            manager?.registerNetworkCallback(
                NetworkRequest.Builder()
                    .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                    .build(),
                callback,
            )
        }
        onDispose { runCatching { manager?.unregisterNetworkCallback(callback) } }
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

    // 片头：只在本集刚起播、且播放头确实落在片头段时跳，避免续播被拉回去。
    LaunchedEffect(positionMs, currentUrl, introSeconds) {
        if (introApplied || introSeconds <= 0) return@LaunchedEffect
        val mark = introSeconds * 1000L
        if (positionMs in mark until (mark + 8_000L)) {
            player.seekTo(mark)
            introApplied = true
            hudText = "已跳过片头 ${introSeconds} 秒"
        }
    }
    // 片尾：临近结束直接进下一集；没有下一集就落到结尾。
    LaunchedEffect(positionMs, durationMs, currentUrl, outroSeconds) {
        if (outroApplied || outroSeconds <= 0 || durationMs <= 0) return@LaunchedEffect
        val mark = (durationMs - outroSeconds * 1000L).coerceAtLeast(0)
        if (positionMs >= mark) {
            outroApplied = true
            if (index + 1 < episodes.size) {
                hudText = "已跳过片尾 ${outroSeconds} 秒 · 下一集"
                index += 1
                currentUrl = urlAt(index)
                currentHeaders = request.headers
                panel = PlayerPanel.None
                showChrome = true
            } else {
                player.seekTo(durationMs)
            }
        }
    }

    fun bumpChrome() {
        showChrome = true
    }

    // MARK: 投屏
    // 只把片源地址交给电视，画面 / 声音由电视自己拉；本地播放器暂停，
    // 控制条上的播放键改成遥控远端，退出播放器自动断开。

    /// 投出去的标题：剧集带上第几集。
    fun castTitle(): String =
        episodes.getOrNull(index)?.let { "${request.title} · ${it.title}" } ?: request.title

    /// 搜索附近的电视：面板每次打开都重扫一遍。
    fun scanCast() {
        if (castScanning) return
        castScanning = true
        castError = null
        castScope.launch {
            val found = runCatching { DlnaCaster.discover(context) }.getOrDefault(emptyList())
            castDevices = found
            castScanning = false
            if (found.isEmpty() && castDevice == null) {
                castError = "没找到可以投屏的电视 · 确认手机和电视连的是同一个 Wi-Fi"
            }
        }
    }

    /// 投到某台电视：用原始公网地址，不能用本机 relay 的回环地址。
    fun startCast(device: CastDevice) {
        if (castBusy) return
        castBusy = true
        castError = null
        val startAt = positionMs
        castScope.launch {
            val failure = DlnaCaster.cast(device, currentUrl, castTitle(), startAt)
            castBusy = false
            if (failure == null) {
                castDevice = device
                castPaused = false
                CastStore.remember(context, device)
                castLast = device
                player.pause()
                panel = PlayerPanel.None
                showChrome = true
                app.showToast("已投屏到 ${device.name}")
            } else {
                castError = failure
                app.showToast(failure)
            }
        }
    }

    /// 换集 / 换源后把新地址重新交给电视，从开头播。
    fun recast() {
        val device = castDevice ?: return
        castScope.launch {
            val failure = DlnaCaster.cast(device, currentUrl, castTitle(), 0)
            castPaused = false
            if (failure != null) {
                castError = failure
                app.showToast("投屏中断 · $failure")
            }
        }
    }

    fun stopCast() {
        val device = castDevice ?: return
        castDevice = null
        castPaused = false
        castScope.launch { DlnaCaster.stop(device) }
        app.showToast("已停止投屏")
    }

    fun seekTo(ms: Long) {
        player.seekTo(ms.coerceIn(0, maxOf(0, durationMs)))
        positionMs = player.currentPosition
        // 投屏中：进度条也遥控电视，本地只是跟随显示。
        castDevice?.let { device -> castScope.launch { DlnaCaster.seek(device, ms) } }
        bumpChrome()
    }

    fun flashHud(text: String) {
        hudText = text
    }

    fun togglePlay() {
        val device = castDevice
        if (device != null) {
            castPaused = !castPaused
            castScope.launch { DlnaCaster.setPaused(device, castPaused) }
            bumpChrome()
            return
        }
        if (player.isPlaying) player.pause() else player.play()
        bumpChrome()
    }

    fun skip(seconds: Int) {
        seekTo(player.currentPosition + seconds * 1000L)
        flashHud(if (seconds > 0) "快进 ${seconds} 秒" else "快退 ${-seconds} 秒")
    }

    fun switchEpisode(next: Int) {
        if (next !in episodes.indices) return
        // 手动换集：上一集残留的倒计时作废。
        nextCountdown = null
        index = next
        currentUrl = urlAt(next)
        currentHeaders = request.headers
        panel = PlayerPanel.None
        showChrome = true
        // 投屏中换集：让电视直接接播新一集。
        recast()
    }

    fun switchLine(line: PlayLine) {
        if (line.url == currentUrl) return
        nextCountdown = null
        currentUrl = line.url
        currentHeaders = line.headers
        panel = PlayerPanel.None
        showChrome = true
        recast()
    }

    // 播完倒计时：每秒减一，到 0 自动进下一集；用户点取消把 nextCountdown 清空即可退出循环。
    LaunchedEffect(nextToken) {
        if (nextCountdown == null) return@LaunchedEffect
        while (true) {
            delay(1_000)
            val left = nextCountdown ?: return@LaunchedEffect
            if (left <= 1) {
                nextCountdown = null
                switchEpisode(index + 1)
                return@LaunchedEffect
            }
            nextCountdown = left - 1
        }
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

    // MARK: 退出播放器
    // 先落进度与观看足迹，再收掉前台服务与单例播放器，最后关闭播放层。
    // 系统媒体通知 / 锁屏控制由 LumaPlaybackService 的 MediaSession 提供，这里不再自建通知。
    fun closePlayer() {
        // 退出播放器就断开投屏：电视那边的会话不留在后台。
        castDevice?.let { device -> app.scope.launch { DlnaCaster.stop(device) } }
        runCatching { prefs.edit().putLong("pos:$resumeKey", player.currentPosition).apply() }
        runCatching {
            app.recordTrail(
                request.copy(startIndex = index),
                player.currentPosition.coerceAtLeast(0),
                durationMs,
            )
        }
        context.stopService(Intent(context, LumaPlaybackService::class.java))
        PlaybackEngine.stopAndRelease()
        onClose()
    }

    // 通知权限：Android 13+ 首次进入播放器时问一次；拒绝后只跳过通知，不影响播放。
    var notificationGranted by remember {
        mutableStateOf(
            Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
                ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) ==
                PackageManager.PERMISSION_GRANTED,
        )
    }
    val notificationPermissionLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestPermission(),
    ) { granted -> notificationGranted = granted }
    LaunchedEffect(Unit) {
        if (!notificationGranted) {
            notificationPermissionLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
    }

    BackHandler {
        if (panel != PlayerPanel.None) {
            panel = PlayerPanel.None
            showChrome = true
        } else if (locked) {
            locked = false
            showChrome = true
        } else {
            closePlayer()
        }
    }

    DisposableEffect(lifecycleOwner) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_STOP) {
                // 只记进度不暂停：后台播放交给前台服务维持，回前台也不自动改播放状态。
                prefs.edit().putLong("pos:$resumeKey", player.currentPosition).apply()
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }

    // 播放器在栈上时允许 Home 自动进画中画；退出播放器立刻收回许可。
    DisposableEffect(Unit) {
        LumaPip.active = app.clientPrefs.pictureInPicture
        onDispose { LumaPip.active = false }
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
                    playerView = this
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
                view0.resizeMode = when (aspect) {
                    AspectMode.Fit -> AspectRatioFrameLayout.RESIZE_MODE_FIT
                    AspectMode.Fill -> AspectRatioFrameLayout.RESIZE_MODE_FILL
                    AspectMode.Stretch -> AspectRatioFrameLayout.RESIZE_MODE_ZOOM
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

        nextCountdown?.let { seconds ->
            Row(
                Modifier
                    .align(Alignment.BottomCenter)
                    .padding(horizontal = 24.dp)
                    .padding(bottom = 116.dp)
                    .clip(RoundedCornerShape(14.dp))
                    .background(Color(0x9E000000))
                    .padding(horizontal = 14.dp, vertical = 11.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Column(Modifier.weight(1f, fill = false)) {
                    Text(
                        "${seconds} 秒后播放下一集",
                        fontSize = 12.5.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = Color.White,
                    )
                    Text(
                        episodes.getOrNull(index + 1)?.title ?: "下一集",
                        fontSize = 11.sp,
                        color = Color.White.copy(alpha = 0.62f),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.padding(top = 2.dp),
                    )
                }
                Text(
                    "取消",
                    fontSize = 12.sp,
                    color = Color.White.copy(alpha = 0.72f),
                    modifier = Modifier
                        .clip(CircleShape)
                        .clickable { nextCountdown = null }
                        .padding(horizontal = 8.dp, vertical = 6.dp),
                )
                Text(
                    "立即播放",
                    fontSize = 12.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = Color.Black,
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(Color.White)
                        .clickable {
                            nextCountdown = null
                            switchEpisode(index + 1)
                        }
                        .padding(horizontal = 13.dp, vertical = 7.dp),
                )
            }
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

        if (!locked && showChrome && panel == PlayerPanel.None && !LumaPip.inPip) {
            PlayerChrome(
                request = request,
                title = episodes.getOrNull(index)?.let { "${request.title} · ${it.title}" } ?: request.title,
                // 回看时顶栏要说「在看哪一档」，不能再挂直播节目单里的当前节目。
                subtitle = if (request.channelSubtitle == "回看") {
                    listOfNotNull(request.subtitle, "回看").joinToString(" · ")
                } else {
                    request.channelSubtitle ?: request.subtitle
                },
                nowProgram = if (request.channelSubtitle == "回看") null else nowProgram,
                isPlaying = if (castDevice != null) !castPaused else isPlaying,
                positionMs = if (seekFraction >= 0f) (durationMs * seekFraction).toLong() else positionMs,
                durationMs = durationMs,
                seekFraction = seekFraction,
                preview = previewFrame,
                speed = speed,
                muted = muted,
                aspect = aspect,
                hasInfo = request.info != null,
                hasEpisodes = episodes.size > 1,
                hasGuide = guidePrograms.isNotEmpty(),
                hasLines = request.lines.size > 1,
                hasTracks = audioChoices(player).size > 1 || textChoices(player).isNotEmpty(),
                skipActive = introSeconds > 0 || outroSeconds > 0,
                enhanceMode = enhanceMode,
                pictureTone = pictureTone,
                castName = castDevice?.name,
                onStopCast = { stopCast() },
                onClose = { closePlayer() },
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
                    prefs.edit().putFloat("speed", value).apply()
                    player.setPlaybackSpeed(value)
                    panel = PlayerPanel.None
                    bumpChrome()
                },
                onAspect = {
                    aspect = aspect.next()
                    prefs.edit().putString("aspect", aspect.name).apply()
                    bumpChrome()
                },
                onPip = { LumaPip.enter(activity) },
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
                channelID = tvChannelID.orEmpty(),
                meta = mediaMeta,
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
                    prefs.edit().putFloat("speed", value).apply()
                    player.setPlaybackSpeed(value)
                    panel = PlayerPanel.None
                    showChrome = true
                },
            )
            PlayerPanel.Tracks -> TracksPanel(
                player = player,
                version = tracksVersion,
                onChanged = { tracksVersion += 1 },
                onClose = {
                    panel = PlayerPanel.None
                    showChrome = true
                },
            )
            PlayerPanel.Marks -> MarksPanel(
                introSeconds = introSeconds,
                outroSeconds = outroSeconds,
                onIntro = { value ->
                    introSeconds = value
                    prefs.edit().putInt("intro:$resumeKey", value).apply()
                    introApplied = false
                },
                onOutro = { value ->
                    outroSeconds = value
                    prefs.edit().putInt("outro:$resumeKey", value).apply()
                    outroApplied = false
                },
                onClose = {
                    panel = PlayerPanel.None
                    showChrome = true
                },
            )
            PlayerPanel.Audio -> AudioPanel(
                mode = enhanceMode,
                onSelect = { picked ->
                    enhanceMode = picked
                    prefs.edit().putString("enhance", picked.name).apply()
                    app.showToast("听感：${picked.label}")
                },
                onClose = {
                    panel = PlayerPanel.None
                    showChrome = true
                },
            )
            PlayerPanel.Picture -> PicturePanel(
                tone = pictureTone,
                onSelect = { picked ->
                    pictureTone = picked
                    prefs.edit().putString("picture", picked.name).apply()
                    app.showToast("画质：${picked.label}")
                },
                onClose = {
                    panel = PlayerPanel.None
                    showChrome = true
                },
            )
            PlayerPanel.Cast -> CastPanel(
                devices = castDevices,
                last = castLast,
                scanning = castScanning,
                busy = castBusy,
                active = castDevice,
                error = castError,
                onScan = { scanCast() },
                onSelect = { startCast(it) },
                onStop = {
                    stopCast()
                    panel = PlayerPanel.None
                    showChrome = true
                },
                onSystem = {
                    openSystemMirror(context)
                    app.showToast("在系统页面里选电视 / 无线显示")
                },
                onClose = {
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
    preview: Bitmap?,
    speed: Float,
    muted: Boolean,
    aspect: AspectMode,
    hasInfo: Boolean,
    hasEpisodes: Boolean,
    hasGuide: Boolean,
    hasLines: Boolean,
    hasTracks: Boolean,
    skipActive: Boolean,
    enhanceMode: AudioEnhanceMode,
    pictureTone: PictureTone,
    castName: String?,
    onStopCast: () -> Unit,
    onClose: () -> Unit,
    onTogglePlay: () -> Unit,
    onPrevious: () -> Unit,
    onNext: () -> Unit,
    onSeek: (Float) -> Unit,
    onSeekPreview: (Float) -> Unit,
    onPanel: (PlayerPanel) -> Unit,
    onSpeed: (Float) -> Unit,
    onAspect: () -> Unit,
    onPip: () -> Unit,
    onMute: () -> Unit,
    onRotate: () -> Unit,
    onLock: () -> Unit,
) {
    Box(Modifier.fillMaxSize()) {
        // 拖动进度时的帧预览：浮在进度条上方，不挤压控制层布局。
        preview?.let { frame ->
            Image(
                bitmap = frame.asImageBitmap(),
                contentDescription = null,
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .padding(bottom = 150.dp)
                    .width(180.dp)
                    .height(101.dp)
                    .clip(RoundedCornerShape(8.dp))
                    .background(Color.Black),
            )
        }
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
                        nowProgram != null -> "${nowProgram.title} · ${wallClock(nowProgram.startMs)}–${wallClock(nowProgram.endMs)}"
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
                ChromeIcon(Icons.Outlined.Cast, if (castName == null) "投屏" else "投屏中", active = castName != null) {
                    onPanel(PlayerPanel.Cast)
                }
                ChromeIcon(Icons.Outlined.ScreenRotation, "横竖屏") { onRotate() }
                ChromeIcon(Icons.Filled.Lock, "锁定") { onLock() }
            }

            if (castName != null) {
                Row(
                    Modifier
                        .padding(top = 6.dp)
                        .clip(RoundedCornerShape(9.dp))
                        .background(Color.Black.copy(alpha = 0.38f))
                        .clickable { onStopCast() }
                        .padding(horizontal = 9.dp, vertical = 5.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(
                        Icons.Outlined.Cast,
                        null,
                        tint = MobileBrand.gold,
                        modifier = Modifier.size(13.dp),
                    )
                    Spacer(Modifier.width(5.dp))
                    Text(
                        "正在投屏到 $castName · 点这里断开",
                        fontSize = 10.5.sp,
                        color = Color.White,
                    )
                }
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
                    aspect.label,
                    active = aspect != AspectMode.Fit,
                ) { onAspect() }
                if (hasTracks) {
                    DockButton(Icons.Outlined.Subtitles, "音轨字幕") { onPanel(PlayerPanel.Tracks) }
                }
                DockButton(Icons.Filled.SkipNext, "片头尾", active = skipActive) {
                    onPanel(PlayerPanel.Marks)
                }
                DockButton(
                    Icons.Outlined.GraphicEq,
                    if (enhanceMode == AudioEnhanceMode.Off) "听感" else enhanceMode.label,
                    active = enhanceMode != AudioEnhanceMode.Off,
                ) { onPanel(PlayerPanel.Audio) }
                DockButton(
                    Icons.Outlined.Palette,
                    if (pictureTone == PictureTone.Natural) "画质" else pictureTone.label,
                    active = pictureTone != PictureTone.Natural,
                ) { onPanel(PlayerPanel.Picture) }
                DockButton(Icons.Outlined.PictureInPictureAlt, "画中画") { onPip() }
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
private fun ChromeIcon(
    icon: ImageVector,
    description: String,
    active: Boolean = false,
    onClick: () -> Unit,
) {
    Box(
        Modifier
            .size(34.dp)
            .clickable { onClick() },
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            icon,
            description,
            tint = if (active) MobileBrand.gold else Color.White.copy(alpha = 0.92f),
            modifier = Modifier.size(17.dp),
        )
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

/// 投屏面板：DLNA 搜到的电视 + 上次投屏 + 系统无线投屏入口。
@Composable
private fun CastPanel(
    devices: List<CastDevice>,
    last: CastDevice?,
    scanning: Boolean,
    busy: Boolean,
    active: CastDevice?,
    error: String?,
    onScan: () -> Unit,
    onSelect: (CastDevice) -> Unit,
    onStop: () -> Unit,
    onSystem: () -> Unit,
    onClose: () -> Unit,
) {
    // 面板一打开就搜一轮，附近电视一般两秒出齐。
    LaunchedEffect(Unit) { onScan() }

    PanelCard(onClose) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text("投屏", fontSize = 14.sp, fontWeight = FontWeight.Bold, color = Color.White)
                Text(
                    "附近的电视 / 盒子，选一台直接投过去。",
                    fontSize = 10.sp,
                    color = Color.White.copy(alpha = 0.45f),
                    modifier = Modifier.padding(top = 3.dp),
                )
            }
            Text(
                if (scanning) "搜索中…" else "重新搜索",
                fontSize = 11.sp,
                color = if (scanning) Color.White.copy(alpha = 0.35f) else MobileBrand.gold,
                modifier = Modifier
                    .clip(CircleShape)
                    .clickable(enabled = !scanning) { onScan() }
                    .padding(horizontal = 10.dp, vertical = 6.dp),
            )
        }

        Column(
            Modifier
                .padding(top = 6.dp)
                .heightIn(max = 188.dp)
                .verticalScroll(rememberScrollState()),
        ) {
            active?.let { device ->
                CastRow(device.name, "正在投屏 · 点一下断开", active = true) { onStop() }
            }
            // 上次投过的那台：这次没搜到也先给一条，省得等扫描。
            if (last != null && last.id != active?.id && devices.none { it.id == last.id }) {
                CastRow(last.name, "上次投屏", active = false) { onSelect(last) }
            }
            devices.filter { it.id != active?.id }.forEach { device ->
                CastRow(device.name, if (busy) "连接中…" else "点一下投过去", active = false) {
                    onSelect(device)
                }
            }
            if (devices.isEmpty() && !scanning && error == null) {
                Text(
                    "还没找到电视 · 确认手机和电视连的是同一个 Wi-Fi",
                    fontSize = 10.5.sp,
                    color = Color.White.copy(alpha = 0.45f),
                    modifier = Modifier.padding(vertical = 10.dp),
                )
            }
        }

        error?.let {
            Text(
                it,
                fontSize = 10.sp,
                color = Color(0xFFFF8A80),
                modifier = Modifier.padding(top = 4.dp),
            )
        }

        Spacer(Modifier.height(6.dp))
        Box(
            Modifier
                .fillMaxWidth()
                .height(1.dp)
                .background(Color.White.copy(alpha = 0.08f)),
        )
        Row(
            Modifier
                .fillMaxWidth()
                .padding(top = 2.dp)
                .clip(RoundedCornerShape(10.dp))
                .clickable { onSystem() }
                .padding(horizontal = 8.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(
                Icons.Outlined.Cast,
                null,
                tint = Color.White.copy(alpha = 0.7f),
                modifier = Modifier.size(15.dp),
            )
            Column(
                Modifier
                    .weight(1f)
                    .padding(start = 9.dp),
            ) {
                Text("系统无线投屏", fontSize = 12.sp, color = Color.White)
                Text(
                    "镜像整个手机屏幕 · 在系统页面里选电视",
                    fontSize = 9.5.sp,
                    color = Color.White.copy(alpha = 0.42f),
                    modifier = Modifier.padding(top = 1.dp),
                )
            }
            Text("打开 ›", fontSize = 10.5.sp, color = MobileBrand.gold)
        }
        Text(
            "投屏让电视自己拉流：手机与电视要在同一 Wi-Fi；带防盗链请求头的片源，电视可能拉不到。",
            fontSize = 9.5.sp,
            color = Color.White.copy(alpha = 0.38f),
            modifier = Modifier.padding(top = 6.dp),
        )
    }
}

@Composable
private fun CastRow(name: String, hint: String, active: Boolean, onClick: () -> Unit) {
    Row(
        Modifier
            .fillMaxWidth()
            .padding(vertical = 2.dp)
            .clip(RoundedCornerShape(10.dp))
            .background(if (active) Color.White.copy(alpha = 0.12f) else Color.Transparent)
            .clickable { onClick() }
            .padding(horizontal = 10.dp, vertical = 9.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(
            Icons.Outlined.Cast,
            null,
            tint = if (active) MobileBrand.gold else Color.White.copy(alpha = 0.75f),
            modifier = Modifier.size(16.dp),
        )
        Column(
            Modifier
                .weight(1f)
                .padding(start = 9.dp),
        ) {
            Text(
                name,
                fontSize = 12.5.sp,
                fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                color = Color.White,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                hint,
                fontSize = 9.5.sp,
                color = Color.White.copy(alpha = 0.42f),
                modifier = Modifier.padding(top = 1.dp),
            )
        }
        Text(
            if (active) "断开" else "投屏",
            fontSize = 10.5.sp,
            color = if (active) MobileBrand.gold else Color.White.copy(alpha = 0.5f),
        )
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
    val nowIndex = programs.indexOfFirst { now in it.startMs until it.endMs }
    val listState = rememberLazyListState()
    // 节目单是一整天：打开就对到正在播的那一档，别让人从零点往下翻。
    LaunchedEffect(nowIndex) {
        if (nowIndex > 0) listState.scrollToItem(nowIndex)
    }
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
        LazyColumn(
            Modifier.heightIn(max = 230.dp).padding(top = 10.dp),
            state = listState,
        ) {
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
                            wallClock(program.startMs),
                            fontSize = 10.5.sp,
                            color = if (live) MobileBrand.gold else Color.White.copy(alpha = 0.55f),
                            fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace,
                        )
                        Text(
                            wallClock(program.endMs),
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

/// 换源：线路列表 + 当前流分辨率 / 码率；长按把一条线路标记为「错台」（或恢复）。
/// 错台只锁这一条台的这一条线路，不动整份源，和 TV 端信号页同一套记录。
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun LinesPanel(
    lines: List<PlayLine>,
    currentURL: String,
    channelID: String,
    meta: String?,
    onSelect: (PlayLine) -> Unit,
    onClose: () -> Unit,
) {
    var blocked by remember(channelID) {
        mutableStateOf(lines.filter { TVLineBlocklist.isBlocked(channelID, it.url) }.map { it.url }.toSet())
    }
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
        meta?.let {
            Text(
                it,
                fontSize = 10.sp,
                color = MobileBrand.gold.copy(alpha = 0.85f),
                fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace,
                modifier = Modifier.padding(top = 4.dp),
            )
        }
        LazyColumn(Modifier.heightIn(max = 230.dp).padding(top = 8.dp)) {
            items(lines.size) { i ->
                val line = lines[i]
                val active = line.url == currentURL || line.title == currentURL
                val isBlocked = line.url in blocked
                Row(
                    Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(9.dp))
                        .combinedClickable(
                            onClick = { onSelect(line) },
                            onLongClick = {
                                if (channelID.isNotBlank()) {
                                    if (isBlocked) {
                                        TVLineBlocklist.unblock(channelID, line.url)
                                        blocked = blocked - line.url
                                    } else {
                                        TVLineBlocklist.block(channelID, line.url)
                                        blocked = blocked + line.url
                                    }
                                }
                            },
                        )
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
                        color = when {
                            isBlocked -> Color(0xFFFF8A80)
                            active -> MobileBrand.gold
                            else -> Color.White.copy(alpha = 0.86f)
                        },
                        modifier = Modifier.weight(1f),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        when {
                            isBlocked -> "错台 · 长按恢复"
                            active -> "正在用"
                            else -> "切换"
                        },
                        fontSize = 10.5.sp,
                        color = when {
                            isBlocked -> Color(0xFFFF8A80)
                            active -> MobileBrand.gold
                            else -> Color.White.copy(alpha = 0.5f)
                        },
                    )
                }
            }
        }
        if (channelID.isNotBlank()) {
            Text(
                "长按一条线路标记 / 恢复「错台」；标记只影响这台。",
                fontSize = 9.5.sp,
                color = Color.White.copy(alpha = 0.35f),
                modifier = Modifier.padding(top = 6.dp),
            )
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

/// 听感增强：三档预设，切换当场生效（挂在 audio session 上，不重建播放器）。
@Composable
private fun AudioPanel(
    mode: AudioEnhanceMode,
    onSelect: (AudioEnhanceMode) -> Unit,
    onClose: () -> Unit,
) {
    PanelCard(onClose) {
        Text(
            "听感",
            fontSize = 14.sp,
            fontWeight = FontWeight.Bold,
            color = Color.White,
        )
        Text(
            "手机外放 / 耳机看剧：对白更清楚，夜里不吵。",
            fontSize = 10.sp,
            color = Color.White.copy(alpha = 0.45f),
            modifier = Modifier.padding(top = 4.dp, bottom = 10.dp),
        )
        AudioEnhanceMode.entries.forEach { item ->
            val active = item == mode
            Row(
                Modifier
                    .fillMaxWidth()
                    .padding(vertical = 3.dp)
                    .clip(RoundedCornerShape(10.dp))
                    .background(if (active) Color.White.copy(alpha = 0.12f) else Color.Transparent)
                    .clickable { onSelect(item) }
                    .padding(horizontal = 10.dp, vertical = 9.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column(Modifier.weight(1f)) {
                    Text(
                        item.label,
                        fontSize = 12.5.sp,
                        fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                        color = Color.White,
                    )
                    Text(
                        item.hint,
                        fontSize = 10.sp,
                        color = Color.White.copy(alpha = 0.45f),
                        modifier = Modifier.padding(top = 1.dp),
                    )
                }
                if (active) {
                    Icon(
                        Icons.Filled.Check,
                        "已选",
                        tint = MobileBrand.gold,
                        modifier = Modifier.size(15.dp),
                    )
                }
            }
        }
        Text(
            "个别机型不允许其它应用挂音效，切档无效果时仍是原声。",
            fontSize = 10.sp,
            color = Color.White.copy(alpha = 0.40f),
            modifier = Modifier.padding(top = 10.dp),
        )
    }
}

/// 画质档：四档轻量 GL 调色，切换当场生效；HDR / 不支持 GL 的片源会自动回原色。
@Composable
private fun PicturePanel(
    tone: PictureTone,
    onSelect: (PictureTone) -> Unit,
    onClose: () -> Unit,
) {
    PanelCard(onClose) {
        Text("画质", fontSize = 14.sp, fontWeight = FontWeight.Bold, color = Color.White)
        Text(
            "只调画面，不改源；换源 / 换台后仍按这一档显示。",
            fontSize = 10.sp,
            color = Color.White.copy(alpha = 0.45f),
            modifier = Modifier.padding(top = 4.dp, bottom = 10.dp),
        )
        PictureTone.entries.forEach { item ->
            val active = item == tone
            Row(
                Modifier
                    .fillMaxWidth()
                    .padding(vertical = 3.dp)
                    .clip(RoundedCornerShape(10.dp))
                    .background(if (active) Color.White.copy(alpha = 0.12f) else Color.Transparent)
                    .clickable { onSelect(item) }
                    .padding(horizontal = 10.dp, vertical = 9.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column(Modifier.weight(1f)) {
                    Text(
                        item.label,
                        fontSize = 12.5.sp,
                        fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                        color = Color.White,
                    )
                    Text(
                        item.hint,
                        fontSize = 10.sp,
                        color = Color.White.copy(alpha = 0.45f),
                        modifier = Modifier.padding(top = 1.dp),
                    )
                }
                if (active) {
                    Icon(
                        Icons.Filled.Check,
                        "已选",
                        tint = MobileBrand.gold,
                        modifier = Modifier.size(15.dp),
                    )
                }
            }
        }
        Text(
            "夜间护眼会压蓝光与亮度；HDR 片源不支持调色时仍按原色播放。",
            fontSize = 10.sp,
            color = Color.White.copy(alpha = 0.40f),
            modifier = Modifier.padding(top = 10.dp),
        )
    }
}

/// 片头 / 片尾跳过：按记忆键存秒数，起播与临近结束时各生效一次。
@Composable
private fun MarksPanel(
    introSeconds: Int,
    outroSeconds: Int,
    onIntro: (Int) -> Unit,
    onOutro: (Int) -> Unit,
    onClose: () -> Unit,
) {
    PanelCard(onClose) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                "片头与片尾",
                fontSize = 14.sp,
                fontWeight = FontWeight.Bold,
                color = Color.White,
                modifier = Modifier.weight(1f),
            )
            Box(
                Modifier
                    .size(30.dp)
                    .clip(CircleShape)
                    .background(Color.White.copy(alpha = 0.12f))
                    .clickable { onClose() },
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    Icons.Filled.Close,
                    "关闭",
                    tint = Color.White.copy(alpha = 0.8f),
                    modifier = Modifier.size(13.dp),
                )
            }
        }
        Text(
            "片头",
            fontSize = 10.sp,
            fontWeight = FontWeight.SemiBold,
            color = Color.White.copy(alpha = 0.45f),
            modifier = Modifier.padding(top = 10.dp, bottom = 4.dp),
        )
        LazyRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            items(listOf(0, 15, 30, 45, 60, 75, 90)) { value ->
                MarkChip(
                    label = if (value == 0) "不跳" else "${value}s",
                    active = introSeconds == value,
                ) { onIntro(value) }
            }
        }
        Text(
            "片尾",
            fontSize = 10.sp,
            fontWeight = FontWeight.SemiBold,
            color = Color.White.copy(alpha = 0.45f),
            modifier = Modifier.padding(top = 12.dp, bottom = 4.dp),
        )
        LazyRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            items(listOf(0, 30, 60, 90, 120)) { value ->
                MarkChip(
                    label = if (value == 0) "不跳" else "${value}s",
                    active = outroSeconds == value,
                ) { onOutro(value) }
            }
        }
        Text(
            "按这部剧记住；起播只跳一次，片尾会直接进下一集。",
            fontSize = 10.sp,
            color = Color.White.copy(alpha = 0.40f),
            modifier = Modifier.padding(top = 12.dp),
        )
    }
}

@Composable
private fun MarkChip(label: String, active: Boolean, onClick: () -> Unit) {
    Text(
        label,
        fontSize = 11.5.sp,
        fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
        color = if (active) Color.Black else Color.White.copy(alpha = 0.8f),
        modifier = Modifier
            .clip(CircleShape)
            .background(if (active) MobileBrand.gold else Color.White.copy(alpha = 0.10f))
            .clickable { onClick() }
            .padding(horizontal = 12.dp, vertical = 7.dp),
    )
}

/// 音轨与字幕：读取 ExoPlayer 当前轨道，写入 TrackSelectionParameters。
@Composable
private fun TracksPanel(
    player: Player,
    version: Int,
    onChanged: () -> Unit,
    onClose: () -> Unit,
) {
    val audio = remember(version) { audioChoices(player) }
    val texts = remember(version) { textChoices(player) }
    val params = player.trackSelectionParameters
    val textDisabled = params.disabledTrackTypes.contains(C.TRACK_TYPE_TEXT)
    val audioOverridden = params.overrides.keys.any { it.type == C.TRACK_TYPE_AUDIO }
    val textOverridden = params.overrides.keys.any { it.type == C.TRACK_TYPE_TEXT }

    fun apply(block: (androidx.media3.common.TrackSelectionParameters.Builder) -> Unit) {
        val builder = player.trackSelectionParameters.buildUpon()
        block(builder)
        player.trackSelectionParameters = builder.build()
        onChanged()
    }

    PanelCard(onClose) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                "音轨与字幕",
                fontSize = 14.sp,
                fontWeight = FontWeight.Bold,
                color = Color.White,
                modifier = Modifier.weight(1f),
            )
            Box(
                Modifier
                    .size(30.dp)
                    .clip(CircleShape)
                    .background(Color.White.copy(alpha = 0.12f))
                    .clickable { onClose() },
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    Icons.Filled.Close,
                    "关闭",
                    tint = Color.White.copy(alpha = 0.8f),
                    modifier = Modifier.size(13.dp),
                )
            }
        }
        LazyColumn(Modifier.heightIn(max = 320.dp).padding(top = 8.dp)) {
            item {
                Text(
                    "音轨",
                    fontSize = 10.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = Color.White.copy(alpha = 0.45f),
                    modifier = Modifier.padding(vertical = 5.dp),
                )
            }
            item {
                TrackRow("自动", !audioOverridden) {
                    apply { it.clearOverridesOfType(C.TRACK_TYPE_AUDIO) }
                }
            }
            items(audio.size) { index ->
                val choice = audio[index]
                TrackRow(choice.label, isChoiceSelected(player, C.TRACK_TYPE_AUDIO, choice)) {
                    apply {
                        it.clearOverridesOfType(C.TRACK_TYPE_AUDIO)
                        it.setOverrideForType(TrackSelectionOverride(choice.group, choice.index))
                    }
                }
            }
            item {
                Spacer(Modifier.height(6.dp))
                Text(
                    "字幕",
                    fontSize = 10.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = Color.White.copy(alpha = 0.45f),
                    modifier = Modifier.padding(vertical = 5.dp),
                )
            }
            item {
                TrackRow("关闭", textDisabled) {
                    apply {
                        it.clearOverridesOfType(C.TRACK_TYPE_TEXT)
                        it.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
                    }
                }
            }
            item {
                TrackRow("自动", !textDisabled && !textOverridden) {
                    apply {
                        it.clearOverridesOfType(C.TRACK_TYPE_TEXT)
                        it.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
                    }
                }
            }
            items(texts.size) { index ->
                val choice = texts[index]
                TrackRow(choice.label, !textDisabled && isChoiceSelected(player, C.TRACK_TYPE_TEXT, choice)) {
                    apply {
                        it.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
                        it.clearOverridesOfType(C.TRACK_TYPE_TEXT)
                        it.setOverrideForType(TrackSelectionOverride(choice.group, choice.index))
                    }
                }
            }
            if (audio.isEmpty() && texts.isEmpty()) {
                item {
                    Text(
                        "这条线路没有可切换的音轨或字幕。",
                        fontSize = 11.5.sp,
                        color = Color.White.copy(alpha = 0.55f),
                        modifier = Modifier.padding(vertical = 12.dp),
                    )
                }
            }
        }
    }
}

@Composable
private fun TrackRow(label: String, selected: Boolean, onClick: () -> Unit) {
    Row(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(9.dp))
            .background(if (selected) Color.White.copy(alpha = 0.10f) else Color.Transparent)
            .clickable { onClick() }
            .padding(horizontal = 8.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            label,
            fontSize = 12.5.sp,
            color = if (selected) MobileBrand.gold else Color.White.copy(alpha = 0.78f),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        if (selected) {
            Icon(Icons.Filled.Check, null, tint = MobileBrand.gold, modifier = Modifier.size(14.dp))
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

/// 节目单的墙上时间：epoch 毫秒 → HH:mm（不能用 clock()，那是播放时长）。
private fun wallClock(epochMs: Long): String =
    Instant.ofEpochMilli(epochMs)
        .atZone(ZoneId.systemDefault())
        .format(DateTimeFormatter.ofPattern("HH:mm", Locale.US))

private fun trimSpeed(value: Float): String =
    if (value == value.toInt().toFloat()) value.toInt().toString() else value.toString().trimEnd('0').trimEnd('.')