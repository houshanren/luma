package ai.luma.android.tv.onboarding

import ai.luma.android.core.HostSession
import ai.luma.android.tv.TvHostLinkState
import ai.luma.android.tv.data.TvPrefs
import ai.luma.android.tv.live.TvSkillCodeInline
import ai.luma.android.tv.theme.TvPalette
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay

// MARK: - 第四步：接入（主机 / 技能码 / AI 开关）

@Composable
internal fun HostStep(
    palette: TvPalette,
    link: TvHostLinkState,
    session: HostSession,
    onManualPair: () -> Unit,
    /// 壳层底栏「下一步」的焦点：本页最后一行往下就落到它。
    nextFocus: FocusRequester,
    /// 底栏按 ↑ 的信号：把焦点收回本页第一排。
    footerUp: Int,
) {
    val context = LocalContext.current
    val prefs = remember { TvPrefs(context) }
    val hostFocus = remember { FocusRequester() }
    val scanFocus = remember { FocusRequester() }
    val manualFocus = remember { FocusRequester() }
    val deleteFocus = remember { FocusRequester() }
    val skillFocus = remember { FocusRequester() }
    val aiFocus = remember { FocusRequester() }
    var deleteArmed by remember { mutableStateOf(false) }
    var aiEnabled by remember { mutableStateOf(prefs.aiEnabled) }

    // 删除是两步操作：三秒内没有再按就自动收回，避免误删。
    LaunchedEffect(deleteArmed) {
        if (!deleteArmed) return@LaunchedEffect
        delay(3_000)
        deleteArmed = false
    }
    // 进这一页就开始扫：主机状态是这一页最该先确认的事。
    LaunchedEffect(Unit) {
        if (!link.isLinked && link.hosts.isEmpty() && !link.scanning) link.start()
    }
    // 进页面默认停在底栏「下一步」（壳层负责），这里只留「底栏按 ↑ 回本页设置」的落点。
    // 底栏按 ↑：回到本页设置（主机那张卡）；请求两遍，防止撞上布局落空。
    // 记住进入这一页时的计数：在别的页按过 ↑ 不能带进来，否则一翻页就把默认落点抢走。
    val enteredAtUp = remember { footerUp }
    LaunchedEffect(footerUp) {
        if (footerUp == enteredAtUp) return@LaunchedEffect
        repeat(2) {
            runCatching { hostFocus.requestFocus() }
            kotlinx.coroutines.delay(60)
        }
    }

    fun rescan() {
        link.retry()
        android.widget.Toast.makeText(context, "正在重新扫描局域网", android.widget.Toast.LENGTH_SHORT).show()
    }

    Column(
        Modifier.fillMaxSize().padding(horizontal = 32.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Spacer(Modifier.height(2.dp))
        Text("接入", fontSize = 26.sp, fontWeight = FontWeight.Bold, color = palette.text)
        Text(
            "进这一页就在扫；扫到主机点 OK 接入，扫不到按「重新扫描」。",
            fontSize = 10.5.sp,
            color = palette.text2,
            modifier = Modifier.padding(top = 3.dp),
        )

        Spacer(Modifier.height(10.dp))
        // 左边主机、右边技能码：两块并排，一眼看清「谁连上了」和「码在哪」。
        Row(
            Modifier.widthIn(max = 1020.dp).fillMaxWidth().weight(1f),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            // ---- 左：主机（雷达 + 操作 + AI 开关，AI 属于主机能力，不单独成卡）----
            Column(
                Modifier
                    .weight(0.58f)
                    .fillMaxHeight()
                    .clip(RoundedCornerShape(18.dp))
                    .background(palette.surface)
                    .border(1.dp, palette.line, RoundedCornerShape(18.dp))
                    .padding(12.dp),
            ) {
                CardHeader(
                    palette = palette,
                    title = "主机",
                    detail = when {
                        link.isLinked -> "已连接 · ${session.hostName ?: "主机"}"
                        link.scanning -> "正在扫描局域网…"
                        else -> "同一 Wi-Fi 下自动发现"
                    },
                    highlight = link.isLinked,
                )
                Spacer(Modifier.height(8.dp))
                FocusBlock(
                    palette = palette,
                    focusRequester = hostFocus,
                    onDown = { scanFocus.requestFocus() },
                    onOk = { rescan() },
                    modifier = Modifier.fillMaxWidth().weight(1f),
                ) {
                    RadarScan(
                        palette = palette,
                        link = link,
                        modifier = Modifier.fillMaxSize(),
                    )
                }
                Spacer(Modifier.height(9.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    GhostButton(
                        label = if (link.isLinked) "重新探测" else "重新扫描",
                        palette = palette,
                        focusRequester = scanFocus,
                        onLeft = { scanFocus.requestFocus() },
                        onRight = { if (link.isLinked) deleteFocus.requestFocus() else manualFocus.requestFocus() },
                        onUp = { hostFocus.requestFocus() },
                        onDown = { aiFocus.requestFocus() },
                        onClick = { rescan() },
                    )
                    GhostButton(
                        label = if (link.isLinked) "删除主机" else "手动填地址",
                        palette = palette,
                        focusRequester = if (link.isLinked) deleteFocus else manualFocus,
                        onLeft = { scanFocus.requestFocus() },
                        onRight = { if (link.isLinked) manualFocus.requestFocus() else manualFocus.requestFocus() },
                        onUp = { hostFocus.requestFocus() },
                        onDown = { aiFocus.requestFocus() },
                        onClick = {
                            if (!link.isLinked) {
                                onManualPair()
                            } else if (deleteArmed) {
                                link.unpair()
                                deleteArmed = false
                                android.widget.Toast.makeText(context, "已删除这台主机", android.widget.Toast.LENGTH_SHORT).show()
                            } else {
                                deleteArmed = true
                                android.widget.Toast.makeText(context, "再按一次删除这台主机", android.widget.Toast.LENGTH_SHORT).show()
                            }
                        },
                    )
                    if (link.isLinked) {
                        GhostButton(
                            label = "手动填地址",
                            palette = palette,
                            focusRequester = manualFocus,
                            onLeft = { deleteFocus.requestFocus() },
                            onRight = { manualFocus.requestFocus() },
                            onUp = { hostFocus.requestFocus() },
                            onDown = { aiFocus.requestFocus() },
                            onClick = onManualPair,
                        )
                    }
                }
                Spacer(Modifier.height(8.dp))
                // AI 助手是主机上的能力：放在主机卡里，不再单开一张卡。
                AiSwitchCard(
                    palette = palette,
                    enabled = aiEnabled,
                    paired = session.isPaired,
                    focusRequester = aiFocus,
                    onUp = { scanFocus.requestFocus() },
                    onDown = { nextFocus.requestFocus() },
                    onToggle = {
                        aiEnabled = !aiEnabled
                        prefs.aiEnabled = aiEnabled
                    },
                )
            }

            // ---- 右：技能码（导入电视与影院片源的唯一凭据）----
            Column(
                Modifier
                    .weight(0.42f)
                    .fillMaxHeight()
                    .clip(RoundedCornerShape(18.dp))
                    .background(palette.surface)
                    .border(1.dp, palette.line, RoundedCornerShape(18.dp))
                    .padding(12.dp),
            ) {
                CardHeader(
                    palette = palette,
                    title = "技能码",
                    detail = "把这串码填进手机端，电视、影院与本地片库一次导进来",
                )
                Spacer(Modifier.height(10.dp))
                TvSkillCodeInline(
                    session = session,
                    palette = palette,
                    compact = true,
                    triggerRequester = skillFocus,
                )
                Spacer(Modifier.height(12.dp))
                // 三步说明：码是干嘛的、在哪儿填、填完会发生什么，一眼看完。
                listOf(
                    "① 手机端打开「拾光」",
                    "② 在导入页输入这 5 位码",
                    "③ 电视、影院与本地片库自动导入，这边不用再配",
                ).forEach { line ->
                    Text(
                        line,
                        fontSize = 10.sp,
                        color = palette.text2,
                        modifier = Modifier.padding(vertical = 5.dp),
                    )
                }
                Spacer(Modifier.height(10.dp))
                Text(
                    "码只用来导入资源，和主机名一起记在手机上；丢了重新生成即可。",
                    fontSize = 8.5.sp,
                    color = palette.text3,
                )
                Spacer(Modifier.weight(1f))
                Text(
                    "不连主机也能看电视、影院与本地片库；连上之后多出「主机图库」与 AI 回答。",
                    fontSize = 8.5.sp,
                    color = palette.text3,
                )
            }
        }

        Spacer(Modifier.height(4.dp))
    }
}

/// 卡片的抬头：左边标题 + 一行状态，右边一个小圆点（连上了就亮）。
@Composable
private fun CardHeader(
    palette: TvPalette,
    title: String,
    detail: String,
    highlight: Boolean = false,
) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Box(
            Modifier
                .size(6.dp)
                .clip(CircleShape)
                .background(if (highlight) palette.accent else palette.lineStrong),
        )
        Spacer(Modifier.width(7.dp))
        Text(title, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = palette.text)
        Spacer(Modifier.width(8.dp))
        Text(detail, fontSize = 9.sp, color = if (highlight) palette.accent else palette.text3, maxLines = 1)
    }
}

/// 雷达：波纹一圈圈往外扫，中间是主机剪影；扫到就亮，两侧浮出小点。
@Composable
private fun RadarScan(
    palette: TvPalette,
    link: TvHostLinkState,
    modifier: Modifier = Modifier,
) {
    val transition = rememberInfiniteTransition(label = "radar")
    val sweep by transition.animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(tween(3_200, easing = LinearEasing), RepeatMode.Restart),
        label = "radarSweep",
    )
    val pulse by transition.animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(tween(2_400, easing = LinearEasing), RepeatMode.Restart),
        label = "radarPulse",
    )
    val accent = palette.accent
    val linked = link.isLinked

    Box(
        modifier
            .clip(RoundedCornerShape(18.dp))
            .background(
                androidx.compose.ui.graphics.Brush.verticalGradient(
                    listOf(
                        if (palette.dark) androidx.compose.ui.graphics.Color(0xFF141A18) else androidx.compose.ui.graphics.Color(0xFFEFEAE0),
                        if (palette.dark) androidx.compose.ui.graphics.Color(0xFF0C100F) else androidx.compose.ui.graphics.Color(0xFFE2DCD1),
                    ),
                ),
            ),
        contentAlignment = Alignment.Center,
    ) {
        androidx.compose.foundation.Canvas(Modifier.fillMaxSize()) {
            val center = androidx.compose.ui.geometry.Offset(size.width / 2f, size.height * 0.52f)
            val maxRadius = size.minDimension * 0.46f
            // 三圈刻度
            repeat(3) { ring ->
                val radius = maxRadius * (0.36f + ring * 0.30f)
                drawCircle(
                    color = accent.copy(alpha = 0.10f + ring * 0.03f),
                    radius = radius,
                    center = center,
                    style = androidx.compose.ui.graphics.drawscope.Stroke(width = 1.2f),
                )
            }
            // 十字
            drawLine(accent.copy(alpha = 0.10f), center.copy(x = center.x - maxRadius), center.copy(x = center.x + maxRadius), 1f)
            drawLine(accent.copy(alpha = 0.10f), center.copy(y = center.y - maxRadius), center.copy(y = center.y + maxRadius), 1f)
            // 外扫的波纹
            if (!linked) {
                val wave = maxRadius * pulse
                drawCircle(
                    color = accent.copy(alpha = 0.35f * (1f - pulse)),
                    radius = wave,
                    center = center,
                    style = androidx.compose.ui.graphics.drawscope.Stroke(width = 2f),
                )
            }
            // 扫描扇形
            rotate(sweep * 360f, pivot = center) {
                drawArc(
                    brush = androidx.compose.ui.graphics.Brush.sweepGradient(
                        listOf(accent.copy(alpha = 0f), accent.copy(alpha = 0.30f)),
                        center = center,
                    ),
                    startAngle = -18f,
                    sweepAngle = 42f,
                    useCenter = true,
                    topLeft = androidx.compose.ui.geometry.Offset(center.x - maxRadius, center.y - maxRadius),
                    size = androidx.compose.ui.geometry.Size(maxRadius * 2f, maxRadius * 2f),
                )
            }
            // 主机剪影：一台躺在桌上的小盒子
            val boxW = size.minDimension * 0.22f
            val boxH = boxW * 0.62f
            val boxLeft = center.x - boxW / 2
            val boxTop = center.y - boxH / 2
            drawRoundRect(
                color = if (palette.dark) androidx.compose.ui.graphics.Color(0xFF20262B) else androidx.compose.ui.graphics.Color(0xFF3A4046),
                topLeft = androidx.compose.ui.geometry.Offset(boxLeft, boxTop),
                size = androidx.compose.ui.geometry.Size(boxW, boxH),
                cornerRadius = androidx.compose.ui.geometry.CornerRadius(6f),
            )
            drawRoundRect(
                color = if (linked) accent else androidx.compose.ui.graphics.Color.White.copy(alpha = 0.18f),
                topLeft = androidx.compose.ui.geometry.Offset(boxLeft + boxW * 0.12f, boxTop + boxH * 0.20f),
                size = androidx.compose.ui.geometry.Size(boxW * 0.52f, boxH * 0.10f),
                cornerRadius = androidx.compose.ui.geometry.CornerRadius(2f),
            )
            drawCircle(
                color = if (linked) accent else accent.copy(alpha = 0.35f),
                radius = boxW * 0.05f,
                center = androidx.compose.ui.geometry.Offset(boxLeft + boxW * 0.80f, boxTop + boxH * 0.25f),
            )
            // 扫到的设备：四角小点，连接后亮起
            listOf(0.28f, 0.72f).forEachIndexed { index, fx ->
                val dot = androidx.compose.ui.geometry.Offset(size.width * fx, center.y + maxRadius * (if (index == 0) -0.42f else 0.38f))
                drawCircle(
                    color = if (linked) accent.copy(alpha = 0.85f) else accent.copy(alpha = 0.22f),
                    radius = 4f,
                    center = dot,
                )
            }
        }

        Column(
            Modifier.align(Alignment.BottomCenter).padding(bottom = 12.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Text(
                when {
                    linked -> "已连接 · ${link.linkedName ?: "主机"}"
                    link.verifyCode != null -> "请在主机上点「允许」· 码 ${link.verifyCode}"
                    link.requestingName != null -> "正在申请接入 ${link.requestingName}…"
                    link.scanning -> "正在扫描局域网…"
                    link.error != null -> link.error ?: "扫描失败"
                    else -> "没扫到主机 · 按 OK 重新扫描"
                },
                fontSize = 11.sp,
                fontWeight = FontWeight.SemiBold,
                color = if (linked) accent else palette.text2,
            )
            Text(
                "OK 重新扫描 · 菜单 我的 · 同一 Wi-Fi 下自动发现",
                fontSize = 8.5.sp,
                color = palette.text3,
                modifier = Modifier.padding(top = 2.dp),
            )
        }
    }
}

/// 整块可聚焦的外框：焦点落在这一块上时描一圈强调色，OK 触发这块的主操作。
@Composable
private fun FocusBlock(
    palette: TvPalette,
    focusRequester: FocusRequester,
    onDown: () -> Unit,
    onOk: () -> Unit,
    modifier: Modifier = Modifier,
    content: @Composable () -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    Box(
        modifier
            .clip(RoundedCornerShape(18.dp))
            .border(
                width = if (focused) 2.dp else 0.dp,
                color = if (focused) palette.accent else androidx.compose.ui.graphics.Color.Transparent,
                shape = RoundedCornerShape(18.dp),
            )
            .focusRequester(focusRequester)
            .onPreviewKeyEvent { event ->
                if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                when (event.key) {
                    Key.DirectionUp -> true
                    Key.DirectionDown -> { onDown(); true }
                    Key.DirectionCenter, Key.Enter -> { onOk(); true }
                    Key.DirectionLeft, Key.DirectionRight -> true
                    else -> false
                }
            }
            .onFocusChanged { focused = it.isFocused }
            .focusable()
            .clickable(
                indication = null,
                interactionSource = remember { MutableInteractionSource() },
            ) { onOk() },
    ) {
        content()
    }
}

/// AI 助手：一行字 + 一个开关，不做问句列表。
@Composable
private fun AiSwitchCard(
    palette: TvPalette,
    enabled: Boolean,
    paired: Boolean,
    focusRequester: FocusRequester,
    onUp: () -> Unit,
    onDown: () -> Unit,
    onToggle: () -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    Row(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(if (enabled) palette.accentSoft else palette.surface)
            .border(
                if (focused) 2.dp else 1.dp,
                when {
                    focused -> palette.accent
                    enabled -> palette.accent.copy(alpha = 0.5f)
                    else -> palette.line
                },
                RoundedCornerShape(12.dp),
            )
            .focusRequester(focusRequester)
            .onPreviewKeyEvent { event ->
                if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                when (event.key) {
                    Key.DirectionUp -> { onUp(); true }
                    Key.DirectionDown -> { onDown(); true }
                    Key.DirectionCenter, Key.Enter -> { onToggle(); true }
                    Key.DirectionLeft, Key.DirectionRight -> true
                    else -> false
                }
            }
            .onFocusChanged { focused = it.isFocused }
            .focusable()
            .clickable(
                indication = null,
                interactionSource = remember { MutableInteractionSource() },
            ) { onToggle() }
            .padding(horizontal = 13.dp, vertical = 11.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            Modifier
                .size(30.dp)
                .clip(RoundedCornerShape(9.dp))
                .background(palette.accent.copy(alpha = 0.16f)),
            contentAlignment = Alignment.Center,
        ) {
            Text("AI", fontSize = 11.sp, fontWeight = FontWeight.Bold, color = palette.accent)
        }
        Spacer(Modifier.width(10.dp))
        Column(Modifier.weight(1f)) {
            Text("AI 助手", fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold, color = palette.text)
            Text(
                when {
                    !enabled -> "已关闭 · 语音键只做搜索"
                    paired -> "已开启 · 推理在主机，模型与 Key 不出家门"
                    else -> "已开启 · 连上主机后可用"
                },
                fontSize = 8.5.sp,
                color = if (enabled) palette.text3 else palette.text3,
                maxLines = 1,
            )
        }
        // 开关本体：开是实心胶囊，关是空槽。
        Box(
            Modifier
                .size(width = 34.dp, height = 19.dp)
                .clip(RoundedCornerShape(999.dp))
                .background(if (enabled) palette.accent else palette.lineStrong),
            contentAlignment = if (enabled) Alignment.CenterEnd else Alignment.CenterStart,
        ) {
            Box(
                Modifier
                    .padding(2.dp)
                    .size(15.dp)
                    .clip(CircleShape)
                    .background(androidx.compose.ui.graphics.Color.White),
            )
        }
    }
}