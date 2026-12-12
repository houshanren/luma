package ai.luma.android.tv.settings

import ai.luma.android.tv.data.TvCatchUpMemory
import ai.luma.android.tv.data.TvDiag
import ai.luma.android.tv.data.TvNightMode
import ai.luma.android.tv.data.TvPrefs
import ai.luma.android.tv.theme.LocalTvFontScale
import ai.luma.android.tv.theme.TvPalette
import android.app.ActivityManager
import android.content.Context
import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.StatFs
import android.os.SystemClock
import android.widget.Toast
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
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
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale

/// 关于：一块铭牌（版本 / 包名）、一张设备体检表、一排播放能力徽章、
/// 本次运行的故障统计，最后才是诊断日志与致谢。
///
/// 电视上取 logcat 必须连 adb，用户自己遇到卡的时候没法取证；
/// 这里把播放层的起播 / 卡顿 / 换线 / 请求失败 / 录制写到本机文件，
/// 并在一进页就先给「失败几次、哪一段最不稳」，而不是甩 40 行原文。
@Composable
internal fun AboutPage(
    palette: TvPalette,
    focus: FocusRequester,
    paired: Boolean,
    hostName: String?,
) {
    val context = LocalContext.current
    val fs = LocalTvFontScale.current
    var tick by remember { mutableIntStateOf(0) }
    var logOpen by remember { mutableStateOf(false) }

    val facts = remember(tick) { readAboutFacts(context, paired, hostName) }
    // 用落盘日志而不是内存环形队列：重启之后也能看到上一次的现场。
    val logs = remember(tick) { TvDiag.history(context, 400) }
    val stats = remember(tick) { TvDiag.stats(context) }
    val size = remember(tick) { TvDiag.sizeBytes(context) }
    val files = remember(tick) { TvDiag.fileCount(context) }
    val dir = TvDiag.directory(context)

    MePageScroll(focus) {
        // 页首一枚 1dp 的焦点锚点：否则 focusGroup 会把焦点直接给第一个按钮（看原文），
        // 一进页就滚过了铭牌与体检，像「关于」只有日志。
        Box(Modifier.size(1.dp).focusable())
        AboutPlate(palette, facts)

        MeSection(palette, "设备体检", "内存、存储、网络与主机，一眼看这台机器的家底") {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                DeviceTile(
                    palette = palette,
                    label = "内存",
                    value = "${gbText(facts.memAvail)} / ${gbText(facts.memTotal)} GB 可用",
                    usedFraction = 1f - facts.memAvail.ratioOf(facts.memTotal),
                    modifier = Modifier.weight(1f),
                )
                DeviceTile(
                    palette = palette,
                    label = "存储",
                    value = "${gbText(facts.diskFree)} / ${gbText(facts.diskTotal)} GB 可用",
                    usedFraction = 1f - facts.diskFree.ratioOf(facts.diskTotal),
                    modifier = Modifier.weight(1f),
                )
            }
            Spacer(Modifier.height(8.dp))
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                DeviceTile(
                    palette = palette,
                    label = "网络",
                    value = if (facts.metered) "${facts.network} · 计费" else facts.network,
                    usedFraction = null,
                    modifier = Modifier.weight(1f),
                )
                DeviceTile(
                    palette = palette,
                    label = "局域网主机",
                    value = facts.host,
                    usedFraction = null,
                    modifier = Modifier.weight(1f),
                )
            }
            Spacer(Modifier.height(7.dp))
            Text(
                "设备 ${facts.device} · Android ${facts.system} · ${facts.abi} · 屏幕 ${facts.screen}",
                fontSize = (8 * fs).sp,
                color = palette.text3,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }

        MeSection(palette, "播放能力", "绿色＝这台机器现在就能用，灰色＝没有或不支持") {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                AbilityBadge(palette, "H.264 硬解", facts.h264, Modifier.weight(1f))
                AbilityBadge(palette, "H.265 硬解", facts.h265, Modifier.weight(1f))
                AbilityBadge(palette, "AV1 硬解", facts.av1, Modifier.weight(1f))
            }
            Spacer(Modifier.height(7.dp))
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                AbilityBadge(palette, "5.1 上混", facts.upmix, Modifier.weight(1f))
                AbilityBadge(palette, "回看 · ${facts.catchUpChannels} 台已验证", facts.catchUpChannels > 0, Modifier.weight(1f))
                AbilityBadge(palette, "夜间护眼 · ${facts.night.label}", facts.night != TvNightMode.Off, Modifier.weight(1f))
            }
        }

        MeSection(palette, "运行与故障", "日志里保留下来的现场，最多往前 3 天") {
            Text(
                "本次已运行 ${durationText(facts.uptimeMs)}",
                fontSize = (11 * fs).sp,
                fontWeight = FontWeight.SemiBold,
                color = palette.text,
            )
            Spacer(Modifier.height(8.dp))
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                StatTile(palette, "起播失败", stats.failures, palette.danger, Modifier.weight(1f))
                StatTile(palette, "换线", stats.switches, palette.accent, Modifier.weight(1f))
                StatTile(palette, "403 / 拒绝", stats.forbidden, palette.text2, Modifier.weight(1f))
            }
            Spacer(Modifier.height(7.dp))
            Text(
                errorSummary(stats.lastError),
                fontSize = (8 * fs).sp,
                color = palette.text3,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }

        MeSection(palette, "诊断日志", "起播、卡顿、换线、请求失败都会记在这里") {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(
                    if (files == 0) "还没有日志" else "$files 个文件 · ${humanBytes(size)}",
                    fontSize = (10 * fs).sp,
                    color = palette.text2,
                )
                Spacer(Modifier.weight(1f))
                Text("最近 48 分钟", fontSize = (8 * fs).sp, color = palette.text3)
            }
            Spacer(Modifier.height(6.dp))
            LogPulse(palette, logs)
            Spacer(Modifier.height(4.dp))
            Row(verticalAlignment = Alignment.CenterVertically) {
                PulseLegend(palette, palette.danger, "失败")
                Spacer(Modifier.width(10.dp))
                PulseLegend(palette, palette.accent, "换线")
                Spacer(Modifier.width(10.dp))
                PulseLegend(palette, palette.line, "正常")
                Spacer(Modifier.weight(1f))
                Text(
                    "空白的分钟没记录",
                    fontSize = (8 * fs).sp,
                    color = palette.text3,
                    maxLines = 1,
                )
            }
            Spacer(Modifier.height(8.dp))
            MeWideAction(
                palette,
                if (logOpen) "收起原文" else "看原文（最近 40 行）",
                Modifier.fillMaxWidth(),
            ) { logOpen = !logOpen }
            if (logOpen) {
                Spacer(Modifier.height(8.dp))
                Column(
                    Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(10.dp))
                        .background(palette.surface)
                        .padding(10.dp),
                ) {
                    if (logs.isEmpty()) {
                        Text(
                            "还没有记录。看电视或影院跑一会儿，再回来这里就有数据了。",
                            fontSize = (9 * fs).sp,
                            color = palette.text3,
                        )
                    } else {
                        logs.takeLast(40).forEach { line ->
                            Text(
                                line,
                                fontSize = (8.5 * fs).sp,
                                fontFamily = FontFamily.Monospace,
                                color = palette.text2,
                                modifier = Modifier.padding(vertical = 1.dp),
                            )
                        }
                    }
                }
            }
            Spacer(Modifier.height(8.dp))
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                MeWideAction(palette, "刷新", Modifier.weight(1f)) { tick += 1 }
                MeWideAction(palette, "清空日志", Modifier.weight(1f)) {
                    TvDiag.clear(context)
                    tick += 1
                    Toast.makeText(context, "已清空诊断日志", Toast.LENGTH_SHORT).show()
                }
            }
            Spacer(Modifier.height(6.dp))
            Text(
                dir.absolutePath,
                fontSize = (8 * fs).sp,
                color = palette.text3,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            Spacer(Modifier.height(3.dp))
            Text(
                "文件也可以通过本地影院（SMB）或文件管理器从上面这个目录拷走。",
                fontSize = (8 * fs).sp,
                color = palette.text3,
            )
        }

        MeSection(palette, "开源与数据来源", "没有这些项目，这个 App 跑不起来") {
            CreditRow(palette, "Media3 / ExoPlayer", "直播与影院播放")
            CreditRow(palette, "Jetpack Compose", "界面与遥控器焦点")
            CreditRow(palette, "Coil", "台标与海报加载")
            CreditRow(palette, "fanmingming/live", "内置 EPG 节目单")
            CreditRow(palette, "CCSH / IPTV", "公共台标库")
            Spacer(Modifier.height(6.dp))
            Text(
                "所有解析、缓存与观看记录都只留在本机；除拉取源、节目单与图片外，不上传任何数据。",
                fontSize = (8 * fs).sp,
                color = palette.text3,
                lineHeight = (11 * fs).sp,
            )
        }

        // 致谢里没有按钮，整页又是 focusGroup + 滑动：不给焦点的话从「清空日志」再往下就停住，
        // 最后这一段永远滚不出来。这枚收口块只为让焦点有地方落。
        AboutTail(palette)
    }
}

/// 页尾收口：一句「数据不出门」，同时是全页最后一个可聚焦项。
@Composable
private fun AboutTail(palette: TvPalette) {
    val fs = LocalTvFontScale.current
    var focused by remember { mutableStateOf(false) }
    Column(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(if (focused) palette.accentSoft else palette.surface)
            .border(
                1.dp,
                if (focused) palette.accent.copy(alpha = 0.5f) else palette.line,
                RoundedCornerShape(12.dp),
            )
            .onFocusChanged { focused = it.isFocused }
            .focusable()
            .padding(horizontal = 12.dp, vertical = 10.dp),
    ) {
        Text(
            "数据只留在这台机器上",
            fontSize = (9.5 * fs).sp,
            fontWeight = FontWeight.SemiBold,
            color = if (focused) palette.accent else palette.text2,
        )
        Spacer(Modifier.height(3.dp))
        Text(
            "没有更多了 · 要清理体积去「数据与缓存」，要重走引导去「我的」首页底部。",
            fontSize = (8 * fs).sp,
            color = palette.text3,
            lineHeight = (11 * fs).sp,
        )
    }
}

// ---------------------------------------------------------------- 铭牌

/// 一块像设备铭牌的信息条：左边品牌与架构，右边版本号与 versionCode。
@Composable
private fun AboutPlate(palette: TvPalette, facts: AboutFacts) {
    val fs = LocalTvFontScale.current
    Column(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(16.dp))
            .background(Brush.horizontalGradient(listOf(palette.accentSoft, palette.surface)))
            .border(1.dp, palette.accent.copy(alpha = 0.22f), RoundedCornerShape(16.dp))
            .padding(horizontal = 14.dp, vertical = 13.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.width(3.dp).height(34.dp).clip(CircleShape).background(palette.accent))
            Spacer(Modifier.width(10.dp))
            Column(Modifier.weight(1f)) {
                Text("拾光", fontSize = (19 * fs).sp, fontWeight = FontWeight.Bold, color = palette.text)
                Text(
                    "Android TV 版 · ${facts.abi}",
                    fontSize = (8 * fs).sp,
                    color = palette.text3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            Column(horizontalAlignment = Alignment.End) {
                Text(
                    "v${facts.versionName}",
                    fontSize = (15 * fs).sp,
                    fontWeight = FontWeight.Bold,
                    color = palette.accent,
                )
                Text("versionCode ${facts.versionCode}", fontSize = (8 * fs).sp, color = palette.text3)
            }
        }
        Spacer(Modifier.height(9.dp))
        Text(
            "${facts.packageName} · 安装于 ${dateText(facts.installedAt)} · Android ${facts.system}",
            fontSize = (8 * fs).sp,
            color = palette.text3,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
    Spacer(Modifier.height(14.dp))
}

// ---------------------------------------------------------------- 体检 / 能力 / 统计

/// 一格体检项：标签 + 数值，有比例时下面再压一条细条。
@Composable
private fun DeviceTile(
    palette: TvPalette,
    label: String,
    value: String,
    usedFraction: Float?,
    modifier: Modifier,
) {
    val fs = LocalTvFontScale.current
    Column(
        modifier
            .clip(RoundedCornerShape(11.dp))
            .background(palette.surface)
            .border(1.dp, palette.line, RoundedCornerShape(11.dp))
            .padding(horizontal = 10.dp, vertical = 8.dp),
    ) {
        Text(label, fontSize = (8 * fs).sp, color = palette.text3)
        Spacer(Modifier.height(2.dp))
        Text(
            value,
            fontSize = (11 * fs).sp,
            fontWeight = FontWeight.SemiBold,
            color = palette.text,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        Spacer(Modifier.height(5.dp))
        if (usedFraction == null) {
            // 没有比例的项目也占住这条高度，两排卡片才不会一高一矮。
            Spacer(Modifier.height(3.dp))
        } else {
            Box(Modifier.fillMaxWidth().height(3.dp).clip(CircleShape).background(palette.line)) {
                Box(
                    Modifier
                        .fillMaxWidth(usedFraction.coerceIn(0f, 1f))
                        .fillMaxHeight()
                        .clip(CircleShape)
                        .background(palette.accent),
                )
            }
        }
    }
}

/// 能力徽章：一个圆点 + 名字。亮着表示这台机器现在就有。
@Composable
private fun AbilityBadge(palette: TvPalette, label: String, on: Boolean, modifier: Modifier) {
    val fs = LocalTvFontScale.current
    Row(
        modifier
            .clip(RoundedCornerShape(9.dp))
            .background(if (on) palette.accentSoft else palette.surface)
            .border(1.dp, if (on) palette.accent.copy(alpha = 0.45f) else palette.line, RoundedCornerShape(9.dp))
            .padding(horizontal = 9.dp, vertical = 7.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            Modifier
                .size(6.dp)
                .clip(CircleShape)
                .background(if (on) palette.accent else palette.text3.copy(alpha = 0.4f)),
        )
        Spacer(Modifier.width(6.dp))
        Text(
            label,
            fontSize = (8.5 * fs).sp,
            fontWeight = if (on) FontWeight.SemiBold else FontWeight.Normal,
            color = if (on) palette.text else palette.text3,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/// 故障数字：大字号，颜色区分「失败 / 换线 / 拒绝」。
@Composable
private fun StatTile(palette: TvPalette, label: String, count: Int, color: Color, modifier: Modifier) {
    val fs = LocalTvFontScale.current
    Column(
        modifier
            .clip(RoundedCornerShape(11.dp))
            .background(palette.surface)
            .border(1.dp, palette.line, RoundedCornerShape(11.dp))
            .padding(horizontal = 10.dp, vertical = 8.dp),
    ) {
        Text(
            count.toString(),
            fontSize = (18 * fs).sp,
            fontWeight = FontWeight.Bold,
            color = if (count == 0) palette.text3 else color,
        )
        Text(label, fontSize = (8 * fs).sp, color = palette.text3, maxLines = 1)
    }
}

/// 心电图：最近 48 分钟，一分钟一格，越高越严重。
@Composable
private fun LogPulse(palette: TvPalette, lines: List<String>) {
    val buckets = remember(lines) { pulseBuckets(lines) }
    val danger = palette.danger
    val accent = palette.accent
    val line = palette.line
    Canvas(Modifier.fillMaxWidth().height(46.dp)) {
        val slot = size.width / buckets.size
        buckets.forEachIndexed { index, severity ->
            val height = when (severity) {
                2 -> size.height
                1 -> size.height * 0.62f
                0 -> size.height * 0.3f
                else -> size.height * 0.12f
            }
            val color = when (severity) {
                2 -> danger
                1 -> accent
                0 -> accent.copy(alpha = 0.55f)
                else -> line
            }
            drawRoundRect(
                color = color,
                topLeft = Offset(index * slot + slot * 0.18f, size.height - height),
                size = Size(slot * 0.64f, height),
                cornerRadius = CornerRadius(slot * 0.2f, slot * 0.2f),
            )
        }
    }
}

@Composable
private fun PulseLegend(palette: TvPalette, color: Color, text: String) {
    val fs = LocalTvFontScale.current
    Row(verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(5.dp).clip(CircleShape).background(color))
        Spacer(Modifier.width(4.dp))
        Text(text, fontSize = (8 * fs).sp, color = palette.text3, maxLines = 1)
    }
}

/// 致谢的一行：左边组件，右边用途。
@Composable
private fun CreditRow(palette: TvPalette, name: String, usage: String) {
    val fs = LocalTvFontScale.current
    Row(Modifier.fillMaxWidth().padding(vertical = 2.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(
            name,
            fontSize = (9 * fs).sp,
            fontWeight = FontWeight.Medium,
            color = palette.text2,
            maxLines = 1,
            modifier = Modifier.weight(1f),
        )
        Text(
            usage,
            fontSize = (8 * fs).sp,
            color = palette.text3,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

// ---------------------------------------------------------------- 取数

/// 「关于」页要读的一整组事实：进页读一次，别每个小组件各查一遍。
private class AboutFacts(
    val versionName: String,
    val versionCode: Long,
    val installedAt: Long,
    val packageName: String,
    val system: String,
    val device: String,
    val abi: String,
    val screen: String,
    val memTotal: Long,
    val memAvail: Long,
    val diskTotal: Long,
    val diskFree: Long,
    val network: String,
    val metered: Boolean,
    val host: String,
    val h264: Boolean,
    val h265: Boolean,
    val av1: Boolean,
    val upmix: Boolean,
    val night: TvNightMode,
    val catchUpChannels: Int,
    val uptimeMs: Long,
)

private fun readAboutFacts(context: Context, paired: Boolean, hostName: String?): AboutFacts {
    val info = runCatching { context.packageManager.getPackageInfo(context.packageName, 0) }.getOrNull()
    val versionCode = when {
        info == null -> 0L
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.P -> info.longVersionCode
        else -> info.versionCode.toLong()
    }
    val am = context.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
    val memory = ActivityManager.MemoryInfo().also { am?.getMemoryInfo(it) }
    val stat = runCatching { StatFs(context.filesDir.absolutePath) }.getOrNull()
    val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
    val caps = runCatching { cm?.getNetworkCapabilities(cm.activeNetwork) }.getOrNull()
    val network = when {
        caps == null -> "离线"
        caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "Wi-Fi"
        caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "有线"
        caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "蜂窝"
        else -> "其他"
    }
    val prefs = TvPrefs(context)
    val uptime = runCatching {
        SystemClock.elapsedRealtime() - android.os.Process.getStartElapsedRealtime()
    }.getOrDefault(0L)
    return AboutFacts(
        versionName = info?.versionName ?: "0.1",
        versionCode = versionCode,
        installedAt = info?.lastUpdateTime ?: 0L,
        packageName = context.packageName,
        system = "${Build.VERSION.RELEASE} · API ${Build.VERSION.SDK_INT}",
        device = "${Build.MANUFACTURER} ${Build.MODEL}".trim(),
        abi = Build.SUPPORTED_ABIS.firstOrNull() ?: "?",
        screen = "${context.resources.configuration.screenWidthDp} × ${context.resources.configuration.screenHeightDp} dp",
        memTotal = memory.totalMem,
        memAvail = memory.availMem,
        diskTotal = stat?.totalBytes ?: 0L,
        diskFree = stat?.availableBytes ?: 0L,
        network = network,
        metered = caps?.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED) == false,
        host = if (paired) hostName?.takeIf { it.isNotBlank() } ?: "已连接" else "未配对",
        h264 = hasHardwareDecoder("video/avc"),
        h265 = hasHardwareDecoder("video/hevc"),
        av1 = hasHardwareDecoder("video/av01"),
        upmix = prefs.soundMode != ai.luma.android.tv.player.TvSoundMode.Native,
        night = prefs.nightMode,
        catchUpChannels = TvCatchUpMemory(context).count(),
        uptimeMs = uptime,
    )
}

/// 有没有这个编码的硬件解码器。29 以下没有 isHardwareAccelerated，只能按命名排除软解。
private fun hasHardwareDecoder(mime: String): Boolean = runCatching {
    MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.any { info ->
        !info.isEncoder &&
            info.supportedTypes.any { it.equals(mime, ignoreCase = true) } &&
            isHardwareCodec(info)
    }
}.getOrDefault(false)

private fun isHardwareCodec(info: MediaCodecInfo): Boolean =
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
        info.isHardwareAccelerated
    } else {
        !info.name.contains("google", ignoreCase = true) && !info.name.contains(".sw.", ignoreCase = true)
    }

/// 最近 48 分钟，一分钟一格：2 = 有失败，1 = 换过线，0 = 只有普通记录，-1 = 空白。
private fun pulseBuckets(lines: List<String>): IntArray {
    val out = IntArray(48) { -1 }
    val now = Calendar.getInstance()
    val nowMs = now.get(Calendar.HOUR_OF_DAY) * 3_600_000 +
        now.get(Calendar.MINUTE) * 60_000 + now.get(Calendar.SECOND) * 1_000
    val pattern = Regex("^(\\d{2}):(\\d{2}):(\\d{2})")
    lines.forEach { line ->
        val match = pattern.find(line) ?: return@forEach
        val at = match.groupValues[1].toInt() * 3_600_000 +
            match.groupValues[2].toInt() * 60_000 + match.groupValues[3].toInt() * 1_000
        val ago = nowMs - at
        if (ago < 0 || ago >= 48 * 60_000) return@forEach
        val index = 47 - ago / 60_000
        val severity = when {
            line.contains("请求失败") || line.contains("失败") || line.contains("报错") -> 2
            line.contains("换线") -> 1
            else -> 0
        }
        if (index in out.indices && severity > out[index]) out[index] = severity
    }
    return out
}

/// 最后一笔失败说人话：时间 + 归类，不把整条异常甩出来。
private fun errorSummary(raw: String?): String {
    if (raw.isNullOrBlank()) return "这次还没有失败记录"
    val time = raw.take(12).trim()
    val reason = when {
        raw.contains("403") -> "403 拒绝"
        raw.contains("Too many redirects") -> "跳转过多"
        raw.contains("NoRouteToHost") -> "连不上主机"
        raw.contains("timeout", true) -> "超时"
        else -> "请求失败"
    }
    return "最后一次：$time · $reason"
}

private fun Long.ratioOf(total: Long): Float =
    if (total <= 0L) 0f else (this.toFloat() / total).coerceIn(0f, 1f)

private fun gbText(bytes: Long): String =
    if (bytes <= 0L) "—" else String.format(Locale.US, "%.1f", bytes / 1024f / 1024f / 1024f)

private fun humanBytes(bytes: Long): String = when {
    bytes > 1024 * 1024 -> "%.1f MB".format(bytes / 1024f / 1024f)
    bytes > 1024 -> "%.0f KB".format(bytes / 1024f)
    else -> "$bytes B"
}

private fun dateText(ms: Long): String =
    if (ms <= 0L) "未知" else SimpleDateFormat("yyyy-MM-dd", Locale.CHINA).format(Date(ms))

private fun durationText(ms: Long): String {
    if (ms <= 0L) return "刚刚"
    val minutes = ms / 60_000
    val hours = minutes / 60
    val rest = minutes % 60
    return when {
        hours > 0 -> "$hours 小时 $rest 分"
        minutes > 0 -> "$minutes 分"
        else -> "${ms / 1_000} 秒"
    }
}