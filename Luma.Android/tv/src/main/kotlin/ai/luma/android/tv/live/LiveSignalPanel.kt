package ai.luma.android.tv.live

/// 切换源：右下角一块快速操作小窗。只看线路，不做别的事。
/// 编号 1 2 3 直接对应遥控器数字键。

import ai.luma.android.tv.theme.*
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.nativeKeyCode
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay

@Composable
fun TvSignalPanelHost(
    visible: Boolean,
    channelName: String,
    lines: List<String>,
    activeLine: String?,
    lineLatency: Map<String, Int>,
    /// 当前流的分辨率与码率（宽、高、kbps）：拿不到时传 null，面板只显示线路。
    stats: Triple<Int, Int, Int>? = null,
    probing: Boolean,
    probed: Boolean,
    /// 用户自己标记为「错台」的线路：仍列在末尾，长按可恢复。
    userBlocked: Set<String> = emptySet(),
    /// 优选源自己的线路：只在这批里标「最快」，别的源的同名线仍可手选。
    trusted: Set<String> = emptySet(),
    onPickLine: (String) -> Unit,
    onProbe: () -> Unit,
    onToggleBlock: (String) -> Unit = {},
    /// 右键：换下一条线路（面板不关，接着按就是一路换下去）。
    onNextLine: () -> Unit = {},
    onSettings: () -> Unit,
    onClose: () -> Unit,
) {
    if (!visible) return
    Box(
        Modifier.fillMaxSize().padding(18.dp),
        contentAlignment = Alignment.BottomEnd,
    ) {
        TvSignalWindow(
            channelName = channelName,
            lines = lines,
            activeLine = activeLine,
            latency = lineLatency,
            stats = stats,
            probing = probing,
            probed = probed,
            userBlocked = userBlocked,
            trusted = trusted,
            onPickLine = onPickLine,
            onProbe = onProbe,
            onToggleBlock = onToggleBlock,
            onNextLine = onNextLine,
            onSettings = onSettings,
            onClose = onClose,
        )
    }
}

@Composable
private fun TvSignalWindow(
    channelName: String,
    lines: List<String>,
    activeLine: String?,
    latency: Map<String, Int>,
    stats: Triple<Int, Int, Int>?,
    probing: Boolean,
    probed: Boolean,
    userBlocked: Set<String>,
    trusted: Set<String>,
    onPickLine: (String) -> Unit,
    onProbe: () -> Unit,
    onToggleBlock: (String) -> Unit,
    onNextLine: () -> Unit,
    onSettings: () -> Unit,
    onClose: () -> Unit,
) {
    val palette = LocalTvPalette.current
    val fs = LocalTvFontScale.current
    val windowFocus = remember { FocusRequester() }
    var cursor by remember { mutableIntStateOf(0) }
    // 长按 OK = 标记 / 恢复这条线路：遥控器按住会连发 KeyDown，用两个标记保证只触发一次。
    var centerHeld by remember { mutableStateOf(false) }
    var centerLong by remember { mutableStateOf(false) }
    // 「最快」只在没被硬拉黑、也没被用户标记错台的线路里选：
    // 错台线路测出来再快也不能推荐；非优选源的线也不参与自动推荐。
    val fastestPool = (if (trusted.isEmpty()) lines else lines.filter { it in trusted })
        .filterNot { it in userBlocked || ai.luma.android.tv.data.TvSourceBlocklist.hardBlocks(it) }
    val fastest = fastestPool
        .mapNotNull { url -> latency[url]?.takeIf { it > 0 }?.let { url to it } }
        .minByOrNull { it.second }
        ?.first
    val total = lines.size + 1

    LaunchedEffect(Unit) {
        // 同上：拿不到焦点就重试，别让信号源面板变成按不动的死面板。
        for (attempt in 0 until 3) {
            delay(if (attempt == 0) 30L else 60L)
            if (runCatching { windowFocus.requestFocus() }.isSuccess) break
        }
        cursor = lines.indexOf(activeLine).takeIf { it >= 0 } ?: 0
        if (lines.size > 1) onProbe()
    }

    // 连按右键换线时，光标要跟着「正在用」的那条走，别停在换之前的位置上。
    LaunchedEffect(activeLine) {
        lines.indexOf(activeLine).takeIf { it >= 0 }?.let { cursor = it }
    }

    fun activate() {
        when {
            cursor < lines.size -> lines.getOrNull(cursor)?.let(onPickLine)
            else -> onProbe()
        }
    }

    Column(
        Modifier
            .width(376.dp)
            .clip(RoundedCornerShape(16.dp))
            .background(palette.bg)
            .border(1.dp, palette.line, RoundedCornerShape(16.dp))
            .focusRequester(windowFocus)
            .onPreviewKeyEvent { event ->
                // 线路行上的 OK：短按切换，长按标记 / 恢复「错台」。
                val center = event.key == Key.DirectionCenter || event.key == Key.Enter
                if (center && cursor < lines.size) {
                    when (event.type) {
                        KeyEventType.KeyDown -> {
                            if (event.nativeKeyEvent.repeatCount > 0) {
                                if (!centerLong) {
                                    centerLong = true
                                    onToggleBlock(lines[cursor])
                                }
                            } else {
                                centerHeld = true
                            }
                            return@onPreviewKeyEvent true
                        }

                        KeyEventType.KeyUp -> {
                            if (centerHeld && !centerLong) activate()
                            centerHeld = false
                            centerLong = false
                            return@onPreviewKeyEvent true
                        }

                        else -> Unit
                    }
                }
                if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                // 数字键直选：1..9 对应第 1..9 条线路。
                val number = numberKey(event.key)
                if (number != null) {
                    lines.getOrNull(number - 1)?.let(onPickLine)
                    return@onPreviewKeyEvent true
                }
                when (event.key) {
                    Key.DirectionUp -> {
                        cursor = (cursor - 1).coerceAtLeast(0)
                        true
                    }

                    Key.DirectionDown -> {
                        cursor = (cursor + 1).coerceAtMost(total - 1)
                        true
                    }

                    Key.DirectionCenter, Key.Enter -> {
                        // 光标在「重新测速」那一行。
                        activate()
                        true
                    }

                    Key.DirectionLeft, Key.Back -> {
                        onClose()
                        true
                    }

                    // 右键：直接换下一条线路，面板留着不关——连按就是一路快速换线。
                    // 只认第一次按下，按住产生的重复键不再连着跳好几条。
                    Key.DirectionRight -> {
                        if (event.nativeKeyEvent.repeatCount == 0) onNextLine()
                        true
                    }

                    Key.Menu -> {
                        onSettings()
                        true
                    }

                    Key.Info -> {
                        onProbe()
                        true
                    }

                    else -> false
                }
            }
            .focusable()
            .padding(horizontal = 14.dp, vertical = 12.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("信号源", fontSize = (14 * fs).sp, fontWeight = FontWeight.SemiBold, color = palette.text)
            Spacer(Modifier.width(8.dp))
            Text(channelName, fontSize = (9 * fs).sp, color = palette.text3, maxLines = 1, overflow = TextOverflow.Ellipsis)
            // 分辨率 / 码率：只看「是不是高清、码率够不够」，不铺图表。
            stats?.let { (width, height, kbps) ->
                if (height > 0) {
                    Text(
                        " · ${width}×$height" + if (kbps > 0) " · ${kbps}kbps" else "",
                        fontSize = (8.5 * fs).sp,
                        color = palette.text3,
                        maxLines = 1,
                    )
                }
            }
            Spacer(Modifier.weight(1f))
            if (probing) {
                CircularProgressIndicator(color = palette.accent, strokeWidth = 1.5.dp, modifier = Modifier.size(12.dp))
            }
        }
        Text(
            "数字键直选 · OK 换线 · → 换下一条 · 长按 OK 标记错台 · Info 重测 · ← 收起",
            fontSize = (8.5 * fs).sp,
            color = palette.text3,
            modifier = Modifier.padding(top = 2.dp, bottom = 7.dp),
        )
        LazyColumn(Modifier.heightIn(max = 372.dp)) {
            items(lines.size, key = { lines[it] }) { index ->
                SignalLine(
                    palette = palette,
                    number = index + 1,
                    url = lines[index],
                    playing = lines[index] == activeLine,
                    fastest = lines[index] == fastest,
                    ms = latency[lines[index]],
                    probing = probing,
                    probed = probed,
                    cursor = index == cursor,
                    blockedReason = if (lines[index] in userBlocked) {
                        "已标记错台"
                    } else {
                        ai.luma.android.tv.data.TvSourceBlocklist.reason(lines[index])
                    },
                    onClick = { onPickLine(lines[index]) },
                    onLongPress = { onToggleBlock(lines[index]) },
                )
            }
            item {
                Text(
                    // 手选的线会被记住（并锁住，测速不再覆盖），所以「重新测速」等于交回自动选线。
                    if (probing) "正在重新测速…" else "重新测速 · 交回自动选线",
                    fontSize = (9.5 * fs).sp,
                    color = if (cursor == lines.size) palette.accent else palette.text3,
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(top = 2.dp)
                        .clip(RoundedCornerShape(8.dp))
                        .then(
                            if (cursor == lines.size) {
                                Modifier.background(palette.accentSoft).border(1.dp, palette.accent, RoundedCornerShape(8.dp))
                            } else {
                                Modifier
                            },
                        )
                        .padding(horizontal = 8.dp, vertical = 7.dp),
                )
            }
        }
    }
}

@Composable
private fun SignalLine(
    palette: TvPalette,
    number: Int,
    url: String,
    playing: Boolean,
    fastest: Boolean,
    ms: Int?,
    probing: Boolean,
    probed: Boolean,
    cursor: Boolean,
    /// 内置黑名单命中的原因：仍然列出这条线，但把「为什么」写在名字后面。
    blockedReason: String? = null,
    /// 鼠标 / 触摸：点一下就切到这条线；长按标记 / 恢复「错台」。遥控器走上下 + OK / 长按 OK。
    onClick: () -> Unit = {},
    onLongPress: () -> Unit = {},
) {
    val fs = LocalTvFontScale.current
    Row(
        Modifier
            .fillMaxWidth()
            .padding(vertical = 1.5.dp)
            .clip(RoundedCornerShape(8.dp))
            .pointerInput(url) {
                detectTapGestures(
                    onTap = { onClick() },
                    onLongPress = { onLongPress() },
                )
            }
            .then(
                if (cursor) {
                    Modifier.background(palette.accentSoft).border(1.5.dp, palette.accent, RoundedCornerShape(8.dp))
                } else {
                    Modifier
                },
            )
            .padding(horizontal = 8.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        // 编号就是遥控器上的数字键
        Box(
            Modifier
                .width(17.dp)
                .heightIn(min = 17.dp)
                .clip(CircleShape)
                .background(if (playing || cursor) palette.accent else palette.line),
            contentAlignment = Alignment.Center,
        ) {
            Text(
                number.toString(),
                fontSize = (9 * fs).sp,
                fontWeight = FontWeight.SemiBold,
                color = if (playing || cursor) palette.accentInk else palette.text3,
            )
        }
        Spacer(Modifier.width(7.dp))
        Column(Modifier.weight(1f)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(lineKind(url), fontSize = (9 * fs).sp, color = palette.text2)
                if (playing) {
                    Spacer(Modifier.width(6.dp))
                    Text("正在用", fontSize = (8.5 * fs).sp, color = palette.accent)
                } else if (fastest) {
                    Spacer(Modifier.width(6.dp))
                    Text("最快", fontSize = (8.5 * fs).sp, color = palette.ok)
                }
                if (blockedReason != null) {
                    Spacer(Modifier.width(6.dp))
                    Text(
                        "已屏蔽 · $blockedReason",
                        fontSize = (8.5 * fs).sp,
                        color = palette.danger,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            Text(
                url.substringAfter("://").take(40),
                fontSize = (8.5 * fs).sp,
                color = palette.text3,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        Spacer(Modifier.width(8.dp))
        Text(
            when {
                blockedReason != null -> "已屏蔽"
                ms != null && ms > 0 -> "${ms}ms"
                probing -> "测速中…"
                probed -> "无响应"
                else -> "未测速"
            },
            fontSize = (9 * fs).sp,
            color = when {
                blockedReason != null -> palette.danger
                ms != null && ms > 0 && ms < 800 -> palette.ok
                probed -> palette.text3.copy(alpha = 0.7f)
                else -> palette.text3
            },
        )
    }
}

/// 遥控器数字键 → 1..9；不是数字键返回 null。
private fun numberKey(key: Key): Int? = when (key) {
    Key.One, Key.NumPad1 -> 1
    Key.Two, Key.NumPad2 -> 2
    Key.Three, Key.NumPad3 -> 3
    Key.Four, Key.NumPad4 -> 4
    Key.Five, Key.NumPad5 -> 5
    Key.Six, Key.NumPad6 -> 6
    Key.Seven, Key.NumPad7 -> 7
    Key.Eight, Key.NumPad8 -> 8
    Key.Nine, Key.NumPad9 -> 9
    else -> null
}