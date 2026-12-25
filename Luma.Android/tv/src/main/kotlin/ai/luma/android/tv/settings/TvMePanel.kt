package ai.luma.android.tv.settings

import ai.luma.android.tv.TvHostCard
import ai.luma.android.tv.TvHostLinkState
import ai.luma.android.tv.tvFocusFence
import ai.luma.android.tv.data.*
import ai.luma.android.tv.player.*
import ai.luma.android.tv.theme.*
import ai.luma.android.tv.live.TvSkillCodeInline
import android.content.Context
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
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
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.ui.focus.focusProperties
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.GraphicEq
import androidx.compose.material.icons.outlined.History
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.AutoAwesome
import androidx.compose.material.icons.outlined.LiveTv
import androidx.compose.material.icons.outlined.Movie
import androidx.compose.material.icons.outlined.Palette
import androidx.compose.material.icons.outlined.PhotoLibrary
import androidx.compose.material.icons.outlined.PowerSettingsNew
import androidx.compose.material.icons.outlined.Router
import androidx.compose.material.icons.outlined.SettingsRemote
import androidx.compose.material.icons.outlined.StarBorder
import androidx.compose.material.icons.outlined.Storage
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material.icons.outlined.VideoLibrary
import androidx.compose.material.icons.outlined.Visibility
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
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
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.nativeKeyCode
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.io.File
import coil.compose.AsyncImage
import ai.luma.android.core.HostSession
import ai.luma.android.core.TrailStore

internal enum class TvMePage(val title: String) {
    Home("我的"),
    History("观看记录"),
    Favorites("我的收藏"),
    Look("眼感"),
    View("观感"),
    Listen("听感"),
    Host("接入与源"),
    Keys("遥控器快捷键"),
    Startup("启动与提醒"),
    Storage("数据与缓存"),
    About("关于"),
}

/// 「我的」：首页五组横排卡片，点进去是同结构的第二页，返回回首页。
///
/// 与欢迎导览共用同一套「眼感 / 观感 / 听感 / 主机·智能与接入 / 入口」分组，
/// 引导里能设的，这里都能改；历史播放、主机状态这类不属于设置的内容不再塞进来。
@Composable
internal fun TvMePanel(
    palette: TvPalette,
    session: HostSession,
    paired: Boolean,
    /// 已连主机时首页顶部要显示的那组信息（主机名 / 素材 / 视频）。没连时是 null。
    hostInfo: ai.luma.android.core.HostInfo? = null,
    mode: TvMode,
    appearance: TvAppearance,
    onAppearance: (TvAppearance) -> Unit,
    accent: TvAccent,
    onAccent: (TvAccent) -> Unit,
    customAccent: String,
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
    epgHint: String,
    onClose: () -> Unit,
    onMode: (TvMode) -> Unit,
    onManualPair: () -> Unit,
    onReplayOnboarding: () -> Unit,
    /// 观看记录里点某一条：直播台就切过去续看，影视回到对应播放位置。
    onResumeTrail: (ai.luma.android.core.TrailEntry) -> Unit = {},
    /// 收藏里点一张海报：回在线影院打开详情。
    onOpenCinemaCard: (ai.luma.android.tv.cinema.CinemaCard) -> Unit = {},
    /// 靠右停靠：主壳把它当成布局的一部分（挤开内容），不是盖在内容上的浮层。
    docked: Boolean = false,
    /// 从「回看」播完退回来时，直接落回刚才那一页（不再回到首页）。
    startPage: TvMePage? = null,
    onStartConsumed: () -> Unit = {},
    /// 面板是否仍处于打开状态：焦点守卫只在打开时生效，关闭过程中不许再把焦点拉回来。
    active: Boolean = true,
) {
    val context = LocalContext.current
    val prefs = remember { TvPrefs(context) }
    val trailStore = remember { TrailStore(context) }
    val fs = LocalTvFontScale.current
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    val hostLink = remember { TvHostLinkState(context, session, scope) }
    var page by remember { mutableStateOf(startPage ?: TvMePage.Home) }
    // 从「回看」退回来：直接落到刚才那一页，并把它记成返回目标。
    LaunchedEffect(startPage) {
        if (startPage != null) {
            page = startPage
            onStartConsumed()
        }
    }
    // 首页的「接着看」要用真实封面，组合期就得拿到条目；读一份本地 JSON 只要几毫秒，
    // 和观看记录页一个做法。之后每次回首页再在后台刷一次，条数跟着变。
    // 「继续观看」只放还没看完的：整部播完的那一条留在「观看记录」里，不在这里挂着。
    var trails by remember {
        mutableStateOf(runCatching { trailStore.all().filterNot { it.isFinished } }.getOrDefault(emptyList()))
    }
    var favorites by remember {
        mutableStateOf(
            runCatching { ai.luma.android.tv.cinema.TvCinemaFavoriteStore(context).all() }.getOrDefault(emptyList()),
        )
    }
    LaunchedEffect(page) {
        if (page != TvMePage.Home) return@LaunchedEffect
        trails = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
            runCatching { trailStore.all().filterNot { it.isFinished } }.getOrDefault(emptyList())
        }
        favorites = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
            runCatching { ai.luma.android.tv.cinema.TvCinemaFavoriteStore(context).all() }.getOrDefault(emptyList())
        }
    }
    val pageFocus = remember { FocusRequester() }
    // 首页问候语按时段刷新：面板常开着时，跨过整点也能变。
    var clockTick by remember { mutableIntStateOf(0) }
    LaunchedEffect(Unit) {
        while (true) {
            kotlinx.coroutines.delay(30_000)
            clockTick += 1
        }
    }
    // 从二级页返回一级时，焦点要回到刚才点的那一项，而不是永远跳回第一张卡。
    var returnTo by remember { mutableStateOf<TvMePage?>(null) }
    val itemFocus = remember { TvMePage.entries.associateWith { FocusRequester() } }
    // 面板里是否已经收到过按键。面板根的 onPreviewKeyEvent 只有在焦点落在面板子树里才会响，
    // 所以「收到键」就等于「焦点已经在面板内」——焦点重试到这里就停，不去抢用户已经挪走的焦点。
    var keySeen by remember { mutableStateOf(false) }
    // 页面内容是否已经拿到焦点。以前只看 keySeen：用户不动遥控器时，重试循环会一直把焦点
    // 拉回第一项，表现就是「深浅 / 强调色 之间来回跳几十次」。只要页面里已经有焦点，立刻停手。
    var pageHasFocus by remember { mutableStateOf(false) }
    // 「接着看」四格各自的焦点：进首页默认落在第一张海报上，不落在上面四个空间上。
    val posterFocus = remember { List(4) { FocusRequester() } }
    val entries = TvMode.entries.filter { it != TvMode.Gallery || paired }
    val entryFocus = remember(entries.size) { List(entries.size) { FocusRequester() } }
    // 空间切换：从外面（正文 / 顶部）进入这一组时，光标先落在「当前所在的这间」，
    // 而不是永远最左边那一格；进了组之后左右移动不再纠正，否则会按不动。
    var spaceGroupFocused by remember { mutableStateOf(false) }
    LaunchedEffect(spaceGroupFocused) {
        if (!spaceGroupFocused) return@LaunchedEffect
        val activeIndex = entries.indexOf(mode)
        if (activeIndex >= 0) runCatching { entryFocus[activeIndex].requestFocus() }
    }

    DisposableEffect(Unit) {
        hostLink.onToast = { message ->
            Toast.makeText(context, message, Toast.LENGTH_SHORT).show()
        }
        onDispose { hostLink.stop() }
    }
    // 打开「我的」时不再立刻启动 mDNS：只有进「接入」页才扫主机，
    // 首页与眼感 / 听感这类设置页秒开，不和发现服务抢主线程。
    LaunchedEffect(page) {
        if (page == TvMePage.Host) {
            hostLink.start()
        } else {
            hostLink.stop()
        }
    }
    // 面板是滑入的覆盖层：组合与测量比普通页面晚一两帧，一次 requestFocus 常常落空。
    // Z9X 上首次组合还要等 JIT 编译（一两秒），360ms 会全部落空、焦点停在面板背板上。
    // 所以重试到真的有节点拿到焦点为止（最多约 2.4 秒），期间用户按了键就停手。
    LaunchedEffect(page) {
        // 换页时旧的按键状态一律作废，否则从二级页返回会误以为「已经有焦点」而一次都不重试。
        keySeen = false
        pageHasFocus = false
        val target = if (page == TvMePage.Home) {
            // 从二级页回来落回刚才那一项；否则落到「接着看」第一张，没记录才回落到眼感。
            returnTo?.let { itemFocus[it] }
                ?: if (trails.isNotEmpty() || favorites.isNotEmpty()) posterFocus[0] else itemFocus[TvMePage.Look]!!
        } else {
            pageFocus
        }
        repeat(48) {
            androidx.compose.runtime.withFrameNanos { }
            // 页面里已经有焦点（不管落在哪一项）就不再抢：否则焦点会被反复拉回首项。
            if (keySeen || pageHasFocus) return@LaunchedEffect
            runCatching { target.requestFocus() }
            kotlinx.coroutines.delay(50)
        }
    }

    // 二级页里焦点落在页面自己的 focusable 上，返回键有时到不了 BackHandler；
    // 在面板这一层直接截住返回，保证「二级页 → 首页 → 关面板」永远可退。
    BackHandler(enabled = true) {
        if (page == TvMePage.Home) onClose() else { returnTo = page; page = TvMePage.Home }
    }

    Row(
        if (docked) {
            // 停靠形态：没有遮罩、不压暗内容，右侧独占一栏，左边照常可看。
            Modifier.fillMaxHeight()
        } else {
            Modifier
                .fillMaxSize()
                .background(Color.Black.copy(alpha = 0.35f))
                // 遮罩只用触摸关闭，不做 clickable：clickable 会让这层全屏遮罩变成焦点目标，
                // 面板里按右键就会把焦点挪到这块看不见的遮罩上（选择框消失、按不回来）。
                .pointerInput(Unit) { detectTapGestures { onClose() } }
        },
        horizontalArrangement = Arrangement.End,
    ) {
        Column(
            Modifier
                .fillMaxHeight()
                .width(if (docked) 500.dp else 460.dp)
                // 焦点围栏：方向键在面板内部照常走，走到边界就停住，不往背景逃。
                // 面板贴右边停靠，最容易跑掉的是左键（会落到中间的顶栏 / 片单上）。
                .tvFocusFence(active)
                // 焦点锁在面板里：方向键走到最后一行也不会跑到背后的播放层上。
                .focusGroup()
                // 面板必须参与焦点树（围栏靠它判断「焦点还在不在面板里」），
                // 但它自己不能当落点：否则兜底时焦点会停在什么都没有的背板上，
                // 表现就是「左右按了以后找不到焦点，后面的卡片也选不中」。
                .focusProperties { canFocus = false }
                .focusable()
                .background(palette.bg)
                .then(
                    if (docked) {
                        Modifier.border(width = 1.dp, color = palette.line)
                    } else {
                        Modifier
                    },
                )
                .onPreviewKeyEvent { event ->
                    if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                    keySeen = true
                    // 菜单键按层级分配：首页再按一次 = 收起面板；二级页把 Menu 让给页面
                    // （观看记录 / 收藏用 Menu 删条、长按清空），避免面板根节点先把它吃掉。
                    when (event.key) {
                        Key.Menu -> {
                            if (page == TvMePage.Home) {
                                onClose()
                                true
                            } else {
                                false
                            }
                        }

                        Key.Back -> {
                            if (page == TvMePage.Home) onClose() else { returnTo = page; page = TvMePage.Home }
                            true
                        }

                        else -> false
                    }
                }
                // 方向键不在这里拦：面板里的行要靠默认焦点搜索上下走，拦了 Down 就动不了。
                // 覆盖层内部各页自己消费无效方向键；「我的」的焦点次序由 Compose 焦点搜索负责。
                .pointerInput(Unit) { detectTapGestures { } }
                .padding(horizontal = 22.dp, vertical = 20.dp),
        ) {
            if (page == TvMePage.Home) {
                // 首页：左边两行（问候 / 星期·时间），右边四个空间。空间是「我在哪儿」，
                // 所以放在页头，不占正文一行，也不会被当成下方内容的筛选 Tab。
                val now = remember(clockTick) { java.util.Calendar.getInstance() }
                // 连上主机时，在问候上面挂一行「主机名 · 素材 · 视频」：片库来自哪儿一眼就知道。
                // 没连主机（或是本机片库）时这一行不占位，页头保持原样。
                val hostLine = hostInfo?.let { info ->
                    String.format(
                        java.util.Locale.US,
                        "%s · 素材 %,d · 视频 %,d",
                        info.hostName,
                        info.assetCount,
                        info.videoCount,
                    )
                } ?: session.hostName?.takeIf { paired }?.plus(" · 已连接")
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Bottom) {
                    Column(Modifier.weight(1f)) {
                        if (hostLine != null) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Text("●", fontSize = (6 * fs).sp, color = palette.accent)
                                Spacer(Modifier.width(5.dp))
                                Text(
                                    hostLine,
                                    fontSize = (9.5 * fs).sp,
                                    color = palette.text2,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                            Spacer(Modifier.height(2.dp))
                        }
                        Text(
                            greetingOf(now),
                            fontSize = (23 * fs).sp,
                            fontWeight = FontWeight.Bold,
                            color = palette.text,
                            maxLines = 1,
                        )
                        Text(
                            String.format(
                                java.util.Locale.US,
                                "%s · %02d:%02d",
                                weekdayOf(now),
                                now.get(java.util.Calendar.HOUR_OF_DAY),
                                now.get(java.util.Calendar.MINUTE),
                            ),
                            fontSize = (11.5 * fs).sp,
                            color = palette.text3,
                            maxLines = 1,
                        )
                    }
                    Spacer(Modifier.width(12.dp))
                    // 空间切换固定钉在右上角：一行胶囊、四段并列，当前这间填强调色。
                    // 「‹ 切换空间 ›」是给遥控器的提示——这排能按，而且左右换。
                    Column(horizontalAlignment = Alignment.End) {
                        Text(
                            "‹ 切换空间 ›",
                            fontSize = (8.5 * fs).sp,
                            color = palette.text3,
                            maxLines = 1,
                        )
                        Spacer(Modifier.height(4.dp))
                        Row(
                            Modifier
                                .clip(RoundedCornerShape(12.dp))
                                .background(palette.surface)
                                .border(1.dp, palette.line, RoundedCornerShape(12.dp))
                                .onFocusChanged { spaceGroupFocused = it.hasFocus }
                                .padding(3.dp),
                            horizontalArrangement = Arrangement.spacedBy(3.dp),
                        ) {
                            entries.forEachIndexed { index, item ->
                                MeSpaceChip(
                                    palette = palette,
                                    mode = item,
                                    active = mode == item,
                                    modifier = Modifier,
                                    focus = entryFocus[index],
                                ) { onMode(item) }
                            }
                        }
                    }
                }
            } else {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        "←",
                        fontSize = 20.sp,
                        color = palette.text2,
                        modifier = Modifier
                            .clip(RoundedCornerShape(999.dp))
                            .meClickable { returnTo = page; page = TvMePage.Home }
                            .padding(horizontal = 10.dp, vertical = 4.dp),
                    )
                    Spacer(Modifier.width(6.dp))
                    Column(Modifier.weight(1f)) {
                        Text(
                            page.title,
                            fontSize = (20 * fs).sp,
                            fontWeight = FontWeight.Bold,
                            color = palette.text,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }
            Spacer(Modifier.height(16.dp))

            // 页面切换不做转场：这台机器一帧一百多毫秒，转场只会看起来更慢。
            // 外面包一层只为「页面里有没有焦点」这个信号：它让上面的重试循环一有落点就停。
            // 必须按 page 换一个 key：否则换页那一帧里，还没被移除的旧页面会把 hasFocus 报给同一个 Box，
            // 重试循环以为「已经有焦点」提前收手，旧页面一销毁焦点就掉到返回箭头上。
            androidx.compose.runtime.key(page) {
                Box(
                    Modifier
                        .fillMaxSize()
                        .onFocusChanged { if (it.hasFocus) pageHasFocus = true },
                ) {
            when (page) {
                    TvMePage.Home -> MeHome(
                        palette = palette,
                        mode = mode,
                        appearance = appearance,
                        soundMode = soundMode,
                        pictureMode = pictureMode,
                        trails = trails,
                        favoriteCount = favorites.size,
                        favoriteCover = favorites.firstOrNull()?.cover.orEmpty(),
                        itemFocus = itemFocus,
                        posterFocus = posterFocus,
                        onOpen = { returnTo = it; page = it },
                        onReplayOnboarding = onReplayOnboarding,
                        onResumeTrail = onResumeTrail,
                    )

                    TvMePage.History -> HistoryPage(
                        palette = palette,
                        focus = pageFocus,
                        onResume = onResumeTrail,
                    )

                    TvMePage.Favorites -> FavoritesPage(
                        palette = palette,
                        focus = pageFocus,
                        session = session,
                        onOpen = onOpenCinemaCard,
                    )

                    TvMePage.Look -> LookPage(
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
                        focus = pageFocus,
                    )

                    TvMePage.View -> ViewPage(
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
                        focus = pageFocus,
                    )

                    TvMePage.Listen -> ListenPage(
                        palette = palette,
                        prefs = prefs,
                        soundMode = soundMode,
                        onSoundMode = onSoundMode,
                        focus = pageFocus,
                    )

                    TvMePage.Host -> HostPage(
                        palette = palette,
                        prefs = prefs,
                        session = session,
                        hostLink = hostLink,
                        paired = paired,
                        focus = pageFocus,
                        onManualPair = onManualPair,
                    )

                    TvMePage.Keys -> KeysPage(palette = palette, focus = pageFocus)

                    TvMePage.Startup -> StartupPage(
                        palette = palette,
                        prefs = prefs,
                        rememberOnExit = rememberOnExit,
                        onRememberOnExit = onRememberOnExit,
                        focus = pageFocus,
                    )

                    TvMePage.Storage -> StoragePage(
                        palette = palette,
                        prefs = prefs,
                        epgHint = epgHint,
                        focus = pageFocus,
                    )

                    TvMePage.About -> AboutPage(
                        palette = palette,
                        focus = pageFocus,
                        paired = paired,
                        hostName = session.hostName,
                    )
            }
            }
            }
        }
    }
}

// ---------------------------------------------------------------- 问候

/// 公历固定节日。
private val SolarHolidays = mapOf(
    "01-01" to "新年好",
    "05-01" to "劳动节快乐",
    "10-01" to "国庆快乐",
)

/// 2026 / 2027 的农历大节：项目里没有农历库，先把这两年写死。
/// 表里没有的日子会自然回落到时段问候，不会出错；跨年补表即可。
private val LunarHolidays = mapOf(
    "2026-02-17" to "新春快乐", "2026-03-03" to "元宵快乐", "2026-06-19" to "端午安康",
    "2026-08-19" to "七夕快乐", "2026-09-25" to "中秋快乐", "2026-10-18" to "重阳安康",
    "2027-02-06" to "新春快乐", "2027-02-20" to "元宵快乐", "2027-06-09" to "端午安康",
    "2027-08-09" to "七夕快乐", "2027-09-15" to "中秋快乐", "2027-10-08" to "重阳安康",
)

/// 节日优先，其次按时段。
private fun greetingOf(now: java.util.Calendar): String {
    val month = now.get(java.util.Calendar.MONTH) + 1
    val day = now.get(java.util.Calendar.DAY_OF_MONTH)
    val md = String.format(java.util.Locale.US, "%02d-%02d", month, day)
    val iso = String.format(java.util.Locale.US, "%04d-%s", now.get(java.util.Calendar.YEAR), md)
    LunarHolidays[iso]?.let { return it }
    SolarHolidays[md]?.let { return it }
    return when (now.get(java.util.Calendar.HOUR_OF_DAY)) {
        in 5..8 -> "早上好"
        in 9..11 -> "上午好"
        in 12..13 -> "中午好"
        in 14..17 -> "下午好"
        in 18..22 -> "晚上好"
        else -> "夜深了"
    }
}

private fun weekdayOf(now: java.util.Calendar): String =
    when (now.get(java.util.Calendar.DAY_OF_WEEK)) {
        java.util.Calendar.SUNDAY -> "星期日"
        java.util.Calendar.MONDAY -> "星期一"
        java.util.Calendar.TUESDAY -> "星期二"
        java.util.Calendar.WEDNESDAY -> "星期三"
        java.util.Calendar.THURSDAY -> "星期四"
        java.util.Calendar.FRIDAY -> "星期五"
        else -> "星期六"
    }

// ---------------------------------------------------------------- 首页

@Composable
private fun MeHome(
    palette: TvPalette,
    mode: TvMode,
    appearance: TvAppearance,
    soundMode: TvSoundMode,
    pictureMode: TvPictureMode,
    trails: List<ai.luma.android.core.TrailEntry>,
    favoriteCount: Int,
    favoriteCover: String,
    itemFocus: Map<TvMePage, FocusRequester>,
    posterFocus: List<FocusRequester>,
    onOpen: (TvMePage) -> Unit,
    onReplayOnboarding: () -> Unit,
    onResumeTrail: (ai.luma.android.core.TrailEntry) -> Unit,
) {
    val fs = LocalTvFontScale.current
    // 视听三件：眼感 / 观感 / 听感。接入搬去下面单独一行，因为它管的是「外面接进来什么」。
    val settings = listOf(
        MeCard(TvMePage.Look, Icons.Outlined.Palette, appearance.label),
        MeCard(TvMePage.View, Icons.Outlined.Visibility, pictureMode.label),
        MeCard(TvMePage.Listen, Icons.Outlined.GraphicEq, soundMode.label),
    )
    // 这一段都是一次性配置，用行不用卡：行本身就把「里面有什么」写清楚了。
    // 说明文字一律不放：一屏十行，灰字只会把标题挤小。
    val rows = listOf(
        TvMePage.Host to Icons.Outlined.Router,
        TvMePage.Startup to Icons.Outlined.PowerSettingsNew,
        TvMePage.Storage to Icons.Outlined.Storage,
        TvMePage.Keys to Icons.Outlined.SettingsRemote,
        TvMePage.About to Icons.Outlined.Info,
    )

    // 首页在 720dp 高度 + 大字号下会超出一屏：用 LazyColumn，焦点走到下面的行时自己滚进来。
    LazyColumn(Modifier.fillMaxSize()) {
        item(key = "continue") {
            MeGroupHeader(
                palette = palette,
                title = "继续观看",
                hint = if (trails.isEmpty()) "还没有进度记录" else null,
            ) {
                if (trails.isNotEmpty()) {
                    Text(
                        "全部 ${trails.size} 条 ›",
                        fontSize = (10 * fs).sp,
                        color = palette.accent,
                        modifier = Modifier
                            .clip(RoundedCornerShape(6.dp))
                            .meClickable { onOpen(TvMePage.History) }
                            .padding(horizontal = 4.dp, vertical = 2.dp),
                    )
                }
            }
            Spacer(Modifier.height(7.dp))
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(9.dp)) {
                for (slot in 0 until 3) {
                    val entry = trails.getOrNull(slot)
                    if (entry == null) {
                        // 没记录时留一块淡底，行不会塌成一条缝。
                        Box(
                            Modifier
                                .weight(1f)
                                .aspectRatio(16f / 9f)
                                .clip(RoundedCornerShape(10.dp))
                                .background(palette.surface2),
                        )
                    } else {
                        MePosterTile(
                            palette = palette,
                            entry = entry,
                            modifier = Modifier.weight(1f),
                            focus = posterFocus.getOrNull(slot),
                        ) { onResumeTrail(entry) }
                    }
                }
                // 第四格是收藏：同一排、同一尺寸，用海报做底压暗，不再是一张白纸，跟旁边三张同族。
                MeFavoritesTile(
                    palette = palette,
                    count = favoriteCount,
                    cover = favoriteCover,
                    modifier = Modifier.weight(1f),
                    focus = posterFocus.getOrNull(3),
                ) { onOpen(TvMePage.Favorites) }
            }
            Spacer(Modifier.height(18.dp))
        }
        item(key = "settings") {
            MeGroupHeader(palette = palette, title = "视听偏好")
            Spacer(Modifier.height(7.dp))
            // 高度按「上一排继续观看」算出来：那排是 4 格 16:9，这里 3 格要同高，
            // 不能写死 dp——手一滑两排就错位。
            BoxWithConstraints(Modifier.fillMaxWidth()) {
                val tileHeight = (maxWidth - 9.dp * 3) / 4 * 9 / 16
                Row(
                    Modifier.fillMaxWidth().height(tileHeight),
                    horizontalArrangement = Arrangement.spacedBy(9.dp),
                ) {
                    settings.forEach { card ->
                        MeSettingTile(
                            palette = palette,
                            card = card,
                            modifier = Modifier.weight(1f).fillMaxHeight(),
                            focus = itemFocus[card.page],
                            onClick = { onOpen(card.page) },
                        )
                    }
                }
            }
            Spacer(Modifier.height(18.dp))
        }
        item(key = "divider") {
            Box(Modifier.fillMaxWidth().height(1.dp).background(palette.line))
            Spacer(Modifier.height(14.dp))
        }
        item(key = "rows") {
            rows.forEach { (page, icon) ->
                MeListRow(
                    palette = palette,
                    title = page.title,
                    icon = icon,
                    focus = itemFocus[page],
                ) { onOpen(page) }
                Spacer(Modifier.height(7.dp))
            }
            // 新手引导就排在「关于」下面，和上面每一行同款横条：点进去把眼感 / 观感 / 听感 /
            // 接入与入口重新串一遍，不会清空已有设置。
            MeListRow(
                palette = palette,
                title = "新手引导",
                icon = Icons.Outlined.AutoAwesome,
            ) { onReplayOnboarding() }
            Spacer(Modifier.height(10.dp))
        }
    }
}

/// 一个空间：微缩场景 + 名字，横着排进右上角的胶囊。
/// 当前这间整块填强调色（字反白），其余保持胶囊本底色；光标过来时描一圈亮边——
/// 「哪间是我现在待的」「还能换去哪」两件事一眼分开。
@Composable
private fun MeSpaceChip(
    palette: TvPalette,
    mode: TvMode,
    active: Boolean,
    modifier: Modifier,
    focus: FocusRequester?,
    onClick: () -> Unit,
) {
    val fs = LocalTvFontScale.current
    var focused by remember { mutableStateOf(false) }
    val shape = RoundedCornerShape(9.dp)
    Row(
        modifier
            .clip(shape)
            .background(
                when {
                    active -> palette.accent
                    focused -> palette.accentSoft
                    else -> Color.Transparent
                },
            )
            .border(
                width = if (focused) 2.dp else 1.dp,
                color = when {
                    // 当前这间本来就是强调色底，光标框用亮色才看得见。
                    focused && active -> palette.text
                    focused -> palette.accent
                    active -> palette.accent
                    else -> Color.Transparent
                },
                shape = shape,
            )
            .then(if (focus != null) Modifier.focusRequester(focus) else Modifier)
            .onFocusChanged { focused = it.isFocused }
            .meClickable(onClick = onClick)
            .padding(horizontal = 7.dp, vertical = 5.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        TvSpaceScene(
            mode = mode,
            palette = palette,
            active = active,
            modifier = Modifier.width(20.dp).height(15.dp),
        )
        Spacer(Modifier.width(5.dp))
        Text(
            mode.label,
            fontSize = (9.5 * fs).sp,
            fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
            color = when {
                active -> palette.bg
                focused -> palette.text
                else -> palette.text2
            },
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/// 四个空间的微缩场景，跟引导页里那四间房一脉相承：
/// 客厅里正在放直播的电视、影院海报墙、片库书架、墙上四张照片。
/// 未选中时只留灰块，选中时恢复本色 —— 一眼看出「我在这间屋里」。
@Composable
private fun TvSpaceScene(
    mode: TvMode,
    palette: TvPalette,
    active: Boolean,
    modifier: Modifier,
) {
    val shape = RoundedCornerShape(8.dp)
    Box(
        modifier
            .clip(shape)
            .background(palette.surface)
            .then(if (active) Modifier.border(1.5.dp, palette.accent, shape) else Modifier)
            .padding(4.dp),
    ) {
        Canvas(Modifier.fillMaxSize()) {
            val w = size.width
            val h = size.height
            val ink = palette.text3.copy(alpha = 0.45f)
            when (mode) {
                TvMode.Tv -> {
                    // 一块正在出画面的屏：左上台标、右上 LIVE 红点、底部字幕条。
                    if (active) {
                        drawRoundRect(
                            brush = Brush.verticalGradient(listOf(Color(0xFF2B5364), Color(0xFF0C1520))),
                            cornerRadius = CornerRadius(3f),
                        )
                    }
                    drawRoundRect(
                        color = if (active) Color.White.copy(alpha = 0.92f) else ink,
                        topLeft = Offset(w * 0.08f, h * 0.12f),
                        size = Size(w * 0.22f, h * 0.15f),
                        cornerRadius = CornerRadius(1.5f),
                    )
                    drawCircle(
                        color = if (active) Color(0xFFE0403C) else ink,
                        radius = h * 0.08f,
                        center = Offset(w * 0.90f, h * 0.20f),
                    )
                    drawRoundRect(
                        color = if (active) Color.White.copy(alpha = 0.74f) else ink,
                        topLeft = Offset(w * 0.08f, h * 0.78f),
                        size = Size(w * 0.84f, h * 0.12f),
                        cornerRadius = CornerRadius(1.5f),
                    )
                }

                TvMode.Cinema -> {
                    // 三张竖版海报。
                    val tints = listOf(0xFFC6CBD3, 0xFFB7BDC7, 0xFFAEB5BF)
                    val gap = w * 0.05f
                    val barW = (w - gap * 2f) / 3f
                    for (i in 0..2) {
                        drawRoundRect(
                            color = if (active) Color(tints[i]) else ink,
                            topLeft = Offset(i * (barW + gap), 0f),
                            size = Size(barW, h),
                            cornerRadius = CornerRadius(2f),
                        )
                    }
                }

                TvMode.Local -> {
                    // 一层书架，立着四本，底下一条横板。
                    val tints = listOf(0xFFA9B0BA, 0xFFB2B8C1, 0xFFBFC5CD, 0xFFAAB1BB)
                    val heights = listOf(0.48f, 0.58f, 0.38f, 0.50f)
                    for (i in 0..3) {
                        drawRoundRect(
                            color = if (active) Color(tints[i]) else ink,
                            topLeft = Offset(w * (0.09f + i * 0.19f), h * (1f - heights[i])),
                            size = Size(w * 0.09f, h * heights[i]),
                            cornerRadius = CornerRadius(1f),
                        )
                    }
                    drawRoundRect(
                        color = if (active) Color(0xFF9BA2AC) else ink,
                        topLeft = Offset(w * 0.05f, h * 0.93f),
                        size = Size(w * 0.90f, h * 0.08f),
                        cornerRadius = CornerRadius(1f),
                    )
                }

                TvMode.Gallery -> {
                    // 墙上四张照片。
                    val tints = listOf(0xFFC2C8D1, 0xFFB4BBC5, 0xFFCDD2D9, 0xFFB9C0C9)
                    val gapX = w * 0.06f
                    val gapY = h * 0.10f
                    val cw = (w - gapX) / 2f
                    val ch = (h - gapY) / 2f
                    for (row in 0..1) {
                        for (col in 0..1) {
                            drawRoundRect(
                                color = if (active) Color(tints[row * 2 + col]) else ink,
                                topLeft = Offset(col * (cw + gapX), row * (ch + gapY)),
                                size = Size(cw, ch),
                                cornerRadius = CornerRadius(2f),
                            )
                        }
                    }
                }
            }
        }
    }
}

/// 「接着看」卡片的类型胶囊：直播 / 回看 / 电视剧 / 综艺 / 电影。
/// 足迹里只有 kind（live / cinema），影视的类型只能靠「有没有多集」「集名带不带期」推：
/// 多集 → 电视剧，集名带「期」→ 综艺，单集 → 电影。
private fun trailBadge(entry: ai.luma.android.core.TrailEntry): String? = when (entry.kind) {
    "live" -> if (entry.isLive) "直播" else "回看"
    "cinema" -> when {
        entry.subtitle?.contains("期") == true -> "综艺"
        entry.episodes.size > 1 -> "电视剧"
        else -> "电影"
    }

    else -> null
}

/// 「接着看」一格：真实封面 + 底部进度条 + 剧集名。
@Composable
private fun MePosterTile(
    palette: TvPalette,
    entry: ai.luma.android.core.TrailEntry,
    modifier: Modifier,
    focus: FocusRequester?,
    onClick: () -> Unit,
) {
    val fs = LocalTvFontScale.current
    var focused by remember { mutableStateOf(false) }
    val shape = RoundedCornerShape(10.dp)
    val progress = if (!entry.isLive && entry.durationMs > 0) {
        (entry.positionMs.toFloat() / entry.durationMs).coerceIn(0f, 1f)
    } else {
        0f
    }
    Column(
        modifier
            .then(if (focus != null) Modifier.focusRequester(focus) else Modifier)
            // focusRequester / onFocusChanged 必须落在 meClickable 里那个 focusable 的**外层**，
            // 否则焦点目标由中间任何一个 focusable 抢走，这里永远等不到 isFocused=true，焦点圈也就不画。
            .onFocusChanged { focused = it.isFocused }
            .meClickable(onClick = onClick),
    ) {
        Box(
            Modifier
                .fillMaxWidth()
                .aspectRatio(16f / 9f)
                .clip(shape)
                .background(palette.surface2),
        ) {
            if (entry.kind != "live" && entry.coverURL.isNotBlank()) {
                AsyncImage(
                    model = entry.coverURL,
                    contentDescription = null,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize(),
                )
            } else {
                // 直播没有海报，没封面的影视也只有一块深色底。
                // 名字不再画进图里——底部那行小字就是名字，图里只留一个淡图标。
                Box(
                    Modifier
                        .fillMaxSize()
                        .background(Brush.verticalGradient(listOf(Color(0xFF3B4A5E), Color(0xFF1A2230)))),
                )
                Icon(
                    if (entry.kind == "live") Icons.Outlined.LiveTv else Icons.Outlined.Movie,
                    contentDescription = null,
                    tint = Color.White.copy(alpha = 0.22f),
                    modifier = Modifier.align(Alignment.Center).size(26.dp),
                )
            }
            // 左上角一枚类型胶囊：直播 / 回看 / 电视剧 / 综艺 / 电影。
            val badge = trailBadge(entry)
            if (badge != null) {
                Row(
                    Modifier
                        .align(Alignment.TopStart)
                        .padding(start = 6.dp, top = 6.dp)
                        .clip(RoundedCornerShape(4.dp))
                        .background(Color.Black.copy(alpha = 0.55f))
                        .padding(horizontal = 5.dp, vertical = 2.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    if (entry.kind == "live" && entry.isLive) {
                        Box(Modifier.size(4.dp).clip(CircleShape).background(Color(0xFFE0403C)))
                        Spacer(Modifier.width(4.dp))
                    }
                    Text(badge, fontSize = (7.5 * fs).sp, color = Color.White)
                }
            }
            if (progress > 0f) {
                Box(
                    Modifier
                        .align(Alignment.BottomStart)
                        .padding(horizontal = 6.dp)
                        .padding(bottom = 5.dp)
                        .fillMaxWidth()
                        .height(2.5.dp)
                        .clip(RoundedCornerShape(2.dp))
                        .background(Color.White.copy(alpha = 0.32f)),
                ) {
                    Box(
                        Modifier
                            .fillMaxWidth(progress)
                            .fillMaxHeight()
                            .background(Color.White),
                    )
                }
            }
            // 焦点圈画在最上层：封面会把 Box 自己的 border 盖住。
            // 只画双层框，海报本身不缩放、不位移。
            Box(Modifier.matchParentSize().meFocusFrame(focused, palette, shape))
        }
        Spacer(Modifier.height(6.dp))
        Text(
            listOfNotNull(entry.title, entry.subtitle?.takeIf { it.isNotBlank() }).joinToString(" · "),
            fontSize = (9.5 * fs).sp,
            fontWeight = if (focused) FontWeight.SemiBold else FontWeight.Normal,
            color = if (focused) palette.text else palette.text2,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/// 收藏那一格：同一排的第四张，用第一张收藏的海报做底，压暗后盖一颗星和数量。
@Composable
private fun MeFavoritesTile(
    palette: TvPalette,
    count: Int,
    cover: String,
    modifier: Modifier,
    focus: FocusRequester?,
    onClick: () -> Unit,
) {
    val fs = LocalTvFontScale.current
    var focused by remember { mutableStateOf(false) }
    val shape = RoundedCornerShape(10.dp)
    Column(
        modifier
            .then(if (focus != null) Modifier.focusRequester(focus) else Modifier)
            .onFocusChanged { focused = it.isFocused }
            .meClickable(onClick = onClick),
    ) {
        Box(
            Modifier
                .fillMaxWidth()
                .aspectRatio(16f / 9f)
                .clip(shape)
                .background(palette.accent.copy(alpha = 0.12f)),
            contentAlignment = Alignment.Center,
        ) {
            if (cover.isNotBlank()) {
                AsyncImage(
                    model = cover,
                    contentDescription = null,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize(),
                )
                Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.52f)))
            }
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Icon(
                    Icons.Outlined.StarBorder,
                    contentDescription = null,
                    tint = if (cover.isNotBlank()) Color.White else palette.accent,
                    modifier = Modifier.size(13.dp),
                )
                Spacer(Modifier.height(3.dp))
                Text(
                    if (count == 0) "还没有" else "$count 部",
                    fontSize = (12 * fs).sp,
                    fontWeight = FontWeight.Bold,
                    color = if (cover.isNotBlank()) Color.White else palette.accent,
                    maxLines = 1,
                )
            }
            if (focused) {
                Box(Modifier.matchParentSize().meFocusFrame(true, palette, shape))
            }
        }
        Spacer(Modifier.height(6.dp))
        Text(
            "我的收藏",
            fontSize = (9.5 * fs).sp,
            fontWeight = if (focused) FontWeight.SemiBold else FontWeight.Normal,
            color = if (focused) palette.text else palette.text2,
            maxLines = 1,
        )
    }
}

/// 三张设置卡：一行三张，和上面「继续观看」同高。
/// 高度压扁后竖排会把文字挤成一团，所以改成横排：左边图标，中间「眼感 / 跟随日出日落」，
/// 右边一个小箭头——和下面那些列表行是同一套阅读顺序。
@Composable
private fun MeSettingTile(
    palette: TvPalette,
    card: MeCard,
    modifier: Modifier,
    focus: FocusRequester?,
    onClick: () -> Unit,
) {
    val fs = LocalTvFontScale.current
    var focused by remember { mutableStateOf(false) }
    Row(
        modifier
            .clip(RoundedCornerShape(14.dp))
            .background(if (focused) palette.accentSoft else palette.surface)
            .border(1.dp, if (focused) Color.Transparent else palette.line, RoundedCornerShape(14.dp))
            .meFocusFrame(focused, palette, RoundedCornerShape(14.dp))
            .then(if (focus != null) Modifier.focusRequester(focus) else Modifier)
            .onFocusChanged { focused = it.isFocused }
            .meClickable(onClick = onClick)
            .padding(horizontal = 11.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            Modifier
                .size(26.dp)
                .clip(CircleShape)
                .background(if (focused) palette.accent else palette.accentSoft),
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                card.icon,
                contentDescription = null,
                tint = if (focused) palette.accentInk else palette.accent,
                modifier = Modifier.size(15.dp),
            )
        }
        Spacer(Modifier.width(9.dp))
        Column(Modifier.weight(1f)) {
            Text(
                card.page.title,
                fontSize = (12 * fs).sp,
                fontWeight = FontWeight.Bold,
                color = palette.text,
                maxLines = 1,
            )
            Text(
                card.detail,
                fontSize = (8.5 * fs).sp,
                color = palette.text3,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        Spacer(Modifier.width(4.dp))
        Text(
            "›",
            fontSize = (13 * fs).sp,
            fontWeight = FontWeight.SemiBold,
            color = if (focused) palette.accent else palette.text3,
        )
    }
}

private data class MeCard(
    val page: TvMePage,
    val icon: ImageVector,
    val detail: String,
)

@Composable
private fun MeListRow(
    palette: TvPalette,
    title: String,
    icon: ImageVector,
    focus: FocusRequester? = null,
    onClick: () -> Unit,
) {
    val fs = LocalTvFontScale.current
    var focused by remember { mutableStateOf(false) }
    Row(
        Modifier
            .fillMaxWidth()
            .then(if (focus != null) Modifier.focusRequester(focus) else Modifier)
            .clip(RoundedCornerShape(12.dp))
            .background(if (focused) palette.accentSoft else palette.surface)
            .border(1.dp, if (focused) Color.Transparent else palette.line, RoundedCornerShape(12.dp))
            .meFocusFrame(focused, palette, RoundedCornerShape(12.dp))
            .onFocusChanged { focused = it.isFocused }
            .meClickable(onClick = onClick)
            .padding(horizontal = 13.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, contentDescription = null, tint = palette.accent, modifier = Modifier.size(19.dp))
        Spacer(Modifier.width(12.dp))
        // 只留标题 + 右侧箭头：说明文字放进来会把标题挤小，一屏十行看着也乱。
        Text(
            title,
            fontSize = (12.5 * fs).sp,
            fontWeight = FontWeight.SemiBold,
            color = palette.text,
            maxLines = 1,
            modifier = Modifier.weight(1f),
        )
        Spacer(Modifier.width(6.dp))
        Text("›", fontSize = 16.sp, color = if (focused) palette.accent else palette.text3)
    }
}

// ---------------------------------------------------------------- 启动与退出

@Composable
private fun StartupPage(
    palette: TvPalette,
    prefs: TvPrefs,
    rememberOnExit: Boolean,
    onRememberOnExit: (Boolean) -> Unit,
    focus: FocusRequester,
) {
    val fs = LocalTvFontScale.current
    var autoStart by remember { mutableStateOf(prefs.autoStart) }
    var launchToTv by remember { mutableStateOf(prefs.launchToTv) }

    MePageScroll(focus) {
        MeSection(palette, "开机与退出", "一开机就落回上次看到的地方；退出时记住这一台") {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                MeToggle(palette, "开机自启动", "", autoStart, Modifier.weight(1f), compact = true) {
                    autoStart = it
                    prefs.autoStart = it
                }
                MeToggle(palette, "直接进电视", "", launchToTv, Modifier.weight(1f), compact = true) {
                    launchToTv = it
                    prefs.launchToTv = it
                }
                MeToggle(palette, "记住上次的位置", "", rememberOnExit, Modifier.weight(1f), compact = true) {
                    onRememberOnExit(it)
                }
            }
            Spacer(Modifier.height(8.dp))
            Text(
                "开机自启动＝开机后自动进入拾光 · 直接进电视＝落到上次那个台 · 记住位置＝下次回到这一台 / 这一栏",
                fontSize = 8.sp,
                color = palette.text3,
                lineHeight = 11.sp,
            )
        }
        MeSection(palette, "上次停在哪", "关掉「记住上次的位置」之后就固定从第一台开始") {
            Text(
                prefs.lastChannelName.ifBlank { "还没有记录 · 看过一次直播就会有" },
                fontSize = (13 * fs).sp,
                fontWeight = FontWeight.SemiBold,
                color = palette.text,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Spacer(Modifier.height(5.dp))
            Text(
                "换台之后这里会跟着变；源换了、台名对不上时会自动回到第一台。",
                fontSize = 8.sp,
                color = palette.text3,
                lineHeight = 11.sp,
            )
        }
        MeSection(palette, "预约提醒", "到点的预约只在拾光运行时提醒") {
            Text(
                "到点的预约会提前半分钟弹一条横幅，OK 切过去、返回先不理。\n" +
                    "应用被彻底关掉时不提醒——电视上的后台唤醒需要常驻服务，还没做。",
                fontSize = (9 * fs).sp,
                color = palette.text3,
                lineHeight = (13 * fs).sp,
            )
        }
    }
}

// ---------------------------------------------------------------- 数据与缓存

@Composable
private fun StoragePage(
    palette: TvPalette,
    prefs: TvPrefs,
    epgHint: String,
    focus: FocusRequester,
) {
    val context = LocalContext.current
    val fs = LocalTvFontScale.current
    var autoRemove by remember { mutableStateOf(prefs.autoRemoveDeadChannels) }
    var localCache by remember { mutableStateOf(prefs.channelCacheEnabled || prefs.cinemaCacheEnabled) }
    var channelHours by remember { mutableIntStateOf(prefs.channelRefreshHours) }
    var epgHours by remember { mutableIntStateOf(prefs.epgRefreshHours) }
    // 图片缓存：总预算按 GB 选，默认 4GB；Coil 启动时按这个值建磁盘缓存。
    var imageGb by remember { mutableIntStateOf((prefs.imageCacheMb / 1024).coerceIn(1, 8)) }
    var nasEnabled by remember { mutableStateOf(prefs.imageNasEnabled) }
    val nasSources = remember { ai.luma.android.tv.cinema.TvNasArchive.sources(context) }
    var nasSourceId by remember { mutableStateOf(prefs.imageNasSourceId) }
    val health = remember { TvChannelHealth(context) }
    val lineMemory = remember { TvLineMemory(context) }
    val cinemaCache = remember { ai.luma.android.tv.cinema.TvCinemaCacheStore(context) }
    val favorites = remember { ai.luma.android.tv.cinema.TvCinemaFavoriteStore(context) }
    val progressStore = remember { ai.luma.android.tv.cinema.TvCinemaProgressStore(context) }
    val catchUpProgress = remember { TvCatchUpProgress(context) }
    val catchUpMemory = remember { TvCatchUpMemory(context) }
    val bookings = remember { TvBookingStore(context) }
    val recorder = remember { TvRecorder(context) }
    // 一次把体积全读出来：每行各读一遍文件系统，在这台盒子上能看出卡顿。
    var tick by remember { mutableIntStateOf(0) }
    val stats = remember(tick) { readStorage(context) }
    val nasCount = remember(tick) { ai.luma.android.tv.cinema.TvNasArchive.count(context) }
    val nasBytes = remember(tick) { ai.luma.android.tv.cinema.TvNasArchive.bytes(context) }
    fun refresh() { tick += 1 }

    /// 清掉所有「可以再拉回来」的东西：清单、节目单、台标封面、片单、日志。
    fun clearAllCaches() {
        val freed = stats.cleanable
        TvChannelCache.clear(context)
        TvEpgCache.clear(context)
        TvLogoStore.clear(context)
        runCatching { coil.Coil.imageLoader(context).memoryCache?.clear() }
        runCatching { coil.Coil.imageLoader(context).diskCache?.clear() }
        ai.luma.android.tv.cinema.TvImageStore.clear(context)
        ai.luma.android.tv.cinema.TvChartImage.clear(context)
        // 老版本目录：升级后首次清理顺手删掉。
        dirClear(File(context.cacheDir, "image_cache"))
        dirClear(File(context.cacheDir, "chart-covers"))
        cinemaCache.clear()
        ai.luma.android.tv.TvCinemaMemory.clear()
        TvDiag.clear(context)
        refresh()
        Toast.makeText(context, "已清理 ${formatBytes(freed)} 缓存", Toast.LENGTH_SHORT).show()
    }

    MePageScroll(focus) {
        StorageOverview(palette = palette, stats = stats, onClearAll = { clearAllCaches() })
        MeSection(palette, "自动刷新", "源更新快就调短，流量紧张就调长；都是本机行为") {
            MeToggleInline(
                palette,
                "本地缓存",
                "频道清单与影院片单落一份在机器上，冷启动先铺再刷新",
                localCache,
            ) {
                localCache = it
                prefs.channelCacheEnabled = it
                prefs.cinemaCacheEnabled = it
            }
            Spacer(Modifier.height(8.dp))
            // 两组有效期并排：单位写进标题，胶囊只留数字，一屏多装一行。
            // 整行 focusGroup：焦点进来后只在这两组档位之间移动，不会先跳到旁边的开关。
            Row(
                Modifier.fillMaxWidth().focusGroup(),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                MeHourMini(
                    palette = palette,
                    title = "频道清单 · 小时",
                    value = channelHours,
                    options = listOf(1, 3, 6, 12, 24),
                    modifier = Modifier.weight(1f),
                ) {
                    channelHours = it
                    prefs.channelRefreshHours = it
                }
                MeHourMini(
                    palette = palette,
                    title = "节目单 · 小时",
                    value = epgHours,
                    options = listOf(1, 3, 6, 12, 24),
                    modifier = Modifier.weight(1f),
                ) {
                    epgHours = it
                    prefs.epgRefreshHours = it
                }
            }
            Spacer(Modifier.height(5.dp))
            Text(
                "超过这个时间就重新拉 M3U / 订阅；节目单台多的时候别调太短",
                fontSize = (8 * fs).sp,
                color = palette.text3,
                lineHeight = (11 * fs).sp,
            )
            if (epgHint.isNotBlank()) {
                Spacer(Modifier.height(4.dp))
                Text(epgHint, fontSize = (8 * fs).sp, color = palette.text3, lineHeight = (11 * fs).sp)
            }
        }
        MeSection(palette, "图片缓存", "海报 / 剧照 / 人物头像 / 分集图；改大小下次启动生效") {
            val nasDetail = when {
                nasSources.isEmpty() -> "NAS 冷归档：先在「本地影院 → 接入」里添加 NAS / SMB"
                nasEnabled -> "已归档 $nasCount 张 · ${formatBytes(nasBytes)}；本机淘汰后从 NAS 读回"
                else -> "NAS 冷归档：把加载过的图同步到 NAS，本机只留热图"
            }
            Row(
                Modifier.fillMaxWidth().height(IntrinsicSize.Min).focusGroup(),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                MeHourMini(
                    palette = palette,
                    title = "本机图片缓存 · GB",
                    value = imageGb,
                    options = listOf(1, 2, 4, 8),
                    modifier = Modifier.weight(1f).fillMaxHeight(),
                ) {
                    imageGb = it
                    prefs.imageCacheMb = it * 1024
                    Toast.makeText(context, "已设为 ${it}GB · 重启 App 后生效", Toast.LENGTH_SHORT).show()
                }
                MeToggleInline(
                    palette,
                    "NAS 冷归档",
                    "",
                    nasEnabled && nasSources.isNotEmpty(),
                    Modifier.weight(1f).fillMaxHeight(),
                ) {
                    if (nasSources.isEmpty()) {
                        Toast.makeText(context, "还没有可用的 NAS：先去「本地影院 → 接入」添加", Toast.LENGTH_LONG).show()
                    } else {
                        nasEnabled = it
                        prefs.imageNasEnabled = it
                        if (it && prefs.imageNasSourceId.isBlank()) {
                            nasSourceId = nasSources.firstOrNull()?.id.orEmpty()
                            prefs.imageNasSourceId = nasSourceId
                        }
                    }
                }
            }
            Spacer(Modifier.height(5.dp))
            Text(
                "当前 ${formatBytes(ai.luma.android.tv.cinema.TvImageStore.maxBytes(context))} · " +
                    "豆瓣图占 1/4 · 改完重启 App 生效",
                fontSize = (8 * fs).sp,
                color = palette.text3,
                lineHeight = (11 * fs).sp,
            )
            Spacer(Modifier.height(4.dp))
            Text(nasDetail, fontSize = (8 * fs).sp, color = palette.text3, lineHeight = (11 * fs).sp)
            if (nasSources.isNotEmpty()) {
                Spacer(Modifier.height(10.dp))
                val selectedIndex = nasSources.indexOfFirst { it.id == nasSourceId }.takeIf { it >= 0 } ?: 0
                MeOptionRow(
                    palette = palette,
                    title = "归档到",
                    detail = "共享根目录 / Luma/Images；NAS 离线时自动回退公网",
                    labels = nasSources.map { it.name.take(14) },
                    selected = selectedIndex,
                ) { index ->
                    nasSourceId = nasSources[index].id
                    prefs.imageNasSourceId = nasSourceId
                }
            }
        }
        MeSection(palette, "缓存明细", "行末按「清理」只清那一类；这些都能再从源里拉回来") {
            StorageRow(
                palette = palette,
                title = "频道清单",
                detail = if (stats.channels <= 0L) "还没写过" else "上次写入 ${clockOf(stats.channelsAt)}",
                bytes = stats.channels,
                total = stats.cleanable,
                color = palette.accent,
            ) {
                TvChannelCache.clear(context)
                refresh()
                Toast.makeText(context, "已清理频道清单缓存", Toast.LENGTH_SHORT).show()
            }
            Spacer(Modifier.height(7.dp))
            StorageRow(
                palette = palette,
                title = "节目单",
                detail = if (stats.epgFeeds <= 0) "还没拉过" else "${stats.epgFeeds} 个源 · 上次 ${clockOf(stats.epgAt)}",
                bytes = stats.epgBytes,
                total = stats.cleanable,
                color = palette.accent,
            ) {
                TvEpgCache.clear(context)
                refresh()
                Toast.makeText(context, "已清理节目单缓存", Toast.LENGTH_SHORT).show()
            }
            Spacer(Modifier.height(7.dp))
            StorageRow(
                palette = palette,
                title = "台标与封面",
                detail = "${stats.logoCount} 张台标 · 海报 / 剧照 / 人物头像 / 分集图",
                bytes = stats.logos + stats.images,
                total = stats.cleanable,
                color = palette.accent,
            ) {
                TvLogoStore.clear(context)
                runCatching { coil.Coil.imageLoader(context).memoryCache?.clear() }
                runCatching { coil.Coil.imageLoader(context).diskCache?.clear() }
                ai.luma.android.tv.cinema.TvImageStore.clear(context)
                ai.luma.android.tv.cinema.TvChartImage.clear(context)
                dirClear(File(context.cacheDir, "image_cache"))
                dirClear(File(context.cacheDir, "chart-covers"))
                refresh()
                Toast.makeText(context, "已清理台标与封面缓存", Toast.LENGTH_SHORT).show()
            }
            Spacer(Modifier.height(7.dp))
            StorageRow(
                palette = palette,
                title = "影院片单",
                detail = if (stats.cinemaCount <= 0) "已空" else "${stats.cinemaCount} 份栏目数据",
                bytes = stats.cinema,
                total = stats.cleanable,
                color = palette.accent,
            ) {
                cinemaCache.clear()
                ai.luma.android.tv.TvCinemaMemory.clear()
                refresh()
                Toast.makeText(context, "已清理影院片单缓存", Toast.LENGTH_SHORT).show()
            }
            Spacer(Modifier.height(7.dp))
            StorageRow(
                palette = palette,
                title = "诊断日志",
                detail = "起播 / 卡顿 / 换线现场，清掉不影响播放",
                bytes = stats.logs,
                total = stats.cleanable,
                color = palette.accent,
            ) {
                TvDiag.clear(context)
                refresh()
                Toast.makeText(context, "已清空诊断日志", Toast.LENGTH_SHORT).show()
            }
        }
        MeSection(palette, "本机记忆", "这些是你的记录，行末「清空」之后找不回来") {
            StorageRow(
                palette = palette,
                title = "观看记录",
                detail = if (stats.trailCount <= 0) "还没有" else "${stats.trailCount} 条",
                bytes = stats.trail,
                total = stats.memories,
                color = palette.accent.copy(alpha = 0.6f),
                action = "清空",
            ) {
                runCatching { TrailStore(context).clear() }
                TvWatchNextSync.request(context)
                refresh()
                Toast.makeText(context, "已清空观看记录", Toast.LENGTH_SHORT).show()
            }
            Spacer(Modifier.height(7.dp))
            StorageRow(
                palette = palette,
                title = "影院收藏与续看",
                detail = "${stats.favoriteCount} 部收藏 · ${stats.progressCount} 部在追",
                bytes = stats.favorites + stats.progress,
                total = stats.memories,
                color = palette.accent.copy(alpha = 0.6f),
                action = "清空",
            ) {
                favorites.clear()
                progressStore.clear()
                refresh()
                Toast.makeText(context, "已清空影院收藏与续看进度", Toast.LENGTH_SHORT).show()
            }
            Spacer(Modifier.height(7.dp))
            StorageRow(
                palette = palette,
                title = "直播记忆",
                detail = "${stats.lineCount} 条线路测速 · ${stats.catchUpCount} 档续看 · ${stats.bookingCount} 场预约",
                bytes = stats.lines + stats.catchUp + stats.bookings,
                total = stats.memories,
                color = palette.accent.copy(alpha = 0.6f),
                action = "清空",
            ) {
                lineMemory.clear()
                catchUpProgress.clearAll()
                catchUpMemory.clear()
                bookings.clear()
                refresh()
                Toast.makeText(context, "已清空直播记忆", Toast.LENGTH_SHORT).show()
            }
        }
        MeSection(palette, "失效频道", "连续起播失败的死台不再占列表") {
            MeToggle(palette, "自动移除失效频道", "同一频道连续失败 3 次后移出列表", autoRemove) {
                autoRemove = it
                prefs.autoRemoveDeadChannels = it
                refresh()
            }
            Spacer(Modifier.height(8.dp))
            MeWideAction(
                palette,
                if (stats.hidden == 0) "没有失效频道" else "恢复全部失效频道（${stats.hidden}）",
                Modifier.fillMaxWidth(),
            ) {
                if (stats.hidden == 0) {
                    Toast.makeText(context, "当前没有被移除的频道", Toast.LENGTH_SHORT).show()
                } else {
                    val count = stats.hidden
                    health.restore()
                    refresh()
                    Toast.makeText(context, "已恢复 $count 个频道", Toast.LENGTH_SHORT).show()
                }
            }
            Spacer(Modifier.height(6.dp))
            Text("移除只影响列表；换一份源或恢复后还能再试。", fontSize = 8.sp, color = palette.text3)
        }
        MeSection(palette, "录制", "播放时按录制键开始 / 停止，文件落在本机 Records 目录") {
            MeWideAction(
                palette,
                if (stats.recordCount == 0) {
                    "还没有录制文件"
                } else {
                    "已有 ${stats.recordCount} 段 · ${formatBytes(stats.records)}"
                },
                Modifier.fillMaxWidth(),
            ) {
                Toast.makeText(
                    context,
                    if (stats.recordCount == 0) {
                        "播放时按录制键就能开始录，文件在 ${recorder.directory.absolutePath}"
                    } else {
                        "录制目录：${recorder.directory.absolutePath}"
                    },
                    Toast.LENGTH_LONG,
                ).show()
            }
            Spacer(Modifier.height(6.dp))
            Text(
                "HLS 源会录成分片目录（index.m3u8 + 分片），连续流是原始码流（.ts / .flv），都能直接用本地影院或电脑播放。",
                fontSize = 8.sp,
                color = palette.text3,
            )
        }
    }
}

// ---------------------------------------------------------------- 听感

@Composable
private fun HostPage(
    palette: TvPalette,
    prefs: TvPrefs,
    session: HostSession,
    hostLink: TvHostLinkState,
    paired: Boolean,
    focus: FocusRequester,
    onManualPair: () -> Unit,
) {
    val context = LocalContext.current
    val scanFocus = remember { FocusRequester() }
    val deleteFocus = remember { FocusRequester() }
    val manualFocus = remember { FocusRequester() }
    val skillFocus = remember { FocusRequester() }
    var deleteArmed by remember { mutableStateOf(false) }
    var aiEnabled by remember { mutableStateOf(prefs.aiEnabled) }

    LaunchedEffect(deleteArmed) {
        if (!deleteArmed) return@LaunchedEffect
        kotlinx.coroutines.delay(3_000)
        deleteArmed = false
    }

    MePageScroll(focus) {
        TvHostCard(palette = palette, state = hostLink, modifier = Modifier.fillMaxWidth())
        Spacer(Modifier.height(10.dp))
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            MeWideAction(
                palette,
                if (hostLink.isLinked) "重新探测" else "重新扫描",
                Modifier.weight(1f),
            ) {
                hostLink.retry()
                Toast.makeText(context, "正在重新扫描局域网", Toast.LENGTH_SHORT).show()
            }
            MeWideAction(
                palette,
                when {
                    !hostLink.isLinked -> "手动填地址"
                    deleteArmed -> "再按一次删除"
                    else -> "删除主机"
                },
                Modifier.weight(1f),
            ) {
                if (!hostLink.isLinked) {
                    onManualPair()
                } else if (deleteArmed) {
                    hostLink.unpair()
                    deleteArmed = false
                    Toast.makeText(context, "已删除这台主机", Toast.LENGTH_SHORT).show()
                } else {
                    deleteArmed = true
                    Toast.makeText(context, "再按一次删除这台主机", Toast.LENGTH_SHORT).show()
                }
            }
        }
        Spacer(Modifier.height(6.dp))
        Text(
            when {
                deleteArmed -> "删除后要重新配对才能看图库；电视、影院与本地片库不受影响"
                paired -> "重试只重新探测，不会断开已连接的主机"
                else -> "同一 Wi-Fi 下自动发现；扫不到可以手动填地址"
            },
            fontSize = 9.sp,
            color = if (deleteArmed) palette.danger else palette.text3,
        )
        Spacer(Modifier.height(12.dp))
        // 搜刮源提前，并且就地改：以前要再点进二级页，现在所有字段都在这一页。
        MeScrapeSection(palette = palette, prefs = prefs)
        MeSection(palette, "技能码", "填满 5 位自动校验并导入，不弹窗") {
            TvSkillCodeInline(
                session = session,
                palette = palette,
                compact = true,
                triggerRequester = skillFocus,
            )
        }
        MeSection(palette, "AI 助手", "按语音键直接说频道名、片名或「今晚看什么」") {
            MeToggle(
                palette,
                "启用 AI 助手",
                if (aiEnabled) "语音键连主机问答；关掉之后只做本机搜索" else "已关闭：语音键只做本机搜索",
                aiEnabled,
            ) {
                aiEnabled = it
                prefs.aiEnabled = it
            }
        }
        if (hostLink.isLinked) {
            MeWideAction(palette, "手动填地址 · 换一台主机", Modifier.fillMaxWidth(), onClick = onManualPair)
        }
    }
}

// ---------------------------------------------------------------- 我的收藏 · 在线影院

/// 我的收藏：真海报一屏铺开，OK 回影院打开详情，菜单键移出收藏。
/// 数据就一份本地 JSON，读盘在本机几毫秒，不额外起协程。
@Composable
private fun FavoritesPage(
    palette: TvPalette,
    focus: FocusRequester,
    session: HostSession,
    onOpen: (ai.luma.android.tv.cinema.CinemaCard) -> Unit,
) {
    val context = LocalContext.current
    val fs = LocalTvFontScale.current
    val store = remember { ai.luma.android.tv.cinema.TvCinemaFavoriteStore(context) }
    val repo = remember(session) { ai.luma.android.tv.cinema.TvCinemaRepository(context, session) }
    var items by remember { mutableStateOf(store.all()) }
    // 光标停到某一条时才回查影院源：有源显示「可播」，没有标「仅资料」。
    var probed by remember { mutableStateOf<Map<String, Boolean>>(emptyMap()) }
    var cursor by remember { mutableIntStateOf(0) }
    var confirmClear by remember { mutableStateOf(false) }
    val columns = 3
    val rows = (items.size + columns - 1) / columns
    val listState = rememberLazyListState()

    LaunchedEffect(cursor, items) {
        val item = items.getOrNull(cursor) ?: return@LaunchedEffect
        // 键带上 sourceId：各站 maccms 的数字 id 大量重复，光用 itemId 会把结果串到别的片。
        val probeKey = "${item.sourceId}|${item.itemId}"
        if (probed.containsKey(probeKey)) return@LaunchedEffect
        // 从可播卡片存进来的收藏本来就有源，只有「资料 / 预约」条目需要回查。
        if (item.sourceId != "meta" && item.sourceId != "wish") return@LaunchedEffect
        val found = runCatching {
            repo.findCard(
                item.title,
                ai.luma.android.tv.cinema.CinemaKind.Unknown,
                background = true,
            )
        }.getOrNull() != null
        probed = probed + (probeKey to found)
    }

    fun remove(index: Int) {
        val item = items.getOrNull(index) ?: return
        store.toggle(item)
        items = store.all()
        cursor = cursor.coerceIn(0, items.lastIndex.coerceAtLeast(0))
    }

    val menuHold = rememberMenuHold(
        enabled = items.isNotEmpty() && !confirmClear,
        onShort = { remove(cursor) },
        onLong = { confirmClear = true },
    )

    LaunchedEffect(cursor) {
        runCatching { listState.animateScrollToItem(cursor / columns) }
    }

    Column(
        Modifier
            .fillMaxSize()
            .focusRequester(focus)
            .focusable()
            .onPreviewKeyEvent { event ->
                if (confirmClear) {
                    if (event.type == KeyEventType.KeyDown) {
                        when (event.key) {
                            Key.Back, Key.Menu -> confirmClear = false
                            Key.DirectionCenter, Key.Enter -> {
                                store.clear()
                                items = store.all()
                                cursor = 0
                                confirmClear = false
                            }
                            else -> Unit
                        }
                    }
                    return@onPreviewKeyEvent true
                }
                if (menuHold(event)) return@onPreviewKeyEvent true
                if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                if (items.isEmpty()) return@onPreviewKeyEvent false
                when (event.key) {
                    Key.DirectionLeft -> { if (cursor > 0) cursor -= 1; true }
                    Key.DirectionRight -> { if (cursor < items.lastIndex) cursor += 1; true }
                    Key.DirectionUp -> { if (cursor - columns >= 0) cursor -= columns; true }
                    Key.DirectionDown -> { if (cursor + columns <= items.lastIndex) cursor += columns; true }
                    Key.DirectionCenter, Key.Enter -> {
                        items.getOrNull(cursor)?.toCard()?.let(onOpen)
                        true
                    }
                    else -> false
                }
            },
    ) {
        if (items.isEmpty()) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Text("还没有收藏 · 在片子里按一下收藏，就会出现在这里", fontSize = (11 * fs).sp, color = palette.text3)
            }
            return@Column
        }
        Text(
            if (confirmClear) "再按 OK 清空全部收藏 · 返回取消"
            else "${items.size} 部 · OK 打开 · 菜单键移出 / 长按清空",
            fontSize = (10 * fs).sp,
            color = if (confirmClear) palette.accent else palette.text3,
        )
        Spacer(Modifier.height(8.dp))
        LazyColumn(
            state = listState,
            modifier = Modifier.fillMaxWidth().weight(1f),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            items(rows) { rowIndex ->
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    for (column in 0 until columns) {
                        val index = rowIndex * columns + column
                        val item = items.getOrNull(index)
                        if (item == null) {
                            Spacer(Modifier.weight(1f))
                        } else {
                            FavoriteTile(
                                palette = palette,
                                item = item,
                                focused = index == cursor,
                                available = if (item.sourceId == "meta" || item.sourceId == "wish") {
                                    probed["${item.sourceId}|${item.itemId}"]
                                } else {
                                    // 真源存下来的收藏本来就是可播的，不用等回查。
                                    true
                                },
                                modifier = Modifier.weight(1f),
                                onClick = { onOpen(item.toCard()) },
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun FavoriteTile(
    palette: TvPalette,
    item: ai.luma.android.tv.cinema.TvCinemaFavoriteStore.Item,
    focused: Boolean,
    /// null = 还没回查；true = 站内可播；false = 只有资料。
    available: Boolean?,
    modifier: Modifier,
    onClick: () -> Unit,
) {
    val context = LocalContext.current
    val fs = LocalTvFontScale.current
    Column(
        modifier
            .clip(RoundedCornerShape(12.dp))
            .background(if (focused) palette.accentSoft else palette.surface)
            .border(1.dp, if (focused) Color.Transparent else palette.line, RoundedCornerShape(12.dp))
            .meFocusFrame(focused, palette, RoundedCornerShape(12.dp))
            .meClickable(onClick)
            .padding(4.dp),
    ) {
        Box(
            Modifier
                .fillMaxWidth()
                .aspectRatio(2f / 3f)
                .clip(RoundedCornerShape(9.dp))
                .background(palette.surface2),
        ) {
            if (item.cover.isNotBlank()) {
                AsyncImage(
                    model = ai.luma.android.tv.posterRequest(context, item.cover, 240, 360),
                    contentDescription = item.title,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }
        Text(
            item.title,
            fontSize = (10 * fs).sp,
            fontWeight = if (focused) FontWeight.SemiBold else FontWeight.Normal,
            color = if (focused) palette.accent else palette.text,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.padding(horizontal = 3.dp, vertical = 3.dp),
        )
        Row(
            Modifier.padding(horizontal = 3.dp).padding(bottom = 3.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (item.sourceId == "wish") {
                Text(
                    "预约",
                    fontSize = (8 * fs).sp,
                    color = palette.accent,
                    modifier = Modifier
                        .background(palette.accentSoft, RoundedCornerShape(4.dp))
                        .padding(horizontal = 4.dp, vertical = 1.dp),
                )
                Spacer(Modifier.width(4.dp))
            }
            Text(
                when (available) {
                    true -> "可播"
                    false -> "仅资料"
                    null -> "回查中"
                },
                fontSize = (8 * fs).sp,
                color = if (available == true) palette.ok else palette.text3,
                maxLines = 1,
            )
        }
    }
}

/// 在线影院设置页已移除：源 / 频道 / 筛选都收进影院顶栏左侧那一排入口，
/// 从「我的」再绕一圈反而多两次按键。
