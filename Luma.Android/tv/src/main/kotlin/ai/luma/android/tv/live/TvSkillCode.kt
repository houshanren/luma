package ai.luma.android.tv.live

import ai.luma.android.tv.theme.*
import androidx.compose.animation.AnimatedVisibility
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
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.Key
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
import ai.luma.android.core.HostSession
import ai.luma.android.core.LocalSourceStore
import ai.luma.android.core.SkillCodeClient
import ai.luma.android.core.SkillCodeResolved
import ai.luma.android.core.installSkill
import ai.luma.contract.SkillSourceConfig
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/// 技能码面板：5 位数字不是用来「连主机」的，而是用来把电视台 / 在线影院源装进这台电视。
/// 自绘数字键盘，遥控上下左右选、OK 按，避免电视上弹系统输入法。
@Composable
fun TvSkillCodeSheet(
    session: HostSession,
    onClose: () -> Unit,
    onImported: (List<String>) -> Unit,
) {
    val palette = LocalTvPalette.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val client = remember { SkillCodeClient(context) }
    val store = remember { LocalSourceStore(context) }

    var digits by remember { mutableStateOf("") }
    var keyIndex by remember { mutableIntStateOf(0) }
    var busy by remember { mutableStateOf(false) }
    var message by remember { mutableStateOf<String?>(null) }
    var resolved by remember { mutableStateOf<SkillCodeResolved?>(null) }
    var imported by remember { mutableStateOf<List<String>?>(null) }
    val focus = remember { FocusRequester() }

    LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }

    // 键位顺序：1-9、删除、0、确定。
    val keys = listOf("1", "2", "3", "4", "5", "6", "7", "8", "9", "删除", "0", "确定")

    fun submit() {
        if (digits.length != 5) {
            message = "先输满 5 位数字"
            return
        }
        busy = true
        message = null
        scope.launch {
            runCatching { client.resolve(digits, session.client, "", session.deviceID) }
                .onSuccess { resolved = it }
                .onFailure { message = it.message ?: "兑换失败" }
            busy = false
        }
    }

    fun importAll() {
        val result = resolved ?: return
        val names = mutableListOf<String>()
        runCatching {
            result.configs.forEach { config ->
                if (store.installSkill(config)) names += config.name
            }
        }.onFailure { message = it.message; return }
        busy = true
        scope.launch {
            client.applyToHost(session.client, result.response.codeID, session.deviceID, result.configs)
            client.record(
                ai.luma.android.core.SkillHistoryEntry(
                    code = digits,
                    sourceNames = names,
                    installedCount = names.size,
                    redeemedAt = System.currentTimeMillis(),
                    serviceName = session.hostName,
                ),
            )
            busy = false
            imported = names
        }
    }

    Box(
        Modifier
            .fillMaxSize()
            .background(Color(0xE6000000))
            .focusRequester(focus)
            .onPreviewKeyEvent { event ->
                if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                if (busy) return@onPreviewKeyEvent true
                when (event.key) {
                    Key.DirectionLeft -> {
                        if (keyIndex % 3 > 0) keyIndex -= 1
                        true
                    }
                    Key.DirectionRight -> {
                        if (keyIndex % 3 < 2 && keyIndex < keys.lastIndex) keyIndex += 1
                        true
                    }
                    Key.DirectionUp -> {
                        if (keyIndex >= 3) keyIndex -= 3
                        true
                    }
                    Key.DirectionDown -> {
                        if (keyIndex + 3 <= keys.lastIndex) keyIndex += 3
                        true
                    }
                    Key.DirectionCenter, Key.Enter -> {
                        when (val key = keys[keyIndex]) {
                            "删除" -> digits = digits.dropLast(1)
                            "确定" -> importAll()
                            else -> if (digits.length < 5) digits += key
                        }
                        true
                    }
                    Key.Back -> {
                        onClose()
                        true
                    }
                    else -> false
                }
            }
            .focusable(),
        contentAlignment = Alignment.Center,
    ) {
        Column(
            Modifier
                .widthIn(max = 760.dp)
                .clip(RoundedCornerShape(22.dp))
                .background(palette.surface)
                .border(1.dp, palette.line, RoundedCornerShape(22.dp))
                .padding(horizontal = 30.dp, vertical = 24.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Text("技能码", fontSize = 24.sp, fontWeight = FontWeight.Bold, color = palette.text)
            Text(
                "5 位数字，用来导入电视台与在线影院资源，不是配对码",
                fontSize = 11.sp,
                color = palette.text3,
                modifier = Modifier.padding(top = 4.dp),
            )

            Spacer(Modifier.height(18.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                repeat(5) { index ->
                    val value = digits.getOrNull(index)?.toString().orEmpty()
                    Box(
                        Modifier
                            .size(width = 52.dp, height = 60.dp)
                            .clip(RoundedCornerShape(12.dp))
                            .background(palette.surface2)
                            .border(
                                if (index == digits.length) 2.dp else 1.dp,
                                if (index == digits.length) palette.accent else palette.line,
                                RoundedCornerShape(12.dp),
                            ),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            value,
                            fontSize = 26.sp,
                            fontWeight = FontWeight.Bold,
                            color = if (value.isEmpty()) palette.text3 else palette.text,
                        )
                    }
                }
            }

            Spacer(Modifier.height(16.dp))
            Column(Modifier.width(300.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                keys.chunked(3).forEachIndexed { rowIndex, row ->
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        row.forEachIndexed { colIndex, key ->
                            val index = rowIndex * 3 + colIndex
                            val focused = index == keyIndex
                            val primary = key == "确定"
                            Box(
                                Modifier
                                    .weight(1f)
                                    .height(44.dp)
                                    .clip(RoundedCornerShape(10.dp))
                                    .background(
                                        when {
                                            primary -> palette.accent
                                            focused -> palette.surface2
                                            else -> palette.bg
                                        },
                                    )
                                    .border(
                                        if (focused) 2.dp else 1.dp,
                                        if (focused) palette.accent else palette.line,
                                        RoundedCornerShape(10.dp),
                                    )
                                    .clickable(
                                        indication = null,
                                        interactionSource = remember { MutableInteractionSource() },
                                    ) {
                                        keyIndex = index
                                        when (key) {
                                            "删除" -> digits = digits.dropLast(1)
                                            "确定" -> importAll()
                                            else -> if (digits.length < 5) digits += key
                                        }
                                    },
                                contentAlignment = Alignment.Center,
                            ) {
                                Text(
                                    key,
                                    fontSize = 14.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    color = if (primary) palette.accentInk else palette.text,
                                )
                            }
                        }
                    }
                }
            }

            message?.let {
                Text(it, fontSize = 11.sp, color = palette.accent, modifier = Modifier.padding(top = 12.dp))
            }
            if (busy) {
                CircularProgressIndicator(
                    color = palette.accent,
                    strokeWidth = 2.dp,
                    modifier = Modifier.padding(top = 12.dp).size(18.dp),
                )
            }

            resolved?.let { result ->
                Spacer(Modifier.height(14.dp))
                Text(
                    "这个码里有 ${result.configs.size} 个源",
                    fontSize = 12.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = palette.text,
                )
                Spacer(Modifier.height(6.dp))
                result.configs.take(6).forEach { config ->
                    Row(
                        Modifier.fillMaxWidth().padding(vertical = 2.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(kindLabel(config), fontSize = 10.sp, color = palette.accent, modifier = Modifier.width(56.dp))
                        Text(
                            config.name,
                            fontSize = 11.sp,
                            color = palette.text2,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f),
                        )
                    }
                }
                if (imported == null) {
                    Text(
                        "按「确定」把上面的源全部导入",
                        fontSize = 9.sp,
                        color = palette.text3,
                        modifier = Modifier.padding(top = 6.dp),
                    )
                }
            }

            AnimatedVisibility(visible = imported != null) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(
                        "已导入 ${imported?.size ?: 0} 个源",
                        fontSize = 13.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = palette.accent,
                        modifier = Modifier.padding(top = 10.dp),
                    )
                    Text(
                        "按返回回到入口，电视台 / 在线影院里就能看到",
                        fontSize = 9.sp,
                        color = palette.text3,
                        modifier = Modifier.padding(top = 3.dp),
                    )
                }
            }
        }
    }
}

private fun kindLabel(config: SkillSourceConfig): String = when (config.kind) {
    ai.luma.contract.SkillSourceKind.TELEVISION -> "电视台"
    ai.luma.contract.SkillSourceKind.CINEMA -> "在线影院"
    ai.luma.contract.SkillSourceKind.CATALOG -> "资源"
}

/// 内联版技能码：嵌在「接入」页里，不弹窗。
///
/// 交互只保留一件事：把 5 位数字填进去。遥控器数字键可以直按，
/// 也可以方向键选屏幕上的小键盘；填满第 5 位后自动校验并导入，
/// 成功就在原位亮出导入结果，失败只把原因写在这张卡里。
@Composable
fun TvSkillCodeInline(
    session: HostSession,
    palette: TvPalette,
    compact: Boolean = false,
    triggerRequester: FocusRequester? = null,
    onImported: (List<String>) -> Unit = {},
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val client = remember { SkillCodeClient(context) }
    val store = remember { LocalSourceStore(context) }

    var digits by remember { mutableStateOf("") }
    var keyIndex by remember { mutableIntStateOf(0) }
    var busy by remember { mutableStateOf(false) }
    var message by remember { mutableStateOf<String?>(null) }
    var resolved by remember { mutableStateOf<SkillCodeResolved?>(null) }
    var imported by remember { mutableStateOf<List<String>?>(null) }
    var expanded by remember { mutableStateOf(false) }
    val focus = remember { FocusRequester() }
    val triggerFocus = remember { FocusRequester() }

    // 两行小键盘：数字 + 删除 / 清空。数字键直按也走同一套 append。
    val keys = listOf("1", "2", "3", "4", "5", "6", "7", "8", "9", "0", "删除", "清空")

    fun append(digit: String) {
        if (imported != null || busy) return
        if (digits.length >= 5) return
        digits += digit
        message = null
    }

    fun backspace() {
        if (imported != null || busy) return
        digits = digits.dropLast(1)
        resolved = null
        message = null
    }

    fun importAll() {
        val result = resolved ?: return
        if (imported != null || busy) return
        busy = true
        message = null
        scope.launch {
            val names = mutableListOf<String>()
            runCatching {
                result.configs.forEach { config ->
                    if (store.installSkill(config)) names += config.name
                }
            }.onFailure {
                message = it.message ?: "导入失败"
                busy = false
                return@launch
            }
            runCatching {
                client.applyToHost(session.client, result.response.codeID, session.deviceID, result.configs)
                client.record(
                    ai.luma.android.core.SkillHistoryEntry(
                        code = digits,
                        sourceNames = names,
                        installedCount = names.size,
                        redeemedAt = System.currentTimeMillis(),
                        serviceName = session.hostName,
                    ),
                )
            }
            busy = false
            imported = names
            message = "已导入 ${names.size} 个源 · 回到入口就能看到"
            onImported(names)
        }
    }

    // 填满 5 位 → 停 320ms 自动校验；校验通过直接导入，不用再找「确定」。
    LaunchedEffect(digits) {
        if (digits.length != 5 || imported != null) return@LaunchedEffect
        delay(320)
        if (digits.length != 5) return@LaunchedEffect
        busy = true
        message = null
        runCatching { client.resolve(digits, session.client, "", session.deviceID) }
            .onSuccess { result ->
                resolved = result
                busy = false
                if (result.configs.isEmpty()) {
                    message = "这个码里没有可导入的源"
                } else {
                    importAll()
                }
            }
            .onFailure {
                busy = false
                message = it.message ?: "校验失败，检查数字后重试"
            }
    }

    LaunchedEffect(expanded) {
        if (expanded) {
            delay(60)
            runCatching { focus.requestFocus() }
        }
    }

    // 返回 false 表示这一下不归键盘管：让焦点继续往外走（否则方向键会被 12 个数字格吃死，
    // 用户没法从技能码挪到下面的 AI 助手）。
    fun move(deltaCol: Int, deltaRow: Int): Boolean {
        val row = keyIndex / 6
        val col = keyIndex % 6
        val nextRow = (row + deltaRow).coerceIn(0, 1)
        val nextCol = (col + deltaCol).coerceIn(0, 5)
        val next = nextRow * 6 + nextCol
        if (next == keyIndex) return false
        keyIndex = next
        return true
    }

    // 收起态只留一张方卡：OK 展开数字键盘，返回收起。
    // 这样嵌在「接入」页里不会把方向键全部吃掉，焦点还能继续往下走。
    if (!expanded) {
        var triggerFocused by remember { mutableStateOf(false) }
        Row(
            Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(12.dp))
                .background(if (triggerFocused) palette.accentSoft else palette.surface)
                .border(
                    if (triggerFocused) 2.dp else 1.dp,
                    if (triggerFocused) palette.accent else palette.line,
                    RoundedCornerShape(12.dp),
                )
                .then(
                    if (triggerRequester != null) Modifier.focusRequester(triggerRequester)
                    else Modifier.focusRequester(triggerFocus),
                )
                .onPreviewKeyEvent { event ->
                    if (event.type == KeyEventType.KeyDown &&
                        (event.key == Key.DirectionCenter || event.key == Key.Enter)
                    ) {
                        expanded = true
                        true
                    } else {
                        false
                    }
                }
                .onFocusChanged { triggerFocused = it.isFocused }
                .focusable()
                .clickable(
                    indication = null,
                    interactionSource = remember { MutableInteractionSource() },
                ) { expanded = true }
                .padding(horizontal = 12.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(
                Modifier
                    .size(if (compact) 30.dp else 34.dp)
                    .clip(RoundedCornerShape(9.dp))
                    .background(palette.accentSoft),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    "码",
                    fontSize = if (compact) 13.sp else 15.sp,
                    fontWeight = FontWeight.Bold,
                    color = palette.accent,
                )
            }
            Spacer(Modifier.width(10.dp))
            Column(Modifier.weight(1f)) {
                Text(
                    "技能码导入",
                    fontSize = if (compact) 12.sp else 13.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = palette.text,
                )
                Text(
                    if (imported == null) "OK 输入 5 位数字 · 填满自动校验"
                    else "已装好 ${imported?.size ?: 0} 个源 · OK 再输一个",
                    fontSize = 9.sp,
                    color = if (imported != null) palette.ok else palette.text3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            Text("›", fontSize = 16.sp, color = palette.text3)
        }
        return
    }

    Column(
        Modifier
            .fillMaxWidth()
            .focusRequester(focus)
            .onPreviewKeyEvent { event ->
                if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                if (event.key == Key.Back) {
                    expanded = false
                    runCatching { (triggerRequester ?: triggerFocus).requestFocus() }
                    return@onPreviewKeyEvent true
                }
                val native = event.key.nativeKeyCode
                // 遥控器数字键（KEYCODE_0..9）直输，比挪光标快得多。
                if (native in 7..16) {
                    append(((native - 7)).toString())
                    return@onPreviewKeyEvent true
                }
                when (event.key) {
                    Key.DirectionLeft -> move(-1, 0)
                    Key.DirectionRight -> move(1, 0)
                    Key.DirectionUp -> move(0, -1)
                    Key.DirectionDown -> move(0, 1)
                    Key.DirectionCenter, Key.Enter -> {
                        when (val key = keys[keyIndex]) {
                            "删除" -> backspace()
                            "清空" -> { digits = ""; resolved = null; imported = null; message = null }
                            else -> append(key)
                        }
                        true
                    }
                    else -> false
                }
            }
            .focusable()
            .padding(vertical = 2.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                "技能码",
                fontSize = if (compact) 12.sp else 13.sp,
                fontWeight = FontWeight.SemiBold,
                color = palette.text,
            )
            Spacer(Modifier.width(8.dp))
            Text(
                if (imported == null) "5 位数字 · 填满自动校验" else "导入完成",
                fontSize = 9.sp,
                color = palette.text3,
            )
            Spacer(Modifier.weight(1f))
            if (busy) {
                CircularProgressIndicator(color = palette.accent, strokeWidth = 1.5.dp, modifier = Modifier.size(12.dp))
            }
        }
        Spacer(Modifier.height(8.dp))
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            repeat(5) { index ->
                val value = digits.getOrNull(index)?.toString().orEmpty()
                val cursor = index == digits.length && imported == null
                Box(
                    Modifier
                        .size(width = if (compact) 38.dp else 44.dp, height = if (compact) 44.dp else 50.dp)
                        .clip(RoundedCornerShape(9.dp))
                        .background(if (cursor) palette.accentSoft else palette.surface2)
                        .border(
                            if (cursor) 2.dp else 1.dp,
                            when {
                                imported != null -> palette.ok
                                cursor -> palette.accent
                                else -> palette.line
                            },
                            RoundedCornerShape(9.dp),
                        ),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        value,
                        fontSize = if (compact) 20.sp else 24.sp,
                        fontWeight = FontWeight.Bold,
                        color = if (value.isEmpty()) palette.text3 else palette.text,
                    )
                }
            }
        }
        Spacer(Modifier.height(8.dp))
        // 小键盘：一行 6 个，紧凑但每一格都能看清
        Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
            keys.chunked(6).forEachIndexed { rowIndex, row ->
                Row(horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                    row.forEachIndexed { colIndex, key ->
                        val index = rowIndex * 6 + colIndex
                        val focused = index == keyIndex
                        Box(
                            Modifier
                                .weight(1f)
                                .height(if (compact) 32.dp else 36.dp)
                                .clip(RoundedCornerShape(8.dp))
                                .background(
                                    when {
                                        focused -> palette.accent
                                        key == "删除" || key == "清空" -> palette.surface
                                        else -> palette.surface2
                                    },
                                )
                                .border(
                                    if (focused) 2.dp else 1.dp,
                                    if (focused) palette.accent else palette.line,
                                    RoundedCornerShape(8.dp),
                                )
                                .clickable(
                                    indication = null,
                                    interactionSource = remember { MutableInteractionSource() },
                                ) {
                                    keyIndex = index
                                    when (key) {
                                        "删除" -> backspace()
                                        "清空" -> { digits = ""; resolved = null; imported = null; message = null }
                                        else -> append(key)
                                    }
                                },
                            contentAlignment = Alignment.Center,
                        ) {
                            Text(
                                key,
                                fontSize = if (key.length > 1) 9.sp else 13.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = if (focused) palette.accentInk else palette.text,
                            )
                        }
                    }
                }
            }
        }
        message?.let {
            Text(
                it,
                fontSize = 9.sp,
                color = if (imported != null) palette.ok else palette.danger,
                maxLines = 2,
                modifier = Modifier.padding(top = 7.dp),
            )
        }
        resolved?.takeIf { imported == null }?.let { result ->
            Text(
                "码里有 ${result.configs.size} 个源 · ${result.configs.take(3).joinToString(" / ") { it.name }}",
                fontSize = 8.sp,
                color = palette.text3,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(top = 4.dp),
            )
        }
        imported?.let { names ->
            Text(
                "已装好：${names.take(3).joinToString(" / ")}" + if (names.size > 3) " 等 ${names.size} 个" else "",
                fontSize = 8.sp,
                color = palette.ok,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(top = 4.dp),
            )
        }
    }
}