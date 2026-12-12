package ai.luma.android.tv.settings

import ai.luma.android.tv.data.TvKeyAction
import ai.luma.android.tv.data.TvKeymap
import ai.luma.android.tv.theme.TvPalette
import androidx.compose.animation.animateColorAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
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
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.nativeKeyCode
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

// ---------------------------------------------------------------- 遥控器快捷键

/// 三块现场：直播、影院播放、详情页。
private enum class KeyScene(val label: String) {
    Live("电视直播"),
    Cinema("在线影院"),
    Detail("详情页"),
}

/// 同一颗键在三块现场里做什么。空串＝这一屏不做事。
private val TvKeyAction.liveText: String
    get() = when (this) {
        TvKeyAction.PrevChannel -> "换到上一个台"
        TvKeyAction.NextChannel -> "换到下一个台"
        TvKeyAction.PlayPause -> "直播不能暂停，按了会提示走回看"
        TvKeyAction.Stop -> "打开频道面板"
        TvKeyAction.Signal -> "信号源换线（连按换下一条）"
        TvKeyAction.Audio -> "音效面板（音轨 / 字幕 / 听感）"
        TvKeyAction.Record -> "在节目单里排录"
        TvKeyAction.LastChannel -> "回到上一台"
        TvKeyAction.SeekBack -> "回看上一档"
        TvKeyAction.SeekForward -> ""
        TvKeyAction.Search -> "全局搜索 / AI 助手"
    }

private val TvKeyAction.cinemaText: String
    get() = when (this) {
        TvKeyAction.PrevChannel -> "呼出控制条 · 往上走一行"
        TvKeyAction.NextChannel -> "进度条 → 组合按钮"
        TvKeyAction.PlayPause -> "暂停 / 继续"
        TvKeyAction.Stop -> "退回在线影院"
        TvKeyAction.Signal -> "信号源换线（连按换下一条）"
        TvKeyAction.Audio -> "音效面板（含听感增强）"
        TvKeyAction.Record -> "在节目单里排录"
        TvKeyAction.LastChannel -> ""
        TvKeyAction.SeekBack -> "-10 秒"
        TvKeyAction.SeekForward -> "+10 秒"
        TvKeyAction.Search -> "全局搜索 / AI 助手"
    }

@Composable
internal fun KeysPage(palette: TvPalette, focus: FocusRequester) {
    val context = LocalContext.current

    // revision 一涨，键位表就跟着重建：在下面改完键，上面的胶囊立刻换名字。
    val codes = remember(TvKeymap.revision) { TvKeymap.codes(context) }
    val keymap = remember(TvKeymap.revision) { TvKeymap.load(context) }

    var scene by remember { mutableStateOf(KeyScene.Live) }
    var selected by remember { mutableStateOf(TvKeyAction.PrevChannel) }
    var pressed by remember { mutableIntStateOf(-1) }
    var capturing by remember { mutableStateOf<TvKeyAction?>(null) }
    // 刚改完键给一行反馈：不然按下去没动静，很像没生效。
    var note by remember { mutableStateOf<String?>(null) }

    // 实体键按下的高亮只闪一下：常亮会被误读成「当前选中」。
    LaunchedEffect(pressed) {
        if (pressed != -1) {
            kotlinx.coroutines.delay(900)
            pressed = -1
        }
    }

    Column(
        Modifier
            .fillMaxSize()
            .focusRequester(focus)
            .onPreviewKeyEvent { event ->
                if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                val code = event.key.nativeKeyCode
                val target = capturing
                if (target != null) {
                    when {
                        code == 4 -> {
                            capturing = null
                            note = "已取消改键"
                        }
                        code in TvKeymap.locked -> {
                            // 方向 / OK / 返回 / 菜单是走位与退出的地基，不能拿来绑功能。
                            note = "方向、OK、返回、菜单不能改"
                        }
                        else -> {
                            val owner = TvKeymap.ownerOf(context, code)
                            TvKeymap.bind(context, target, code)
                            selected = target
                            capturing = null
                            note = if (owner != null && owner != target) {
                                "「${target.label}」→ 键「${TvKeymap.keyName(code)}」；「${owner.label}」已解绑"
                            } else {
                                "「${target.label}」→ 键「${TvKeymap.keyName(code)}」"
                            }
                        }
                    }
                    return@onPreviewKeyEvent true
                }
                // 展示用：按到哪颗键，胶囊就跳过去并亮起来。
                val action = keymap[code] ?: return@onPreviewKeyEvent false
                pressed = code
                selected = action
                true
            }
            // focusGroup 不是 focusable：这一列要当成「一个整体」，
            // 否则焦点停在容器上，方向键在 tab / 胶囊 / 行之间根本走不动。
            .focusGroup(),
    ) {
        Text(
            "按到哪颗键，胶囊就跳过去；不喜欢就在下面把键位换掉。",
            fontSize = 10.sp,
            color = palette.text3,
        )
        Spacer(Modifier.height(10.dp))
        SceneTabs(palette, scene) { scene = it }
        Spacer(Modifier.height(12.dp))

        if (scene == KeyScene.Detail) {
            KeyDetailCard(
                palette = palette,
                name = "导航键",
                tag = "详情页",
                text = "这一屏只用导航键：返回退出详情，OK 确认，↑↓ 选剧集，←→ 翻行。",
            )
        } else {
            // 一排按键胶囊：只看「这一屏有哪几颗键」，不用读表格。
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                TvKeyAction.entries.take(6).forEach { action ->
                    KeyCapsule(
                        palette = palette,
                        name = TvKeymap.keyName(codes[action] ?: 0),
                        active = selected == action,
                        pressed = pressed == (codes[action] ?: -1),
                        modifier = Modifier.weight(1f),
                    ) { selected = action }
                }
            }
            Spacer(Modifier.height(7.dp))
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                TvKeyAction.entries.drop(6).forEach { action ->
                    KeyCapsule(
                        palette = palette,
                        name = TvKeymap.keyName(codes[action] ?: 0),
                        active = selected == action,
                        pressed = pressed == (codes[action] ?: -1),
                        modifier = Modifier.weight(1f),
                    ) { selected = action }
                }
                // 第二排只有 5 颗：补一格空白，两排胶囊宽度才对齐。
                Spacer(Modifier.weight(1f))
            }
            Spacer(Modifier.height(9.dp))
            val text = if (scene == KeyScene.Live) selected.liveText else selected.cinemaText
            KeyDetailCard(
                palette = palette,
                name = TvKeymap.keyName(codes[selected] ?: 0),
                tag = scene.label,
                text = text.ifBlank { "这一屏这颗键不做事" },
            )
        }

        Spacer(Modifier.height(18.dp))
        // 「复位」挪到标题行：原先在列表最底下，得滚过 11 行才看得见，等于没有。
        val resetKeys = {
            TvKeymap.reset(context)
            capturing = null
            pressed = -1
            note = "已恢复默认键位"
        }
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text("改键位", fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = palette.text)
                Spacer(Modifier.height(3.dp))
                Text(
                    if (capturing != null) "现在按遥控器上想用的那颗键 · 返回取消" else "选中一项按 OK，再按遥控器上想用的那颗键",
                    fontSize = 8.5.sp,
                    color = if (capturing != null) palette.accent else palette.text3,
                    lineHeight = 12.sp,
                )
            }
            Spacer(Modifier.width(8.dp))
            KeyResetChip(palette, resetKeys)
        }
        Spacer(Modifier.height(8.dp))
        // 反馈放在列表上面：列表滚到第 8 行以后，写在底部的提示就看不见了。
        if (note != null) {
            Text(note!!, fontSize = 9.sp, color = palette.accent, lineHeight = 12.sp)
            Spacer(Modifier.height(6.dp))
        }

        // 用 LazyColumn 而不是普通纵向滚动：普通滚动不会把焦点带进视野，
        // 按到第 8 行以后就看不见自己选到哪了。
        LazyColumn(Modifier.fillMaxWidth().weight(1f)) {
            items(TvKeyAction.entries) { action ->
                BindRow(
                    palette = palette,
                    action = action,
                    keyName = TvKeymap.keyName(codes[action] ?: 0),
                    capturing = capturing == action,
                    onClick = { capturing = action; note = null },
                )
                Spacer(Modifier.height(6.dp))
            }
        }
    }
}

/// 「复位」：改坏了回到出厂键位。做成一枚小按钮，和键盘键帽一样是方角描边款。
@Composable
private fun KeyResetChip(palette: TvPalette, onClick: () -> Unit) {
    var focused by remember { mutableStateOf(false) }
    Text(
        "复位",
        fontSize = 10.sp,
        color = if (focused) palette.text else palette.text2,
        modifier = Modifier
            .clip(RoundedCornerShape(9.dp))
            .background(palette.surface)
            .border(
                if (focused) 2.dp else 1.dp,
                if (focused) palette.accent else palette.line,
                RoundedCornerShape(9.dp),
            )
            .onFocusChanged { focused = it.isFocused }
            .meClickable(onClick = onClick)
            .padding(horizontal = 13.dp, vertical = 7.dp),
        maxLines = 1,
    )
}

/// 三块现场的 tab：只有文字 + 选中那道底线，和频道面板的分类行同一套语言。
@Composable
private fun SceneTabs(palette: TvPalette, current: KeyScene, onPick: (KeyScene) -> Unit) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        KeyScene.entries.forEach { scene ->
            val active = scene == current
            var focused by remember { mutableStateOf(false) }
            Text(
                scene.label,
                fontSize = 10.5.sp,
                fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                color = when {
                    active || focused -> palette.text
                    else -> palette.text2
                },
                modifier = Modifier
                    .weight(1f)
                    .clip(RoundedCornerShape(9.dp))
                    .background(if (active) palette.accentSoft else palette.surface)
                    .border(
                        if (focused) 2.dp else 1.dp,
                        if (focused) palette.accent else palette.line,
                        RoundedCornerShape(9.dp),
                    )
                    .onFocusChanged { focused = it.isFocused }
                    .meClickable { onPick(scene) }
                    .padding(vertical = 8.dp),
                textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                maxLines = 1,
            )
        }
    }
}

/// 一颗键：像键盘键帽，方一点、名字在中间。
@Composable
private fun KeyCapsule(
    palette: TvPalette,
    name: String,
    active: Boolean,
    pressed: Boolean,
    modifier: Modifier,
    onClick: () -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    // 按到实体键时闪一下强调色，比任何说明都直接。
    val bg by animateColorAsState(
        when {
            pressed -> palette.accent
            active -> palette.accentSoft
            else -> palette.surface
        },
        label = "capsule-bg",
    )
    Box(
        modifier
            .height(38.dp)
            .clip(RoundedCornerShape(9.dp))
            .background(bg)
            .border(
                if (focused || pressed) 2.dp else 1.dp,
                when {
                    pressed -> palette.accent
                    focused -> palette.accent
                    active -> palette.accent.copy(alpha = 0.45f)
                    else -> palette.line
                },
                RoundedCornerShape(9.dp),
            )
            .onFocusChanged { focused = it.isFocused }
            .meClickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            name,
            fontSize = 10.5.sp,
            fontWeight = FontWeight.SemiBold,
            color = if (pressed) palette.accentInk else palette.text,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/// 选中键的大字说明：一眼只有一颗键、一句话。
@Composable
private fun KeyDetailCard(palette: TvPalette, name: String, tag: String, text: String) {
    Column(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(palette.surface2)
            .padding(horizontal = 13.dp, vertical = 11.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(name, fontSize = 16.sp, fontWeight = FontWeight.Bold, color = palette.text)
            Spacer(Modifier.width(9.dp))
            Text(tag, fontSize = 9.5.sp, color = palette.text3, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Spacer(Modifier.height(5.dp))
        Text(text, fontSize = 10.sp, color = palette.text2, lineHeight = 14.sp)
    }
}

/// 一行「动作 ← 当前键位」，OK 之后等下一颗键。
@Composable
private fun BindRow(
    palette: TvPalette,
    action: TvKeyAction,
    keyName: String,
    capturing: Boolean,
    onClick: () -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    Row(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(10.dp))
            .background(
                when {
                    capturing -> palette.accentSoft
                    focused -> palette.surface2
                    else -> palette.surface
                },
            )
            .border(
                if (capturing || focused) 1.5.dp else 1.dp,
                if (capturing || focused) palette.accent else palette.line,
                RoundedCornerShape(10.dp),
            )
            .onFocusChanged { focused = it.isFocused }
            .meClickable(onClick = onClick)
            .padding(horizontal = 11.dp, vertical = 9.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            action.label,
            fontSize = 10.5.sp,
            color = if (capturing || focused) palette.text else palette.text2,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        Spacer(Modifier.width(8.dp))
        Text(
            if (capturing) "按下要用的键…" else keyName,
            fontSize = 9.5.sp,
            fontWeight = FontWeight.SemiBold,
            color = when {
                capturing -> palette.accent
                keyName == "未绑定" -> palette.text3
                else -> palette.text
            },
            maxLines = 1,
            modifier = Modifier
                .clip(RoundedCornerShape(7.dp))
                .background(if (capturing) Color.Transparent else palette.bg)
                .border(1.dp, if (capturing) palette.accent else palette.line, RoundedCornerShape(7.dp))
                .padding(horizontal = 8.dp, vertical = 3.dp),
        )
    }
}