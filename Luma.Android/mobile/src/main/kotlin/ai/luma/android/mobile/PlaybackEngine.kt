package ai.luma.android.mobile

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.session.MediaSession
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import java.io.File

/// 全局播放引擎：ExoPlayer 与 MediaSession 各只建一次，播放页和前台服务共用同一份。
///
/// 之前播放器跟着 Composable 的 `currentUrl` 重建，退出 Activity 就没了；
/// 现在改为单例：换线路 / 选集只重装 MediaSource，Activity 退出后由
/// LumaPlaybackService 继续持有并播放，系统通知 / 锁屏也能控制。
@OptIn(UnstableApi::class)
object PlaybackEngine {

    /// 默认 UA：与播放页原来使用的移动端 Chrome UA 保持一致，部分源按 UA 下发不同清晰度。
    private const val USER_AGENT =
        "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/124.0 Mobile Safari/537.36"

    private var exoPlayer: ExoPlayer? = null
    private var mediaSession: MediaSession? = null

    /// App 上下文：relay 的缓存目录要用，首次创建播放器时记下来。
    private var appContext: Context? = null

    /// 当前活动的本机 relay：换线路 / 换集 / 收摊前必须先停，注册表兜底防漏。
    private val relays = mutableListOf<Relay>()

    /// relay 启动要拉清单 / 开端口，都是阻塞 IO，不能在主线程做。
    /// 随播放器一起创建，stopAndRelease 时整体 cancel，重进播放页再建一份。
    private var relayScope: CoroutineScope? = null

    private val mainHandler = Handler(Looper.getMainLooper())

    /// 每次装片自增：后台起 relay 的途中又换了线路，旧结果直接作废。
    private var sourceToken = 0L

    /// 懒创建单例播放器：只创建一次，之后所有页面的播放都复用它。
    fun player(context: Context): ExoPlayer {
        exoPlayer?.let { return it }
        val appContext = context.applicationContext
        this.appContext = appContext
        if (relayScope == null) relayScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        // 这里的数据源工厂只是兜底：每条线路的请求头在 setSource 里按需重建。
        val dataSource = DefaultHttpDataSource.Factory()
            .setUserAgent(USER_AGENT)
            .setAllowCrossProtocolRedirects(true)
        // 单例播放器无法按直播/点播切换缓冲参数，取一套折中档位：
        // 起播门槛低、总缓冲 40 秒，直播与点播都不至于频繁卡顿。
        val control = DefaultLoadControl.Builder()
            .setBufferDurationsMs(3_000, 40_000, 800, 800)
            .build()
        val created = ExoPlayer.Builder(appContext)
            .setMediaSourceFactory(DefaultMediaSourceFactory(dataSource))
            .setLoadControl(control)
            .build()
            .apply {
                // 按影片处理音频：申请音频焦点（来电 / 其他 App 播放时自动处理），
                // 退出播放器后也能继续出声。
                setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(C.USAGE_MEDIA)
                        .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
                        .build(),
                    true,
                )
            }
        exoPlayer = created
        return created
    }

    /// 懒创建媒体会话：媒体按钮、锁屏、系统媒体通知都由它统一转发给同一个播放器。
    fun session(context: Context): MediaSession {
        mediaSession?.let { return it }
        val appContext = context.applicationContext
        // 点击系统通知回到 MainActivity（singleTop 不会重建页面）。
        val sessionActivity = PendingIntent.getActivity(
            appContext,
            0,
            Intent(appContext, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        // 媒体按钮 / 播放暂停 / 快进快退由 MediaSession 默认行为直接作用在 player 上，无需自定义回调。
        val created = MediaSession.Builder(appContext, player(appContext))
            .setSessionActivity(sessionActivity)
            .build()
        mediaSession = created
        return created
    }

    /// 装片：按线路的请求头重建 MediaSource，播放器本体不重建。
    /// 每次换线路 / 选集调用一次，装片后立即起播。
    ///
    /// 移植自 TV 端：HLS 源先在后台起本机 relay（直播走 LiveHlsRelay，点播走 VodPrefetchRelay），
    /// relay 起不来或返回空地址时回退原始 URL；非 HLS 直接原地址播放。
    fun setSource(
        url: String,
        headers: Map<String, String>,
        live: Boolean = false,
        positionMs: Long = 0L,
    ) {
        val current = exoPlayer ?: return
        // 先停掉旧 relay：切线路 / 换集时旧实例的 socket 与线程必须确定性关闭。
        stopRelays()
        val token = ++sourceToken
        if (!url.contains(".m3u8", ignoreCase = true)) {
            play(current, url, headers, live)
            return
        }
        val context = appContext
        val scope = relayScope
        if (context == null || scope == null) {
            // 没有上下文 / 作用域（理论上只会在未创建播放器时出现）：退回直连。
            play(current, url, headers, live)
            return
        }
        // 起 relay 的唯一入口：先登记再启动，取消 / 失败时统一自清理。
        val relay: Relay = if (live) {
            LiveHlsRelay(relayCache(context), url, headers)
        } else {
            VodPrefetchRelay(relayCache(context), url, headers)
        }
        relays.add(relay)
        scope.launch {
            // 拉清单 / 开端口是阻塞 IO，放在 IO 线程；start() 自带 stopped 自检。
            val local = runCatching { startRelay(relay, positionMs) }.getOrNull()
            mainHandler.post {
                // 期间又换了线路 / 已收摊：这次起来的结果作废，别把旧源装进播放器。
                if (token != sourceToken) {
                    dropRelay(relay)
                    return@post
                }
                if (local == null) {
                    // 启动失败 / 返回空地址：不留失败实例，回退原始 URL。
                    relays.remove(relay)
                    runCatching { relay.stop() }
                }
                val player = exoPlayer
                if (player == null) {
                    dropRelay(relay)
                    return@post
                }
                play(player, local ?: url, headers, live)
            }
        }
    }

    /// 停掉当前所有 relay：换线路 / 换集 / 收摊前调用。
    /// 先让装片令牌失效，再逐个 stop（启动中的实例会在 start() 里自检 stopped 后自己退出）。
    fun stopRelays() {
        sourceToken += 1
        val current = relays.toList()
        relays.clear()
        current.forEach { runCatching { it.stop() } }
    }

    /// 在后台线程起 relay：点播用 startAt 把预取起点对齐续播位置，直播只需要起清单服务。
    private fun startRelay(relay: Relay, positionMs: Long): String? = when (relay) {
        is VodPrefetchRelay -> relay.start()?.also { relay.startAt(positionMs) }
        is LiveHlsRelay -> relay.start()
        else -> null
    }

    /// 从注册表摘掉并关闭一个 relay。
    private fun dropRelay(relay: Relay) {
        relays.remove(relay)
        runCatching { relay.stop() }
    }

    /// 装 MediaSource 并起播：headers / UA / 跨协议 302 沿用原有行为。
    private fun play(
        player: ExoPlayer,
        url: String,
        headers: Map<String, String>,
        live: Boolean,
    ) {
        val dataSource = DefaultHttpDataSource.Factory()
            .setUserAgent(headers["User-Agent"] ?: USER_AGENT)
            .setDefaultRequestProperties(headers)
            .setAllowCrossProtocolRedirects(true)
            // 本机 relay 要等分片下完才回包，读超时不能沿用默认的 8 秒（与 TV 端 20 秒对齐）。
            .setReadTimeoutMs(if (url.startsWith("http://127.0.0.1")) 20_000 else 8_000)
        val itemBuilder = MediaItem.Builder().setUri(url)
        if (live) {
            // 直播目标偏移 9 秒：退到一个分片后起播，比追在直播边缘更稳。
            itemBuilder.setLiveConfiguration(
                MediaItem.LiveConfiguration.Builder()
                    .setTargetOffsetMs(9_000)
                    .build(),
            )
        }
        val mediaSource = DefaultMediaSourceFactory(dataSource)
            .createMediaSource(itemBuilder.build())
        player.setMediaSource(mediaSource)
        player.prepare()
        player.playWhenReady = true
    }

    /// relay 分片缓存目录：单独一层，30 分钟清理只扫这个目录，不碰 App 其它缓存。
    private fun relayCache(context: Context): File = File(context.cacheDir, "relay").apply { mkdirs() }

    /// 收摊：先停 relay，再释放会话与播放器，避免系统还往已释放的播放器发媒体指令。
    /// 由播放页退出（closePlayer）统一调用；服务自身不会主动走到这里。
    fun stopAndRelease() {
        // relay 还在读上游 / 本机连接时不能先释放播放器，否则会打到已关闭的 socket。
        stopRelays()
        relayScope?.cancel()
        relayScope = null
        runCatching { mediaSession?.release() }
        mediaSession = null
        runCatching { exoPlayer?.release() }
        exoPlayer = null
        appContext = null
    }
}