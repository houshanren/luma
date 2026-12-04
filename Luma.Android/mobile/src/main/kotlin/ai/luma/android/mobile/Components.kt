package ai.luma.android.mobile

import android.view.HapticFeedbackConstants
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.GridView
import androidx.compose.material.icons.filled.Movie
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.PhotoLibrary
import androidx.compose.material.icons.filled.Tv
import androidx.compose.material.icons.outlined.GridView
import androidx.compose.material.icons.outlined.Movie
import androidx.compose.material.icons.outlined.Person
import androidx.compose.material.icons.outlined.PhotoLibrary
import androidx.compose.material.icons.outlined.Tv
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import coil.request.ImageRequest
import androidx.compose.ui.platform.LocalContext
import kotlin.math.abs

/// 分段控件：文字 + 暮金短横，和 iOS `PhoneSegmented` 同一套语言。
@Composable
fun <T> LumaSegmented(
    items: List<T>,
    label: (T) -> String,
    selection: T,
    onSelect: (T) -> Unit,
    compact: Boolean = false,
    modifier: Modifier = Modifier,
) {
    val tokens = Luma.tokens
    Row(modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        items.forEach { item ->
            val active = item == selection
            Column(
                Modifier
                    .weight(1f)
                    .height(38.dp)
                    .clickable(enabled = !active) { onSelect(item) },
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.Center,
            ) {
                Text(
                    label(item),
                    fontSize = if (compact) 13.sp else 15.sp,
                    fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                    color = if (active) tokens.text else tokens.text2,
                )
                Spacer(Modifier.height(6.dp))
                Box(
                    Modifier
                        .width(if (active) 20.dp else 0.dp)
                        .height(2.dp)
                        .clip(CircleShape)
                        .background(if (active) tokens.accent else Color.Transparent),
                )
            }
        }
    }
}

/// 筛选 chip：没有底、没有描边，只有文字与选中时的一小段暮金横线。
@Composable
fun LumaChip(
    text: String,
    selected: Boolean,
    onClick: () -> Unit,
    tint: Color? = null,
    dot: Color? = null,
    tag: String? = null,
    modifier: Modifier = Modifier,
) {
    val tokens = Luma.tokens
    Column(
        modifier
            .clickable { onClick() }
            .padding(horizontal = 8.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            if (dot != null) {
                Box(
                    Modifier
                        .size(5.dp)
                        .clip(CircleShape)
                        .background(if (selected) tokens.accent else dot),
                )
                Spacer(Modifier.width(5.dp))
            }
            Text(
                text,
                fontSize = 13.5.sp,
                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                color = if (selected) tokens.text else tokens.text2,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (tag != null) {
                Spacer(Modifier.width(5.dp))
                Text(
                    tag,
                    fontSize = 9.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = if (selected) tokens.accent else tokens.text4,
                    modifier = Modifier
                        .clip(RoundedCornerShape(4.dp))
                        .background(tokens.surface3)
                        .padding(horizontal = 4.dp, vertical = 1.dp),
                )
            }
        }
        Spacer(Modifier.height(4.dp))
        Box(
            Modifier
                .width(if (selected) 16.dp else 0.dp)
                .height(2.dp)
                .clip(CircleShape)
                .background(if (selected) (tint ?: tokens.accent) else Color.Transparent),
        )
    }
}

@Composable
fun LumaCircleButton(icon: ImageVector, description: String, onClick: () -> Unit) {
    val tokens = Luma.tokens
    Box(
        Modifier
            .size(30.dp)
            .clip(CircleShape)
            .background(tokens.surface2)
            .clickable { onClick() },
        contentAlignment = Alignment.Center,
    ) {
        Icon(icon, description, tint = tokens.text2, modifier = Modifier.size(16.dp))
    }
}

@Composable
fun LumaSectionHeader(
    title: String,
    modifier: Modifier = Modifier,
    trailing: (@Composable () -> Unit)? = null,
) {
    val tokens = Luma.tokens
    Row(
        modifier
            .fillMaxWidth()
            .padding(horizontal = LumaSpace.page),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(title, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = tokens.text)
        Spacer(Modifier.weight(1f))
        trailing?.invoke()
    }
}

/// 品牌标志：六叶光圈里的一粒光。Android 用 Canvas 复刻 iOS 的 `LumaMark`。
@Composable
fun LumaMark(size: Int = 44) {
    androidx.compose.foundation.Canvas(Modifier.size(size.dp)) {
        val mini = this.size.minDimension
        val center = androidx.compose.ui.geometry.Offset(this.size.width / 2, this.size.height / 2)
        // 光晕
        drawCircle(
            brush = androidx.compose.ui.graphics.Brush.radialGradient(
                colors = listOf(MobileBrand.gold.copy(alpha = 0.30f), Color.Transparent),
                center = center,
                radius = mini * 0.52f,
            ),
            radius = mini * 0.5f,
            center = center,
        )
        // 外环
        drawCircle(
            brush = androidx.compose.ui.graphics.Brush.linearGradient(
                colors = listOf(MobileBrand.glow, MobileBrand.gold, MobileBrand.amber),
                start = androidx.compose.ui.geometry.Offset(center.x - mini * 0.3f, center.y - mini * 0.3f),
                end = androidx.compose.ui.geometry.Offset(center.x + mini * 0.3f, center.y + mini * 0.3f),
            ),
            radius = mini * 0.34f,
            center = center,
            style = androidx.compose.ui.graphics.drawscope.Stroke(width = mini * 0.06f),
        )
        // 三片光圈叶
        for (index in 0 until 3) {
            drawArc(
                color = MobileBrand.glow.copy(alpha = 0.85f),
                startAngle = index * 120f - 24f,
                sweepAngle = 54f,
                useCenter = false,
                topLeft = androidx.compose.ui.geometry.Offset(center.x - mini * 0.21f, center.y - mini * 0.21f),
                size = androidx.compose.ui.geometry.Size(mini * 0.42f, mini * 0.42f),
                style = androidx.compose.ui.graphics.drawscope.Stroke(width = mini * 0.05f),
            )
        }
        // 中间那粒光
        drawCircle(MobileBrand.glow, radius = mini * 0.075f, center = center)
    }
}

@Composable
fun MobileBrandTile(size: Int = 46, corner: Int = 13) {
    Box(
        Modifier
            .size(size.dp)
            .clip(RoundedCornerShape(corner.dp))
            .background(
                androidx.compose.ui.graphics.Brush.linearGradient(
                    colors = listOf(Color(0xFF1D1914), Color(0xFF2D2518), Color(0xFF191612)),
                ),
            )
            .border(0.5.dp, Color.White.copy(alpha = 0.10f), RoundedCornerShape(corner.dp)),
        contentAlignment = Alignment.Center,
    ) {
        LumaMark(size = (size * 0.62f).toInt())
    }
}

@Composable
fun PhoneEmptyState(
    icon: ImageVector,
    title: String,
    message: String,
    actionTitle: String? = null,
    onAction: (() -> Unit)? = null,
) {
    val tokens = Luma.tokens
    Column(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = 32.dp, vertical = 40.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Box(
            Modifier
                .size(62.dp)
                .clip(CircleShape)
                .background(tokens.surface2),
            contentAlignment = Alignment.Center,
        ) {
            Icon(icon, null, tint = tokens.text3, modifier = Modifier.size(26.dp))
        }
        Text(title, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = tokens.text,
            modifier = Modifier.padding(top = 14.dp))
        Text(
            message,
            fontSize = 11.5.sp,
            color = tokens.text3,
            modifier = Modifier.padding(top = 6.dp),
            textAlign = androidx.compose.ui.text.style.TextAlign.Center,
        )
        if (actionTitle != null && onAction != null) {
            Box(
                Modifier
                    .padding(top = 16.dp)
                    .clip(CircleShape)
                    .background(tokens.accent)
                    .clickable { onAction() }
                    .padding(horizontal = 18.dp, vertical = 8.dp),
            ) {
                Text(actionTitle, fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
            }
        }
    }
}

@Composable
fun LumaToast(message: String) {
    Box(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = 32.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            message,
            fontSize = 12.5.sp,
            color = Color.White,
            modifier = Modifier
                .clip(RoundedCornerShape(12.dp))
                .background(Color(0xE61A1A1C))
                .padding(horizontal = 14.dp, vertical = 9.dp),
        )
    }
}

/// 底部导航：对齐 iOS 新版底栏（`PhoneRootView.tabBar`）——
/// 悬浮玻璃胶囊、图标在上文字在下；选中项是一枚随页签滑动的浅色胶囊；
/// 「资源」用一枚手绘方框图标，其余是细线稿；底栏自身也能左右滑一页。
@Composable
fun LumaTabBar(tabs: List<PhoneTab>, selected: PhoneTab, onSelect: (PhoneTab) -> Unit) {
    val tokens = Luma.tokens
    val view = LocalView.current
    val index = tabs.indexOf(selected).coerceAtLeast(0)
    val pillSpec = spring<androidx.compose.ui.unit.Dp>(dampingRatio = 0.78f, stiffness = 380f)

    // iOS 用 UIImpactFeedbackGenerator(.light)：先换页、再轻震，震感不挡在切换前面。
    fun select(item: PhoneTab) {
        if (item == selected || item !in tabs) return
        onSelect(item)
        view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
    }

    BoxWithConstraints(Modifier.fillMaxWidth().padding(horizontal = 16.dp)) {
        Box(
            Modifier
                .fillMaxWidth()
                .pointerInput(tabs, selected) {
                    // iOS `tabSwipe`：轻扫一格换相邻页，横向位移要明显大于纵向。
                    var dx = 0f
                    var dy = 0f
                    detectDragGestures(
                        onDragStart = { dx = 0f; dy = 0f },
                        onDragEnd = {
                            if (abs(dx) > 40.dp.toPx() && abs(dx) > abs(dy) * 1.2f) {
                                val next = index + if (dx < 0) 1 else -1
                                if (next in tabs.indices) select(tabs[next])
                            }
                        },
                        onDrag = { change, amount ->
                            dx += amount.x
                            dy += amount.y
                            change.consume()
                        },
                    )
                }
                .shadow(
                    elevation = 10.dp,
                    shape = CircleShape,
                    ambientColor = Color.Black.copy(alpha = if (tokens.isDark) 0.50f else 0.10f),
                    spotColor = Color.Black.copy(alpha = if (tokens.isDark) 0.50f else 0.10f),
                )
                .clip(CircleShape)
                .background(
                    if (tokens.isDark) Color(0xE61C1C1E) else Color(0xF2FFFFFF),
                )
                .border(
                    0.5.dp,
                    if (tokens.isDark) Color.White.copy(alpha = 0.10f) else Color.Black.copy(alpha = 0.06f),
                    CircleShape,
                )
                .padding(horizontal = 8.dp, vertical = 5.dp),
        ) {
            BoxWithConstraints(Modifier.fillMaxWidth()) {
                val itemWidth = maxWidth / tabs.size
                val pillWidth = 58.dp.coerceAtMost(itemWidth - 4.dp)
                val pillOffset by animateDpAsState(
                    targetValue = itemWidth * index + (itemWidth - pillWidth) / 2,
                    animationSpec = pillSpec,
                    label = "tabPill",
                )
                Box(
                    Modifier
                        .offset(x = pillOffset)
                        .width(pillWidth)
                        .height(56.dp)
                        .clip(CircleShape)
                        .background(
                            if (tokens.isDark) tokens.accent.copy(alpha = 0.26f)
                            else tokens.accent.copy(alpha = 0.14f),
                        ),
                )
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    tabs.forEach { item ->
                        val active = item == selected
                        val tint by animateColorAsState(
                            targetValue = if (active) tokens.accent else tokens.text2,
                            animationSpec = spring(dampingRatio = 0.78f, stiffness = 380f),
                            label = "tabTint",
                        )
                        Column(
                            Modifier
                                .weight(1f)
                                .clickable { select(item) }
                                .padding(vertical = 7.dp),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.Center,
                        ) {
                            Box(Modifier.height(26.dp), contentAlignment = Alignment.Center) {
                                if (item == PhoneTab.Resource) {
                                    ResourceGlyph(active = active, tint = tint)
                                } else {
                                    Icon(
                                        if (active) item.selectedIcon else item.icon,
                                        item.title,
                                        tint = tint,
                                        modifier = Modifier.size(22.dp),
                                    )
                                }
                            }
                            Spacer(Modifier.height(4.dp))
                            Text(
                                item.title,
                                fontSize = 10.sp,
                                color = tint,
                                maxLines = 1,
                            )
                        }
                    }
                }
            }
        }
    }
}

/// 「资源」页签的手绘图标：圆角方框里一横一竖，像一格分好的柜子。
/// 与 iOS `ResourceGlyph` 同一套比例：内缩 1.6、圆角 26%、横线在 36%、竖线在 42%。
@Composable
fun ResourceGlyph(active: Boolean, tint: Color) {
    androidx.compose.foundation.Canvas(Modifier.size(22.dp)) {
        val inset = 1.6.dp.toPx()
        val left = inset
        val top = inset
        val width = size.width - inset * 2
        val height = size.height - inset * 2
        val stroke = (if (active) 1.9f else 1.5f).dp.toPx()
        drawRoundRect(
            color = tint,
            topLeft = Offset(left, top),
            size = Size(width, height),
            cornerRadius = CornerRadius(width * 0.26f),
            style = Stroke(width = stroke, cap = StrokeCap.Round, join = StrokeJoin.Round),
        )
        val splitY = top + height * 0.36f
        val splitX = left + width * 0.42f
        drawLine(tint, Offset(left, splitY), Offset(left + width, splitY), stroke, StrokeCap.Round)
        drawLine(tint, Offset(splitX, splitY), Offset(splitX, top + height), stroke, StrokeCap.Round)
    }
}

val PhoneTab.icon: ImageVector
    get() = when (this) {
        PhoneTab.Library -> Icons.Outlined.PhotoLibrary
        PhoneTab.TV -> Icons.Outlined.Tv
        PhoneTab.Cinema -> Icons.Outlined.Movie
        PhoneTab.Resource -> Icons.Outlined.GridView
        PhoneTab.Me -> Icons.Outlined.Person
    }

val PhoneTab.selectedIcon: ImageVector
    get() = when (this) {
        PhoneTab.Library -> Icons.Filled.PhotoLibrary
        PhoneTab.TV -> Icons.Filled.Tv
        PhoneTab.Cinema -> Icons.Filled.Movie
        PhoneTab.Resource -> Icons.Filled.GridView
        PhoneTab.Me -> Icons.Filled.Person
    }

/// 统一的远程图片：主机缩略图要带令牌，站点封面要带 Referer，统一从这里走。
@Composable
fun LumaImage(
    url: String?,
    modifier: Modifier = Modifier,
    headers: Map<String, String> = emptyMap(),
    contentScale: ContentScale = ContentScale.Crop,
) {
    if (url.isNullOrBlank()) return
    val context = LocalContext.current
    AsyncImage(
        model = ImageRequest.Builder(context)
            .data(url)
            .apply { headers.forEach { (key, value) -> addHeader(key, value) } }
            .crossfade(120)
            .build(),
        contentDescription = null,
        contentScale = contentScale,
        modifier = modifier,
    )
}

@Composable
fun Hairline(modifier: Modifier = Modifier, color: Color = Luma.tokens.line) {
    Box(modifier.fillMaxWidth().height(0.6.dp).background(color))
}

/// 二级页顶栏：圆形返回 + 标题。iOS 用 NavigationStack 的原生 bar，这里自绘同样的层级。
@Composable
fun PageHeader(title: String, onBack: () -> Unit, trailing: (@Composable () -> Unit)? = null) {
    val tokens = Luma.tokens
    Row(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = LumaSpace.page, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            Modifier
                .size(30.dp)
                .clip(CircleShape)
                .background(tokens.surface2)
                .clickable { onBack() },
            contentAlignment = Alignment.Center,
        ) {
            Text("‹", fontSize = 18.sp, color = tokens.text2)
        }
        Spacer(Modifier.width(10.dp))
        Text(
            title,
            fontSize = 16.sp,
            fontWeight = FontWeight.SemiBold,
            color = tokens.text,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        trailing?.invoke()
    }
}