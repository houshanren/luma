package ai.luma.android.tv

/// 退出页：只问一句。默认落在「返回」，真要退出得自己移过去按确定。

import ai.luma.android.tv.theme.TvPalette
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
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

@Composable
internal fun TvExitCurtain(
    palette: TvPalette,
    /// 下次打开会落回哪里：直播是台名，影院是栏目名，其它是入口名。
    resumeLabel: String,
    remember: Boolean,
    onCancel: () -> Unit,
    onConfirm: () -> Unit,
) {
    val cancelFocus = remember { FocusRequester() }
    val confirmFocus = remember { FocusRequester() }

    // 默认落在「返回」上：遥控器一按就退不出去，必须主动移过去选「退出」。
    LaunchedEffect(Unit) {
        kotlinx.coroutines.delay(80)
        runCatching { cancelFocus.requestFocus() }
    }

    Box(
        Modifier
            .fillMaxSize()
            .background(Color(0xF20A0B0E)),
        contentAlignment = Alignment.Center,
    ) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Text("拾光", fontSize = 12.sp, letterSpacing = 7.sp, color = palette.accent)
            Spacer(Modifier.height(14.dp))
            Text("要离开拾光吗？", fontSize = 30.sp, fontWeight = FontWeight.Bold, color = Color.White)
            Text(
                if (remember) "下次打开回到 $resumeLabel" else "下次从入口页开始",
                fontSize = 10.5.sp,
                color = Color(0x99FFFFFF),
                modifier = Modifier.padding(top = 8.dp),
            )
            Text(
                "正在播放的会停止；上次的台、影院哪部片与停在哪一张都会记住",
                fontSize = 9.5.sp,
                color = Color(0x66FFFFFF),
                modifier = Modifier.padding(top = 6.dp),
            )
            Spacer(Modifier.height(24.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                ExitAction(
                    label = "继续使用",
                    primary = false,
                    palette = palette,
                    focusRequester = cancelFocus,
                    onLeft = { confirmFocus.requestFocus() },
                    onRight = { confirmFocus.requestFocus() },
                    onClick = onCancel,
                )
                ExitAction(
                    label = "确定退出",
                    primary = true,
                    palette = palette,
                    focusRequester = confirmFocus,
                    onLeft = { cancelFocus.requestFocus() },
                    onRight = { cancelFocus.requestFocus() },
                    onClick = onConfirm,
                )
            }
            Spacer(Modifier.height(14.dp))
            Text("← → 选择 · OK 确认 · 返回 继续留在拾光", fontSize = 9.sp, color = Color(0x66FFFFFF))
        }
    }
}

@Composable
private fun ExitAction(
    label: String,
    primary: Boolean,
    palette: TvPalette,
    focusRequester: FocusRequester,
    onLeft: () -> Unit,
    onRight: () -> Unit,
    onClick: () -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    Box(
        Modifier
            .width(190.dp)
            .height(52.dp)
            .focusRequester(focusRequester)
            .onFocusChanged { focused = it.isFocused }
            .onPreviewKeyEvent { event ->
                if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                when (event.key) {
                    // 这台遥控器上 clickable 不接 OK 键：必须自己认，否则「确定退出」是假的。
                    Key.DirectionCenter, Key.Enter -> {
                        onClick()
                        true
                    }

                    Key.DirectionLeft -> {
                        onLeft()
                        true
                    }

                    Key.DirectionRight -> {
                        onRight()
                        true
                    }

                    else -> false
                }
            }
            .focusable()
            .clip(RoundedCornerShape(12.dp))
            .background(if (primary) palette.accent else Color(0x14FFFFFF))
            .border(
                width = if (focused) 3.dp else 1.dp,
                color = when {
                    focused -> Color.White
                    primary -> Color.Transparent
                    else -> Color(0x4DFFFFFF)
                },
                shape = RoundedCornerShape(12.dp),
            )
            .clickable(
                indication = null,
                interactionSource = remember { MutableInteractionSource() },
            ) { onClick() },
        contentAlignment = Alignment.Center,
    ) {
        Text(
            label,
            fontSize = 14.sp,
            fontWeight = FontWeight.SemiBold,
            color = if (primary) palette.accentInk else Color.White,
        )
    }
}