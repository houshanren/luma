package ai.luma.android.tv.player

/// 观感的实时预览：比例、缩放、护眼、字幕字号全部真的作用在同一幅画面上，
/// 左边看到什么，播放时就是什么。
///
/// 有正在播的直播时，底图是**从播放层抓下来的真实帧**（`TvFrameCache`）；
/// 没有播放时才退回内置样张，并在角标上写清楚，避免把样张当成实拍。

import ai.luma.android.tv.data.TvNightMode
import ai.luma.android.tv.data.TvPictureFit
import ai.luma.android.tv.data.TvPictureMode
import ai.luma.android.tv.data.TvSubtitleSize
import ai.luma.android.tv.theme.LocalTvPalette
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

@Composable
fun TvPicturePreview(
    mode: TvPictureMode,
    fit: TvPictureFit,
    scalePercent: Int,
    night: TvNightMode,
    subtitle: TvSubtitleSize,
    modifier: Modifier = Modifier,
    label: String = "正在播",
) {
    val palette = LocalTvPalette.current
    // 比例：等比保留完整画面、铺满略微裁边、裁切切得更多；再乘上用户选的缩放。
    val fitScale = when (fit) {
        TvPictureFit.Fit -> 1f
        TvPictureFit.Fill -> 1.10f
        TvPictureFit.Zoom -> 1.22f
    }
    val scale = fitScale * (scalePercent.coerceIn(80, 120) / 100f)
    // 有实拍帧就优先用它：调色、比例、护眼全部作用在真正播的画面上。
    val real = TvFrameCache.frame

    Box(
        modifier
            .clip(RoundedCornerShape(14.dp))
            .background(Color.Black)
            .border(1.dp, palette.line, RoundedCornerShape(14.dp))
            .clipToBounds(),
    ) {
        Box(
            Modifier
                .fillMaxSize()
                .graphicsLayer {
                    scaleX = scale
                    scaleY = scale
                },
        ) {
            if (real != null) {
                Image(
                    bitmap = real.asImageBitmap(),
                    contentDescription = null,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize().pictureGrade(mode),
                )
            } else {
                TvPictureSample(mode = mode, modifier = Modifier.fillMaxSize())
            }
        }

        // 夜间护眼：真实叠一层，暖光压蓝、柔暗压整体亮度。
        when (night) {
            TvNightMode.Off -> Unit
            TvNightMode.Warm -> Box(Modifier.fillMaxSize().background(Color(0x30FFB25E)))
            TvNightMode.Dim -> Box(Modifier.fillMaxSize().background(Color(0x5A000000)))
        }

        // 等比时两侧补黑边，让「完整显示」这件事看得见。
        if (fit == TvPictureFit.Fit) {
            Box(
                Modifier
                    .align(Alignment.CenterStart)
                    .fillMaxHeight()
                    .fillMaxWidth(0.032f)
                    .background(Color.Black),
            )
            Box(
                Modifier
                    .align(Alignment.CenterEnd)
                    .fillMaxHeight()
                    .fillMaxWidth(0.032f)
                    .background(Color.Black),
            )
        }

        // 字幕样本：字号真的跟设置走。
        Text(
            "这是一行字幕 · 看看大小是否合适",
            fontSize = subtitle.sp.sp,
            color = Color.White,
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .padding(bottom = 14.dp)
                .clip(RoundedCornerShape(5.dp))
                .background(Color.Black.copy(alpha = 0.45f))
                .padding(horizontal = 7.dp, vertical = 2.dp),
        )

        // 左上角角标：一眼知道现在这套参数是什么组合。
        Row(Modifier.align(Alignment.TopStart).padding(10.dp)) {
            Text(
                if (real != null) "实拍帧" else "样例画面",
                fontSize = 9.sp,
                fontWeight = FontWeight.SemiBold,
                color = Color.White.copy(alpha = 0.9f),
                modifier = Modifier
                    .clip(RoundedCornerShape(999.dp))
                    .background(Color.Black.copy(alpha = 0.42f))
                    .padding(horizontal = 8.dp, vertical = 3.dp),
            )
            Spacer(Modifier.width(6.dp))
            Text(
                "${mode.label} · ${fit.label} · ${night.label} · $scalePercent%",
                fontSize = 9.sp,
                color = Color.White.copy(alpha = 0.72f),
                modifier = Modifier
                    .clip(RoundedCornerShape(999.dp))
                    .background(Color.Black.copy(alpha = 0.32f))
                    .padding(horizontal = 8.dp, vertical = 3.dp),
            )
        }
    }
}