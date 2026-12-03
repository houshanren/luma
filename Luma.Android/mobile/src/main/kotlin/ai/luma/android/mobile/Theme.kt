package ai.luma.android.mobile

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/// 设计令牌：取值与 `Sources/LumaMobileUI/MobileTokens.swift`、`docs/design/assets/proto/base.css` 同源。
/// 手机端只用自己的这一份，不引入 iOS 的布局代码。
object Luma {
    val bg = Color(0xFFFFFFFF)
    val surface2 = Color(0xFFF4F5F7)
    val surface3 = Color(0xFFE9EBF0)
    val text = Color(0xFF14171D)
    val text2 = Color(0xFF5D6472)
    val text3 = Color(0xFF8F97A5)
    val text4 = Color(0xFFB3BAC6)
    val line = Color(0x14101419)
    val accent = Color(0xFF2F6BFF)
    val accentSoft = Color(0x172F6BFF)
    val gold = Color(0xFFE8B467)
    val ok = Color(0xFF17976A)
    val danger = Color(0xFFD2453F)
    val mediaBg = Color(0xFF0A0B0D)
    val mediaBg2 = Color(0xFF15171B)
    val mediaText = Color(0xFFF2F4F8)

    val page = 18.dp
    val titleSize = 29.sp
    val bodySize = 13.sp
    val captionSize = 11.sp
    val microSize = 9.5.sp
}