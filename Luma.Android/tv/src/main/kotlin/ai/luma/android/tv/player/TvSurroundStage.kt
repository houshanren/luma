package ai.luma.android.tv.player

import ai.luma.android.tv.theme.TvPalette
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlin.math.cos
import kotlin.math.min
import kotlin.math.sin

/// 5.1 摆位：一间从沙发往前看的客厅，按真实家具比例画。
///
/// 电视 16:9 立在短电视柜上；中置横放压在上沿；低音炮是正方形，落地在柜子右侧；
/// 前后四只都是同款书架箱。原声只有电视在响；上混六只逐个亮；对白增强把中置抬起来。
@Composable
fun TvMatchSurroundStage(
    palette: TvPalette,
    mode: TvSoundMode,
    compareOff: Boolean = false,
    compact: Boolean = false,
    /// 四个听感增强：开了哪一项，房间里就长驻一个对应的记号。
    tweaks: TvSoundTweaks = TvSoundTweaks(),
    modifier: Modifier = Modifier,
) {
    val effective = if (compareOff) TvSoundMode.Native else mode
    val active = effective != TvSoundMode.Native
    val dialogue = effective == TvSoundMode.Dialogue
    // 声道分组：原声只有电视在响；5.1 六只各就各位；对白增强只抬中置，其余压暗。
    val upmix = effective == TvSoundMode.Upmix51

    // 换档后跑一遍 0.8 秒的「摆位演示」：声波从电视扩散出去，中置、低音、环绕依次亮起。
    // 只在这一屏做，进页面看一次就够，不常驻循环。
    val demo = remember { Animatable(1f) }
    LaunchedEffect(effective) {
        demo.snapTo(0f)
        demo.animateTo(1f, tween(800, easing = LinearEasing))
    }
    // 量化成 4 档：整间客厅一帧一重组太重，按 0.2s 一步走。
    val demoStep by remember { derivedStateOf { (demo.value * 4f).toInt().coerceIn(0, 4) } }

    val transition = rememberInfiniteTransition(label = "living")
    // 一只慢呼吸，用来让「亮着的音箱」有生命感，而不是死图标。
    val breath by transition.animateFloat(
        initialValue = 0.62f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(tween(2_400, easing = LinearEasing), RepeatMode.Reverse),
        label = "livingBreath",
    )
    // 低音增强时 SW 的低频脉动：比呼吸快一档，像真的在推空气。
    val bassPulse by transition.animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(tween(760, easing = LinearEasing), RepeatMode.Restart),
        label = "bassPulse",
    )

    BoxWithConstraints(
        modifier
            .clip(RoundedCornerShape(18.dp))
            .background(
                Brush.verticalGradient(
                    listOf(
                        if (palette.dark) Color(0xFF1A1C21) else Color(0xFFF3F1EC),
                        if (palette.dark) Color(0xFF101216) else Color(0xFFE8E5DE),
                    ),
                ),
            )
            .border(1.dp, palette.line, RoundedCornerShape(18.dp)),
    ) {
        val w = maxWidth
        val h = maxHeight
        val scale = if (compact) 0.78f else 1f

        val floorY = h * 0.62f
        val bookshelfW = 42.dp * scale
        val bookshelfH = 58.dp * scale
        val centerW = 74.dp * scale
        val centerH = 24.dp * scale
        val subSize = 50.dp * scale

        // 电视严格 16:9：高度受屏高的三成、宽度受屏宽的四成四夹住，绝不拉伸。
        val tvHeight = min(h.value * 0.30f, w.value * 0.44f * 9f / 16f).dp
        val tvWidth = tvHeight * 16f / 9f
        val tvLeft = w * 0.5f - tvWidth / 2
        // 电视柜落地（四个矮脚踩在地板上），电视挂墙：
        // 中置正好塞在电视下沿与柜面之间，不再和屏幕打架。
        val cabinetHeight = h * 0.055f
        val cabinetTop = floorY - 8.dp - cabinetHeight
        val cabinetWidth = tvWidth * 1.20f
        val cabinetLeft = w * 0.5f - cabinetWidth / 2
        val tvTop = cabinetTop - centerH - 12.dp - tvHeight

        // 墙、地板、地毯、踢脚线：一间客厅的基本面。
        Canvas(Modifier.fillMaxSize()) {
            val fy = floorY.value * density
            drawRect(
                color = if (palette.dark) Color(0xFF2A2622) else Color(0xFFD8CEC0),
                topLeft = Offset(0f, fy),
                size = Size(size.width, size.height - fy),
            )
            // 踢脚线
            drawRect(
                color = if (palette.dark) Color(0xFF35302B) else Color(0xFFC9BCAA),
                topLeft = Offset(0f, fy - size.height * 0.012f),
                size = Size(size.width, size.height * 0.012f),
            )
            // 木地板缝
            repeat(5) { index ->
                val y = fy + size.height * (0.06f + index * 0.075f)
                drawLine(
                    color = if (palette.dark) Color(0x14FFFFFF) else Color(0x14000000),
                    start = Offset(0f, y),
                    end = Offset(size.width, y),
                    strokeWidth = 1f,
                )
            }
            // 地毯
            drawOval(
                color = if (palette.dark) Color(0x33FFFFFF) else Color(0x268C7B66),
                topLeft = Offset(size.width * 0.20f, size.height * 0.66f),
                size = Size(size.width * 0.60f, size.height * 0.24f),
            )
            // 电视柜：两只柜门 + 拉手 + 四个矮脚
            drawRoundRect(
                color = if (palette.dark) Color(0xFF2E2A26) else Color(0xFFB9A78F),
                topLeft = Offset(cabinetLeft.value * density, cabinetTop.value * density),
                size = Size(cabinetWidth.value * density, cabinetHeight.value * density),
                cornerRadius = CornerRadius(6f),
            )
            val doorGap = 2f * density
            drawLine(
                color = if (palette.dark) Color(0x33000000) else Color(0x33000000),
                start = Offset((cabinetLeft + cabinetWidth / 2).value * density, cabinetTop.value * density + doorGap),
                end = Offset((cabinetLeft + cabinetWidth / 2).value * density, (cabinetTop + cabinetHeight).value * density - doorGap),
                strokeWidth = 1.2f,
            )
            listOf(0.30f, 0.70f).forEach { fraction ->
                drawCircle(
                    color = if (palette.dark) Color(0xFF6E665C) else Color(0xFF8A7A64),
                    radius = 1.6f * density,
                    center = Offset(
                        (cabinetLeft + cabinetWidth * fraction).value * density,
                        (cabinetTop + cabinetHeight * 0.62f).value * density,
                    ),
                )
            }
            repeat(4) { index ->
                val x = cabinetLeft + cabinetWidth * (0.06f + index * 0.29f)
                drawRect(
                    color = if (palette.dark) Color(0xFF221F1B) else Color(0xFF9A8873),
                    topLeft = Offset(x.value * density, (cabinetTop + cabinetHeight).value * density),
                    size = Size(0.02f * cabinetWidth.value * density, 8f * density),
                )
            }
            // 右侧落地绿植
            // 绿植再往右挪一个低音炮的位置，别和 SW 挤在一起。
            val plantX = (cabinetLeft + cabinetWidth).value * density + subSize.value * density + 52f * density
            drawRoundRect(
                color = if (palette.dark) Color(0xFF3B3A33) else Color(0xFFA98F72),
                topLeft = Offset(plantX - 13f * density, fy - 26f * density),
                size = Size(26f * density, 26f * density),
                cornerRadius = CornerRadius(4f),
            )
            val leaf = if (palette.dark) Color(0xFF3F6B52) else Color(0xFF5C8A6B)
            listOf(-14f, -4f, 7f).forEachIndexed { index, dx ->
                val path = Path().apply {
                    moveTo(plantX + dx * density, fy - 26f * density)
                    quadraticBezierTo(
                        plantX + dx * 2.4f * density,
                        fy - (64f + index * 8f) * density,
                        plantX + dx * 1.2f * density,
                        fy - (92f + index * 10f) * density,
                    )
                    quadraticBezierTo(
                        plantX + dx * 0.4f * density,
                        fy - (60f + index * 8f) * density,
                        plantX + dx * density,
                        fy - 26f * density,
                    )
                }
                drawPath(path, leaf.copy(alpha = 0.85f))
            }
            // FL / FR 的落地脚架：细杆 + 圆底盘，从标签下方一直落到地板。
            val standTop = (tvTop + tvHeight * 0.12f).value * density +
                bookshelfH.value * density + 20f * density
            listOf(tvLeft - bookshelfW - 10.dp * scale, tvLeft + tvWidth + 10.dp * scale).forEach { left ->
                val standX = (left + bookshelfW / 2 + 7.dp).value * density
                drawLine(
                    color = if (palette.dark) Color(0xFF4A443C) else Color(0xFF8A7A64),
                    start = Offset(standX, standTop),
                    end = Offset(standX, fy - 2f * density),
                    strokeWidth = 2f * density,
                )
                drawOval(
                    color = if (palette.dark) Color(0xFF3A352E) else Color(0xFF9A8873),
                    topLeft = Offset(standX - 10f * density, fy - 5f * density),
                    size = Size(20f * density, 5f * density),
                )
            }
            // 左侧落地灯：细杆 + 梯形灯罩 + 一点暖光
            val lampX = (cabinetLeft - 92.dp).value * density
            drawLine(
                color = if (palette.dark) Color(0xFF5A534A) else Color(0xFF8A7A64),
                start = Offset(lampX, fy - 4f * density),
                end = Offset(lampX, fy - 94f * density),
                strokeWidth = 2f * density,
            )
            drawOval(
                color = if (palette.dark) Color(0xFF3A352E) else Color(0xFF9A8873),
                topLeft = Offset(lampX - 10f * density, fy - 5f * density),
                size = Size(20f * density, 5f * density),
            )
            drawCircle(
                color = Color(0x2EFFD79A),
                radius = 34f * density,
                center = Offset(lampX, fy - 100f * density),
            )
            val shade = Path().apply {
                moveTo(lampX - 20f * density, fy - 92f * density)
                lineTo(lampX + 20f * density, fy - 92f * density)
                lineTo(lampX + 12f * density, fy - 114f * density)
                lineTo(lampX - 12f * density, fy - 114f * density)
                close()
            }
            drawPath(shade, if (palette.dark) Color(0xFF6B6157) else Color(0xFFEBDCC2))
            drawLine(
                color = if (palette.dark) Color(0x33FFFFFF) else Color(0x33000000),
                start = Offset(lampX - 20f * density, fy - 92f * density),
                end = Offset(lampX + 20f * density, fy - 92f * density),
                strokeWidth = 1f * density,
            )
        }

        // 夜间模式：整间屋子压暗，只留电视、音箱与标记的光。
        if (tweaks.night) {
            Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.24f)))
        }

        // 电视：16:9 的暗屏 + 一点斜向反光，不画界面。
        Box(
            Modifier
                .offset(x = tvLeft, y = tvTop)
                .width(tvWidth)
                .height(tvHeight)
                .clip(RoundedCornerShape(6.dp))
                .background(Brush.verticalGradient(listOf(Color(0xFF15181D), Color(0xFF07090C))))
                .border(1.dp, if (palette.dark) Color(0xFF343A42) else Color(0xFF2A2E35), RoundedCornerShape(6.dp)),
        ) {
            Canvas(Modifier.fillMaxSize()) {
                drawLine(
                    color = Color.White.copy(alpha = 0.06f),
                    start = Offset(0f, size.height * 0.18f),
                    end = Offset(size.width * 0.52f, 0f),
                    strokeWidth = size.height * 0.10f,
                )
            }
            // 原声：电视自己就是左 / 中 / 右三只喇叭，屏幕下沿把这三只点出来。
            if (!active) {
                Column(
                    Modifier.align(Alignment.BottomCenter).padding(bottom = 6.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        listOf("L", "C", "R").forEachIndexed { index, label ->
                            if (index > 0) Spacer(Modifier.width(5.dp))
                            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                                Box(
                                    Modifier
                                        .width(tvWidth * 0.13f)
                                        .height(2.5.dp)
                                        .clip(RoundedCornerShape(999.dp))
                                        .background(palette.accent.copy(alpha = 0.92f)),
                                )
                                Text(
                                    label,
                                    fontSize = 6.sp,
                                    fontWeight = FontWeight.Bold,
                                    color = palette.accent.copy(alpha = 0.85f),
                                    modifier = Modifier.padding(top = 1.dp),
                                )
                            }
                        }
                    }
                }
            }
        }

        // 电视在响：屏幕上压一层随档位变化的声场光，演示时声波也从这儿出发。
        if (demoStep >= 1) {
            Box(
                Modifier
                    .offset(x = tvLeft, y = tvTop)
                    .width(tvWidth)
                    .height(tvHeight)
                    .clip(RoundedCornerShape(6.dp))
                    .background(
                        Brush.radialGradient(
                            listOf(
                                palette.accent.copy(
                                    alpha = when {
                                        !active -> 0.30f
                                        dialogue -> 0.10f
                                        else -> 0.28f
                                    },
                                ),
                                Color.Transparent,
                            ),
                        ),
                    ),
            )
        }
        // 摆位演示：声波一圈圈从电视推出去，1.4 秒后消失。
        // 动画值只在绘制阶段读，不会把整间客厅卷进重组。
        Canvas(Modifier.fillMaxSize()) {
            val p = demo.value
            if (p >= 1f) return@Canvas
            val cx = (w * 0.5f).toPx()
            val cy = (tvTop + tvHeight * 0.5f).toPx()
            val maxR = size.width * 0.40f
            repeat(3) { index ->
                val phase = p * 1.5f - index * 0.16f
                if (phase <= 0f || phase >= 1f) return@repeat
                drawCircle(
                    color = palette.accent.copy(alpha = (1f - phase) * 0.55f),
                    radius = maxR * phase,
                    center = Offset(cx, cy),
                    style = Stroke(width = 3f),
                )
            }
        }

        // 沙发：靠背 + 两个坐垫 + 扶手，底部正中。
        Canvas(
            Modifier
                .align(Alignment.BottomCenter)
                .padding(bottom = h * 0.015f)
                .width(w * 0.42f)
                .height(h * 0.21f),
        ) {
            val couch = if (palette.dark) Color(0xFF3A3630) else Color(0xFF9E8C74)
            val cushion = if (palette.dark) Color(0xFF46413A) else Color(0xFFB3A08A)
            drawRoundRect(
                color = couch,
                topLeft = Offset(0f, size.height * 0.30f),
                size = Size(size.width, size.height * 0.46f),
                cornerRadius = CornerRadius(8f),
            )
            drawRoundRect(
                color = couch,
                topLeft = Offset(0f, 0f),
                size = Size(size.width * 0.13f, size.height * 0.76f),
                cornerRadius = CornerRadius(6f),
            )
            drawRoundRect(
                color = couch,
                topLeft = Offset(size.width * 0.87f, 0f),
                size = Size(size.width * 0.13f, size.height * 0.76f),
                cornerRadius = CornerRadius(6f),
            )
            repeat(2) { index ->
                drawRoundRect(
                    color = cushion,
                    topLeft = Offset(size.width * (0.16f + index * 0.35f), size.height * 0.34f),
                    size = Size(size.width * 0.30f, size.height * 0.30f),
                    cornerRadius = CornerRadius(6f),
                )
            }
        }

        // 茶几
        Canvas(
            Modifier
                .align(Alignment.BottomCenter)
                .padding(bottom = h * 0.205f)
                .width(w * 0.24f)
                .height(h * 0.055f),
        ) {
            drawRoundRect(
                color = if (palette.dark) Color(0xFF3C3730) else Color(0xFFA8957C),
                cornerRadius = CornerRadius(4f),
            )
            drawRoundRect(
                color = if (palette.dark) Color(0xFF2A2621) else Color(0xFF8E7A62),
                topLeft = Offset(size.width * 0.04f, size.height * 0.62f),
                size = Size(size.width * 0.92f, size.height * 0.2f),
                cornerRadius = CornerRadius(2f),
            )
        }

        // 顶部一行状态：只留一句。
        Text(
            when {
                compareOff -> "5.1 · 已关闭增强"
                dialogue -> "5.1 · 中置抬高 · 人声贴脸"
                active -> "5.1 · 六只各就各位"
                else -> "原声 · 电视左中右三只喇叭在响"
            },
            fontSize = if (compact) 8.sp else 9.sp,
            fontWeight = FontWeight.SemiBold,
            color = if (active) palette.accent else palette.text3,
            modifier = Modifier.padding(start = 12.dp, top = 8.dp),
        )

        // FL / FR：电视两侧的书架箱
        SpeakerCrate(
            label = "FL",
            lit = upmix && demoStep >= 2,
            glow = breath,
            tint = palette.accent,
            palette = palette,
            cabinetSpec = bookshelfW to bookshelfH,
            modifier = Modifier.offset(x = tvLeft - bookshelfW - 10.dp * scale, y = tvTop + tvHeight * 0.12f),
        )
        SpeakerCrate(
            label = "FR",
            lit = upmix && demoStep >= 2,
            glow = breath,
            tint = palette.accent,
            palette = palette,
            cabinetSpec = bookshelfW to bookshelfH,
            modifier = Modifier.offset(x = tvLeft + tvWidth + 10.dp * scale, y = tvTop + tvHeight * 0.12f),
        )
        // C：横放，压在电视柜上沿（对白增强时再抬高一点）；标签放右侧，免得压到柜面
        SpeakerCrate(
            label = "C",
            lit = active && demoStep >= 1,
            glow = breath,
            tint = palette.accent,
            palette = palette,
            cabinetSpec = centerW to centerH,
            horizontal = true,
            labelRight = true,
            modifier = Modifier.offset(
                x = w * 0.5f - centerW / 2 - 7.dp,
                y = cabinetTop - centerH - (if (dialogue) 6.dp else 0.dp),
            ),
        )
        // SW：正方形，落地站在电视柜右侧
        SpeakerCrate(
            label = "SW",
            lit = upmix && demoStep >= 3,
            glow = breath,
            tint = palette.accent,
            palette = palette,
            cabinetSpec = subSize to subSize,
            subwoofer = true,
            modifier = Modifier.offset(
                x = cabinetLeft + cabinetWidth + 8.dp * scale,
                y = floorY - subSize,
            ),
        )
        // SL / SR：沙发两侧偏后
        SpeakerCrate(
            label = "SL",
            lit = upmix && demoStep >= 4,
            glow = breath,
            tint = palette.accent,
            palette = palette,
            cabinetSpec = bookshelfW to bookshelfH,
            modifier = Modifier.offset(x = w * 0.07f - bookshelfW / 2, y = h * 0.66f),
        )
        SpeakerCrate(
            label = "SR",
            lit = upmix && demoStep >= 4,
            glow = breath,
            tint = palette.accent,
            palette = palette,
            cabinetSpec = bookshelfW to bookshelfH,
            modifier = Modifier.offset(x = w * 0.93f - bookshelfW / 2, y = h * 0.66f),
        )
        // 标记层：四个增强各留一个常驻记号，对白增强额外画人声波纹与波形线。
        Canvas(Modifier.fillMaxSize()) {
            val tau = 6.2831855f
            // 低音增强：SW 外圈低频脉动，像低音炮在推空气。
            if (tweaks.bass) {
                val cx = (cabinetLeft + cabinetWidth + 8.dp * scale + subSize / 2).toPx()
                val cy = (floorY - subSize / 2).toPx()
                drawCircle(
                    color = palette.accent.copy(alpha = (1f - bassPulse) * 0.35f),
                    radius = subSize.toPx() * (0.55f + 0.55f * bassPulse),
                    center = Offset(cx, cy),
                    style = Stroke(width = 2f),
                )
            }
            // 响度均衡：FL / FR 头顶两条一样长的电平线——一样长＝已经被拉平。
            if (tweaks.loudness) {
                listOf(
                    tvLeft - bookshelfW - 10.dp * scale,
                    tvLeft + tvWidth + 10.dp * scale,
                ).forEach { left ->
                    val y = (tvTop + tvHeight * 0.12f - 7.dp).toPx()
                    drawLine(
                        color = palette.accent.copy(alpha = 0.6f + 0.4f * breath),
                        start = Offset(left.toPx(), y),
                        end = Offset((left + bookshelfW).toPx(), y),
                        strokeWidth = 3f,
                    )
                }
            }
            // 轻声也听得清：中置右上角一颗小灯泡，带一圈光晕与六道短光。
            if (tweaks.speech) {
                val cx = (w * 0.5f + centerW * 0.62f).toPx()
                val cy = (cabinetTop - centerH - 16.dp).toPx()
                val glow = 0.35f + 0.65f * breath
                drawCircle(
                    brush = Brush.radialGradient(
                        listOf(palette.accent.copy(alpha = 0.28f * glow), Color.Transparent),
                        center = Offset(cx, cy),
                        radius = 14.dp.toPx(),
                    ),
                    radius = 14.dp.toPx(),
                    center = Offset(cx, cy),
                )
                drawCircle(palette.accent.copy(alpha = 0.9f), radius = 3.dp.toPx(), center = Offset(cx, cy))
                repeat(6) { index ->
                    val ang = index * (tau / 6f)
                    val inner = 6.dp.toPx()
                    val outer = (9f + 3f * breath) * density
                    drawLine(
                        color = palette.accent.copy(alpha = 0.7f * glow),
                        start = Offset(cx + cos(ang) * inner, cy + sin(ang) * inner),
                        end = Offset(cx + cos(ang) * outer, cy + sin(ang) * outer),
                        strokeWidth = 1.6f,
                    )
                }
            }
            // 对白增强：中置往上打光晕 + 三层扩散弧 + 一条人声波形线（振幅随「说话」起伏）。
            if (dialogue) {
                val cx = (w * 0.5f).toPx()
                val cy = (cabinetTop - centerH / 2 - 6.dp).toPx()
                val pulse = 0.45f + 0.55f * breath
                drawCircle(
                    brush = Brush.radialGradient(
                        listOf(palette.accent.copy(alpha = 0.26f * pulse), Color.Transparent),
                        center = Offset(cx, cy),
                        radius = 64.dp.toPx() * scale,
                    ),
                    radius = 64.dp.toPx() * scale,
                    center = Offset(cx, cy),
                )
                repeat(3) { index ->
                    val r = (18f + index * 15f + 7f * breath) * density * scale
                    drawArc(
                        color = palette.accent.copy(alpha = (0.42f - index * 0.11f) * pulse),
                        startAngle = 205f,
                        sweepAngle = 130f,
                        useCenter = false,
                        topLeft = Offset(cx - r, cy - r),
                        size = Size(r * 2f, r * 2f),
                        style = Stroke(width = 2f),
                    )
                }
                // 人声波形线：40 段折线，两端收窄，振幅跟着呼吸起伏。
                val half = 46.dp.toPx() * scale
                val baseY = cy - 30.dp.toPx() * scale
                val amp = 7.dp.toPx() * scale * (0.35f + 0.65f * breath)
                val path = Path()
                val steps = 40
                for (i in 0..steps) {
                    val f = i / steps.toFloat()
                    val x = cx - half + 2f * half * f
                    val env = sin(f * 3.14159f)
                    val y = baseY - sin(f * tau * 2.2f + breath * tau) * amp * env
                    if (i == 0) path.moveTo(x, y) else path.lineTo(x, y)
                }
                drawPath(
                    path,
                    color = palette.accent.copy(alpha = 0.55f + 0.35f * breath),
                    style = Stroke(width = 2f),
                )
            }
        }
    }
}

/// 一只音箱：书架箱竖放 / 中置横放 / 低音炮正方形，形状本身就说明用途。
@Composable
private fun SpeakerCrate(
    label: String,
    lit: Boolean,
    glow: Float,
    tint: Color,
    palette: TvPalette,
    cabinetSpec: Pair<androidx.compose.ui.unit.Dp, androidx.compose.ui.unit.Dp>,
    modifier: Modifier,
    horizontal: Boolean = false,
    subwoofer: Boolean = false,
    labelRight: Boolean = false,
) {
    val (crateWidth, crateHeight) = cabinetSpec
    val body: @Composable () -> Unit = {
        Box(
            Modifier
                .size(width = crateWidth, height = crateHeight)
                .clip(RoundedCornerShape(4.dp))
                .background(
                    when {
                        !lit -> palette.surface3
                        subwoofer -> tint.copy(alpha = 0.92f)
                        else -> tint.copy(alpha = 0.80f)
                    },
                )
                .border(
                    width = if (lit) 1.2.dp else 1.dp,
                    color = if (lit) tint.copy(alpha = 0.35f + 0.65f * glow) else palette.lineStrong,
                    shape = RoundedCornerShape(4.dp),
                ),
            contentAlignment = Alignment.Center,
        ) {
            Canvas(Modifier.fillMaxSize().padding(5.dp)) {
                val ink = if (lit) palette.accentInk.copy(alpha = 0.92f) else palette.text3.copy(alpha = 0.55f)
                when {
                    horizontal -> {
                        // 中置：两只中低音夹一只高音
                        val r = size.height * 0.30f
                        drawCircle(ink, radius = r, center = Offset(size.width * 0.22f, size.height * 0.5f))
                        drawCircle(ink, radius = r, center = Offset(size.width * 0.78f, size.height * 0.5f))
                        drawCircle(ink.copy(alpha = 0.75f), radius = r * 0.55f, center = Offset(size.width * 0.5f, size.height * 0.5f))
                    }

                    subwoofer -> {
                        // 低音炮：一个大口径 + 下方倒相孔
                        drawCircle(ink, radius = size.minDimension * 0.31f, center = Offset(size.width * 0.5f, size.height * 0.42f))
                        drawCircle(
                            ink.copy(alpha = 0.55f),
                            radius = size.minDimension * 0.31f,
                            center = Offset(size.width * 0.5f, size.height * 0.42f),
                            style = Stroke(width = 1.4f),
                        )
                        drawRoundRect(
                            color = ink.copy(alpha = 0.4f),
                            topLeft = Offset(size.width * 0.3f, size.height * 0.80f),
                            size = Size(size.width * 0.4f, size.height * 0.09f),
                            cornerRadius = CornerRadius(2f),
                        )
                    }

                    else -> {
                        // 书架箱：高音 + 中低音 + 底下一道倒相孔
                        drawCircle(ink.copy(alpha = 0.85f), radius = size.minDimension * 0.15f, center = Offset(size.width * 0.5f, size.height * 0.22f))
                        drawCircle(ink, radius = size.minDimension * 0.27f, center = Offset(size.width * 0.5f, size.height * 0.60f))
                        drawRect(
                            color = ink.copy(alpha = 0.35f),
                            topLeft = Offset(size.width * 0.3f, size.height * 0.88f),
                            size = Size(size.width * 0.4f, size.height * 0.05f),
                        )
                    }
                }
            }
        }
    }
    val caption: @Composable () -> Unit = {
        Text(
            label,
            fontSize = 8.sp,
            fontWeight = FontWeight.Bold,
            color = if (lit) tint else palette.text3,
            textAlign = TextAlign.Center,
            maxLines = 1,
        )
    }

    if (labelRight) {
        Row(modifier = modifier, verticalAlignment = Alignment.CenterVertically) {
            body()
            Spacer(Modifier.width(4.dp))
            caption()
        }
    } else {
        Column(
            modifier = modifier.width(crateWidth + 14.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            body()
            Spacer(Modifier.height(2.dp))
            caption()
        }
    }
}