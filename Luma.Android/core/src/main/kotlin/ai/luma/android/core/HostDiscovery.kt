package ai.luma.android.core

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Handler
import android.os.Looper

/// 局域网里的主机发现：与 iOS `HostDiscovery` 同一个 Bonjour 服务类型（`_luma._tcp`）。
///
/// TXT 里有 `id / name / ip / port / proto / pair` 才算一台拾光主机；
/// 缺 `id` / `port` 的记录直接丢掉，避免出现点了也连不上的幽灵条目。
class HostDiscovery(context: Context) {

    data class DiscoveredHost(
        val id: String,
        val name: String,
        val host: String,
        val port: Int,
        val protocolVersion: Int,
        val requiresPairing: Boolean,
    ) {
        val address: String get() = "$host:$port"
    }

    private val nsd = context.applicationContext.getSystemService(Context.NSD_SERVICE) as NsdManager
    private val main = Handler(Looper.getMainLooper())
    private val hosts = LinkedHashMap<String, DiscoveredHost>()
    private var listener: NsdManager.DiscoveryListener? = null
    /// 部分机型同时解析多个服务会失败：排队一次只解析一个。
    private val pendingResolve = ArrayDeque<NsdServiceInfo>()
    private var resolving = false

    var onHosts: ((List<DiscoveredHost>) -> Unit)? = null
    var onState: ((searching: Boolean, error: String?) -> Unit)? = null

    val isSearching: Boolean get() = listener != null

    fun start() {
        if (listener != null) return
        hosts.clear()
        publishHosts()
        onState?.invoke(true, null)
        val discovery = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(serviceType: String) = Unit

            override fun onServiceFound(service: NsdServiceInfo) {
                if (!service.serviceType.contains("_luma._tcp")) return
                enqueueResolve(service)
            }

            override fun onServiceLost(service: NsdServiceInfo) {
                val name = service.serviceName ?: return
                val removed = hosts.entries.firstOrNull { it.value.name == name }?.key
                if (removed != null) {
                    hosts.remove(removed)
                    publishHosts()
                }
            }

            override fun onDiscoveryStopped(serviceType: String) {
                main.post { onState?.invoke(false, null) }
            }

            override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) {
                stopInternal()
                main.post { onState?.invoke(false, "查找主机失败：$errorCode") }
            }

            override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) {
                stopInternal()
            }
        }
        listener = discovery
        runCatching { nsd.discoverServices(SERVICE_TYPE, NsdManager.PROTOCOL_DNS_SD, discovery) }
            .onFailure {
                listener = null
                onState?.invoke(false, it.message)
            }
    }

    fun stop() {
        stopInternal()
    }

    fun refresh() {
        stop()
        start()
    }

    private fun stopInternal() {
        listener?.let { runCatching { nsd.stopServiceDiscovery(it) } }
        listener = null
        pendingResolve.clear()
        resolving = false
        onState?.invoke(false, null)
    }

    private fun enqueueResolve(info: NsdServiceInfo) {
        pendingResolve.addLast(info)
        drainResolve()
    }

    private fun drainResolve() {
        if (resolving || pendingResolve.isEmpty()) return
        val next = pendingResolve.removeFirst()
        resolving = true
        runCatching {
            nsd.resolveService(next, object : NsdManager.ResolveListener {
                override fun onResolveFailed(serviceInfo: NsdServiceInfo, errorCode: Int) {
                    resolving = false
                    drainResolve()
                }

                override fun onServiceResolved(serviceInfo: NsdServiceInfo) {
                    val host = decode(serviceInfo)
                    if (host != null) {
                        main.post {
                            hosts[host.id] = host
                            publishHosts()
                        }
                    }
                    resolving = false
                    main.post { drainResolve() }
                }
            })
        }.onFailure {
            resolving = false
        }
    }

    private fun publishHosts() {
        val sorted = hosts.values.sortedBy { it.name.lowercase() }
        onHosts?.invoke(sorted)
    }

    private fun decode(info: NsdServiceInfo): DiscoveredHost? {
        val txt = runCatching { info.attributes ?: emptyMap() }.getOrDefault(emptyMap())
        fun value(key: String): String? = txt[key]?.toString(Charsets.UTF_8)
        val id = value("id") ?: return null
        val port = value("port")?.toIntOrNull()?.takeIf { it > 0 } ?: info.port
        if (port <= 0) return null
        val address = value("ip") ?: info.host?.hostAddress ?: "${info.serviceName}.local"
        return DiscoveredHost(
            id = id,
            name = value("name") ?: info.serviceName ?: "拾光主机",
            host = address,
            port = port,
            protocolVersion = value("proto")?.toIntOrNull() ?: 0,
            requiresPairing = (value("pair") ?: "required") != "none",
        )
    }

    companion object {
        const val SERVICE_TYPE = "_luma._tcp"
    }
}