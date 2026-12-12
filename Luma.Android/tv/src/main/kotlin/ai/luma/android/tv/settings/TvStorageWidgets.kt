package ai.luma.android.tv.settings

import ai.luma.android.tv.data.*
import ai.luma.android.tv.theme.*
import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import ai.luma.android.core.TrailStore
import java.io.File

/// 「数据与缓存」页的积木与读数：刷新周期选择、明细行、占用总览，以及
/// 把设备容量 / 各类目体积一次读出来的快照。
///
/// 从 TvMePanel 里拆出来：那一页已经顶到单文件行数上限，这些又与别的设置页没有耦合。

/// 档位胶囊条：一行等宽胶囊，选中的那档浅色底 + 强调色描边。
/// 迷你档位与文本档位共用，省得同一套焦点 / 选中样式写两遍。
@Composable
private fun PickerPills(
    palette: TvPalette,
    labels: List<String>,
    selected: Int,
    fontSize: TextUnit,
    spacing: Dp = 6.dp,
    verticalPadding: Dp = 8.dp,
    onPick: (Int) -> Unit,
) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(spacing)) {
        labels.forEachIndexed { index, label ->
            val active = index == selected
            var focused by remember { mutableStateOf(false) }
            Text(
                label,
                fontSize = fontSize,
                fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                color = when {
                    focused -> palette.accent
                    active -> palette.accent
                    else -> palette.text2
                },
                modifier = Modifier
                    .weight(1f)
                    .clip(RoundedCornerShape(9.dp))
                    .background(if (active) palette.accentSoft else palette.surface)
                    .border(
                        if (focused) 2.dp else 1.dp,
                        when {
                            focused -> palette.accent
                            active -> palette.accent.copy(alpha = 0.5f)
                            else -> palette.line
                        },
                        RoundedCornerShape(9.dp),
                    )
                    .onFocusChanged { focused = it.isFocused }
                    .meClickable { onPick(index) }
                    .padding(vertical = verticalPadding),
                textAlign = TextAlign.Center,
                maxLines = 1,
            )
        }
    }
}

/// 双列配对用的迷你档位：单位写进标题，下面只放数字胶囊，宽度由外层 weight 决定。
/// 和 MeOptionRow 并排时整页高度能省一半多。
@Composable
internal fun MeHourMini(
    palette: TvPalette,
    title: String,
    value: Int,
    options: List<Int>,
    modifier: Modifier = Modifier,
    onChange: (Int) -> Unit,
) {
    val fs = LocalTvFontScale.current
    Column(modifier) {
        Text(
            title,
            fontSize = (9.5 * fs).sp,
            color = palette.text2,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        Spacer(Modifier.height(5.dp))
        PickerPills(
            palette = palette,
            labels = options.map { it.toString() },
            selected = options.indexOf(value),
            fontSize = (10 * fs).sp,
            spacing = 4.dp,
            verticalPadding = 7.dp,
            onPick = { onChange(options[it]) },
        )
    }
}

/// 文本档位：NAS 来源这类不是数字的选项。
@Composable
internal fun MeOptionRow(
    palette: TvPalette,
    title: String,
    detail: String,
    labels: List<String>,
    selected: Int,
    onPick: (Int) -> Unit,
) {
    val fs = LocalTvFontScale.current
    Column(Modifier.fillMaxWidth()) {
        Text(title, fontSize = (11 * fs).sp, color = palette.text2)
        Spacer(Modifier.height(6.dp))
        PickerPills(palette, labels, selected, (10 * fs).sp, onPick = onPick)
        Spacer(Modifier.height(5.dp))
        Text(detail, fontSize = (8 * fs).sp, color = palette.text3)
    }
}

/// 「数据与缓存」的一行：左边名字 + 说明 + 一条「占可清理体积多少」的细条，
/// 右边体积 + 一枚独立的「清理 / 清空」按钮。
/// 整行不再是按钮：焦点走到行末那枚小按钮上，按 OK 才清，避免「一选上就清了」。
@Composable
internal fun StorageRow(
    palette: TvPalette,
    title: String,
    detail: String,
    bytes: Long,
    total: Long,
    color: Color,
    action: String = "清理",
    onAction: () -> Unit,
) {
    val fs = LocalTvFontScale.current
    var focused by remember { mutableStateOf(false) }
    val share = if (total <= 0L) 0f else (bytes.toFloat() / total).coerceIn(0f, 1f)
    Row(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(11.dp))
            .background(if (focused) palette.surface2 else palette.surface)
            .border(
                if (focused) 1.5.dp else 1.dp,
                if (focused) palette.accent.copy(alpha = 0.55f) else palette.line,
                RoundedCornerShape(11.dp),
            )
            .padding(horizontal = 12.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(title, fontSize = (11.5 * fs).sp, fontWeight = FontWeight.SemiBold, color = palette.text)
                Spacer(Modifier.width(7.dp))
                Text(
                    detail,
                    fontSize = (8 * fs).sp,
                    color = palette.text3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false),
                )
            }
            Spacer(Modifier.height(5.dp))
            Box(Modifier.fillMaxWidth().height(3.dp).clip(CircleShape).background(palette.line)) {
                if (share > 0f) {
                    Box(Modifier.fillMaxWidth(share).fillMaxHeight().clip(CircleShape).background(color))
                }
            }
        }
        Spacer(Modifier.width(10.dp))
        Column(horizontalAlignment = Alignment.End) {
            Text(
                formatBytes(bytes),
                fontSize = (11 * fs).sp,
                fontWeight = FontWeight.SemiBold,
                color = if (focused) palette.accent else palette.text,
            )
            Spacer(Modifier.height(4.dp))
            Text(
                action,
                fontSize = (8.5 * fs).sp,
                fontWeight = FontWeight.SemiBold,
                color = if (focused) palette.accentInk else palette.text2,
                modifier = Modifier
                    .clip(RoundedCornerShape(7.dp))
                    .background(if (focused) palette.accent else Color.Transparent)
                    .border(1.dp, if (focused) palette.accent else palette.line, RoundedCornerShape(7.dp))
                    .onFocusChanged { focused = it.isFocused }
                    .meClickable(onClick = onAction)
                    .padding(horizontal = 9.dp, vertical = 3.dp),
            )
        }
    }
}

/// 本机占用总览：大字体积 + 一条分色占比条 + 图例 + 「全部清理」。
/// 不用饼图：横条在电视上更省高度，也更容易和下面的明细一行行对齐。
@Composable
internal fun StorageOverview(palette: TvPalette, stats: StorageSnapshot, onClearAll: () -> Unit) {
    val fs = LocalTvFontScale.current
    val other = (stats.deviceTotal - stats.appTotal - stats.deviceFree).coerceAtLeast(0L)
    val percent = if (stats.deviceTotal <= 0L) 0f else stats.appTotal * 100f / stats.deviceTotal
    Column(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .background(palette.surface)
            .border(1.dp, palette.line, RoundedCornerShape(14.dp))
            .padding(horizontal = 14.dp, vertical = 12.dp),
    ) {
        Row(verticalAlignment = Alignment.Bottom) {
            Column(Modifier.weight(1f)) {
                Text("本机占用", fontSize = (8.5 * fs).sp, color = palette.text3)
                Row(verticalAlignment = Alignment.Bottom) {
                    Text(
                        formatBytes(stats.appTotal),
                        fontSize = (21 * fs).sp,
                        fontWeight = FontWeight.Bold,
                        color = palette.text,
                    )
                    Spacer(Modifier.width(6.dp))
                    Text(
                        "占本机 %.2f%%".format(percent),
                        fontSize = (8.5 * fs).sp,
                        color = palette.text3,
                        modifier = Modifier.padding(bottom = 3.dp),
                    )
                }
            }
            Column(horizontalAlignment = Alignment.End) {
                Text("本机 ${formatBytes(stats.deviceTotal)}", fontSize = (8.5 * fs).sp, color = palette.text3)
                Text("可用 ${formatBytes(stats.deviceFree)}", fontSize = (8.5 * fs).sp, color = palette.text3)
            }
        }
        Spacer(Modifier.height(9.dp))
        // 分色条：缓存 / 记忆 / 录制是本 App 的；其余是别的应用与可用空间。
        Row(Modifier.fillMaxWidth().height(11.dp).clip(RoundedCornerShape(6.dp))) {
            val segments = buildList {
                if (stats.cleanable > 0) add(stats.cleanable to palette.accent)
                if (stats.memories > 0) add(stats.memories to palette.accent.copy(alpha = 0.6f))
                if (stats.records > 0) add(stats.records to palette.accent.copy(alpha = 0.32f))
                if (other > 0) add(other to palette.line)
                if (stats.deviceFree > 0) add(stats.deviceFree to palette.surface2)
            }
            // 本 App 才几十 MB，按真实比例连一条细线都画不出来：给每段留 1% 的最小宽度，
            // 准确数字在右边图例里写着，这条只负责「有没有」。
            val weights = segments.map { (bytes, _) -> (bytes / 1_048_576f).coerceAtLeast(0f) }
            val minWeight = (weights.sum() * 0.01f).coerceAtLeast(0.01f)
            segments.forEachIndexed { index, (_, color) ->
                Box(
                    Modifier
                        .weight(weights[index].coerceAtLeast(minWeight))
                        .fillMaxHeight()
                        .background(color),
                )
            }
        }
        Spacer(Modifier.height(8.dp))
        Row(verticalAlignment = Alignment.CenterVertically) {
            LegendDot(palette, palette.accent, "缓存 ${formatBytes(stats.cleanable)}")
            Spacer(Modifier.width(12.dp))
            LegendDot(palette, palette.accent.copy(alpha = 0.6f), "记忆 ${formatBytes(stats.memories)}")
            if (stats.records > 0) {
                Spacer(Modifier.width(12.dp))
                LegendDot(palette, palette.accent.copy(alpha = 0.32f), "录制 ${formatBytes(stats.records)}")
            }
            Spacer(Modifier.weight(1f))
            if (stats.cleanable > 0) {
                Text(
                    "全部清理 ›",
                    fontSize = (8.5 * fs).sp,
                    fontWeight = FontWeight.SemiBold,
                    color = palette.accent,
                    modifier = Modifier
                        .clip(RoundedCornerShape(7.dp))
                        .meClickable(onClick = onClearAll)
                        .padding(horizontal = 4.dp, vertical = 2.dp),
                )
            }
        }
    }
    Spacer(Modifier.height(14.dp))
}

@Composable
private fun LegendDot(palette: TvPalette, color: Color, text: String) {
    val fs = LocalTvFontScale.current
    Row(verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(6.dp).clip(CircleShape).background(color))
        Spacer(Modifier.width(4.dp))
        Text(text, fontSize = (8 * fs).sp, color = palette.text3, maxLines = 1)
    }
}

/// 「数据与缓存」的整页快照：设备容量 + 每个类目的体积与条数。
internal data class StorageSnapshot(
    val deviceTotal: Long,
    val deviceFree: Long,
    val channels: Long,
    val channelsAt: Long,
    val epgBytes: Long,
    val epgFeeds: Int,
    val epgAt: Long,
    val logos: Long,
    val logoCount: Int,
    val images: Long,
    val cinema: Long,
    val cinemaCount: Int,
    val lines: Long,
    val lineCount: Int,
    val catchUp: Long,
    val catchUpCount: Int,
    val trail: Long,
    val trailCount: Int,
    val favorites: Long,
    val favoriteCount: Int,
    val progress: Long,
    val progressCount: Int,
    val bookings: Long,
    val bookingCount: Int,
    val logs: Long,
    val records: Long,
    val recordCount: Int,
    val hidden: Int,
) {
    /// 能一键清理、也能再拉回来的部分。
    val cleanable: Long get() = channels + epgBytes + logos + images + cinema + logs

    /// 用户的记录：只能逐项清。
    val memories: Long get() = lines + catchUp + trail + favorites + progress + bookings

    val appTotal: Long get() = cleanable + memories + records
}

@Suppress("LongMethod")
internal fun readStorage(context: Context): StorageSnapshot {
    val stat = runCatching { android.os.StatFs(context.filesDir.absolutePath) }.getOrNull()
    val logos = TvLogoStore.usage(context)
    val epg = TvEpgCache.usage(context)
    val cinema = ai.luma.android.tv.cinema.TvCinemaCacheStore(context)
    val recorder = TvRecorder(context)
    val recordings = runCatching { recorder.recordings() }.getOrDefault(emptyList())
    val lineMemory = TvLineMemory(context)
    val catchUpProgress = TvCatchUpProgress(context)
    val catchUpMemory = TvCatchUpMemory(context)
    val trails = runCatching { TrailStore(context).all() }.getOrDefault(emptyList())
    val favorites = runCatching { ai.luma.android.tv.cinema.TvCinemaFavoriteStore(context).all() }.getOrDefault(emptyList())
    val progress = ai.luma.android.tv.cinema.TvCinemaProgressStore(context)
    val bookings = TvBookingStore(context).all()
    val livePrefs = prefsBytes(context, "luma.tv")
    return StorageSnapshot(
        deviceTotal = stat?.totalBytes ?: 0L,
        deviceFree = stat?.availableBytes ?: 0L,
        channels = TvChannelCache.sizeBytes(context),
        channelsAt = TvChannelCache.lastModified(context),
        epgBytes = epg.bytes,
        epgFeeds = epg.feeds,
        epgAt = epg.lastSync,
        logos = logos.first,
        logoCount = logos.second,
        images = ai.luma.android.tv.cinema.TvImageStore.sizeBytes(context) +
            ai.luma.android.tv.cinema.TvChartImage.sizeBytes(context) +
            // 老版本的缓存目录：升级后第一次统计/清理仍算进去，避免白占空间。
            dirBytes(File(context.cacheDir, "image_cache")) +
            dirBytes(File(context.cacheDir, "chart-covers")),
        cinema = cinema.sizeBytes(),
        cinemaCount = cinema.entryCount(),
        // 线路 / 续看 / 预约 / 回看能力都存在同一份 luma.tv 里：按 key 拆不出真实占用，
        // 就把这份 prefs 按条数摊开显示，体积算在这三行里（大致比例即可）。
        lines = livePrefs / 3,
        lineCount = lineMemory.count(),
        catchUp = livePrefs / 3,
        catchUpCount = catchUpProgress.count() + catchUpMemory.count(),
        trail = prefsBytes(context, "luma.trail"),
        trailCount = trails.size,
        favorites = prefsBytes(context, "luma.tv.cinema") / 2,
        favoriteCount = favorites.size,
        progress = prefsBytes(context, "luma.tv.cinema") / 2,
        progressCount = progress.count(),
        bookings = livePrefs / 3,
        bookingCount = bookings.size,
        logs = TvDiag.sizeBytes(context),
        records = recordings.sumOf { recorder.sizeOf(it) },
        recordCount = recordings.size,
        hidden = TvChannelHealth(context).hiddenCount(),
    )
}

/// 目录（含子目录）总字节。
internal fun dirBytes(file: File): Long =
    if (!file.isDirectory) file.length() else file.listFiles()?.sumOf { dirBytes(it) } ?: 0L

internal fun dirClear(file: File) {
    file.listFiles()?.forEach { child ->
        if (child.isDirectory) dirClear(child) else runCatching { child.delete() }
    }
}

private fun prefsBytes(context: Context, name: String): Long =
    runCatching { File(context.applicationInfo.dataDir, "shared_prefs/$name.xml").length() }.getOrDefault(0L)

internal fun formatBytes(bytes: Long): String = when {
    bytes <= 0L -> "0 B"
    bytes < 1024L -> "$bytes B"
    bytes < 1024L * 1024L -> "%.0f KB".format(bytes / 1024f)
    bytes < 1024L * 1024L * 1024L -> "%.1f MB".format(bytes / 1024f / 1024f)
    else -> "%.2f GB".format(bytes / 1024f / 1024f / 1024f)
}

internal fun clockOf(ms: Long): String =
    if (ms <= 0L) {
        "还没有"
    } else {
        java.text.SimpleDateFormat("MM-dd HH:mm", java.util.Locale.CHINA).format(java.util.Date(ms))
    }