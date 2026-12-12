package ai.luma.android.tv.live

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import ai.luma.android.tv.data.TvLogoKit
import ai.luma.android.tv.data.TvLogoStore
import ai.luma.android.tv.theme.*
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import kotlin.math.absoluteValue
import ai.luma.android.core.EPGData
import ai.luma.android.core.EPGProgram
import ai.luma.android.core.TVChannelInfo
import ai.luma.android.core.TvGuideSection
import ai.luma.android.core.TVGuideTaxonomy
import kotlinx.coroutines.delay
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

/// 直播时左右键各开一块贴在左边的面板，三者互斥；「我的」仍然在右侧。
/// 信号源单独成块（只做换线），节目单是另一块（一条时间线看已播 / 直播 / 待播）。
enum class LivePanel { Channels, Signal, Guide }

/// 台标：先读本地仓库（`files/logos`），没有才按「源里的 tvg-logo → 公共台标库」下一次并存盘。
/// 源里一半台标是白色 / 浅色透明 PNG，固定底色必然撞色：
/// 落盘后缩到 16×16 按 alpha 加权采样一次平均亮度——亮台标配深底、暗台标配浅底；
/// 什么都拿不到才落成「字牌」，不再出现一块空白方块。
@Composable
fun ChannelLogo(url: String?, name: String, size: Dp, corner: Dp = 9.dp) {
    val palette = LocalTvPalette.current
    val context = LocalContext.current
    // 本地文件优先：换源、断网、清图片缓存之后，台标都还在。
    var file by remember(name) { mutableStateOf(TvLogoStore.cached(context, name)) }
    // true = 亮台标（要深底）；false = 暗台标（要浅底）；null = 还没采样 / 没有可见像素。
    var bright by remember(name) { mutableStateOf(file?.let { LogoPlate.bright(it.absolutePath) }) }
    LaunchedEffect(name, url) {
        if (file != null) return@LaunchedEffect
        val saved = withContext(Dispatchers.IO) {
            // 先试 APK 里内置的那批（央视 + 卫视，断网也有，纯本地只花几毫秒），没有再走网络。
            TvLogoStore.bundled(context, name) ?: TvLogoStore.fetch(
                context,
                name,
                listOfNotNull(url?.takeIf { it.isNotBlank() }) + TvLogoKit.urlsFor(name),
            )
        }
        if (saved != null) {
            file = saved
            bright = withContext(Dispatchers.IO) { LogoPlate.bright(saved.absolutePath) }
        }
    }
    val monogram = file == null
    val tint = remember(name) { monogramColor(name) }
    val plate = when {
        monogram -> tint
        bright == true -> if (palette.dark) Color(0xFF262A33) else Color(0xFF1C1F27)
        bright == false -> if (palette.dark) Color(0xFFE6E8EC) else Color(0xFFF2F3F5)
        else -> palette.surface2
    }
    Box(
        Modifier
            .size(size)
            .clip(RoundedCornerShape(corner))
            .background(plate)
            .border(1.dp, if (monogram) Color.Transparent else palette.line, RoundedCornerShape(corner)),
        contentAlignment = Alignment.Center,
    ) {
        if (file != null) {
            coil.compose.AsyncImage(
                model = file,
                contentDescription = name,
                contentScale = androidx.compose.ui.layout.ContentScale.Fit,
                modifier = Modifier
                    .fillMaxSize()
                    .padding(size * 0.08f),
            )
        } else {
            // 还没拿到图（首次联网中）也先写字牌：换成真台标时尺寸一致，不会跳。
            Text(
                remember(name) { monogramText(name) },
                fontSize = (size.value * 0.34f).coerceIn(7f, 12f).sp,
                fontWeight = FontWeight.SemiBold,
                color = Color.White,
                maxLines = 1,
            )
        }
    }
}

/// 台标亮度结果按本地文件缓存：同一张图只采样一次，重开面板直接命中。
private object LogoPlate {
    private val cache = java.util.concurrent.ConcurrentHashMap<String, Boolean>()

    /// 有缓存读缓存；没有就解本地文件量一次并记住。
    fun bright(path: String): Boolean? {
        cache[path]?.let { return it }
        val source = runCatching { BitmapFactory.decodeFile(path) }.getOrNull() ?: return null
        val probed = probeLogoBright(source)
        source.recycle()
        if (probed != null) cache[path] = probed
        return probed
    }
}

/// 台标平均亮度：只统计不透明像素，避免半透明边缘把结果拉偏。
/// 返回 true 表示台标偏亮，需要深色底。
private fun probeLogoBright(source: Bitmap): Boolean? {
    if (source.width <= 0 || source.height <= 0) return null
    val side = 16
    val bitmap = Bitmap.createScaledBitmap(source, side, side, true)
    var sum = 0f
    var weight = 0f
    for (y in 0 until side) {
        for (x in 0 until side) {
            val px = bitmap.getPixel(x, y)
            val alpha = (px ushr 24 and 0xFF) / 255f
            if (alpha < 0.35f) continue
            val r = (px shr 16 and 0xFF) / 255f
            val g = (px shr 8 and 0xFF) / 255f
            val b = (px and 0xFF) / 255f
            sum += (0.299f * r + 0.587f * g + 0.114f * b) * alpha
            weight += alpha
        }
    }
    bitmap.recycle()
    if (weight < 2f) return null
    return sum / weight > 0.62f
}

/// 字牌文字：CCTV 系列统一收成「央视」，其余取台名前两个字。
private fun monogramText(name: String): String {
    val clean = name.substringBefore('(').substringBefore('（').trim()
    if (clean.startsWith("CCTV", ignoreCase = true)) return "央视"
    if (clean.startsWith("CGTN", ignoreCase = true)) return "环球"
    return clean.take(2)
}

private val MONOGRAM_TINTS = listOf(
    "#2F6FD0", "#1F7A63", "#C25A22", "#8C3346",
    "#4A4ACB", "#7A4A2C", "#C2437A", "#986827",
)

private fun monogramColor(name: String): Color {
    val index = (name.hashCode().absoluteValue) % MONOGRAM_TINTS.size
    return parseHexColor(MONOGRAM_TINTS[index]) ?: Color(0xFF2F6FD0)
}

/// 直播时的右上角入口：只留一个「我的」，不再把「我 / 菜单键」三样东西堆在一起。
@Composable
fun TvMeChip(onOpen: () -> Unit, modifier: Modifier = Modifier, focusable: Boolean = true) {
    val palette = LocalTvPalette.current
    var focused by remember { mutableStateOf(false) }
    Row(
        modifier
            .clip(RoundedCornerShape(999.dp))
            .background(if (focused) palette.accent else Color(0x99000000))
            .border(1.5.dp, if (focused) Color.White else Color(0x33FFFFFF), RoundedCornerShape(999.dp))
            // 面板打开时这颗胶囊被盖在下面：它不能再是焦点目标，
            // 否则右键会把焦点吸到看不见的它身上（选择框回不来）。
            // 注意 clickable 自带可聚焦，所以关闭时要整块换成只响应触摸的 pointerInput。
            .then(
                if (focusable) {
                    Modifier.clickable(
                        indication = null,
                        interactionSource = remember { MutableInteractionSource() },
                        onClick = onOpen,
                    )
                } else {
                    Modifier.pointerInput(Unit) { detectTapGestures { onOpen() } }
                },
            )
            .onFocusChanged { focused = it.isFocused }
            .padding(horizontal = 14.dp, vertical = 7.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            Modifier
                .size(8.dp)
                .clip(CircleShape)
                .background(if (focused) palette.accentInk else Color.White),
        )
        Spacer(Modifier.width(7.dp))
        Text(
            "我的",
            fontSize = 11.sp,
            fontWeight = FontWeight.SemiBold,
            color = if (focused) palette.accentInk else Color.White,
        )
    }
}

/// 直播顶部「正在播放」：平铺在画面上，不做卡片、不做渐变阴影。
/// `number` 用源里的台号（tvg-chno），与频道面板 / 换台台卡保持同一套编号。
@Composable
fun TvNowPlayingBar(
    number: String,
    channelName: String,
    logoURL: String?,
    isLive: Boolean,
    program: EPGProgram?,
    now: Long,
    modifier: Modifier = Modifier,
) {
    val palette = LocalTvPalette.current
    val fs = LocalTvFontScale.current
    val progress = program?.let {
        val span = (it.endMs - it.startMs).coerceAtLeast(1L)
        ((now - it.startMs).toFloat() / span).coerceIn(0f, 1f)
    }
    Column(modifier.widthIn(max = 760.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                number,
                fontSize = (25 * fs).sp,
                fontWeight = FontWeight.Bold,
                color = Color.White,
                modifier = Modifier.widthIn(min = 46.dp),
            )
            ChannelLogo(url = logoURL, name = channelName, size = 32.dp, corner = 7.dp)
            Spacer(Modifier.width(10.dp))
            Text(
                channelName,
                fontSize = (17 * fs).sp,
                fontWeight = FontWeight.SemiBold,
                color = Color.White,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Spacer(Modifier.width(8.dp))
            Text(
                if (isLive) "直播" else "回看",
                fontSize = (9 * fs).sp,
                color = if (isLive) palette.accentInk else Color.White,
                modifier = Modifier
                    .clip(RoundedCornerShape(999.dp))
                    .background(if (isLive) palette.accent else Color(0x66FFFFFF))
                    .padding(horizontal = 7.dp, vertical = 2.dp),
            )
        }
        Spacer(Modifier.height(4.dp))
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                program?.title ?: "节目单加载中…",
                fontSize = (12.5 * fs).sp,
                color = Color.White.copy(alpha = 0.82f),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f, fill = false),
            )
            if (program != null && progress != null) {
                Spacer(Modifier.width(10.dp))
                Text(clockText(program.startMs), fontSize = (9 * fs).sp, color = Color.White.copy(alpha = 0.7f))
                Spacer(Modifier.width(6.dp))
                Box(Modifier.width(96.dp).height(2.dp).clip(CircleShape).background(Color.White.copy(alpha = 0.25f))) {
                    Box(Modifier.fillMaxWidth(progress).height(2.dp).clip(CircleShape).background(palette.accent))
                }
                Spacer(Modifier.width(6.dp))
                Text(clockText(program.endMs), fontSize = (9 * fs).sp, color = Color.White.copy(alpha = 0.7f))
            }
        }
    }
}

/// 预约到点提醒：盖在直播画面上，OK 切台、返回稍后。
@Composable
fun TvBookingReminder(
    title: String,
    channelName: String,
    startMs: Long,
    modifier: Modifier = Modifier,
) {
    val palette = LocalTvPalette.current
    val fs = LocalTvFontScale.current
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(startMs) {
        while (true) {
            delay(1_000)
            now = System.currentTimeMillis()
        }
    }
    val seconds = ((startMs - now) / 1_000L).toInt()
    val status = when {
        seconds > 0 -> "还有 $seconds 秒开始"
        seconds > -60 -> "正在开始"
        else -> "已开播 ${(-seconds) / 60} 分钟"
    }

    Row(
        modifier
            .clipToBounds()
            .clip(RoundedCornerShape(14.dp))
            .background(Color.Black.copy(alpha = 0.82f))
            .border(1.5.dp, palette.accent, RoundedCornerShape(14.dp))
            .padding(horizontal = 16.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            Modifier
                .width(4.dp)
                .height(34.dp)
                .clip(CircleShape)
                .background(palette.accent),
        )
        Spacer(Modifier.width(12.dp))
        Column {
            Text(
                "预约提醒 · $status",
                fontSize = (9 * fs).sp,
                color = palette.accent,
            )
            Text(
                title,
                fontSize = (14 * fs).sp,
                fontWeight = FontWeight.SemiBold,
                color = Color.White,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                channelName.ifBlank { "这一个台" },
                fontSize = (9.5 * fs).sp,
                color = Color(0xB3FFFFFF),
                maxLines = 1,
            )
        }
        Spacer(Modifier.width(18.dp))
        Text(
            "OK 切过去 · 返回 稍后",
            fontSize = (9.5 * fs).sp,
            color = Color(0xCCFFFFFF),
        )
    }
}

/// 遥控器提示：只在第一次进台后浮出 9 秒，纯文字，没有底板。
@Composable
fun TvKeyCoachBar(modifier: Modifier = Modifier) {
    Row(modifier, verticalAlignment = Alignment.CenterVertically) {
        listOf("↑↓ 换台", "长按 ↑ 回上一个台", "← 频道", "→ 信号源（连按换线）", "OK 节目单", "音效键 声音", "菜单 我的").forEachIndexed { index, text ->
            if (index > 0) {
                Text("·", fontSize = 10.sp, color = Color(0x66FFFFFF), modifier = Modifier.padding(horizontal = 8.dp))
            }
            Text(text, fontSize = 10.sp, color = Color(0xCCFFFFFF))
        }
    }
}

// ---------------------------------------------------------------- 频道面板（分组 + 频道）
