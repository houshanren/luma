package ai.luma.android.tv

/// 配对页与自绘键盘：主机地址 + 6 位配对码，键盘只移动焦点、不弹系统输入法。

import ai.luma.android.tv.data.*
import ai.luma.android.tv.input.TvInputAnchorState
import ai.luma.android.tv.input.TvInputDeck
import ai.luma.android.tv.input.TvInputKind
import ai.luma.android.tv.input.TvInputSpec
import ai.luma.android.tv.input.TvInputTier
import ai.luma.android.tv.input.rememberTvInputAnchor
import ai.luma.android.tv.input.tvInputAnchor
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
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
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
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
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
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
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
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import ai.luma.android.core.AssetSummary
import ai.luma.android.core.DeviceKind
import ai.luma.android.core.HostInfo
import ai.luma.android.core.HostSession
import ai.luma.android.core.ThumbCache
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/// 自绘按钮：始终可聚焦，禁用时点击无效果；OK 键由 `clickable` 处理。
@Composable
internal fun TvActionButton(
    label: String,
    primary: Boolean,
    enabled: Boolean = true,
    focusRequester: FocusRequester? = null,
    onClick: () -> Unit,
) {
    val palette = LocalTvPalette.current
    var focused by remember { mutableStateOf(false) }
    val background = when {
        !enabled -> palette.surface2
        primary -> palette.accent
        else -> palette.surface2
    }
    val foreground = when {
        !enabled -> palette.text3
        primary -> palette.accentInk
        else -> palette.text
    }

    Box(
        Modifier
            .then(if (focusRequester != null) Modifier.focusRequester(focusRequester) else Modifier)
            .onFocusChanged { focused = it.isFocused }
            .clip(RoundedCornerShape(9.dp))
            .background(background)
            .border(
                width = if (focused) 2.dp else 1.dp,
                color = if (focused) palette.text else Color.Transparent,
                shape = RoundedCornerShape(9.dp),
            )
            .clickable(
                indication = null,
                interactionSource = remember { MutableInteractionSource() },
            ) {
                if (enabled) onClick()
            }
            .padding(horizontal = 22.dp, vertical = 10.dp),
    ) {
        Text(label, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = foreground)
    }
}

@Composable
internal fun TvPairingPage(
    busy: Boolean,
    error: String?,
    onCancel: () -> Unit,
    onSubmit: (String, String) -> Unit,
) {
    val palette = LocalTvPalette.current
    var address by remember { mutableStateOf("") }
    var code by remember { mutableStateOf("") }
    var editing by remember { mutableStateOf<PairField?>(null) }
    val addressAnchor = rememberTvInputAnchor()
    val codeAnchor = rememberTvInputAnchor()
    val addressFocus = remember { FocusRequester() }
    val codeFocus = remember { FocusRequester() }
    val connectFocus = remember { FocusRequester() }
    val cancelFocus = remember { FocusRequester() }

    LaunchedEffect(Unit) { addressFocus.requestFocus() }

    Box(Modifier.fillMaxSize().background(palette.bg)) {
        Column(Modifier.fillMaxSize().padding(horizontal = 56.dp, vertical = 40.dp)) {
            Text("连接主机", fontSize = 26.sp, fontWeight = FontWeight.Bold, color = palette.text)
            Text(
                "输入主机地址与 6 位配对码。配对码在主机「多端访问」页生成，5 分钟内有效。",
                fontSize = 13.sp,
                color = palette.text2,
                modifier = Modifier.padding(top = 8.dp),
            )

            Spacer(Modifier.height(28.dp))
            TvTextField(
                label = "主机地址",
                value = address,
                placeholder = "192.168.1.20:8790",
                focusRequester = addressFocus,
                nextFocus = codeFocus,
                anchor = addressAnchor,
                onOpen = { editing = PairField.Address },
            )

            Spacer(Modifier.height(18.dp))
            TvTextField(
                label = "配对码",
                value = code,
                placeholder = "6 位数字",
                focusRequester = codeFocus,
                nextFocus = connectFocus,
                prevFocus = addressFocus,
                anchor = codeAnchor,
                onOpen = { editing = PairField.Code },
            )

            Text(
                error ?: "",
                fontSize = 12.sp,
                color = palette.danger,
                modifier = Modifier.padding(top = 14.dp),
            )

            Spacer(Modifier.height(26.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                TvActionButton(
                    label = if (busy) "连接中…" else "连接",
                    primary = true,
                    enabled = !busy && address.isNotBlank() && code.length == 6,
                    focusRequester = connectFocus,
                    onClick = { onSubmit(address.trim(), code) },
                )
                TvActionButton(
                    label = "取消",
                    primary = false,
                    focusRequester = cancelFocus,
                    onClick = onCancel,
                )
            }

            Spacer(Modifier.height(22.dp))
            Text(
                "OK 打开输入台 · 方向键移动 · 长串建议点输入台里的「手机」扫码输入",
                fontSize = 11.sp,
                color = palette.text3,
            )
        }

        editing?.let { target ->
            when (target) {
                PairField.Address -> TvInputDeck(
                    spec = TvInputSpec(
                        key = "pair.address",
                        title = "主机地址",
                        hint = "192.168.1.20:8790",
                        kind = TvInputKind.Address,
                        tier = TvInputTier.Wide,
                        maxLength = 40,
                        presets = listOf("192.168.", ".local", ":8790"),
                        validate = { raw ->
                            val host = cleanHost(raw)
                            when {
                                host.isBlank() -> "主机地址不能为空"
                                !host.contains('.') && !host.contains("localhost") -> "看着不像地址，检查一下"
                                else -> null
                            }
                        },
                    ),
                    initial = address,
                    anchor = addressAnchor.bounds,
                    onCancel = {
                        editing = null
                        addressFocus.requestFocus()
                    },
                    onConfirm = {
                        address = cleanHost(it)
                        editing = null
                        codeFocus.requestFocus()
                    },
                )

                PairField.Code -> TvInputDeck(
                    spec = TvInputSpec(
                        key = "pair.code",
                        title = "配对码",
                        hint = "主机「多端访问」页生成的 6 位数字",
                        kind = TvInputKind.Number,
                        tier = TvInputTier.Narrow,
                        maxLength = 6,
                        storeRecent = false,
                        validate = { if (it.length == 6) null else "配对码是 6 位数字" },
                    ),
                    initial = code,
                    anchor = codeAnchor.bounds,
                    onCancel = {
                        editing = null
                        codeFocus.requestFocus()
                    },
                    onConfirm = {
                        code = it
                        editing = null
                        // 两个字段都齐了就直接连，省一次挪到「连接」再按 OK。
                        if (address.isNotBlank() && it.length == 6) onSubmit(address.trim(), it)
                        else connectFocus.requestFocus()
                    },
                )
            }
        }
    }
}

/// 地址只留主机与端口：容错粘贴进来的 `http://`、尾部斜杠、空格。
private fun cleanHost(raw: String): String = raw.trim()
    .removePrefix("http://")
    .removePrefix("https://")
    .trimEnd('/')
    .filter { it.isLetterOrDigit() || it in ".:-" }

private enum class PairField { Address, Code }

/// 只读字段：焦点停在这里，按 OK 打开底部输入台；不再自带键盘，所以没有系统输入法可弹。
@Composable
internal fun TvTextField(
    label: String,
    value: String,
    placeholder: String,
    focusRequester: FocusRequester,
    nextFocus: FocusRequester? = null,
    prevFocus: FocusRequester? = null,
    anchor: TvInputAnchorState? = null,
    onOpen: () -> Unit,
) {
    val palette = LocalTvPalette.current
    var focused by remember { mutableStateOf(false) }

    Text(label, fontSize = 12.sp, color = palette.text2)
    Box(
        Modifier
            .padding(top = 8.dp)
            .fillMaxWidth(0.62f)
            .then(if (anchor != null) Modifier.tvInputAnchor(anchor) else Modifier)
            .onPreviewKeyEvent { event ->
                if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                when (event.key) {
                    Key.DirectionDown -> {
                        nextFocus?.requestFocus()
                        true
                    }
                    Key.DirectionUp -> {
                        val previous = prevFocus ?: return@onPreviewKeyEvent false
                        previous.requestFocus()
                        true
                    }
                    Key.DirectionCenter, Key.Enter -> {
                        onOpen()
                        true
                    }
                    else -> false
                }
            }
            .focusRequester(focusRequester)
            .focusable()
            .onFocusChanged { focused = it.isFocused }
            .clip(RoundedCornerShape(8.dp))
            .background(palette.surface)
            .border(
                width = if (focused) 2.dp else 1.dp,
                color = if (focused) palette.accent else palette.line,
                shape = RoundedCornerShape(8.dp),
            )
            .padding(horizontal = 12.dp, vertical = 13.dp),
    ) {
        Text(
            value.ifEmpty { placeholder },
            fontSize = 15.sp,
            color = if (value.isEmpty()) palette.text3 else palette.text,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}
