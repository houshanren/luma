package ai.luma.android.tv.onboarding

import ai.luma.android.core.HostSession
import ai.luma.android.tv.data.TvAccent
import ai.luma.android.tv.data.TvAppearance
import ai.luma.android.tv.data.TvFontSize
import ai.luma.android.tv.data.TvLayout
import ai.luma.android.tv.data.TvMode
import ai.luma.android.tv.data.TvNightMode
import ai.luma.android.tv.data.TvPictureFit
import ai.luma.android.tv.data.TvPictureMode
import ai.luma.android.tv.data.TvSubtitleSize
import ai.luma.android.tv.TvHostLinkState
import ai.luma.android.tv.player.TvSoundMode
import ai.luma.android.tv.theme.LocalTvPalette
import ai.luma.android.tv.theme.TvPalette
import ai.luma.android.tv.theme.accentSwatch
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.nativeKeyCode
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

internal val STEP_TITLES = listOf("眼感", "观感", "听感", "接入", "入口")

/// 步骤刚切换时，上一步按钮的“松键”事件会落到新步骤的焦点元素上，导致误确认。
/// 入场先禁用确认 280ms，等这一下按键彻底结束。
@Composable
internal fun rememberArmed(delayMs: Long = 280): Boolean {
    var armed by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        delay(delayMs)
        armed = true
    }
    return armed
}

/// 步骤刚挂载时 `LaunchedEffect(Unit)` 里立刻 requestFocus 常常拿不到节点
/// （AnimatedContent 还没完成挂载），统一延后一帧再要焦点。
/// 冷启动第一次进来时一帧都不止 140ms：只试一次会落空，焦点就默认停在底栏「下一步」上。
/// 所以这里重试到真的把焦点要过来为止（节点没挂载时 requestFocus 会抛，正好当哨兵）。
@Composable
internal fun FocusOnEnter(requester: FocusRequester, delayMs: Long = 140) {
    LaunchedEffect(Unit) {
        delay(delayMs)
        repeat(30) {
            if (runCatching { requester.requestFocus() }.isSuccess) return@LaunchedEffect
            delay(60)
        }
    }
}

/// 第一次进场：眼感 → 观感 → 听感 → 接入 → 入口，整屏铺满、居中。
@Composable
fun TvWelcome(
    session: HostSession,
    appearance: TvAppearance,
    onAppearance: (TvAppearance) -> Unit,
    accent: TvAccent,
    onAccent: (TvAccent) -> Unit,
    customAccent: String,
    onCustomAccent: (String) -> Unit,
    layout: TvLayout,
    onLayout: (TvLayout) -> Unit,
    fontSize: TvFontSize,
    onFontSize: (TvFontSize) -> Unit,
    soundMode: TvSoundMode,
    onSoundMode: (TvSoundMode) -> Unit,
    pictureMode: TvPictureMode,
    onPictureMode: (TvPictureMode) -> Unit,
    pictureFit: TvPictureFit,
    onPictureFit: (TvPictureFit) -> Unit,
    pictureScale: Int,
    onPictureScale: (Int) -> Unit,
    nightMode: TvNightMode,
    onNightMode: (TvNightMode) -> Unit,
    subtitleSize: TvSubtitleSize,
    onSubtitleSize: (TvSubtitleSize) -> Unit,
    currentMode: TvMode? = null,
    onManualPair: () -> Unit = {},
    onFinish: (TvMode) -> Unit,
) {
    val palette = LocalTvPalette.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var step by remember { mutableStateOf(0) }
    // 一次 OK 偶尔会被两步同时接住（AnimatedContent 交接期），700ms 内只允许推进一次。
    var lastStepAt by remember { mutableStateOf(0L) }
    fun advance(target: Int) {
        val now = System.currentTimeMillis()
        if (now - lastStepAt < 700) return
        lastStepAt = now
        step = target
    }

    val link = remember { TvHostLinkState(context, session, scope) }
    DisposableEffect(Unit) {
        link.start()
        onDispose { link.stop() }
    }
    LaunchedEffect(step) { link.syncSession() }

    BackHandler(enabled = step > 0) { step -= 1; lastStepAt = System.currentTimeMillis() }

    // 整页自适应：以 1280dp 宽为基准缩放「密度」，dp 与 sp 一起等比走，
    // 不用逐个把 214dp / 268dp / 30.sp 改成变量。4K（1920dp）放大 1.2 倍，1080p（960dp）缩到 0.86。
    val baseDensity = LocalDensity.current
    val screenWidthDp = LocalConfiguration.current.screenWidthDp
    val uiScale = (screenWidthDp / 1280f).coerceIn(0.86f, 1.20f)
    // 底栏按钮的焦点由壳层统一持有：每一步只负责「最后一行 ↓ 落到下一步」。
    val prevFocus = remember { FocusRequester() }
    val nextFocus = remember { FocusRequester() }
    // 底栏按 ↑ 时各步把焦点收回自己第一排：用信号而不是共享 requester，避免跨组件抢焦点。
    var footerUp by remember { mutableStateOf(0) }
    // 每翻一页默认就停在「下一步」上：先能一路看下去，想调这一页的设置再按 ↑ 回去。
    // 冷启动第一次进来时页面要一两帧才挂得上，所以这里重试到真的拿到焦点。
    LaunchedEffect(step) {
        if (step >= STEP_TITLES.lastIndex) return@LaunchedEffect
        repeat(24) {
            androidx.compose.runtime.withFrameNanos { }
            if (runCatching { nextFocus.requestFocus() }.isSuccess) return@LaunchedEffect
            delay(60)
        }
    }
    // 快进键长按判定：不用 State，避免每一下按键都重组整页。
    val ffAt = remember { longArrayOf(0L) }
    val ffJumped = remember { booleanArrayOf(false) }
    CompositionLocalProvider(
        LocalDensity provides Density(baseDensity.density * uiScale, baseDensity.fontScale),
    ) {
    Box(Modifier.fillMaxSize().background(palette.bg)) {
        AuroraBackdrop(palette = palette, accentColor = accentSwatch(palette.dark, accent, customAccent))

        Column(
            Modifier
                .fillMaxSize()
                .padding(top = 30.dp, bottom = 26.dp)
                // 遥控器上「快进 / 下一首」= 下一步，「快退 / 上一首」= 上一步；
                // 按住快进 620ms = 直接跳到「入口」页，整套设置都可以不碰。
                .onPreviewKeyEvent { event ->
                    when (event.key.nativeKeyCode) {
                        87, 90 -> {
                            if (event.type == KeyEventType.KeyDown) {
                                if (ffAt[0] == 0L) {
                                    ffAt[0] = System.currentTimeMillis()
                                    ffJumped[0] = false
                                    scope.launch {
                                        delay(620)
                                        // 还按着：直接落到「入口」页，跳过后面的设置。
                                        if (ffAt[0] > 0L && !ffJumped[0]) {
                                            ffJumped[0] = true
                                            ffAt[0] = 0L
                                            lastStepAt = 0L
                                            step = STEP_TITLES.lastIndex
                                        }
                                    }
                                }
                            } else {
                                val short = ffAt[0] > 0L && !ffJumped[0]
                                ffAt[0] = 0L
                                if (short) advance((step + 1).coerceAtMost(STEP_TITLES.lastIndex))
                            }
                            true
                        }
                        88, 89 -> {
                            if (event.type == KeyEventType.KeyDown && step > 0) step -= 1
                            true
                        }
                        else -> false
                    }
                },
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            StepRail(palette = palette, step = step)

            AnimatedContent(
                targetState = step,
                transitionSpec = {
                    (fadeIn(tween(300)) + slideInHorizontally(tween(360)) { it / 10 }) togetherWith
                        (fadeOut(tween(180)) + slideOutHorizontally(tween(300)) { -it / 12 })
                },
                label = "welcomeStep",
                modifier = Modifier.weight(1f).fillMaxWidth(),
            ) { current ->
                when (current) {
                    0 -> LookStep(
                        palette = palette,
                        appearance = appearance,
                        onAppearance = onAppearance,
                        accent = accent,
                        onAccent = onAccent,
                        customAccent = customAccent,
                        onCustomAccent = onCustomAccent,
                        layout = layout,
                        onLayout = onLayout,
                        fontSize = fontSize,
                        onFontSize = onFontSize,
                        nextFocus = nextFocus,
                        footerUp = footerUp,
                    )
                    1 -> ViewStep(
                        palette = palette,
                        pictureMode = pictureMode,
                        onPictureMode = onPictureMode,
                        pictureFit = pictureFit,
                        onPictureFit = onPictureFit,
                        pictureScale = pictureScale,
                        onPictureScale = onPictureScale,
                        nightMode = nightMode,
                        onNightMode = onNightMode,
                        subtitleSize = subtitleSize,
                        onSubtitleSize = onSubtitleSize,
                        nextFocus = nextFocus,
                        footerUp = footerUp,
                    )
                    2 -> ListenStep(
                        palette = palette,
                        soundMode = soundMode,
                        onSoundMode = onSoundMode,
                        nextFocus = nextFocus,
                        footerUp = footerUp,
                    )
                    3 -> HostStep(
                        palette = palette,
                        link = link,
                        session = session,
                        onManualPair = onManualPair,
                        nextFocus = nextFocus,
                        footerUp = footerUp,
                    )
                    else -> EntryStep(
                        palette = palette,
                        paired = session.isPaired,
                        currentMode = currentMode,
                        onFinish = onFinish,
                    )
                }
            }

            // 「上一步 / 下一步」放在壳层固定底栏：任何一页都不会再被内容挤掉。
            // 最后一页（入口）由卡片自己确认，不再出现底栏。
            if (step < STEP_TITLES.lastIndex) {
                Row(
                    Modifier.padding(top = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    // 「上一步」用 key 固定占一格：否则第一页没有它、翻页时它插到前面，
                    // 「下一步」的位置跟着挪，整个按钮会被当成新节点重建，焦点当场丢掉。
                    androidx.compose.runtime.key("footerPrev") {
                        if (step > 0) {
                            GhostButton(
                                label = "← 上一步",
                                palette = palette,
                                focusRequester = prevFocus,
                                onLeft = { },
                                onRight = { runCatching { nextFocus.requestFocus() } },
                                onUp = { footerUp += 1 },
                                onDown = { },
                                onClick = { advance(step - 1) },
                            )
                        }
                    }
                    PrimaryButton(
                        label = "下一步 →",
                        palette = palette,
                        focusRequester = nextFocus,
                        onUp = { footerUp += 1 },
                        onLeft = if (step > 0) ({ runCatching { prevFocus.requestFocus() } }) else null,
                        onClick = { advance(step + 1) },
                    )
                }
                Spacer(Modifier.height(6.dp))
            }

            Text(
                if (step == STEP_TITLES.lastIndex) {
                    "OK 选中入口直接进入 · 快退键 上一步 · 之后都能在「我的 → 入口」里重来"
                } else {
                    "↓ 改这一页 · OK 选中 · ⏭ 跳过本页 · 长按 ⏭ 跳过全部 · ⏮ 上一步"
                },
                fontSize = 9.sp,
                color = palette.text3,
            )
        }
    }
    }
}

/// 顶部步骤轨：五条短横线 + 当前步骤名，跟着切换填色。
@Composable
private fun StepRail(palette: TvPalette, step: Int) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text("第一次见面", fontSize = 11.sp, letterSpacing = 3.sp, color = palette.accent)
        Spacer(Modifier.width(20.dp))
        STEP_TITLES.forEachIndexed { index, title ->
            val active = index == step
            val done = index < step
            Row(verticalAlignment = Alignment.CenterVertically) {
                Box(
                    Modifier
                        .width(if (active) 26.dp else 14.dp)
                        .height(3.dp)
                        .clip(RoundedCornerShape(999.dp))
                        .background(
                            when {
                                active -> palette.accent
                                done -> palette.accent.copy(alpha = 0.5f)
                                else -> palette.lineStrong
                            },
                        ),
                )
                Text(
                    title,
                    fontSize = 11.sp,
                    color = if (active) palette.text else palette.text3,
                    modifier = Modifier.padding(start = 8.dp, end = 18.dp),
                )
            }
        }
    }
}

/// 背景：三团慢慢漂移的极光 + 一层细网格，静但不死。
@Composable
private fun AuroraBackdrop(palette: TvPalette, accentColor: Color) {
    val transition = rememberInfiniteTransition(label = "aurora")
    val drift by transition.animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(tween(26_000, easing = LinearEasing), RepeatMode.Reverse),
        label = "auroraDrift",
    )
    val second = accentSwatch(palette.dark, TvAccent.Mint)
    val third = accentSwatch(palette.dark, TvAccent.Pink)

    Canvas(Modifier.fillMaxSize()) {
        val w = size.width
        val h = size.height
        fun blob(color: Color, x: Float, y: Float, radius: Float, alpha: Float) {
            drawCircle(
                brush = Brush.radialGradient(
                    colors = listOf(color.copy(alpha = alpha), Color.Transparent),
                    center = Offset(x, y),
                    radius = radius,
                ),
                radius = radius,
                center = Offset(x, y),
            )
        }
        val a = if (palette.dark) 0.30f else 0.16f
        blob(accentColor, w * (0.28f + drift * 0.05f), h * 0.30f, w * 0.42f, a)
        blob(second, w * (0.72f - drift * 0.06f), h * 0.24f, w * 0.34f, a * 0.7f)
        blob(third, w * 0.55f, h * (0.92f - drift * 0.04f), w * 0.40f, a * 0.5f)

        // 细网格：给“高端”一点秩序感，浅色下几乎看不见。
        val grid = if (palette.dark) Color.White.copy(alpha = 0.025f) else Color.Black.copy(alpha = 0.02f)
        var x = 0f
        while (x < w) {
            drawLine(grid, Offset(x, 0f), Offset(x, h), strokeWidth = 1f)
            x += 80f
        }
        var y = 0f
        while (y < h) {
            drawLine(grid, Offset(0f, y), Offset(w, y), strokeWidth = 1f)
            y += 80f
        }
    }
}