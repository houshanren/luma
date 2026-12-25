package ai.luma.android.tv.input

/// 统一「输入台」：电视端所有需要打字的地方都用这一块，不再用系统输入法。
///
/// 这一版把「弹层」改成「贴着字段长出来」：
/// - 字段原位不动，输入台从字段下方展开，宽度按 38% / 56% / 74% 三档；
/// - 页面只压暗，不换层，视线不离开当前字段；
/// - 值条按类型给图标、实时校验、密钥显尾 4 位、长串折两行；
/// - 数字走 3×4 分组盘，地址拆协议 / 主机 / 端口 / 路径，搜索候选两行带命中数；
/// - 密钥打开即扫码，电视键区收成极简，手机打字实时回填、回车即完成。

import ai.luma.android.tv.settings.qrBitmap
import ai.luma.android.tv.theme.LocalTvFontScale
import ai.luma.android.tv.theme.LocalTvPalette
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.VpnKey
import androidx.compose.material.icons.outlined.Language
import androidx.compose.material.icons.outlined.Numbers
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.Tag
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
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.nativeKeyCode
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import kotlinx.coroutines.delay
import kotlinx.coroutines.withTimeoutOrNull

/// 字段类型：决定键区、值条图标、遮罩与扫码优先级。
enum class TvInputKind { Number, Hex, Text, Address, Secret, Search }

/// 输入台宽度档位，按字段语义选。1080p 下约 730 / 1075 / 1420px。
enum class TvInputTier(val fraction: Float) {
    Narrow(0.38f),
    Medium(0.56f),
    Wide(0.74f),
}

/// 候选：label 显示在胶囊上，value 是真正填入的值（全局搜索要带「频道 ·」分组前缀）。
data class TvInputCandidate(val label: String, val value: String = label)

data class TvInputSpec(
    /// 最近输入按这个 key 分开存（同一个字段才复用）。
    val key: String,
    val title: String,
    val hint: String = "",
    val kind: TvInputKind = TvInputKind.Text,
    val tier: TvInputTier = when (kind) {
        TvInputKind.Number -> TvInputTier.Narrow
        TvInputKind.Address, TvInputKind.Secret, TvInputKind.Hex -> TvInputTier.Wide
        else -> TvInputTier.Medium
    },
    val maxLength: Int = 64,
    /// 整段快插：`https://`、`zh-CN`、镜像域名这类。
    val presets: List<String> = emptyList(),
    /// 候选：拼音首字母候选、已有源名、全局搜索分组候选。
    val candidates: (String) -> List<TvInputCandidate> = { emptyList() },
    /// 搜索类字段用：实时命中数。
    val hitCount: ((String) -> Int)? = null,
    /// 返回非空就是错误文案，提交会被拦下。
    val validate: ((String) -> String?)? = null,
    /// 是否遮罩。密钥类默认遮，但 TMDB Key 是十六进制，单独指定。
    val masked: Boolean = kind == TvInputKind.Secret,
    /// 打开即扫码：密钥 / Cookie 默认走手机接力。
    val qrFirst: Boolean = kind == TvInputKind.Secret,
    /// 是否把这次的输入存进「最近」。密钥与配对码不存。
    val storeRecent: Boolean = kind != TvInputKind.Secret && kind != TvInputKind.Hex,
    /// 地址类：没有协议时默认补什么（配对地址留空，源地址补 https）。
    val addressScheme: String = "",
    /// 地址类：是否给「路径」段（源地址需要，主机地址不需要）。
    val addressWithPath: Boolean = false,
)

/// 字段原位的锚点。字段自己挂 `Modifier.tvInputAnchor(state)`，输入台按它定位。
internal class TvInputAnchorState {
    var bounds by mutableStateOf<Rect?>(null)
        private set

    internal fun update(rect: Rect) {
        bounds = rect
    }
}

@Composable
internal fun rememberTvInputAnchor(): TvInputAnchorState = remember { TvInputAnchorState() }

internal fun Modifier.tvInputAnchor(state: TvInputAnchorState): Modifier =
    onGloballyPositioned { state.update(it.boundsInRoot()) }

@Composable
internal fun TvInputDeck(
    spec: TvInputSpec,
    initial: String,
    anchor: Rect? = null,
    onCancel: () -> Unit,
    onConfirm: (String) -> Unit,
) {
    Dialog(
        onDismissRequest = onCancel,
        properties = DialogProperties(
            usePlatformDefaultWidth = false,
            dismissOnBackPress = false,
            dismissOnClickOutside = false,
            decorFitsSystemWindows = false,
        ),
    ) {
        TvInputDeckPanel(spec = spec, initial = initial, anchor = anchor, onCancel = onCancel, onConfirm = onConfirm)
    }
}

@Composable
private fun TvInputDeckPanel(
    spec: TvInputSpec,
    initial: String,
    anchor: Rect?,
    onCancel: () -> Unit,
    onConfirm: (String) -> Unit,
) {
    val palette = LocalTvPalette.current
    val fs = LocalTvFontScale.current
    val context = LocalContext.current
    val density = LocalDensity.current

    var text by remember(spec.key, initial) { mutableStateOf(initial.take(spec.maxLength)) }
    var parts by remember(spec.key, initial) { mutableStateOf(parseAddress(initial, spec.addressScheme)) }
    val segments = remember(spec.key, spec.addressWithPath) { addressSegments(spec) }
    var segmentIndex by remember(spec.key) {
        mutableIntStateOf(if (spec.kind == TvInputKind.Address) segments.indexOf(AddrSeg.Host).coerceAtLeast(0) else 0)
    }
    var page by remember(spec.key) { mutableIntStateOf(0) }
    // Hex 盘默认只给 0-9/a-f；需要输入普通字母时切到「字母」页。
    var letterMode by remember(spec.key) { mutableStateOf(false) }
    var zone by remember(spec.key) {
        mutableIntStateOf(
            when {
                spec.qrFirst -> 1
                spec.kind == TvInputKind.Address -> 2
                else -> 0
            },
        )
    }
    var row by remember(spec.key) { mutableIntStateOf(0) }
    var col by remember(spec.key) { mutableIntStateOf(0) }
    var quickRow by remember(spec.key) { mutableIntStateOf(0) }
    var quickCol by remember(spec.key) { mutableIntStateOf(0) }
    var reveal by remember(spec.key) { mutableStateOf(false) }
    var error by remember(spec.key) { mutableStateOf<String?>(null) }
    var liveError by remember(spec.key) { mutableStateOf<String?>(null) }
    var relay by remember(spec.key) { mutableStateOf<TvInputRelay?>(null) }
    var relayUrl by remember(spec.key) { mutableStateOf<String?>(null) }
    var qr by remember(spec.key) { mutableStateOf<android.graphics.Bitmap?>(null) }
    var syncedCount by remember(spec.key) { mutableIntStateOf(0) }
    var autoConfirm by remember(spec.key) { mutableStateOf(TvInputStore.autoConfirm(context)) }
    var manual by remember(spec.key) { mutableStateOf(!spec.qrFirst) }
    var clipboard by remember(spec.key) { mutableStateOf(readClipboard(context)) }
    val focus = remember { FocusRequester() }

    val valueText = if (spec.kind == TvInputKind.Address) parts.join() else text
    // 提交时被拦下的错误优先展示；没有就展示实时校验结果。
    val shownError = error ?: liveError

    /// 事件回调里不能直接读上面那个 `valueText`：它是上一次组合的快照，
    /// 刚 append 完最后一个字符时读到的还是旧值。统一从这里取当前状态。
    fun currentValue(): String = if (spec.kind == TvInputKind.Address) parts.join() else text

    fun setValue(raw: String) {
        if (spec.kind == TvInputKind.Address) parts = parseAddress(raw.take(spec.maxLength), spec.addressScheme)
        else text = raw.take(spec.maxLength)
    }

    fun appendValue(raw: String) {
        if (spec.kind == TvInputKind.Address) {
            when (segments[segmentIndex]) {
                AddrSeg.Scheme -> if (raw == "http" || raw == "https") parts = parts.copy(scheme = raw)
                AddrSeg.Host -> if (parts.join().length < spec.maxLength) parts = parts.copy(host = parts.host + raw)
                AddrSeg.Port -> if (parts.port.length < 5) {
                    parts = parts.copy(port = (parts.port + raw.filter { it.isDigit() }).take(5))
                }

                AddrSeg.Path -> if (parts.join().length < spec.maxLength) parts = parts.copy(path = parts.path + raw)
            }
        } else if (text.length < spec.maxLength) {
            text += raw
        }
    }

    fun backspace() {
        if (spec.kind == TvInputKind.Address) {
            parts = when (segments[segmentIndex]) {
                AddrSeg.Scheme -> parts.copy(scheme = "")
                AddrSeg.Host -> parts.copy(host = parts.host.dropLast(1))
                AddrSeg.Port -> parts.copy(port = parts.port.dropLast(1))
                AddrSeg.Path -> parts.copy(path = parts.path.dropLast(1))
            }
        } else {
            text = text.dropLast(1)
        }
    }

    fun builtinError(raw: String): String? = when (spec.kind) {
        TvInputKind.Number -> if (raw.length == spec.maxLength) null else "还差 ${spec.maxLength - raw.length} 位"
        TvInputKind.Hex -> when {
            raw.isEmpty() -> null
            letterMode -> if (raw.length < 32) "还差 ${32 - raw.length} 位" else null
            raw.any { !(it.isDigit() || it.lowercaseChar() in 'a'..'f') } -> "只能输入 0-9 / a-f"
            raw.length < 32 -> "还差 ${32 - raw.length} 位"
            else -> null
        }

        TvInputKind.Address -> when {
            parts.host.isBlank() -> "主机不能为空"
            parts.host == "localhost" -> null
            !parts.host.contains('.') && !parts.host.contains(':') -> "看着不像地址，再检查一下"
            parts.port.isNotEmpty() && (parts.port.toIntOrNull() ?: 0) !in 1..65535 -> "端口应在 1–65535"
            spec.addressWithPath && parts.scheme.isBlank() -> "协议要选 http 或 https"
            else -> null
        }

        else -> null
    }

    fun validateAll(raw: String): String? = spec.validate?.invoke(raw) ?: builtinError(raw)

    fun confirm(raw: String = currentValue()) {
        val message = validateAll(raw)
        if (!message.isNullOrBlank()) {
            error = message
            return
        }
        if (spec.storeRecent) TvInputStore.add(context, spec.key, raw)
        relay?.stop()
        onConfirm(raw)
    }

    fun phoneSnippets(): List<String> = when (spec.kind) {
        TvInputKind.Address -> emptyList()
        TvInputKind.Number, TvInputKind.Hex, TvInputKind.Secret -> emptyList()
        else -> spec.presets
    }.distinct()

    fun startRelay() {
        val live = relay ?: TvInputRelay().also { relay = it }
        if (relayUrl != null) {
            live.stop()
            relayUrl = null
            qr = null
            if (spec.qrFirst) manual = true
            return
        }
        val url = live.start(
            fieldLabel = spec.title,
            fieldHint = spec.hint,
            current = valueText,
            quick = phoneSnippets(),
            recent = if (spec.storeRecent) TvInputStore.get(context, spec.key) else emptyList(),
            validate = { validateAll(it) },
        )
        if (url == null) {
            error = "没找到局域网地址：先让电视连上 Wi-Fi 再试"
            if (spec.qrFirst) manual = true
        } else {
            relayUrl = url
            if (spec.qrFirst) manual = false
            // 留一行日志：手机连不上时能直接在 logcat 里拿到地址排查。
            android.util.Log.i("LumaInputDeck", "接力台 ${spec.key} → $url")
        }
    }

    fun press(label: String) {
        error = null
        when (label) {
            "⌫" -> backspace()
            "清空" -> {
                if (spec.kind == TvInputKind.Address) {
                    parts = parts.copy(host = "", port = "", path = "")
                } else {
                    text = ""
                }
            }

            "符" -> { page = 1; row = 0; col = 0 }
            "ABC" -> {
                page = 0
                if (spec.kind == TvInputKind.Hex) letterMode = true
                row = 0
                col = 0
            }

            "123" -> { letterMode = false; page = 0; row = 0; col = 0 }
            "显示" -> reveal = !reveal
            "完成" -> confirm()
            else -> {
                if (spec.kind == TvInputKind.Address && segments[segmentIndex] == AddrSeg.Scheme) {
                    parts = parts.copy(scheme = if (label == "无") "" else label)
                    segmentIndex = (segmentIndex + 1).coerceAtMost(segments.lastIndex)
                    zone = 2
                } else {
                    appendValue(label)
                    if (spec.kind == TvInputKind.Number && text.length == spec.maxLength) confirm()
                }
            }
        }
    }

    // 值条实时校验：停 160ms 再判，避免每敲一字闪红。
    LaunchedEffect(valueText) {
        delay(160)
        liveError = if (valueText.isBlank()) null else validateAll(valueText)
    }
    // 密钥 / Hex 打开即扫码。
    LaunchedEffect(spec.key) {
        if (spec.qrFirst) startRelay()
    }
    // 手机打字：轮询回填；手机回车在自动确认开关打开时直接完成。
    LaunchedEffect(relay, relayUrl, autoConfirm) {
        val live = relay ?: return@LaunchedEffect
        var seen = -1
        var seenCommit = live.commitVersion
        while (live.running) {
            delay(300)
            if (live.version != seen) {
                seen = live.version
                live.value?.let {
                    error = null
                    setValue(it)
                    syncedCount += 1
                }
            }
            if (live.commitVersion != seenCommit) {
                seenCommit = live.commitVersion
                if (autoConfirm) {
                    val incoming = live.value
                    if (incoming != null) {
                        setValue(incoming)
                        val message = validateAll(incoming)
                        if (message.isNullOrBlank()) {
                            confirm(incoming)
                            return@LaunchedEffect
                        }
                        error = message
                    }
                }
            }
        }
    }
    LaunchedEffect(relayUrl) {
        val url = relayUrl ?: return@LaunchedEffect
        qr = qrBitmap(url, 460)
    }
    DisposableEffect(Unit) { onDispose { relay?.stop() } }

    val recents = remember(spec.key) {
        if (spec.storeRecent && spec.kind != TvInputKind.Secret && spec.kind != TvInputKind.Hex) {
            TvInputStore.get(context, spec.key)
        } else {
            emptyList()
        }
    }
    val candidateList = remember(valueText, spec.key) {
        runCatching { spec.candidates(valueText) }.getOrDefault(emptyList()).take(8)
    }
    val segmentPresets = when {
        spec.kind != TvInputKind.Address -> spec.presets
        segments[segmentIndex] == AddrSeg.Scheme -> emptyList()
        segments[segmentIndex] == AddrSeg.Port -> listOf("8790", "8080", "443", "80")
        segments[segmentIndex] == AddrSeg.Host ->
            spec.presets.filter { !it.contains("://") && !it.startsWith(":") }

        else -> emptyList()
    }
    val chipItems = remember(valueText, recents, candidateList, segmentPresets) {
        buildList {
            segmentPresets.forEach { add(QuickItem(it, it, append = spec.kind == TvInputKind.Address)) }
            recents.forEach { add(QuickItem(it, it)) }
            candidateList.forEach { add(QuickItem(it.label, it.value)) }
        }.distinctBy { it.insert }.take(10)
    }
    val actions = remember(clipboard, relayUrl, manual, spec.qrFirst, spec.kind) {
        buildList {
            if (spec.kind == TvInputKind.Number) {
                // 6 位数字用遥控器直接敲最快，不再给扫码入口。
                if (!clipboard.isNullOrBlank()) add("粘贴")
            } else if (spec.qrFirst) {
                add(if (manual) "扫码优先" else "在电视上输入")
                add("完成")
                if (!clipboard.isNullOrBlank()) add("粘贴")
                add(if (relayUrl != null) "收起扫码" else "扫码输入")
            } else {
                add("扫码输入")
                if (!clipboard.isNullOrBlank()) add("粘贴")
            }
        }
    }
    val quickRows = remember(actions, chipItems) {
        buildList {
            if (actions.isNotEmpty()) add(actions.map { QuickItem(it, null, it) })
            chipItems.chunked(5).take(2).forEach { chunk ->
                add(chunk.map { QuickItem(it.label, it.insert, append = it.append) })
            }
        }
    }
    val hit = remember(valueText, spec.key) {
        if (spec.hitCount != null) runCatching { spec.hitCount.invoke(valueText) }.getOrNull() else null
    }

    LaunchedEffect(quickRows.size) {
        quickRow = quickRow.coerceIn(0, (quickRows.size - 1).coerceAtLeast(0))
        quickCol = quickCol.coerceIn(0, (quickRows.getOrNull(quickRow)?.lastIndex ?: 0).coerceAtLeast(0))
    }

    fun activateQuick() {
        val item = quickRows.getOrNull(quickRow)?.getOrNull(quickCol) ?: return
        if (item.action != null) {
            when (item.action) {
                "扫码输入", "扫码优先" -> {
                    if (relayUrl == null) startRelay() else { manual = false }
                }

                "收起扫码" -> startRelay()
                "完成" -> confirm()
                "粘贴" -> clipboard?.let {
                    error = null
                    if (spec.kind == TvInputKind.Address) setValue(it) else appendValue(it)
                }
                "在电视上输入" -> { manual = true; zone = 0; row = 0; col = 0 }
            }
        } else {
            item.insert?.let {
                error = null
                if (item.append) appendValue(it) else setValue(it)
            }
        }
    }

    fun moveQuickRow(delta: Int) {
        if (quickRows.isEmpty()) return
        quickRow = (quickRow + delta).coerceIn(0, quickRows.lastIndex)
        quickCol = quickCol.coerceIn(0, quickRows[quickRow].lastIndex)
    }

    fun moveQuickCol(delta: Int) {
        val items = quickRows.getOrNull(quickRow) ?: return
        quickCol = (quickCol + delta).coerceIn(0, items.lastIndex)
    }

    fun moveSegment(delta: Int) {
        segmentIndex = (segmentIndex + delta).coerceIn(0, segments.lastIndex)
    }

    /// 物理键盘直敲时按场景过滤：数字只吃数字，Hex 只吃 0-9/a-f，地址按当前段吃字符。
    fun acceptsInput(char: String): Boolean = when (spec.kind) {
        TvInputKind.Number -> char.all { it.isDigit() }
        TvInputKind.Hex -> letterMode || char.all { it.isDigit() || it.lowercaseChar() in 'a'..'f' }
        TvInputKind.Address -> when (segments[segmentIndex]) {
            AddrSeg.Scheme -> false
            AddrSeg.Port -> char.all { it.isDigit() }
            AddrSeg.Host, AddrSeg.Path -> char.all { it.isLetterOrDigit() || it in ".-_/" }
        }

        else -> true
    }

    // 键区：数字 / 十六进制 / 地址分段 / 文本与搜索。
    val letters = listOf(
        "qwertyuiop".map { it.toString() },
        "asdfghjkl".map { it.toString() } + ".",
        "zxcvbnm".map { it.toString() } + listOf("-", "/"),
    )
    val digits = "1234567890".map { it.toString() }
    val symbols = listOf(
        listOf(":", "@", "?", "=", "&", "%", "+", "~", ",", ";"),
        listOf("'", "_", "#", "*", "(", ")", "[", "]", "{", "}"),
    )
    val numberPad = listOf(
        listOf("1", "2", "3"),
        listOf("4", "5", "6"),
        listOf("7", "8", "9"),
        listOf("清空", "0", "⌫", "完成"),
    )
    val hexPad = listOf(
        listOf("0", "1", "2", "3"),
        listOf("4", "5", "6", "7"),
        listOf("8", "9", "a", "b"),
        listOf("c", "d", "e", "f"),
    )
    val textFunctionRow = buildList {
        add("⌫")
        add("清空")
        add(if (page == 0) "符" else "ABC")
        add("完成")
    }
    val rows: List<List<String>> = when {
        spec.kind == TvInputKind.Address -> when (segments[segmentIndex]) {
            AddrSeg.Scheme -> listOf(listOf("https", "http", "无", "完成"))
            AddrSeg.Host -> letters + listOf(digits, listOf(".", "-", "_", "清空", "⌫", "完成"))
            AddrSeg.Port -> numberPad
            AddrSeg.Path -> letters + listOf(digits, listOf("/", ".", "-", "_", "⌫", "完成"))
        }

        spec.kind == TvInputKind.Number -> numberPad
        spec.kind == TvInputKind.Hex -> if (letterMode) {
            buildList {
                add(digits)
                when (page) {
                    0 -> addAll(letters)
                    else -> addAll(symbols)
                }
                add(
                    buildList {
                        add("⌫")
                        add("清空")
                        add(if (page == 0) "符" else "ABC")
                        add("123")
                        add("完成")
                    },
                )
            }
        } else {
            hexPad + listOf(
                buildList {
                    add("⌫")
                    add("清空")
                    if (spec.masked) add("显示")
                    add("ABC")
                    add("完成")
                },
            )
        }

        else -> buildList {
            add(digits)
            when (page) {
                0 -> addAll(letters)
                else -> addAll(symbols)
            }
            add(textFunctionRow)
        }
    }

    fun moveRow(delta: Int): Boolean {
        val next = row + delta
        if (next !in rows.indices) return false
        row = next
        col = col.coerceIn(0, rows[next].lastIndex)
        return true
    }

    /// 从分段条 / 快捷条回到键区时，行号可能还停在上一个分段的最后一行；先夹到当前键区范围。
    fun enterKeypad() {
        zone = 0
        row = row.coerceIn(0, rows.lastIndex)
        col = col.coerceIn(0, rows[row].lastIndex)
    }

    BoxWithConstraints(Modifier.fillMaxSize()) {
        val maxPanelW = (maxWidth - 24.dp).coerceAtLeast(1.dp)
        val minPanelW = minOf(320.dp, maxPanelW)
        val panelW = (maxWidth * spec.tier.fraction).coerceIn(minPanelW, maxPanelW)
        val anchorLeft = anchor?.left?.let { with(density) { it.toDp() } } ?: ((maxWidth - panelW) / 2)
        val anchorBottom = anchor?.bottom?.let { with(density) { it.toDp() } }
        val anchorTop = anchor?.top?.let { with(density) { it.toDp() } }
        val x = anchorLeft.coerceIn(12.dp, (maxWidth - panelW - 12.dp).coerceAtLeast(12.dp))
        var panelH by remember { mutableStateOf(0.dp) }
        val below = anchorBottom?.plus(8.dp) ?: (maxHeight - panelH)
        val above = anchorTop?.minus(panelH + 8.dp) ?: 12.dp
        val spaceBelow = (maxHeight - 12.dp) - (anchorBottom ?: 0.dp) - 8.dp
        val spaceAbove = (anchorTop ?: 0.dp) - 20.dp
        // 下面放不下、上面也放不下：退到屏幕底部，保持当前字段与页面原位。
        val y = when {
            panelH <= 0.dp -> below.coerceIn(12.dp, (maxHeight - 12.dp).coerceAtLeast(12.dp))
            panelH <= spaceBelow -> below
            panelH <= spaceAbove -> above
            else -> (maxHeight - panelH - 12.dp).coerceAtLeast(12.dp)
        }

        // 只压暗，不换层：字段和页面位置都不动。
        Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.42f)))

        Column(
            Modifier
                .offset(x = x, y = y)
                .width(panelW)
                .onSizeChanged { if (it.height > 0) panelH = with(density) { it.height.toDp() } }
                .clip(RoundedCornerShape(16.dp))
                .background(palette.surface)
                .border(1.dp, palette.lineStrong, RoundedCornerShape(16.dp))
                .focusRequester(focus)
                .onPreviewKeyEvent { event ->
                    if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                    when (event.key) {
                        Key.Back -> { onCancel(); true }
                        Key.DirectionUp -> {
                            when (zone) {
                                0 -> {
                                    if (row > 0) {
                                        moveRow(-1)
                                    } else if (spec.kind == TvInputKind.Address) {
                                        zone = 2
                                    } else if (quickRows.isNotEmpty()) {
                                        zone = 1
                                        quickRow = quickRows.lastIndex
                                        quickCol = quickCol.coerceIn(0, quickRows[quickRow].lastIndex)
                                    }
                                }

                                1 -> {
                                    if (quickRow > 0) moveQuickRow(-1)
                                    else if (spec.kind == TvInputKind.Address) zone = 2
                                }

                                else -> {
                                    if (quickRows.isNotEmpty()) zone = 1
                                }
                            }
                            true
                        }

                        Key.DirectionDown -> {
                            when (zone) {
                                2 -> enterKeypad()
                                1 -> {
                                    if (quickRow < quickRows.lastIndex) {
                                        moveQuickRow(1)
                                    } else if (!(spec.qrFirst && !manual)) {
                                        enterKeypad()
                                    }
                                }

                                else -> moveRow(1)
                            }
                            true
                        }

                        Key.DirectionLeft -> {
                            when (zone) {
                                2 -> moveSegment(-1)
                                1 -> moveQuickCol(-1)
                                else -> col = (col - 1).coerceAtLeast(0)
                            }
                            true
                        }

                        Key.DirectionRight -> {
                            when (zone) {
                                2 -> moveSegment(1)
                                1 -> moveQuickCol(1)
                                else -> col = (col + 1).coerceAtMost(rows[row].lastIndex)
                            }
                            true
                        }

                        Key.DirectionCenter, Key.Enter -> {
                            when (zone) {
                                2 -> enterKeypad()

                                1 -> activateQuick()
                                else -> {
                                    val label = rows.getOrNull(row)?.getOrNull(col)
                                    if (label == "⌫" && event.nativeKeyEvent.repeatCount > 0) {
                                        backspace()
                                    } else {
                                        label?.let(::press)
                                    }
                                }
                            }
                            true
                        }

                        else -> {
                            val native = event.key.nativeKeyCode
                            if (native == 67) {
                                backspace()
                                true
                            } else {
                                typedChar(native)?.let { char ->
                                    if (acceptsInput(char)) {
                                        error = null
                                        appendValue(char)
                                        if (spec.kind == TvInputKind.Number && text.length == spec.maxLength) confirm()
                                        true
                                    } else {
                                        false
                                    }
                                } ?: false
                            }
                        }
                    }
                }
                .focusable()
                .padding(horizontal = 16.dp, vertical = 12.dp),
        ) {
            InputHeader(
                spec = spec,
                valueText = valueText,
                reveal = reveal,
                palette = palette,
                fs = fs,
                onToggleReveal = { reveal = !reveal },
                onConfirm = { confirm() },
                onCancel = onCancel,
            )
            ValueBar(spec, valueText, parts, segments, segmentIndex, reveal, shownError, palette, fs, onSegment = { idx ->
                segmentIndex = idx
                zone = 2
            })
            shownError?.let {
                Text(
                    it,
                    fontSize = (9.5 * fs).sp,
                    color = if (it.startsWith("还差")) palette.text3 else palette.danger,
                    modifier = Modifier.padding(top = 4.dp),
                )
            }

            // 快捷条：扫码 / 粘贴 / 最近 / 预设 / 候选，最多两行。
            if (quickRows.isNotEmpty()) {
                Column(Modifier.padding(top = 8.dp).fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(5.dp)) {
                    if (chipItems.isNotEmpty()) {
                        Text(
                            if (hit != null) "候选 · 命中 $hit" else "快捷",
                            fontSize = (8.5 * fs).sp,
                            color = palette.text3,
                        )
                    }
                    quickRows.forEachIndexed { r, items ->
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                            items.forEachIndexed { c, item ->
                                val focused = zone == 1 && quickRow == r && quickCol == c
                                Text(
                                    if (item.label.length > 16) item.label.take(15) + "…" else item.label,
                                    fontSize = (9.5 * fs).sp,
                                    fontWeight = if (focused) FontWeight.SemiBold else FontWeight.Normal,
                                    color = when {
                                        focused -> palette.accent
                                        item.action != null -> palette.text2
                                        else -> palette.text
                                    },
                                    maxLines = 1,
                                    textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                                    modifier = Modifier
                                        .weight(1f)
                                        .clip(RoundedCornerShape(999.dp))
                                        .background(if (focused) palette.accentSoft else palette.surface2)
                                        .border(
                                            if (focused) 1.5.dp else 1.dp,
                                            if (focused) palette.accent else palette.line,
                                            RoundedCornerShape(999.dp),
                                        )
                                        .tapOnly {
                                            zone = 1
                                            quickRow = r
                                            quickCol = c
                                            activateQuick()
                                        }
                                        .padding(horizontal = 8.dp, vertical = 5.dp),
                                )
                            }
                        }
                    }
                }
            }

            // 密钥：扫码优先，二维码就在值条下面；需要手输再展开键区。
            if (spec.qrFirst && !manual) {
                QrCard(
                    url = relayUrl,
                    qr = qr,
                    syncedCount = syncedCount,
                    autoConfirm = autoConfirm,
                    palette = palette,
                    fs = fs,
                    onToggleAutoConfirm = {
                        autoConfirm = !autoConfirm
                        TvInputStore.setAutoConfirm(context, autoConfirm)
                    },
                    onToggleRelay = { startRelay() },
                )
            } else {
                Column(Modifier.padding(top = 8.dp).fillMaxWidth()) {
                    rows.forEachIndexed { r, keys ->
                        if (r > 0) Spacer(Modifier.height(5.dp))
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                            keys.forEachIndexed { c, key ->
                                val focused = zone == 0 && row == r && col == c
                                val primary = key == "完成"
                                val wide = key == "⌫" || key == "清空" || key == "完成"
                                val weight = if (wide) 1.5f else 1f
                                Box(
                                    Modifier
                                        .weight(weight)
                                        .height(if (spec.kind == TvInputKind.Number) 40.dp else 36.dp)
                                        .clip(RoundedCornerShape(8.dp))
                                        .background(
                                            when {
                                                primary -> palette.accent
                                                focused -> palette.accentSoft
                                                else -> palette.surface2.copy(alpha = 0.7f)
                                            },
                                        )
                                        .border(
                                            if (focused) 2.dp else 1.dp,
                                            when {
                                                focused -> palette.accent
                                                primary -> palette.accent
                                                else -> palette.line
                                            },
                                            RoundedCornerShape(8.dp),
                                        )
                                        .then(
                                            if (key == "⌫") Modifier.repeatOnHold { press("⌫") }
                                            else Modifier.tapOnly {
                                                zone = 0
                                                row = r
                                                col = c
                                                press(key)
                                            },
                                        ),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Text(
                                        key,
                                        fontSize = if (key.length > 1) (9.5 * fs).sp else (13 * fs).sp,
                                        fontWeight = FontWeight.SemiBold,
                                        color = when {
                                            primary -> palette.accentInk
                                            focused -> palette.accent
                                            else -> palette.text
                                        },
                                    )
                                }
                            }
                        }
                    }
                }
            }

            Text(
                if (spec.kind == TvInputKind.Address) {
                    "←→ 换段 · ↑↓ 选键 · OK 输入 · 返回收起"
                } else {
                    "方向键选择 · OK 输入 · 数字 / 字母键可直接敲 · 长按 ⌫ 连删 · 返回收起"
                },
                fontSize = (8.5 * fs).sp,
                color = palette.text3,
                modifier = Modifier.padding(top = 6.dp),
            )
        }
    }

    LaunchedEffect(Unit) {
        androidx.compose.runtime.withFrameNanos { }
        runCatching { focus.requestFocus() }
        androidx.compose.runtime.withFrameNanos { }
        runCatching { focus.requestFocus() }
    }
}

private data class QuickItem(
    val label: String,
    val insert: String?,
    val action: String? = null,
    val append: Boolean = false,
)

private enum class AddrSeg { Scheme, Host, Port, Path }

private data class AddressParts(
    val scheme: String = "",
    val host: String = "",
    val port: String = "",
    val path: String = "",
) {
    fun join(): String = buildString {
        if (scheme.isNotEmpty()) append(scheme).append("://")
        append(host)
        if (port.isNotEmpty()) append(':').append(port)
        if (path.isNotEmpty()) {
            if (!path.startsWith("/")) append('/')
            append(path)
        }
    }
}

private fun addressSegments(spec: TvInputSpec): List<AddrSeg> = buildList {
    add(AddrSeg.Scheme)
    add(AddrSeg.Host)
    add(AddrSeg.Port)
    if (spec.addressWithPath) add(AddrSeg.Path)
}

private fun parseAddress(raw: String, defaultScheme: String): AddressParts {
    val trimmed = raw.trim()
    if (trimmed.isEmpty()) return AddressParts(scheme = defaultScheme)
    val scheme = when {
        trimmed.startsWith("https://", ignoreCase = true) -> "https"
        trimmed.startsWith("http://", ignoreCase = true) -> "http"
        else -> ""
    }
    var rest = if (scheme.isNotEmpty()) trimmed.substringAfter("://") else trimmed
    val slash = rest.indexOf('/')
    val path = if (slash >= 0) rest.substring(slash + 1) else ""
    if (slash >= 0) rest = rest.substring(0, slash)
    val colon = rest.indexOf(':')
    val host = if (colon >= 0) rest.substring(0, colon) else rest
    val port = if (colon >= 0) rest.substring(colon + 1).filter { it.isDigit() }.take(5) else ""
    return AddressParts(
        scheme = scheme.ifEmpty { defaultScheme },
        host = host,
        port = port,
        path = path,
    )
}

@Composable
private fun InputHeader(
    spec: TvInputSpec,
    valueText: String,
    reveal: Boolean,
    palette: ai.luma.android.tv.theme.TvPalette,
    fs: Float,
    onToggleReveal: () -> Unit,
    onConfirm: () -> Unit,
    onCancel: () -> Unit,
) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Icon(
            imageVector = typeIcon(spec.kind),
            contentDescription = null,
            tint = palette.accent,
            modifier = Modifier.size(15.dp),
        )
        Spacer(Modifier.width(7.dp))
        Text(spec.title, fontSize = (13 * fs).sp, fontWeight = FontWeight.Bold, color = palette.text)
        Spacer(Modifier.weight(1f))
        Text(
            "${valueText.length} / ${spec.maxLength}",
            fontSize = (8.5 * fs).sp,
            color = palette.text3,
        )
        if (spec.masked) {
            SmallChip(palette, if (reveal) "隐藏" else "显示", reveal, onToggleReveal)
        }
        SmallChip(palette, "完成", true, onConfirm)
        SmallChip(palette, "取消", false, onCancel)
    }
}

@Composable
private fun ValueBar(
    spec: TvInputSpec,
    valueText: String,
    parts: AddressParts,
    segments: List<AddrSeg>,
    segmentIndex: Int,
    reveal: Boolean,
    liveError: String?,
    palette: ai.luma.android.tv.theme.TvPalette,
    fs: Float,
    onSegment: (Int) -> Unit,
) {
    val border = when {
        liveError != null && valueText.isNotBlank() && !liveError.startsWith("还差") -> palette.danger
        liveError != null && liveError.startsWith("还差") -> palette.accent
        valueText.isNotBlank() && hasFormatRule(spec) -> palette.ok
        valueText.isNotBlank() -> palette.accent.copy(alpha = 0.6f)
        else -> palette.line
    }
    val shape = RoundedCornerShape(10.dp)

    if (spec.kind == TvInputKind.Address) {
        Row(
            Modifier
                .padding(top = 8.dp)
                .fillMaxWidth()
                .height(50.dp)
                .clip(shape)
                .background(palette.bg)
                .border(1.dp, border, shape)
                .horizontalScroll(rememberScrollState())
                .padding(horizontal = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(5.dp),
        ) {
            Icon(
                imageVector = Icons.Outlined.Language,
                contentDescription = null,
                tint = palette.text3,
                modifier = Modifier.size(14.dp),
            )
            segments.forEachIndexed { index, segment ->
                val active = segmentIndex == index
                val label = when (segment) {
                    AddrSeg.Scheme -> parts.scheme.ifEmpty { "无协议" }
                    AddrSeg.Host -> parts.host.ifEmpty { "主机" }
                    AddrSeg.Port -> parts.port.ifEmpty { "端口" }
                    AddrSeg.Path -> parts.path.ifEmpty { "路径" }
                }
                Text(
                    label,
                    fontSize = (12 * fs).sp,
                    fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                    color = when {
                        active -> palette.accentInk
                        label == "主机" || label == "端口" || label == "路径" || label == "无协议" -> palette.text3
                        else -> palette.text
                    },
                    maxLines = 1,
                    modifier = Modifier
                        .clip(RoundedCornerShape(999.dp))
                        .background(if (active) palette.accent else palette.surface2)
                        .tapOnly { onSegment(index) }
                        .padding(horizontal = 9.dp, vertical = 5.dp),
                )
                if (index < segments.lastIndex && !(segment == AddrSeg.Scheme && parts.scheme.isEmpty())) {
                    Text(
                        when (segment) {
                            AddrSeg.Scheme -> "://"
                            AddrSeg.Host -> ":"
                            else -> "/"
                        },
                        fontSize = (10 * fs).sp,
                        color = palette.text3,
                    )
                }
            }
        }
        return
    }

    Row(
        Modifier
            .padding(top = 8.dp)
            .fillMaxWidth()
            .height(if (isLongValue(spec, valueText)) 62.dp else 44.dp)
            .clip(shape)
            .background(palette.bg)
            .border(1.dp, border, shape)
            .padding(horizontal = 11.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(
            imageVector = typeIcon(spec.kind),
            contentDescription = null,
            tint = palette.text3,
            modifier = Modifier.size(14.dp),
        )
        Spacer(Modifier.width(8.dp))
        if (spec.kind == TvInputKind.Number && spec.maxLength <= 8) {
            NumberSlots(valueText, spec.maxLength, palette, fs)
        } else {
            val shown = when {
                spec.masked && !reveal && valueText.isNotEmpty() -> maskedText(valueText)
                else -> valueText
            }
            Text(
                if (valueText.isEmpty()) spec.hint.ifBlank { "▍" } else shown + "▍",
                fontSize = (15 * fs).sp,
                color = if (valueText.isEmpty()) palette.text3 else palette.text,
                maxLines = if (isLongValue(spec, valueText)) 2 else 1,
                overflow = TextOverflow.Ellipsis,
                lineHeight = (19 * fs).sp,
            )
        }
    }
}

@Composable
private fun NumberSlots(value: String, maxLength: Int, palette: ai.luma.android.tv.theme.TvPalette, fs: Float) {
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
        repeat(maxLength) { index ->
            if (index == 3 && maxLength == 6) Spacer(Modifier.width(8.dp))
            val active = index == value.length
            Box(
                Modifier
                    .size(width = 28.dp, height = 34.dp)
                    .clip(RoundedCornerShape(7.dp))
                    .background(palette.surface2)
                    .border(
                        if (active) 2.dp else 1.dp,
                        if (active) palette.accent else palette.line,
                        RoundedCornerShape(7.dp),
                    ),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    value.getOrNull(index)?.toString().orEmpty(),
                    fontSize = (14 * fs).sp,
                    fontWeight = FontWeight.SemiBold,
                    color = palette.text,
                )
            }
        }
    }
}

@Composable
private fun QrCard(
    url: String?,
    qr: android.graphics.Bitmap?,
    syncedCount: Int,
    autoConfirm: Boolean,
    palette: ai.luma.android.tv.theme.TvPalette,
    fs: Float,
    onToggleAutoConfirm: () -> Unit,
    onToggleRelay: () -> Unit,
) {
    Row(
        Modifier
            .padding(top = 9.dp)
            .fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .background(palette.accentSoft.copy(alpha = 0.55f))
            .border(1.dp, palette.accent.copy(alpha = 0.45f), RoundedCornerShape(14.dp))
            .padding(11.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            Modifier
                .size(116.dp)
                .clip(RoundedCornerShape(10.dp))
                .background(Color.White)
                .padding(7.dp),
            contentAlignment = Alignment.Center,
        ) {
            if (qr != null) {
                Image(
                    bitmap = qr.asImageBitmap(),
                    contentDescription = "扫码输入",
                    contentScale = ContentScale.Fit,
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }
        Spacer(Modifier.width(13.dp))
        Column(Modifier.weight(1f)) {
            Text(
                if (url == null) "正在准备扫码…" else "手机扫这张码，打完直接回到电视",
                fontSize = (11.5 * fs).sp,
                fontWeight = FontWeight.SemiBold,
                color = palette.text,
            )
            Text(
                if (url == null) "电视需要先连上同一个 Wi-Fi"
                else "打字实时同步；回车即完成，也可以关掉自动完成只回填。",
                fontSize = (9 * fs).sp,
                color = palette.text2,
                maxLines = 2,
            )
            url?.let {
                Text(it, fontSize = (8.5 * fs).sp, color = palette.accent, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            Row(Modifier.padding(top = 5.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(
                    if (syncedCount > 0) "已同步手机输入 $syncedCount 次" else "等待手机扫码…",
                    fontSize = (8.5 * fs).sp,
                    color = if (syncedCount > 0) palette.accent else palette.text3,
                    modifier = Modifier.weight(1f),
                )
                SmallChip(palette, if (autoConfirm) "回车即完成" else "回车仅保存", autoConfirm, onToggleAutoConfirm)
                SmallChip(palette, "收起", false, onToggleRelay)
            }
        }
    }
}

@Composable
private fun SmallChip(
    palette: ai.luma.android.tv.theme.TvPalette,
    label: String,
    on: Boolean,
    onClick: () -> Unit,
) {
    Text(
        label,
        fontSize = 9.sp,
        color = if (on) palette.accent else palette.text2,
        modifier = Modifier
            .padding(start = 6.dp)
            .clip(RoundedCornerShape(999.dp))
            .background(if (on) palette.accentSoft else palette.surface2)
            .border(1.dp, if (on) palette.accent else palette.line, RoundedCornerShape(999.dp))
            .tapOnly(onClick)
            .padding(horizontal = 9.dp, vertical = 3.dp),
    )
}

private fun typeIcon(kind: TvInputKind): ImageVector = when (kind) {
    TvInputKind.Number -> Icons.Outlined.Numbers
    TvInputKind.Hex, TvInputKind.Secret -> Icons.Outlined.VpnKey
    TvInputKind.Address -> Icons.Outlined.Language
    TvInputKind.Search -> Icons.Outlined.Search
    TvInputKind.Text -> Icons.Outlined.Tag
}

private fun maskedText(value: String): String = when {
    value.length <= 8 -> "•".repeat(value.length.coerceAtMost(12))
    else -> value.take(4) + "••••" + value.takeLast(4)
}

private fun isLongValue(spec: TvInputSpec, value: String): Boolean =
    value.length > 48 || spec.kind == TvInputKind.Secret

/// 有明确格式规则的类型才用绿边；搜索 / 普通文本只用强调色，不假装「已校验」。
private fun hasFormatRule(spec: TvInputSpec): Boolean = spec.validate != null || when (spec.kind) {
    TvInputKind.Number, TvInputKind.Hex, TvInputKind.Address -> true
    else -> false
}

/// 物理键盘 / 遥控器直接敲：数字键与字母键都走这条。
private fun typedChar(native: Int): String? = when (native) {
    in 7..16 -> (native - 7).toString()
    in 29..54 -> ('a' + (native - 29)).toString()
    55 -> ","
    56 -> "."
    62 -> " "
    68 -> "`"
    69 -> "-"
    70 -> "="
    71 -> "["
    72 -> "]"
    73 -> "\\"
    74 -> ";"
    75 -> "'"
    76 -> "/"
    77 -> "@"
    81 -> "+"
    else -> null
}

/// 只吃触摸、不参与焦点：输入台里的按键 / 快捷胶囊都由容器自己算光标。
private fun Modifier.tapOnly(onClick: () -> Unit): Modifier =
    this.pointerInput(Unit) { detectTapGestures { onClick() } }

/// 按住不放连续触发（退格用）：按下先执行一次，停住 320ms 后每 50ms 再来一次。
private fun Modifier.repeatOnHold(onClick: () -> Unit): Modifier = this.pointerInput(Unit) {
    awaitEachGesture {
        awaitFirstDown(requireUnconsumed = false)
        onClick()
        var held = 0L
        while (true) {
            val event = withTimeoutOrNull(50L) { awaitPointerEvent() }
            if (event == null) {
                held += 50
                if (held >= 320) onClick()
            } else {
                val change = event.changes.firstOrNull() ?: break
                if (!change.pressed) break
            }
        }
    }
}

/// 剪贴板里有字就给一颗「粘贴」；电视上一般是手机投屏 / 蓝牙键盘 / adb 写进去的。
private fun readClipboard(context: android.content.Context): String? = runCatching {
    val manager = context.getSystemService(android.content.Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager
    manager.primaryClip
        ?.takeIf { it.itemCount > 0 }
        ?.getItemAt(0)
        ?.coerceToText(context)
        ?.toString()
}.getOrNull()
    ?.replace("\r", "")
    ?.replace("\n", "")
    ?.trim()
    ?.take(2048)
    ?.takeIf { it.isNotBlank() }

/// 输入台的本机偏好：每个字段的最近输入（各 3 条）+ 手机回车的自动确认开关。
internal object TvInputStore {
    private const val STORE = "luma.tv.inputs"
    private const val SEP = "\u001F"
    private const val AUTO_CONFIRM = "pref.autoConfirm"

    fun get(context: android.content.Context, key: String): List<String> {
        // 旧版本曾经把密钥 / 配对码也写进最近输入；读到就顺手清掉。
        if (isSensitiveKey(key)) {
            prefs(context).edit().remove("k.$key").apply()
            return emptyList()
        }
        return prefs(context)
            .getString("k.$key", "")
            .orEmpty()
            .split(SEP)
            .filter { it.isNotBlank() }
    }

    fun add(context: android.content.Context, key: String, value: String) {
        if (isSensitiveKey(key)) return
        val trimmed = value.trim()
        if (trimmed.isBlank()) return
        val next = (listOf(trimmed) + get(context, key).filter { it != trimmed }).take(3)
        prefs(context).edit().putString("k.$key", next.joinToString(SEP)).apply()
    }

    private fun isSensitiveKey(key: String): Boolean =
        key.startsWith("scrape.") || key == "pair.code"

    /// 手机按回车是否让电视直接「完成」。默认开：少一步遥控器操作。
    fun autoConfirm(context: android.content.Context): Boolean =
        prefs(context).getBoolean(AUTO_CONFIRM, true)

    fun setAutoConfirm(context: android.content.Context, on: Boolean) {
        prefs(context).edit().putBoolean(AUTO_CONFIRM, on).apply()
    }

    private fun prefs(context: android.content.Context) =
        context.getSharedPreferences(STORE, android.content.Context.MODE_PRIVATE)
}