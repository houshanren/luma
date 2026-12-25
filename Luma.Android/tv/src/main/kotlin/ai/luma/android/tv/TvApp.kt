package ai.luma.android.tv

import ai.luma.android.core.TrailEntry
import ai.luma.android.core.TrailStore
import ai.luma.android.tv.cinema.CinemaCard
import ai.luma.android.tv.cinema.CinemaHit
import ai.luma.android.tv.data.*
import ai.luma.android.tv.live.*
import ai.luma.android.tv.player.*
import ai.luma.android.tv.settings.*
import ai.luma.android.tv.theme.*
import ai.luma.android.tv.search.TvGlobalSearchPage
import ai.luma.android.tv.onboarding.*
import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandHorizontally
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkHorizontally
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Animation
import androidx.compose.material.icons.outlined.ChildCare
import androidx.compose.material.icons.outlined.Home
import androidx.compose.material.icons.outlined.LiveTv
import androidx.compose.material.icons.outlined.Mic
import androidx.compose.material.icons.outlined.Movie
import androidx.compose.material.icons.outlined.MusicNote
import androidx.compose.material.icons.outlined.Person
import androidx.compose.material.icons.outlined.Photo
import androidx.compose.material.icons.outlined.PhotoLibrary
import androidx.compose.material.icons.outlined.Public
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.VideoLibrary
import androidx.compose.material.icons.outlined.Wifi
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.nativeKeyCode
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.flow.filterNotNull
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import ai.luma.android.core.AssetSummary
import ai.luma.android.core.DeviceKind
import ai.luma.android.core.HostInfo
import ai.luma.android.core.HostSession
import ai.luma.android.core.ThumbCache
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

internal enum class TvSection(val label: String) {
    Recommend("推荐"),
    Home("首页"),
    Movies("电影"),
    Series("电视剧"),
    Variety("综艺"),
    Documentary("纪录片"),
    Concert("演唱会"),
    Anime("动漫"),
    Animation("动画片"),
    Short("短剧"),
    Sports("体育"),
    Kids("少儿"),
    Music("音乐"),
    News("资讯"),
    Game("游戏"),
    Talk("解说"),
    Television("电视"),
    Photos("图库"),
    ;

    companion object {
        /// 在线影院自己的栏目：不含电视、图库、本地与网盘。
        /// 默认只放日常最常看的九个（顺序就是顶栏顺序），其余去「频道」面板里自己加。
        val cinemaDefault: List<TvSection> = listOf(
            Recommend, Movies, Series, Variety, Documentary, Short, Sports, Kids, Anime,
        )

        /// 影院模式顶栏可用栏目（自定义时的全集）：默认之外再给几个特色频道。
        val cinemaAll: List<TvSection> = listOf(
            Recommend, Movies, Series, Variety, Documentary, Concert, Anime, Animation,
            Short, Sports, Kids, Music, News, Game, Talk,
        )

        /// 历史版本「默认那套」：只用来识别「存过盘但没改过」，升级时换成当前默认。
        val legacyDefaults: List<List<TvSection>> = listOf(
            listOf(Recommend, Movies, Series, Variety, Documentary, Concert, Anime, Animation, Short, Sports),
            listOf(Recommend, Movies, Series, Variety, Documentary, Concert, Anime, Animation, Short, Sports, Kids, Music, News),
        )
    }
}

internal enum class TvRoute { Main, Pairing }

private fun defaultSection(mode: TvMode): TvSection = when (mode) {
    TvMode.Tv -> TvSection.Television
    TvMode.Cinema -> TvSection.Recommend
    TvMode.Local -> TvSection.Home
    TvMode.Gallery -> TvSection.Photos
}

/// Android TV 根组合：
/// 冷启动播一次开屏 → 首次进场（眼感 / 主机 / 入口）→ 主界面。
/// 主题、强调色、排布、音画偏好都由 `TvPrefs` 持久化。
@Composable
fun TvApp() {
    val context = LocalContext.current
    val prefs = remember { TvPrefs(context) }
    val systemDark = isSystemInDarkTheme()
    val session = remember { HostSession(context.applicationContext, DeviceKind.AndroidTV, "Android TV") }

    var appearance by remember { mutableStateOf(prefs.appearance) }
    var accent by remember { mutableStateOf(prefs.accent) }
    var customAccent by remember { mutableStateOf(prefs.customAccent) }
    var layout by remember { mutableStateOf(prefs.layout) }
    var soundMode by remember { mutableStateOf(prefs.soundMode) }
    // 调试用：`am start --es picture vivid` 直接以某一档画质启动，方便量 GL 调色的掉帧。
    var pictureMode by remember {
        mutableStateOf(
            runCatching {
                (context as? android.app.Activity)?.intent?.getStringExtra("picture")
            }.getOrNull()?.trim()?.takeIf { it.isNotEmpty() }
                ?.let { key -> TvPictureMode.entries.firstOrNull { it.key == key } }
                ?: prefs.pictureMode,
        )
    }
    var pictureFit by remember { mutableStateOf(prefs.pictureFit) }
    var pictureScale by remember { mutableStateOf(prefs.pictureScale) }
    var nightMode by remember { mutableStateOf(prefs.nightMode) }
    var subtitleSize by remember { mutableStateOf(prefs.subtitleSize) }
    var fontSize by remember { mutableStateOf(prefs.fontSize) }
    var rememberOnExit by remember { mutableStateOf(prefs.rememberOnExit) }
    var mode by remember { mutableStateOf(if (prefs.launchToTv) TvMode.Tv else prefs.mode) }
    var onboarded by remember { mutableStateOf(prefs.onboarded) }
    var launching by rememberSaveable { mutableStateOf(true) }
    // 开屏动画走完 → 才开始组装主壳；主壳画出帧 → 开屏才淡出。
    // 这台机器首次组装主壳要好几秒，放在开屏后面做，启动看起来才顺。
    var launchRevealed by rememberSaveable { mutableStateOf(false) }
    var shellReady by remember { mutableStateOf(false) }
    LaunchedEffect(launchRevealed) {
        if (launchRevealed) {
            // 等两帧：第一帧给主壳 compose / measure，第二帧确认已经在画了。
            withFrameNanos { }
            withFrameNanos { }
            shellReady = true
        }
    }
    // Z9X 断电后系统时间会退回 2018，2020 年后的根证书全被判「尚未生效」：冷启动先看设备时钟。
    var clockBehind by remember { mutableStateOf(deviceClockBehind()) }
    var clockWarningDismissed by remember { mutableStateOf(false) }
    // 从「我的」重放导览：单独一个状态，不再把 onboarded 清掉，
    // 这样中途按返回退出后下次启动仍直接进主界面。
    // 调试用：adb 带 --ez replay_onboarding true 启动时直接进导览，方便逐页走查。
    var replaying by rememberSaveable {
        mutableStateOf(
            runCatching {
                (context as? android.app.Activity)?.intent?.getBooleanExtra("replay_onboarding", false)
            }.getOrDefault(false) == true,
        )
    }
    var manualPair by remember {
        mutableStateOf(
            runCatching {
                (context as? android.app.Activity)?.intent?.getBooleanExtra("pair", false)
            }.getOrDefault(false) == true,
        )
    }
    var pairing by remember { mutableStateOf(false) }
    var pairError by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()

    // 日出日落：每分钟重算一次，跨过日落/日出时整机主题自己切换。
    var clockTick by remember { mutableIntStateOf(0) }
    LaunchedEffect(appearance) {
        while (appearance == TvAppearance.System) {
            clockTick += 1
            delay(60_000)
        }
    }
    val dark = when (appearance) {
        TvAppearance.Light -> false
        TvAppearance.Dark -> true
        TvAppearance.System -> {
            // 读取 tick，让组合在跨过日出/日落时重新求值。
            @Suppress("UNUSED_EXPRESSION") clockTick
            TvDaylight.isDarkNow()
        }
    }
    val palette = tvPalette(dark, accent, customAccent)

    fun applyAppearance(value: TvAppearance) { prefs.appearance = value; appearance = value }
    fun applyAccent(value: TvAccent) { prefs.accent = value; accent = value }
    fun applyCustomAccent(value: String) { prefs.customAccent = value; customAccent = value }
    fun applyLayout(value: TvLayout) { prefs.layout = value; layout = value }
    fun applySound(value: TvSoundMode) { prefs.soundMode = value; soundMode = value }
    fun applyPicture(value: TvPictureMode) { prefs.pictureMode = value; pictureMode = value }
    fun applyPictureFit(value: TvPictureFit) { prefs.pictureFit = value; pictureFit = value }
    fun applyPictureScale(value: Int) { prefs.pictureScale = value; pictureScale = prefs.pictureScale }
    fun applyNight(value: TvNightMode) { prefs.nightMode = value; nightMode = value }
    fun applySubtitle(value: TvSubtitleSize) { prefs.subtitleSize = value; subtitleSize = value }
    fun applyFontSize(value: TvFontSize) { prefs.fontSize = value; fontSize = value }

    // 首次初始化：夜间护眼必须是关的（之前有测试残留会带着暖光启动）。
    LaunchedEffect(Unit) {
        if (!prefs.onboarded) {
            prefs.nightMode = TvNightMode.Off
            nightMode = TvNightMode.Off
        }
    }

    // 字号：屏幕自适应 × 用户在「我的 → 眼感」里选的档位（紧凑 / 标准 / 大）。
    val screenWidthDp = LocalConfiguration.current.screenWidthDp
    val fontScale = adaptiveFontScale(screenWidthDp) * fontSize.scale

    CompositionLocalProvider(LocalTvPalette provides palette, LocalTvFontScale provides fontScale) {
        Box(Modifier.fillMaxSize()) {
            // TEMP 自测：am start ... --ez deck true 直接弹输入台。
            // --es deck_kind secret|hex|address|number 可以指定键区形态。
            val deckKindRaw = runCatching {
                (context as? android.app.Activity)?.intent?.getStringExtra("deck_kind").orEmpty()
            }.getOrDefault("")
            var deckDemo by remember {
                mutableStateOf(
                    (context as? android.app.Activity)?.intent?.getBooleanExtra("deck", false) == true ||
                        deckKindRaw.isNotBlank(),
                )
            }
            if (deckDemo) {
                val demoKind = when (deckKindRaw) {
                    "secret" -> ai.luma.android.tv.input.TvInputKind.Secret
                    "hex" -> ai.luma.android.tv.input.TvInputKind.Hex
                    "address" -> ai.luma.android.tv.input.TvInputKind.Address
                    "number" -> ai.luma.android.tv.input.TvInputKind.Number
                    else -> ai.luma.android.tv.input.TvInputKind.Text
                }
                ai.luma.android.tv.input.TvInputDeck(
                    spec = ai.luma.android.tv.input.TvInputSpec(
                        key = "demo",
                        title = when (demoKind) {
                            ai.luma.android.tv.input.TvInputKind.Secret -> "演示密钥"
                            ai.luma.android.tv.input.TvInputKind.Hex -> "演示 Hex Key"
                            ai.luma.android.tv.input.TvInputKind.Address -> "演示地址"
                            ai.luma.android.tv.input.TvInputKind.Number -> "演示数字"
                            else -> "演示输入"
                        },
                        hint = "试试首字母候选 / 手机接力",
                        kind = demoKind,
                        tier = when (demoKind) {
                            ai.luma.android.tv.input.TvInputKind.Number -> ai.luma.android.tv.input.TvInputTier.Narrow
                            ai.luma.android.tv.input.TvInputKind.Address,
                            ai.luma.android.tv.input.TvInputKind.Secret,
                            ai.luma.android.tv.input.TvInputKind.Hex
                            -> ai.luma.android.tv.input.TvInputTier.Wide
                            else -> ai.luma.android.tv.input.TvInputTier.Medium
                        },
                        maxLength = when (demoKind) {
                            ai.luma.android.tv.input.TvInputKind.Number -> 6
                            ai.luma.android.tv.input.TvInputKind.Hex -> 64
                            ai.luma.android.tv.input.TvInputKind.Secret -> 2048
                            ai.luma.android.tv.input.TvInputKind.Address -> 120
                            else -> 32
                        },
                        masked = demoKind == ai.luma.android.tv.input.TvInputKind.Secret ||
                            demoKind == ai.luma.android.tv.input.TvInputKind.Hex,
                        qrFirst = demoKind == ai.luma.android.tv.input.TvInputKind.Secret ||
                            demoKind == ai.luma.android.tv.input.TvInputKind.Hex,
                        addressScheme = "https",
                        addressWithPath = true,
                        presets = listOf("CCTV5", "新闻联播"),
                        candidates = { typed ->
                            listOf("流浪地球", "新闻联播", "繁花", "千与千寻")
                                .filter { ai.luma.android.tv.input.TvPinyin.matches(it, typed) }
                                .map { ai.luma.android.tv.input.TvInputCandidate(it) }
                        },
                    ),
                    initial = "",
                    onCancel = { deckDemo = false },
                    onConfirm = { deckDemo = false },
                )
            }
            // 开屏期间先不组装主壳：这台机器第一次 compose 要好几秒，会把开屏动画卡住。
            // 动画走完后主壳开始组装，开屏等它画出第一帧再淡出，中间不会露黑屏。
            if (launchRevealed) {
                when {
                    manualPair -> TvPairingPage(
                    busy = pairing,
                    error = pairError,
                    onCancel = {
                        manualPair = false
                        pairError = null
                    },
                    onSubmit = { address, code ->
                        scope.launch {
                            pairing = true
                            pairError = null
                            try {
                                session.pair(address, code)
                                manualPair = false
                            } catch (failure: Exception) {
                                pairError = failure.message ?: "配对失败"
                            } finally {
                                pairing = false
                            }
                        }
                    },
                )
                !onboarded || mode == null || replaying -> TvWelcome(
                    session = session,
                    appearance = appearance,
                    onAppearance = ::applyAppearance,
                    accent = accent,
                    onAccent = ::applyAccent,
                    customAccent = customAccent,
                    onCustomAccent = ::applyCustomAccent,
                    layout = layout,
                    onLayout = ::applyLayout,
                    fontSize = fontSize,
                    onFontSize = ::applyFontSize,
                    soundMode = soundMode,
                    onSoundMode = ::applySound,
                    pictureMode = pictureMode,
                    onPictureMode = ::applyPicture,
                    pictureFit = pictureFit,
                    onPictureFit = ::applyPictureFit,
                    pictureScale = pictureScale,
                    onPictureScale = ::applyPictureScale,
                    nightMode = nightMode,
                    onNightMode = ::applyNight,
                    subtitleSize = subtitleSize,
                    onSubtitleSize = ::applySubtitle,
                    currentMode = prefs.mode,
                    onManualPair = { manualPair = true },
                    onFinish = { picked ->
                        prefs.mode = picked
                        prefs.rememberMode(picked)
                        prefs.onboarded = true
                        mode = picked
                        onboarded = true
                        replaying = false
                        // 入口页自己已经放过一次正式入场（色块铺开 + 入口名），
                        // 这里不再把冷启动开屏重放一遍，避免两段动画叠在一起。
                        launching = false
                    },
                )
                else -> TvShell(
                    mode = mode!!,
                    session = session,
                    appearance = appearance,
                    onAppearance = ::applyAppearance,
                    accent = accent,
                    customAccent = customAccent,
                    onAccent = ::applyAccent,
                    onCustomAccent = ::applyCustomAccent,
                    layout = layout,
                    onLayout = ::applyLayout,
                    soundMode = soundMode,
                    onSoundMode = ::applySound,
                    pictureMode = pictureMode,
                    onPictureMode = ::applyPicture,
                    pictureFit = pictureFit,
                    onPictureFit = ::applyPictureFit,
                    pictureScale = pictureScale,
                    onPictureScale = ::applyPictureScale,
                    nightMode = nightMode,
                    onNightMode = ::applyNight,
                    subtitleSize = subtitleSize,
                    onSubtitleSize = ::applySubtitle,
                    fontSize = fontSize,
                    onFontSize = ::applyFontSize,
                    rememberOnExit = rememberOnExit,
                    onRememberOnExit = { prefs.rememberOnExit = it; rememberOnExit = it },
                    onReplayOnboarding = {
                        replaying = true
                    },
                    onMode = {
                        prefs.mode = it
                        prefs.rememberMode(it)
                        mode = it
                    },
                    inputBlocked = launching || (clockBehind && !clockWarningDismissed),
                )
            }
            }
            if (launching) {
                TvLaunchCurtain(
                    dismiss = launchRevealed && shellReady,
                    onReveal = { launchRevealed = true },
                    onFinish = { launching = false },
                )
            }
            // 时间不对时先拦住：不修时钟，后面补多少证书都救不回来。
            // 用同一窗口里的覆盖层，不再开 Dialog —— 这台固件上 Dialog 盖在 SurfaceView 上
            // 会连续掉帧，冷启动直接 ANR。焦点用 focusProperties 全向 Cancel 锁在这一层。
            if (clockBehind && !clockWarningDismissed && !launching) {
                TvClockCurtain(
                    palette = palette,
                    clockLabel = deviceClockLabel(),
                    onOpenSettings = { openDeviceTimeSettings(context) },
                    onClockFixed = { clockBehind = false },
                    onDismiss = { clockWarningDismissed = true },
                )
            }
        }
    }
}

@Composable
private fun TvShell(
    mode: TvMode,
    session: HostSession,
    appearance: TvAppearance,
    onAppearance: (TvAppearance) -> Unit,
    accent: TvAccent,
    customAccent: String,
    onAccent: (TvAccent) -> Unit,
    onCustomAccent: (String) -> Unit,
    layout: TvLayout,
    onLayout: (TvLayout) -> Unit,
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
    fontSize: TvFontSize,
    onFontSize: (TvFontSize) -> Unit,
    rememberOnExit: Boolean,
    onRememberOnExit: (Boolean) -> Unit,
    onReplayOnboarding: () -> Unit,
    onMode: (TvMode) -> Unit,
    /// 时间校准提示这类盖在直播上的层：直播层暂停收键，避免「按左开频道」漏到提示页下面。
    inputBlocked: Boolean = false,
) {
    val palette = LocalTvPalette.current
    val context = LocalContext.current
    val activity = context.findActivity()
    val prefs = remember { TvPrefs(context) }

    // 遥控器「搜索 / 语音」键：跟随「我的 → 遥控器快捷键」的改键，默认 84（同义 219 / 231）。
    val searchKeyCodes = remember(TvKeymap.revision) { TvKeymap.codesOf(context, TvKeyAction.Search) }

    var route by remember { mutableStateOf(TvRoute.Main) }
    // 每次进在线影院都从「推荐」起步：上次停在别的栏目，不代表这次还想从那儿看。
    // 顶栏那颗「推荐」同时就是选中态，一进来内容与顶栏是一致的。
    var section by remember { mutableStateOf(defaultSection(mode)) }
    var meOpen by remember { mutableStateOf(false) }
    // 面板还要不要留在树上：关闭后多留 260ms，等焦点先落回头像再卸载。
    // 关闭的这 260ms 里顶栏必须继续把它当「面板开着」看，否则栏目 tab 会先亮一下再灭。
    var meAlive by remember { mutableStateOf(false) }
    // 详情 / 人物页是否占满一屏：顶栏与侧栏跟着收起。提前声明，供焦点交还与 Menu 归属判断使用。
    var detailOpen by remember { mutableStateOf(false) }
    // 从「我的 → 观看记录」直接起播：播完 / 退回列表时把「我的」放回来，落在观看记录页。
    var meReturn by remember { mutableStateOf(false) }
    var meStartPage by remember { mutableStateOf<ai.luma.android.tv.settings.TvMePage?>(null) }
    var tvOpen by remember { mutableStateOf(mode == TvMode.Tv) }
    var info by remember { mutableStateOf<HostInfo?>(null) }
    var assets by remember { mutableStateOf<List<AssetSummary>>(emptyList()) }
    var total by remember { mutableStateOf(0) }
    var paired by remember { mutableStateOf(session.isPaired) }
    var loading by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var pairing by remember { mutableStateOf(false) }
    var pairError by remember { mutableStateOf<String?>(null) }
    var topBarVisible by remember { mutableStateOf(true) }
    // 播放层是否正占整屏：收起顶栏 / 侧栏与系统栏，起播即全屏。
    var cinemaPlaying by remember { mutableStateOf(false) }
    // 顶栏按 OK 进内容区的信号：片单加载完把焦点落下去。
    var enterSignal by remember { mutableIntStateOf(0) }
    // 全局搜索：一份索引同时服务电视 / 图库 / 本地 / 影院，页面挂在主壳上。
    var searchOpen by remember { mutableStateOf(false) }
    // 搜索页的会话：点进详情时页面会被卸载，关键词 / 结果 / 光标留在这里，退回来原样铺回去。
    val cinemaSearchSession = remember { CinemaSearchSession() }
    // 这次详情是从搜索点进来的：退到列表时把搜索页放回来，而不是回片单。
    var searchReturn by remember { mutableStateOf(false) }
    // 本地影院的四个入口：源 / 栏目 / 筛选 / 搜索。与在线影院同一套顶栏位置。
    var localSourcesSignal by remember { mutableIntStateOf(0) }
    var localChannelsSignal by remember { mutableIntStateOf(0) }
    var localFiltersSignal by remember { mutableIntStateOf(0) }
    var localSearchSignal by remember { mutableIntStateOf(0) }
    var localOverlay by remember { mutableStateOf(false) }
    var exitArmed by remember { mutableStateOf(false) }
    val lastBackAt = remember { longArrayOf(0L) }
    val meFocus = remember { FocusRequester() }
    val contentFocus = remember { FocusRequester() }
    // 焦点中枢：谁亮着、焦点该去哪儿，统一由它决定（规则见 TvFocus.kt）。
    val focusHub = remember { TvFocusHub() }
    // 内容区按「上」到顶时用这个计数器通知顶栏把焦点收回去（每 +1 一次）。
    var tabJump by remember { mutableIntStateOf(0) }
    val scope = rememberCoroutineScope()

    // 影院栏目可自定义：默认一套，用户改过就用用户的（坏数据自动回落）。
    var cinemaTabs by remember {
        val saved = prefs.cinemaTabsRaw
            .split(',')
            .mapNotNull { name -> TvSection.entries.firstOrNull { it.name == name.trim() } }
            .filter { it in TvSection.cinemaAll }
        val base = when {
            saved.isEmpty() -> TvSection.cinemaDefault
            // 老版本把「默认那套」原样存过盘：默认改版后要跟着升级，
            // 否则老机器永远停在旧的那一排频道上。
            saved in TvSection.legacyDefaults -> TvSection.cinemaDefault
            else -> saved
        }
        // 三个常驻频道始终在：旧配置里缺了就在这里补回来。
        val locked = listOf(TvSection.Recommend, TvSection.Movies, TvSection.Series)
        mutableStateOf(base + locked.filter { it !in base })
    }
    val navSections = when (mode) {
        TvMode.Cinema -> cinemaTabs
        // 电视模式只多一个「电视」入口，本地影院与图库各自独立，不混进影院顶栏。
        TvMode.Tv -> listOf(TvSection.Television) + cinemaTabs
        TvMode.Local -> listOf(TvSection.Home)
        TvMode.Gallery -> listOf(TvSection.Photos)
    }
    // 影院顶栏左端的四个面板入口：每按一次 +1，由 TvCinemaShelf 打开对应抽屉。
    var cinemaChannelsSignal by remember { mutableIntStateOf(0) }
    var cinemaFiltersSignal by remember { mutableIntStateOf(0) }
    /// 频道 / 筛选抽屉正占着哪颗顶栏入口（1 频道 / 2 筛选 / -1 没开）。
    var cinemaOverlayEntry by remember { mutableIntStateOf(-1) }
    /// 四个面板（源 / 频道 / 筛选 / 搜索）互斥：打开其中一个时 +1，让内容区把自己那两个抽屉收掉。
    var cinemaDismissSignal by remember { mutableIntStateOf(0) }
    // 影院筛选摘要（null = 没筛）：顶栏筛选键上的小圆点与「筛选 · 地区 香港」展开文案都靠它；
    // 长按筛选键清空，走 clearFilterSignal 通知内容区。
    var cinemaFilterSummary by remember { mutableStateOf<String?>(null) }
    var cinemaClearFilterSignal by remember { mutableIntStateOf(0) }
    // 我的 › 影院源改完配置：每 +1 让影院重新拉一次片单。
    var cinemaSourcesSignal by remember { mutableIntStateOf(0) }
    // 影院源管理面板：从「我的」打开，整屏独占（搬出 tab 页顶部工具条后的新家）。
    var cinemaSourcesOpen by remember { mutableStateOf(false) }
    fun openSearch() {
        meOpen = false
        // 四个面板互斥：开搜索时把源管理关掉，并让内容区收掉频道 / 筛选两个抽屉。
        cinemaSourcesOpen = false
        cinemaDismissSignal += 1
        // 主动开的搜索：上一轮「从搜索进详情」的回退标记作废。
        searchReturn = false
        searchOpen = true
    }

    // 顶栏四个入口：在线影院与本地影院共用位置，只是落到不同的面板。
    val chromeSourcesAction: (() -> Unit)? = when (mode) {
        TvMode.Cinema -> { { searchOpen = false; cinemaSourcesOpen = true; cinemaDismissSignal += 1 } }
        TvMode.Local -> { { localSourcesSignal += 1 } }
        else -> null
    }
    val chromeChannelsAction: (() -> Unit)? = when (mode) {
        TvMode.Cinema -> { { searchOpen = false; cinemaSourcesOpen = false; cinemaChannelsSignal += 1 } }
        TvMode.Local -> { { localChannelsSignal += 1 } }
        else -> null
    }
    val chromeFiltersAction: (() -> Unit)? = when (mode) {
        TvMode.Cinema -> { { searchOpen = false; cinemaSourcesOpen = false; cinemaFiltersSignal += 1 } }
        TvMode.Local -> { { localFiltersSignal += 1 } }
        else -> null
    }
    fun chromeSearch() {
        if (mode == TvMode.Local) localSearchSignal += 1 else openSearch()
    }
    // 抽屉里按「上」回到顶栏：落回刚才打开它的那一颗入口（0 源 / 1 频道 / 2 筛选 / 3 搜索），
    // 而不是退回当前栏目或片单——用户要从这里接着往左 / 往右走。
    var entryJumpSignal by remember { mutableIntStateOf(0) }
    var entryJumpIndex by remember { mutableIntStateOf(0) }
    fun returnToEntry(index: Int) {
        entryJumpIndex = index
        entryJumpSignal += 1
        // 沉浸排布下顶栏可能已经自动收起：先叫回来，否则焦点无处可落。
        topBarVisible = true
    }
    // 面板开合统一登记到焦点中枢：开着 → 锁背景 + 激活钉在 opener；关着 → 等面板卸载后原路还。
    // 之前这里是“关闭后 80ms 还焦点”，和抽屉 200ms 的卸载赛跑，才会先闪到推荐再回来。
    val overlayOpener: TvBarId? = when {
        cinemaSourcesOpen -> TvBarId.Entry(0)
        searchOpen -> TvBarId.Entry(3)
        meOpen -> TvBarId.Me
        cinemaOverlayEntry >= 0 -> TvBarId.Entry(cinemaOverlayEntry)
        else -> null
    }
    LaunchedEffect(overlayOpener) {
        if (overlayOpener != null) focusHub.open(overlayOpener)
    }
    // 还有没有覆盖层开着 / 正在关。抽屉的 onHidden 在滑出结束后才回调，
    // 这期间用户可能已经点开了另一个面板（源 → 搜索）：那种情况下不能再把焦点抢回旧入口。
    fun overlayBusy(): Boolean =
        meOpen || searchOpen || cinemaSourcesOpen || cinemaOverlayEntry >= 0
    // 源管理 / 搜索抽屉：TvSideDrawer 会在滑出动画结束后、卸载之前回调 onHidden，焦点在那里交还。
    // 「我的」是停靠栏，同一条规矩：滑出 150ms 后先把焦点还给头像，再卸载。
    var meWasOpen by remember { mutableStateOf(false) }
    // 详情页上关掉「我的」时用：顶栏（含头像）被详情页藏了起来，没法把焦点还给入口，
    // 只能通知详情页自己把焦点抢回去，否则焦点会掉到背后的片单上。
    var detailRefocus by remember { mutableIntStateOf(0) }
    LaunchedEffect(meOpen) {
        if (meWasOpen && !meOpen) {
            kotlinx.coroutines.delay(140)
            if (!overlayBusy()) {
                topBarVisible = true
                if (detailOpen) detailRefocus += 1 else focusHub.restore(TvBarId.Me)
            }
        }
        meWasOpen = meOpen
    }
    // 顶栏「激活」归属：面板开着（含关闭后、焦点还没交还的滑出窗口）都钉在打开它的那颗控件上。
    // 这里读中枢的 pinned 而不是面板的开关状态：pinned 只在 restore() 里清空，
    // 而 restore 发生在面板卸载之前，所以整段关闭动画里栏目 tab 都不会亮一下。
    val barPinnedEntry = when {
        cinemaSourcesOpen -> 0
        searchOpen -> 3
        cinemaOverlayEntry >= 0 -> cinemaOverlayEntry
        else -> (focusHub.pinned as? TvBarId.Entry)?.index ?: -1
    }
    val barPinnedMe = meOpen || focusHub.pinned == TvBarId.Me
    // hub 的焦点请求 → 实际落点。所有跨控件跳转只走这里，页面不再自己 delay + requestFocus。
    for (i in 0..3) {
        val entryTick = focusHub.tick(TvBarId.Entry(i))
        LaunchedEffect(entryTick) {
            if (entryTick > 0) {
                entryJumpIndex = i
                entryJumpSignal += 1
            }
        }
    }
    val tabFocusTick = focusHub.tick(TvBarId.Tab)
    LaunchedEffect(tabFocusTick) { if (tabFocusTick > 0) tabJump += 1 }
    val meFocusTick = focusHub.tick(TvBarId.Me)
    LaunchedEffect(meFocusTick) { if (meFocusTick > 0) runCatching { meFocus.requestFocus() } }
    val contentFocusTick = focusHub.tick(TvBarId.Content)
    LaunchedEffect(contentFocusTick) {
        if (contentFocusTick > 0) runCatching { contentFocus.requestFocus() }
    }
    // 冷启动落点由中枢发一次：顶栏自己不再有「组合就抢焦点」的副作用，
    // 否则详情页返回、顶栏重新出现时又会把焦点从片单抢到 tab 上。
    LaunchedEffect(Unit) {
        kotlinx.coroutines.delay(240)
        focusHub.request(TvBarId.Tab)
    }
    val cinemaRepo = remember(session) { ai.luma.android.tv.cinema.TvCinemaRepository(context, session) }
    // 影院搜索的四个资料源客户端：只建一次，输入防抖期间复用。
    val cinemaSearchSources = remember(context) { CinemaSearchSources(context) }
    // 搜索 / 观看记录要求立刻打开一部片：每 +1 让影院内容区消费一次深链。
    var cinemaOpenSignal by remember { mutableIntStateOf(0) }
    // 预约巡检：影院打开后隔一会儿在后台查一轮，找到可播就提醒一次。
    val wishWatch = remember(context) { ai.luma.android.tv.cinema.TvCinemaWishWatch(context) }
    val wishStore = remember(context) { ai.luma.android.tv.cinema.TvCinemaFavoriteStore(context) }
    LaunchedEffect(mode) {
        if (mode != TvMode.Cinema) return@LaunchedEffect
        if (!wishWatch.shouldCheck()) return@LaunchedEffect
        kotlinx.coroutines.delay(8_000)
        val wishes = runCatching { wishStore.all() }.getOrDefault(emptyList())
            .filter { it.sourceId == "wish" }
            .take(8)
        if (wishes.isEmpty()) return@LaunchedEffect
        val ready = mutableListOf<String>()
        for (wish in wishes) {
            val found = runCatching {
                cinemaRepo.findCard(
                    wish.title,
                    ai.luma.android.tv.cinema.CinemaKind.Unknown,
                    background = true,
                )
            }.getOrNull()
            if (found != null) ready += wish.title
        }
        // 查完再记「这轮过了」：中途被切走（协程取消）不算查过，下次进影院可以接着查。
        wishWatch.markChecked()
        if (ready.isNotEmpty()) {
            android.widget.Toast.makeText(
                context,
                "预约的《${ready.first()}》" +
                    if (ready.size > 1) "等 ${ready.size} 部已上架" else "已上架",
                android.widget.Toast.LENGTH_LONG,
            ).show()
        }
    }
    // 追剧更新巡检：12 小时一轮，查最近在追的几部有没有新集，结果落在本机，
    // 首页「追剧更新」那一行直接读它。和预约巡检错开跑，别两件事一起挤 probeGate。
    val updateWatch = remember(context) { ai.luma.android.tv.cinema.TvCinemaUpdateWatch(context) }
    val updateStore = remember(context) { ai.luma.android.tv.cinema.TvCinemaUpdateStore(context) }
    var cinemaUpdateSignal by remember { mutableIntStateOf(0) }
    LaunchedEffect(mode) {
        if (mode != TvMode.Cinema) return@LaunchedEffect
        if (!updateWatch.shouldCheck()) return@LaunchedEffect
        kotlinx.coroutines.delay(14_000)
        val tracked = runCatching { updateStore.all() }.getOrDefault(emptyList())
            .filter { it.knownCount > 0 }
            .take(5)
        for (item in tracked) {
            val card = runCatching {
                cinemaRepo.findCard(
                    item.title,
                    ai.luma.android.tv.cinema.CinemaKind.Series,
                    background = true,
                )
            }.getOrNull() ?: continue
            // 只探前两条源：巡检是后台任务，不能在一部剧上耗太久。
            for (candidate in card.hits.take(2)) {
                val count = runCatching { cinemaRepo.probeEpisodeCount(candidate) }.getOrNull() ?: continue
                runCatching { updateStore.found(item.key, count, candidate) }
                break
            }
        }
        // 查完再记「这轮过了」：中途被切走不算查过，下次进影院可以接着查。
        updateWatch.markChecked()
        cinemaUpdateSignal += 1
    }
    val activeSection = if (section in navSections) section else navSections.firstOrNull() ?: section

    fun goSection(picked: TvSection) {
        if (picked == TvSection.Television) {
            tvOpen = true
        } else {
            tvOpen = false
            section = picked
        }
    }

    /// 从观看记录 / 桌面 Play Next 回到上次的位置：直播回到那个台，影院直接开详情续播。
    fun resumeTrail(entry: TrailEntry) {
        // 回看记录也写 kind="live"（isLive=false），按 kind 判断，别只看 isLive。
        val liveEntry = entry.kind == "live" || entry.isLive
        if (liveEntry && entry.key.startsWith("tv:")) {
            TvSearchIndex.requestChannel(entry.key.removePrefix("tv:"))
            onMode(TvMode.Tv)
        }
        if (!liveEntry && entry.kind == "cinema") {
            TvCinemaDeepLink.pending = CinemaCard(
                key = entry.key.removePrefix("cinema:"),
                title = entry.title,
                cover = entry.coverURL,
                remark = entry.subtitle.orEmpty(),
                rating = null,
                updatedAt = entry.updatedAt,
                hits = listOf(
                    CinemaHit(
                        sourceId = entry.sourceID,
                        sourceName = entry.sourceName,
                        itemId = entry.itemID,
                        title = entry.title,
                        cover = entry.coverURL,
                        remark = entry.subtitle.orEmpty(),
                        episodeCount = entry.episodes.size.takeIf { it > 0 },
                    ),
                ),
                score = 1_000.0,
            )
            // 记下来源：退回到列表后把「我的 → 观看记录」放回来。
            meReturn = true
            cinemaOpenSignal += 1
            onMode(TvMode.Cinema)
        }
    }

    // 桌面 Play Next 点进来：等主壳装好再路由；冷启动时信号留在 object 里不会丢。
    // 注意别把 pendingKey 当 LaunchedEffect 的 key：consume() 会把它清空，key 一变
    // 就把正在跑的协程（整库解析 + 路由）取消掉，深链一条都落不了地。
    LaunchedEffect(Unit) {
        snapshotFlow { TvWatchNextDeepLink.pendingKey }
            .filterNotNull()
            .collect { key ->
                TvWatchNextDeepLink.consume()
                // 足迹是整库 JSON，别在主线程解；解不到就当这条卡片过期了。
                val entry = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
                    runCatching { TrailStore(context).all().firstOrNull { it.key == key } }.getOrNull()
                }
                if (entry == null) {
                    TvDiag.add("深链", "找不到足迹 · $key")
                } else {
                    TvDiag.add("深链", "${entry.kind} · ${entry.title}")
                    resumeTrail(entry)
                }
            }
    }

    // 顶栏自由排序：挪位只改内存，落地（OK）才写盘，返回（Back）把顺序还原。
    fun moveTab(tab: TvSection, to: Int) {
        val list = cinemaTabs.toMutableList()
        val from = list.indexOf(tab)
        if (from < 0 || to !in list.indices || from == to) return
        list.removeAt(from)
        list.add(to, tab)
        cinemaTabs = list
    }

    fun commitTabs() {
        prefs.cinemaTabsRaw = cinemaTabs.joinToString(",") { it.name }
        android.widget.Toast.makeText(context, "频道顺序已保存", android.widget.Toast.LENGTH_SHORT).show()
    }

    // 影院顶栏「聚焦即切」：遥控左右走过 tab，下面的内容自动跟着换。
    // 260ms 防抖：连按着掠过几档时只落最后一档，不会每档都撞一次源站。
    var pendingTab by remember { mutableStateOf<TvSection?>(null) }
    fun switchFromFocus(picked: TvSection) {
        if (picked == activeSection) return
        pendingTab = picked
        scope.launch {
            delay(140)
            if (pendingTab == picked) {
                pendingTab = null
                goSection(picked)
            }
        }
    }

    // 顶栏按 OK：除了切栏目，还明确表示「要进内容区」，加载完把焦点落到片单上。
    fun enterSection(picked: TvSection) {
        goSection(picked)
        if (mode == TvMode.Cinema) enterSignal += 1
    }

    // 播放层占屏时，系统状态栏 / 导航栏也收起来（点播进来就是全屏）。
    val cinemaFullscreen = (mode == TvMode.Cinema || mode == TvMode.Local) && cinemaPlaying
    // 详情页也占满一屏：详情自己带「返回」提示，顶栏与侧栏跟着收起（跟新的 tab 逻辑一致）。
    // 频道 / 筛选抽屉开着：菜单键让给抽屉（移除频道），不再被「我的」抢走。
    var cinemaOverlay by remember { mutableStateOf(false) }
    val chromeHidden = cinemaFullscreen || detailOpen
    val activityWindow = context.findActivity()?.window
    LaunchedEffect(cinemaFullscreen) {
        setSystemBarsHidden(activityWindow, cinemaFullscreen)
    }
    DisposableEffect(Unit) {
        onDispose { setSystemBarsHidden(activityWindow, false) }
    }

    suspend fun load() {
        if (!session.isPaired) {
            paired = false
            return
        }
        loading = true
        error = null
        try {
            info = session.info()
            val first = session.page(0, 120)
            assets = first?.items ?: emptyList()
            total = first?.total ?: 0
            paired = true
        } catch (failure: Exception) {
            error = failure.message ?: "连不上主机"
            paired = session.isPaired
        } finally {
            loading = false
        }
    }

    // 只有「真的换了形态」才重置栏目。首次组合不能重置：
    // section 的初始值已经是这个形态的默认栏目了。
    var lastMode by remember { mutableStateOf(mode) }
    LaunchedEffect(mode) {
        if (mode != lastMode) {
            // 换回影院也落「推荐」：和冷启动同一条规矩，不让上一轮的栏目影响这一轮。
            section = defaultSection(mode)
            lastMode = mode
        }
        tvOpen = mode == TvMode.Tv
        // 换形态时把搜索收掉：影院那套整页搜索在电视 / 本地形态下没有意义，
        // 留着会出现「人已经在电视形态、屏上却还挂着影院搜索页」的错位。
        searchOpen = false
        searchReturn = false
    }
    LaunchedEffect(Unit) { load() }
    // 图库也给全局搜索一份索引：搜索页只读，不反向依赖图库页面。
    LaunchedEffect(assets) {
        TvSearchIndex.photos = assets.map { it.id to it.name }
    }

    fun performExit() {
        // 真退出前把该收的收掉：试听音频、上次频道。
        ai.luma.android.tv.player.TvSoundPreview.stop()
        // 「确定退出」300ms 后会杀进程，ON_STOP 不保证跑得到：形态与栏目在这里显式落一次，
        // 否则「上次在直播 / 上次在电影」会退回上一个保存点，等于记错。
        prefs.mode = if (tvOpen) TvMode.Tv else mode
        if (!rememberOnExit) {
            prefs.lastChannelId = ""
            prefs.lastChannelName = ""
        }
        exitArmed = false
        runCatching { activity?.finishAffinity() }
        // 电视与盒子都是 MTK：一个进程只给两只 AVC 硬解实例。播放器偶发 release 不干净时，
        // 只 finish Activity 进程还活着，重新打开仍是同一个进程 —— 于是又提示「解码器被占满」，
        // 只有强制停止才能恢复。所以「确定退出」必须真的结束进程，下次打开才是干净的。
        android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({
            runCatching { android.os.Process.killProcess(android.os.Process.myPid()) }
        }, 300L)
    }

    BackHandler {
        when {
            searchOpen -> searchOpen = false
            // 退出页也要能“返回”：不再自动退出，必须明确选「确定退出」。
            exitArmed -> exitArmed = false
            meOpen -> meOpen = false
            route == TvRoute.Pairing -> {
                route = TvRoute.Main
                pairError = null
            }
            // 不再用一句 Toast 打发退出：给一页「把灯留在这一台」，顺手交代记住与清理。
            else -> exitArmed = true
        }
    }

    if (route == TvRoute.Pairing) {
        TvPairingPage(
            busy = pairing,
            error = pairError,
            onCancel = {
                route = TvRoute.Main
                pairError = null
            },
            onSubmit = { address, code ->
                scope.launch {
                    pairing = true
                    pairError = null
                    try {
                        info = session.pair(address, code)
                        route = TvRoute.Main
                        load()
                    } catch (failure: Exception) {
                        pairError = failure.message ?: "配对失败"
                    } finally {
                        pairing = false
                    }
                }
            },
        )
        return
    }

    val epgHint = remember {
        val last = TvEpgCache.lastSync(context)
        val clock = if (last <= 0L) "" else java.time.Instant.ofEpochMilli(last)
            .atZone(java.time.ZoneId.systemDefault())
            .format(java.time.format.DateTimeFormatter.ofPattern("HH:mm"))
        if (last <= 0L) "还没有缓存 · 按 OK 打开节目导航会自动拉取"
        else "每 ${prefs.epgRefreshHours} 小时自动更新 · 上次 $clock"
    }

    @Composable
    fun SettingsPanel(onClose: () -> Unit, docked: Boolean = false, active: Boolean = true) {
        TvMePanel(
            palette = palette,
            session = session,
            paired = paired,
            hostInfo = info,
            docked = docked,
            // 关面板的那 170ms 里不再围栏：否则收起的瞬间按方向键会被吞掉。
            active = active,
            mode = mode,
            appearance = appearance,
            onAppearance = onAppearance,
            accent = accent,
            customAccent = customAccent,
            onAccent = onAccent,
            onCustomAccent = onCustomAccent,
            layout = layout,
            onLayout = onLayout,
            soundMode = soundMode,
            onSoundMode = onSoundMode,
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
            fontSize = fontSize,
            onFontSize = onFontSize,
            rememberOnExit = rememberOnExit,
            onRememberOnExit = onRememberOnExit,
            epgHint = epgHint,
            onClose = onClose,
            startPage = meStartPage,
            onStartConsumed = { meStartPage = null },
            onMode = {
                onMode(it)
                onClose()
            },
            onManualPair = {
                onClose()
                route = TvRoute.Pairing
            },
            onReplayOnboarding = {
                onClose()
                onReplayOnboarding()
            },
            onOpenCinemaCard = { card ->
                val source = card.primary.sourceId
                if (source == "meta" || source == "wish") {
                    // 收藏里的「仅资料 / 预约」条目没有可播源：按资料卡进详情，详情页后台找源。
                    TvCinemaDeepLink.pending = ai.luma.android.tv.cinema.metaCard(
                        title = card.title,
                        year = card.year,
                        cover = card.cover,
                        rating = card.shownRating,
                        source = if (source == "wish") "预约" else "资料",
                        remark = card.remark.replace("仅资料", "").replace("预约", "").trim(),
                        isTV = card.kind == ai.luma.android.tv.cinema.CinemaKind.Series,
                    )
                } else {
                    // 收藏里点的一张片：交给影院深链，落地直接开详情。
                    TvCinemaDeepLink.pending = card
                }
                cinemaOpenSignal += 1
                onMode(TvMode.Cinema)
                onClose()
            },
            onResumeTrail = { entry ->
                resumeTrail(entry)
                onClose()
            },
        )
    }

    // 长按返回唤起的四入口浮层（状态挂在 Activity 上，短按返回仍走各面板的 BackHandler）。
    val quickState = (activity as? MainActivity)?.quickSwitch
    val quickOpen = quickState?.value == true
    val currentEntry = when {
        tvOpen -> TvEntry.Live
        mode == TvMode.Local -> TvEntry.Local
        mode == TvMode.Gallery -> TvEntry.Gallery
        else -> TvEntry.Cinema
    }
    // 四宫格的下标自己记：不依赖 Compose 焦点（这台遥控器上焦点请求不稳）。
    var quickIndex by remember { mutableStateOf(0) }
    LaunchedEffect(quickOpen) {
        if (quickOpen) quickIndex = TvEntry.entries.indexOf(currentEntry).coerceAtLeast(0)
    }
    // 菜单键长按 = 四宫格，短按 = 原来的「我的」。返回键不再参与，逐层收起照旧。
    var menuDown by remember { mutableStateOf(false) }
    var menuLong by remember { mutableStateOf(false) }
    // 四宫格关掉后短暂屏蔽菜单键：按住不放时系统会继续送重复键，别刚关就又弹出来。
    var menuCooldownUntil by remember { mutableStateOf(0L) }
    fun closeQuick() {
        quickState?.value = false
        menuDown = false
        menuLong = false
        menuCooldownUntil = android.os.SystemClock.elapsedRealtime() + 800L
    }
    fun onMenuKey(type: KeyEventType) {
        // 四宫格已经开着：菜单键不再参与开关，只有返回 / 取消能收。
        if (quickOpen) return
        if (type == KeyEventType.KeyDown) {
            if (menuDown) return
            if (android.os.SystemClock.elapsedRealtime() < menuCooldownUntil) return
            menuDown = true
            menuLong = false
            scope.launch {
                delay(550)
                if (menuDown) {
                    menuLong = true
                    quickState?.value = true
                }
            }
        } else {
            val fired = menuLong
            menuDown = false
            menuLong = false
            if (!fired) {
                quickState?.value = false
                meOpen = !meOpen
            }
        }
    }
    fun goQuick(entry: TvEntry) {
        closeQuick()
        searchOpen = false
        exitArmed = false
        when (entry) {
            // 直播也算「换了形态」：不写 mode 的话，冷启动会落回上一次的影院，
            // 而不是刚才看的那一台。
            TvEntry.Live -> {
                tvOpen = true
                onMode(TvMode.Tv)
            }
            TvEntry.Cinema -> {
                tvOpen = false
                onMode(TvMode.Cinema)
            }
            TvEntry.Local -> {
                tvOpen = false
                onMode(TvMode.Local)
            }
            TvEntry.Gallery -> {
                tvOpen = false
                onMode(TvMode.Gallery)
            }
        }
    }

    // 四宫格的按键：返回 / 取消才关；菜单键不再当开关（按住不放时也不会自己收）。
    fun quickKey(event: androidx.compose.ui.input.key.KeyEvent): Boolean {
        if (!quickOpen) return false
        if (event.type == KeyEventType.KeyDown) {
            when (event.key) {
                Key.Back -> closeQuick()
                Key.Menu -> Unit
                Key.DirectionLeft -> quickIndex = (quickIndex - 1).coerceAtLeast(0)
                Key.DirectionRight -> quickIndex = (quickIndex + 1).coerceAtMost(TvEntry.entries.size)
                Key.DirectionDown -> quickIndex = TvEntry.entries.size
                Key.DirectionUp -> if (quickIndex == TvEntry.entries.size) quickIndex = 0
                Key.DirectionCenter, Key.Enter -> {
                    val entry = TvEntry.entries.getOrNull(quickIndex)
                    if (entry == null) closeQuick() else goQuick(entry)
                }
                else -> Unit
            }
        }
        return true
    }

    // 电视模式：进来就是全屏直播；「我的」以右侧挤入的覆盖层出现，播放不中断。
    if (tvOpen) {
        Box(
            Modifier
                .fillMaxSize()
                .onPreviewKeyEvent { event ->
                    // 四宫格开着时：返回 / 取消 才收；菜单键不再当开关。
                    if (quickKey(event)) return@onPreviewKeyEvent true
                    // 搜索 / 语音键：电视形态也走同一颗键，不用先退回片单再找入口。
                    if (event.type == KeyEventType.KeyDown && event.key.nativeKeyCode in searchKeyCodes) {
                        openSearch()
                        return@onPreviewKeyEvent true
                    }
                    // 搜索抽屉 / 我的面板开着时，菜单键交给它们自己（我的二级页要用 Menu 删条）。
                    if (event.key == Key.Menu && !searchOpen && !meOpen) {
                        onMenuKey(event.type)
                        return@onPreviewKeyEvent true
                    }
                    false
                },
        ) {
            TvLive(
                session = session,
                soundMode = soundMode,
                onSoundMode = onSoundMode,
                pictureFit = pictureFit,
                onPictureFit = onPictureFit,
                pictureScale = pictureScale,
                pictureMode = pictureMode,
                nightMode = nightMode,
                subtitleSize = subtitleSize,
                inputEnabled = !meOpen && !exitArmed && !searchOpen && !inputBlocked && !quickOpen,
                onOpenSearch = { openSearch() },
                onOpenSettings = { meOpen = true },
                onExit = {
                    // 不再直接 finish：先给一块「灯要灭了」的退出页，把记住与清理说清楚。
                    meOpen = false
                    exitArmed = true
                    lastBackAt[0] = 0L
                },
            )
            AnimatedVisibility(
                visible = meOpen,
                enter = slideInHorizontally(initialOffsetX = { it }) + fadeIn(),
                exit = slideOutHorizontally(targetOffsetX = { it }) + fadeOut(),
                modifier = Modifier.align(Alignment.TopEnd),
            ) {
                SettingsPanel(onClose = { meOpen = false }, active = meOpen)
            }
            if (searchOpen) {
                if (mode == TvMode.Cinema) {
                    // 影院搜索整屏：按豆瓣 / TMDB / 优酷 / B站 / 站内分栏。
                    TvCinemaSearchOverlay(
                        repo = cinemaRepo,
                        sources = cinemaSearchSources,
                        session = cinemaSearchSession,
                        onOpen = { card, autoPlay ->
                            searchOpen = false
                            // 从搜索点进详情：退回来要回到刚才那一屏搜索结果。
                            searchReturn = true
                            TvCinemaDeepLink.pending = card
                            TvCinemaDeepLink.pendingAutoPlay = autoPlay
                            cinemaOpenSignal += 1
                        },
                        onOpenMeta = { item ->
                            // 只有资料的条目：直接进详情，先铺资料，后台各源找片。
                            searchOpen = false
                            searchReturn = true
                            TvCinemaDeepLink.pending = ai.luma.android.tv.cinema.metaCard(
                                title = item.title,
                                year = item.meta.take(4).toIntOrNull(),
                                cover = item.cover,
                                rating = item.rating,
                                source = item.badge,
                                remark = item.meta,
                                isTV = item.isTV,
                            )
                            cinemaOpenSignal += 1
                        },
                        onClose = { searchOpen = false },
                    )
                } else {
                    // 搜索也改成左侧抽屉：和频道 / 筛选同一套开合，不再整屏盖住画面。
                    TvSideDrawer(
                        width = TvPanelWidth,
                        topInset = TvTopBarHeight,
                        visible = searchOpen,
                        onClose = { searchOpen = false },
                        onHidden = {
                            if (!overlayBusy()) focusHub.restore(TvBarId.Entry(3), openerExists = !detailOpen)
                        },
                    ) {
                        TvGlobalSearchPage(
                            onPickChannel = { id ->
                                searchOpen = false
                                tvOpen = true
                                TvSearchIndex.requestChannel(id)
                            },
                            onPickProgram = { id, program ->
                                searchOpen = false
                                tvOpen = true
                                TvSearchIndex.requestChannel(id, program)
                            },
                            onOpenPhotos = {
                                // 图库是独立形态：只改 section 会让顶栏仍选中影院栏目，内容却是图库，属于错位。
                                searchOpen = false
                                tvOpen = false
                                onMode(TvMode.Gallery)
                            },
                            onClose = { searchOpen = false },
                            onExitUp = { searchOpen = false },
                            compact = true,
                        )
                    }
                }
            }
            if (exitArmed) {
                TvExitCurtain(
                    palette = palette,
                    resumeLabel = prefs.lastChannelName.ifBlank { "这一台" },
                    remember = rememberOnExit,
                    onCancel = { exitArmed = false },
                    onConfirm = { performExit() },
                )
            }
            if (quickOpen) {
                TvQuickSwitch(
                    current = currentEntry,
                    index = quickIndex,
                    onPick = { goQuick(it) },
                    onClose = { closeQuick() },
                )
            }
        }
        return
    }

    // 「顶栏」排布里顶栏改成浮层后，只有列表页需要给它让出高度；
    // 影院详情页直接铺满整屏（它自己画满幅剧照），进入时不再整页上移。
    // 高度用顶栏量出来的真实值：字号 / 密度不同时不会多出一条空白，也不会被顶栏压住。
    var topBarHeightPx by remember { mutableIntStateOf(0) }
    val density = LocalDensity.current
    val chromeInset = if (layout == TvLayout.Top) {
        with(density) { (if (topBarHeightPx > 0) topBarHeightPx.toDp() else TvTopBarHeight) }
    } else {
        0.dp
    }

    // 「我的」是盖在内容上的一层浮层：不再挤压背后的影院 / 图库，
    // 否则打开设置会把片单挤变形，关掉又要整体重排一次（这台机器上直接掉帧）。
    @Composable
    fun SectionContent() {
        when {
            // 本地影院 P0：空库先引导接入；接入后目录浏览与试播。
            // 四个入口（源 / 栏目 / 筛选 / 搜索）与在线影院共用同一套顶栏位置。
            mode == TvMode.Local -> Box(Modifier.fillMaxSize().padding(top = chromeInset)) {
                ai.luma.android.tv.local.TvLocalCinema(
                    firstFocus = contentFocus,
                    sourcesSignal = localSourcesSignal,
                    channelsSignal = localChannelsSignal,
                    filtersSignal = localFiltersSignal,
                    searchSignal = localSearchSignal,
                    onPlayerActive = { cinemaPlaying = it },
                    onOverlayActive = { localOverlay = it },
                    onExitToTop = { returnToEntry(it) },
                )
            }
            mode == TvMode.Gallery || section == TvSection.Photos || activeSection == TvSection.Home ->
                Box(Modifier.fillMaxSize().padding(top = chromeInset)) {
                    TvPlaceholder(
                        icon = Icons.Outlined.PhotoLibrary,
                        title = "主机图库",
                        subtitle = "相册墙、回忆与人物地点正在收尾，下个版本见。",
                        chips = listOf("相册墙", "回忆", "人物 · 地点"),
                    )
                }
            loading && assets.isEmpty() -> {
                Box(
                    Modifier.fillMaxSize().padding(top = chromeInset),
                    contentAlignment = Alignment.Center,
                ) {
                    CircularProgressIndicator(color = palette.accent, strokeWidth = 2.dp)
                }
            }
            else -> {
                TvCinemaShelf(
                    section = activeSection,
                    topInset = chromeInset,
                    session = session,
                    firstFocus = contentFocus,
                    // 顶栏 / 内容区的焦点请求都由中枢统一发出，这里必须用同一个实例。
                    focusHub = focusHub,
                    onUpToTabs = { tabJump += 1 },
                    autoSwitchOnFocus = mode == TvMode.Cinema,
                    focusContentSignal = enterSignal,
                    onPlayerActive = { cinemaPlaying = it },
                    channelsSignal = cinemaChannelsSignal,
                    filtersSignal = cinemaFiltersSignal,
                    dismissSignal = cinemaDismissSignal,
                    onFilterSummary = { cinemaFilterSummary = it },
                    clearFilterSignal = cinemaClearFilterSignal,
                    openSignal = cinemaOpenSignal,
                    sourcesSignal = cinemaSourcesSignal,
                    updateSignal = cinemaUpdateSignal,
                    onDetailActive = { active ->
                        detailOpen = active
                        // 从「观看记录」起播后退回列表：把「我的」放回来，并落在观看记录页。
                        if (!active && meReturn) {
                            meReturn = false
                            meStartPage = ai.luma.android.tv.settings.TvMePage.History
                            meOpen = true
                        }
                    },
                    onOverlayActive = { cinemaOverlay = it },
                    onOverlayEntry = { cinemaOverlayEntry = it ?: -1 },
                    tabs = cinemaTabs,
                    onTabsChange = { tabs ->
                        // 推荐 / 电影 / 电视剧 常驻：老版本存过「删掉它们」的配置，这里补回来。
                        val locked = listOf(TvSection.Recommend, TvSection.Movies, TvSection.Series)
                        val next = tabs + locked.filter { it !in tabs }
                        cinemaTabs = next
                        prefs.cinemaTabsRaw = next.joinToString(",") { it.name }
                        // 当前停在被隐藏的栏目上：立刻落到第一个栏目，避免顶栏与内容对不上。
                        if (section !in next) section = next.firstOrNull() ?: TvSection.Recommend
                    },
                    onPickSection = { goSection(it) },
                    detailRefocus = detailRefocus,
                    // 从搜索点进来的详情退到空栈：把搜索页原样放回来（会话里留着关键词与结果）。
                    // 隔一拍再放：详情那一下「返回」还没走完，同一帧就把搜索页铺上来，
                    // 这次按键会被新页面的返回处理再收一次，搜索页一出现就自己关掉。
                    onDetailClosed = {
                        if (searchReturn) {
                            searchReturn = false
                            scope.launch {
                                delay(220)
                                searchOpen = true
                            }
                            true
                        } else {
                            false
                        }
                    },
                )
            }
        }
    }

    Box(
        Modifier
            .fillMaxSize()
            .background(palette.bg)
            .onPreviewKeyEvent { event ->
                // 四宫格开着时：返回 / 取消 才收；菜单键不再当开关。
                if (quickKey(event)) return@onPreviewKeyEvent true
                // 频道 / 筛选 / 搜索抽屉、我的面板开着时，菜单键属于它们自己（抽屉用它移除频道）。
                // 详情页不再占用菜单键：短按开「我的」、长按开四宫格，和电视 / 片单页保持一致；
                // 详情页的「跳集」有自己的操作条与胶囊，不靠快捷键。
                if (event.key == Key.Menu && !cinemaOverlay && !cinemaSourcesOpen && !searchOpen &&
                    !meOpen && !localOverlay
                ) {
                    onMenuKey(event.type)
                    return@onPreviewKeyEvent true
                }
                if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                // 搜索 / 语音键：统一进搜索页；AI 助手的入口也在那一页。
                if (event.key.nativeKeyCode in searchKeyCodes) {
                    if (mode == TvMode.Local) localSearchSignal += 1 else openSearch()
                    return@onPreviewKeyEvent true
                }
                // 沉浸排布：按上键把顶栏叫回来（菜单键已归属「我的」，不再兼职）。
                if (!cinemaFullscreen && layout == TvLayout.Immersive && event.key == Key.DirectionUp) {
                    topBarVisible = true
                    return@onPreviewKeyEvent false
                }
                false
            },
    ) {
        // 「我的」是布局的一部分：打开时把左边内容挤窄、自己在右侧独占一栏，
        // 而不是盖一层遮罩压在上面（用户明确要求「挤开」，不是覆盖）。
        Row(Modifier.fillMaxSize()) {
            Column(
                Modifier
                    .weight(1f)
                    .fillMaxHeight()
                    // 面板是焦点孤岛：它开着的时候，背后这整片（顶栏 + 内容区）一律不可聚焦。
                    // 不这样做的话，面板里按左键，系统的二维焦点搜索会跳到背后那片片单上，
                    // 表现就是「焦点跑了、找不回来」。
                    .focusProperties { canFocus = overlayOpener == null },
            ) {
            // 注意：这里始终走同一套布局分支，播放时只把顶栏 / 侧栏「滑走」。
            // 如果用 if/else 换整棵子树，TvCinemaShelf 会被重建，正在播的播放层会跟着丢状态。
            when (layout) {
                TvLayout.Side -> {
                    Row(Modifier.fillMaxSize()) {
                        AnimatedVisibility(
                            visible = !chromeHidden,
                            enter = slideInHorizontally(initialOffsetX = { -it }) + fadeIn(),
                            exit = slideOutHorizontally(targetOffsetX = { -it }) + fadeOut(),
                        ) {
                            TvSideRail(
                                selected = activeSection,
                                sections = navSections,
                                paired = paired,
                                meFocus = meFocus,
                                contentFocus = contentFocus,
                                focusTabSignal = tabJump,
                                entryJumpSignal = entryJumpSignal,
                                entryJumpIndex = entryJumpIndex,
                                pinnedEntry = barPinnedEntry,
                                pinnedMe = barPinnedMe,
                                autoSwitchOnFocus = mode == TvMode.Cinema,
                                onFocusSwitch = { switchFromFocus(it) },
                                onSelect = { enterSection(it) },
                                onMe = { meOpen = true },
                                onSearch = { chromeSearch() },
                                onSources = chromeSourcesAction,
                                channelsLabel = if (mode == TvMode.Local) "栏目" else "频道",
                                onChannels = chromeChannelsAction,
                                onFilters = chromeFiltersAction,
                                filterSummary = if (mode == TvMode.Local) null else cinemaFilterSummary,
                                onClearFilter = if (mode == TvMode.Cinema) {
                                    { cinemaClearFilterSignal += 1 }
                                } else {
                                    null
                                },
                                onMoveTab = if (mode == TvMode.Cinema) {
                                    { tab, to -> moveTab(tab, to) }
                                } else {
                                    null
                                },
                                onCommitTabs = if (mode == TvMode.Cinema) {
                                    { commitTabs() }
                                } else {
                                    null
                                },
                                onRestoreTabs = if (mode == TvMode.Cinema) {
                                    { order ->
                                        cinemaTabs = order
                                        prefs.cinemaTabsRaw = order.joinToString(",") { it.name }
                                    }
                                } else {
                                    null
                                },
                            )
                        }
                        Column(Modifier.weight(1f).fillMaxSize()) {
                            SectionContent()
                        }
                    }
                }
                TvLayout.Immersive -> {
                    // 焦点在顶栏里时不自动收起：否则用户正走着 tab，6 秒一到整排连同焦点一起消失。
                    var topBarHot by remember { mutableStateOf(false) }
                    Box(Modifier.fillMaxSize()) {
                        SectionContent()
                        TopBarOverlay(
                            visible = topBarVisible && !chromeHidden,
                            modifier = Modifier.align(Alignment.TopCenter),
                        ) {
                            Column(Modifier.background(palette.bg)) {
                                TvTopBar(
                                    selected = activeSection,
                                    sections = navSections,
                                    compact = false,
                                    meFocus = meFocus,
                                    contentFocus = contentFocus,
                                    focusTabSignal = tabJump,
                                    autoSwitchOnFocus = mode == TvMode.Cinema,
                                    onFocusSwitch = { switchFromFocus(it) },
                                    onSelect = { enterSection(it) },
                                    onMe = { meOpen = true },
                                    onSearch = { chromeSearch() },
                                    onFocusWithin = { topBarHot = it },
                                    entryJumpSignal = entryJumpSignal,
                                    entryJumpIndex = entryJumpIndex,
                                    pinnedEntry = barPinnedEntry,
                                    pinnedMe = barPinnedMe,
                                    onSources = chromeSourcesAction,
                                    channelsLabel = if (mode == TvMode.Local) "栏目" else "频道",
                                    onChannels = chromeChannelsAction,
                                    onFilters = chromeFiltersAction,
                                    filterSummary = if (mode == TvMode.Local) null else cinemaFilterSummary,
                                    onClearFilter = if (mode == TvMode.Cinema) {
                                        { cinemaClearFilterSignal += 1 }
                                    } else {
                                        null
                                    },
                                    onMoveTab = if (mode == TvMode.Cinema) {
                                        { tab, to -> moveTab(tab, to) }
                                    } else {
                                        null
                                    },
                                    onCommitTabs = if (mode == TvMode.Cinema) {
                                        { commitTabs() }
                                    } else {
                                        null
                                    },
                                    onRestoreTabs = if (mode == TvMode.Cinema) {
                                        { order ->
                                            // 取消排序：内存和磁盘一起还原，否则下次冷启动还是挪过的顺序。
                                            cinemaTabs = order
                                            prefs.cinemaTabsRaw = order.joinToString(",") { it.name }
                                        }
                                    } else {
                                        null
                                    },
                                )
                                Box(Modifier.fillMaxWidth().height(1.dp).background(palette.line))
                            }
                        }
                    }
                    LaunchedEffect(topBarVisible, topBarHot) {
                        if (topBarVisible && !topBarHot) {
                            delay(6000)
                            topBarVisible = false
                        }
                    }
                }
                TvLayout.Top -> {
                    // 顶栏是浮层：内容始终从 y=0 起。进详情只淡出顶栏、不重排内容，
                    // 所以不会再出现「详情页先低 56dp、再整页上移」的抖动。
                    // 列表页由 TvCinemaShelf 的 topInset 自己让位，详情页直接铺满。
                    Box(Modifier.fillMaxSize()) {
                        SectionContent()
                        // 只用透明度做显隐：顶栏是浮层，淡出期间不占位、不推内容。
                        val barAlpha by animateFloatAsState(
                            targetValue = if (chromeHidden) 0f else 1f,
                            animationSpec = tween(200),
                            label = "topBarAlpha",
                        )
                        if (barAlpha > 0.01f) {
                        Column(
                            Modifier
                                .fillMaxWidth()
                                .onSizeChanged { topBarHeightPx = it.height }
                                .graphicsLayer { alpha = barAlpha }
                                .background(palette.bg),
                        ) {
                            TvTopBar(
                                selected = activeSection,
                                sections = navSections,
                                compact = false,
                                meFocus = meFocus,
                                contentFocus = contentFocus,
                                focusTabSignal = tabJump,
                                entryJumpSignal = entryJumpSignal,
                                entryJumpIndex = entryJumpIndex,
                                pinnedEntry = barPinnedEntry,
                                pinnedMe = barPinnedMe,
                                autoSwitchOnFocus = mode == TvMode.Cinema,
                                onFocusSwitch = { switchFromFocus(it) },
                                onSelect = { enterSection(it) },
                                onMe = { meOpen = true },
                                onSearch = { chromeSearch() },
                                onSources = chromeSourcesAction,
                                channelsLabel = if (mode == TvMode.Local) "栏目" else "频道",
                                onChannels = chromeChannelsAction,
                                onFilters = chromeFiltersAction,
                                filterSummary = if (mode == TvMode.Local) null else cinemaFilterSummary,
                                onClearFilter = if (mode == TvMode.Cinema) {
                                    { cinemaClearFilterSignal += 1 }
                                } else {
                                    null
                                },
                                onMoveTab = if (mode == TvMode.Cinema) {
                                    { tab, to -> moveTab(tab, to) }
                                } else {
                                    null
                                },
                                onCommitTabs = if (mode == TvMode.Cinema) {
                                    { commitTabs() }
                                } else {
                                    null
                                },
                                onRestoreTabs = if (mode == TvMode.Cinema) {
                                    { order ->
                                        cinemaTabs = order
                                        prefs.cinemaTabsRaw = order.joinToString(",") { it.name }
                                    }
                                } else {
                                    null
                                },
                            )
                            Box(Modifier.fillMaxWidth().height(1.dp).background(palette.line))
                        }
                        }
                    }
                }
            }
            }
            // 停靠栏：宽度只切一次（开 / 关各一次布局），面板用 translationX 滑入滑出。
            // 原来的 animateDpAsState 会在 150ms 内每帧重组整个 TvShell（内容区 lambda 每次重建，
            // 影院整棵树跟着重组 + 重排），这台机器上就是「打开我的」卡一下的主因。
            LaunchedEffect(meOpen) {
                if (meOpen) {
                    meAlive = true
                } else {
                    // 比「还焦点」晚一点再卸载（140ms 还焦点）：焦点先落回头像，面板再消失，中间不会闪。
                    delay(260)
                    meAlive = false
                    // 面板已经卸载：焦点若还没交还（被播放页 / 详情页接手了），把钉住的激活撤掉，
                    // 否则顶栏会一直亮着「我的」。
                    focusHub.release(TvBarId.Me)
                    // 兜底：还焦点那一步落空了（面板卸载时焦点还留在它里面），这里再叫一次头像，
                    // 不然焦点会悬空，后面的按键全打到看不见的地方。
                    if (!detailOpen && !overlayBusy()) runCatching { meFocus.requestFocus() }
                }
            }
            val meSlide by animateFloatAsState(
                targetValue = if (meOpen) 0f else 1f,
                animationSpec = tween(150),
                label = "me-dock-slide",
            )
            if (meAlive) {
                Box(Modifier.width(500.dp).fillMaxHeight().clipToBounds()) {
                    Box(
                        Modifier
                            .width(500.dp)
                            .fillMaxHeight()
                            // 只在绘制阶段读 meSlide：滑动过程中不触发重组。
                            .graphicsLayer { translationX = meSlide * 500.dp.toPx() },
                    ) {
                        SettingsPanel(onClose = { meOpen = false }, docked = true, active = meOpen)
                    }
                }
            }
        }

        // 源管理也走左侧抽屉：和频道 / 筛选 / 搜索同一套开合与焦点规则。
        TvSideDrawer(
            visible = cinemaSourcesOpen,
            width = TvPanelWidth,
            topInset = TvTopBarHeight,
            onClose = { cinemaSourcesOpen = false },
            // 抽屉卸载后再还焦点，避免先闪到「推荐」再回来。
            onHidden = {
                if (!overlayBusy()) focusHub.restore(TvBarId.Entry(0), openerExists = !detailOpen)
            },
        ) {
            TvCinemaSourcesOverlay(
                repo = cinemaRepo,
                visible = cinemaSourcesOpen,
                onClose = { cinemaSourcesOpen = false },
                onChanged = { cinemaSourcesSignal += 1 },
                // 「上」退出也只负责关面板：还焦点统一由 onHidden 做。
                onExitUp = { cinemaSourcesOpen = false },
            )
        }

        // 影院搜索是一整页（左输入台 / 右结果墙），不走抽屉：
        // 抽屉只有 420dp 宽，左边的键盘和右边的结果墙根本铺不开，搜索在影院里等于没有。
        // 其它形态（电视 / 图库）仍然是原来那份跨频道 / 节目的全局搜索抽屉。
        if (mode == TvMode.Cinema && searchOpen) {
            TvCinemaSearchOverlay(
                repo = cinemaRepo,
                sources = cinemaSearchSources,
                session = cinemaSearchSession,
                onOpen = { card, autoPlay ->
                    searchOpen = false
                    // 从搜索点进详情：退回来要回到刚才那一屏搜索结果。
                    searchReturn = true
                    TvCinemaDeepLink.pending = card
                    // OK 是「现在就看」：详情页拿这个标记秒播，不再让用户按第二次。
                    TvCinemaDeepLink.pendingAutoPlay = autoPlay
                    cinemaOpenSignal += 1
                },
                onOpenMeta = { item ->
                    // 只有资料的条目：直接进详情，先铺资料，后台各源找片。
                    searchOpen = false
                    searchReturn = true
                    TvCinemaDeepLink.pending = ai.luma.android.tv.cinema.metaCard(
                        title = item.title,
                        year = item.meta.take(4).toIntOrNull(),
                        cover = item.cover,
                        rating = item.rating,
                        source = item.badge,
                        remark = item.meta,
                        isTV = item.isTV,
                    )
                    cinemaOpenSignal += 1
                },
                onClose = {
                    searchOpen = false
                    // 整页卸载后再把焦点还给顶栏的搜索入口，不然焦点会悬空。
                    scope.launch {
                        delay(120)
                        if (!overlayBusy()) focusHub.restore(TvBarId.Entry(3), openerExists = !detailOpen)
                    }
                },
            )
        } else {
            TvSideDrawer(
                width = TvPanelWidth,
                topInset = TvTopBarHeight,
                visible = searchOpen,
                onClose = { searchOpen = false },
                onHidden = {
                    if (!overlayBusy()) focusHub.restore(TvBarId.Entry(3), openerExists = !detailOpen)
                },
            ) {
                TvGlobalSearchPage(
                    onPickChannel = { id ->
                        searchOpen = false
                        tvOpen = true
                        TvSearchIndex.requestChannel(id)
                    },
                    onPickProgram = { id, program ->
                        searchOpen = false
                        tvOpen = true
                        TvSearchIndex.requestChannel(id, program)
                    },
                    onOpenPhotos = {
                        // 同上：切到图库形态，否则顶栏高亮与内容对不上。
                        searchOpen = false
                        tvOpen = false
                        onMode(TvMode.Gallery)
                    },
                    onClose = { searchOpen = false },
                    // 还焦点统一由抽屉卸载回调负责，这里不再重复请求。
                    onExitUp = { searchOpen = false },
                    compact = true,
                )
            }
        }

        if (exitArmed) {
            TvExitCurtain(
                palette = palette,
                // 不再写死「回到某台」：影院回栏目、本地回入口、图库回图库。
                resumeLabel = when {
                    tvOpen -> prefs.lastChannelName.ifBlank { "电视" }
                    mode == TvMode.Cinema -> "「${activeSection.label}」"
                    mode == TvMode.Local -> "本地影院"
                    else -> "图库"
                },
                remember = rememberOnExit,
                onCancel = { exitArmed = false },
                onConfirm = { performExit() },
            )
        }

        if (quickOpen) {
            TvQuickSwitch(
                current = currentEntry,
                index = quickIndex,
                onPick = { goQuick(it) },
                onClose = { closeQuick() },
            )
        }
    }
}

@Composable
private fun PhotoWall(
    assets: List<AssetSummary>,
    session: HostSession,
    firstFocus: FocusRequester,
) {
    LazyVerticalGrid(
        columns = GridCells.Fixed(7),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
        contentPadding = PaddingValues(start = 12.dp, end = 12.dp, top = 16.dp, bottom = 26.dp),
        modifier = Modifier.fillMaxSize(),
    ) {
        itemsIndexed(assets, key = { _, asset -> asset.id }) { index, asset ->
            TvPhotoTile(
                asset = asset,
                session = session,
                focusRequester = if (index == 0) firstFocus else null,
            )
        }
    }
}

@Composable
private fun TvPhotoTile(
    asset: AssetSummary,
    session: HostSession,
    focusRequester: FocusRequester?,
) {
    val palette = LocalTvPalette.current
    var focused by remember { mutableStateOf(false) }
    var bitmap by remember(asset.id) { mutableStateOf(ThumbCache.get(asset.id)) }
    LaunchedEffect(asset.id) {
        if (bitmap == null) bitmap = session.thumbnail(asset.id)
    }

    Box(
        Modifier
            .aspectRatio(1f)
            .clip(RoundedCornerShape(10.dp))
            .background(palette.surface)
            .border(
                width = if (focused) 2.dp else 1.dp,
                color = if (focused) palette.accent else palette.line,
                shape = RoundedCornerShape(10.dp),
            )
            .then(if (focusRequester != null) Modifier.focusRequester(focusRequester) else Modifier)
            .onFocusChanged { focused = it.isFocused }
            .focusable(),
    ) {
        bitmap?.let {
            Image(
                bitmap = it.asImageBitmap(),
                contentDescription = asset.name,
                contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize(),
            )
        }
        if (asset.isVideo) {
            Text(
                timecode(asset.durationMs),
                fontSize = 10.sp,
                fontWeight = FontWeight.Bold,
                color = Color.White,
                modifier = Modifier
                    .align(Alignment.BottomEnd)
                    .padding(6.dp)
                    .clip(RoundedCornerShape(4.dp))
                    .background(Color(0x80101318))
                    .padding(horizontal = 5.dp, vertical = 2.dp),
            )
        }
    }
}

/// 尚未开发的两个入口（本地影院 / 图库）：不挂半成品浏览页，先给一个有「房间感」的占位。
@Composable
private fun TvPlaceholder(
    icon: ImageVector,
    title: String,
    subtitle: String,
    chips: List<String>,
) {
    val palette = LocalTvPalette.current
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.width(640.dp)) {
            Box(Modifier.height(190.dp).fillMaxWidth(), contentAlignment = Alignment.Center) {
                // 底光：让这叠东西像被一束光托着。
                Box(
                    Modifier
                        .size(220.dp)
                        .background(
                            Brush.radialGradient(
                                listOf(palette.accent.copy(alpha = 0.18f), Color.Transparent),
                            ),
                        ),
                )
                // 三张还没整理的卡片，像刚搬进来的底片。
                repeat(3) { i ->
                    Box(
                        Modifier
                            .offset(x = ((i - 1) * 14).dp, y = ((i - 1) * -8).dp)
                            .graphicsLayer { rotationZ = (i - 1) * 5f }
                            .size(width = 132.dp, height = 100.dp)
                            .clip(RoundedCornerShape(14.dp))
                            .background(if (i == 1) palette.surface else palette.surface2)
                            .border(1.dp, palette.line, RoundedCornerShape(14.dp)),
                    )
                }
                Box(
                    Modifier
                        .size(76.dp)
                        .clip(RoundedCornerShape(22.dp))
                        .background(
                            Brush.verticalGradient(
                                listOf(palette.accent, palette.accent.copy(alpha = 0.55f)),
                            ),
                        ),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(icon, contentDescription = null, tint = palette.accentInk, modifier = Modifier.size(36.dp))
                }
            }
            Spacer(Modifier.height(18.dp))
            Text(title, fontSize = 24.sp, fontWeight = FontWeight.Bold, color = palette.text)
            Text(
                subtitle,
                fontSize = 12.sp,
                color = palette.text2,
                modifier = Modifier.padding(top = 8.dp),
            )
            Spacer(Modifier.height(18.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                chips.forEach { chip ->
                    Text(
                        chip,
                        fontSize = 10.sp,
                        color = palette.text3,
                        modifier = Modifier
                            .clip(RoundedCornerShape(8.dp))
                            .background(palette.surface2)
                            .border(1.dp, palette.line, RoundedCornerShape(8.dp))
                            .padding(horizontal = 12.dp, vertical = 6.dp),
                    )
                }
            }
            Spacer(Modifier.height(20.dp))
            Text(
                "入口先留着 · 功能随后就到",
                fontSize = 9.5.sp,
                color = palette.text3,
                letterSpacing = 1.sp,
            )
        }
    }
}

@Composable
private fun TvNotice(
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    title: String,
    body: String,
    actionLabel: String? = null,
    actionFocus: FocusRequester? = null,
    onAction: (() -> Unit)? = null,
) {
    val palette = LocalTvPalette.current
    Column(
        Modifier.fillMaxSize().padding(horizontal = 12.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        Icon(icon, contentDescription = null, tint = palette.accent, modifier = Modifier.size(38.dp))
        Text(
            title,
            fontSize = 17.sp,
            fontWeight = FontWeight.SemiBold,
            color = palette.text,
            modifier = Modifier.padding(top = 12.dp),
        )
        Text(
            body,
            fontSize = 13.sp,
            color = palette.text2,
            modifier = Modifier.padding(top = 6.dp),
        )
        if (actionLabel != null && onAction != null) {
            Spacer(Modifier.height(18.dp))
            TvActionButton(
                label = actionLabel,
                primary = true,
                focusRequester = actionFocus,
                onClick = onAction,
            )
        }
    }
}

private fun timecode(durationMs: Int): String {
    val seconds = (durationMs / 1000).coerceAtLeast(0)
    return "%d:%02d".format(seconds / 60, seconds % 60)
}

private tailrec fun Context.findActivity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.findActivity()
    else -> null
}

/// 点播全屏：把系统状态栏 / 导航栏收掉，退出播放再放回来。
private fun setSystemBarsHidden(window: android.view.Window?, hidden: Boolean) {
    if (window == null) return
    if (android.os.Build.VERSION.SDK_INT >= 30) {
        val controller = window.insetsController ?: return
        if (hidden) {
            controller.systemBarsBehavior =
                android.view.WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            controller.hide(android.view.WindowInsets.Type.systemBars())
        } else {
            controller.show(android.view.WindowInsets.Type.systemBars())
        }
    } else {
        @Suppress("DEPRECATION")
        window.decorView.systemUiVisibility = if (hidden) {
            android.view.View.SYSTEM_UI_FLAG_FULLSCREEN or
                android.view.View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or
                android.view.View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
        } else {
            android.view.View.SYSTEM_UI_FLAG_VISIBLE
        }
    }
}
