package ai.luma.android.tv.theme

import ai.luma.android.tv.data.*
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color

/// TV 端色板：浅色是默认（用户口径），深色仍是影院暗房；
/// 强调色只换高光与焦点环，不换底色，保证深浅切换时层级不漂。
data class TvPalette(
    val dark: Boolean,
    val bg: Color,
    val surface: Color,
    val surface2: Color,
    val surface3: Color,
    val text: Color,
    val text2: Color,
    val text3: Color,
    val line: Color,
    val lineStrong: Color,
    val accent: Color,
    val accentSoft: Color,
    val accentInk: Color,
    val danger: Color,
    val ok: Color,
)

val LocalTvPalette = staticCompositionLocalOf { tvPalette(dark = false, accent = TvAccent.Blue) }

/// 12 档强调色在深 / 浅两种底色下的取值。深色提亮、浅色压深，保证对比。
/// 抹茶取黄绿 88°（暮金 35° / 薄荷 165° 之间的空档），是色环上唯一还没被占的色段。
private fun accentPair(accent: TvAccent): Pair<Long, Long> = when (accent) {
    TvAccent.Blue -> 0xFF7EB0FF to 0xFF2F6FD0
    TvAccent.Matcha -> 0xFFB8D98C to 0xFF5A7D33
    TvAccent.Graphite -> 0xFFA4A9B4 to 0xFF4A4F58
    TvAccent.Indigo -> 0xFF9C9CFF to 0xFF4A4ACB
    TvAccent.Purple -> 0xFFB9A0FF to 0xFF6A4BC4
    TvAccent.Pink -> 0xFFFF9FC4 to 0xFFC2437A
    TvAccent.Wine -> 0xFFE4848C to 0xFF8C3346
    TvAccent.Orange -> 0xFFFFAE72 to 0xFFC25A22
    TvAccent.Gold -> 0xFFE8B467 to 0xFF986827
    TvAccent.Umber -> 0xFFC89A76 to 0xFF7A4A2C
    TvAccent.Mint -> 0xFF7FD1B9 to 0xFF1F7A63
    TvAccent.Custom -> 0xFF9C9CFF to 0xFF4A4ACB
}

/// 自定义色相盘：12 个跟固定强调色都不重复的调子，按色环顺序排（黄 → 青 → 蓝 → 紫 → 洋红 → 暖沙）。
/// 深浅两头错开：深海 / 深紫 走暗调，金盏 / 珊瑚 / 沙金 走高亮，剩下 7 个落在中间明度，
/// 这样即使跟上面 11 档同处一个色系，明度差也够，一眼不会认成同一个颜色。
val CUSTOM_ACCENT_HUES = listOf(
    "#F7C948", "#A9D22E", "#35C4C9", "#63B8F0", "#1E3A5F", "#5E7290",
    "#3B2A6B", "#8C6A9E", "#A78BFA", "#B23FB8", "#FF8C7A", "#D9B98C",
)

/// 电视字号的自适应系数：以 1280dp 宽为基准，0.88–1.06 之间。
/// 1080p 电视上默认就是 1.0，不再整体放大 28%；小屏自动收一点，4K 屏也不至于字贴脸。
fun adaptiveFontScale(screenWidthDp: Int): Float =
    (screenWidthDp / 1280f).coerceIn(0.88f, 1.06f)

val LocalTvFontScale = staticCompositionLocalOf { 1f }

/// `#RRGGBB` → Color；解析失败返回 null，由调用方回落。
fun parseHexColor(text: String): Color? {
    val raw = text.trim().removePrefix("#")
    if (raw.length != 6) return null
    val value = raw.toLongOrNull(16) ?: return null
    return Color(0xFF000000L or value)
}

private fun Color.mix(other: Color, amount: Float): Color = Color(
    red = red + (other.red - red) * amount,
    green = green + (other.green - green) * amount,
    blue = blue + (other.blue - blue) * amount,
    alpha = 1f,
)

/// 自定义色的两种用法：深色底上往白里提，浅色底上往黑里压。
fun customAccentPair(hex: String): Pair<Color, Color> {
    val base = parseHexColor(hex) ?: Color(0xFF5E7290)
    return base.mix(Color.White, 0.42f) to base.mix(Color.Black, 0.18f)
}

fun accentSwatch(dark: Boolean, accent: TvAccent, customHex: String = "#5E7290"): Color {
    if (accent == TvAccent.Custom) {
        val (darkColor, lightColor) = customAccentPair(customHex)
        return if (dark) darkColor else lightColor
    }
    val (darkValue, lightValue) = accentPair(accent)
    return Color(if (dark) darkValue else lightValue)
}

fun tvPalette(dark: Boolean, accent: TvAccent, customHex: String = "#5E7290"): TvPalette {
    val highlight = accentSwatch(dark, accent, customHex)

    return if (dark) {
        TvPalette(
            dark = true,
            bg = Color(0xFF0B0C10),
            surface = Color(0xFF14161C),
            surface2 = Color(0xFF1C1F27),
            surface3 = Color(0xFF252932),
            text = Color(0xFFF3EFE6),
            text2 = Color(0xB3F3EFE6),
            text3 = Color(0x80F3EFE6),
            line = Color(0x14FFFFFF),
            lineStrong = Color(0x26FFFFFF),
            accent = highlight,
            accentSoft = highlight.copy(alpha = 0.16f),
            accentInk = Color(0xFF17181D),
            danger = Color(0xFFD2453F),
            ok = Color(0xFF7FD1B9),
        )
    } else {
        TvPalette(
            dark = false,
            bg = Color(0xFFFFFFFF),
            surface = Color(0xFFFFFFFF),
            surface2 = Color(0xFFF2F3F5),
            surface3 = Color(0xFFE6E8EC),
            text = Color(0xFF18181A),
            text2 = Color(0xFF5C5C60),
            text3 = Color(0xFF8A8A90),
            line = Color(0x17000000),
            lineStrong = Color(0x2A000000),
            accent = highlight,
            accentSoft = highlight.copy(alpha = 0.12f),
            accentInk = Color(0xFFFFFFFF),
            danger = Color(0xFFC4472B),
            ok = Color(0xFF1F7A63),
        )
    }
}