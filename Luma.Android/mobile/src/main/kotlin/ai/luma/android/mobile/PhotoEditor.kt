package ai.luma.android.mobile

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.ColorMatrix
import android.graphics.ColorMatrixColorFilter
import android.graphics.Paint
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Photo
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import ai.luma.android.core.LocalAsset
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlin.math.pow
import kotlin.math.roundToInt

/// 本机照片的轻编辑：裁剪 / 滤镜 / 亮度，行为对齐 iOS `PhonePhotoEditor`。
/// 所有调整只落在一张「新副本」上，原图一个像素都不动。
@Composable
fun PhonePhotoEditor(app: LumaApp, asset: LocalAsset, onClose: () -> Unit) {
    // 编辑页固定深色：借媒体层令牌，让分段控件也用深色文字。
    CompositionLocalProvider(LocalLuma provides LumaTokens.Media) {
        var tool by remember { mutableStateOf(EditorTool.Filter) }
        var aspect by remember { mutableStateOf(CropAspect.Original) }
        var filter by remember { mutableStateOf(FilterPreset.Clear) }
        var strength by remember { mutableFloatStateOf(0.7f) }
        var exposure by remember { mutableFloatStateOf(0f) }
        var contrast by remember { mutableFloatStateOf(1f) }
        var saturation by remember { mutableFloatStateOf(1f) }
        var saving by remember { mutableStateOf(false) }

        var source by remember(asset.id) { mutableStateOf<Bitmap?>(null) }
        var preview by remember(asset.id) { mutableStateOf<Bitmap?>(null) }
        var loadFailed by remember(asset.id) { mutableStateOf(false) }

        BackHandler { if (!saving) onClose() }

        // 预览源图：采样到长边 1600，够看清又不会吃满内存。
        LaunchedEffect(asset.id) {
            var loaded: Bitmap? = null
            try {
                withContext(Dispatchers.IO) {
                    loaded = runCatching { decodeSampled(app.context, asset.uri, PreviewMaxEdge) }.getOrNull()
                }
                if (loaded == null) loadFailed = true else source = loaded
            } finally {
                // 页面已经关掉或换了照片：刚解出来的图没人用了，直接回收。
                if (!isActive) loaded?.recycle()
            }
        }

        // 源图换掉或页面离开时回收。
        DisposableEffect(source) {
            val bitmap = source
            onDispose { if (bitmap != null && !bitmap.isRecycled) bitmap.recycle() }
        }

        // 预览实时重算：裁剪 → 滤镜 → 亮度，参数一变就重新画一张。
        LaunchedEffect(source, aspect, filter, strength, exposure, contrast, saturation) {
            val src = source ?: return@LaunchedEffect
            var next: Bitmap? = null
            try {
                withContext(Dispatchers.Default) {
                    next = runCatching { render(src, aspect, filter, strength, exposure, contrast, saturation) }
                        .getOrNull()
                }
                // 渲染失败时保留上一张预览，不闪成空白。
                val rendered = next ?: return@LaunchedEffect
                preview = rendered
            } finally {
                // 参数还在快速变化时上一张半成品已经没人用了，直接回收。
                if (!isActive) next?.recycle()
            }
        }

        // 预览换新图时回收上一张，避免拖滑杆把内存堆满。
        DisposableEffect(preview) {
            val bitmap = preview
            onDispose { if (bitmap != null && !bitmap.isRecycled) bitmap.recycle() }
        }

        // 保存：按完整分辨率重读原图，走同一套处理，再交给相册写新副本。
        fun save() {
            if (saving || source == null) return
            saving = true
            app.scope.launch {
                val message = try {
                    saveCopy(app, asset, aspect, filter, strength, exposure, contrast, saturation)
                } catch (error: Exception) {
                    "保存失败 · 原图未改动"
                }
                if (message == null) {
                    app.requestLocalReload()
                    app.showToast("已另存为新副本 · 原图未改动")
                    delay(600)
                    onClose()
                } else {
                    app.showToast(message)
                }
                saving = false
            }
        }

        Column(Modifier.fillMaxSize().background(EditorBackground)) {
            EditorTopBar(
                canSave = source != null,
                saving = saving,
                onCancel = { if (!saving) onClose() },
                onSave = { save() },
            )

            // 画布：scaledToFit，左右各留 14dp。
            Box(
                Modifier
                    .fillMaxWidth()
                    .weight(1f)
                    .padding(horizontal = 14.dp),
                contentAlignment = Alignment.Center,
            ) {
                val shown = preview
                when {
                    shown != null -> Image(
                        bitmap = shown.asImageBitmap(),
                        contentDescription = "编辑预览",
                        contentScale = ContentScale.Fit,
                        modifier = Modifier.fillMaxSize(),
                    )
                    loadFailed -> Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        Icon(
                            Icons.Outlined.Photo,
                            null,
                            tint = Color.White.copy(alpha = 0.45f),
                            modifier = Modifier.size(30.dp),
                        )
                        Spacer(Modifier.height(8.dp))
                        Text("这张照片读不出来", fontSize = 12.sp, color = Color.White.copy(alpha = 0.45f))
                    }
                    else -> CircularProgressIndicator(
                        color = Color.White,
                        strokeWidth = 2.dp,
                        modifier = Modifier.size(22.dp),
                    )
                }
            }

            // 底部工具区：三分段 + 当前工具的参数。
            Column(
                Modifier
                    .fillMaxWidth()
                    .background(EditorControlsBackground)
                    .padding(horizontal = 16.dp)
                    .padding(top = 14.dp, bottom = 24.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                LumaSegmented(
                    items = EditorTool.entries,
                    label = { it.label },
                    selection = tool,
                    onSelect = { if (!saving) tool = it },
                )
                Box(Modifier.fillMaxWidth().height(104.dp)) {
                    when (tool) {
                        EditorTool.Crop -> CropControls(aspect, enabled = !saving) { aspect = it }
                        EditorTool.Filter -> FilterControls(
                            filter = filter,
                            strength = strength,
                            enabled = !saving,
                            onFilter = { filter = it },
                            onStrength = { strength = it },
                        )
                        EditorTool.Light -> LightControls(
                            exposure = exposure,
                            contrast = contrast,
                            saturation = saturation,
                            enabled = !saving,
                            onExposure = { exposure = it },
                            onContrast = { contrast = it },
                            onSaturation = { saturation = it },
                        )
                    }
                }
            }
        }
    }
}

// MARK: - 顶栏

@Composable
private fun EditorTopBar(
    canSave: Boolean,
    saving: Boolean,
    onCancel: () -> Unit,
    onSave: () -> Unit,
) {
    Row(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            "取消",
            fontSize = 14.sp,
            color = Color.White.copy(alpha = 0.72f),
            modifier = Modifier
                .clickable(enabled = !saving) { onCancel() }
                .padding(vertical = 4.dp),
        )
        Spacer(Modifier.weight(1f))
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Text("编辑", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
            Text("另存为新副本", fontSize = 9.5.sp, color = Color.White.copy(alpha = 0.45f))
        }
        Spacer(Modifier.weight(1f))
        Box(
            Modifier
                .width(40.dp)
                .height(24.dp)
                .clip(CircleShape)
                .clickable(enabled = canSave && !saving) { onSave() },
            contentAlignment = Alignment.Center,
        ) {
            if (saving) {
                CircularProgressIndicator(
                    color = Color.White,
                    strokeWidth = 1.5.dp,
                    modifier = Modifier.size(15.dp),
                )
            } else {
                Text(
                    "保存",
                    fontSize = 14.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = if (canSave) EditorGold else Color.White.copy(alpha = 0.35f),
                )
            }
        }
    }
}

// MARK: - 裁剪 / 滤镜 / 亮度

@Composable
private fun CropControls(aspect: CropAspect, enabled: Boolean, onSelect: (CropAspect) -> Unit) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        CropAspect.entries.forEach { item ->
            EditorCapsule(
                text = item.label,
                active = item == aspect,
                enabled = enabled,
                height = 32.dp,
                modifier = Modifier.weight(1f),
                onClick = { onSelect(item) },
            )
        }
    }
}

@Composable
private fun FilterControls(
    filter: FilterPreset,
    strength: Float,
    enabled: Boolean,
    onFilter: (FilterPreset) -> Unit,
    onStrength: (Float) -> Unit,
) {
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(
            Modifier
                .fillMaxWidth()
                .horizontalScroll(rememberScrollState()),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            FilterPreset.entries.forEach { item ->
                EditorCapsule(
                    text = item.label,
                    active = item == filter,
                    enabled = enabled,
                    onClick = { onFilter(item) },
                )
            }
        }
        EditorSlider("强度", strength, 0f, 1f, enabled, onStrength)
    }
}

@Composable
private fun LightControls(
    exposure: Float,
    contrast: Float,
    saturation: Float,
    enabled: Boolean,
    onExposure: (Float) -> Unit,
    onContrast: (Float) -> Unit,
    onSaturation: (Float) -> Unit,
) {
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        EditorSlider("曝光", exposure, -1f, 1f, enabled, onExposure)
        EditorSlider("对比", contrast, 0.6f, 1.6f, enabled, onContrast)
        EditorSlider("饱和", saturation, 0f, 1.8f, enabled, onSaturation)
    }
}

/// 胶囊按钮：选中是暮金底 + 深色字，未选中是半透明白底。
@Composable
private fun EditorCapsule(
    text: String,
    active: Boolean,
    enabled: Boolean,
    modifier: Modifier = Modifier,
    height: Dp = 30.dp,
    onClick: () -> Unit,
) {
    Box(
        modifier
            .height(height)
            .clip(CircleShape)
            .background(if (active) EditorGold else Color.White.copy(alpha = 0.08f))
            .clickable(enabled = enabled) { onClick() }
            .padding(horizontal = 13.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text,
            fontSize = 12.sp,
            fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
            color = if (active) Color(0xFF111214) else Color.White.copy(alpha = 0.72f),
            maxLines = 1,
        )
    }
}

/// 紧凑滑杆：自绘轨道与圆点，比 Material Slider 更贴近 iOS 的细线。
@Composable
private fun EditorSlider(
    label: String,
    value: Float,
    min: Float,
    max: Float,
    enabled: Boolean,
    onChange: (Float) -> Unit,
) {
    Row(
        Modifier
            .fillMaxWidth()
            .height(30.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            label,
            fontSize = 10.5.sp,
            color = Color.White.copy(alpha = 0.5f),
            modifier = Modifier.width(30.dp),
        )
        Spacer(Modifier.width(10.dp))
        Box(Modifier.weight(1f).fillMaxHeight()) {
            val fraction = ((value - min) / (max - min)).coerceIn(0f, 1f)
            androidx.compose.foundation.Canvas(
                Modifier
                    .fillMaxSize()
                    .pointerInput(enabled, min, max) {
                        if (!enabled) return@pointerInput
                        fun emit(x: Float) {
                            val width = size.width.toFloat().coerceAtLeast(1f)
                            val ratio = (x / width).coerceIn(0f, 1f)
                            onChange(min + (max - min) * ratio)
                        }
                        detectDragGestures(
                            onDragStart = { emit(it.x) },
                            onDrag = { change, _ ->
                                emit(change.position.x)
                                change.consume()
                            },
                        )
                    },
            ) {
                val centerY = size.height / 2f
                drawLine(
                    color = Color.White.copy(alpha = 0.12f),
                    start = Offset(0f, centerY),
                    end = Offset(size.width, centerY),
                    strokeWidth = 3.dp.toPx(),
                    cap = StrokeCap.Round,
                )
                drawLine(
                    color = if (enabled) EditorGold else EditorGold.copy(alpha = 0.4f),
                    start = Offset(0f, centerY),
                    end = Offset(size.width * fraction, centerY),
                    strokeWidth = 3.dp.toPx(),
                    cap = StrokeCap.Round,
                )
                drawCircle(
                    color = Color.White,
                    radius = 5.5.dp.toPx(),
                    center = Offset(size.width * fraction, centerY),
                )
            }
        }
    }
}

// MARK: - 读取与渲染

private const val PreviewMaxEdge = 1600

private val EditorBackground = Color(0xFF0E0F11)
private val EditorControlsBackground = Color(0xFF16171B)

/// 与 iOS 的 `Color(red: 0.85, green: 0.63, blue: 0.29)` 同一颗金。
private val EditorGold = Color(0xFFD9A14A)

private enum class EditorTool(val label: String) {
    Crop("裁剪"),
    Filter("滤镜"),
    Light("亮度"),
}

private enum class CropAspect(val label: String, val ratio: Float?) {
    Original("原始", null),
    Square("1:1", 1f),
    FourThree("4:3", 4f / 3f),
    SixteenNine("16:9", 16f / 9f),
}

private enum class FilterPreset(val label: String) {
    None("原图"),
    Clear("清透"),
    Warm("暖调"),
    Cool("冷调"),
    Mono("黑白"),
    Film("胶片"),
}

/// 采样解码：先只读尺寸，再按 2 的幂缩小到长边不超过 `maxEdge`。
private fun decodeSampled(context: Context, uri: Uri, maxEdge: Int): Bitmap? {
    val resolver = context.contentResolver
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, bounds) }
    if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
    var sample = 1
    while (maxOf(bounds.outWidth / sample, bounds.outHeight / sample) > maxEdge) sample *= 2
    val options = BitmapFactory.Options().apply { inSampleSize = sample }
    return resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, options) }
}

/// 裁剪 → 滤镜 → 亮度，预览与保存共用同一条渲染路径。
private fun render(
    source: Bitmap,
    aspect: CropAspect,
    filter: FilterPreset,
    strength: Float,
    exposure: Float,
    contrast: Float,
    saturation: Float,
): Bitmap {
    val cropped = cropCenter(source, aspect.ratio)
    val matrix = ColorMatrix()
    if (filter != FilterPreset.None && strength > 0f) {
        matrix.postConcat(mixWithIdentity(filterMatrix(filter), strength.coerceAtMost(1f)))
    }
    matrix.postConcat(lightMatrix(exposure, contrast, saturation))
    val output = Bitmap.createBitmap(cropped.width, cropped.height, Bitmap.Config.ARGB_8888)
    val paint = Paint(Paint.FILTER_BITMAP_FLAG).apply { colorFilter = ColorMatrixColorFilter(matrix) }
    Canvas(output).drawBitmap(cropped, 0f, 0f, paint)
    if (cropped !== source) cropped.recycle()
    return output
}

/// 居中裁剪到目标比例（不拖拽）；比例为 null 时保留原图。
private fun cropCenter(source: Bitmap, ratio: Float?): Bitmap {
    if (ratio == null || source.width <= 0 || source.height <= 0) return source
    val width = source.width
    val height = source.height
    val targetWidth: Int
    val targetHeight: Int
    if (width.toFloat() / height > ratio) {
        targetHeight = height
        targetWidth = (height * ratio).roundToInt().coerceIn(1, width)
    } else {
        targetWidth = width
        targetHeight = (width / ratio).roundToInt().coerceIn(1, height)
    }
    if (targetWidth == width && targetHeight == height) return source
    return Bitmap.createBitmap(
        source,
        (width - targetWidth) / 2,
        (height - targetHeight) / 2,
        targetWidth,
        targetHeight,
    )
}

/// 各滤镜的完整强度矩阵；强度插值由 `mixWithIdentity` 统一处理。
private fun filterMatrix(filter: FilterPreset): ColorMatrix = when (filter) {
    FilterPreset.None -> ColorMatrix()
    // 清透：饱和度提到 1.25
    FilterPreset.Clear -> ColorMatrix().apply { setSaturation(1.25f) }
    // 暖调 / 冷调：在 R、B 上各偏 ±24
    FilterPreset.Warm -> ColorMatrix().apply {
        array[4] = 24f
        array[14] = -24f
    }
    FilterPreset.Cool -> ColorMatrix().apply {
        array[4] = -24f
        array[14] = 24f
    }
    // 黑白：直接去饱和
    FilterPreset.Mono -> ColorMatrix().apply { setSaturation(0f) }
    // 胶片：去饱和后压一点对比，像老胶片
    FilterPreset.Film -> ColorMatrix().apply {
        setSaturation(0f)
        postConcat(contrastMatrix(1.08f))
    }
}

/// 按强度把滤镜矩阵向「不处理」插值：0 等于原图，1 等于完整滤镜。
private fun mixWithIdentity(target: ColorMatrix, amount: Float): ColorMatrix {
    val identity = floatArrayOf(
        1f, 0f, 0f, 0f, 0f,
        0f, 1f, 0f, 0f, 0f,
        0f, 0f, 1f, 0f, 0f,
        0f, 0f, 0f, 1f, 0f,
    )
    val values = FloatArray(20) { identity[it] + (target.array[it] - identity[it]) * amount }
    return ColorMatrix(values)
}

/// 亮度：曝光（按 EV 换算成增益）→ 对比 → 饱和。
private fun lightMatrix(exposure: Float, contrast: Float, saturation: Float): ColorMatrix {
    val matrix = ColorMatrix()
    val gain = 2f.pow(exposure)
    if (gain != 1f) matrix.setScale(gain, gain, gain, 1f)
    if (contrast != 1f) matrix.postConcat(contrastMatrix(contrast))
    if (saturation != 1f) matrix.postConcat(ColorMatrix().apply { setSaturation(saturation) })
    return matrix
}

/// 对比度矩阵：围绕中灰 128 缩放，避免整体忽明忽暗。
private fun contrastMatrix(amount: Float): ColorMatrix {
    val shift = 128f * (1f - amount)
    return ColorMatrix(
        floatArrayOf(
            amount, 0f, 0f, 0f, shift,
            0f, amount, 0f, 0f, shift,
            0f, 0f, amount, 0f, shift,
            0f, 0f, 0f, 1f, 0f,
        ),
    )
}

// MARK: - 另存为新副本

/// 按完整分辨率重读原图，应用同一套处理，再交给 `LocalGallery` 写成新副本。
/// 返回 null 表示成功，否则是给用户看的中文提示。
private suspend fun saveCopy(
    app: LumaApp,
    asset: LocalAsset,
    aspect: CropAspect,
    filter: FilterPreset,
    strength: Float,
    exposure: Float,
    contrast: Float,
    saturation: Float,
): String? = withContext(Dispatchers.IO) {
    val full = runCatching {
        app.context.contentResolver.openInputStream(asset.uri)?.use { BitmapFactory.decodeStream(it) }
    }.getOrNull() ?: return@withContext "读不出原图，暂时存不了"
    try {
        val output = runCatching {
            render(full, aspect, filter, strength, exposure, contrast, saturation)
        }.getOrNull() ?: return@withContext "渲染失败，换一张再试"
        try {
            val base = asset.name.substringBeforeLast('.').ifBlank { "照片" }
            if (app.gallery.saveEditedCopy(output, "$base-编辑.jpg")) {
                null
            } else {
                "保存失败 · 原图未改动"
            }
        } finally {
            if (output !== full) output.recycle()
        }
    } finally {
        full.recycle()
    }
}