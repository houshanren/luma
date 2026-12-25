package ai.luma.android.tv.cinema

import ai.luma.android.core.CatalogCategory
import ai.luma.android.core.CatalogDetail
import ai.luma.android.core.CatalogEpisode
import ai.luma.android.core.CatalogFilter
import ai.luma.android.core.CatalogItem
import ai.luma.android.core.CatalogPage
import ai.luma.android.core.CatalogProvider
import ai.luma.android.core.CatalogProviders
import ai.luma.android.core.CatalogSource
import ai.luma.android.core.CatalogStreamInfo
import ai.luma.android.core.HostCatalogSource
import ai.luma.android.core.HostCategory
import ai.luma.android.core.HostSession
import ai.luma.android.core.LocalSourceStore
import ai.luma.android.core.RegionCapabilities
import ai.luma.android.core.RegionMatcher
import ai.luma.android.tv.data.bundledCinemaSources
import ai.luma.android.tv.data.TvDiag
import android.content.Context
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.selects.select
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.ConcurrentHashMap
import kotlin.coroutines.coroutineContext
import java.util.Locale

/// 影院数据源编排：源合并 → 拉列表 → 跨源归并 → 打分排版。
/// 对齐 iOS `MobileCinemaHome` 的思路，但栏目按 TV 端遥控器的扫片节奏收敛过。
class TvCinemaRepository(
    private val context: Context,
    private val session: HostSession?,
) {

    private val bundled: List<HostCatalogSource> by lazy { bundledCinemaSources(context) }
    private val local = LocalSourceStore(context)

    /// 源管理的本地覆盖层：停用 / 删除 / 上次测速都记在这里，不动主机下发的配置。
    private val sourcePrefs = TvCinemaSourcePrefs(context)

    /// 聚合结果的磁盘缓存：冷启动先把上次的片单铺出来。
    private val cache = TvCinemaCacheStore(context)

    /// 详情缓存：同一部片反复进出详情、多源竞速补集数时都不必重抓同一份 HTML。
    private val detailCache = TvCinemaDetailCache(context)

    /// 源站分类树：`type_id` → 电影 / 剧集。同名分类（电影「剧情」/ 剧集「剧情」）
    /// 只能靠它回到父级判断，光看分类名会把两边串在一起。源配置变化时整份作废。
    private val typeKinds = ConcurrentHashMap<String, Map<String, CinemaKind>>()

    fun cachedHome(): CinemaHome? = runCatching { cache.loadHome() }.getOrNull()

    suspend fun cachedHomeAsync(): CinemaHome? = withContext(Dispatchers.IO) {
        runCatching { cache.loadHome() }.getOrNull()
    }

    fun cachedChannel(channel: CinemaChannel): List<CinemaCard>? = cache.loadChannel(channel)

    suspend fun cachedChannelAsync(channel: CinemaChannel): List<CinemaCard>? = withContext(Dispatchers.IO) {
        runCatching { cache.loadChannel(channel) }.getOrNull()
    }

    /// 这台机器只有 2G 内存、32 位：10 个源同时抓网页会直接把线程和副本内存打爆
    /// （实测 OutOfMemoryError: pthread_create、被 lowmemorykiller 直接 SIGKILL）。
    /// 全站抓取统一排队，最多 2 个并发。
    private val gate = Semaphore(2)

    /// 并发闸门 + 协作式取消：用户快速连按栏目时，旧协程被取消后要尽快把许可还回来，
    /// 否则被丢弃的请求会一直占着这 2 个名额，新栏目只能排队。
    private suspend fun <T> limited(block: suspend () -> T): T = gate.withPermit {
        coroutineContext.ensureActive()
        block()
    }

    /// 后台补齐专用闸门：1 并发、低优先级。补齐页面时不要和当前栏目的首屏抢名额。
    /// `gate` 默认是栏目补齐那道；预约巡检 / 收藏回查走单独一道，互不堵塞。
    private suspend fun <T> gated(
        background: Boolean,
        gate: Semaphore = prefetchGate,
        block: suspend () -> T,
    ): T =
        if (background) {
            gate.withPermit {
                coroutineContext.ensureActive()
                block()
            }
        } else {
            limited(block)
        }

    /// 交互优先：详情 / 起播 / 补集不能排在首页那 10 个源的批量抓取后面。
    /// 之前共用上面那道闸门，用户点进详情时，前面可能还压着 5 个源 × 8 秒的首页请求，
    /// 详情页就一直空着。这里单独开一道闸门，交互请求不必等后台预热。
    private val urgentGate = Semaphore(2)

    private suspend fun <T> urgent(block: suspend () -> T): T = urgentGate.withPermit {
        coroutineContext.ensureActive()
        block()
    }

    /// 焦点预热专用：1 并发、低优先级，不和详情竞速抢交互名额。
    private val prefetchGate = Semaphore(1)

    /// 预约巡检 / 收藏回查专用：同样 1 并发，但和栏目补齐分开排队。
    /// 巡检是 8 条串行、每条最长 9 秒，共用一道闸门会把「切走也补齐」堵住一分多钟。
    private val probeGate = Semaphore(1)

    /// 连接预热专用：1 并发，首帧之后才跑。
    private val warmGate = Semaphore(1)

    /// 找源专用闸门：搜索只拿 JSON / 少量 HTML，独立排队，
    /// 不和首页那 10 个整页抓取抢名额（资料卡点开后最容易被它们堵住）。
    private val findGate = Semaphore(4)

    /// 找源轮转游标：源顺序按缓存延迟排，不轮转的话慢源 / 死源会永远先吃掉并发名额，
    /// 后面的源一次都问不到，表现就是「怎么重试都找不到」。
    private val findCursor = java.util.concurrent.atomic.AtomicInteger(0)

    /// 找源搜索专用排队：前台 4 并发（不和首页的整页抓取抢），后台巡检仍走 1 并发。
    private suspend fun <T> searchGated(background: Boolean, block: suspend () -> T): T =
        (if (background) probeGate else findGate).withPermit {
            coroutineContext.ensureActive()
            block()
        }

    /// 最近 10 分钟失败过的源：详情竞速时排到最后。
    fun isSourceDemoted(sourceId: String): Boolean = sourcePrefs.isCoolingDown(sourceId)

    /// 详情实测耗时：竞速排序优先用它，没有再用搜索测速。
    fun detailLatency(sourceId: String): Long? = sourcePrefs.detailLatency(sourceId)

    /// 已测过的源站延迟（首页 / 搜索 / 手动测速）：详情竞速的第二顺位。
    fun sourceLatency(sourceId: String): Long? = sourcePrefs.latency(sourceId)

    /// 近期详情请求的「失败次数 / 样本数」：换源面板用它标出不稳的线路。
    fun recentFailures(sourceId: String): Pair<Int, Int>? = sourcePrefs.recentFailures(sourceId)

    /// 谁先回来谁先处理：源站快慢差十倍，按列表顺序 await 会被最慢的那个卡住，
    /// 首屏就一直空着。按完成顺序消费才能做到「第一个源回来就出第一批片」。
    private suspend fun <T> awaitCompleted(jobs: List<Deferred<T>>, onEach: suspend (T) -> Unit) {
        val pending = jobs.indices.toMutableList()
        while (pending.isNotEmpty()) {
            val index = select<Int> {
                pending.forEach { i -> jobs[i].onAwait { i } }
            }
            pending.remove(index)
            onEach(jobs[index].await())
        }
    }

    // MARK: 源

    /// 合并顺序：主机下发 > 本机导入 > 内置。按 `baseURL` 去重，避免同一个站出现两次。
    /// 结果缓存 5 分钟：详情、起播、补集都会回查源，不该每次都去问主机。
    suspend fun sources(force: Boolean = false): List<HostCatalogSource> = withContext(Dispatchers.IO) {
        val cached = cachedSources
        if (!force && cached != null && System.currentTimeMillis() - cachedAt < 300_000L) {
            // 测速结果可能刚更新：每次返回前按当前延迟重排，不用等 5 分钟缓存过期。
            return@withContext orderSources(cached)
        }
        val remote = runCatching {
            withTimeoutOrNull(4_000) { session?.sources() }?.cinema.orEmpty()
        }.getOrDefault(emptyList())
        val mine = runCatching { local.payload.cinema }.getOrDefault(emptyList())
        val merged = (remote + mine + bundled)
            .distinctBy { it.baseURL.trimEnd('/').lowercase(Locale.ROOT) }
            .filter { it.baseURL.isNotBlank() }
            .filter { !sourcePrefs.isRemoved(it.key) }
            .map { it.copy(isEnabled = it.isEnabled && !sourcePrefs.isDisabled(it.key)) }
            .filter { it.isEnabled }
            // 改名 / 改址 / 换接口只落在本地覆盖层；地址换了但 key 仍按原地址算，偏好不会失联。
            .map { wire ->
                val name = sourcePrefs.nameOverride(wire.key)
                val base = sourcePrefs.baseOverride(wire.key)
                val api = sourcePrefs.apiOverride(wire.key)
                if (name == null && base == null && api == null) wire
                // id 钉回原 key：改址后偏好仍按老 key 查得到。
                else wire.copy(
                    id = wire.key,
                    name = name ?: wire.name,
                    baseURL = base ?: wire.baseURL,
                    apiBase = api ?: wire.apiBase,
                )
            }
            // 置顶源排在最前；最近失败的源排到最后；其余按实测延迟从快到慢。
            .let { orderSources(it) }
        cachedSources = merged
        cachedAt = System.currentTimeMillis()
        merged
    }

    /// 抓取顺序：置顶 → 未冷却 → 实测延迟从快到慢 → 未知按中等。
    /// 已经测出 5–6 秒的源必须排在后面，不能让它们先占仅有的并发名额。
    private fun orderSources(list: List<HostCatalogSource>): List<HostCatalogSource> {
        if (list.size <= 1) return list
        val pinned = sourcePrefs.pinned()
        val cooling = sourcePrefs.coolingSources()
        return list.sortedWith(
            compareByDescending<HostCatalogSource> { it.key == pinned }
                .thenBy { it.key in cooling }
                .thenBy { sourcePrefs.latency(it.key) ?: UNKNOWN_SOURCE_LATENCY },
        )
    }

    /// 源管理页要看的完整清单：含停用 / 已删除的，并带上上次测速结果。
    suspend fun managedSources(): List<CinemaManagedSource> = withContext(Dispatchers.IO) {
        val remote = runCatching {
            withTimeoutOrNull(4_000) { session?.sources() }?.cinema.orEmpty()
        }.getOrDefault(emptyList())
        val mine = runCatching { local.payload.cinema }.getOrDefault(emptyList())
        val pinned = sourcePrefs.pinned()
        (remote + mine + bundled)
            .distinctBy { it.baseURL.trimEnd('/').lowercase(Locale.ROOT) }
            .filter { it.baseURL.isNotBlank() }
            .map { wire ->
                val key = wire.key
                val base = sourcePrefs.baseOverride(key) ?: wire.baseURL
                CinemaManagedSource(
                    id = key,
                    name = sourcePrefs.nameOverride(key)
                        ?: wire.name.ifBlank { runCatching { java.net.URI(base).host }.getOrDefault(base) },
                    baseUrl = base,
                    kind = wire.kind.ifBlank { "maccms" },
                    enabled = wire.isEnabled && !sourcePrefs.isDisabled(key) && !sourcePrefs.isRemoved(key),
                    removed = sourcePrefs.isRemoved(key),
                    latencyMs = sourcePrefs.latency(key),
                )
            }
            .sortedWith(
                compareByDescending<CinemaManagedSource> { it.id == pinned }
                    .thenByDescending { it.enabled }
                    .thenBy { detailLatency(it.id) ?: it.latencyMs ?: Long.MAX_VALUE },
            )
    }

    fun setSourceEnabled(id: String, enabled: Boolean) {
        sourcePrefs.setDisabled(id, !enabled)
        if (enabled) sourcePrefs.setRemoved(id, false)
        invalidate()
    }

    fun removeSource(id: String) {
        sourcePrefs.setRemoved(id, true)
        invalidate()
    }

    /// 改名 / 改地址：baseURL 传空就清掉覆盖，回到主机下发的值。
    fun setSourceOverride(id: String, name: String?, baseUrl: String?) {
        sourcePrefs.setOverride(id, name, baseUrl)
        invalidate()
    }

    /// 自愈换址：把测通的接口写进本地覆盖层，之后的拉片单、详情、起播都直接走新地址。
    /// 只写真正变了的字段，另一个保持原来的覆盖 / 下发值。
    private fun retargetSource(id: String, baseUrl: String?, apiBase: String?) {
        if (baseUrl != null) sourcePrefs.setOverride(id, sourcePrefs.nameOverride(id), baseUrl)
        if (apiBase != null) sourcePrefs.setApiOverride(id, apiBase)
        invalidate()
    }

    fun setSourcePinned(id: String?) {
        sourcePrefs.setPinned(id)
        invalidate()
    }

    fun pinnedSourceId(): String? = sourcePrefs.pinned()

    fun restoreSources() {
        sourcePrefs.clear()
        invalidate()
    }

    /// 单条测速：只抓这一条，结果写回延迟。
    suspend fun probeSource(id: String): Long? = withContext(Dispatchers.IO) {
        val managed = managedSources().firstOrNull { it.id == id } ?: return@withContext null
        if (!managed.enabled) return@withContext null
        val wire = sources().firstOrNull { it.key == id } ?: return@withContext null
        val provider = providerOf(wire) ?: return@withContext null
        val ms = limited {
            val started = System.currentTimeMillis()
            val page = runCatching {
                withTimeoutOrNull(10_000) { provider.home(catalogSource(wire), 1) }
            }.getOrNull()
            // 只有真的拿到片单才算通：站点挂个空壳页（或接口返回空 list）不算可用。
            if (page != null && page.items.isNotEmpty()) System.currentTimeMillis() - started else null
        }
        sourcePrefs.setLatency(id, ms)
        ms
    }

    /// 逐个源抓一次首页首页，把耗时记下来给源管理页排序用。
    suspend fun probeSources(onResult: (String, Long?) -> Unit = { _, _ -> }) = coroutineScope {
        val wires = managedSources().filter { it.enabled }
        wires.map { managed ->
            async(Dispatchers.IO) {
                val wire = sources().firstOrNull { it.key == managed.id } ?: return@async
                val provider = providerOf(wire) ?: return@async
                val ms = limited {
                    val started = System.currentTimeMillis()
                    val page = runCatching {
                        withTimeoutOrNull(10_000) { provider.home(catalogSource(wire), 1) }
                    }.getOrNull()
                    if (page != null && page.items.isNotEmpty()) System.currentTimeMillis() - started else null
                }
                sourcePrefs.setLatency(managed.id, ms)
                onResult(managed.id, ms)
            }
        }.awaitAll()
    }

    /// 一键自愈：不是「测不通就停用」，而是把源真正修回可用状态。
    ///
    /// 只测「已启用」的源等于什么都没做——死掉的源永远救不回来。这里连停用中的源一起测，
    /// 每条失败会换几个候选地址再试（站点自带接口 / 已知换域名 / http 备用），然后：
    /// - 通了：恢复启用、清掉失败冷却、写回新的延迟；换了地址的把可用地址记进本地覆盖层；
    /// - 不通：停用（仍留在列表里，随时能手动开回来）；
    /// - 首选源挂了：自动换成当前最快的一条，别让排程一直等一条死线。
    ///
    /// 判断「通」要求真的拿到一页片单：接口返回空列表、或站点只剩一个空壳页，
    /// 都不算治好——那种源看起来有延迟，实际什么都播不出来。
    ///
    /// 已删除的源不碰：那是用户明确的意图。
    suspend fun healSources(onProgress: (done: Int, total: Int) -> Unit = { _, _ -> }): CinemaHealReport =
        withContext(Dispatchers.IO) {
            val candidates = managedSources().filter { !it.removed }
            // 必须用「不过滤启用状态」的清单去测：`sources()` 会把停用的源整条过滤掉，
            // 拿它按 id 去找停用中的源永远找不到 —— 那样自愈只会「停用」，一次都救不回来。
            val wires = managedWires().associateBy { it.key }
            val total = candidates.size
            val finished = java.util.concurrent.atomic.AtomicInteger(0)
            val probed = coroutineScope {
                candidates.map { item ->
                    async {
                        val wire = wires[item.id]
                        val healed = healProbe(wire)
                        onProgress(finished.incrementAndGet(), total)
                        item to (wire to healed)
                    }
                }.awaitAll()
            }

            var revived = 0
            var disabledCount = 0
            var retargeted = 0
            val working = mutableListOf<Pair<String, Long>>()
            probed.forEach { (item, pair) ->
                val (wire, healed) = pair
                val ms = healed?.latencyMs
                if (ms != null) {
                    working += item.id to ms
                    sourcePrefs.setLatency(item.id, ms)
                    // 通了就把失败冷却一起清掉：否则排序还把它压到最后，等于没治好。
                    sourcePrefs.clearHomeFailure(item.id)
                    sourcePrefs.clearFailure(item.id)
                    if (!item.enabled) {
                        setSourceEnabled(item.id, true)
                        revived += 1
                    }
                    // 换过地址才落盘：地址没变就一个字不写，恢复默认仍然干净。
                    val baseChanged = wire != null && !healed.endpoint.baseURL.trimEnd('/')
                        .equals(wire.baseURL.trimEnd('/'), ignoreCase = true)
                    val apiChanged = wire != null && !healed.endpoint.apiBase.orEmpty().trimEnd('/')
                        .equals(wire.apiBase.orEmpty().trimEnd('/'), ignoreCase = true)
                    if (baseChanged || apiChanged) {
                        retargetSource(
                            item.id,
                            baseUrl = healed.endpoint.baseURL.takeIf { baseChanged },
                            apiBase = healed.endpoint.apiBase.takeIf { apiChanged },
                        )
                        retargeted += 1
                    }
                } else if (item.enabled) {
                    setSourceEnabled(item.id, false)
                    sourcePrefs.setLatency(item.id, null)
                    // 记一次失败：排程和详情竞速会把它排到最后，不再白等一条死线。
                    sourcePrefs.markHomeFailure(item.id)
                    disabledCount += 1
                }
            }

            val currentPin = sourcePrefs.pinned()
            val pinned = if (currentPin != null && working.any { it.first == currentPin }) {
                currentPin
            } else {
                val best = working.minByOrNull { it.second }?.first
                sourcePrefs.setPinned(best)
                best
            }
            invalidate()
            CinemaHealReport(
                checked = candidates.size,
                revived = revived,
                disabled = disabledCount,
                pinned = pinned?.let { id -> candidates.firstOrNull { it.id == id }?.name },
                retargeted = retargeted,
            )
        }

    private data class HealEndpoint(val baseURL: String, val apiBase: String?)

    private data class HealResult(val latencyMs: Long, val endpoint: HealEndpoint)

    /// 自愈探测：先原地址，再试同站 / 已知迁移地址。任何一条抓到真实片单就算修好。
    private suspend fun healProbe(wire: HostCatalogSource?): HealResult? {
        val target = wire ?: return null
        healEndpoints(target).forEachIndexed { index, endpoint ->
            // 原地址给两次机会（一次抖动不判死刑），换址候选只试一次，别让一次自愈等太久。
            val ms = probeEndpoint(endpoint, attempts = if (index == 0) 2 else 1)
            if (ms != null) return HealResult(ms, HealEndpoint(endpoint.baseURL, endpoint.apiBase))
        }
        return null
    }

    /// 自愈候选顺序：原地址 → 站点自带接口 → 已知换域名 → 协议互换。
    /// 只生成同站或配置里已知的迁移地址，不猜陌生域名——猜错等于把源指向别人的站。
    private fun healEndpoints(wire: HostCatalogSource): List<HostCatalogSource> {
        val base = wire.baseURL.trimEnd('/')
        val api = wire.apiBase?.trim()?.takeIf { it.isNotBlank() }?.trimEnd('/')
        val host = runCatching { java.net.URI(base).host.orEmpty().lowercase(Locale.ROOT) }.getOrDefault("")
        val out = mutableListOf<HostCatalogSource>()
        fun add(b: String, a: String?) {
            if (out.size >= 4) return
            val same = out.any {
                it.baseURL.trimEnd('/').equals(b, true) &&
                    it.apiBase.orEmpty().trimEnd('/').equals(a.orEmpty().trimEnd('/'), true)
            }
            if (!same) out += wire.copy(baseURL = b, apiBase = a)
        }
        add(base, api)
        // 苹果 CMS：站点根目录自带标准接口；apiBase 指向旧域名时，这条就是真正的修复。
        if (wire.kind == "maccms") add(base, "$base/api.php/provide/vod/")
        // 换域名：与 Mac 端已知的迁移保持一致。
        if (wire.kind == "iyf" && host.endsWith("iyf.tv")) add("https://www.kubb.tv", null)
        if (wire.kind == "maccms" && host.contains("lziapi.com")) {
            add("https://www.lzzy.tv", "https://www.lzzy.tv/api.php/provide/vod/")
        }
        // 部分老电视的证书链校验不到站点的新证书，同一站点的 http 反而能通。
        swapScheme(base)?.let { add(it, api?.let { old -> swapScheme(old) }) }
        return out
    }

    private fun swapScheme(value: String): String? = when {
        value.startsWith("https://", true) -> "http://" + value.substring(8)
        value.startsWith("http://", true) -> "https://" + value.substring(7)
        else -> null
    }

    /// 单地址测速：必须真的解析出片单才算通（空列表 / 空壳页不算）。
    private suspend fun probeEndpoint(wire: HostCatalogSource, attempts: Int): Long? {
        val provider = providerOf(wire) ?: return null
        repeat(attempts) { attempt ->
            val ms = limited {
                val started = System.currentTimeMillis()
                val page = runCatching {
                    withTimeoutOrNull(8_000) { provider.home(catalogSource(wire), 1) }
                }.getOrNull()
                if (page != null && page.items.isNotEmpty()) System.currentTimeMillis() - started else null
            }
            if (ms != null) return ms
            if (attempt + 1 < attempts) delay(400)
        }
        return null
    }

    /// 与 `sources()` 同一套合并与本地覆盖，但**不按启用状态过滤**：
    /// 停用 / 冷却中的源也要能被重新测到，否则自愈永远救不回它们。
    private suspend fun managedWires(): List<HostCatalogSource> = withContext(Dispatchers.IO) {
        val remote = runCatching {
            withTimeoutOrNull(4_000) { session?.sources() }?.cinema.orEmpty()
        }.getOrDefault(emptyList())
        val mine = runCatching { local.payload.cinema }.getOrDefault(emptyList())
        (remote + mine + bundled)
            .distinctBy { it.baseURL.trimEnd('/').lowercase(Locale.ROOT) }
            .filter { it.baseURL.isNotBlank() }
            .filter { !sourcePrefs.isRemoved(it.key) }
            .map { wire ->
                val name = sourcePrefs.nameOverride(wire.key)
                val base = sourcePrefs.baseOverride(wire.key)
                val api = sourcePrefs.apiOverride(wire.key)
                if (name == null && base == null && api == null) wire
                else wire.copy(
                    id = wire.key,
                    name = name ?: wire.name,
                    baseURL = base ?: wire.baseURL,
                    apiBase = api ?: wire.apiBase,
                )
            }
    }

    private fun invalidate() {
        cachedSources = null
        cachedAt = 0L
        typeKinds.clear()
    }

    @Volatile
    private var cachedSources: List<HostCatalogSource>? = null

    @Volatile
    private var cachedAt: Long = 0L

    fun providerOf(wire: HostCatalogSource): CatalogProvider? =
        CatalogProviders.provider(wire.kind, wire.categories.map { it.toCatalog() })

    private fun catalogSource(wire: HostCatalogSource): CatalogSource = CatalogSource.fromHost(wire)

    // MARK: 电影 / 剧集

    /// 这条条目在源站分类树里属于电影还是剧集。
    ///
    /// 分类名会重名（电影「剧情」与剧集「剧情」），所以先拿 `type_id` 回到分类树找父级；
    /// 拿不到 `type_id` 的源（FoFo / iKanPP / Kubb）由适配器把一级栏目写进 `typeName`。
    private fun kindOf(wire: HostCatalogSource, item: CatalogItem): CinemaKind {
        val id = item.typeId
        if (id.isNotBlank()) {
            val map = typeKinds.getOrPut(wire.key) { buildTypeKinds(wire) }
            val fromTree = map[id]
            if (fromTree != null && fromTree != CinemaKind.Unknown) return fromTree
        }
        return CinemaKinds.ofTypeName(item.typeName)
    }

    /// 已知类型与期望类型是否兼容：类型不明的一律放行，只有「明确是另一类」才拒。
    private fun kindFits(wire: HostCatalogSource, item: CatalogItem, wanted: CinemaKind): Boolean {
        if (wanted == CinemaKind.Unknown) return true
        val actual = kindOf(wire, item)
        return actual == CinemaKind.Unknown || actual == wanted
    }

    /// 分类树摊平成 `type_id → 电影 / 剧集`：父节点认出来之后，子节点继承同一类型。
    private fun buildTypeKinds(wire: HostCatalogSource): Map<String, CinemaKind> {
        val map = HashMap<String, CinemaKind>()
        fun walk(node: HostCategory, inherited: CinemaKind) {
            val kind = if (inherited != CinemaKind.Unknown) {
                inherited
            } else {
                CinemaKinds.ofTypeName(node.title)
            }
            if (kind != CinemaKind.Unknown) map[node.id] = kind
            node.children.forEach { walk(it, kind) }
        }
        wire.categories.forEach { walk(it, CinemaKind.Unknown) }
        return map
    }

    // MARK: 首页

    suspend fun home(
        channel: CinemaChannel = CinemaChannel.Recommend,
        onPartial: ((CinemaHome) -> Unit)? = null,
        /// (已完成源数, 总源数)：给骨架屏显示「正在合并 7/10 个源」。
        onProgress: ((Int, Int) -> Unit)? = null,
    ): CinemaHome = coroutineScope {
        val enabled = sources().mapNotNull { wire ->
            providerOf(wire)?.let { wire to it }
        }
        var failed = 0
        // 失败源留一份：等第一批都回来之后再补拉一次（多数是瞬时握手失败）。
        val failedPairs = java.util.concurrent.CopyOnWriteArrayList<Pair<HostCatalogSource, CatalogProvider>>()
        val jobs = enabled.map { (wire, provider) ->
            async(Dispatchers.IO) {
                limited {
                    val attempt = runCatching {
                        withTimeoutOrNull(8_000) {
                            provider.home(catalogSource(wire), 1)
                        }
                    }
                    val page = attempt.getOrNull()
                    if (page == null) {
                        failed++
                        failedPairs += wire to provider
                        sourcePrefs.markHomeFailure(wire.key)
                        // 源站失败要留证据：影院不像直播那样有看门狗，这里不打日志就查不出原因。
                        TvDiag.add(
                            "影院失败",
                            "首页 · ${wire.name} · ${attempt.exceptionOrNull()?.message ?: "超时或空页"}",
                        )
                        emptyList()
                    } else {
                        sourcePrefs.clearHomeFailure(wire.key)
                        page.items.mapIndexed { index, item -> Triple(wire, item, index) }
                    }
                }
            }
        }
        // 逐个等：哪个源先回来就先铺哪一段，不用等最慢的那个（有站点要 10 秒以上）。
        val entries = mutableListOf<Triple<HostCatalogSource, CatalogItem, Int>>()
        var done = 0
        onProgress?.invoke(0, jobs.size)
        awaitCompleted(jobs) { part ->
            done++
            onProgress?.invoke(done, jobs.size)
            if (part.isEmpty()) return@awaitCompleted
            entries += part
            // 归并 + 打分 + 排栏在默认线程池做：几百条片在主线程序列化会直接 ANR。
            val snapshot = withContext(Dispatchers.Default) { buildHome(entries, failed) }
            onPartial?.invoke(snapshot)
        }
        // 补拉一次：首轮失败的源（连接被重置 / 对方限流）常常第二次就正常。
        var recovered = 0
        for ((wire, provider) in failedPairs.toList()) {
            val page = runCatching {
                withTimeoutOrNull(8_000) { provider.home(catalogSource(wire), 1) }
            }.getOrNull() ?: continue
            if (page.items.isEmpty()) continue
            recovered++
            entries += page.items.mapIndexed { index, item -> Triple(wire, item, index) }
        }
        if (recovered > 0) {
            onPartial?.invoke(withContext(Dispatchers.Default) { buildHome(entries, failed - recovered) })
        }

        val result = withContext(Dispatchers.Default) { buildHome(entries, failed - recovered) }
        if (channel == CinemaChannel.Recommend && result.hero.isNotEmpty()) {
            withContext(Dispatchers.IO) { runCatching { cache.saveHome(result) } }
        }
        result
    }

    private fun buildHome(entries: List<Triple<HostCatalogSource, CatalogItem, Int>>, failed: Int): CinemaHome {
        val cards = aggregate(entries)
        if (cards.isEmpty()) {
            return CinemaHome(emptyList(), emptyList(), failed)
        }

        val hero = cards.take(8)
        val used = hero.map { it.key }.toMutableSet()
        val rails = mutableListOf<CinemaRail>()

        fun rail(kind: CinemaRailKind, subtitle: String, pool: List<CinemaCard>, minimum: Int = 4) {
            val picked = pool.filter { it.key !in used }.distinctBy { it.key }.take(12)
            val final = if (picked.size >= minimum) picked else pool.distinctBy { it.key }.take(12)
            if (final.size < minimum) return
            used += final.map { it.key }
            rails += CinemaRail(kind, subtitle, final)
        }

        // 「继续观看 / 我的收藏」不再出现在推荐页：它们统一收进「我的」，
        // 推荐页只负责发现新片，首屏也不会再因为读这两份本地数据多一次抖动。
        // 行内挑选规则收在 `CinemaLayout.recommendRailCards`：首页与「查看全部」共用一份，
        // 翻页补进来的片能按同一语义接在行后面。
        rail(CinemaRailKind.MultiSource, "几个站同时有", CinemaLayout.recommendRailCards(CinemaRailKind.MultiSource, cards))
        rail(CinemaRailKind.Hot, "按全网热度", CinemaLayout.recommendRailCards(CinemaRailKind.Hot, cards))
        rail(CinemaRailKind.Latest, "近 7 天更新", CinemaLayout.recommendRailCards(CinemaRailKind.Latest, cards))
        rail(CinemaRailKind.Rated, "站点评分 8 分以上", CinemaLayout.recommendRailCards(CinemaRailKind.Rated, cards))

        // 首页再补两栏：新上架的、以及「只有一个源但口碑不错」的冷门片。
        // 这两栏不需要额外请求，全部从已经拿到的聚合结果里挑，冷启动不会再慢。
        rail(CinemaRailKind.Fresh, "三天内刚上", CinemaLayout.recommendRailCards(CinemaRailKind.Fresh, cards))
        rail(
            CinemaRailKind.Hidden,
            "单源高分，容易被错过",
            CinemaLayout.recommendRailCards(CinemaRailKind.Hidden, cards),
        )
        rail(CinemaRailKind.Series, "多集连看", CinemaLayout.recommendRailCards(CinemaRailKind.Series, cards))
        // 特色片单：4K 只认 remark 里真写了 4K/2160P 的，不拿高分片冒充。
        rail(CinemaRailKind.Ultra, "带 4K 标记的片", CinemaLayout.recommendRailCards(CinemaRailKind.Ultra, cards))

        // 类型精选：用源站 type_name 直接分栏，全部来自同一份聚合结果，零额外请求。
        // 旧缓存没有 typeName 时这些栏会自动隐藏，刷新一次后补齐。
        listOf(
            CinemaRailKind.MoviePick to CinemaChannel.Movie,
            CinemaRailKind.SeriesPick to CinemaChannel.Series,
            CinemaRailKind.VarietyPick to CinemaChannel.Variety,
            CinemaRailKind.AnimePick to CinemaChannel.Anime,
            CinemaRailKind.DocPick to CinemaChannel.Documentary,
            CinemaRailKind.ShortPick to CinemaChannel.Short,
            CinemaRailKind.KidsPick to CinemaChannel.Kids,
            CinemaRailKind.ConcertPick to CinemaChannel.Concert,
        ).forEach { (kind, channel) ->
            rail(
                kind,
                channel.label,
                CinemaLayout.recommendRailCards(kind, cards),
            )
        }
        // 已完结 / 长篇 / 经典：同样只从已有聚合结果里挑，不额外发请求。
        rail(
            CinemaRailKind.Finished,
            "已完结 · 可以一口气看完",
            CinemaLayout.recommendRailCards(CinemaRailKind.Finished, cards),
        )
        rail(
            CinemaRailKind.LongSeries,
            "30 集以上",
            CinemaLayout.recommendRailCards(CinemaRailKind.LongSeries, cards),
        )
        // 经典老片：年份从 remark 里认，不能用 updatedAt（那是源站上传时间）。
        rail(
            CinemaRailKind.Classic,
            "2015 年前的老片",
            CinemaLayout.recommendRailCards(CinemaRailKind.Classic, cards),
        )

        return CinemaHome(hero, rails, failed)
    }

    /// 频道页：直接取该频道对应分类的第一页；分页由界面继续调 `channelPage`。
    /// `background`：后台补齐专用。走 1 并发的低优先级闸门，
    /// 不和当前栏目的首屏抢那 2 个名额，切 tab 时新栏目不会排在补齐后面。
    suspend fun channelPage(
        channel: CinemaChannel,
        page: Int,
        filter: CinemaFilter = CinemaFilter(),
        onPartial: ((List<CinemaCard>) -> Unit)? = null,
        onProgress: ((Int, Int) -> Unit)? = null,
        background: Boolean = false,
    ): List<CinemaCard> = coroutineScope {
        val enabled = sources().mapNotNull { wire -> providerOf(wire)?.let { wire to it } }
        val jobs = enabled.map { (wire, provider) ->
            async(Dispatchers.IO) {
                gated(background) {
                    val src = catalogSource(wire)
                    val collected = mutableListOf<CatalogItem>()
                    // 单源总预算：3 页首页 + 逐个子分类，最坏能拖到 20s 以上。
                    // 一个慢源不该让整屏停在「3/10 个源」不动，到点就交已有结果。
                    val deadline = System.currentTimeMillis() + 8_000L
                    val region = filter.area?.takeIf { it.isNotBlank() && channel != CinemaChannel.Recommend }
                    // 默认视图（不筛类型/地区/年份）：直接翻源站的混合首页，按类型分流。
                    // 苹果 CMS 的分组节点 `t=组id` 在多数站只返回 1 条（实测），逐个问子分类又太慢；
                    // 首页一页 20 条、三页就有 60 条，够铺满一屏，而且是最新的。
                    if (region == null && filter.type == null && filter.year == null) {
                        val start = (page - 1) * 3 + 1
                        for (p in start until start + 3) {
                            coroutineContext.ensureActive()
                            if (System.currentTimeMillis() > deadline) break
                            val result = runCatching {
                                withTimeoutOrNull(6_000) { provider.home(src, p) }
                            }.getOrNull() ?: break
                            result.items.forEach { item ->
                                // 没标类型的条目不能当成当前频道的内容：FoFo / iKanPP / Kubb
                                // 的首页是电影 + 剧集混流，放进来会让每个频道都长一个样。
                                if (item.typeName.isNotBlank() &&
                                    channel.accepts(kindOf(wire, item), item.typeName)
                                ) {
                                    collected += item
                                }
                            }
                            if (!result.hasMore) break
                        }
                    }
                    // 首页是混流的源：改按它自己的「电影 / 电视剧」一级分类取，
                    // 拿到的是真正属于这个频道的条目，而不是整页混排。
                    // 只在不带筛选时走这条：筛了类型 / 地区 / 年份要回到源站的筛选接口。
                    if (collected.isEmpty() && region == null && filter.type == null && filter.year == null &&
                        System.currentTimeMillis() < deadline
                    ) {
                        collected += topCategoryItems(wire, provider, channel, page)
                    }
                    if (region != null) {
                        // 地区筛选：优先只请求源站的地区分类节点（韩国剧 / 日韩综艺 / 美国剧），
                        // 没有地区节点的栏目（电影 / 纪录片）退化为「多分类 × 多页 + 条目校验」。
                        val capability = RegionCapabilities.of(wire)
                        if (capability.serverSide || capability.itemField) {
                            val nodes = regionNodes(wire, channel, region)
                            val pull = collectRegionItems(
                                provider = provider,
                                src = src,
                                wire = wire,
                                channel = channel,
                                region = region,
                                filter = filter,
                                nodes = nodes,
                                page = page,
                                deadline = deadline,
                            )
                            val raw = pull.items
                            val kept = if (capability.itemField) {
                                raw.filter { RegionMatcher.matches(it.area, region) }
                            } else {
                                // Kubb 没有地区字段，只能信服务端参数。
                                raw
                            }
                            // 地区节点可能跨频道（「日韩综艺」对电视剧频道也含着韩国），
                            // 逐条按类型再分一次流，避免电视剧里混进综艺。
                            val typed = kept.filter { item ->
                                item.typeName.isBlank() || channel.accepts(item.typeName)
                            }
                            collected += typed
                            TvDiag.add(
                                "地区筛选",
                                "${channel.label} · ${wire.name} · $region · " +
                                    "节点 ${nodes.joinToString("/") { it.title }} · " +
                                    "分类 ${pull.categories.joinToString("/") { it.title }} · 失败 ${pull.failed}" +
                                    (if (pull.reason.isNotBlank()) "(${pull.reason})" else "") + " · " +
                                    "拉取 ${raw.size} · 命中 ${typed.size}" +
                                    if (capability.itemField) "" else " · 仅服务端无校验",
                            )
                        } else {
                            TvDiag.add(
                                "地区筛选",
                                "${channel.label} · ${wire.name} · $region · 无地区能力，跳过",
                            )
                        }
                    }
                    // 一级分类也取不到（分类树里没有这个频道）：再退回逐个子分类。
                    if (collected.isEmpty() && region == null) {
                        channelCategories(wire, channel, filter.type).forEach { category ->
                            coroutineContext.ensureActive()
                            if (System.currentTimeMillis() > deadline) return@forEach
                            val result = runCatching {
                                withTimeoutOrNull(7_000) {
                                    provider.filtered(
                                        src,
                                        category,
                                        page,
                                        CatalogFilter(
                                            area = filter.area,
                                            year = filter.year?.toString(),
                                            order = filter.order.api,
                                        ),
                                    )
                                }
                            }.getOrNull() ?: return@forEach
                            collected += result.items
                        }
                    }
                    // 小众频道（演唱会 / 电竞 / 资讯）多数源根本没有这个分类，
                    // 上面两条路都会空手而归；用频道关键词搜一页，别让整屏一直等一个永远空的分类。
                    // 地区筛选时不走这条：关键词搜回来的是全地区混排，会破坏严格筛选。
                    if (collected.isEmpty() && region == null && System.currentTimeMillis() < deadline) {
                        val keyword = channel.keywords.firstOrNull()
                        if (keyword != null) {
                            val result = runCatching {
                                withTimeoutOrNull(4_000) { provider.search(src, keyword, page) }
                            }.getOrNull()
                            result?.items?.forEach { item ->
                                if (item.typeName.isBlank() ||
                                    channel.accepts(kindOf(wire, item), item.typeName)
                                ) {
                                    collected += item
                                }
                            }
                        }
                    }
                    // 分类接口本身不带类型名：按当前频道补上，后续归并能把同名电影 / 剧集分开。
                    val fallbackType = if (channel == CinemaChannel.Recommend) "" else channel.label
                    for (index in collected.indices) {
                        val item = collected[index]
                        if (item.typeName.isBlank() && fallbackType.isNotBlank()) {
                            collected[index] = item.copy(typeName = fallbackType)
                        }
                    }
                    if (collected.isEmpty()) {
                        TvDiag.add("影院失败", "栏目 ${channel.label} · ${wire.name} · 无内容")
                    }
                    collected.distinctBy { it.id }.mapIndexed { index, item -> Triple(wire, item, index) }
                }
            }
        }
        val entries = mutableListOf<Triple<HostCatalogSource, CatalogItem, Int>>()
        var done = 0
        onProgress?.invoke(0, jobs.size)
        awaitCompleted(jobs) { part ->
            done++
            onProgress?.invoke(done, jobs.size)
            if (part.isEmpty()) return@awaitCompleted
            entries += part
            val snapshot = withContext(Dispatchers.Default) { aggregate(entries) }
            onPartial?.invoke(snapshot)
        }
        val result = withContext(Dispatchers.Default) { aggregate(entries) }
        if (filter.isDefault && result.isNotEmpty()) {
            withContext(Dispatchers.IO) {
                runCatching {
                    // 与盘上已有的片单合并：首屏刷新不能把后台补齐过的多页裁掉。
                    val old = cache.loadChannel(channel).orEmpty()
                    val keys = result.mapTo(HashSet(result.size)) { it.key }
                    cache.saveChannel(channel, result + old.filterNot { it.key in keys })
                }
            }
        }
        result
    }

    /// 站点真实分类：把各源分类树的叶子标题并起来，去掉和我们策展频道重复的泛化名。
    /// 「剧情 / 喜剧」这类叶子在电影与剧集下各有一份，所以带上父级路径（`电影 · 剧情`）——
    /// 面板里两条分开列，点哪条就只取哪一类。
    suspend fun siteCategories(limit: Int = 30): List<String> = withContext(Dispatchers.IO) {
        val seen = LinkedHashSet<String>()
        for (wire in sources()) {
            for (top in wire.categories) {
                val parent = when (CinemaKinds.ofTypeName(top.title)) {
                    CinemaKind.Movie -> "电影"
                    CinemaKind.Series -> "电视剧"
                    else -> ""
                }
                val leaves = if (top.children.isNotEmpty()) top.children else listOf(top)
                for (leaf in leaves) {
                    val title = leaf.title.trim()
                    if (title.isEmpty() || title.length > 8 || title == top.title.trim()) continue
                    if (GENERIC_CATEGORIES.any { title == it }) continue
                    seen += if (parent.isEmpty()) title else "$parent · $title"
                    if (seen.size >= limit) return@withContext seen.toList()
                }
            }
        }
        seen.toList()
    }

    /// 地区筛选的取数：有地区节点就只查节点（服务端筛），没有就按类型子分类多拉几页，
    /// 由调用方再用条目 `area` 字段严格过滤。
    ///
    /// 预算是写死的：节点路线 1–2 个节点 × 2 页；退化路线 3 个分类 × 2 页。
    /// 电视剧 7 个源因此从 56 个请求降到 14 个，电影从 56 降到 42。
    private suspend fun collectRegionItems(
        provider: CatalogProvider,
        src: CatalogSource,
        wire: HostCatalogSource,
        channel: CinemaChannel,
        region: String,
        filter: CinemaFilter,
        nodes: List<CatalogCategory>,
        page: Int,
        deadline: Long,
    ): RegionPull {
        val useNodes = nodes.isNotEmpty()
        val node = if (useNodes) null else channelNode(wire, channel)
        val categories = when {
            useNodes -> nodes.take(REGION_NODE_LIMIT)
            // 认 `area` 参数的源（爱看片片 / 非凡）在「栏目」这一级就能筛，
            // 不要再拆成题材子分类——「真人秀 + 大陆」这种组合偏偏最容易是空的。
            RegionCapabilities.of(wire).parameter != null -> listOfNotNull(node)
            else -> channelCategories(wire, channel, filter.type)
                .ifEmpty { channelCategories(wire, channel) }
                .take(REGION_FALLBACK_CATEGORIES)
        }
        if (categories.isEmpty()) return RegionPull(emptyList(), categories, 0)
        // 一次多给几条的源，单页就够首屏，剩下的交给补齐按页往后推。
        // 不认 pagesize 的源（无尽 / 无水印 / 鸭鸭）仍按 2 页一次取。
        val bulk = RegionCapabilities.of(wire).pageSize >= 40
        val pages = when {
            useNodes -> if (bulk) 1 else REGION_NODE_PAGES
            else -> if (bulk) 1 else REGION_FALLBACK_PAGES
        }
        // 补齐时 `page=2` 取接下来的 `pages` 页，不能从第 1 页重来。
        val start = (page.coerceAtLeast(1) - 1) * pages + 1
        suspend fun pull(
            targets: List<CatalogCategory>,
            pagesPerCategory: Int = pages,
        ): Triple<List<CatalogItem>, Int, String> {
            val items = mutableListOf<CatalogItem>()
            var failed = 0
            var reason = ""
            for (category in targets) {
                for (at in start until start + pagesPerCategory) {
                    if (System.currentTimeMillis() > deadline) return Triple(items, failed, reason)
                    val result = runCatching {
                        withTimeoutOrNull(7_000) {
                            provider.filtered(
                                src,
                                category,
                                at,
                                CatalogFilter(
                                    // 已经落在地区节点上，就不再叠 area 参数，避免同一条件筛两遍。
                                    area = if (useNodes) null else filter.area,
                                    year = filter.year?.toString(),
                                    order = filter.order.api,
                                ),
                            )
                        }
                    }
                    val pageResult = result.getOrNull()
                    if (pageResult == null) {
                        failed++
                        reason = result.exceptionOrNull()?.message?.take(40) ?: "超时"
                        break
                    }
                    items += pageResult.items
                    if (!pageResult.hasMore || pageResult.items.isEmpty()) break
                }
            }
            return Triple(items, failed, reason)
        }
        var (collected, failed, reason) = pull(categories)
        // 有的站「父分类」单独查几乎是空的（非凡的 t=1 是 0 条、红牛 / 魔都的「电影」只回 2 条），
        // 必须落到叶子分类才有内容。有子分类就用子分类，扁平树就用同频道的叶子分类。
        val leafCategories = if (collected.size < LEAF_RETRY_MIN && !useNodes) {
            val children = node?.children.orEmpty()
                .map { it.copy(children = emptyList(), isGroup = false) }
            (children.ifEmpty {
                wire.categories.map { it.toCatalog() }
                    .filter { category ->
                        category.id != node?.id && category.title.isNotBlank() &&
                            channel.accepts(category.title) &&
                            REGION_EXCLUDED_NODES.none { category.title.contains(it) }
                    }
                    .map { it.copy(children = emptyList(), isGroup = false) }
            }).take(LEAF_RETRY_CATEGORIES)
        } else {
            emptyList()
        }
        if (leafCategories.isNotEmpty()) {
            // 每个叶子只拉一页：这是「补一刀」，不能把 8s 预算全吃掉。
            val retry = pull(leafCategories, pagesPerCategory = 1)
            if (retry.first.isNotEmpty()) {
                // 父分类回的那两三条也留着：它们可能是叶子分类里没有的新片。
                return RegionPull(
                    retry.first + collected,
                    leafCategories,
                    retry.second,
                    retry.third,
                )
            }
        }
        return RegionPull(collected, categories, failed, reason)
    }

    /// 一次地区拉取的附带信息：分类清单与失败原因都进诊断行，
    /// 否则「拉取 0」只能靠猜是没分类、参数被拒还是超时。
    private data class RegionPull(
        val items: List<CatalogItem>,
        val categories: List<CatalogCategory>,
        val failed: Int,
        val reason: String = "",
    )

    /// 源站分类树里能对上这个地区的节点。
    ///
    /// `韩国剧` / `韩剧` / `美国剧` 都算韩国；`日韩综艺` / `港台综艺` / `欧美综艺`
    /// 这类粗粒度节点也算，后续由条目 `area` 剔除同节点的其它地区。
    /// 只在该频道自己的子树里找：否则电视剧会请求到「日韩综艺」，拉回一半综艺条目。
    /// 伦理 / 三级类节点虽然带地区词，但内容不属于影视正片，一律排除。
    private fun regionNodes(
        wire: HostCatalogSource,
        channel: CinemaChannel,
        region: String,
    ): List<CatalogCategory> {
        val target = RegionMatcher.target(region)
        if (target.isEmpty()) return emptyList()
        val exact = mutableListOf<CatalogCategory>()
        val coarse = mutableListOf<CatalogCategory>()
        fun visit(node: CatalogCategory) {
            val title = node.title.trim()
            if (title.isNotEmpty() &&
                REGION_EXCLUDED_NODES.none { title.contains(it) } &&
                // 扁平分类树里「国产剧 / 大陆综艺 / 国产动漫」都在顶层，
                // 不加类型这道门槛，电影栏目会把电视剧的地区节点当自己的拉回来。
                channel.accepts(title) &&
                RegionMatcher.tagsIn(title).any { it in target }
            ) {
                val bucket = if (COARSE_REGION_WORDS.any { title.contains(it) }) coarse else exact
                bucket += node.copy(children = emptyList(), isGroup = false)
            }
            node.children.forEach { visit(it) }
        }
        val tree = wire.categories.map { it.toCatalog() }
        // 有的源下发的是扁平分类（所有节点都在顶层、没有 children）。
        // 这种树限定不了频道子树，只能在整棵树里找地区节点，再靠逐条类型过滤兜底。
        val hasHierarchy = tree.any { it.children.isNotEmpty() }
        val root = if (hasHierarchy) channelNode(wire, channel) else null
        if (root != null) {
            visit(root)
        } else {
            tree.forEach { visit(it) }
        }
        // 精确节点（韩国剧 / 美国剧）优先；只有找不到时才用日韩 / 港台 / 欧美这类粗节点，
        // 否则电视剧会同时请求「韩国剧」和「日韩综艺」，一半配额浪费在别的类型上。
        return (if (exact.isNotEmpty()) exact else coarse).distinctBy { it.id }
    }

    /// 「电影 · 剧情」→（父级类型, 叶子标题）；不带父级的旧标签类型为 Unknown。
    private fun siteTypeParts(type: String): Pair<CinemaKind, String> {
        val parts = type.split(" · ", limit = 2)
        if (parts.size < 2) return CinemaKind.Unknown to type
        val kind = when (parts[0].trim()) {
            "电影" -> CinemaKind.Movie
            "电视剧" -> CinemaKind.Series
            else -> CinemaKind.Unknown
        }
        return if (kind == CinemaKind.Unknown) CinemaKind.Unknown to type else kind to parts[1].trim()
    }

    /// 按站点分类取一页：各源里叶子标题相同的分类一起查，再跨源归并。
    /// 带父级路径的分类只查父级类型下的节点，电影「剧情」不会把剧集「剧情」也捞进来。
    suspend fun typePage(
        type: String,
        page: Int,
        filter: CinemaFilter = CinemaFilter(),
        onPartial: ((List<CinemaCard>) -> Unit)? = null,
        onProgress: ((Int, Int) -> Unit)? = null,
    ): List<CinemaCard> = coroutineScope {
        val (wanted, leafTitle) = siteTypeParts(type)
        val enabled = sources().mapNotNull { wire -> providerOf(wire)?.let { wire to it } }
        val jobs = enabled.map { (wire, provider) ->
            async(Dispatchers.IO) {
                limited {
                    val src = catalogSource(wire)
                    val tree = wire.categories.map { it.toCatalog() }
                    // 父级类型能对上的一级分类优先；一个都对不上（源站分类树命名不同）才退回全树。
                    val strict = tree.filter { node ->
                        wanted != CinemaKind.Unknown && CinemaKinds.ofTypeName(node.title) == wanted
                    }
                    val tops = strict.ifEmpty { tree }
                    val targets = tops
                        .flatMap { node -> listOf(node) + node.children }
                        .filter { it.title.trim().let { title -> title == leafTitle || title.contains(leafTitle) } }
                        .map { it.copy(children = emptyList(), isGroup = false) }
                        .distinctBy { it.id }
                    val collected = mutableListOf<CatalogItem>()
                    for (category in targets) {
                        coroutineContext.ensureActive()
                        val result = runCatching {
                            withTimeoutOrNull(8_000) {
                                provider.filtered(
                                    src,
                                    category,
                                    page,
                                    CatalogFilter(
                                        area = filter.area,
                                        year = filter.year?.toString(),
                                        order = filter.order.api,
                                    ),
                                )
                            }
                        }.getOrNull() ?: continue
                        // 兜底：条目自己能定类型、且明确是另一类的，不进这一页。
                        collected += result.items.filter { kindFits(wire, it, wanted) }
                    }
                    if (collected.isEmpty()) {
                        TvDiag.add("影院失败", "站点分类 $type · ${wire.name} · 无内容")
                    }
                    collected.distinctBy { it.id }.mapIndexed { index, item -> Triple(wire, item, index) }
                }
            }
        }
        val entries = mutableListOf<Triple<HostCatalogSource, CatalogItem, Int>>()
        var done = 0
        onProgress?.invoke(0, jobs.size)
        awaitCompleted(jobs) { part ->
            done++
            onProgress?.invoke(done, jobs.size)
            if (part.isEmpty()) return@awaitCompleted
            entries += part
            onPartial?.invoke(withContext(Dispatchers.Default) { aggregate(entries) })
        }
        withContext(Dispatchers.Default) { aggregate(entries) }
    }

    /// 这个频道能筛什么：类型来自各源真实存在的子分类，地区来自「分类节点里的地区词」。
    /// 没有地区节点但条目带地区字段的栏目（电影 / 纪录片），给全量常用地区，
    /// 点进去靠 `area` 字段过滤——总比整栏不给筛选要好。
    suspend fun filters(channel: CinemaChannel): CinemaFilters = withContext(Dispatchers.IO) {
        if (channel.keywords.isEmpty()) return@withContext CinemaFilters()
        // 推荐是混流首页，没有自己的分类树，地区筛不进去；其余栏目都能按地区筛
        // （有地区节点就用节点，没有就多分类拉取 + 条目地区字段二次校验）。
        val regionCapable = channel != CinemaChannel.Recommend
        val types = LinkedHashSet<String>()
        val areas = LinkedHashSet<String>()
        sources().forEach { wire ->
            val capability = RegionCapabilities.of(wire)
            if (!capability.serverSide && !capability.itemField) return@forEach
            val node = channelNode(wire, channel) ?: return@forEach
            node.children.forEach { child ->
                val title = child.title.trim()
                if (title.isEmpty()) return@forEach
                types += title
                if (regionCapable && REGION_EXCLUDED_NODES.none { title.contains(it) } &&
                    channel.accepts(title)
                ) {
                    RegionMatcher.tagsIn(title)
                        .filter { it in RegionMatcher.canonicalOrder }
                        .forEach { areas += it }
                }
            }
        }
        // 兜底：一个地区词都没认出来（源没给地区节点、或分类树还没缓存下来）时，
        // 也把常用地区摆出来。空着比筛错更难理解——
        // 用户看到的是一整行「地区」只有「全部」，以为筛选坏了。
        if (regionCapable && areas.isEmpty()) areas += RegionMatcher.canonicalOrder
        val thisYear = java.time.LocalDate.now().year
        CinemaFilters(
            types = types.sorted(),
            // 顶栏胶囊按固定顺序摆：大陆 / 香港 / 台湾 / 日本 / 韩国 / 欧美 …，
            // 不跟随各源分类树的先后，用户换栏目时位置不会乱跳。
            areas = areas.sortedBy { RegionMatcher.canonicalOrder.indexOf(it) },
            years = (thisYear downTo thisYear - 6).toList(),
        )
    }

    /// 在源自带分类树里找这个频道对应的节点（保留 children，筛选要用）。
    private fun channelNode(wire: HostCatalogSource, channel: CinemaChannel): CatalogCategory? {
        if (channel.keywords.isEmpty()) return null
        val tree = wire.categories.map { it.toCatalog() }
        // 先整名匹配再包含匹配：魔都的扁平树里「动漫电影」排在「电影」前面，
        // 只按 contains 找会把电影栏目接到动漫电影上（拉回来 40 条全是动漫）。
        channel.keywords.forEach { keyword ->
            tree.firstOrNull { it.title.trim() == keyword }?.let { return it }
        }
        return tree.firstOrNull { node ->
            channel.keywords.any { node.title.contains(it) }
        } ?: tree.firstNotNullOfOrNull { node ->
            // 命中在子分类上时返回子分类本身：非凡把「记录片」挂在「电影片」下面，
            // 返回父节点就会拿电影片去查纪录片，拉回来 40 条全是电影。
            node.children.firstOrNull { child -> channel.keywords.any { child.title.contains(it) } }
                ?.copy(children = emptyList(), isGroup = false)
        }
    }

    /// 取该源「电影 / 电视剧 / …」一级分类下的条目。
    /// 首页是混流的源（FoFo / iKanPP / Kubb）只能靠源站分类页把类型分开，
    /// 不能把首页整段塞给每个频道——那正是「电影窜进电视剧」的来源。
    private suspend fun topCategoryItems(
        wire: HostCatalogSource,
        provider: CatalogProvider,
        channel: CinemaChannel,
        page: Int,
    ): List<CatalogItem> {
        val node = channelNode(wire, channel) ?: return emptyList()
        val target = node.copy(children = emptyList(), isGroup = false)
        val src = catalogSource(wire)
        val out = mutableListOf<CatalogItem>()
        val start = (page - 1) * 3 + 1
        for (p in start until start + 3) {
            coroutineContext.ensureActive()
            val result = runCatching {
                withTimeoutOrNull(6_000) { provider.category(src, target, p) }
            }.getOrNull() ?: break
            if (result.items.isEmpty()) break
            out += result.items
            if (!result.hasMore) break
        }
        return out
    }

    /// 在源自带分类树里找这个频道对应的节点，再把「要逐个查的分类」摊平出来：
/// 分组节点本身不返回内容，子分类才是真正的列表页。
    private fun channelCategories(
        wire: HostCatalogSource,
        channel: CinemaChannel,
        typeTitle: String? = null,
    ): List<CatalogCategory> {
        val node = channelNode(wire, channel) ?: return emptyList()
        if (typeTitle != null) {
            val picked = node.children.firstOrNull { it.title.trim() == typeTitle.trim() } ?: return emptyList()
            return listOf(picked.copy(children = emptyList(), isGroup = false))
        }
        return if (node.children.isNotEmpty()) {
            node.children.map { it.copy(children = emptyList(), isGroup = false) }
        } else {
            listOf(node.copy(children = emptyList(), isGroup = false))
        }
    }

    // MARK: 跨源归并

    private fun aggregate(entries: List<Triple<HostCatalogSource, CatalogItem, Int>>): List<CinemaCard> {
        // 同名电影版与剧版是两部片：按「片名 + 类型」分桶。
        // 类型不明（源没标）时并入已有桶，保持旧的跨源归并行为。
        class Bucket(val base: String) {
            var kind: CinemaKind = CinemaKind.Unknown
            var primary: Boolean = true
            val rows = mutableListOf<Triple<HostCatalogSource, CatalogItem, Int>>()
        }

        val byBase = HashMap<String, MutableList<Bucket>>()
        val buckets = ArrayList<Bucket>()
        for (entry in entries) {
            val (wire, item, _) = entry
            val base = mergeKey(item.title)
            if (base.isEmpty()) continue
            val kind = kindOf(wire, item)
            val sameTitle = byBase.getOrPut(base) { mutableListOf() }
            val bucket = sameTitle.firstOrNull {
                it.kind == CinemaKind.Unknown || kind == CinemaKind.Unknown || it.kind == kind
            }
            if (bucket != null) {
                bucket.rows += entry
                if (bucket.kind == CinemaKind.Unknown) bucket.kind = kind
            } else {
                val created = Bucket(base).apply {
                    this.kind = kind
                    primary = sameTitle.isEmpty()
                    rows += entry
                }
                sameTitle += created
                buckets += created
            }
        }

        return buckets.mapNotNull { bucket ->
            val sorted = bucket.rows.sortedBy { it.third }
            val hits = sorted.map { (wire, item, _) ->
                CinemaHit(
                    sourceId = wire.id.ifBlank { wire.baseURL },
                    sourceName = wire.name,
                    itemId = item.id,
                    title = item.title,
                    cover = item.coverURL,
                    remark = item.remark,
                )
            }.distinctBy { it.sourceId }
            val head = sorted.first().second
            val rating = parseRating(head.remark)
            val newest = sorted.mapNotNull { it.second.publishedAtMs }.maxOrNull()
            val rankBonus = (12.0 - sorted.first().third * 0.8).coerceIn(0.0, 12.0)
            val fresh = when {
                newest == null -> 0.0
                newest >= System.currentTimeMillis() - 86_400_000L -> 12.0
                newest >= System.currentTimeMillis() - 3 * 86_400_000L -> 8.0
                newest >= System.currentTimeMillis() - 7 * 86_400_000L -> 4.0
                else -> 0.0
            }
            val score = (hits.size - 1) * 30.0 + rankBonus + fresh + (rating ?: 0.0) * 0.5
            // 没有 id 也没有封面的源条目画不出来、也点不开：整张卡只剩这条时直接丢掉，
            // 否则 `CinemaCard.primary` 会在 `hits.first()` 上抛 NoSuchElementException。
            val usable = hits.filter { it.cover.isNotBlank() || it.itemId.isNotBlank() }
            if (usable.isEmpty()) return@mapNotNull null
            // 分出来的第二个桶要换一个 key，否则缓存 / 收藏会把它当成同名的那一部。
            val key = if (bucket.primary) bucket.base else "${bucket.base}|${bucket.kind.name.lowercase(Locale.ROOT)}"
            val typeName = head.typeName.ifBlank {
                sorted.firstOrNull { it.second.typeName.isNotBlank() }?.second?.typeName.orEmpty()
            }
            CinemaCard(
                key = key,
                title = head.title,
                cover = head.coverURL.ifBlank { hits.firstOrNull { it.cover.isNotBlank() }?.cover.orEmpty() },
                remark = head.remark,
                rating = rating,
                updatedAt = newest,
                hits = usable,
                score = score,
                typeName = typeName,
                kind = bucket.kind,
            )
        }.sortedWith(compareByDescending<CinemaCard> { it.score }.thenBy { it.title })
    }

    // MARK: 搜索

    suspend fun search(keyword: String, page: Int = 1): List<CinemaCard> = coroutineScope {
        if (keyword.isBlank()) return@coroutineScope emptyList()
        val enabled = sources()
            .filter { it.searchable }
            .mapNotNull { wire -> providerOf(wire)?.let { wire to it } }
        val entries = enabled.map { (wire, provider) ->
            async(Dispatchers.IO) {
                limited {
                    val result = runCatching {
                        withTimeoutOrNull(8_000) { provider.search(catalogSource(wire), keyword, page) }
                    }.getOrNull() ?: return@limited emptyList()
                    result.items.mapIndexed { index, item -> Triple(wire, item, index) }
                }
            }
        }.awaitAll().flatten()
        aggregate(entries)
    }

    /// 榜单 / 豆瓣 / TMDB 条目点开：并发问所有可搜索的源，凑出一张多源卡。
    ///
    /// 三条必须同时满足，否则会出现「明明有源却说没有」：
    /// 1. 首条命中后不立刻收工，留 `FIND_HIT_GRACE_MS` 宽限窗口等其它源交结果，
    ///    否则永远只拿到 1 个源（下游还会据此说「全站只有这一个来源」）；
    /// 2. 每轮从不同的源开始轮转，慢源 / 死源不会固定占满并发名额把后面的源饿死；
    /// 3. 整轮预算到了就带着已经拿到的命中返回，不能靠外层超时取消（取消会把结果一起丢掉）。
    ///
    /// `kind` 是外部资料已经给出的类型（榜单 / TMDB / 豆瓣）。给定时不会把同名但类型
    /// 不同的条目当成目标——电影版和剧版是两个独立条目。
    /// `background`：预约巡检 / 收藏回查用，走低优先级闸门，不抢当前交互。
    /// `budgetMs`：整轮预算，人物页这类一次要匹配几十部的地方可以调小。
    suspend fun findCard(
        title: String,
        kind: CinemaKind = CinemaKind.Unknown,
        background: Boolean = false,
        /// 是否接受「包含关系」的模糊命中（站内标题比目标多几个字也算）。
        /// 详情页一律传 false：曾经把《余生有你》自动切到《余生有你一世欢喜》，
        /// 整页豆瓣资料被一部短剧覆盖，看起来像「资料退回去了」。
        allowLoose: Boolean = true,
        budgetMs: Long = FIND_TOTAL_BUDGET_MS,
        /// 扫描带用：每条源开始问 / 问完（命中、无片、超时）时各报一次。
        /// 从 IO 线程回调，调用方自己切主线程。
        onSource: suspend (String, String, FindSourceState) -> Unit = { _, _, _ -> },
        onProgress: (Int, Int) -> Unit = { _, _ -> },
        /// 第一个命中就回调一次：详情页拿到它立刻换成可播卡，不用等其余源把话说完。
        /// 之后的扫描仍会继续，命中的源会补进同一部片（同一 key，页面状态不丢）。
        onFirstHit: suspend (CinemaCard) -> Unit = {},
    ): CinemaCard? {
        val key = mergeKey(title)
        if (key.isEmpty()) return null
        return coroutineScope {
            val all = sources()
            // 不支持搜索的源也报一格：扫描带里标「不可搜」，用户才知道它这轮没被问。
            all.filterNot { it.searchable }.forEach { wire ->
                onSource(wire.id.ifBlank { wire.baseURL }, wire.name, FindSourceState.Skipped)
            }
            val enabled = all
                .filter { it.searchable }
                .mapNotNull { wire -> providerOf(wire)?.let { wire to it } }
            val total = enabled.size
            // 详情页要写「已问 N 个源」：每有一条回话就报一次，失败也算问过。
            onProgress(0, total)
            if (total == 0) return@coroutineScope null
            val offset = findCursor.getAndIncrement().mod(total)
            val ordered = if (offset == 0) enabled else enabled.drop(offset) + enabled.take(offset)
            ordered.forEach { (wire, _) ->
                onSource(wire.id.ifBlank { wire.baseURL }, wire.name, FindSourceState.Queued)
            }
            val jobs = ordered.map { (wire, provider) ->
                async(Dispatchers.IO) {
                    val sourceId = wire.id.ifBlank { wire.baseURL }
                    searchGated(background) {
                        onSource(sourceId, wire.name, FindSourceState.Asking)
                        val started = System.currentTimeMillis()
                        val page = try {
                            withTimeoutOrNull(FIND_SOURCE_TIMEOUT_MS) {
                                provider.search(catalogSource(wire), title, 1)
                            }
                        } catch (cancelled: CancellationException) {
                            throw cancelled
                        } catch (failed: Throwable) {
                            null
                        }
                        if (page == null) {
                            // 失败不等于「这条源没有这部片」，只做冷却：死源下一轮排到最后，
                            // 但不能因为一次超时就把它从找源列表里永久排除。
                            sourcePrefs.markFailure(wire.key)
                            onSource(sourceId, wire.name, FindSourceState.Failed)
                            return@searchGated null
                        }
                        sourcePrefs.setLatency(wire.key, System.currentTimeMillis() - started)
                        sourcePrefs.clearFailure(wire.key)
                        val candidates = page.items.filter { kindFits(wire, it, kind) }
                        val exact = candidates.firstOrNull { mergeKey(it.title) == key }
                        val loose = if (allowLoose) {
                            candidates.firstOrNull {
                                val other = mergeKey(it.title)
                                other.isNotBlank() && (other.contains(key) || key.contains(other))
                            }
                        } else {
                            null
                        }
                        val matched = exact ?: loose
                        onSource(
                            sourceId,
                            wire.name,
                            if (matched != null) FindSourceState.Hit else FindSourceState.Empty,
                        )
                        matched?.let { Triple(wire, it, 0) }
                    }
                }
            }
            val found = mutableListOf<Triple<HostCatalogSource, CatalogItem, Int>>()
            val pending = jobs.indices.toMutableList()
            var asked = 0
            var firstHitAt = -1L
            val startedAt = System.currentTimeMillis()
            while (pending.isNotEmpty()) {
                val elapsed = System.currentTimeMillis() - startedAt
                if (firstHitAt >= 0 && elapsed - firstHitAt >= FIND_HIT_GRACE_MS) break
                val left = budgetMs - elapsed
                if (left <= 0) break
                // 宽限窗口也要有硬上限：不能因为下一个源还没回话就把等待拖到 4 秒。
                val wait = if (firstHitAt >= 0) {
                    minOf(left, (FIND_HIT_GRACE_MS - (elapsed - firstHitAt)).coerceAtLeast(1L))
                } else {
                    left
                }
                val index = withTimeoutOrNull(wait) {
                    select<Int> { pending.forEach { i -> jobs[i].onAwait { i } } }
                } ?: break
                pending.remove(index)
                val hit = try {
                    jobs[index].await()
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (failed: Throwable) {
                    null
                }
                asked += 1
                onProgress(asked, total)
                if (hit != null && found.none { it.first.key == hit.first.key }) {
                    found += hit
                    if (firstHitAt < 0) {
                        firstHitAt = System.currentTimeMillis() - startedAt
                        // 一命中就把可播卡交出去：用户不用等剩下的源把「无片 / 超时」都走完。
                        aggregate(found).firstOrNull()?.let { onFirstHit(it) }
                    }
                }
            }
            jobs.forEach { it.cancel() }
            if (found.isEmpty()) null else aggregate(found).firstOrNull()
        }
    }

    // MARK: 详情

    suspend fun detail(hit: CinemaHit): CatalogDetail? = withContext(Dispatchers.IO) {
        val wire = sourceById(hit.sourceId) ?: return@withContext null
        // 空集数的详情不算「有效详情」：读到也当没缓存，重新问一次源站。
        detailCache.get(hit.sourceId, hit.itemId)?.takeIf { it.episodes.isNotEmpty() }
            ?.let { return@withContext it }
        urgent { loadDetail(wire, hit.itemId) }
    }

    /// 详情竞速 / 换源专用：0 集先当可疑结果，清缓存后再要一次。
    /// 源站偶发只返回半张页面（播放列表字段被限流 / 抽风）时，第二次通常就能拿到集数。
    /// 第二次仍然是 0 集，才认定为「这条源确实没有片源」。
    /// `force = true` 时跳过缓存（用户点「重试解析」/ 后台静默刷新要用）。
    suspend fun detailWithRetry(
        hit: CinemaHit,
        retryDelayMs: Long = 300L,
        force: Boolean = false,
    ): CatalogDetail? = withContext(Dispatchers.IO) {
        val wire = sourceById(hit.sourceId) ?: return@withContext null
        suspend fun load(): CatalogDetail? =
            if (force) loadDetail(wire, hit.itemId, force = true) else detail(hit)
        val first = load()
        if (first != null && first.episodes.isNotEmpty()) return@withContext first
        detailCache.remove(hit.sourceId, hit.itemId)
        if (retryDelayMs > 0) delay(retryDelayMs)
        load() ?: first
    }

    /// 旧详情 + 缓存年龄：详情页据此标「数据来自 N 天前」，并决定要不要后台刷新。
    suspend fun staleDetailWithAge(hit: CinemaHit): Pair<CatalogDetail, Long>? = withContext(Dispatchers.IO) {
        if (sourceById(hit.sourceId) == null) return@withContext null
        val detail = detailCache.peek(hit.sourceId, hit.itemId)?.takeIf { it.episodes.isNotEmpty() }
            ?: return@withContext null
        detail to (detailCache.ageMs(hit.sourceId, hit.itemId) ?: 0L)
    }

    /// 静默刷新单条源：跳过缓存真抓一次，走巡检闸门（1 并发），不占用户交互名额。
    /// 详情页已经用旧快照铺好画面时，只靠它来更新集数。
    suspend fun refreshDetail(hit: CinemaHit): CatalogDetail? = withContext(Dispatchers.IO) {
        val wire = sourceById(hit.sourceId) ?: return@withContext null
        gated(background = true, gate = probeGate) { loadDetail(wire, hit.itemId, force = true) }
    }

    /// 焦点预热：只抓最可能用到的两条源，进详情时竞速直接命中缓存。
    /// 走单独的 1 并发名额，不会拖慢用户真正按下的那次详情请求。
    suspend fun prefetch(card: CinemaCard, resumeSourceId: String? = null) = withContext(Dispatchers.IO) {
        if (card.hits.isEmpty()) return@withContext
        val cooling = sourcePrefs.coolingSources()
        val targets = card.hits
            .sortedWith(
                compareByDescending<CinemaHit> { it.sourceId == resumeSourceId }
                    .thenBy { it.sourceId in cooling }
                    .thenBy { detailLatency(it.sourceId) ?: it.latencyMs ?: sourceLatency(it.sourceId) ?: UNKNOWN_SOURCE_LATENCY }
                    .thenByDescending { it.episodeCount ?: 0 },
            )
            .take(2)
        for (hit in targets) {
            if (detailCache.get(hit.sourceId, hit.itemId) != null) continue
            val wire = sourceById(hit.sourceId) ?: continue
            prefetchGate.withPermit { loadDetail(wire, hit.itemId) }
        }
    }

    /// 连接预热：首帧之后对前几个源发一个 HEAD，提前完成 DNS / TCP / TLS。
    /// 只影响下一次请求的连接建立时间，失败静默，也不写失败冷却。
    suspend fun warmConnections(limit: Int = 2) = withContext(Dispatchers.IO) {
        for (wire in sources().take(limit)) {
            warmGate.withPermit {
                runCatching {
                    val connection = (URL(wire.baseURL).openConnection() as HttpURLConnection).apply {
                        requestMethod = "HEAD"
                        connectTimeout = 3_000
                        readTimeout = 3_000
                        instanceFollowRedirects = true
                        wire.userAgent.takeIf { it.isNotBlank() }?.let { setRequestProperty("User-Agent", it) }
                        wire.referer.takeIf { it.isNotBlank() }?.let { setRequestProperty("Referer", it) }
                        wire.cookie?.takeIf { it.isNotBlank() }?.let { setRequestProperty("Cookie", it) }
                    }
                    try {
                        connection.responseCode
                    } finally {
                        connection.disconnect()
                    }
                }
            }
        }
    }

    /// 详情统一入口：先查缓存，再走交互闸门抓一次并回填。
    /// 命中缓存时不占抓取名额，多源竞速里第二条起基本就是内存命中。
    /// `force = true` 时跳过缓存：静默刷新集数 / 用户点「重试解析」用。
    private suspend fun loadDetail(
        wire: HostCatalogSource,
        itemId: String,
        force: Boolean = false,
    ): CatalogDetail? {
        val sourceId = wire.id.ifBlank { wire.baseURL }
        if (!force) {
            detailCache.get(sourceId, itemId)?.takeIf { it.episodes.isNotEmpty() }?.let { return it }
        }
        val provider = providerOf(wire) ?: return null
        val started = System.currentTimeMillis()
        val loaded = try {
            withTimeoutOrNull(10_000) { provider.detail(catalogSource(wire), itemId) }
        } catch (cancelled: CancellationException) {
            // 预热被取消不是源站失败：不能因为用户划走就把它降权 10 分钟。
            throw cancelled
        } catch (failed: Throwable) {
            null
        }
        if (loaded != null) {
            // 实测详情耗时写回源延迟：下一轮竞速排序不再只靠搜索测速。
            sourcePrefs.setDetailLatency(sourceId, System.currentTimeMillis() - started)
            sourcePrefs.clearFailure(sourceId)
            // 有页面但没播放列表（未上片 / 字段解析不到）也回给界面，让它可以提示「暂时没片源」，
            // 但不写缓存：否则这条空结果会被当成 20 分钟内的新数据，怎么重进都还是 0 集。
            if (loaded.episodes.isNotEmpty()) {
                detailCache.put(sourceId, itemId, loaded)
            } else {
                detailCache.remove(sourceId, itemId)
            }
        } else {
            // 失败源冷却 10 分钟：竞速与栏目抓取都把它排到最后。
            sourcePrefs.markFailure(sourceId)
        }
        return loaded
    }

    /// 其它源里的同一部片：先并发搜索，命中的再补一次详情拿集数，
    /// 这样多源栏就能说清「谁最全、谁最快」，而不是只列个名字。
    /// `knownCounts` 是详情页竞速已经拿到的集数：这些源不再重复抓详情。
    suspend fun otherSources(
        title: String,
        excludeSourceId: String,
        knownCounts: Map<String, Int> = emptyMap(),
        /// 当前详情页已经确定的类型：同名电影版 / 剧版不能互相当成备用源。
        kind: CinemaKind = CinemaKind.Unknown,
    ): List<CinemaHit> = coroutineScope {
        val key = mergeKey(title)
        if (key.isEmpty()) return@coroutineScope emptyList()
        val enabled = sources()
            .filter { it.searchable }
            .filter { (it.id.ifBlank { it.baseURL }) != excludeSourceId }
            .mapNotNull { wire -> providerOf(wire)?.let { wire to it } }

        // 第一步：只做搜索，拿到「哪个源有这部片 + 实测延迟」。
        val found = enabled.map { (wire, provider) ->
            async(Dispatchers.IO) {
                limited {
                    val started = System.currentTimeMillis()
                    val page = runCatching {
                        withTimeoutOrNull(6_000) { provider.search(catalogSource(wire), title, 1) }
                    }.getOrNull() ?: return@limited null
                    val elapsed = System.currentTimeMillis() - started
                    sourcePrefs.setLatency(wire.key, elapsed)
                    val item = page.items.firstOrNull { mergeKey(it.title) == key && kindFits(wire, it, kind) }
                        ?: return@limited null
                    SearchHit(wire, item, elapsed)
                }
            }
        }.awaitAll().filterNotNull().sortedBy { it.latencyMs }

        // 第二步：已经知道集数的源直接复用；只给没查过的前几条补详情——
        // 详情是整页 HTML，十个源全量抓会把这台 2G 内存的机器顶到 OOM。
        val known = knownCounts.filterValues { it > 0 }
        val missing = found
            .filter { (it.wire.id.ifBlank { it.wire.baseURL }) !in known }
            .take(3)
        val resolved = missing.map { hit ->
            async(Dispatchers.IO) {
                urgent {
                    hit.toCinemaHit(loadDetail(hit.wire, hit.item.id)?.episodes?.size)
                }
            }
        }.awaitAll().associateBy { it.sourceId }

        found.map { hit ->
            val id = hit.wire.id.ifBlank { hit.wire.baseURL }
            resolved[id] ?: hit.toCinemaHit(known[id])
        }.sortedWith(
            compareBy<CinemaHit> { it.latencyMs ?: Long.MAX_VALUE }
                .thenByDescending { it.episodeCount ?: 0 },
        )
    }

    private data class SearchHit(
        val wire: HostCatalogSource,
        val item: CatalogItem,
        val latencyMs: Long,
    ) {
        fun toCinemaHit(episodeCount: Int?) = CinemaHit(
            sourceId = wire.id.ifBlank { wire.baseURL },
            sourceName = wire.name,
            itemId = item.id,
            title = item.title,
            cover = item.coverURL,
            remark = item.remark,
            episodeCount = episodeCount,
            latencyMs = latencyMs,
        )
    }

    // MARK: 起播地址

    private data class StreamEntry(val info: CatalogStreamInfo, val at: Long)

    /// 起播地址短缓存：签名地址会过期，只留 2 分钟。
    private val streamCache = object : LinkedHashMap<String, StreamEntry>(8, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, StreamEntry>?): Boolean =
            size > 8
    }

    /// 在途起播请求：预热和用户按播放共用同一个请求，不会重复发。
    private val streamJobs = ConcurrentHashMap<String, CompletableDeferred<CatalogStreamInfo?>>()

    /// 详情到达后可以预热；用户很快按下播放时等同一个在途请求，不重复发。
    suspend fun stream(hit: CinemaHit, episode: CatalogEpisode): CatalogStreamInfo? = withContext(Dispatchers.IO) {
        val key = "${hit.sourceId}|${hit.itemId}|${episode.url.ifBlank { episode.index.toString() }}"
        synchronized(streamCache) {
            streamCache[key]?.let { entry ->
                if (System.currentTimeMillis() - entry.at <= STREAM_TTL_MS) return@withContext entry.info
                streamCache.remove(key)
            }
        }
        val wire = sourceById(hit.sourceId) ?: return@withContext null
        val provider = providerOf(wire) ?: return@withContext null
        // 最多两轮：第一轮等别人的在途请求；它被取消/失败时自己再发一次。
        repeat(2) {
            val gate = CompletableDeferred<CatalogStreamInfo?>()
            val existing = streamJobs.putIfAbsent(key, gate)
            if (existing != null) {
                val shared = existing.await()
                if (shared != null) return@withContext shared
                return@repeat
            }
            try {
                val info = try {
                    urgent {
                        withTimeoutOrNull(12_000) { provider.stream(catalogSource(wire), episode) }
                    }
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (failed: Throwable) {
                    null
                }
                if (info != null) {
                    synchronized(streamCache) { streamCache[key] = StreamEntry(info, System.currentTimeMillis()) }
                }
                gate.complete(info)
                return@withContext info
            } catch (cancelled: CancellationException) {
                gate.complete(null)
                throw cancelled
            } finally {
                streamJobs.remove(key, gate)
            }
        }
        return@withContext null
    }

    /// 续播集预热：纯投机，失败/取消都不影响正式播放。
    suspend fun prefetchStream(hit: CinemaHit, episode: CatalogEpisode) {
        runCatching { stream(hit, episode) }
    }

    suspend fun episodes(hit: CinemaHit): List<CatalogEpisode> = withContext(Dispatchers.IO) {
        val wire = sourceById(hit.sourceId) ?: return@withContext emptyList()
        detailCache.get(hit.sourceId, hit.itemId)?.let { return@withContext it.episodes }
        urgent { loadDetail(wire, hit.itemId)?.episodes.orEmpty() }
    }

    /// 追剧巡检专用：只问「一共多少集」，走巡检闸门，不占用户交互的详情名额。
    suspend fun probeEpisodeCount(hit: CinemaHit): Int? = withContext(Dispatchers.IO) {
        detailCache.get(hit.sourceId, hit.itemId)?.let { detail ->
            return@withContext detail.episodes.size.takeIf { it > 0 }
        }
        val wire = sourceById(hit.sourceId) ?: return@withContext null
        gated(background = true, gate = probeGate) { loadDetail(wire, hit.itemId) }
            ?.episodes?.size?.takeIf { it > 0 }
    }

    /// 首页条目的源信息在跨源归并后可能已过期（用户删了源）：统一回查一次。
    private suspend fun sourceById(id: String): HostCatalogSource? =
        sources().firstOrNull { (it.id.ifBlank { it.baseURL }) == id }

    // MARK: 工具

    companion object {
        /// 起播地址缓存时长：签名地址会过期，只留 2 分钟。
        private const val STREAM_TTL_MS = 2 * 60 * 1000L

        /// 地区筛选预算：节点路线与退化路线分开算，避免电影把电视拖慢。
        private const val REGION_NODE_LIMIT = 2
        private const val REGION_NODE_PAGES = 2
        private const val REGION_FALLBACK_CATEGORIES = 3
        private const val REGION_FALLBACK_PAGES = 2

        /// 栏目节点单独查少于这么多条，就认为它是个「空壳父分类」，退到叶子分类再拉一次。
        private const val LEAF_RETRY_MIN = 10

        /// 退到叶子分类时拉几个：三个分类、每个一页，正好卡在 8s 预算里。
        private const val LEAF_RETRY_CATEGORIES = 3

        /// 这些节点虽然含地区词，但不是影视正片，不能进地区映射。
        private val REGION_EXCLUDED_NODES = listOf("伦理", "三级", "里番", "写真", "福利")

        /// 粗粒度地区节点：一个节点覆盖多个国家和地区，命中后必须逐条校验。
        private val COARSE_REGION_WORDS = listOf("日韩", "港台", "欧美", "海外")

        /// 没测过的源按「中等」排：既不能排在最前，也不该排到已测的慢源后面。
        private const val UNKNOWN_SOURCE_LATENCY = 1_500L

        /// 找源：单源搜索超时。苹果 CMS 的搜索接口正常在 1 秒内返回，4 秒还没回就当它这轮不可用。
        private const val FIND_SOURCE_TIMEOUT_MS = 4_000L

        /// 找源整轮预算：4 并发 × 4 秒，12 秒足够把 12 个源全问一遍。
        /// 到点直接带着已有命中返回，绝不让外层超时取消（取消会把结果一起丢掉）。
        private const val FIND_TOTAL_BUDGET_MS = 12_000L

        /// 首条命中后的宽限窗口：等一等并发的其它源，凑成多源卡再返回。
        private const val FIND_HIT_GRACE_MS = 1_000L

        /// 站点分类里这些是「和策展频道重复的泛化名」，站点分类那一组不再重复列出。
        private val GENERIC_CATEGORIES = setOf(
            "电影", "电视剧", "连续剧", "剧集", "综艺", "动漫", "动画", "纪录片", "体育", "短剧",
            "全部", "更多", "首页", "推荐",
        )

        /// 跨源归并键：去括号内容、去季数、去标点，只留文字与数字。
        /// 「名侦探柯南 第1季」与「名侦探柯南」在这种归并下会合到同一条。
        fun mergeKey(raw: String): String {
            var text = raw.lowercase(Locale.ROOT)
            text = text.replace(Regex("""[（(\[【][^）)\]】]*[）)\]】]"""), " ")
            text = text.replace(Regex("""第\s*[0-9一二三四五六七八九十]+\s*季"""), " ")
            text = text.replace(Regex("""[^0-9a-z\u4e00-\u9fa5]+"""), "")
            return text.trim()
        }

        fun parseRating(remark: String): Double? {
            Regex("""(\d+(?:\.\d+)?)\s*分""").find(remark)?.groupValues?.getOrNull(1)
                ?.toDoubleOrNull()?.takeIf { it in 0.0..10.0 }?.let { return it }
            return remark.trim().toDoubleOrNull()?.takeIf { it in 0.0..10.0 }
        }
    }
}