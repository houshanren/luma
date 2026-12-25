package ai.luma.android.mobile

import androidx.media3.common.Effect
import androidx.media3.effect.Contrast
import androidx.media3.effect.RgbAdjustment

/// 画质档（从 TV 端移植）：只做轻量 GL 调色，不改源、不换解码器。
///
/// - 原色：不挂任何效果，直出；
/// - 鲜艳：提饱和与对比，日景更通透；
/// - 柔和：压对比与高光，夜景 / 老片不那么刺眼；
/// - 夜间护眼：压蓝光与整体亮度，关灯看剧不刺眼。
enum class PictureTone(val label: String, val hint: String) {
    Natural("原色", "不做调色，按源直出"),
    Vivid("鲜艳", "对比与饱和度略高，画面更通透"),
    Soft("柔和", "压一点对比与高光，夜景不刺眼"),
    Night("夜间护眼", "压蓝光与亮度，关灯看更舒服"),
}

object PictureToneEffect {

    /// 档位 → 渲染链。原色返回空列表，播放器会跳过 GL 处理。
    fun effects(tone: PictureTone): List<Effect> = when (tone) {
        PictureTone.Natural -> emptyList()
        PictureTone.Vivid -> listOf(
            RgbAdjustment.Builder()
                .setRedScale(1.06f)
                .setGreenScale(1.03f)
                .setBlueScale(0.98f)
                .build(),
            Contrast(1.05f),
        )
        PictureTone.Soft -> listOf(
            RgbAdjustment.Builder()
                .setRedScale(1.02f)
                .setGreenScale(1.00f)
                .setBlueScale(0.97f)
                .build(),
            Contrast(0.94f),
        )
        PictureTone.Night -> listOf(
            RgbAdjustment.Builder()
                .setRedScale(0.94f)
                .setGreenScale(0.92f)
                .setBlueScale(0.72f)
                .build(),
            Contrast(0.90f),
        )
    }
}