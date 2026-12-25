package ai.luma.android.core

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.location.Address
import android.location.Geocoder
import android.media.FaceDetector
import android.net.Uri
import android.os.Build
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.label.ImageLabeling
import com.google.mlkit.vision.label.defaults.ImageLabelerOptions
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.util.Locale
import kotlin.math.max
import kotlin.math.round

/// 一张图的端侧识别结果：人脸数量、地名、关键词、场景词。
/// 只留「几个词」，不留人脸特征，与 iOS `MobileVisionIndex` 的取舍一致。
data class VisionHit(
    val id: Long,
    val faces: Int,
    val place: String?,
    val keywords: List<String>,
    /// 场景词一律是中文（英文标签在识别时就翻好或丢掉）；旧缓存没有这一项时为空。
    val scenes: List<String> = emptyList(),
)

/// 一个聚合分组：同一类标签下的照片 id，按新到旧排。
data class VisionGroup(
    val title: String,
    val count: Int,
    val ids: List<Long>,
)

/// 一次索引后的全貌：人物 / 地点 / 关键词 / 场景 + 进度，精选集与聚合导轨都读这一份。
data class VisionSnapshot(
    val people: List<VisionGroup>,
    val places: List<VisionGroup>,
    val keywords: List<VisionGroup>,
    val scenes: List<VisionGroup>,
    val analyzed: Int,
    val total: Int,
    val working: Boolean,
)

/// 本机视觉索引：系统能力 + 端侧标签模型，照片不出本机。
///
/// - 人脸：`FaceDetector` 只数个数，不认身份，两张脸以上算「合影」；
/// - 地点：MediaStore 的拍摄坐标 + `Geocoder` 反查城市，同一格子只查一次；
/// - 关键词：文件名与相簿名里的词，出现两次以上才收；
/// - 场景：ML Kit 内置标签模型给每张图打 5 个词，英文标签只留能翻成中文的。
///
/// 所有位图、Geocoder 与模型推理都在 `Dispatchers.IO` 上跑；结果按「资产 id + 拍摄时间」
/// 缓存进 SharedPreferences `luma.vision`，拍摄时间没变就不再重算。
class LocalVision(private val context: Context) {

    companion object {
        /// 一次最多分析的张数：老库不烤手机，剩下的下次接着跑。
        private const val ANALYZE_LIMIT = 800
        /// FaceDetector 一次最多认这么多张脸，超出的都按合影算。
        private const val MAX_FACES = 4
        /// 人脸只看长边 512 的缩略图：再大既慢也没有精度收益。
        private const val FACE_EDGE = 512
        /// 场景同样只看长边 512 的缩略图，模型输入本来就这么大。
        private const val SCENE_EDGE = 512
        /// 一张图最多取 5 个标签，多出来的都是弱相关。
        private const val SCENE_LABELS = 5
        /// 置信度低于 0.6 的标签不认，避免「可能是天空」这种噪音。
        private const val SCENE_CONFIDENCE = 0.6f
        /// 场景最多 12 组，和 iOS 的导轨保持一致。
        private const val MAX_SCENE_GROUPS = 12
        /// 一次最多反查 60 个坐标格子，离线时不至于一直卡在系统服务上。
        private const val MAX_PLACE_QUERIES = 60
        private const val PREFS = "luma.vision"
        private const val KEY_CACHE = "index"
        /// 文件名里的流水号前缀与通用词，统计关键词时直接丢掉。
        private val NOISE_WORDS = setOf(
            "IMG", "DSC", "DSCF", "VIDEO", "MOV", "MP4", "PXL", "PANO", "MVIMG",
            "SCREENSHOT", "SCREEN", "BURST", "EDIT", "COPY", "PHOTO", "IMAGE",
            "JPG", "JPEG", "PNG", "HEIC", "HEIF", "RAW", "DNG",
            // 相册名本身就是这些通用词，收进关键词没有意义。
            "CAMERA", "DCIM", "DOWNLOAD", "DOWNLOADS", "PICTURES", "MOVIES",
            "SCREENSHOTS", "WECHAT", "WEIXIN", "QQ",
            "照片", "图片", "截图", "视频", "原图", "副本", "相机", "屏幕截图",
        )
        /// 中文按整段保留，其余按非字母数字切开。
        private val TOKEN_SEPARATOR = Regex("[^\\p{IsHan}0-9A-Za-z]+")
        /// 英文标签 → 中文场景词。只收常见类别，没命中的英文标签直接丢弃，
        /// 免得中文界面里混进「Shoe」「Pattern」这类噪音。
        private val SCENE_WORDS: Map<String, String> = linkedMapOf(
            "sky" to "天空", "cloud" to "天空",
            "beach" to "海边", "coast" to "海边",
            "mountain" to "山川",
            "city" to "城市", "skyline" to "城市",
            "food" to "美食", "dish" to "美食",
            "cat" to "猫",
            "dog" to "狗",
            "flower" to "花",
            "snow" to "雪",
            "night" to "夜景",
            "water" to "水景", "sea" to "水景", "lake" to "水景",
            "forest" to "森林", "tree" to "森林",
            "sunset" to "日落", "sunrise" to "日落",
            "building" to "建筑",
            "car" to "车",
            "person" to "人物", "people" to "人物",
            "wedding" to "婚礼",
            "concert" to "演出",
            "sports" to "运动",
            "art" to "艺术",
        )
    }

    private val prefs = context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    /// Geocoder 建一次就够；系统没有反查能力时一直为空。
    private val geocoder: Geocoder? by lazy {
        if (!Geocoder.isPresent()) {
            null
        } else {
            runCatching { Geocoder(context, Locale.CHINA) }.getOrNull()
        }
    }

    /// id → (拍摄时间, 识别结果)；懒加载一份常驻内存。
    private var cache: MutableMap<Long, Cached>? = null

    /// 标签模型不可用时本轮直接跳过：每张图都重试只会白跑，界面留空就行。
    private var labelerBroken = false

    private data class Cached(val timestamp: Long, val hit: VisionHit)

    /// 跑一遍索引：只分析图片、最多 `limit` 张，已分析且拍摄时间没变的直接复用。
    suspend fun indexOnce(
        assets: List<LocalAsset>,
        limit: Int = ANALYZE_LIMIT,
        onProgress: (Int, Int) -> Unit,
    ): VisionSnapshot = withContext(Dispatchers.IO) {
        val store = loadedCache()
        val images = assets.filter { !it.isVideo }
        val total = images.size
        val targets = if (limit > 0) images.take(limit) else emptyList()
        // 每次进页面都重新给模型一次机会：上次失败可能只是系统临时忙。
        labelerBroken = false

        var analyzed = images.count { store[it.id]?.timestamp == it.capturedAtMs }
        onProgress(analyzed, total)

        // 同一坐标格子只查一次地名；60 个之后本轮的坐标一律留空。
        val placeNames = mutableMapOf<String, String?>()
        var pendingSave = 0

        for (asset in targets) {
            // 取消要能立刻生效，别等一整轮跑完。
            currentCoroutineContext().ensureActive()
            val cached = store[asset.id]
            // 缓存命中且已经有场景词才跳过；旧缓存没有 scenes 字段时，这张图重算一次。
            if (cached != null && cached.timestamp == asset.capturedAtMs && cached.hit.scenes.isNotEmpty()) {
                continue
            }

            val place = asset.latitude?.let { lat ->
                asset.longitude?.let { lon -> lookupPlace(lat, lon, placeNames) }
            }

            store[asset.id] = Cached(
                timestamp = asset.capturedAtMs,
                hit = VisionHit(
                    id = asset.id,
                    faces = detectFaces(asset.uri),
                    place = place,
                    keywords = keywordsOf(asset),
                    scenes = detectScenes(asset.uri),
                ),
            )
            analyzed += 1
            pendingSave += 1
            onProgress(analyzed, total)
            // 边跑边落盘：中途被杀也保住已经算过的部分。
            if (pendingSave >= 40) {
                persist(store)
                pendingSave = 0
            }
        }

        // 只把尾部还没落盘的结果补写一次；没有新结果就完全不写。
        if (pendingSave > 0) persist(store)
        // 收尾重算一次：让快照里的 x/y 与缓存严格一致。
        val done = images.count { store[it.id]?.timestamp == it.capturedAtMs }
        onProgress(done, total)
        buildSnapshot(store, images, done, total)
    }

    // MARK: - 地点

    /// 坐标四舍五入到 3 位小数（约 100 米）当缓存 key，同一格子只反查一次。
    private suspend fun lookupPlace(
        lat: Double,
        lon: Double,
        memo: MutableMap<String, String?>,
    ): String? {
        val key = String.format(Locale.US, "%.3f,%.3f", lat, lon)
        if (memo.containsKey(key)) return memo[key]
        // 额度用完就留空，不写进 memo：下次进页面还能再查一次。
        if (memo.size >= MAX_PLACE_QUERIES) return null
        val name = reverseGeocode(round(lat * 1000) / 1000, round(lon * 1000) / 1000)
        memo[key] = name
        return name
    }

    /// API 33 起只有异步反查；26–32 用同步版本，两者都只在 IO 线程调用。
    private suspend fun reverseGeocode(lat: Double, lon: Double): String? {
        val geocoder = this.geocoder ?: return null
        val address: Address? = try {
            if (Build.VERSION.SDK_INT >= 33) {
                suspendCancellableCoroutine { continuation ->
                    geocoder.getFromLocation(lat, lon, 1, object : Geocoder.GeocodeListener {
                        override fun onGeocode(addresses: MutableList<Address>) {
                            if (continuation.isActive) continuation.resumeWith(Result.success(addresses.firstOrNull()))
                        }

                        override fun onError(errorMessage: String?) {
                            if (continuation.isActive) continuation.resumeWith(Result.success(null))
                        }
                    })
                }
            } else {
                @Suppress("DEPRECATION")
                geocoder.getFromLocation(lat, lon, 1)?.firstOrNull()
            }
        } catch (error: CancellationException) {
            // 协程取消要原样抛出，不能吞成「没有地名」。
            throw error
        } catch (error: Exception) {
            null
        }
        return address?.let(::addressLabel)
    }

    /// 取第一个非空的城市 / 区，拼成「城市 · 区」；都没有就留空。
    private fun addressLabel(address: Address): String? {
        fun text(value: String?): String? = value?.trim()?.takeIf { it.isNotEmpty() }
        val city = text(address.locality) ?: text(address.subAdminArea)
        val district = text(address.subLocality) ?: text(address.thoroughfare)
        return when {
            city != null && district != null && city != district -> "$city · $district"
            city != null -> city
            else -> district
        }
    }

    // MARK: - 人脸

    /// 只数脸：系统自带的老检测器不认身份，正好够「单人像 / 合影」分组。
    /// 任何异常都按 0 张处理，一张坏图不拖垮整轮索引。
    private fun detectFaces(uri: Uri): Int {
        val bitmap = decodeFaceBitmap(uri) ?: return 0
        return try {
            val detector = FaceDetector(bitmap.width, bitmap.height, MAX_FACES)
            val found = arrayOfNulls<FaceDetector.Face>(MAX_FACES)
            detector.findFaces(bitmap, found).coerceIn(0, MAX_FACES)
        } catch (error: Exception) {
            0
        } finally {
            bitmap.recycle()
        }
    }

    /// 两次采样：先只读尺寸算 `inSampleSize`，再把长边压到 512 以内、解成 RGB_565。
    private fun decodeFaceBitmap(uri: Uri): Bitmap? {
        val decoded = decodeScaled(uri, FACE_EDGE, Bitmap.Config.RGB_565) ?: return null
        // FaceDetector 只吃 RGB_565；带透明通道的图会解成 ARGB，这里补一份。
        return when {
            decoded.config == Bitmap.Config.RGB_565 -> decoded
            else -> decoded.copy(Bitmap.Config.RGB_565, false).also { decoded.recycle() }
        }
    }

    /// 两次采样：先只读尺寸算 `inSampleSize`，再把长边压到 `edge` 以内。
    /// 人脸与场景共用这一套解码，只有像素格式不同。
    private fun decodeScaled(uri: Uri, edge: Int, config: Bitmap.Config): Bitmap? = try {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        context.contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, bounds) }
        val longest = max(bounds.outWidth, bounds.outHeight)
        if (longest <= 0) {
            null
        } else {
            var sample = 1
            while (longest / sample > edge) sample *= 2
            val options = BitmapFactory.Options().apply {
                inSampleSize = sample
                inPreferredConfig = config
            }
            context.contentResolver.openInputStream(uri)?.use {
                BitmapFactory.decodeStream(it, null, options)
            }
        }
    } catch (error: Exception) {
        null
    }

    // MARK: - 场景

    /// 端侧标签模型给每张图打几个词：内置模型（INPUT_IMAGE_LABELING）随包分发，
    /// 位图按流式逐张识别（STREAM_MODE），取置信度 0.6 以上的前 5 个标签。
    /// 模型不可用或某张图识别失败时返回空表，不抛异常，别拖垮整轮索引。
    private suspend fun detectScenes(uri: Uri): List<String> {
        if (labelerBroken) return emptyList()
        val bitmap = decodeScaled(uri, SCENE_EDGE, Bitmap.Config.ARGB_8888) ?: return emptyList()
        return try {
            val client = try {
                ImageLabeling.getClient(
                    ImageLabelerOptions.Builder()
                        .setConfidenceThreshold(SCENE_CONFIDENCE)
                        .build(),
                )
            } catch (error: Exception) {
                // 模型装不上（旧系统、被裁剪的 ROM）就本轮跳过，界面留空。
                labelerBroken = true
                return emptyList()
            }
            try {
                val labels: List<String> = suspendCancellableCoroutine { continuation ->
                    client.process(InputImage.fromBitmap(bitmap, 0))
                        .addOnSuccessListener { result ->
                            if (continuation.isActive) {
                                continuation.resumeWith(Result.success(result.map { it.text }))
                            }
                        }
                        .addOnFailureListener {
                            if (continuation.isActive) {
                                continuation.resumeWith(Result.success(emptyList<String>()))
                            }
                        }
                }
                labels.asSequence()
                    .take(SCENE_LABELS)
                    .mapNotNull(::sceneWordOf)
                    .distinct()
                    .toList()
            } finally {
                // client 用完就关，不让模型句柄挂在进程里。
                client.close()
            }
        } catch (error: CancellationException) {
            // 协程取消要原样抛出，不能吞成「没有场景」。
            throw error
        } catch (error: Exception) {
            emptyList()
        } finally {
            bitmap.recycle()
        }
    }

    /// 英文标签转中文场景词：按整词命中，没收录的英文直接丢掉，
    /// 免得中文界面里冒出英文噪音。一个标签最多落一个词，避免「夜空」拆成两个。
    private fun sceneWordOf(label: String): String? {
        val tokens = label.lowercase(Locale.US).split(TOKEN_SEPARATOR)
        return tokens.firstNotNullOfOrNull { SCENE_WORDS[it] }
    }

    // MARK: - 关键词

    /// 文件名去掉扩展名 + 相簿名，切成词后去重；命中频率交给上层统计。
    private fun keywordsOf(asset: LocalAsset): List<String> {
        val stem = asset.name.substringBeforeLast('.', asset.name)
        val words = linkedSetOf<String>()
        words += tokensOf(stem)
        words += tokensOf(asset.bucketName)
        return words.toList()
    }

    private fun tokensOf(text: String): List<String> =
        text.split(TOKEN_SEPARATOR)
            .map { it.trim() }
            .filter { it.length >= 2 && !isNoise(it) }

    /// 纯数字、以及 IMG20240101 这类剥掉数字只剩流水号前缀的词都不算关键词。
    private fun isNoise(word: String): Boolean {
        if (word.all { it.isDigit() }) return true
        val letters = word.filterNot { it.isDigit() }.uppercase(Locale.US)
        return letters.isEmpty() || letters in NOISE_WORDS
    }

    // MARK: - 聚合

    private fun buildSnapshot(
        store: Map<Long, Cached>,
        images: List<LocalAsset>,
        analyzed: Int,
        total: Int,
    ): VisionSnapshot {
        // 只认拍摄时间对得上的缓存，换过内容的 id 不参与分组。
        val hits = images.mapNotNull { asset ->
            store[asset.id]?.takeIf { it.timestamp == asset.capturedAtMs }?.hit
        }

        // 人物：只看人数，空组不返回。
        val single = hits.filter { it.faces == 1 }.map { it.id }
        val group = hits.filter { it.faces >= 2 }.map { it.id }
        val people = buildList {
            if (single.isNotEmpty()) add(VisionGroup("单人像", single.size, single))
            if (group.isNotEmpty()) add(VisionGroup("合影", group.size, group))
        }

        // 地点：同名地点（同一格子反查出来的城市）聚一组，多的排前面。
        val places = hits
            .mapNotNull { hit -> hit.place?.let { place -> place to hit.id } }
            .groupBy({ it.first }, { it.second })
            .map { (name, ids) -> VisionGroup(name, ids.size, ids) }
            .sortedByDescending { it.count }

        // 关键词：两张以上照片都出现的词才算，最多 16 组。
        val keywords = hits
            .flatMap { hit -> hit.keywords.map { word -> word to hit.id } }
            .groupBy({ it.first }, { it.second })
            .map { (word, ids) -> VisionGroup(word, ids.size, ids) }
            .filter { it.count >= 2 }
            .sortedByDescending { it.count }
            .take(16)

        // 场景：同一中文场景词聚一组，一张也算，最多 12 组，多的排前面。
        val scenes = hits
            .flatMap { hit -> hit.scenes.map { word -> word to hit.id } }
            .groupBy({ it.first }, { it.second })
            .map { (word, ids) -> VisionGroup(word, ids.size, ids) }
            .filter { it.count >= 1 }
            .sortedByDescending { it.count }
            .take(MAX_SCENE_GROUPS)

        return VisionSnapshot(people, places, keywords, scenes, analyzed, total, working = false)
    }

    // MARK: - 缓存

    /// 读缓存：JSON 形如 `{ "123": { "ts": …, "faces": 1, "place": "…", "keywords": [...], "scenes": [...] } }`。
    /// 旧版本写的缓存没有 `scenes` 字段，按空处理：`indexOnce` 会把这类条目重算一次。
    @Synchronized
    private fun loadedCache(): MutableMap<Long, Cached> {
        cache?.let { return it }
        val store = mutableMapOf<Long, Cached>()
        val raw = prefs.getString(KEY_CACHE, null)
        if (raw != null) {
            runCatching {
                val root = JSONObject(raw)
                root.keys().forEach { key ->
                    val id = key.toLongOrNull() ?: return@forEach
                    val item = root.optJSONObject(key) ?: return@forEach
                    store[id] = Cached(
                        timestamp = item.optLong("ts", 0L),
                        hit = VisionHit(
                            id = id,
                            faces = item.optInt("faces", 0),
                            place = item.optString("place").takeIf { it.isNotBlank() },
                            keywords = stringList(item, "keywords"),
                            scenes = stringList(item, "scenes"),
                        ),
                    )
                }
            }
        }
        cache = store
        return store
    }

    /// 缓存里的一串词；字段缺失（旧缓存）就当空表。
    private fun stringList(item: JSONObject, name: String): List<String> =
        item.optJSONArray(name)?.let { array ->
            (0 until array.length()).mapNotNull { index ->
                array.optString(index).takeIf { it.isNotBlank() }
            }
        }.orEmpty()

    @Synchronized
    private fun persist(store: Map<Long, Cached>) {
        val root = JSONObject()
        store.forEach { (id, entry) ->
            val item = JSONObject()
            item.put("ts", entry.timestamp)
            item.put("faces", entry.hit.faces)
            entry.hit.place?.let { item.put("place", it) }
            val words = JSONArray()
            entry.hit.keywords.forEach { words.put(it) }
            item.put("keywords", words)
            val scenes = JSONArray()
            entry.hit.scenes.forEach { scenes.put(it) }
            item.put("scenes", scenes)
            root.put(id.toString(), item)
        }
        prefs.edit().putString(KEY_CACHE, root.toString()).apply()
    }
}