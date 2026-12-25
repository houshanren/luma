package ai.luma.android.mobile

import androidx.activity.compose.BackHandler
import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.systemBars
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.dp

/// Android 手机端根视图：底部五 Tab（图库 / 电视 / 影院 / 资源 / 我的），
/// 与 iOS `PhoneRootView` 的信息架构一一对应；播放器铺在最上层作为独立窗口。
@Composable
fun PhoneApp() {
    val context = LocalContext.current
    val app = remember { LumaApp(context) }
    val visited = remember { mutableStateListOf(PhoneTab.Library) }

    LaunchedEffect(Unit) { app.start() }
    // 深链（luma://pair 等）可能在冷启动或 App 正在运行时到达：两种情况都接住。
    LaunchedEffect(LumaIntents.pendingTab, LumaIntents.pendingPair, LumaIntents.pendingShare) {
        LumaIntents.pendingTab?.let { app.tab = it }
        LumaIntents.pendingPair?.let { (address, code) ->
            LumaIntents.pendingPair = null
            app.pair(address, code) { message ->
                app.showToast(message ?: "已连上主机")
            }
        }
        LumaIntents.pendingShare?.let { uri ->
            LumaIntents.pendingShare = null
            app.importShared(uri)
        }
    }
    LaunchedEffect(app.tab) {
        if (!visited.contains(app.tab)) visited.add(app.tab)
        if (app.tab == PhoneTab.Library || app.tab == PhoneTab.Cinema) app.refreshIfStale()
        app.refreshSources()
        if (app.tab == PhoneTab.Library) app.maybeAutoUpload()
    }
    // 主机由离线转在线：图库补一次自动回传，和 iOS 的 onChange(isOnline) 一致。
    LaunchedEffect(app.online) {
        if (app.online && app.tab == PhoneTab.Library) app.maybeAutoUpload()
    }
    // 功能拾起关掉的页签要立刻消失：当前页若被关掉，落到第一个还开着的页签上。
    LaunchedEffect(app.featureLibrary, app.featureTV, app.featureCinema, app.featureResource) {
        if (!app.isFeatureOn(app.tab)) app.tab = app.visibleTabs().firstOrNull() ?: PhoneTab.Me
    }

    LumaTheme(app.appearance) {
        val tokens = Luma.tokens
        Box(Modifier.fillMaxSize().background(tokens.bg)) {
            Box(
                Modifier
                    .fillMaxSize()
                    .windowInsetsPadding(WindowInsets.systemBars)
                    .padding(bottom = 0.dp),
            ) {
                // iOS 切页签用 `withAnimation(.easeOut(duration: 0.2))`，这里同一条曲线。
                Crossfade(
                    targetState = app.tab,
                    animationSpec = tween(200, easing = FastOutSlowInEasing),
                    label = "tab",
                ) { tab ->
                    when (tab) {
                        PhoneTab.Library -> LibraryScreen(app)
                        PhoneTab.TV -> TvScreen(app)
                        PhoneTab.Cinema -> CinemaScreen(app)
                        PhoneTab.Resource -> ResourceScreen(app)
                        PhoneTab.Me -> MeScreen(app)
                    }
                }
            }

            // 底部渐隐：内容滚到栏后自然淡出，玻璃胶囊不会压在半截海报上。
            if (!app.immersive) {
                Box(
                    Modifier
                        .align(Alignment.BottomCenter)
                        .fillMaxWidth()
                        .height(132.dp)
                        .background(
                            Brush.verticalGradient(
                                0f to tokens.bg.copy(alpha = 0f),
                                0.55f to tokens.bg.copy(alpha = 0.42f),
                                0.78f to tokens.bg.copy(alpha = 0.78f),
                            ),
                        )
                        // iOS 用 `.padding(.bottom, -30)` 把这层渐隐压到屏幕外一截。
                        .offset(y = 30.dp),
                )
            }

            if (!app.immersive) {
                Box(
                    Modifier
                        .align(Alignment.BottomCenter)
                        .fillMaxWidth()
                        .windowInsetsPadding(WindowInsets.systemBars)
                        .padding(bottom = 0.dp),
                ) {
                    LumaTabBar(
                        tabs = app.visibleTabs(),
                        selected = app.tab,
                        onSelect = { app.tab = it },
                    )
                }
            }

            // 全局搜索：盖在所有页签之上，关闭后回到原页面。和页签内容一样避让系统栏。
            if (app.globalSearchOpen) {
                Box(Modifier.fillMaxSize().background(tokens.bg)) {
                    Box(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.systemBars)) {
                        GlobalSearchPage(app) { app.closeGlobalSearch() }
                    }
                }
            }

            app.toastMessage?.let { message ->
                Box(
                    Modifier
                        .align(Alignment.BottomCenter)
                        .fillMaxWidth()
                        .padding(bottom = 96.dp),
                ) {
                    LumaToast(message)
                }
            }

            if (app.showPairing) {
                BackHandler { app.showPairing = false }
                Box(Modifier.fillMaxSize().background(tokens.bg)) {
                    Box(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.systemBars)) {
                        HostPairPage(app) { app.showPairing = false }
                    }
                }
            }

            // AI 光球：与 iOS 一样默认关闭，可在「我的 › 外观与系统」打开；可拖动，位置记在本机。
            if (app.clientPrefs.assistantOrb && app.online && !app.assistantOpen && !app.immersive) {
                BoxWithConstraints(Modifier.fillMaxSize()) {
                    val density = LocalDensity.current
                    var dx by remember { mutableStateOf(app.prefs.orbDX.dp) }
                    var dy by remember { mutableStateOf(app.prefs.orbDY.dp) }
                    val maxLeft = -(maxWidth - 86.dp)
                    val maxUp = -(maxHeight - 180.dp)
                    AssistantOrb(
                        modifier = Modifier
                            .align(Alignment.BottomEnd)
                            .padding(end = 16.dp, bottom = 88.dp)
                            .offset(x = dx, y = dy)
                            .pointerInput(Unit) {
                                detectDragGestures(
                                    onDragEnd = {
                                        app.prefs.orbDX = dx.value
                                        app.prefs.orbDY = dy.value
                                    },
                                ) { change, drag ->
                                    change.consume()
                                    val stepX = with(density) { drag.x.toDp() }
                                    val stepY = with(density) { drag.y.toDp() }
                                    dx = (dx + stepX).coerceIn(maxLeft, 40.dp)
                                    dy = (dy + stepY).coerceIn(maxUp, 40.dp)
                                }
                            },
                        onClick = { app.openAssistant(app.tab.title) },
                    )
                }
            }

            if (app.assistantOpen) {
                AssistantLayer(
                    app = app,
                    contextLabel = app.assistantContext,
                    seed = app.assistantSeed,
                    onClose = { app.closeAssistant() },
                )
            }

            if (app.prefs.nightMode) {
                Box(
                    Modifier
                        .fillMaxSize()
                        .background(Color(0x1AFFA03D)),
                )
            }

            PlayerOverlay(app)
        }
    }
}