package ai.luma.android.tv.data

import ai.luma.android.core.EPGData
import ai.luma.android.core.EPGProgram
import ai.luma.android.core.TVChannelInfo
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

/// 全局搜索的共享索引。
/// 直播模块把频道与节目单放进来，主壳把主机图库放进来；搜索页只读，不反向依赖任何模块，
/// 这样搜索才能同时服务电视 / 图库 / 本地 / 影院，而不是长在直播里。
object TvSearchIndex {
    var channels by mutableStateOf<List<TVChannelInfo>>(emptyList())
    var epg by mutableStateOf<EPGData?>(null)
    /// 主机图库：asset id 与文件名。
    var photos by mutableStateOf<List<Pair<String, String>>>(emptyList())
    var liveSyncedAt by mutableStateOf(0L)

    /// 搜索页选中之后交给直播模块消费：目标频道 + 可选节目（回看 / 预约）。
    var pendingChannelId by mutableStateOf<String?>(null)
    var pendingProgram by mutableStateOf<EPGProgram?>(null)

    fun requestChannel(id: String, program: EPGProgram? = null) {
        pendingChannelId = id
        pendingProgram = program
    }
}