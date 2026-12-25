package ai.luma.android.mobile

import android.content.Context
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.glance.appwidget.updateAll
import ai.luma.android.core.CloudAccount
import ai.luma.android.core.CloudStore
import ai.luma.android.core.ClientPrefs
import ai.luma.android.core.DeviceKind
import ai.luma.android.core.HostClient
import ai.luma.android.core.HostDiscovery
import ai.luma.android.core.HostEndpoint
import ai.luma.android.core.HostSession
import ai.luma.android.core.HostSourcesCodec
import ai.luma.android.core.HostSourcesPayload
import ai.luma.android.core.HostTVPlaylist
import ai.luma.android.core.LocalAsset
import ai.luma.android.core.LocalGallery
import ai.luma.android.core.LocalSourceStore
import ai.luma.android.core.LocalVision
import ai.luma.android.core.SkillCodeClient
import ai.luma.android.core.SkillCodeException
import ai.luma.android.core.SkillHistoryEntry
import ai.luma.android.core.TrailEntry
import ai.luma.android.core.TrailEpisode
import ai.luma.android.core.TrailStore
import ai.luma.android.core.TrashStore
import ai.luma.android.core.UploadStore
import ai.luma.android.core.Uploader
import ai.luma.android.core.VisionSnapshot
import ai.luma.android.core.WidgetSnapshot
import ai.luma.android.core.WidgetSnapshotStore
import ai.luma.android.core.installSkill
import ai.luma.contract.HostAssetSummary
import ai.luma.contract.HostInfoResponse
import ai.luma.contract.HostPairState
import ai.luma.contract.HostPairStatusResponse
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

enum class PhoneTab(val title: String) {
    Library("图库"),
    TV("电视"),
    Cinema("影院"),
    Resource("资源"),
    Me("我的"),
}

enum class HostStage { Unpaired, Pairing, Ready, Failed }

/// 一次播放：标题 + 地址 + 需要的请求头（站点 / 主机鉴权）。
/// 与 iOS `MobilePlaybackTarget` 对齐：剧集队列、线路、节目单与本集详情都随请求带进播放器。
data class PlayRequest(
    val title: String,
    val subtitle: String? = null,
    val url: String,
    val headers: Map<String, String> = emptyMap(),
    val isHLS: Boolean = url.contains(".m3u8", ignoreCase = true),
    val episodes: List<PlayEpisode> = emptyList(),
    val startIndex: Int = 0,
    val info: PlayInfo? = null,
    val guide: List<ai.luma.android.core.EPGProgram> = emptyList(),
    val channelName: String? = null,
    val channelSubtitle: String? = null,
    val lines: List<PlayLine> = emptyList(),
    val progressKey: String? = null,
    /// 观看足迹用：这条播放属于哪一类、哪个源、封面是什么。
    val sourceID: String = "",
    val sourceName: String = "",
    val kind: String = "cinema",
    val coverURL: String = "",
) {
    val currentEpisode: PlayEpisode? get() = episodes.getOrNull(startIndex)
}

data class PlayEpisode(val title: String, val url: String)

data class PlayLine(
    val sourceName: String,
    val title: String,
    val url: String,
    val headers: Map<String, String> = emptyMap(),
)

data class PlayInfo(
    val title: String,
    val coverURL: String = "",
    val rating: String? = null,
    val duration: String? = null,
    val synopsis: String? = null,
    val facts: List<Pair<String, String>> = emptyList(),
    val cast: List<String> = emptyList(),
    val tags: List<String> = emptyList(),
)

/// 端上的全局状态：一个会话、一份主机图库、一份本机相册、一份源清单。
/// iOS 侧对应 `MobileHostModel` + `MobileSourceStore` + `LocalGallery` 的组合。
class LumaApp(context: Context) {

    val context: Context = context.applicationContext
    val session = HostSession(this.context, DeviceKind.AndroidPhone,
        (Build.MODEL ?: "Android").ifBlank { "Android 手机" })
    val gallery = LocalGallery(this.context)
    /// 端侧识别：人脸数量 / 地点 / 关键词，全部在这台手机上算，结果落在 SharedPreferences。
    val vision = LocalVision(this.context)
    val prefs = AppearancePrefs(this.context)
    val clientPrefs = ClientPrefs(this.context)
    val discovery = HostDiscovery(this.context)
    val skillCode = SkillCodeClient(this.context)
    private val localSourceStore = LocalSourceStore(this.context)
    private val trailStore = TrailStore(this.context)
    private val uploadStore = UploadStore(this.context)
    private val cloudStore = CloudStore(this.context)
    private val widgetStore = WidgetSnapshotStore(this.context)
    /// 小组件只读这份轻量快照：主机名、图库数量、最近在看。
    var widgetSnapshot by mutableStateOf(widgetStore.read())
        private set
    /// 应用内回收站：删除本机照片只在这里记一笔，系统相册里的原文件保持不动。
    private val trashStore = TrashStore(this.context)
    var localSources by mutableStateOf(localSourceStore.payload)
        private set
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    var appearance by mutableStateOf(AppearanceMode.of(prefs.appearance))
        private set
    var tab by mutableStateOf(PhoneTab.Library)
    var stage by mutableStateOf(if (session.isPaired) HostStage.Ready else HostStage.Unpaired)
        private set
    var info by mutableStateOf<HostInfoResponse?>(null)
        private set
    var online by mutableStateOf(false)
        private set
    var loading by mutableStateOf(false)
        private set
    var assets by mutableStateOf<List<HostAssetSummary>>(emptyList())
        private set
    var total by mutableStateOf(0)
        private set
    var sources by mutableStateOf<HostSourcesPayload?>(null)
        private set
    /// 影院源本地覆盖（启停 / 删除 / 测速 / 冷却）与变更计数：
    /// 管理页改完 `bumpCinemaSources()`，影院页的列表随之重算。
    val cinemaSourcePrefs = CinemaSourcePrefs(this.context)
    var cinemaSourceVersion by mutableStateOf(0)
        private set
    var globalSearchOpen by mutableStateOf(false)
    /// 全局搜索交给别的页签继续展示：影院 / 图库消费一次后清空。
    var pendingCinemaQuery by mutableStateOf<String?>(null)
    var pendingLibraryQuery by mutableStateOf<String?>(null)
    var localAssets by mutableStateOf<List<LocalAsset>>(emptyList())
        private set
    var localReady by mutableStateOf(false)
        private set
    /// 最近删除里的条目：界面读这一份，恢复 / 清空后立刻刷新。
    var trashItems by mutableStateOf(trashStore.all())
        private set

    var toastMessage by mutableStateOf<String?>(null)
        private set

    var showPairing by mutableStateOf(false)

    // MARK: - 图库：收藏、已回传、AI 助手

    /// 收藏：与 iOS 一样先只存在本机；主机条目的 `isFavorite` 作为初始值一起显示。
    var favorites by mutableStateOf(prefs.favorites)
        private set

    /// 已回传的本机资产 id：网格左下角画云勾，和 iOS 的「已回传云勾」对齐。
    var syncedLocalIDs by mutableStateOf(uploadStore.ledger().keys)
        private set

    var assistantOpen by mutableStateOf(false)
        private set
    var assistantSeed by mutableStateOf<String?>(null)
        private set
    var assistantContext by mutableStateOf("图库")
        private set

    fun openAssistant(context: String = assistantContext, seed: String? = null) {
        assistantContext = context
        assistantSeed = seed
        assistantOpen = true
    }

    fun closeAssistant() {
        assistantOpen = false
        assistantSeed = null
    }

    fun isFavorite(key: String): Boolean = key in favorites

    fun toggleFavorite(key: String) {
        favorites = if (key in favorites) favorites - key else favorites + key
        prefs.favorites = favorites
    }

    fun isSynced(localID: Long): Boolean = localID.toString() in syncedLocalIDs

    private fun refreshSyncedIDs() {
        syncedLocalIDs = uploadStore.ledger().keys
    }

    /// 全屏查看 / 播放时把底部栏藏起来：iOS 用 fullScreenCover 盖住根视图，
    /// Compose 这边由页面主动置位，根视图据此收掉胶囊栏与渐隐。
    var immersive by mutableStateOf(false)

    /// 全局播放请求：任意页面发起，播放器铺在最上层（与 iOS `MobilePlaybackCenter` 同一职责）。
    var playRequest by mutableStateOf<PlayRequest?>(null)
        private set

    fun play(request: PlayRequest) {
        playRequest = request
    }

    fun stopPlayback() {
        playRequest = null
    }

    private var loadJob: Job? = null
    private val loadMutex = Mutex()
    private var sourcesSyncedAt = 0L
    private var lastSyncedAt = 0L

    fun start() {
        // 启动时清掉过期记录；只丢回收站里的记录，不碰系统相册。
        trashStore.prune()
        trashItems = trashStore.all()
        widgetSnapshot = widgetStore.read()
        if (session.isPaired) refresh() else stage = HostStage.Unpaired
        refreshSyncedIDs()
    }

    private var widgetSyncedAt = 0L

    /// 小组件刷新：失败静默；播放进度每 2 秒落一次，这里做 15 秒节流。
    private fun syncWidget(force: Boolean = false) {
        val now = System.currentTimeMillis()
        if (!force && now - widgetSyncedAt < 15_000) return
        widgetSyncedAt = now
        scope.launch { runCatching { LumaWidget().updateAll(context) } }
    }

    private var autoUploadTried = false

    /// 与 iOS `autoStart` 对齐：连上主机、开着自动回传、且在 Wi-Fi（若仅 Wi-Fi）时，
    /// 进图库后静默开始回传；失败不打断首屏，结果只写进「我的 › 相册回传」。
    fun maybeAutoUpload() {
        if (autoUploadTried || !session.isPaired || !clientPrefs.autoUpload) return
        if (clientPrefs.wifiOnlyUpload && !Uploader.isWiFi(context)) return
        autoUploadTried = true
        scope.launch {
            if (!localReady) {
                localAssets = loadVisibleLocal()
                localReady = true
            }
            if (uploadStore.pendingAssets(localAssets).isEmpty()) return@launch
            startUpload()
        }
    }

    fun changeAppearance(mode: AppearanceMode) {
        appearance = mode
        prefs.appearance = mode.raw
    }

    fun showToast(message: String) {
        toastMessage = message
        scope.launch {
            delay(1800)
            if (toastMessage == message) toastMessage = null
        }
    }

    fun pair(address: String, code: String, onDone: (String?) -> Unit) {
        scope.launch {
            stage = HostStage.Pairing
            runCatching { session.pair(address, code) }
                .onSuccess { host ->
                    info = host
                    stage = HostStage.Ready
                    online = true
                    onDone(null)
                    refresh()
                }
                .onFailure { error ->
                    stage = HostStage.Failed
                    onDone(error.message ?: "配对失败")
                }
        }
    }

    fun unpair() {
        session.unpair()
        info = null
        assets = emptyList()
        total = 0
        online = false
        sources = null
        stage = HostStage.Unpaired
    }

    fun refresh() {
        if (!session.isPaired) {
            stage = HostStage.Unpaired
            return
        }
        loadJob?.cancel()
        loadJob = scope.launch {
            loadMutex.withLock {
                loading = true
                try {
                    val fresh = session.info()
                    info = fresh
                    val page = session.page(offset = 0, limit = 60)
                    if (page != null) {
                        assets = page.items
                        total = page.total
                        widgetSnapshot = widgetStore.updateLibrary(fresh?.hostName, page.total)
                        syncWidget(force = true)
                    }
                    online = true
                    stage = HostStage.Ready
                    lastSyncedAt = System.currentTimeMillis()
                    refreshSources(force = true)
                } catch (error: Exception) {
                    online = false
                    if (assets.isEmpty()) stage = HostStage.Failed
                    showToast("连不上主机 · ${error.message ?: "网络异常"}")
                } finally {
                    loading = false
                }
            }
        }
    }

    fun loadMore() {
        if (loading || !session.isPaired || assets.size >= total) return
        scope.launch {
            loading = true
            try {
                val page = session.page(offset = assets.size, limit = 60) ?: return@launch
                val known = assets.map { it.id }.toSet()
                assets = assets + page.items.filter { it.id !in known }
            } catch (error: Exception) {
                showToast("加载更多失败 · 先看看已经加载的")
            } finally {
                loading = false
            }
        }
    }

    fun refreshSources(force: Boolean = false) {
        if (!session.isPaired) return
        val now = System.currentTimeMillis()
        if (!force && now - sourcesSyncedAt < 15_000) return
        scope.launch {
            val payload = session.sources()
            if (payload != null) {
                sources = payload
                sourcesSyncedAt = System.currentTimeMillis()
            }
        }
    }

    fun refreshIfStale(intervalMs: Long = 45_000) {
        val now = System.currentTimeMillis()
        if (!online || loading || now - lastSyncedAt < intervalMs) return
        refresh()
    }

    /// 本机相册：授权后读 MediaStore；没授权就先把空列表亮出来，不阻塞首屏。
    fun loadLocal() {
        scope.launch {
            localAssets = loadVisibleLocal()
            localReady = true
        }
    }

    fun requestLocalReload() {
        scope.launch { localAssets = loadVisibleLocal() }
    }

    /// 读本机相册并剔除回收站里的条目：上传队列、回传扫描与端侧索引都只看还在图库里的照片。
    private suspend fun loadVisibleLocal(): List<LocalAsset> {
        val hidden = trashStore.all().map { it.id }.toSet()
        return gallery.load().filterNot { it.id in hidden }
    }

    /// 删除本机照片：从拾光图库移到应用内回收站，系统相册里的原文件保持不动。
    fun moveToTrash(asset: LocalAsset) {
        trashStore.add(asset)
        localAssets = localAssets.filterNot { it.id == asset.id }
        trashItems = trashStore.all()
        showToast("已移入最近删除 · 可在图库菜单恢复")
    }

    /// 从回收站恢复：删掉记录后重新读一遍本机相册，条目立刻回到图库。
    fun restoreFromTrash(id: Long) {
        trashStore.restore(id)
        trashItems = trashStore.all()
        requestLocalReload()
        showToast("已恢复到图库")
    }

    fun clearTrash() {
        trashStore.clear()
        trashItems = trashStore.all()
        showToast("回收站已清空")
    }

    // MARK: - 端侧识别：人物 / 地点 / 关键词

    /// 最近一次索引的结果：精选集的分类磁贴、聚合导轨与识别页都读这一份。
    var visionSnapshot by mutableStateOf<VisionSnapshot?>(null)
        private set

    /// 索引是否在跑：界面据此显示「本机识别 x/y」与细进度条，也用来避免重复开跑。
    var visionWorking by mutableStateOf(false)
        private set

    /// 实时进度 (已分析, 总数)：索引从 IO 线程回调，专门留给进度行用。
    var visionProgress by mutableStateOf(0 to 0)
        private set

    /// 进精选集时调用：后台把没分析过的图片过一遍；已经在跑就直接忽略。
    fun refreshVision() {
        if (visionWorking) return
        visionWorking = true
        scope.launch {
            try {
                if (localAssets.isEmpty() && !localReady) {
                    // 等同 loadLocal，但这里要等照片读出来再开始索引。
                    localAssets = loadVisibleLocal()
                    localReady = true
                }
                visionSnapshot = vision.indexOnce(localAssets) { done, total ->
                    visionProgress = done to total
                }
            } catch (error: kotlinx.coroutines.CancellationException) {
                // 协程取消原样抛出，缓存里已经算过的部分下次直接复用。
                throw error
            } catch (error: Exception) {
                // 读图失败就保留上一份快照，界面继续显示旧数字。
            } finally {
                visionWorking = false
            }
        }
    }

    /// 系统分享入库：与 iOS 的 Share Extension 对齐，收到图片 / 视频后直接回传主机。
    fun importShared(uri: Uri) {
        val endpoint = session.endpoint
        val token = session.token
        if (endpoint == null || token == null) {
            showToast("先连接主机 · 分享的内容需要回传到 Mac")
            return
        }
        scope.launch {
            val resolver = context.contentResolver
            val type = runCatching { resolver.getType(uri) }.getOrNull().orEmpty()
            val isVideo = type.startsWith("video")
            val name = runCatching {
                resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
                    if (cursor.moveToFirst()) cursor.getString(0) else null
                }
            }.getOrNull() ?: "分享的${if (isVideo) "视频" else "照片"}"
            val asset = LocalAsset(
                id = 0,
                uri = uri,
                name = name,
                capturedAtMs = System.currentTimeMillis(),
                isVideo = isVideo,
                durationMs = 0,
                width = 0,
                height = 0,
                bucketID = -1,
                bucketName = "分享",
            )
            showToast("正在回传 · $name")
            try {
                val result = kotlinx.coroutines.withContext(Dispatchers.IO) {
                    Uploader.import(context, endpoint, token, asset)
                }
                showToast(if (result.duplicate) "已在主机图库中" else "已加入主机图库")
                refresh()
            } catch (error: Exception) {
                showToast("分享入库失败 · ${error.message ?: "网络中断"}")
            }
        }
    }

    fun hostThumbURL(id: String, pixel: Int = 320): String? = session.thumbURL(id, pixel)

    fun hostAuthHeaders(): Map<String, String> = session.authHeaders()

    // MARK: - 源清单：主机在前，本机新增的在后

    val televisionSources: List<HostTVPlaylist>
        get() = sources?.television.orEmpty() + localSources.television

    val cinemaSources: List<ai.luma.android.core.HostCatalogSource>
        get() {
            // 读一次版本号：管理页启停 / 删除 / 冷却变化后，影院页能立刻重算。
            @Suppress("UNUSED_VARIABLE") val version = cinemaSourceVersion
            return allCinemaSources.filter { source ->
                val key = cinemaSourcePrefs.key(source.id, source.baseURL)
                source.isEnabled &&
                    !cinemaSourcePrefs.isDisabled(key) &&
                    !cinemaSourcePrefs.isRemoved(key) &&
                    !cinemaSourcePrefs.isCoolingDown(key)
            }
        }

    /// 未经启停 / 冷却过滤的影院源全集：空态要能分清「一个源都没有」和「源都在冷却」。
    val allCinemaSources: List<ai.luma.android.core.HostCatalogSource>
        get() = sources?.cinema.orEmpty() + localSources.cinema

    fun bumpCinemaSources() {
        cinemaSourceVersion += 1
    }

    fun openGlobalSearch() {
        globalSearchOpen = true
    }

    fun closeGlobalSearch() {
        globalSearchOpen = false
    }

    val catalogSources: List<ai.luma.android.core.HostCatalogSource>
        get() = sources?.catalog.orEmpty() + localSources.catalog

    fun addTelevision(name: String, url: String): String? {
        val error = localSourceStore.addTelevision(name, url)
        if (error == null) localSources = localSourceStore.payload
        return error
    }

    fun addCatalog(kind: String, name: String, url: String): String? {
        val error = localSourceStore.addCatalog(kind, name, url)
        if (error == null) localSources = localSourceStore.payload
        return error
    }

    fun removeTelevision(id: String) {
        localSourceStore.removeTelevision(id)
        localSources = localSourceStore.payload
    }

    fun removeCatalog(id: String) {
        localSourceStore.removeCatalog(id)
        localSources = localSourceStore.payload
    }

    // MARK: - 我的：本机名称与功能拾起

    var deviceName by mutableStateOf(clientPrefs.deviceName)
        private set
    var featureLibrary by mutableStateOf(clientPrefs.featureLibrary)
        private set
    var featureTV by mutableStateOf(clientPrefs.featureTV)
        private set
    var featureCinema by mutableStateOf(clientPrefs.featureCinema)
        private set
    var featureResource by mutableStateOf(clientPrefs.featureResource)
        private set

    fun updateDeviceName(name: String) {
        deviceName = name.trim()
        clientPrefs.deviceName = deviceName
        session.updateDeviceName(deviceName)
    }

    fun isFeatureOn(tab: PhoneTab): Boolean = when (tab) {
        PhoneTab.Library -> featureLibrary
        PhoneTab.TV -> featureTV
        PhoneTab.Cinema -> featureCinema
        PhoneTab.Resource -> featureResource
        PhoneTab.Me -> true
    }

    fun setFeature(tab: PhoneTab, enabled: Boolean) {
        when (tab) {
            PhoneTab.Library -> { featureLibrary = enabled; clientPrefs.featureLibrary = enabled }
            PhoneTab.TV -> { featureTV = enabled; clientPrefs.featureTV = enabled }
            PhoneTab.Cinema -> { featureCinema = enabled; clientPrefs.featureCinema = enabled }
            PhoneTab.Resource -> { featureResource = enabled; clientPrefs.featureResource = enabled }
            PhoneTab.Me -> return
        }
        if (this.tab == tab && !enabled) {
            this.tab = visibleTabs().firstOrNull() ?: PhoneTab.Me
        }
    }

    /// 底部栏只出现开着的页签；「我的」常驻，否则设置就进不去了。
    fun visibleTabs(): List<PhoneTab> =
        listOf(PhoneTab.Library, PhoneTab.TV, PhoneTab.Cinema, PhoneTab.Resource, PhoneTab.Me)
            .filter { isFeatureOn(it) }

    // MARK: - 免输入配对（主机上点「允许」）

    data class PairingPrompt(
        val hostName: String,
        val verifyCode: String,
        val requestID: String,
        val clientToken: String,
        val endpoint: HostEndpoint,
        val expiresAtEpoch: Int,
    )

    var pairingPrompt by mutableStateOf<PairingPrompt?>(null)
        private set
    var pairingError by mutableStateOf<String?>(null)
        private set
    private var pairingJob: Job? = null

    fun clearPairingError() {
        pairingError = null
    }

    fun startPairRequest(host: HostDiscovery.DiscoveredHost) {
        pairingJob?.cancel()
        pairingError = null
        val endpoint = HostEndpoint(host.host, host.port)
        val clientToken = java.util.UUID.randomUUID().toString().replace("-", "")
        pairingJob = scope.launch {
            try {
                val pending = kotlinx.coroutines.withContext(Dispatchers.IO) {
                    HostClient.requestPair(
                        endpoint,
                        session.deviceID,
                        deviceName.ifBlank { session.deviceNameSnapshot() },
                        session.kind(),
                        clientToken,
                    )
                }
                pairingPrompt = PairingPrompt(
                    hostName = pending.hostName.ifBlank { host.name },
                    verifyCode = pending.verifyCode,
                    requestID = pending.requestID,
                    clientToken = clientToken,
                    endpoint = endpoint,
                    expiresAtEpoch = pending.expiresAtEpoch,
                )
                while (true) {
                    delay(1000)
                    val status = kotlinx.coroutines.withContext(Dispatchers.IO) {
                        HostClient.pairStatus(endpoint, pending.requestID, clientToken)
                    }
                    when (status.state) {
                        HostPairState.APPROVED -> {
                            acceptPairing(status, endpoint)
                            return@launch
                        }
                        HostPairState.DENIED -> {
                            pairingError = "主机拒绝了这次连接"
                            break
                        }
                        HostPairState.EXPIRED -> {
                            pairingError = "等待超时 · 在 Mac 上点「允许」再试一次"
                            break
                        }
                        else -> {
                            if (System.currentTimeMillis() / 1000 > pending.expiresAtEpoch) {
                                pairingError = "等待超时 · 在 Mac 上点「允许」再试一次"
                                break
                            }
                        }
                    }
                }
                pairingPrompt = null
            } catch (error: Exception) {
                pairingPrompt = null
                pairingError = when (error) {
                    is ai.luma.android.core.LumaApiException.Http ->
                        if (error.code == 404) "这台主机不支持免输入配对 · 用手动添加" else "主机返回 ${error.code}"
                    else -> error.message ?: "连不上主机"
                }
            }
        }
    }

    fun cancelPairing() {
        pairingJob?.cancel()
        pairingJob = null
        pairingPrompt = null
    }

    private fun acceptPairing(status: HostPairStatusResponse, endpoint: HostEndpoint) {
        val pair = status.pair
        if (pair == null) {
            pairingError = "主机没有返回令牌 · 再试一次"
            pairingPrompt = null
            return
        }
        session.adopt(endpoint, pair.token, pair.hostID, pair.hostName)
        stage = HostStage.Ready
        online = true
        pairingPrompt = null
        showToast("已连接 ${pair.hostName}")
        refresh()
    }

    /// 已连接主机的手动重连：点一下立刻有转圈，结果用一条 toast 说清楚。
    fun reconnect() {
        if (loading) return
        scope.launch {
            refresh()
            showToast(
                when {
                    online -> "已重新读取 ${info?.hostName ?: "主机"}"
                    assets.isNotEmpty() -> "连不上主机 · 现在看的是本机缓存"
                    else -> "主机没回应 · 确认 Mac 开着「主机模式」"
                },
            )
        }
    }

    // MARK: - 技能码

    suspend fun redeemSkill(code: String): String? {
        val resolved = try {
            skillCode.resolve(
                code = code,
                host = session.client,
                serviceAddress = clientPrefs.skillServiceAddress,
                deviceID = session.deviceID,
            )
        } catch (error: SkillCodeException) {
            return error.message ?: "兑换失败"
        } catch (error: Exception) {
            return error.message ?: "兑换失败"
        }
        var added = 0
        var skipped = 0
        resolved.configs.forEach { config ->
            runCatching { localSourceStore.installSkill(config) }
                .onSuccess { if (it) added++ else skipped++ }
                .onFailure { skipped++ }
        }
        localSources = localSourceStore.payload
        skillCode.applyToHost(session.client, resolved.response.codeID, session.deviceID, resolved.configs)
        skillCode.record(
            SkillHistoryEntry(
                code = code,
                sourceNames = resolved.configs.map { it.name },
                installedCount = added,
                redeemedAt = System.currentTimeMillis(),
                serviceName = session.hostName ?: clientPrefs.skillServiceAddress.ifBlank { null },
            ),
        )
        refreshSources(force = true)
        return when {
            added > 0 -> "兑换成功 · 已装 $added 个源" + if (skipped > 0) "，跳过 $skipped 个" else ""
            skipped > 0 -> "这些源已经装过了"
            else -> "这份技能码里没有可用的源"
        }
    }

    fun skillHistory(): List<SkillHistoryEntry> = skillCode.history()

    // MARK: - 观看足迹

    var trailEntries by mutableStateOf(trailStore.all())
        private set

    fun refreshTrail() {
        trailEntries = trailStore.all()
    }

    fun recordTrail(request: PlayRequest, positionMs: Long, durationMs: Long) {
        val episode = request.currentEpisode
        val percent = if (durationMs > 0) {
            ((positionMs.coerceAtLeast(0) * 100) / durationMs).toInt().coerceIn(0, 100)
        } else {
            0
        }
        widgetSnapshot = widgetStore.updateTrail(
            title = request.title,
            subtitle = request.channelName ?: episode?.title ?: request.subtitle,
            progress = percent,
            kind = request.kind,
        )
        syncWidget()
        trailStore.record(
            TrailEntry(
                key = request.progressKey ?: request.url,
                kind = request.kind,
                sourceID = request.sourceID,
                sourceName = request.sourceName,
                title = request.title,
                subtitle = request.channelName ?: episode?.title ?: request.subtitle,
                coverURL = request.coverURL,
                url = episode?.url ?: request.url,
                headers = request.headers,
                episodes = request.episodes.map { TrailEpisode(it.title, it.url) },
                index = request.startIndex,
                positionMs = positionMs,
                durationMs = durationMs,
                isLive = request.kind == "tv",
                updatedAt = System.currentTimeMillis(),
            ),
        )
        trailEntries = trailStore.all()
    }

    fun playTrail(entry: TrailEntry) {
        play(
            PlayRequest(
                title = entry.title,
                subtitle = entry.subtitle,
                url = entry.url,
                headers = entry.headers,
                episodes = entry.episodes.map { PlayEpisode(it.title, it.url) },
                startIndex = entry.index,
                channelName = if (entry.isLive) entry.subtitle else null,
                progressKey = entry.key,
                sourceID = entry.sourceID,
                sourceName = entry.sourceName,
                kind = entry.kind,
                coverURL = entry.coverURL,
            ),
        )
    }

    fun removeTrail(key: String) {
        trailStore.remove(key)
        trailEntries = trailStore.all()
    }

    // MARK: - 相册回传

    data class UploadItem(val asset: LocalAsset, val phase: String = "queued", val message: String? = null)

    var uploadItems by mutableStateOf<List<UploadItem>>(emptyList())
        private set
    var uploadRunning by mutableStateOf(false)
        private set
    var uploadDone by mutableStateOf(0)
        private set
    var uploadMessage by mutableStateOf<String?>(null)
        private set
    private var uploadJob: Job? = null

    val uploadSyncedCount: Int get() = uploadStore.ledger().size

    fun scanUploads() {
        scope.launch {
            if (!localReady) {
                localAssets = loadVisibleLocal()
                localReady = true
            }
            uploadItems = uploadStore.pendingAssets(localAssets).map { UploadItem(it) }
            uploadMessage = if (uploadItems.isEmpty()) "本机照片都已回传" else null
        }
    }

    fun startUpload() {
        if (uploadRunning) return
        val endpoint = session.endpoint
        val token = session.token
        if (endpoint == null || token == null) {
            uploadMessage = "还没连接主机 · 先在「主机」里连上 Mac"
            return
        }
        if (clientPrefs.wifiOnlyUpload && !Uploader.isWiFi(context)) {
            uploadMessage = "当前不是 Wi-Fi · 关掉「仅 Wi-Fi 回传」再试"
            return
        }
        uploadRunning = true
        uploadDone = 0
        uploadMessage = null
        uploadJob = scope.launch {
            if (!localReady) {
                localAssets = loadVisibleLocal()
                localReady = true
            }
            val pending = uploadStore.pendingAssets(localAssets)
            uploadItems = pending.map { UploadItem(it) }
            if (pending.isEmpty()) {
                uploadRunning = false
                uploadMessage = "没有待回传的照片"
                return@launch
            }
            uploadDone = 0
            var uploaded = 0
            var duplicated = 0
            var failed = 0
            for (item in pending) {
                uploadItems = uploadItems.map { if (it.asset.id == item.id) it.copy(phase = "uploading") else it }
                try {
                    val result = kotlinx.coroutines.withContext(Dispatchers.IO) {
                        Uploader.import(context, endpoint, token, item)
                    }
                    uploadStore.mark(item.id.toString(), result.assetID)
                    refreshSyncedIDs()
                    uploadItems = uploadItems.map {
                        if (it.asset.id == item.id) {
                            it.copy(phase = if (result.duplicate) "duplicate" else "done")
                        } else it
                    }
                    if (result.duplicate) duplicated++ else uploaded++
                } catch (error: Exception) {
                    uploadItems = uploadItems.map {
                        if (it.asset.id == item.id) {
                            it.copy(phase = "failed", message = uploadFailure(error))
                        } else it
                    }
                    failed++
                }
                uploadDone++
            }
            uploadRunning = false
            uploadMessage = "回传完成：新增 $uploaded 项" +
                (if (duplicated > 0) "，已存在 $duplicated 项" else "") +
                (if (failed > 0) "，失败 $failed 项" else "")
            refresh()
        }
    }

    fun cancelUpload() {
        uploadJob?.cancel()
        uploadJob = null
        uploadRunning = false
        uploadMessage = "已停止回传，已完成 $uploadDone 项"
    }

    private fun uploadFailure(error: Exception): String = when (error) {
        is ai.luma.android.core.LumaApiException.Unauthorized -> "令牌失效"
        is ai.luma.android.core.LumaApiException.Http -> "主机返回 ${error.code}"
        else -> "网络中断"
    }

    // MARK: - 网盘

    var cloudAccounts by mutableStateOf(cloudStore.accounts())
        private set

    fun addCloudAccount(account: CloudAccount) {
        cloudStore.add(account)
        cloudAccounts = cloudStore.accounts()
    }

    fun removeCloudAccount(id: String) {
        cloudStore.remove(id)
        cloudAccounts = cloudStore.accounts()
    }
}

/// 表现层偏好：外观模式与图库列数。iOS 用 `@AppStorage`，Android 用私有 SharedPreferences。
class AppearancePrefs(context: Context) {
    private val prefs = context.getSharedPreferences("luma.prefs", Context.MODE_PRIVATE)

    var appearance: String
        get() = prefs.getString("appearance", "light") ?: "light"
        set(value) = prefs.edit().putString("appearance", value).apply()

    var libraryColumns: Int
        get() = prefs.getInt("library.columns", 3)
        set(value) = prefs.edit().putInt("library.columns", value).apply()

    var nightMode: Boolean
        get() = prefs.getBoolean("night", false)
        set(value) = prefs.edit().putBoolean("night", value).apply()

    var videoBadge: Boolean
        get() = prefs.getBoolean("library.videoBadge", true)
        set(value) = prefs.edit().putBoolean("library.videoBadge", value).apply()

    var showAssistantOrb: Boolean
        get() = prefs.getBoolean("assistant.orb", false)
        set(value) = prefs.edit().putBoolean("assistant.orb", value).apply()

    /// 图库收藏（端上）：key 为 `host:<id>` / `local:<id>`。
    var favorites: Set<String>
        get() = prefs.getStringSet("library.favorites", emptySet()) ?: emptySet()
        set(value) = prefs.edit().putStringSet("library.favorites", value).apply()

    /// 搜索历史：按行拼在一条字符串里，保留顺序。
    fun searchHistory(): List<String> =
        (prefs.getString("library.searchHistory", "") ?: "")
            .split("\n")
            .map { it.trim() }
            .filter { it.isNotEmpty() }

    fun recordSearch(term: String) {
        val text = term.trim()
        if (text.isEmpty()) return
        val next = (listOf(text) + searchHistory().filterNot { it.equals(text, ignoreCase = true) })
            .take(20)
        prefs.edit().putString("library.searchHistory", next.joinToString("\n")).apply()
    }

    fun clearSearchHistory() {
        prefs.edit().remove("library.searchHistory").apply()
    }

    var orbDX: Float
        get() = prefs.getFloat("assistant.orb.dx", 0f)
        set(value) = prefs.edit().putFloat("assistant.orb.dx", value).apply()

    var orbDY: Float
        get() = prefs.getFloat("assistant.orb.dy", 0f)
        set(value) = prefs.edit().putFloat("assistant.orb.dy", value).apply()
}