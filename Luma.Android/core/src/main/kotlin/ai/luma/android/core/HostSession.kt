package ai.luma.android.core

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.util.LruCache
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/// 客户端会话：配对 → 读信息 → 翻页 → 取缩略图。两个 App 模块各自持有自己的实例。
class HostSession(context: Context, private val kind: DeviceKind, deviceName: String) {

    private val store = PairingStore(context)
    private var deviceName = deviceName

    val deviceID: String = store.deviceID(kind.wire)

    var endpoint: HostEndpoint? = store.endpoint
        private set
    var token: String? = store.token
        private set
    var hostName: String? = store.hostName
        private set

    val isPaired: Boolean get() = endpoint != null && token != null

    val client: HostClient?
        get() = endpoint?.let { HostClient(it, token) }

    /// 本机名称改了以后，下一次配对 / 请求连接就用新名字。
    fun updateDeviceName(name: String) {
        deviceName = name.ifBlank { deviceName }
    }

    fun kind(): DeviceKind = kind

    fun deviceNameSnapshot(): String = deviceName

    /// 免输入配对（主机上点「允许」）成功后，把令牌落到本机。
    fun adopt(endpoint: HostEndpoint, token: String, hostID: String, hostName: String) {
        store.save(endpoint, token, hostID, hostName)
        this.endpoint = endpoint
        this.token = token
        this.hostName = hostName
    }

    suspend fun pair(address: String, code: String): HostInfo = withContext(Dispatchers.IO) {
        val target = HostEndpoint.parse(address) ?: throw LumaApiException.Transport("地址格式不对，示例：192.168.1.20:8790")
        if (code.length != 6 || code.any { !it.isDigit() }) {
            throw LumaApiException.Transport("配对码是 6 位数字")
        }
        val result = HostClient.pair(target, code, deviceID, deviceName, kind)
        store.save(target, result.token, result.hostID, result.hostName)
        endpoint = target
        token = result.token
        hostName = result.hostName
        HostClient(target, result.token).info()
    }

    /// 读主机信息。必须切到 IO 线程：Android 主线程不允许发网络请求。
    suspend fun info(): HostInfo? = withContext(Dispatchers.IO) {
        val client = client ?: return@withContext null
        try {
            client.info()
        } catch (error: LumaApiException.Unauthorized) {
            unpair()
            throw error
        }
    }

    suspend fun page(offset: Int = 0, limit: Int = 60): QueryPage? = withContext(Dispatchers.IO) {
        val client = client ?: return@withContext null
        try {
            client.query(offset, limit)
        } catch (error: LumaApiException.Unauthorized) {
            unpair()
            throw error
        }
    }

    suspend fun thumbnail(id: String, pixel: Int = 320): Bitmap? = withContext(Dispatchers.IO) {
        ThumbCache.get(id)?.let { return@withContext it }
        val client = client ?: return@withContext null
        val bytes = try {
            client.thumbnail(id, pixel)
        } catch (error: LumaApiException.Unauthorized) {
            unpair()
            return@withContext null
        } ?: return@withContext null
        val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size) ?: return@withContext null
        ThumbCache.put(id, bitmap)
        bitmap
    }

    /// 按相簿 / 分类范围翻页：`/v1/query?scope=<scope>`，与 iPad 的 `HostScopedLibraryView` 同一口径。
    suspend fun scopedPage(scope: String, offset: Int = 0, limit: Int = 60): QueryPage? =
        withContext(Dispatchers.IO) {
            val client = client ?: return@withContext null
            runCatching {
                val body = client.raw(
                    "${HostRoutes.query}?scope=${java.net.URLEncoder.encode(scope, "UTF-8")}" +
                        "&offset=$offset&limit=$limit"
                )
                HostApiJson.decode(ai.luma.contract.HostQueryResponse.serializer(), body)
            }.getOrNull()
        }

    /// 主机的源清单：影院 / 资源 / 电视。主机没连上时返回 null，界面退回本机配置。
    suspend fun sources(): HostSourcesPayload? = withContext(Dispatchers.IO) {
        val client = client ?: return@withContext null
        runCatching { HostSourcesCodec.decode(client.raw(HostRoutes.sources)) }.getOrNull()
    }

    suspend fun albums(): List<ai.luma.contract.HostAlbumNode> = withContext(Dispatchers.IO) {
        val client = client ?: return@withContext emptyList()
        runCatching {
            val body = client.raw(HostRoutes.libraryAlbums)
            val catalog = HostApiJson.decode(ai.luma.contract.HostAlbumCatalog.serializer(), body)
            catalog.nodes
        }.getOrDefault(emptyList())
    }

    /// 主机分类目录：与 iPad 的「全部分类」同源，包含分组与场景两类。
    suspend fun categories(): ai.luma.contract.HostCategoryCatalog? = withContext(Dispatchers.IO) {
        val client = client ?: return@withContext null
        runCatching {
            HostApiJson.decode(
                ai.luma.contract.HostCategoryCatalog.serializer(),
                client.raw(HostRoutes.libraryCategories),
            )
        }.getOrNull()
    }

    suspend fun counts(): ai.luma.contract.HostLibraryCounts? = withContext(Dispatchers.IO) {
        val client = client ?: return@withContext null
        runCatching {
            HostApiJson.decode(ai.luma.contract.HostLibraryCounts.serializer(),
                client.raw(HostRoutes.libraryCounts))
        }.getOrNull()
    }

    suspend fun detail(id: String): ai.luma.contract.HostAssetDetail? = withContext(Dispatchers.IO) {
        val client = client ?: return@withContext null
        runCatching { client.assetDetail(id) }.getOrNull()
    }

    suspend fun playbackTicket(id: String): ai.luma.contract.HostPlaybackTicket? =
        withContext(Dispatchers.IO) {
            val client = client ?: return@withContext null
            runCatching { client.playbackTicket(id) }.getOrNull()
        }

    fun assetURL(id: String): String? = client?.assetURL(id)

    fun thumbURL(id: String, pixel: Int = 320): String? = client?.thumbURL(id, pixel)

    fun authHeaders(): Map<String, String> = client?.authorizedHeaders().orEmpty()

    /// AI 助手：主机有模型就回答，没连主机返回 null。异常交给界面显示原因。
    suspend fun askAssistant(question: String, context: String = ""): Pair<String, String>? =
        withContext(Dispatchers.IO) {
            client?.askAssistant(question, context)
        }

    fun unpair() {
        store.clear()
        endpoint = null
        token = null
        hostName = null
        ThumbCache.clear()
    }
}

/// 上层只读解析：契约 DTO 的宽松解码口径与 `HostClient` 内部保持一致。
object HostApiJson {
    private val json = kotlinx.serialization.json.Json {
        ignoreUnknownKeys = true
        encodeDefaults = true
    }

    fun <T> decode(deserializer: kotlinx.serialization.DeserializationStrategy<T>, body: String): T =
        json.decodeFromString(deserializer, body)
}

/// 缩略图内存缓存：网格滚动时避免重复请求。磁盘缓存属于「离线」阶段，暂不做。
object ThumbCache {
    private val cache = LruCache<String, Bitmap>(160)

    fun get(id: String): Bitmap? = cache.get(id)

    fun put(id: String, bitmap: Bitmap) {
        cache.put(id, bitmap)
    }

    fun clear() {
        cache.evictAll()
    }
}