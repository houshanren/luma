package ai.luma.android.tv

import ai.luma.android.tv.data.*
import ai.luma.android.tv.theme.*
import android.content.Context
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.Wifi
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import ai.luma.android.core.HostClient
import ai.luma.android.core.HostDiscovery
import ai.luma.android.core.HostEndpoint
import ai.luma.android.core.HostSession
import ai.luma.contract.HostPairState
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.UUID

/// 主机自动发现 + 免验证码配对的状态机。
/// 发现到第一台主机就自动发申请，电视上只显示 6 位确认码，在 Mac 上点「允许」即可。
class TvHostLinkState(
    context: Context,
    private val session: HostSession,
    private val scope: CoroutineScope,
) {
    var hosts by mutableStateOf<List<HostDiscovery.DiscoveredHost>>(emptyList())
    var scanning by mutableStateOf(false)
    var error by mutableStateOf<String?>(null)
    var requestingName by mutableStateOf<String?>(null)
    var verifyCode by mutableStateOf<String?>(null)
    var linkedName by mutableStateOf(session.hostName)
    var busy by mutableStateOf(false)

    var onLinked: ((String) -> Unit)? = null
    var onToast: ((String) -> Unit)? = null

    private val discovery = HostDiscovery(context)
    private var job: Job? = null
    private var requested = mutableSetOf<String>()

    val isLinked: Boolean get() = linkedName != null

    fun start() {
        if (discovery.isSearching) return
        error = null
        scanning = true
        discovery.onHosts = { found ->
            hosts = found
            scanning = false
            // 只有一台就直接进配对；多台时先自动申请排第一的那台，用户可以点「重新扫描」再试。
            val target = found.firstOrNull { it.id !in requested }
            if (target != null && !isLinked && requestingName == null) request(target)
        }
        discovery.onState = { searching, err ->
            scanning = searching
            if (err != null) error = err
        }
        discovery.start()
    }

    fun rescan() {
        requested = mutableSetOf()
        error = null
        hosts = emptyList()
        verifyCode = null
        requestingName = null
        job?.cancel()
        discovery.refresh()
    }

    /// 接入页的「重试」：不清空已连接的会话，只重新探测一次。
    fun retry() = rescan()

    fun stop() {
        job?.cancel()
        discovery.stop()
        scanning = false
    }

    fun setDeviceName(name: String) = session.updateDeviceName(name)

    /// 手动配对成功后回到欢迎页，卡片要跟着显示已连接。
    fun syncSession() {
        linkedName = session.hostName
    }

    fun request(host: HostDiscovery.DiscoveredHost) {
        if (job?.isActive == true) return
        requested += host.id
        val endpoint = HostEndpoint(host.host, host.port)
        val clientToken = UUID.randomUUID().toString().replace("-", "")
        requestingName = host.name
        verifyCode = null
        error = null
        busy = true
        job = scope.launch {
            try {
                val pending = withContext(Dispatchers.IO) {
                    HostClient.requestPair(
                        endpoint,
                        session.deviceID,
                        session.deviceNameSnapshot(),
                        session.kind(),
                        clientToken,
                    )
                }
                verifyCode = pending.verifyCode
                while (true) {
                    delay(1200)
                    val status = withContext(Dispatchers.IO) {
                        HostClient.pairStatus(endpoint, pending.requestID, clientToken)
                    }
                    when (status.state) {
                        HostPairState.APPROVED -> {
                            val pair = status.pair
                            if (pair == null) {
                                error = "主机没有返回令牌"
                            } else {
                                session.adopt(endpoint, pair.token, pair.hostID, pair.hostName)
                                linkedName = pair.hostName
                                onToast?.invoke("已连接 ${pair.hostName}")
                                onLinked?.invoke(pair.hostName)
                            }
                            break
                        }
                        HostPairState.DENIED -> {
                            error = "主机拒绝了这次申请"
                            break
                        }
                        HostPairState.EXPIRED -> {
                            error = "等待超时，在 Mac 上点「允许」再试"
                            break
                        }
                        else -> {
                            if (System.currentTimeMillis() / 1000 > pending.expiresAtEpoch) {
                                error = "等待超时，在 Mac 上点「允许」再试"
                                break
                            }
                        }
                    }
                }
            } catch (failure: Exception) {
                error = when (failure) {
                    is ai.luma.android.core.LumaApiException.Http ->
                        if (failure.code == 404) "这台主机不支持自动配对，用技能码连" else "主机返回 ${failure.code}"
                    else -> failure.message ?: "连不上主机"
                }
            } finally {
                requestingName = null
                verifyCode = null
                busy = false
            }
        }
    }

    fun unpair() {
        session.unpair()
        linkedName = null
        rescan()
    }
}

/// 主机卡片：只负责显示，焦点留给外面的按钮，遥控器不会在卡片里丢焦点。
@Composable
fun TvHostCard(palette: TvPalette, state: TvHostLinkState, modifier: Modifier = Modifier) {
    val linked = state.linkedName
    val scanning = state.scanning && state.requestingName == null && linked == null

    Column(
        modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(22.dp))
            .background(
                Brush.verticalGradient(
                    listOf(palette.accent.copy(alpha = if (palette.dark) 0.16f else 0.07f), palette.surface),
                ),
            )
            .border(1.dp, palette.line, RoundedCornerShape(22.dp))
            .padding(horizontal = 26.dp, vertical = 22.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("主机", fontSize = 11.sp, letterSpacing = 2.sp, color = palette.text3)
            Spacer(Modifier.weight(1f))
            Text(
                when {
                    linked != null -> "已连接"
                    state.requestingName != null -> "等待确认"
                    scanning -> "扫描中"
                    state.hosts.isNotEmpty() -> "${state.hosts.size} 台可选"
                    else -> "未发现"
                },
                fontSize = 10.sp,
                color = if (linked != null) palette.ok else palette.text3,
            )
        }

        Spacer(Modifier.height(14.dp))

        AnimatedContent(
            targetState = when {
                linked != null -> "linked"
                state.requestingName != null -> "requesting"
                else -> "scanning"
            },
            transitionSpec = { fadeIn(tween(220)) togetherWith fadeOut(tween(140)) },
            label = "hostCardBody",
        ) { mode ->
            when (mode) {
                "linked" -> Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Outlined.CheckCircle, null, tint = palette.ok, modifier = Modifier.size(34.dp))
                    Column(Modifier.padding(start = 14.dp)) {
                        Text(
                            linked ?: "",
                            fontSize = 22.sp,
                            fontWeight = FontWeight.Bold,
                            color = palette.text,
                        )
                        Text("图库、电视频道与影院片源都已同步", fontSize = 11.sp, color = palette.text3)
                    }
                }
                "requesting" -> Row(verticalAlignment = Alignment.CenterVertically) {
                    Radar(palette = palette, active = true)
                    Column(Modifier.padding(start = 20.dp)) {
                        Text(
                            "在「${state.requestingName}」上点允许",
                            fontSize = 19.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = palette.text,
                        )
                        Text(
                            "主机屏幕会弹出一个确认框，核对下面的数字后点允许",
                            fontSize = 11.sp,
                            color = palette.text3,
                            modifier = Modifier.padding(top = 4.dp),
                        )
                        Spacer(Modifier.height(8.dp))
                        Text(
                            state.verifyCode?.chunked(3)?.joinToString("  ") ?: "······",
                            fontSize = 30.sp,
                            fontWeight = FontWeight.Bold,
                            letterSpacing = 3.sp,
                            color = palette.accent,
                        )
                    }
                }
                else -> Row(verticalAlignment = Alignment.CenterVertically) {
                    Radar(palette = palette, active = scanning)
                    Column(Modifier.padding(start = 20.dp)) {
                        Text(
                            if (scanning) "正在局域网里找拾光主机" else "还没发现主机",
                            fontSize = 19.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = palette.text,
                        )
                        Text(
                            state.error ?: "把 Mac 打开并进「主机模式」，电视和它在同一个 Wi-Fi 下就行",
                            fontSize = 11.sp,
                            color = if (state.error != null) palette.danger else palette.text3,
                            modifier = Modifier.padding(top = 4.dp),
                        )
                        if (state.hosts.isNotEmpty()) {
                            Spacer(Modifier.height(8.dp))
                            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                state.hosts.take(3).forEach { host ->
                                    Text(
                                        host.name,
                                        fontSize = 10.sp,
                                        color = palette.accent,
                                        modifier = Modifier
                                            .clip(RoundedCornerShape(999.dp))
                                            .background(palette.accentSoft)
                                            .padding(horizontal = 9.dp, vertical = 4.dp),
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

/// 雷达：两圈呼吸光环，扫描时才有动，静止时是个安静的圆点。
@Composable
private fun Radar(palette: TvPalette, active: Boolean) {
    val transition = rememberInfiniteTransition(label = "radar")
    val pulse by transition.animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(tween(1600), RepeatMode.Restart),
        label = "radarPulse",
    )
    Box(Modifier.size(66.dp), contentAlignment = Alignment.Center) {
        if (active) {
            repeat(2) { index ->
                val progress = (pulse + index * 0.5f) % 1f
                Box(
                    Modifier
                        .size(66.dp)
                        .graphicsLayer {
                            scaleX = 0.4f + progress * 0.6f
                            scaleY = 0.4f + progress * 0.6f
                            alpha = (1f - progress) * 0.5f
                        }
                        .border(1.5.dp, palette.accent, CircleShape),
                )
            }
        }
        Box(
            Modifier
                .size(26.dp)
                .clip(CircleShape)
                .background(if (active) palette.accent else palette.surface3),
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                Icons.Outlined.Wifi,
                contentDescription = null,
                tint = if (active) palette.accentInk else palette.text3,
                modifier = Modifier.size(15.dp).alpha(if (active) 1f else 0.7f),
            )
        }
    }
}

/// 空实现已由 `TvAssistant.kt` 里的 `TvAssistantCard` 取代。