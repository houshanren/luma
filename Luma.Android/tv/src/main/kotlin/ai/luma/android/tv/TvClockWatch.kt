package ai.luma.android.tv

/// 时钟哨兵：Z9X 这类 2019 年固件的 RTC 不保电，断电后系统时间会退回 2018-04-09。
/// 时钟一丢，2020 年后签发的根证书全部被判「尚未生效」，HTTPS 直播源无论补多少张证书
/// 都报 Unacceptable certificate。冷启动时在根组合查一次；提示页存活期间每 2 秒复查，
/// 系统校时后自动收起。提示页放进独立窗口（Dialog），按键不会漏到下面的直播里。

import ai.luma.android.tv.theme.TvPalette
import android.content.Context
import android.content.Intent
import android.provider.Settings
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
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import kotlinx.coroutines.delay

/// 补进来的根证书最早是 2019–2024 年签发，系统时间早于这一档就必然判「尚未生效」。
internal const val CLOCK_EARLIEST_YEAR = 2024

internal fun deviceClockBehind(): Boolean =
    Instant.now().atZone(ZoneId.systemDefault()).year < CLOCK_EARLIEST_YEAR

internal fun deviceClockLabel(): String =
    Instant.now().atZone(ZoneId.systemDefault())
        .format(DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm"))

/// 部分电视固件裁掉了日期设置页，退回到系统设置首页。
internal fun openDeviceTimeSettings(context: Context) {
    val opened = runCatching {
        context.startActivity(
            Intent(Settings.ACTION_DATE_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        )
    }.isSuccess
    if (opened) return
    runCatching {
        context.startActivity(
            Intent(Settings.ACTION_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        )
    }
}

@Composable
internal fun TvClockCurtain(
    palette: TvPalette,
    clockLabel: String,
    onOpenSettings: () -> Unit,
    onClockFixed: () -> Unit,
    onDismiss: () -> Unit,
) {
    val openFocus = remember { FocusRequester() }
    val dismissFocus = remember { FocusRequester() }

    // 默认落在「打开时间设置」上：这是唯一能让证书校验恢复正常的动作。
    LaunchedEffect(Unit) {
        delay(160)
        runCatching { openFocus.requestFocus() }
    }
    // 用户去系统设置校时后回到 App，不需要重进：复查到时间正常就自己收起。
    LaunchedEffect(Unit) {
        while (true) {
            delay(2000)
            if (!deviceClockBehind()) {
                onClockFixed()
                return@LaunchedEffect
            }
        }
    }

    Box(
        Modifier
            .fillMaxSize()
            .background(Color(0xF20A0B0E)),
        contentAlignment = Alignment.Center,
    ) {
        Column(
            Modifier.width(620.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Text("拾光", fontSize = 12.sp, letterSpacing = 7.sp, color = palette.accent)
            Spacer(Modifier.height(18.dp))
            Text("设备时间不对", fontSize = 34.sp, fontWeight = FontWeight.Bold, color = Color.White)
            Text(
                "系统时间停在 $clockLabel",
                fontSize = 11.sp,
                color = palette.danger,
                modifier = Modifier.padding(top = 8.dp),
            )
            Spacer(Modifier.height(22.dp))
            Text(
                "2020 年后签发的根证书会被判定「尚未生效」，HTTPS 直播源一律握手失败，" +
                    "报 Unacceptable certificate —— 补多少张证书都没用。先校准时间，再看源。",
                fontSize = 12.sp,
                lineHeight = 20.sp,
                textAlign = TextAlign.Center,
                color = Color(0xCCFFFFFF),
            )
            Spacer(Modifier.height(20.dp))
            Text(
                "系统设置 → 日期与时间 → 自动确定时间",
                fontSize = 11.sp,
                fontWeight = FontWeight.Medium,
                color = Color(0xE6FFFFFF),
            )
            Spacer(Modifier.height(6.dp))
            Text(
                "adb shell settings put global auto_time 1",
                fontSize = 10.5.sp,
                fontFamily = FontFamily.Monospace,
                color = Color(0x80FFFFFF),
                modifier = Modifier.padding(top = 2.dp),
            )
            Spacer(Modifier.height(28.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                ClockAction(
                    label = "稍后",
                    primary = false,
                    palette = palette,
                    focusRequester = dismissFocus,
                    onClick = onDismiss,
                )
                ClockAction(
                    label = "打开时间设置",
                    primary = true,
                    palette = palette,
                    focusRequester = openFocus,
                    onClick = onOpenSettings,
                )
            }
        }
    }
}

@Composable
private fun ClockAction(
    label: String,
    primary: Boolean,
    palette: TvPalette,
    focusRequester: FocusRequester,
    onClick: () -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    val base = Modifier
        .width(if (primary) 190.dp else 150.dp)
        .focusRequester(focusRequester)
        .onFocusChanged { focused = it.isFocused }
        .focusable()
        .clip(RoundedCornerShape(10.dp))
        .background(if (primary) palette.accent else Color.Transparent)
        .border(
            width = if (focused) 2.dp else 1.dp,
            color = when {
                focused -> Color.White
                primary -> Color.Transparent
                else -> Color(0x4DFFFFFF)
            },
            shape = RoundedCornerShape(10.dp),
        )
        .clickable(
            indication = null,
            interactionSource = remember { MutableInteractionSource() },
        ) { onClick() }
        .padding(vertical = 11.dp)
    Box(base, contentAlignment = Alignment.Center) {
        Text(
            label,
            fontSize = 13.sp,
            fontWeight = FontWeight.SemiBold,
            color = if (primary) palette.accentInk else Color.White,
        )
    }
}