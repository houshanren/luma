package ai.luma.android.tv.data

import ai.luma.android.core.TrailEntry
import ai.luma.android.core.TrailStore
import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.provider.BaseColumns
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.tvprovider.media.tv.TvContractCompat
import androidx.tvprovider.media.tv.WatchNextProgram
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

/// 系统桌面「Play Next」行的发布器。
///
/// 数据只认本机足迹（`TrailStore`），不另存一份：
/// - 没看完的片子 → `CONTINUE`，带上次位置，桌面直接显示进度条；
/// - 这一集看完且还有下一集 → `NEXT`，卡片标题换成下一集；
/// - 全片看完 / 从足迹里删掉 → 从桌面撤掉，不留空卡。
///
/// 只发布点播：直播没有「上次看到哪」的语义，混进继续观看会让人误以为能续播。
/// 海报必须是桌面读得到的 URI，所以只接受 http(s)；本地片源没有封面就退化成纯文字卡。
internal class TvWatchNext(context: Context) {

    private val app = context.applicationContext
    private val resolver = app.contentResolver

    fun sync() {
        val entries = runCatching { TrailStore(app).all() }
            .getOrDefault(emptyList())
            .filter { !it.isLive && it.kind == "cinema" }
            .take(MAX_ROWS)
        val existing = rows()
        TvDiag.add("PlayNext", "对账：足迹 ${entries.size} 条，已发布 ${existing.size} 条")
        val alive = HashSet<String>()

        entries.forEach { entry ->
            val state = stateOf(entry) ?: return@forEach
            alive += entry.key
            val values = build(entry, state)
            val id = existing[entry.key]
            runCatching {
                if (id == null) {
                    resolver.insert(TvContractCompat.WatchNextPrograms.CONTENT_URI, values)
                } else {
                    resolver.update(TvContractCompat.buildWatchNextProgramUri(id), values, null, null)
                }
            }.onFailure {
                TvDiag.add("PlayNext", "发布失败 ${entry.title}：${it.javaClass.simpleName} ${it.message}")
            }
        }

        existing.filterKeys { it !in alive }.forEach { (_, id) ->
            runCatching {
                resolver.delete(TvContractCompat.buildWatchNextProgramUri(id), null, null)
            }
        }
    }

    /// 已发布的行：`internalProviderId`（就是足迹 key）→ 行号，用来原地更新而不是重复插。
    private fun rows(): Map<String, Long> {
        val out = HashMap<String, Long>()
        runCatching {
            resolver.query(
                TvContractCompat.WatchNextPrograms.CONTENT_URI,
                arrayOf(
                    BaseColumns._ID,
                    TvContractCompat.WatchNextPrograms.COLUMN_INTERNAL_PROVIDER_ID,
                ),
                null,
                null,
                null,
            )?.use { cursor ->
                while (cursor.moveToNext()) {
                    val key = cursor.getString(1) ?: continue
                    out[key] = cursor.getLong(0)
                }
            }
        }
        return out
    }

    private fun stateOf(entry: TrailEntry): State? {
        if (entry.positionMs <= 0L) return null
        if (!entry.isFinished) return State.Continue
        // 看完这一集：还有下一集就给下一集，否则这张卡没有意义。
        return if (entry.index + 1 < entry.episodes.size) State.Next else null
    }

    private fun build(entry: TrailEntry, state: State): ContentValues {
        val isSeries = entry.episodes.size > 1
        val next = entry.episodes.getOrNull(entry.index + 1)?.title
        val title = if (state == State.Next && next != null) next else entry.title
        val builder = WatchNextProgram.Builder()
            .setType(
                if (isSeries) {
                    TvContractCompat.WatchNextPrograms.TYPE_TV_SERIES
                } else {
                    TvContractCompat.WatchNextPrograms.TYPE_MOVIE
                },
            )
            .setWatchNextType(state.type)
            .setLastEngagementTimeUtcMillis(entry.updatedAt)
            .setInternalProviderId(entry.key)
            .setTitle(title)
            .setDescription(description(entry, state))
            .setIntentUri(Uri.parse("$DEEP_LINK_SCHEME://$DEEP_LINK_HOST?key=${Uri.encode(entry.key)}"))
        if (entry.durationMs > 0L) {
            // Builder 这两个字段是 Int（毫秒），片长上限约 24 天，长片也不会溢出。
            builder.setDurationMillis(clampMs(entry.durationMs))
            builder.setLastPlaybackPositionMillis(
                clampMs(if (state == State.Next) 0L else entry.positionMs),
            )
        }
        if (entry.coverURL.startsWith("http")) {
            runCatching { builder.setPosterArtUri(Uri.parse(entry.coverURL)) }
        }
        return builder.build().toContentValues()
    }

    private fun description(entry: TrailEntry, state: State): String = buildString {
        entry.subtitle?.takeIf { it.isNotBlank() }?.let(::append)
        when (state) {
            State.Next -> {
                if (isNotEmpty()) append(" · ")
                append("下一集")
            }

            State.Continue -> if (entry.durationMs > 0L) {
                val left = (entry.durationMs - entry.positionMs) / 60_000L
                if (isNotEmpty()) append(" · ")
                append("剩余 ")
                append(if (left > 0) "${left} 分钟" else "不到 1 分钟")
            }
        }
    }

    private enum class State(val type: Int) {
        Continue(TvContractCompat.WatchNextPrograms.WATCH_NEXT_TYPE_CONTINUE),
        Next(TvContractCompat.WatchNextPrograms.WATCH_NEXT_TYPE_NEXT),
    }

    private fun clampMs(value: Long): Int = value.coerceIn(0L, Int.MAX_VALUE.toLong()).toInt()

    private companion object {
        /// 桌面那一行本来就只显示前几张，发太多反而把真正在看的挤下去。
        const val MAX_ROWS = 12
        const val DEEP_LINK_SCHEME = "luma"
        const val DEEP_LINK_HOST = "watchnext"
    }
}

/// 桌面卡片点进来的入口。只带一个足迹 key，具体路由交给主壳（`TvShell`）。
internal object TvWatchNextDeepLink {

    var pendingKey: String? by mutableStateOf(null)
        private set

    fun offer(key: String?) {
        val clean = key.orEmpty().trim()
        if (clean.isNotEmpty()) pendingKey = clean
    }

    fun consume(): String? {
        val key = pendingKey
        pendingKey = null
        return key
    }
}

/// 同步入口：调用方都在界面线程，统一丢到 IO，不各自造协程。
internal object TvWatchNextSync {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    fun request(context: Context) {
        val app = context.applicationContext
        scope.launch { runCatching { TvWatchNext(app).sync() } }
    }
}