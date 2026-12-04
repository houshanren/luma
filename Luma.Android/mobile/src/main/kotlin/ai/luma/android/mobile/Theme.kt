package ai.luma.android.mobile

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/// 品牌色：与 `Sources/LumaMobileUI/PhoneBrand.swift` 的 `MobileBrand` 一一对应。
/// 暮金 + 余烬：底色是墨与暖黑，唯一的高光是光本身。
object MobileBrand {
    val glow = Color(0xFFFFD89D)
    val gold = Color(0xFFF2C17A)
    val amber = Color(0xFFE29862)
    val ember = Color(0xFFC7764A)

    val accentOnLight = Color(0xFF986829)
    val accentOnLightSoft = Color(0x1FBD8B44)
    val accentOnDark = Color(0xFFE8B467)
    val accentOnDarkSoft = Color(0x24E8B467)

    val ok = Color(0xFF17976A)
    val okOnDark = Color(0xFF7FD1B9)
    val warn = Color(0xFFB8791A)
    val warnOnDark = Color(0xFFE8B467)
    val danger = Color(0xFFD2453F)
}

/// 界面令牌：浅 / 深两套，取值与 `PhoneTheme` 同源（浅色纯白、深色纯黑）。
data class LumaTokens(
    val isDark: Boolean,
    val bg: Color,
    val surface: Color,
    val surface2: Color,
    val surface3: Color,
    val line: Color,
    val line2: Color,
    val text: Color,
    val text2: Color,
    val text3: Color,
    val text4: Color,
    val accent: Color,
    val accentSoft: Color,
    val ok: Color,
    val warn: Color,
    val danger: Color,
) {
    companion object {
        val Light = LumaTokens(
            isDark = false,
            bg = Color.White,
            surface = Color.White,
            surface2 = Color(0xFFF2F2F4),
            surface3 = Color(0xFFE5E5E8),
            line = Color(0x17000000),
            line2 = Color(0x26000000),
            text = Color(0xFF18181A),
            text2 = Color(0xFF5C5C60),
            text3 = Color(0xFF85858A),
            text4 = Color(0xFFADADB1),
            accent = MobileBrand.accentOnLight,
            accentSoft = MobileBrand.accentOnLightSoft,
            ok = MobileBrand.ok,
            warn = MobileBrand.warn,
            danger = MobileBrand.danger,
        )

        val Dark = LumaTokens(
            isDark = true,
            bg = Color.Black,
            surface = Color(0xFF1C1C1E),
            surface2 = Color(0xFF2C2C2E),
            surface3 = Color(0xFF3A3A3C),
            line = Color(0x14FFFFFF),
            line2 = Color(0x24FFFFFF),
            text = Color(0xFFF6F6F6),
            text2 = Color(0xB3F6F6F6),
            text3 = Color(0x80F6F6F6),
            text4 = Color(0x52F6F6F6),
            accent = MobileBrand.accentOnDark,
            accentSoft = MobileBrand.accentOnDarkSoft,
            ok = MobileBrand.okOnDark,
            warn = MobileBrand.warnOnDark,
            danger = MobileBrand.danger,
        )

        /// 媒体层：查看器 / 播放页固定深色，与系统深浅无关。
        val Media = Dark
    }
}

enum class AppearanceMode(val raw: String, val label: String, val detail: String) {
    Light("light", "浅色", "默认 · 纯白"),
    Dark("dark", "深色", "影院暗房 · 低亮环境"),
    System("system", "跟随系统", "随 Android 外观自动切换");

    companion object {
        fun of(raw: String?): AppearanceMode = entries.firstOrNull { it.raw == raw } ?: Light
    }
}

val LocalLuma = staticCompositionLocalOf { LumaTokens.Light }

object LumaType {
    val title = TextStyle(fontSize = 29.sp, fontWeight = FontWeight.Bold)
    val subTitle = TextStyle(fontSize = 25.sp, fontWeight = FontWeight.Bold)
    val h2 = TextStyle(fontSize = 19.sp, fontWeight = FontWeight.SemiBold)
    val sheetTitle = TextStyle(fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
    val section = TextStyle(fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
    val row = TextStyle(fontSize = 13.5.sp)
    val body = TextStyle(fontSize = 13.5.sp)
    val caption = TextStyle(fontSize = 11.5.sp)
    val micro = TextStyle(fontSize = 10.5.sp, fontWeight = FontWeight.SemiBold)
    val tab = TextStyle(fontSize = 10.sp, fontWeight = FontWeight.Medium)
    val serif = TextStyle(fontSize = 28.sp, fontWeight = FontWeight.Bold, fontFamily = FontFamily.Serif)
}

object LumaSpace {
    val page = 18.dp
    val gridGap = 2.dp
    val cardRadius = 13.dp
    val sheetRadius = 22.dp
}

@Composable
fun LumaTheme(mode: AppearanceMode, content: @Composable () -> Unit) {
    val dark = when (mode) {
        AppearanceMode.Light -> false
        AppearanceMode.Dark -> true
        AppearanceMode.System -> isSystemInDarkTheme()
    }
    CompositionLocalProvider(LocalLuma provides if (dark) LumaTokens.Dark else LumaTokens.Light, content = content)
}

object Luma {
    val tokens: LumaTokens
        @Composable @ReadOnlyComposable get() = LocalLuma.current
}