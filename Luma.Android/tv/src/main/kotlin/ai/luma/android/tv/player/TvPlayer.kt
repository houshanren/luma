package ai.luma.android.tv.player

import ai.luma.android.tv.TvBufferingPill
import ai.luma.android.tv.TvProjectorLoading
import ai.luma.android.tv.data.*
import ai.luma.android.tv.theme.*
import androidx.activity.compose.BackHandler
import android.content.Context
import android.view.ViewGroup
import androidx.annotation.OptIn
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ArrowBack
import androidx.compose.material.icons.outlined.AspectRatio
import androidx.compose.material.icons.outlined.FastForward
import androidx.compose.material.icons.outlined.FastRewind
import androidx.compose.material.icons.outlined.FiberManualRecord
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.LiveTv
import androidx.compose.material.icons.outlined.Pause
import androidx.compose.material.icons.outlined.PlayArrow
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material.icons.outlined.SkipNext
import androidx.compose.material.icons.outlined.Speed
import androidx.compose.material.icons.outlined.Subtitles
import androidx.compose.material.icons.outlined.SubtitlesOff
import androidx.compose.material.icons.outlined.SwapHoriz
import androidx.compose.material.icons.outlined.VideoLibrary
import androidx.compose.material.icons.outlined.VolumeOff
import androidx.compose.material.icons.outlined.VolumeUp
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEvent
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.nativeKeyCode
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import coil.compose.AsyncImage
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.hls.HlsMediaSource
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.File

/// 点播浮层里的「一集」。只带展示所需的集号与标题，播放地址仍由外层解析。
data class TvPlayerEpisode(val index: Int, val title: String)

/// 点播浮层里的「一个站点源」：`detail` 是集数/延迟，`badge` 是「最快 / 最全」。
data class TvPlayerSource(
    val id: String,
    val name: String,
    val detail: String,
    val badge: String? = null,
    val selected: Boolean = false,
    /// 近期详情请求失败次数 / 样本数：换源面板据此显示失败率。
    val failures: Int = 0,
    val attempts: Int = 0,
    /// 延迟、集数、失败率综合算出来的一条推荐线路：「一键最优」跳到这里。
    val best: Boolean = false,
) {
    /// 近期失败偏多：默认在「只看可用」里折叠，但正在用的那条永远保留。
    val weak: Boolean get() = attempts >= 3 && failures >= 2 && failures * 2 >= attempts
}

/// 硬解额度用尽后的收尾说明。
/// 索尼这台（MTK）一个进程只给两只 AVC 硬解实例，第三只无论怎么等、怎么释放旧实例都返回
/// -12（NO_MEMORY），也不会自己恢复；而 4K 台（3840×2160）一只就吃掉整个额度。
/// 曾经试过用闹钟把自己重新拉起来再杀进程，但这台系统会拦后台拉活：进程死了没回来，
/// 用户直接掉到桌面。所以现在不做自杀式重启，只把话说清楚、让用户退出重开。
private const val DECODER_EXHAUSTED_HINT = "解码器起不来 · 可能被占用或编码不支持 · 按 OK 重试"

/// TV 播放层：黑底出画面，自绘控制条。
/// 直播：上下换台；返回先收控制条再退出。
/// 点播：上下呼出 OSD（进度条 + 组合按钮），左右快进快退（按住步长递增，带帧预览）；
/// 「下」进组合按钮：选集 / 详情 / 切换片源 / 返回，返回键直接退出播放。
@OptIn(UnstableApi::class)
@Composable
fun TvPlayerSurface(
    url: String,
    alternates: List<String> = emptyList(),
    headers: Map<String, String> = emptyMap(),
    isLive: Boolean,
    /// 回看 / playseek 地址常常不以 .m3u8 结尾（`live.php?id=…&playseek=…`），
    /// 但服务器返回的是 HLS 清单；不强制按 HLS 解，播放器会把它当连续流读出 HTML 错误页。
    forceHLS: Boolean = false,
    title: String,
    subtitle: String? = null,
    onBack: () -> Unit,
    onChannelUp: (() -> Unit)? = null,
    onChannelDown: (() -> Unit)? = null,
    /// 长按上键 / 遥控器上的「上一频道」键：回到换台之前那一个台。
    onLastChannel: (() -> Unit)? = null,
    /// OK：节目导航（节目指南 / 夜航，带当前台整天的排期与回看入口）。
    onShowTonight: (() -> Unit)? = null,
    /// 右键：切换线路面板；面板里继续按右键就是快速换下一条线。
    onShowSignal: (() -> Unit)? = null,
    onShowChannels: (() -> Unit)? = null,
    onPreviousProgram: (() -> Unit)? = null,
    onOpenSettings: (() -> Unit)? = null,
    onRecord: (() -> Unit)? = null,
    onBackToLive: (() -> Unit)? = null,
    onShowLines: (() -> Unit)? = null,
    onShowAudioTracks: (() -> Unit)? = null,
    onNumber: ((Int) -> Unit)? = null,
    /// 起播成功出首帧：直播侧拿它把失效计数清零。
    onFirstFrame: (() -> Unit)? = null,
    /// 自动换线 + 自动重试都失败：直播侧拿它决定要不要把这条频道移出列表。
    onFatalFailure: (() -> Unit)? = null,
    /// 自动换线之后回报当前线路：直播侧把它记成下一次的首选，越用越少踩慢线。
    onLinePicked: ((String) -> Unit)? = null,
    /// 因为「太慢」被放弃的那条线路（url + 卡了多久）：直播侧据此提示用户屏蔽它。
    onSlowLine: ((url: String, costMs: Long) -> Unit)? = null,
    /// 点播续播：起播后跳到这个位置（毫秒）。直播侧不传。
    startPositionMs: Long = 0L,
    /// 点播进度回报：约 15 秒一次，外层落盘用。
    onProgress: ((positionMs: Long, durationMs: Long) -> Unit)? = null,
    /// 点播播完：外层拿它自动下一集。
    onEnded: (() -> Unit)? = null,
    /// 下一集标题：播完先出 6 秒倒计时，用户可以立刻播或取消；null 表示没有下一集。
    nextEpisodeLabel: String? = null,
    /// 倒计时归零 / 按 OK：外层切下一集。
    onPlayNext: (() -> Unit)? = null,
    /// 「选集」浮层：集列表与当前集号（1 起）。
    vodEpisodes: List<TvPlayerEpisode> = emptyList(),
    vodEpisodeIndex: Int = 1,
    onPickEpisode: ((index: Int, positionMs: Long, durationMs: Long) -> Unit)? = null,
    /// 「切换片源」浮层：同一部片在各站点的线路。
    vodSources: List<TvPlayerSource> = emptyList(),
    onPickSource: ((sourceId: String, positionMs: Long, durationMs: Long) -> Unit)? = null,
    /// 「详情」浮层：海报、评分、标签、简介。
    vodCover: String? = null,
    vodRating: Double? = null,
    vodRemark: String = "",
    vodFacts: List<Pair<String, String>> = emptyList(),
    vodSynopsis: String = "",
    favorite: Boolean = false,
    onToggleFavorite: (() -> Boolean)? = null,
    inputEnabled: Boolean = true,
    dataSourceFactory: DataSource.Factory? = null,
    /// 由外层（直播 / 我的 / 直播中心）控制的音画偏好；不传时退回本机偏好。
    soundModeOverride: TvSoundMode? = null,
    pictureFitOverride: TvPictureFit? = null,
    /// 画质档：原画 / 影院 / 鲜艳，直接进渲染器（GL 调色），不是只调预览。
    pictureMode: TvPictureMode = TvPictureMode.Off,
    scalePercent: Int = 100,
    nightMode: TvNightMode = TvNightMode.Off,
    subtitleSize: TvSubtitleSize = TvSubtitleSize.Standard,
    onSoundModeChange: ((TvSoundMode) -> Unit)? = null,
    onPictureFitChange: ((TvPictureFit) -> Unit)? = null,
    /// 当前流的分辨率与码率（信号源面板显示用）：宽、高、kbps。
    onStreamStats: ((width: Int, height: Int, bitrateKbps: Int) -> Unit)? = null,
    /// 每条线路自己的请求头：跨源换线时 UA / Referer 可能不同，不能整台共用主线路那份。
    headersByLine: Map<String, Map<String, String>> = emptyMap(),
) {
    val palette = LocalTvPalette.current
    val context = LocalContext.current
    // 键位表：用户在「我的 · 遥控器快捷键」里改过之后 revision 会涨，这里重读一遍。
    val keymap = remember(TvKeymap.revision) { TvKeymap.load(context) }

    // 播放期间保持常亮：部分电视在无按键 15 分钟后会进屏保，直播会被压暗/打断。
    val keepOnWindow = remember(context) { context.findPlayerActivity()?.window }
    DisposableEffect(keepOnWindow) {
        keepOnWindow?.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        onDispose {
            // 只在没有别的播放层占屏时清：播放层互斥，这里直接清即可。
            keepOnWindow?.clearFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
    }

    var playing by remember { mutableStateOf(true) }
    var buffering by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }
    var controls by remember { mutableStateOf(!isLive) }
    var position by remember { mutableLongStateOf(0L) }
    var duration by remember { mutableLongStateOf(0L) }
    var buffered by remember { mutableLongStateOf(0L) }
    var interactionTick by remember { mutableLongStateOf(0L) }
    // 当前画面分辨率：信号源面板显示用，只在尺寸变化时回调。
    var videoWidth by remember { mutableIntStateOf(0) }
    var videoHeight by remember { mutableIntStateOf(0) }
    // 点播 OSD：0 = 进度条（激活态），1 = 组合按钮；悬浮面板打开时 OSD 让位。
    var osdZone by remember { mutableIntStateOf(0) }
    var osdIndex by remember { mutableIntStateOf(0) }
    var panel by remember { mutableStateOf<VodPanel?>(null) }
    var episodeCursor by remember { mutableIntStateOf(0) }
    var sourceCursor by remember { mutableIntStateOf(0) }
    // 换源面板两行：0 = 开关行（只看可用 / 一键最优），1 = 线路行。默认落在线上，少按一次。
    var sourceRow by remember { mutableIntStateOf(1) }
    var sourceSwitch by remember { mutableIntStateOf(0) }
    var sourceOnlyUsable by remember { mutableStateOf(false) }
    var infoAction by remember { mutableIntStateOf(0) }
    var favoriteNow by remember { mutableStateOf(favorite) }
    // 拖动进度时的帧预览：目标位置 + 步长 + 从 SurfaceView 抓到的画面。
    var previewAt by remember { mutableLongStateOf(-1L) }
    var previewDelta by remember { mutableLongStateOf(0L) }
    var previewFrame by remember { mutableStateOf<android.graphics.Bitmap?>(null) }
    val playerFocus = remember { FocusRequester() }
    // 焦点自愈用：播放层当前有没有拿到焦点。
    var playerHasFocus by remember { mutableStateOf(false) }
    val prefs = remember { TvPrefs(context) }
    // 回调用 rememberUpdatedState 持有：播放器监听器只建一次，不能捕获旧 lambda。
    val progressCb by rememberUpdatedState(onProgress)
    val endedCb by rememberUpdatedState(onEnded)
    // 画面比例：电视上片源比例五花八门，默认取「我的 → 观感」里的选择，播放时可循环切换。
    var resizeMode by remember {
        mutableIntStateOf(fitResizeMode(pictureFitOverride ?: prefs.pictureFit))
    }
    var soundMode by remember { mutableStateOf(soundModeOverride ?: prefs.soundMode) }
    // 外层（直播中心 / 我的）改了就跟着变，设置不再是「只写存储不生效」。
    LaunchedEffect(pictureFitOverride) {
        pictureFitOverride?.let { resizeMode = fitResizeMode(it) }
    }
    LaunchedEffect(soundModeOverride) {
        soundModeOverride?.let { if (it != soundMode) soundMode = it }
    }
    var showAudio by remember { mutableStateOf(false) }
    var audioTracks by remember { mutableStateOf<List<Pair<String, Boolean>>>(emptyList()) }
    var audioOverride by remember { mutableStateOf<Int?>(null) }
    // 点播专有：倍速与内嵌字幕开关（对齐 iPhone 播放器）；直播不显示这两项。
    var speed by remember { mutableStateOf(1f) }
    var subtitleOn by remember { mutableStateOf(true) }
    // 字幕轨面板：关闭 + 已内嵌的各条字幕轨。
    var showSubtitle by remember { mutableStateOf(false) }
    var subtitleTracks by remember { mutableStateOf<List<Pair<String, Boolean>>>(emptyList()) }
    // 点播「音效」改成底部面板（和选集 / 详情同一套版式）：
    // 光标 0..2 是三档音效，3..6 是四项听感增强。
    var audioCursor by remember { mutableIntStateOf(0) }
    var speechBoost by remember { mutableStateOf(prefs.soundSpeechBoost) }
    var loudnessOn by remember { mutableStateOf(prefs.soundLoudness) }
    var bassOn by remember { mutableStateOf(prefs.soundBass) }
    var nightOn by remember { mutableStateOf(prefs.soundNight) }
    // 播完的下一集倒计时（秒）；0 表示没有在倒计时。
    var nextCountdown by remember { mutableIntStateOf(0) }

    // 换音效要换 AudioSink，所以整只播放器重建；切模式会重连一次流。
    // 缓冲按直播/点播分开：直播只攒够能出画就放，点播留一点余量抗抖动。
    // 旧的必须先 release 再建新的：这台老固件上两只 AudioSink 同时活着会把 AudioManager
    // 的端口缓存锁顶死（主线程直接卡在 AudioCapabilities.getCapabilities 里）。
    // playerGen：播放线程僵住时的逃生门。这台老固件上 AudioTrack 偶发阻塞会把
    // ExoPlayerImplInternal 卡死——表现是 isLoading=true、一个请求都发不出去、buf 永远是 0，
    // 换线救不了（换线只是换 MediaSource），必须重建整只播放器。
    var playerGen by remember { mutableIntStateOf(0) }
    // 解码器起不来的重试额度：这台 Realtek 固件偶发「Surface 连接失败 -22」，
    // 换线没用（换的只是 MediaSource），必须清掉 Surface 再整只重建播放器。
    var decoderRetry by remember(url) { mutableIntStateOf(0) }
    // 额度真的用完了（这是设备侧问题，不是这个台的问题）：只提示、不判台失效，
    // 用户按 OK 时重建播放器再试一次，而不是复用同一只已经拿不到解码器的播放器。
    // 必须跟着 url 走：以前是全局 remember，一个台撞上两次解码失败后，换台 / 换片再遇到
    // 任何一次解码错误都会直接显示「解码器被占满」——用户看到的正是这种「没占满也提示占满」。
    var decoderStuck by remember(url) { mutableStateOf(false) }
    var rebuildTick by remember { mutableIntStateOf(0) }
    LaunchedEffect(rebuildTick) {
        if (rebuildTick == 0) return@LaunchedEffect
        // 让固件把上一只解码器彻底销毁：立刻重建还会拿到 -22。
        delay(1_200)
        playerGen += 1
    }
    // release() 会等播放线程收尾；播放线程被 AudioTrack 卡死时这一步永远不返回，
    // 放在主线程就是一次 ANR。所以统一挪到后台线程，主线程只负责换新的。
    val releaser = remember { java.util.concurrent.Executors.newSingleThreadExecutor() }
    val previousPlayer = remember { arrayOfNulls<ExoPlayer>(1) }
    // 后台建播放器的同时用户已经退出播放层：建出来的那只没人收，直接在后台放掉。
    val layerClosed = remember { java.util.concurrent.atomic.AtomicBoolean(false) }
    // 离开播放层（直播 → 在线影院 / 本地 / 图库）时，最后那只播放器也必须收掉：
    // 以前这里只 shutdownNow，播放器本身没人 release，切走之后直播声音还在后台继续放。
    // 先同步 pause 立刻止声，再把 release 交给后台线程（播放线程被 AudioTrack 卡死时
    // release 会一直等，放主线程就是一次 ANR）。shutdown 而不是 shutdownNow：
    // 让刚提交的 release 任务跑完再退出。
    DisposableEffect(Unit) {
        onDispose {
            layerClosed.set(true)
            previousPlayer[0]?.let { old ->
                previousPlayer[0] = null
                android.util.Log.i(
                    "LumaPlay",
                    "离开播放层，释放播放器 id=${System.identityHashCode(old)} live=$isLive",
                )
                runCatching { old.pause() }
                runCatching {
                    releaser.execute {
                        runCatching { old.release() }
                        android.util.Log.i(
                            "LumaPlay",
                            "已释放播放器 id=${System.identityHashCode(old)}",
                        )
                    }
                }
            }
            releaser.shutdown()
        }
    }
    // 重建播放器必须「先彻底释放旧的、再建新的」：Sony 这颗 MTK AVC 硬解只给一个实例，
    // 先建新的必然拿到 -12（NO_MEMORY），随后越试越死。
    // 但 release() 实测几十毫秒到 2.5 秒不等，以前在 remember{} 里同步等，等于每次换台 /
    // 换音效都把主线程按住，最长接近一次 ANR。这里整段挪到后台线程：
    // 组合线程先拿到空值、铺一层「正在准备」，建好后再继续往下渲染。
    // Mutex 串行化：连续换台时后一次建播放器一定等前一次收尾，不会出现两只实例并存。
    val playerGate = remember { Mutex() }
    val playerState = produceState<ExoPlayer?>(
        initialValue = null,
        playerGen, soundMode, isLive, forceHLS, pictureMode,
    ) {
        val built = playerGate.withLock {
            withContext(Dispatchers.IO + NonCancellable) {
                previousPlayer[0]?.let { old ->
                    previousPlayer[0] = null
                    val oldId = System.identityHashCode(old)
                    runCatching { old.pause() }
                    // 顺手把画面解绑：SurfaceView 还挂着引用时，MTK 的硬件解码器不会真正归还。
                    runCatching { old.clearVideoSurface() }
                    val startedAt = android.os.SystemClock.elapsedRealtime()
                    val released = java.util.concurrent.CountDownLatch(1)
                    val submitted = runCatching {
                        releaser.execute {
                            runCatching { old.release() }
                            released.countDown()
                        }
                    }.isSuccess
                    if (!submitted) {
                        // 退出播放层时 releaser 已经 shutdown：就在当前后台线程里收掉。
                        runCatching { old.release() }
                        released.countDown()
                    }
                    // 播放线程真僵死时不能陪着一起卡，但 900ms 对这颗 MTK 太短：release() 没返回就
                    // 建新的，会变成两只 AVC 实例同时活着（额度只有 2），之后所有台都起不来。
                    // 放宽到 2.5 秒；仍没返回才记一笔日志、按最坏情况继续。
                    val ok = runCatching {
                        released.await(2_500, java.util.concurrent.TimeUnit.MILLISECONDS)
                    }.getOrDefault(false)
                    if (ok) {
                        // release() 返回不代表硬件已经还回去：这颗 MTK 解码器实测还要缓一拍才肯给新实例。
                        runCatching { Thread.sleep(400) }
                    } else {
                        TvDiag.add("重连", "旧播放器 release 2.5s 没返回，可能多占一只解码器")
                    }
                    android.util.Log.i(
                        "LumaPlay",
                        "重建前释放旧播放器 id=$oldId 用时=${android.os.SystemClock.elapsedRealtime() - startedAt}ms 完成=$ok",
                    )
                } ?: android.util.Log.i("LumaPlay", "重建前没有待释放的旧播放器")
                val loadControl = DefaultLoadControl.Builder()
                    .setBufferDurationsMs(
                        // 直播：出画只要 200ms，起播不等缓冲；但持续缓冲留 30 秒（这些源分片 8~17 秒，
                        // 只留 12 秒会在分片边界反复「缓冲中」，就是用户看到的卡一下）。
                        // 点播：留 40 秒余量抗抖。出画门槛按 2 秒分片攒两片（3.9s）再放——relay 下首片
                        // 仍要 1.7~3.6 秒，400ms 出画必然「先出画、再卡 3 秒」（实测卡顿 3619/5592ms）。
                        // 回看（forceHLS）不吃这一条：它的分片在央视 CDN 上更慢，且用户是「点了就要看」。
                        if (isLive) 3_000 else 4_000,
                        if (isLive) 30_000 else 40_000,
                        if (isLive) 200 else if (forceHLS) 400 else 3_900,
                        if (isLive) 700 else 900,
                    )
                    .setPrioritizeTimeOverSizeThresholds(true)
                    .build()
                ExoPlayer.Builder(context)
                    .setRenderersFactory(TvRenderersFactory(context, soundMode, pictureMode))
                    .setLoadControl(loadControl)
                    .build()
                    .also { built ->
                        // 点播按「电影」声明的音频属性走：AC3/EAC3 解码成 5.1 PCM 时
                        // 系统才会按多声道输出，而不是退成两声道上混。
                        runCatching {
                            built.setAudioAttributes(
                                androidx.media3.common.AudioAttributes.Builder()
                                    .setUsage(C.USAGE_MEDIA)
                                    .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
                                    .build(),
                                true,
                            )
                        }
                        previousPlayer[0] = built
                        if (layerClosed.get()) {
                            // 建好之前用户已经退场：这只播放器不会有人用，立刻收掉。
                            previousPlayer[0] = null
                            runCatching { built.release() }
                            android.util.Log.i(
                                "LumaPlay",
                                "建好时已离开播放层，直接释放 id=${System.identityHashCode(built)}",
                            )
                        }
                        android.util.Log.i(
                            "LumaPlay",
                            "新建播放器 id=${System.identityHashCode(built)} " +
                                "sound=${soundMode.key} live=$isLive hls=$forceHLS picture=${pictureMode.key}",
                        )
                    }
            }
        }
        value = built
    }
    val player = playerState.value
    if (player == null) {
        // 旧播放器正在后台释放 / 新播放器还没建好：只铺一层黑底和片名，
        // 主线程继续响应按键，不再陪着 release() 一起停住。
        Box(Modifier.fillMaxSize().background(Color.Black)) {
            TvProjectorLoading(
                title = title,
                subtitle = subtitle ?: "正在准备播放",
                retrying = false,
                modifier = Modifier.align(Alignment.Center),
            )
        }
        return
    }

    // 倍速只作用于点播；直播变速会让人声发飘，也影响看门狗判断。
    LaunchedEffect(player, speed, isLive) {
        if (!isLive) runCatching { player.setPlaybackSpeed(speed) }
    }

    // 内嵌字幕开关：只关文字轨，不碰画面与音轨。
    LaunchedEffect(player, subtitleOn) {
        runCatching {
            player.trackSelectionParameters = player.trackSelectionParameters
                .buildUpon()
                .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, !subtitleOn)
                .build()
        }
    }

    // 同一频道的备用线路：主线路失败（404 / 超时 / 格式不对）时自动顺延，不用回菜单手动切。
    val lineUrls = remember(url, alternates) {
        (listOf(url) + alternates).filter { it.isNotBlank() }.distinct()
    }
    var lineIndex by remember(url, lineUrls) { mutableIntStateOf(0) }
    // 起播耗时埋点：prepare → 首帧，换台慢的时候能直接在 logcat 里看清卡在哪一段。
    var prepareAt by remember { mutableLongStateOf(0L) }
    var preparedLine by remember { mutableStateOf("") }
    // 失败 / 长时间卡住时给一个明确的重试入口，不用退出重进。
    var stalled by remember { mutableStateOf(false) }
    var retryTick by remember { mutableIntStateOf(0) }
    // 点播续播目标：初次取 startPositionMs；换线 / 重装播放器前改成当前看到的这一秒。
    // 没有它的话，播到 12:33 卡一次就会被同线重连打回 0:56。
    var resumeTarget by remember(url) { mutableLongStateOf(startPositionMs) }
    var resumeApplied by remember(url) { mutableStateOf(false) }
    // 本机 relay 统一登记：切台 / 换线 / 退出按注册表停干净。
    // 原来只 stop 单槽位、且 stop() 在「启动中」会直接返回，快速切台实测漏了 25 个 relay。
    val relays = remember { mutableSetOf<Relay>() }
    val currentRelay = remember { arrayOfNulls<Relay>(1) }
    val currentRelayKey = remember { arrayOfNulls<String>(1) }
    val prefetchCache = remember(context) { File(context.cacheDir, "vod") }
    fun dropRelays(keep: Relay? = null) {
        relays.toList().forEach { relay ->
            if (relay !== keep) {
                runCatching { relay.stop() }
                relays.remove(relay)
            }
        }
        if (keep == null) {
            currentRelay[0] = null
            currentRelayKey[0] = null
        }
    }
    DisposableEffect(Unit) {
        onDispose { dropRelays(null) }
    }
    // 一条台的所有线路试完算一轮；只允许再来一轮，避免「无限自动重连」把遥控器锁死。
    var cycle by remember(url) { mutableIntStateOf(0) }
    // 同一条线路上「播着播着出错」的悄悄重连次数：换线 / 换台归零。
    var lineRetries by remember(url) { mutableIntStateOf(0) }
    // 这台是从什么时候开始起播的：换线不重置，用来兜住「轮流试线路」的总时长。
    // 用户按 OK 重试 / 换台时要重置，否则「45 秒内还在救」的额度会被上一次失败用光。
    var channelStartedAt by remember(url) {
        mutableLongStateOf(android.os.SystemClock.elapsedRealtime())
    }
    // 「这一轮救火」的起点：第一次判到卡死 / 报错时打点，出画或换台归零。
    // 线路之间来回试不再各拿一份 60 秒额度，否则一直重连却永远不判死。
    var recoverySince by remember(url) { mutableLongStateOf(0L) }
    // 当前有没有网络请求在飞：分片下载期间 bufferedPosition 不会增长，不能把它当成「线路死了」。
    val loadStartedAt = remember { mutableLongStateOf(0L) }
    // 这条线路有没有成功拿到过数据（清单就算）：一条连清单都拉不下来的线路 3.5 秒就该放弃。
    val loadOkAt = remember { mutableLongStateOf(0L) }
    // 请求序号：看门狗用它判断「播放器压根没发请求」——isLoading 挂着但序号不动，
    // 就是播放线程僵住了，不是线路慢。
    var loadSeq by remember { mutableIntStateOf(0) }
    var autoRetrying by remember { mutableStateOf(false) }
    var pausedByUser by remember { mutableStateOf(false) }
    var stallStreak by remember { mutableIntStateOf(0) }
    var fatalReported by remember { mutableStateOf(false) }
    val firstFrameFlag = remember { booleanArrayOf(false) }
    // 这一台到底出没出画面：看门狗 / 换线 / 起播埋点都按它判断（换台归零）。
    var firstFrameShown by remember(url) { mutableStateOf(false) }
    // 新画面的第一帧有没有真的上屏。只认 onRenderedFirstFrame：firstFrameShown 在 READY
    // 就置位了（看门狗等不了那么久），可 READY 时 SurfaceView 里留着的还是上一台的最后一帧，
    // 用它撤遮黑就会漏出旧台画面（用户描述为「换台先闪一下上一个台，像串台」）。
    // 按「换台 / 换线」重建：同一部片换音效重建播放器时不用再遮一次黑。
    var frameOnScreen by remember(url, lineIndex) { mutableStateOf(false) }
    // 播放层视图：抓帧（观感样本 / 进度预览）都要从这里取 SurfaceView。
    val playerViewHolder = remember { arrayOfNulls<PlayerView>(1) }
    // 卡顿监控：出画之后再进 BUFFERING 的次数与最近一次的持续时长（换台归零）。
    var rebuffers by remember(url) { mutableIntStateOf(0) }
    var bufferSince by remember(url) { mutableLongStateOf(0L) }
    // 源太慢的自救：120 秒内卡满 3 次（单次 ≥2s）才换下一条线，每台只换一次。
    var slowHits by remember(url) { mutableIntStateOf(0) }
    var slowWindowAt by remember(url) { mutableLongStateOf(0L) }
    var slowSwitched by remember(url) { mutableStateOf(false) }
    // 单个分片下载超时的连击次数：要连续两次「一个分片下 15 秒以上」才判这条线吞吐不够。
    var slowLoadHits by remember(url) { mutableIntStateOf(0) }
    // 直播窗口过期（BehindLiveWindow）连续发生次数：偶尔一次就回边缘，连续多次说明这条线路不稳。
    var liveWindowHits by remember(url) { mutableIntStateOf(0) }
    var lastLiveWindowAt by remember(url) { mutableLongStateOf(0L) }
    // 位置冻结的升级次数：第一次回直播边缘，第二次直接换线；恢复播放 / 换线归零。
    var frozenRescues by remember(url) { mutableIntStateOf(0) }
    // 同一次故障只允许一个入口推进线路：看门狗与 onPlayerError 可能同时命中。
    val lastAdvanceAt = remember(url) { mutableLongStateOf(0L) }
    // 本机 relay 连续取不到分片（502）：同一线路撞满 3 次直接判失效，不再跑满三轮。
    val relayFails = remember { java.util.concurrent.atomic.AtomicInteger(0) }
    // 当前播放的是不是本机 relay 地址（onPlayerError 里判断要不要算 relay 失败）。
    var usingRelay by remember { mutableStateOf(false) }

    fun recoveryStart() {
        if (recoverySince == 0L) recoverySince = android.os.SystemClock.elapsedRealtime()
    }

    /// 换线 / 整轮重试的唯一出口：位置冻结、起播看门狗、播放器报错都走这里。
    /// 800ms 内重复命中直接忽略，避免两个入口各推进一次、把好线路跳过去。
    fun advanceLine(reason: String, dead: Boolean = false) {
        val now = android.os.SystemClock.elapsedRealtime()
        if (now - lastAdvanceAt.longValue < 800L) return
        lastAdvanceAt.longValue = now
        recoveryStart()
        val recoveryElapsed = now - recoverySince
        val target = (lineIndex + 1).coerceAtMost(lineUrls.lastIndex)
        android.util.Log.i(
            "LumaPlay",
            "换线 $lineIndex→$target ($reason, ${now - channelStartedAt}ms since channel)",
        )
        TvDiag.add("换线", "$reason $lineIndex→$target (${now - channelStartedAt}ms)")
        // 判死的线路（例如 relay 连续 502 / 源已失效）不再跑整轮重试，直接交给外层换源。
        if (dead) cycle = 3
        when {
            lineIndex < lineUrls.lastIndex -> lineIndex += 1
            // 这一轮救火最多再来三轮、60 秒内都算还在救。
            cycle < 3 && recoveryElapsed < 60_000L -> {
                cycle += 1
                autoRetrying = true
                lineIndex = 0
                retryTick += 1
            }

            else -> {
                stalled = true
                if (!fatalReported) {
                    fatalReported = true
                    onFatalFailure?.invoke()
                }
            }
        }
    }

    fun retry(keepLine: Boolean = false) {
        // 走到这里通常已经「全线路不通」：播放器有可能被卡死的播放线程拖着，
        // 同一只播放器再 prepare 很可能还是不出请求，直接换一只最稳。
        // 解码器额度耗尽也一样：同一只播放器已经拿不到硬解，必须整只换掉再试。
        if (stalled || decoderStuck) playerGen += 1
        decoderStuck = false
        error = null
        stalled = false
        autoRetrying = false
        fatalReported = false
        pausedByUser = false
        cycle = 0
        // 断网恢复时留在当前线路：网络掉之前它可能一直是好的，没必要从第 0 条重新撞一遍。
        if (!keepLine) lineIndex = 0
        // 手动重试重新计时：不然上一轮已经把 45 秒额度耗光，重试会在第一次失败时就判死。
        channelStartedAt = android.os.SystemClock.elapsedRealtime()
        recoverySince = 0L
        lastAdvanceAt.longValue = 0L
        frozenRescues = 0
        retryTick += 1
    }

    // 换了一个台 / 一条线路：重试的账本归零。
    LaunchedEffect(url) {
        // 上一台是「全线路不通」判死的：播放器很可能已经僵住（见下方看门狗的「播放线程僵住」），
        // 换台时顺带换一只播放器，否则新台也会一起卡在「正在重连」——用户看到的就是
        // 「一个台播不出来，后面所有台都播不出来」。
        if (stalled) playerGen += 1
        cycle = 0
        lineRetries = 0
        autoRetrying = false
        fatalReported = false
        firstFrameFlag[0] = false
        stallStreak = 0
        relayFails.set(0)
        // 上一台「全线路不通」留下的提示是全局状态（没跟着 url 重建），
        // 不清就会在下一台上一直挂着「播放失败 / 正在重连」，看起来像所有台都坏了。
        stalled = false
        error = null
        pausedByUser = false
    }

    // 换线路也归零：新线路上的重连额度重新算。
    LaunchedEffect(lineIndex) {
        lineRetries = 0
        frozenRescues = 0
    }

    // 遮黑的兜底：个别片源 / 老固件上 onRenderedFirstFrame 不回调（纯音频流、
    // 解码器悄悄换输出口），READY 之后 3 秒还没等到首帧就把遮罩撤掉——
    // 宁可偶尔闪一下，也不能让用户对着一块永远黑着的屏。
    LaunchedEffect(url, lineIndex, firstFrameShown) {
        if (!firstFrameShown) return@LaunchedEffect
        delay(3_000)
        frameOnScreen = true
    }

    // 稳定播放 60s 后把「同线重试」额度还回去：偶发两次错误不该把一条好线判死。
    LaunchedEffect(firstFrameShown, lineIndex) {
        if (!firstFrameShown) return@LaunchedEffect
        delay(60_000)
        lineRetries = 0
    }

    // 断网恢复：网络回来后，如果画面还停在失败 / 卡住 / 一直没出画，自动把当前线路重试一次。
    // 只在「真的丢过网」之后触发一次；正常在播时不打断，避免 Wi-Fi 抖动反复重连。
    DisposableEffect(player, isLive, url) {
        val manager = context.getSystemService(android.content.Context.CONNECTIVITY_SERVICE)
            as? android.net.ConnectivityManager
        if (manager == null || !isLive) {
            onDispose { }
        } else {
            val lost = booleanArrayOf(false)
            val used = booleanArrayOf(false)
            val main = android.os.Handler(android.os.Looper.getMainLooper())
            val callback = object : android.net.ConnectivityManager.NetworkCallback() {
                override fun onLost(network: android.net.Network) {
                    lost[0] = true
                    used[0] = false
                }

                override fun onAvailable(network: android.net.Network) {
                    if (!lost[0] || used[0]) return
                    // 回调在连接线程：状态都在主线程上改，避免 Compose 快照被跨线程写。
                    main.post {
                        if (!lost[0] || used[0]) return@post
                        val stuck = error != null || stalled || (buffering && !firstFrameShown)
                        if (!stuck) {
                            lost[0] = false
                            return@post
                        }
                        used[0] = true
                        lost[0] = false
                        android.util.Log.i(
                            "LumaPlay",
                            "网络恢复 · 重试当前线路 ${lineUrls.getOrNull(lineIndex)?.take(70)}",
                        )
                        TvDiag.add("重连", "网络恢复，重试当前线路")
                        retry(keepLine = true)
                    }
                }
            }
            runCatching { manager.registerDefaultNetworkCallback(callback) }
            onDispose { runCatching { manager.unregisterNetworkCallback(callback) } }
        }
    }

    LaunchedEffect(player, lineUrls, lineIndex, headers, headersByLine, isLive, forceHLS, retryTick) {
        // 整体重试之间留一点恢复时间：源站抽风 / 网络刚抖动时，立刻再撞一次基本还是失败。
        if (autoRetrying) delay(1_200)
        error = null
        buffering = true
        stalled = false
        firstFrameFlag[0] = false
        firstFrameShown = false
        // 重装之前先记住看到哪了：换线 / 同线重连都不能把进度打回 0。
        if (!isLive) {
            val keep = maxOf(player.currentPosition, position)
            if (keep > 5_000L) resumeTarget = keep
            resumeApplied = false
        }
        position = 0L
        duration = 0L
        prepareAt = android.os.SystemClock.elapsedRealtime()
        loadOkAt.longValue = 0L
        loadStartedAt.longValue = 0L
        val line = lineUrls.getOrElse(lineIndex) { url }
        preparedLine = line
        android.util.Log.i(
            "LumaPlay",
            "装线 line=$lineIndex/${lineUrls.lastIndex} cycle=$cycle tick=$retryTick " +
                "player=${System.identityHashCode(player)} items=${player.mediaItemCount} " +
                "state=${stateName(player.playbackState)} ${line.take(80)}",
        )
        frozenRescues = 0
        // 换到别的源的镜像时，UA / Referer 要跟着这条线路走。
        val lineHeaders = headersByLine[line] ?: headers
        // 非 .m3u8 的直播线（大量 IPTV 是 live.php?id=xx，会 302 到 HLS）：先探一次
        // 重定向与 Content-Type，是 HLS 就按 HLS 走（否则 Progressive 会报
        // `None of the available extractors`，整条线白试）。
        var liveUrl = line
        var liveIsHls = isLive && line.contains(".m3u8", ignoreCase = true)
        if (isLive && !liveIsHls && line.contains(".php", ignoreCase = true)) {
            val probe = try {
                withContext(Dispatchers.IO) { probeLiveStream(line, lineHeaders) }
            } catch (cancel: kotlinx.coroutines.CancellationException) {
                throw cancel
            } catch (t: Throwable) {
                null
            }
            if (probe != null) {
                liveUrl = probe.first
                liveIsHls = probe.second
                if (liveIsHls) android.util.Log.i("LumaPlay", "直播线嗅探=HLS ${probe.first.take(80)}")
            }
        }
        // 点播 HLS 先起本机并行预取：源站对单连接限速约 2Mbps，而片源码率 1.82Mbps，
        // 顺序拉分片永远在欠载边缘（实测每片 1.7~3.7 秒，反复卡）。预取起不来就按原地址直连。
        // 起 relay 的唯一入口：登记 → 起 → 取消/失败时自清理。
        // 原来在 effect 里裸起，切台把协程取消在 start() 中途时没人 stop，socket 和线程都留下。
        suspend fun startRelay(relay: Relay, key: String, start: suspend () -> String?): String? {
            relays.add(relay)
            currentRelay[0] = relay
            currentRelayKey[0] = key
            val local = try {
                withContext(Dispatchers.IO) { start() }
            } catch (cancel: kotlinx.coroutines.CancellationException) {
                runCatching { relay.stop() }
                relays.remove(relay)
                if (currentRelay[0] === relay) {
                    currentRelay[0] = null
                    currentRelayKey[0] = null
                }
                throw cancel
            } catch (t: Throwable) {
                android.util.Log.w("LumaPlay", "relay 启动失败：${t.javaClass.simpleName}: ${t.message}")
                null
            }
            if (local == null) {
                runCatching { relay.stop() }
                relays.remove(relay)
                if (currentRelay[0] === relay) {
                    currentRelay[0] = null
                    currentRelayKey[0] = null
                }
                return null
            }
            if (!kotlinx.coroutines.currentCoroutineContext().isActive) {
                runCatching { relay.stop() }
                relays.remove(relay)
                throw kotlinx.coroutines.CancellationException("relay 启动后已切台")
            }
            return local
        }
        val relayKey = "$isLive|$lineIndex|$forceHLS|$liveUrl"
        val reuse = currentRelay[0]?.takeIf { it.localUrl != null && currentRelayKey[0] == relayKey }
        val (playUri, playIsHls) = when {
            reuse != null -> {
                // 同一条线路重试：复用已经起来的 relay，不重建（重建会白丢已下分片）。
                (reuse as? VodPrefetchRelay)?.startAt(resumeTarget)
                reuse.localUrl!! to true
            }

            !isLive && line.contains(".m3u8", ignoreCase = true) -> {
                dropRelays(null)
                val relay = VodPrefetchRelay(prefetchCache, line, lineHeaders)
                val local = startRelay(relay, relayKey) { relay.start() }
                if (local != null) {
                    relay.startAt(resumeTarget)
                    local to true
                } else {
                    line to true
                }
            }

            isLive && liveIsHls -> {
                // 直播 HLS：这条 IPTV 线是 5 秒 / 5.5MB（≈8.8Mbps），单连接只有 0.9~1.4MB/s，
                // 刚好卡在码率上下，缓冲攒不起来。交给本机 relay 把每片拆 3 段并发下。
                dropRelays(null)
                val relay = LiveHlsRelay(prefetchCache, liveUrl, lineHeaders)
                val local = startRelay(relay, relayKey) { relay.start() }
                if (local != null) local to true else liveUrl to true
            }

            else -> {
                dropRelays(null)
                liveUrl to liveIsHls
            }
        }
        usingRelay = playUri.startsWith("http://127.0.0.1")
        val http = dataSourceFactory ?: DefaultHttpDataSource.Factory()
            .setDefaultRequestProperties(lineHeaders)
            .setAllowCrossProtocolRedirects(true)
            // 死线路要在 3 秒内暴露，而不是拖 6 秒才开始算失败。
            .setConnectTimeoutMs(if (isLive) 3_000 else 5_000)
            // 直播连续流：6 秒没有新数据就是断了，立刻交给看门狗换线。
            // 点播的分片常在免费 CDN 上现拉，等待要宽松些，否则清单刚下来就被掐。
            // 走本机 relay 时进度由 relay 保证（直播分片要拆 3 段下，本机可以多等一会儿）。
            .setReadTimeoutMs(
                when {
                    playUri.startsWith("http://127.0.0.1") -> 20_000
                    isLive -> 6_000
                    else -> 15_000
                },
            )
        // 直播分片服务器经常 503 / 掐连接：同一条线路最多补 2 次、每次只等 300ms，
        // 3 秒内还起不来就让看门狗换线——不再用指数退避把用户按在黑屏上 20 秒。
        // 点播走本机 relay 时 502 只代表上游抖了一下：连撞三次没有意义，只补 1 次、退避 800ms。
        val loadPolicy = object : androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy(
            if (isLive) 2 else 1,
        ) {
            override fun getRetryDelayMsFor(loadErrorInfo: androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy.LoadErrorInfo): Long =
                if (isLive) 300L else 800L
        }
        // 只有 .m3u8 走 HLS；直播的 .ts/.flv 是连续流，交给 Progressive 直接解，套 HLS 反而起不来。
        // 直播窗口偏移 9 秒：这些源分片 8~17 秒、单段要下 3~6 秒，贴着 live edge 放只剩不到
        // 一个分片的储备，一下抖就欠载。退到 edge 后约一个分片，用 6 秒延迟换稳定；起播反而更快
        // （播放点落在已下完的旧分片上，不必等最新那段生成）。
        val item = if (isLive) {
            MediaItem.Builder()
                .setUri(playUri)
                .setLiveConfiguration(
                    MediaItem.LiveConfiguration.Builder()
                        .setTargetOffsetMs(9_000)
                        .build(),
                )
                .build()
        } else {
            MediaItem.fromUri(playUri)
        }
        val source = if (forceHLS || playIsHls || playUri.contains(".m3u8", ignoreCase = true)) {
            HlsMediaSource.Factory(http)
                .setLoadErrorHandlingPolicy(loadPolicy)
                .createMediaSource(item)
        } else {
            ProgressiveMediaSource.Factory(http)
                .setLoadErrorHandlingPolicy(loadPolicy)
                .createMediaSource(item)
        }
        // 续播 / 换线续接：直接把起播点设在目标秒数。先从头 READY 再 seek 会二次缓冲
        // （实测起播 6.3s 之后再卡 4.6s），而初始位置由播放器一次性映射到分片。
        if (!isLive && resumeTarget > 5_000L) {
            player.setMediaSource(source, resumeTarget)
            resumeApplied = true
        } else {
            player.setMediaSource(source)
        }
        player.prepare()
        player.play()
        android.util.Log.i(
            "LumaPlay",
            "prepared state=${stateName(player.playbackState)} items=${player.mediaItemCount} " +
                "pwr=${player.playWhenReady} loading=${player.isLoading}",
        )
        audioOverride?.let { index -> applyAudioTrack(player, index) }
    }

    // 起播看门狗：只按「数据有没有在动」判断，死线路 6 秒切走，真正在下载的线路不会被误杀。
    // 全部线路都试完才允许从第 0 条整体再来一轮，仍不行就明确报失败。
    // 全链路只留这一个重连入口，避免「换线看门狗」和「自动重试」互相打架、反复重连。
    LaunchedEffect(buffering, lineIndex, retryTick, url, player) {
        // 起播看门狗只服务直播：直播断了必须立刻换线，点播则宁可在「正在起播」上多等，
        // 也不要因为免费 CDN 慢就来回重连（实测一段 2 秒的片要 30 秒才下来）。
        if (!isLive) return@LaunchedEffect
        if (!buffering || error != null) return@LaunchedEffect
        val started = android.os.SystemClock.elapsedRealtime()
        var seenSeq = loadSeq
        var lastLoadAt = started
        var lastPos = player.currentPosition
        var lastMoveAt = started
        var lastState = -1
        var lastBuffered = -1L
        var lastProgressAt = started
        while (true) {
            delay(500)
            if (!buffering || error != null || firstFrameShown) return@LaunchedEffect
            val now = android.os.SystemClock.elapsedRealtime()
            if (loadSeq != seenSeq) {
                seenSeq = loadSeq
                lastLoadAt = now
            }
            val nowPos = player.currentPosition
            if (nowPos != lastPos) {
                lastPos = nowPos
                lastMoveAt = now
            }
            // 播放线程僵住：没有请求在飞、4 秒里一个请求都没发出去、位置也一动不动。
            // 这台老固件的 AudioTrack 偶发阻塞会把 ExoPlayerImplInternal 整个卡死，
            // 此时换线（只换 MediaSource）救不回来，只能重建播放器——不重建就会一直
            // 挂在「正在重连」，换到别的台也一样，用户看到的就是「一个台坏了，后面全坏」。
            if (loadStartedAt.longValue == 0L && now - lastLoadAt >= 4_000L && now - lastMoveAt >= 4_000L) {
                android.util.Log.w(
                    "LumaPlay",
                    "播放线程僵住 ${now - started}ms line=$lineIndex · 重建播放器",
                )
                TvDiag.add("重连", "播放线程僵住，重建播放器")
                playerGen += 1
                return@LaunchedEffect
            }
            val state = player.playbackState
            if (state != lastState) {
                lastState = state
                android.util.Log.d(
                    "LumaPlay",
                    "watch ${stateName(state)} ${now - started}ms line=$lineIndex buf=${player.bufferedPosition}",
                )
            }
            val buffered = player.bufferedPosition
            if (buffered > lastBuffered) {
                lastBuffered = buffered
                lastProgressAt = now
            }
            // 有请求在飞（分片正在下）：算「在动」，别把慢速线路当死线路切掉。
            if (loadStartedAt.longValue > 0L) lastProgressAt = now
            // 连清单都拉不下来（既没有成功过、也没有请求在飞）→ 3.5 秒就换线，别让死线路占着屏。
            if (loadOkAt.longValue == 0L && loadStartedAt.longValue == 0L && now - started >= 3_500L) break
            // 已经在播的台再卡住：6 秒没恢复就换线。
            // 还在起播：6 秒内既没进度也没有请求 → 死线路；只要有进度就继续等，这条线最多等 24 秒。
            // 注意这里**不能**拿「整台总时长」去掐：线路多的台会因此每条线都只试半秒，
            // 一路空转到最后一条，用户看到的就是永远在「正在自动重连」。
            val stalledFor = now - lastProgressAt
            // 点播的分片常在免费 CDN 上现拉（实测一段 2 秒的片要 30 秒才下来）：
            // 只要数据还在动就继续等，别用固定总时长把「慢但活着」的线路掐死。
            val hardDeadline = when {
                isLive -> 24_000L
                state == Player.STATE_READY -> 6_000L
                else -> Long.MAX_VALUE
            }
            val stallLimit = if (isLive) 6_000L else 20_000L
            if (stalledFor >= stallLimit || now - started >= hardDeadline) break
        }
        // 所有换线 / 整轮重试都走同一个出口，避免和 onPlayerError 各推进一次。
        advanceLine("看门狗")
    }
    // 播放中卡死看门狗：画面还在「播」但位置连续 8 秒不动，就跳回直播边缘再拉一次。
    LaunchedEffect(player, isLive, retryTick, url) {
        if (!isLive) return@LaunchedEffect
        var lastPosition = -1L
        var frozen = 0
        var tick = 0
        while (true) {
            delay(2_000)
            tick++
            // 每 30 秒写一行「这台播了多久、卡了几次」，方便用户直接抓日志判断是源还是机器。
            if (firstFrameShown && tick % 15 == 0) {
                val ran = (android.os.SystemClock.elapsedRealtime() - channelStartedAt) / 1000
                android.util.Log.i(
                    "LumaPlay",
                    "运行 ${ran}s · 卡顿 $rebuffers 次 · line=$lineIndex · ${preparedLine.substringBefore('?')}",
                )
            }
            if (!firstFrameShown) {
                android.util.Log.d(
                    "LumaPlay",
                    "diag state=${stateName(player.playbackState)} pos=${player.currentPosition} " +
                        "buf=${player.bufferedPosition} playing=${player.isPlaying} line=$lineIndex " +
                        "loading=${player.isLoading} items=${player.mediaItemCount} " +
                        "id=${System.identityHashCode(player)} err=${player.playerError?.errorCodeName}",
                )
            }
            if (pausedByUser || error != null) {
                frozen = 0
                lastPosition = -1L
                continue
            }
            if (player.playbackState != Player.STATE_READY || !player.playWhenReady) {
                frozen = 0
                lastPosition = -1L
                continue
            }
            val currentPosition = player.currentPosition
            if (lastPosition >= 0 && currentPosition == lastPosition) {
                frozen += 1
            } else {
                frozen = 0
                // 画面恢复前进：这次卡死算过去了，下一次冻结重新给一次「回边缘」的机会。
                frozenRescues = 0
            }
            lastPosition = currentPosition
            // 2026-12-12 调松：2s 一跳、连续 6 跳（12 秒）才认为真冻住；先回直播边缘，
            // 给两次机会再换线。原来 8 秒就回边缘、第二次直接换线，电视上偶尔一顿就被换走了。
            if (frozen >= 6) {
                frozen = 0
                lastPosition = -1L
                if (frozenRescues < 2) {
                    frozenRescues += 1
                    TvDiag.add("卡死", "位置 12s 不动，回直播边缘 ${frozenRescues}/2")
                    runCatching {
                        player.seekToDefaultPosition()
                        player.prepare()
                        player.play()
                    }
                } else {
                    // 回边缘也救不回来：这条线路实际上是死的，直接换线，别每 8 秒空转一次。
                    frozenRescues = 0
                    advanceLine("位置冻结")
                }
            }
        }
    }

    DisposableEffect(player) {
        // 起播慢时用它看时间花在哪一段：manifest 与首个分片各花了多久。
        val analytics = object : androidx.media3.exoplayer.analytics.AnalyticsListener {
            override fun onLoadStarted(
                eventTime: androidx.media3.exoplayer.analytics.AnalyticsListener.EventTime,
                loadEventInfo: androidx.media3.exoplayer.source.LoadEventInfo,
                mediaLoadData: androidx.media3.exoplayer.source.MediaLoadData,
            ) {
                loadStartedAt.longValue = android.os.SystemClock.elapsedRealtime()
                loadSeq += 1
                android.util.Log.d(
                    "LumaPlay",
                    "load start type=${mediaLoadData.dataType} ${loadEventInfo.uri}",
                )
            }

            override fun onLoadCompleted(
                eventTime: androidx.media3.exoplayer.analytics.AnalyticsListener.EventTime,
                loadEventInfo: androidx.media3.exoplayer.source.LoadEventInfo,
                mediaLoadData: androidx.media3.exoplayer.source.MediaLoadData,
            ) {
                loadStartedAt.longValue = 0L
                loadOkAt.longValue = android.os.SystemClock.elapsedRealtime()
                android.util.Log.d(
                    "LumaPlay",
                    "load ${loadEventInfo.loadDurationMs}ms type=${mediaLoadData.dataType} ${loadEventInfo.uri}",
                )
                // 单段视频分片下满 15 秒、且连续两段都这样：这条线的吞吐连实时都跟不上，别等画面卡住再换。
                // 2026-12-12 调松：原来单段 ≥8 秒就换，跨网丢一个包、CDN 抖一下就换走了，太狠。
                // 只在已经播起来的阶段判（起播慢另有看门狗），且每台只因此换一次。
                val slowSegment = isLive &&
                    player.playbackState == Player.STATE_READY &&
                    mediaLoadData.dataType == androidx.media3.common.C.DATA_TYPE_MEDIA &&
                    loadEventInfo.loadDurationMs >= 15_000L
                if (slowSegment) {
                    slowLoadHits += 1
                } else if (loadEventInfo.loadDurationMs < 6_000L) {
                    slowLoadHits = 0
                }
                if (isLive && !slowSwitched && slowLoadHits >= 2 &&
                    android.os.SystemClock.elapsedRealtime() - channelStartedAt >= 30_000L
                ) {
                    slowSwitched = true
                    val bad = lineUrls.getOrNull(lineIndex).orEmpty()
                    TvDiag.add("换线", "连续 $slowLoadHits 个分片都 ≥15s 才下完")
                    onSlowLine?.invoke(bad, loadEventInfo.loadDurationMs)
                    advanceLine("分片太慢 · 连续 $slowLoadHits 段")
                }
            }

            override fun onLoadError(
                eventTime: androidx.media3.exoplayer.analytics.AnalyticsListener.EventTime,
                loadEventInfo: androidx.media3.exoplayer.source.LoadEventInfo,
                mediaLoadData: androidx.media3.exoplayer.source.MediaLoadData,
                error: java.io.IOException,
                wasCanceled: Boolean,
            ) {
                loadStartedAt.longValue = 0L
                android.util.Log.w(
                    "LumaPlay",
                    "loadError ${loadEventInfo.loadDurationMs}ms type=${mediaLoadData.dataType} ${error.javaClass.simpleName}: ${error.message} ${loadEventInfo.uri}",
                )
                TvDiag.add(
                    "请求失败",
                    "${loadEventInfo.loadDurationMs}ms ${error.message} ${loadEventInfo.uri.toString().substringBefore('?').take(80)}",
                )
            }

            // 画质档走 GL 调色后要盯这里的掉帧：只在真的丢帧时才回调，日志里没有出现就是 0 丢帧。
            override fun onDroppedVideoFrames(
                eventTime: androidx.media3.exoplayer.analytics.AnalyticsListener.EventTime,
                droppedFrames: Int,
                elapsedMs: Long,
            ) {
                android.util.Log.w(
                    "LumaPlay",
                    "掉帧 $droppedFrames 帧 / ${elapsedMs}ms · picture=${pictureMode.key}",
                )
            }
        }
        player.addAnalyticsListener(analytics)
        onDispose { player.removeAnalyticsListener(analytics) }
    }

    // 监听器必须随换台重建：firstFrameShown / lineIndex 都是按 url remember 的，
    // 旧监听器会抓着上一台的状态对象，导致「换台后起播没被记到、看门狗以为还在上一台」。
    DisposableEffect(player, url, lineIndex) {
        // 这条监听器属于哪一次尝试：旧线路的迟到回调直接忽略，避免连跳两条线。
        val attemptLine = lineIndex
        val listener = object : Player.Listener {
            // 起播只认一次：首帧回调在某些片源上不重复触发，所以 READY / 开始播放也算「起来了」，
            // 否则看门狗会一直以为没出画，测速结果也会把正在播的线路再切一遍。
            fun markStarted(reason: String) {
                if (firstFrameShown) return
                firstFrameShown = true
                decoderRetry = 0
                decoderStuck = false
                // 出画了：这一轮救火结束，下一次卡死重新拿一份 60 秒额度与三轮机会。
                recoverySince = 0L
                cycle = 0
                frozenRescues = 0
                fatalReported = false
                // 只有真的出过画面的线路才配被记住：之前是「换到哪条就记哪条」，
                // 结果刚失败的那条也会被写进记忆，下次又拿它起播，白等一轮。
                onLinePicked?.invoke(preparedLine)
                if (prepareAt > 0L) {
                    val cost = android.os.SystemClock.elapsedRealtime() - prepareAt
                    android.util.Log.i("LumaPlay", "起播 ${cost}ms($reason) · line=$lineIndex · $preparedLine")
                    if (reason == "frame") TvDiag.add("起播", "${cost}ms line=$lineIndex ${preparedLine.take(90)}")
                }
                if (!firstFrameFlag[0]) {
                    firstFrameFlag[0] = true
                    autoRetrying = false
                    stalled = false
                    onFirstFrame?.invoke()
                }
            }

            override fun onIsPlayingChanged(isPlaying: Boolean) {
                playing = isPlaying
                // 画面已经恢复就别继续挂着「播放失败」——有一次失败后重连上的情况。
                if (isPlaying) {
                    error = null
                    stalled = false
                    autoRetrying = false
                    markStarted("playing")
                }
            }

            override fun onPlaybackStateChanged(state: Int) {
                buffering = state == Player.STATE_BUFFERING
                // 点播播完：先给 6 秒倒计时（能取消），没有下一集才交给外层收尾。
                if (state == Player.STATE_ENDED && !isLive) {
                    if (nextEpisodeLabel != null && onPlayNext != null) {
                        if (nextCountdown == 0) nextCountdown = 6
                    } else {
                        endedCb?.invoke()
                    }
                }
                // 卡顿监控：首帧之后每一次「播着播着又缓冲」都记一笔，并写出持续了多久。
                if (state == Player.STATE_BUFFERING && firstFrameShown && bufferSince == 0L) {
                    bufferSince = android.os.SystemClock.elapsedRealtime()
                }
                if (state == Player.STATE_READY && bufferSince > 0L) {
                    val nowAt = android.os.SystemClock.elapsedRealtime()
                    val cost = nowAt - bufferSince
                    bufferSince = 0L
                    rebuffers += 1
                    android.util.Log.i("LumaPlay", "卡顿 #$rebuffers · ${cost}ms · line=$lineIndex · $url")
                    TvDiag.add("卡顿", "#$rebuffers ${cost}ms line=$lineIndex ${url.substringBefore('?').take(80)}")
                    // 线路通、但分片吐得很慢（实测有一条分片下了 23 秒）：窗口内真卡几次才换线。
                    // 2026-12-12 调松：原来直播 60 秒内卡 2 次就换，电视上「卡两下」太常见了
                    // （换台后的追帧、家宽抖动、台里插广告切流都会顿一下），用户反馈「未免也太狠」。
                    // 现在：单次卡顿要 ≥2 秒才算数，120 秒窗口内累计 3 次才换，且必须已经稳定看了 45 秒，
                    // 避免刚起播还没站稳就判死一条线。每台仍只换一次。
                    val slowCostMs = if (isLive) 2_000L else 1_500L
                    val slowWindowMs = if (isLive) 120_000L else 90_000L
                    val slowHitsLimit = if (isLive) 3 else 2
                    val warmUpMs = if (isLive) 45_000L else 0L
                    if (cost >= slowCostMs) {
                        if (nowAt - slowWindowAt > slowWindowMs) {
                            slowWindowAt = nowAt
                            slowHits = 0
                        }
                        slowHits += 1
                        if (!slowSwitched && slowHits >= slowHitsLimit &&
                            nowAt - channelStartedAt >= warmUpMs
                        ) {
                            slowSwitched = true
                            val bad = lineUrls.getOrNull(lineIndex).orEmpty()
                            // 先告诉外层「这条线被弃了」，用户可以在信号源面板里屏蔽它。
                            onSlowLine?.invoke(bad, cost)
                            // 点播只有一条线路时，换线无处可换：重装同一地址只会白丢缓冲、
                            // 把画质重解一遍，卡顿原因一点没变。这里不重播，只把「源偏慢」
                            // 告诉用户（换源面板里切一条更快的），继续播。
                            if (isLive || lineUrls.size > 1) {
                                TvDiag.add("换线", "太慢：${slowWindowMs / 1000} 秒内卡 $slowHits 次")
                                advanceLine("太慢：${slowWindowMs / 1000} 秒内卡 $slowHits 次")
                            } else {
                                TvDiag.add("源太慢", "单线路 · ${slowWindowMs / 1000} 秒内卡 $slowHits 次 · 不重播")
                            }
                        } else if (!isLive && lineUrls.size <= 1 && slowSwitched && !fatalReported && slowHits >= 6) {
                            // 单线路继续卡：别再让用户对着反复缓冲，交给外层自动换源（进度已保）。
                            TvDiag.add("源太慢", "单线路 · ${slowWindowMs / 1000} 秒内卡 $slowHits 次 · 交给换源")
                            progressCb?.invoke(player.currentPosition.coerceAtLeast(0L), duration)
                            fatalReported = true
                            onFatalFailure?.invoke()
                        }
                    }
                }
                if (state == Player.STATE_READY) {
                    error = null
                    stalled = false
                    markStarted("ready")
                }
                android.util.Log.i(
                    "LumaPlay",
                    "state=${stateName(state)} pos=${player.currentPosition} buffering=$buffering line=$lineIndex",
                )
            }

            override fun onVideoSizeChanged(videoSize: androidx.media3.common.VideoSize) {
                android.util.Log.i(
                    "LumaPlay",
                    "video ${videoSize.width}x${videoSize.height} first=${videoSize.width > 0}",
                )
                if (videoSize.width > 0) {
                    videoWidth = videoSize.width
                    videoHeight = videoSize.height
                    onStreamStats?.invoke(
                        videoSize.width,
                        videoSize.height,
                        ((player.videoFormat?.bitrate ?: 0) / 1000).coerceAtLeast(0),
                    )
                }
            }

            override fun onSurfaceSizeChanged(width: Int, height: Int) {
                android.util.Log.i("LumaPlay", "surface ${width}x$height")
            }

            override fun onRenderedFirstFrame() {
                // 到这一刻新的画面才真正压住了 Surface 里上一台的残帧，遮黑可以撤了。
                frameOnScreen = true
                markStarted("frame")
            }

            override fun onTracksChanged(tracks: androidx.media3.common.Tracks) {
                audioTracks = describeAudioTracks(tracks)
                subtitleTracks = describeTextTracks(tracks)
                if (videoWidth > 0) {
                    onStreamStats?.invoke(
                        videoWidth,
                        videoHeight,
                        ((player.videoFormat?.bitrate ?: 0) / 1000).coerceAtLeast(0),
                    )
                }
                android.util.Log.i(
                    "LumaPlay",
                    "tracks=" + tracks.groups.joinToString { group -> "T${group.type}x${group.length}" },
                )
            }

            override fun onPlayerError(failure: androidx.media3.common.PlaybackException) {
                // 旧线路的迟到回调：当前尝试已经换过，忽略，避免看门狗与报错各推进一次。
                if (lineIndex != attemptLine) return
                // 本机 relay 连续取不到分片（多为源已失效 / CDN 404）：撞满 3 次直接判这条线失效。
                // 之前会老老实实跑满三轮重试，每轮还顺手新建一个 relay——快速切台时越试越乱。
                if (isLive && usingRelay) {
                    val chain = generateSequence<Throwable>(failure) { it.cause }
                        .joinToString(" ") { it.message.orEmpty() }
                    if (chain.contains("502") || chain.contains("Response code: 5")) {
                        if (relayFails.incrementAndGet() >= 3) {
                            relayFails.set(0)
                            TvDiag.add("换线", "本机 relay 连续取不到分片 · 判这条线失效")
                            advanceLine("本机 relay 连续 502", dead = true)
                            return
                        }
                    }
                }
                // 解码器起不来 / 解码器查询失败：这台 Realtek 固件的 Surface 偶发失效
                // （`nativeWindowConnect returned an error: Invalid argument (-22)`）。
                // 换线只会再拿一次坏解码器，越换越坏——清掉 Surface、整只播放器重建才是解法。
                // 解码器起不来 / 解码器查询失败 / 解码器运行中报错（MTK 的 AVC 解码器拿到无效
                // Surface 时会在首帧输出阶段报 `Codec reported err 0x80001000`，落到
                // ERROR_CODE_DECODING_FAILED）：这三类都是设备侧问题，换线只会再拿一次坏解码器。
                // 清掉 Surface、整只播放器重建才是解法；两次仍不行再换进程（见下）。
                val decoderInitFailed =
                    failure.errorCode == androidx.media3.common.PlaybackException.ERROR_CODE_DECODER_INIT_FAILED ||
                        failure.errorCode == androidx.media3.common.PlaybackException.ERROR_CODE_DECODER_QUERY_FAILED
                // 运行中解码失败（MTK 拿到坏 Surface 时报 0x80001000，落到 DECODING_FAILED）：
                // 先重建；两次都不行更可能是这一路片源的编码 / 分片有问题，
                // 不能当成「解码器被占满」——设备额度问题该退出重开，片源问题该换线，处理完全不同。
                val decodingFailed =
                    failure.errorCode == androidx.media3.common.PlaybackException.ERROR_CODE_DECODING_FAILED
                if (decoderInitFailed || decodingFailed) {
                    // 已经确认额度用尽：再重建也只会又报一次 -12（还白白多试两轮 1.2 秒），
                    // 停在提示上等用户按 OK（重建一次）或退出重开。
                    if (decoderStuck) {
                        error = DECODER_EXHAUSTED_HINT
                        buffering = false
                        stalled = false
                        autoRetrying = false
                        return
                    }
                    if (decoderRetry < 2) {
                        decoderRetry += 1
                        android.util.Log.w(
                            "LumaPlay",
                            "解码器起不来 ${failure.errorCodeName} · 重建播放器 ${decoderRetry}/2",
                        )
                        TvDiag.add("重连", "解码器起不来，重建播放器 ${decoderRetry}/2")
                        error = null
                        stalled = false
                        buffering = true
                        runCatching { player.clearVideoSurface() }
                        rebuildTick += 1
                        return
                    }
                    if (decodingFailed) {
                        // 两次重建后仍在解码阶段报错：多半是片源编码 / 分片问题，换线而不是宣告设备占满。
                        android.util.Log.e("LumaPlay", "解码失败两次 · 换下一条线")
                        TvDiag.add("换线", "解码失败两次，换下一条线")
                        decoderRetry = 0
                        error = null
                        stalled = false
                        autoRetrying = false
                        advanceLine("解码失败", dead = true)
                        return
                    }
                    // 两次重建都起不来：这台设备的硬解额度已经用完（Sony 一个进程只给两只 AVC 实例，
                    // 4K 台一只就吃满）。继续换线 / 重建只会无限循环，每试一次再占一个句柄。
                    // 系统不让后台拉活，就不自杀进程：留在这一页说清楚，退出重开一次额度就回来了。
                    android.util.Log.e("LumaPlay", "解码器连续起不来")
                    TvDiag.add("重连", "解码器连续起不来，等用户重新打开应用")
                    error = DECODER_EXHAUSTED_HINT
                    buffering = false
                    stalled = false
                    autoRetrying = false
                    // 这是整台设备的硬解额度和进程状态问题，跟这个台、这条线都无关：
                    // 绝不能报 onFatalFailure（那会让直播侧 recordFailure，连续删掉好几个台）。
                    decoderStuck = true
                    fatalReported = true
                    return
                }
                // 直播缓冲落到窗口外：先回直播边缘；短时间连续三次说明这条线路追不上，换源。
                if (failure.errorCode == androidx.media3.common.PlaybackException.ERROR_CODE_BEHIND_LIVE_WINDOW) {
                    val nowAt = android.os.SystemClock.elapsedRealtime()
                    liveWindowHits = if (nowAt - lastLiveWindowAt > 45_000L) 1 else liveWindowHits + 1
                    lastLiveWindowAt = nowAt
                    if (liveWindowHits >= 3) {
                        liveWindowHits = 0
                        advanceLine("直播窗口落后")
                    } else {
                        runCatching {
                            player.seekToDefaultPosition()
                            player.prepare()
                            player.play()
                        }
                    }
                    error = null
                    return
                }
                // 401 / 403 / 404 说明这条线路本身没了（实测有的源上游一失效就整站 403），
                // 在同一条线上重连只会把两三秒耗光，直接换线。
                if (failure.errorCode == androidx.media3.common.PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS ||
                    failure.errorCode == androidx.media3.common.PlaybackException.ERROR_CODE_IO_FILE_NOT_FOUND
                ) {
                    lineRetries = 2
                }
                // 已经在播的台遇到一次瞬时错误（503 / 掐连接 / 分片缺失）：
                // 先在同一条线路上悄悄重连，最多 2 次；不要立刻换线——换线会重建解码器，
                // 用户看到的就是「播一下卡一下」。
                if (firstFrameShown && lineRetries < 2) {
                    lineRetries += 1
                    // 同线重连也会重建播放器：占住重连窗口，别让看门狗同时换线。
                    lastAdvanceAt.longValue = android.os.SystemClock.elapsedRealtime()
                    error = null
                    stalled = false
                    autoRetrying = true
                    android.util.Log.i("LumaPlay", "同线重连 ${lineRetries}/2 · line=$lineIndex")
                    retryTick += 1
                    return
                }
                // 直播：进入和看门狗同一个换线出口（单轮 3 次 / 60 秒后判死）。
                if (isLive) {
                    error = null
                    stalled = false
                    advanceLine("播放器报错")
                    return
                }
                if (lineIndex < lineUrls.lastIndex) {
                    // 这条线路挂了（404 / 超时 / 格式不对）：直接换下一条重试，不让用户看到报错。
                    lineIndex += 1
                    error = null
                    return
                }
                // 全部线路都失败：别急着判死。这一轮救火最多再来三轮（每轮之间歇 1.2 秒），
                // 60 秒内都算「还在救」；仍不行才把「线路都不通」摆到用户面前。
                if (recoverySince == 0L) recoverySince = android.os.SystemClock.elapsedRealtime()
                val recoveryElapsed = android.os.SystemClock.elapsedRealtime() - recoverySince
                // 直播容忍长一点（源抖一抖还会回来）；点播本身起播就要 4~7 秒（含 relay 拉清单），
                // 20 秒还起不来才交给外层换源，别让用户对着黑屏干等却又没等够。
                val recoveryWindow = if (isLive) 60_000L else 20_000L
                val recoveryRounds = if (isLive) 3 else 1
                if (cycle < recoveryRounds && recoveryElapsed < recoveryWindow) {
                    cycle += 1
                    autoRetrying = true
                    error = null
                    stalled = false
                    lineIndex = 0
                    retryTick += 1
                } else {
                    // 源侧的英文报错（Response code: 403）对用户没意义，换成人话。
                    error = if (isLive) "这个台的线路暂时都不通 · 按 OK 重试" else "这条片源暂时不通 · 按 OK 重试或返回换源"
                    buffering = false
                    autoRetrying = false
                    if (!fatalReported) {
                        fatalReported = true
                        onFatalFailure?.invoke()
                    }
                }
            }
        }
        player.addListener(listener)
        onDispose { player.removeListener(listener) }
    }

    // 观感页要「正在播的那一帧」：这里只负责在有人请求时抓一次，平时不产生开销。
    LaunchedEffect(player) {
        while (true) {
            delay(500)
            if (!TvFrameCache.consumeRequest()) continue
            if (!firstFrameShown) continue
            val surface = playerViewHolder[0]?.videoSurfaceView as? android.view.SurfaceView ?: continue
            TvFrameCache.capture(surface)
        }
    }
    // 每台出画后补抓一帧：用户点开「观感」时已经有实拍帧，不用当场等一次抓取。
    LaunchedEffect(firstFrameShown, url) {
        if (!firstFrameShown) return@LaunchedEffect
        delay(1_200)
        val surface = playerViewHolder[0]?.videoSurfaceView as? android.view.SurfaceView ?: return@LaunchedEffect
        TvFrameCache.capture(surface)
    }

    // 播放器的生命周期只跟 player 走：换台只是换监听器，绝不能把播放器本身释放掉。
    // 释放统一由重建块（先 release 旧的再建新的）和离开播放层的 DisposableEffect 负责，
    // 这里只记一笔：同一只播放器被 release 两次会让 MTK 的解码器状态变脏。
    DisposableEffect(player) {
        onDispose {
            android.util.Log.i("LumaPlay", "播放器退出使用 id=${System.identityHashCode(player)}")
        }
    }

    // 离开播放层时补报一次进度：回看续看不丢最后 15 秒。
    DisposableEffect(player, url) {
        onDispose {
            val total = player.duration.takeIf { it != C.TIME_UNSET } ?: 0L
            if (total > 0L) {
                runCatching { progressCb?.invoke(player.currentPosition.coerceAtLeast(0L), total) }
            }
        }
    }

    // 按主页键 / 切走：这台机器的音频不会自己停，必须显式停掉，把解码器与音频焦点还回去；
    // 回到前台再续播，用户看到的还是同一个台。
    val lifecycleOwner = androidx.compose.ui.platform.LocalLifecycleOwner.current
    DisposableEffect(player, lifecycleOwner) {
        var resumeOnReturn = false
        val observer = androidx.lifecycle.LifecycleEventObserver { _, event ->
            when (event) {
                androidx.lifecycle.Lifecycle.Event.ON_STOP -> {
                    resumeOnReturn = player.playWhenReady && !pausedByUser
                    android.util.Log.i(
                        "LumaPlay",
                        "ON_STOP id=${System.identityHashCode(player)} resume=$resumeOnReturn " +
                            "state=${stateName(player.playbackState)}",
                    )
                    runCatching {
                        player.pause()
                        player.stop()
                    }
                }

                androidx.lifecycle.Lifecycle.Event.ON_START -> {
                    android.util.Log.i(
                        "LumaPlay",
                        "ON_START id=${System.identityHashCode(player)} resume=$resumeOnReturn " +
                            "state=${stateName(player.playbackState)}",
                    )
                    if (resumeOnReturn) {
                        resumeOnReturn = false
                        runCatching {
                            player.prepare()
                            player.play()
                        }
                    }
                }

                else -> Unit
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }

    var lastProgressAt by remember(url) { mutableLongStateOf(0L) }

    // 跟着 player 实例走：直播 ↔ 回看会换一只播放器，用 Unit 会一直轮询旧实例，
    // 控制条上的时间就停在换台前那一帧（直播窗口 30 秒、位置 0:19）。
    LaunchedEffect(player) {
        while (true) {
            position = player.currentPosition.coerceAtLeast(0L)
            buffered = player.bufferedPosition.coerceAtLeast(0L)
            val total = player.duration
            duration = if (total == C.TIME_UNSET) 0L else total.coerceAtLeast(0L)
            // 续播 / 换线续接：等真正 READY 再跳，起播阶段 seek 会被播放器忽略。
            if (!resumeApplied && resumeTarget > 5_000L && duration > 0L &&
                player.playbackState == Player.STATE_READY
            ) {
                player.seekTo(resumeTarget)
                resumeApplied = true
                if (!isLive) android.util.Log.i("LumaPlay", "续接 ${resumeTarget}ms · line=$lineIndex")
            }
            val nowAt = android.os.SystemClock.elapsedRealtime()
            if (duration > 0L && nowAt - lastProgressAt >= 15_000L) {
                lastProgressAt = nowAt
                progressCb?.invoke(position, duration)
            }
            delay(500)
        }
    }

    // 关键：控制条收起后必须把焦点交还给播放层自身，否则遥控按键会全部丢失。
    // inputEnabled 由外层弹层控制：弹层关掉后必须把焦点抢回来。
    LaunchedEffect(controls, inputEnabled, showAudio, panel) {
        if (!inputEnabled) {
            controls = false
            return@LaunchedEffect
        }
        if (showAudio) {
            controls = false
            return@LaunchedEffect
        }
        if (panel != null) return@LaunchedEffect
        runCatching { playerFocus.requestFocus() }
    }

    // 播放层挂载时先拿到焦点：直播冷启动会先显示「加载中」分支，
// 播放器是后挂载的，之前那个 focus effect 不会重跑，导致第一下按键被焦点搜索吃掉。
    LaunchedEffect(player) {
        delay(180)
        if (inputEnabled && !showAudio) runCatching { playerFocus.requestFocus() }
    }

    // 焦点自愈：面板关掉、换台重建播放器、退出音效面板之后，播放层都可能没拿回焦点，
    // 用户看到的就是「返回不好使、按键全丢」。盯着 hasFocus，没有就反复要，拿到为止。
    LaunchedEffect(inputEnabled, playerHasFocus, showAudio, showSubtitle, panel) {
        if (!inputEnabled || showAudio || showSubtitle || panel != null || playerHasFocus) {
            return@LaunchedEffect
        }
        repeat(12) {
            if (playerHasFocus) return@LaunchedEffect
            runCatching { playerFocus.requestFocus() }
            delay(120)
        }
    }

    // 音效面板优先吃掉返回键。
    BackHandler(enabled = showAudio) { showAudio = false }
    BackHandler(enabled = showSubtitle) { showSubtitle = false }

    // 任何操作都重置 6.5s 自动收起计时；悬浮面板打开时不计时。
    LaunchedEffect(controls, interactionTick, panel) {
        if (controls && panel == null) {
            delay(6500)
            controls = false
        }
    }

    // 收起 OSD 时把帧预览一起收掉，别留一张旧画面挂在屏幕上。
    LaunchedEffect(controls) {
        if (!controls) {
            previewAt = -1L
            previewFrame = null
        }
    }

    // 播完的下一集倒计时：每秒减一，归零就交给外层切集；按 OK / 返回都会把它清零。
    LaunchedEffect(nextCountdown) {
        if (nextCountdown <= 0) return@LaunchedEffect
        delay(1_000)
        val left = nextCountdown - 1
        if (left > 0) {
            nextCountdown = left
        } else {
            nextCountdown = 0
            onPlayNext?.invoke()
        }
    }

    // 外层收藏状态变了（在详情页收藏过）就同步过来。
    LaunchedEffect(favorite) { favoriteNow = favorite }

    // 拖动进度后抓一帧做预览：等画面真的落到目标位置再抓，否则拿到的是上一帧。
    LaunchedEffect(previewAt) {
        if (previewAt < 0L) return@LaunchedEffect
        delay(520)
        val surface = playerViewHolder[0]?.videoSurfaceView as? android.view.SurfaceView
        if (surface != null) {
            TvFrameCache.captureScaled(surface, 480) { shot -> if (shot != null) previewFrame = shot }
        }
        delay(2_600)
        previewAt = -1L
        previewFrame = null
    }

    // 按住左右：重复按键按阶梯放大步长（10 → 20 → 40 → 80 秒）。
    fun stepFor(repeat: Int): Long = when {
        repeat <= 0 -> 10_000L
        repeat <= 3 -> 20_000L
        repeat <= 7 -> 40_000L
        else -> 80_000L
    }

    // 遥控器长按没有现成的 repeatCount 可用：自己按时间间隔数重复次数，
    // 400ms 内连按算「一直按着」，超过就重置回 10 秒一档。
    var seekRepeat by remember { mutableIntStateOf(0) }
    var seekRepeatAt by remember { mutableLongStateOf(0L) }
    fun nextSeekRepeat(): Int {
        val now = System.currentTimeMillis()
        seekRepeat = if (now - seekRepeatAt <= 400L) seekRepeat + 1 else 0
        seekRepeatAt = now
        return seekRepeat
    }

    fun seekBy(deltaMs: Long) {
        val base = player.currentPosition.coerceAtLeast(0L)
        val total = duration
        val target = if (total > 0L) (base + deltaMs).coerceIn(0L, total) else (base + deltaMs).coerceAtLeast(0L)
        runCatching { player.seekTo(target) }
        position = target
        previewAt = target
        previewDelta = deltaMs
        if (!controls) controls = true
        osdZone = 0
        runCatching { playerFocus.requestFocus() }
    }

    // 换源面板的行内容：正在用的那条永不折叠，否则「只看可用」会把当前线路一起藏掉。
    val shownSources = if (!sourceOnlyUsable) vodSources
    else vodSources.filter { !it.weak || it.selected }.ifEmpty { vodSources }

    fun openPanel(target: VodPanel) {
        when (target) {
            VodPanel.Episodes -> episodeCursor =
                (vodEpisodeIndex - 1).coerceIn(0, vodEpisodes.lastIndex.coerceAtLeast(0))

            VodPanel.Sources -> {
                sourceRow = 1
                sourceCursor = shownSources.indexOfFirst { it.selected }.coerceAtLeast(0)
            }
            VodPanel.Info -> infoAction = 0
            // 落在当前音效档上，接着往右就是四项听感增强。
            VodPanel.Audio -> audioCursor = TvSoundMode.entries.indexOf(soundMode).coerceAtLeast(0)
        }
        panel = target
        interactionTick++
    }

    // 组合按钮按「日常操作频率」排：选集 → 倍速 → 字幕 → 切源 → 详情 → 画面 → 音效 → 返回。
    // 不再分主次两区，整排从左侧时间码后面开始，视线一路向右，不用来回找。
    val osdActions: List<OsdActionSpec> = buildList {
        // 回看是点播壳，但用户心里还在「看电视」：回直播要能一眼找到，
        // 放在最左边，和右上角的「返回」互不冲突。
        if (onBackToLive != null) {
            add(
                OsdActionSpec("返回直播", Icons.Outlined.LiveTv) {
                    controls = false
                    onBackToLive?.invoke()
                },
            )
        }
        if (onPickEpisode != null && vodEpisodes.isNotEmpty()) {
            add(OsdActionSpec("选集", Icons.Outlined.VideoLibrary) { openPanel(VodPanel.Episodes) })
        }
        add(OsdActionSpec(speedLabel(speed), Icons.Outlined.Speed) { speed = nextSpeed(speed) })
        // 字幕：开面板选轨（关闭 / 内嵌字幕轨），不再只是一个开关。
        add(
            OsdActionSpec(
                "字幕",
                if (subtitleOn) Icons.Outlined.Subtitles else Icons.Outlined.SubtitlesOff,
            ) { showSubtitle = true },
        )
        // 片头 / 片尾：只在对应窗口里出现，避免整排按钮平时被撑长。
        if (!isLive && duration > 10 * 60_000L && position in 5_000L..100_000L) {
            add(
                OsdActionSpec("跳过片头", Icons.Outlined.FastForward) {
                    runCatching { player.seekTo(100_000L) }
                    controls = false
                },
            )
        }
        if (!isLive && duration > 5 * 60_000L && position > duration - 150_000L) {
            add(
                OsdActionSpec("跳过片尾", Icons.Outlined.SkipNext) {
                    nextCountdown = 0
                    if (onPlayNext != null) onPlayNext?.invoke() else endedCb?.invoke()
                    controls = false
                },
            )
        }
        if (onPickSource != null) {
            add(OsdActionSpec("切源", Icons.Outlined.SwapHoriz) { openPanel(VodPanel.Sources) })
        }
        if (vodCover != null || vodSynopsis.isNotBlank() || vodFacts.isNotEmpty()) {
            add(OsdActionSpec("详情", Icons.Outlined.Info) { openPanel(VodPanel.Info) })
        }
        add(
            OsdActionSpec(
                when (resizeMode) {
                    AspectRatioFrameLayout.RESIZE_MODE_ZOOM -> "铺满"
                    AspectRatioFrameLayout.RESIZE_MODE_FILL -> "拉伸"
                    else -> "适应"
                },
                Icons.Outlined.AspectRatio,
            ) {
                resizeMode = when (resizeMode) {
                    AspectRatioFrameLayout.RESIZE_MODE_FIT -> AspectRatioFrameLayout.RESIZE_MODE_ZOOM
                    AspectRatioFrameLayout.RESIZE_MODE_ZOOM -> AspectRatioFrameLayout.RESIZE_MODE_FILL
                    else -> AspectRatioFrameLayout.RESIZE_MODE_FIT
                }
                onPictureFitChange?.invoke(resizeModeFit(resizeMode))
                prefs.pictureFit = resizeModeFit(resizeMode)
            },
        )
        add(OsdActionSpec("音效", Icons.Outlined.VolumeUp) {
            // 点播：底部「音效」面板（摆位图 + 三档 + 四项增强）；直播仍用右侧快速抽屉。
            if (isLive) showAudio = true else openPanel(VodPanel.Audio)
        })
    }

    // 选集数据异步到，按钮个数会变：让光标永远落在有效范围内。
    LaunchedEffect(osdActions.size) {
        osdIndex = osdIndex.coerceIn(0, (osdActions.size - 1).coerceAtLeast(0))
    }

    // 悬浮面板的按键：返回先收面板；OK 执行当前项。
    fun handlePanelKey(event: KeyEvent): Boolean {
        val current = panel ?: return false
        when (current) {
            VodPanel.Episodes -> {
                val total = vodEpisodes.size
                when (event.key) {
                    Key.Back -> panel = null
                    Key.DirectionLeft -> if (total > 0) episodeCursor = (episodeCursor - 1).coerceAtLeast(0)
                    Key.DirectionRight -> if (total > 0) episodeCursor = (episodeCursor + 1).coerceAtMost(total - 1)
                    Key.DirectionUp -> if (total > 0) episodeCursor = (episodeCursor - EP_COLUMNS).coerceAtLeast(0)
                    Key.DirectionDown -> if (total > 0) episodeCursor = (episodeCursor + EP_COLUMNS).coerceAtMost(total - 1)
                    Key.DirectionCenter, Key.Enter -> {
                        panel = null
                        controls = false
                        if (total > 0) onPickEpisode?.invoke(episodeCursor + 1, position, duration)
                    }

                    else -> Unit
                }
            }

            VodPanel.Info -> {
                when (event.key) {
                    Key.Back -> panel = null
                    Key.DirectionLeft, Key.DirectionRight -> infoAction = 1 - infoAction
                    Key.DirectionCenter, Key.Enter -> {
                        if (infoAction == 0) {
                            favoriteNow = onToggleFavorite?.invoke() ?: favoriteNow
                        } else {
                            runCatching { player.seekTo(0L) }
                            player.play()
                            panel = null
                            controls = false
                        }
                    }

                    else -> Unit
                }
            }

            VodPanel.Sources -> {
                when (event.key) {
                    Key.Back -> panel = null
                    // 上行是「只看可用 / 一键最优」两颗开关，下行是线路卡片。
                    Key.DirectionUp -> sourceRow = 0
                    Key.DirectionDown -> sourceRow = 1

                    Key.DirectionLeft -> if (sourceRow == 0) {
                        sourceSwitch = (sourceSwitch - 1).coerceAtLeast(0)
                    } else {
                        sourceCursor = (sourceCursor - 1).coerceAtLeast(0)
                    }

                    Key.DirectionRight -> if (sourceRow == 0) {
                        sourceSwitch = (sourceSwitch + 1).coerceAtMost(1)
                    } else {
                        sourceCursor = (sourceCursor + 1).coerceAtMost(shownSources.lastIndex.coerceAtLeast(0))
                    }

                    Key.DirectionCenter, Key.Enter -> {
                        if (sourceRow == 0) {
                            if (sourceSwitch == 0) {
                                // 切筛选后列表立刻变：灯灭的同时把光标落到正在用的那条，
                                // 不让「列表变短了但光标还停在原地」这种错位发生。
                                val next = if (sourceOnlyUsable) vodSources
                                else vodSources.filter { !it.weak || it.selected }.ifEmpty { vodSources }
                                sourceOnlyUsable = !sourceOnlyUsable
                                sourceRow = 1
                                sourceCursor = next.indexOfFirst { it.selected }.coerceAtLeast(0)
                            } else {
                                val best = shownSources.indexOfFirst { it.best }
                                if (best >= 0) {
                                    sourceCursor = best
                                    sourceRow = 1
                                }
                            }
                        } else {
                            val picked = shownSources.getOrNull(sourceCursor)
                            panel = null
                            controls = false
                            if (picked != null && !picked.selected) {
                                onPickSource?.invoke(picked.id, position, duration)
                            }
                        }
                    }

                    else -> Unit
                }
            }

            // 音效面板：上排三档音效，下排四项听感增强；换档后摆位图立刻跟着变，面板不关。
            VodPanel.Audio -> {
                when (event.key) {
                    Key.Back -> panel = null
                    Key.DirectionUp -> audioCursor = when {
                        audioCursor <= 2 -> (audioCursor - 1).coerceAtLeast(0)
                        audioCursor <= 4 -> 2
                        else -> audioCursor - 2
                    }

                    Key.DirectionDown -> audioCursor = when {
                        audioCursor <= 1 -> audioCursor + 1
                        audioCursor == 2 -> 3
                        audioCursor <= 4 -> audioCursor + 2
                        else -> audioCursor
                    }

                    // 听感增强是两列：左列（3、5）停住，右列（4、6）回到左边。
                    Key.DirectionLeft -> if (audioCursor >= 3 && audioCursor % 2 == 0) audioCursor -= 1
                    Key.DirectionRight -> if (audioCursor in 3..4) audioCursor = 4
                    Key.DirectionCenter, Key.Enter -> when (audioCursor) {
                        in 0..2 -> {
                            val picked = TvSoundMode.entries[audioCursor]
                            soundMode = picked
                            prefs.soundMode = picked
                            onSoundModeChange?.invoke(picked)
                        }

                        3 -> { speechBoost = !speechBoost; prefs.soundSpeechBoost = speechBoost }
                        4 -> { loudnessOn = !loudnessOn; prefs.soundLoudness = loudnessOn }
                        5 -> { bassOn = !bassOn; prefs.soundBass = bassOn }
                        else -> { nightOn = !nightOn; prefs.soundNight = nightOn }
                    }

                    else -> Unit
                }
            }
        }
        return true
    }

    Box(
        Modifier
            .fillMaxSize()
            .background(Color.Black)
            .focusRequester(playerFocus)
            .onFocusChanged { playerHasFocus = it.isFocused }
            .onPreviewKeyEvent { event ->
                if (!inputEnabled) return@onPreviewKeyEvent false
                if (showAudio) return@onPreviewKeyEvent false
                if (showSubtitle) return@onPreviewKeyEvent false
                if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                interactionTick++
                // 下一集倒计时：OK 立刻播、返回取消，其它键先取消倒计时再照常执行。
                if (nextCountdown > 0) {
                    when (event.key) {
                        Key.DirectionCenter, Key.Enter -> {
                            nextCountdown = 0
                            onPlayNext?.invoke()
                            return@onPreviewKeyEvent true
                        }
                        Key.Back -> {
                            nextCountdown = 0
                            return@onPreviewKeyEvent true
                        }
                        else -> nextCountdown = 0
                    }
                }
                // 播放失败 / 卡住：OK 重试，← 换源，↑↓ 换台，不让用户只剩退出重进。
                if (error != null || stalled) {
                    when (event.key) {
                        Key.DirectionCenter, Key.Enter -> retry()
                        Key.DirectionLeft -> onShowChannels?.invoke()
                        Key.DirectionRight -> (onShowSignal ?: onShowChannels)?.invoke()
                        Key.DirectionUp -> onChannelUp?.invoke()
                        Key.DirectionDown -> onChannelDown?.invoke()
                        Key.Back -> onBack()
                        // 播放失败页上按到搜索 / 语音键也不能把画面切走：这里一并吃掉。
                        else -> {
                            if (keymap[event.key.nativeKeyCode] == TvKeyAction.Search) {
                                return@onPreviewKeyEvent true
                            }
                            return@onPreviewKeyEvent false
                        }
                    }
                    return@onPreviewKeyEvent true
                }
                val native = event.key.nativeKeyCode
                if (onNumber != null && native in 7..16) {
                    onNumber(native - 7)
                    return@onPreviewKeyEvent true
                }
                // 菜单键固定是「我的」入口：它是导航键，不参与改键。
                if (native == 82) {
                    onOpenSettings?.invoke() ?: run { controls = true }
                    return@onPreviewKeyEvent true
                }
                // 键位可改：动作 → 键码存在本机（「我的 · 遥控器快捷键」里能换），
                // 这里只按动作分发；老遥控器的同义键（87 / 126 / 172 …）由 TvKeymap 兜底。
                val consumed = when (keymap[native]) {
                    TvKeyAction.NextChannel -> {
                        if (isLive) onChannelDown?.invoke() else controls = true
                        true
                    }
                    TvKeyAction.PrevChannel -> {
                        if (isLive) onChannelUp?.invoke() else controls = true
                        true
                    }
                    TvKeyAction.PlayPause -> {
                        // 时移已去掉：直播按暂停不再冻住画面（冻住后没有进度条/回直播，只会让人以为卡死）。
                        if (isLive) {
                            android.widget.Toast.makeText(
                                context,
                                "直播不支持暂停 · 回看请按 OK 打开节目导航",
                                android.widget.Toast.LENGTH_SHORT,
                            ).show()
                        } else if (native == 127) {
                            // 媒体「暂停」键：不管是哪个键位绑过来的，按下就是停。
                            player.pause()
                            pausedByUser = true
                            controls = true
                        } else if (native == 126) {
                            // 媒体「播放」键：按下就是继续。
                            player.play()
                            pausedByUser = false
                            controls = true
                        } else if (player.isPlaying) {
                            player.pause()
                            pausedByUser = true
                            controls = true
                        } else {
                            player.play()
                            pausedByUser = false
                            controls = true
                        }
                        true
                    }
                    TvKeyAction.Stop -> {
                        if (isLive) {
                            // 直播没有「停止」，把它接到直播中心，避免这个键变成死键。
                            onShowChannels?.invoke()
                        } else {
                            onBackToLive?.invoke() ?: onBack()
                        }
                        true
                    }
                    TvKeyAction.Signal -> {
                        // 信息键也走「切换线路」面板：和右键同一个入口，OK 已经独占节目导航。
                        if (onShowSignal != null) onShowSignal() else controls = true
                        true
                    }
                    TvKeyAction.Audio -> {
                        if (isLive) showAudio = true else openPanel(VodPanel.Audio)
                        true
                    }
                    TvKeyAction.Record -> {
                        onRecord?.invoke() ?: run { controls = true }
                        true
                    }
                    // KEYCODE_LAST_CHANNEL：少数遥控器有「上一频道」专用键。
                    TvKeyAction.LastChannel -> {
                        if (isLive) onLastChannel?.invoke()
                        true
                    }
                    TvKeyAction.SeekBack -> {
                        if (!isLive) {
                            if (panel != null) handlePanelKey(event) else seekBy(-10_000L)
                        } else {
                            onPreviousProgram?.invoke()
                        }
                        true
                    }
                    TvKeyAction.SeekForward -> {
                        if (!isLive) {
                            if (panel != null) handlePanelKey(event) else seekBy(10_000L)
                        }
                        true
                    }
                    TvKeyAction.Search -> {
                        // 播放层不再打开搜索：这颗键常和遥控器上的语音键共用，
                        // 一按就把正在看的画面切走，代价太大。要搜索先按返回回到片单 / 直播页。
                        android.widget.Toast.makeText(
                            context,
                            "播放中不打开搜索 · 按返回后再搜",
                            android.widget.Toast.LENGTH_SHORT,
                        ).show()
                        true
                    }
                    null -> false
                }
                if (consumed) return@onPreviewKeyEvent true
                if (!isLive) {
                    // 悬浮面板优先接管方向键与 OK；返回先收面板，再退出播放。
                    if (panel != null) return@onPreviewKeyEvent handlePanelKey(event)
                    when (event.key) {
                        // 点播的返回就是返回：不再「先收控制条」，遥控按一下就退出播放层。
                        Key.Back -> {
                            onBack()
                            true
                        }

                        Key.DirectionCenter, Key.Enter -> {
                            when {
                                !controls -> { controls = true; osdZone = 0 }
                                osdZone == 0 -> if (player.isPlaying) player.pause() else player.play()
                                else -> osdActions.getOrNull(osdIndex)?.activate?.invoke()
                            }
                            true
                        }

                        Key.DirectionUp -> {
                            when {
                                !controls -> { controls = true; osdZone = 0 }
                                osdZone == 1 -> osdZone = 0
                                else -> controls = false
                            }
                            true
                        }

                        Key.DirectionDown -> {
                            // 按下先打开 OSD，焦点落在进度条上（左右即可快进快退）；
                            // 再按一下才把焦点挪到组合按钮。
                            if (!controls) {
                                controls = true
                                osdZone = 0
                            } else if (osdZone == 0) {
                                osdZone = 1
                            }
                            true
                        }

                        Key.DirectionLeft -> {
                            if (controls && osdZone == 1) {
                                osdIndex = (osdIndex - 1).coerceAtLeast(0)
                            } else {
                                seekBy(-stepFor(nextSeekRepeat()))
                            }
                            true
                        }

                        Key.DirectionRight -> {
                            if (controls && osdZone == 1) {
                                osdIndex = (osdIndex + 1).coerceAtMost((osdActions.size - 1).coerceAtLeast(0))
                            } else {
                                seekBy(stepFor(nextSeekRepeat()))
                            }
                            true
                        }

                        else -> false
                    }
                } else {
                    when (event.key) {
                        Key.Back -> {
                            if (controls) {
                                controls = false
                            } else {
                                onBack()
                            }
                            true
                        }

                        Key.DirectionCenter, Key.Enter -> {
                            // 直播的 OK = 节目导航：当前台整天排期 + 此刻在播 + 回看/预约都在这一层，
                            // 独立的节目单已经合并进来，不再单独开一个只会看时间的面板。
                            (onShowTonight ?: onShowChannels)?.invoke() ?: run { controls = true }
                            true
                        }

                        Key.DirectionUp -> {
                            // 长按上键 = 回到上一个台；只按一下仍是上一台。
                            val repeat = event.nativeKeyEvent.repeatCount
                            when {
                                repeat == 0 -> onChannelUp?.invoke()
                                repeat == 1 -> onLastChannel?.invoke()
                                // 继续按住不再触发，避免在几十个台之间来回跳。
                                else -> Unit
                            }
                            true
                        }

                        Key.DirectionDown -> {
                            onChannelDown?.invoke()
                            true
                        }

                        Key.DirectionLeft -> {
                            onShowChannels?.invoke() ?: run { controls = true }
                            true
                        }

                        Key.DirectionRight -> {
                            // 右键：打开切换线路面板；面板已打开时右键交给面板做「快速换下一条线」，
                            // 这里只处理第一次按下，按住产生的重复键不再反复重开面板。
                            if (event.nativeKeyEvent.repeatCount == 0) {
                                (onShowSignal ?: onShowChannels)?.invoke() ?: run { controls = true }
                            }
                            true
                        }

                        else -> false
                    }
                }
            }
            // 面板 / 退出页打开时不再让播放层可聚焦：否则方向键会把焦点从面板底部「走到」背后的
            // 播放层上，用户看到的就是「按着按着焦点没了」。
            .then(if (inputEnabled) Modifier.focusable() else Modifier),
    ) {
        // 过扫描：电视会吃掉边缘，94–100% 可调。播放层与冻结帧必须用同一档缩放，
        // 否则换台瞬间两张画面会错位。
        val overscan = (scalePercent / 100f).coerceIn(0.9f, 1f)
        AndroidView(
            factory = { ctx ->
                PlayerView(ctx).apply {
                    useController = false
                    resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
                    setShutterBackgroundColor(android.graphics.Color.BLACK)
                    // 直播：换台时用不透明的台卡整屏盖住；播着播着重缓冲则保留当前帧、只挂一颗小胶囊。
                    // 两种情况都别再黑一下，所以这里一律保留内容。点播同理（拖进度不闪）。
                    setKeepContentOnPlayerReset(true)
                    layoutParams = ViewGroup.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT,
                        ViewGroup.LayoutParams.MATCH_PARENT,
                    )
                    this.player = player
                    playerViewHolder[0] = this
                }
            },
            update = { view ->
                view.player = player
                // 只在 Surface 真正可用时才显式交给播放器：SurfaceView 刚挂进 Compose 时
                // holder 还没 surfaceCreated，这时把 Surface 塞给 MediaCodec，MTK 会在
                // 配置输出端口时报 `setPortMode ... DynamicANWBuffer failed(-1010)`，
                // 随后整只 AVC 解码器报 0x80001000（索尼这台实测每次必挂）。
                // 正常时序由 PlayerView 的 surfaceCreated 回调负责绑定。
                (view.videoSurfaceView as? android.view.SurfaceView)?.let { surface ->
                    val valid = runCatching { surface.holder.surface.isValid }.getOrDefault(false)
                    if (valid) {
                        runCatching { player.setVideoSurfaceView(surface) }
                    } else {
                        android.util.Log.i("LumaPlay", "surface 未就绪 · 交给 PlayerView 绑定")
                    }
                }
                view.resizeMode = resizeMode
                view.scaleX = overscan
                view.scaleY = overscan
                // 字幕字号与描边：本地片源的文字字幕跟着变。
                view.subtitleView?.apply {
                    setStyle(
                        androidx.media3.ui.CaptionStyleCompat(
                            android.graphics.Color.WHITE,
                            android.graphics.Color.TRANSPARENT,
                            android.graphics.Color.TRANSPARENT,
                            androidx.media3.ui.CaptionStyleCompat.EDGE_TYPE_OUTLINE,
                            android.graphics.Color.BLACK,
                            null,
                        ),
                    )
                    setFixedTextSize(android.util.TypedValue.COMPLEX_UNIT_SP, subtitleSize.sp)
                }
            },
            modifier = Modifier.fillMaxSize(),
        )

        // 夜间护眼：真实叠在画面上的一层，设置里一改，左边画面立刻变。
        when (nightMode) {
            TvNightMode.Off -> Unit
            // 20% 暖色一层，白墙和肤色会立刻偏暖；35% 黑纱把整体压暗一档。
            TvNightMode.Warm -> Box(Modifier.fillMaxSize().background(Color(0x33FF9A3C)))
            TvNightMode.Dim -> Box(Modifier.fillMaxSize().background(Color(0x59000000)))
        }

        // 换台 / 换线：新流的第一帧还没上屏之前一律遮黑。
        // SurfaceView 在 setKeepContentOnPlayerReset(true) 下会留着上一台的最后一帧，
        // 旧台台标 / 字幕条停在屏上，用户看到的就是「串台」。
        // frameOnScreen 是 remember(url, lineIndex) 的：换台那一帧就同步归零，
        // 只由 onRenderedFirstFrame 撤，不用 firstFrameShown（它在 READY 就置位，太早）。
        if (!frameOnScreen) {
            Box(Modifier.fillMaxSize().background(Color.Black))
        }

        if ((buffering || !frameOnScreen) && error == null && !stalled) {
            when {
                // 已经播着的直播又缓冲：画面留着，正中间挂一颗「缓冲中」。
                isLive -> TvBufferingPill(
                    retrying = autoRetrying,
                    modifier = Modifier.align(Alignment.Center),
                )
                else -> TvProjectorLoading(
                    title = title,
                    subtitle = subtitle,
                    retrying = autoRetrying,
                    modifier = Modifier.align(Alignment.Center),
                )
            }
        }

        if (stalled && error == null) {
            Column(
                Modifier
                    .align(Alignment.Center)
                    .clip(RoundedCornerShape(12.dp))
                    .background(Color(0xCC000000))
                    .padding(horizontal = 24.dp, vertical = 18.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Text(
                    if (autoRetrying) "正在自动重连" else "画面卡住了",
                    fontSize = 15.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = Color.White,
                )
                Text(
                    "OK 重试 · → 切换线路 · ← 频道 · ↑↓ 换台",
                    fontSize = 11.sp,
                    color = Color(0xB3FFFFFF),
                    modifier = Modifier.padding(top = 8.dp),
                )
            }
        }

        error?.let { message ->
            Column(
                Modifier.align(Alignment.Center).padding(32.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Text("播放失败", fontSize = 16.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
                Text(message, fontSize = 12.sp, color = Color(0x99FFFFFF), modifier = Modifier.padding(top = 8.dp))
                Text(
                    "OK 重试 · → 切换线路 · ↑↓ 换台",
                    fontSize = 11.sp,
                    color = Color(0x66FFFFFF),
                    modifier = Modifier.padding(top = 14.dp),
                )
            }
        }

        // 下一集倒计时：不打断画面，右下角一张小卡；OK 立刻播，返回取消。
        if (nextCountdown > 0 && nextEpisodeLabel != null) {
            Column(
                Modifier
                    .align(Alignment.BottomEnd)
                    .padding(end = 48.dp, bottom = 168.dp)
                    .clip(RoundedCornerShape(12.dp))
                    .background(Color(0xE6101218))
                    .border(1.dp, Color(0x33FFFFFF), RoundedCornerShape(12.dp))
                    .padding(horizontal = 18.dp, vertical = 13.dp),
            ) {
                Text("即将播放下一集", fontSize = 10.sp, color = Color(0x99FFFFFF))
                Text(
                    nextEpisodeLabel,
                    fontSize = 14.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = Color.White,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.padding(top = 2.dp),
                )
                Text(
                    "$nextCountdown 秒后自动播放 · OK 立即 · 返回取消",
                    fontSize = 10.sp,
                    color = palette.accent,
                    modifier = Modifier.padding(top = 5.dp),
                )
            }
        }

        // 点播壳：进度条 + 组合按钮 + 选集 / 详情 / 切源浮层。
        if (!isLive) {
            VodOverlay(
                controls = controls,
                panel = panel,
                title = title,
                subtitle = subtitle,
                playing = playing,
                position = position,
                buffered = buffered,
                duration = duration,
                osdZone = osdZone,
                osdIndex = osdIndex,
                osdActions = osdActions,
                previewAt = previewAt,
                previewDelta = previewDelta,
                previewFrame = previewFrame,
                vodEpisodes = vodEpisodes,
                episodeCursor = episodeCursor,
                vodEpisodeIndex = vodEpisodeIndex,
                vodCover = vodCover,
                vodRating = vodRating,
                vodRemark = vodRemark,
                vodFacts = vodFacts,
                vodSynopsis = vodSynopsis,
                favoriteNow = favoriteNow,
                infoAction = infoAction,
                vodSources = shownSources,
                sourceCursor = sourceCursor,
                sourceRow = sourceRow,
                sourceSwitch = sourceSwitch,
                sourceOnlyUsable = sourceOnlyUsable,
                weakSourceCount = vodSources.count { it.weak && !it.selected },
                audioMode = soundMode,
                audioCursor = audioCursor,
                audioTweaks = TvSoundTweaks(
                    speech = speechBoost,
                    loudness = loudnessOn,
                    bass = bassOn,
                    night = nightOn,
                ),
            )
        }

    }

    if (showAudio) {
        TvAudioPanel(
            soundMode = soundMode,
            tracks = audioTracks,
            subtitleTracks = subtitleTracks,
            prefs = prefs,
            onSubtitleOff = {
                subtitleOn = false
                runCatching {
                    player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
                        .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
                        .build()
                }
            },
            onPickSubtitle = { index ->
                subtitleOn = true
                runCatching {
                    player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
                        .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
                        .clearOverridesOfType(C.TRACK_TYPE_TEXT)
                        .build()
                }
                applyTextTrack(player, index)
            },
            onPickMode = { picked ->
                // 选同一个也给出反馈并收起：之前「选当前档没反应」，看起来像坏了。
                val changed = picked != soundMode
                soundMode = picked
                prefs.soundMode = picked
                onSoundModeChange?.invoke(picked)
                showAudio = false
                runCatching {
                    android.widget.Toast.makeText(
                        context,
                        if (changed) "音效：${picked.label}" else "音效已经是 ${picked.label}",
                        android.widget.Toast.LENGTH_SHORT,
                    ).show()
                }
            },
            onPickTrack = { index ->
                audioOverride = index
                applyAudioTrack(player, index)
                showAudio = false
            },
            onClose = { showAudio = false },
        )
    }

    if (showSubtitle) {
        TvSubtitlePanel(
            tracks = subtitleTracks,
            onOff = {
                subtitleOn = false
                runCatching {
                    player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
                        .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
                        .build()
                }
                showSubtitle = false
            },
            onPickTrack = { index ->
                subtitleOn = true
                runCatching {
                    player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
                        .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
                        .clearOverridesOfType(C.TRACK_TYPE_TEXT)
                        .build()
                }
                applyTextTrack(player, index)
                showSubtitle = false
            },
            onClose = { showSubtitle = false },
        )
    }
}

private tailrec fun android.content.Context.findPlayerActivity(): android.app.Activity? = when (this) {
    is android.app.Activity -> this
    is android.content.ContextWrapper -> baseContext.findPlayerActivity()
    else -> null
}

/// 直播线嗅探：跟随 302，看最终地址 / Content-Type / 首段字节，判断是不是 HLS。
/// 只给 `.php` 这类后缀不可信的线路用；`.ts` / `.flv` 连续流不去碰，避免多连一次。
/// 返回（最终地址, 是否 HLS）；失败返回 null，调用方按原地址走旧逻辑。
private fun probeLiveStream(url: String, headers: Map<String, String>): Pair<String, Boolean>? {
    var current = url
    repeat(4) {
        val connection = runCatching {
            (java.net.URL(current).openConnection() as java.net.HttpURLConnection)
        }.getOrNull() ?: return null
        try {
            connection.connectTimeout = 2_500
            connection.readTimeout = 2_500
            connection.instanceFollowRedirects = false
            connection.setRequestProperty("Accept-Encoding", "identity")
            headers.forEach { (key, value) ->
                if (!key.equals("Host", true) && !key.equals("Range", true)) {
                    runCatching { connection.setRequestProperty(key, value) }
                }
            }
            val code = runCatching { connection.responseCode }.getOrNull() ?: return null
            if (code in 300..399) {
                val location = connection.getHeaderField("Location") ?: return null
                current = runCatching {
                    java.net.URL(java.net.URL(current), location).toString()
                }.getOrNull() ?: return null
                return@repeat
            }
            if (code !in 200..299) return null
            val type = connection.contentType.orEmpty().lowercase()
            val head = ByteArray(512)
            val read = runCatching { connection.inputStream.use { it.read(head) } }.getOrDefault(0)
            val text = if (read > 0) {
                String(head, 0, read, Charsets.UTF_8).trimStart('\uFEFF', ' ', '\n', '\r')
            } else {
                ""
            }
            val hls = current.contains(".m3u8", ignoreCase = true) ||
                type.contains("mpegurl") ||
                text.startsWith("#EXTM3U")
            return current to hls
        } finally {
            runCatching { connection.disconnect() }
        }
    }
    return null
}

