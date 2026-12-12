package ai.luma.android.tv.data

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.setValue

/// 遥控器上可改的那几件事。
///
/// 方向、OK、返回、菜单不在这里：它们是走位与退出的地基，改了页面就退不出去，
/// 而且各家遥控器把这几颗键做成硬键、系统层也可能先吃掉。
enum class TvKeyAction(val id: String, val label: String, val defaultCode: Int) {
    PrevChannel("prev", "上一台", 167),
    NextChannel("next", "下一台", 166),
    PlayPause("pause", "播放暂停", 85),
    Stop("stop", "停止", 86),
    Signal("signal", "信号源", 165),
    Audio("audio", "音效面板", 175),
    Record("record", "录制", 130),
    LastChannel("last", "上一频道", 229),
    SeekBack("seekback", "快退", 89),
    SeekForward("seekfwd", "快进", 90),
    Search("search", "搜索 / 语音", 84),
}

/// 键位表：动作 → 键码，落在本机一份很小的 prefs 里。
///
/// 只存「主键位」；老遥控器的同义键（比如 87 与 166 都是 CH-）由 aliases 兜住，
/// 用户改键不会把同义键改坏，也不会因为改键把某一个物理键变成死键。
object TvKeymap {

    private const val STORE = "luma.tv.keys"

    /// 组合期读一下就能跟着改键刷新（播放器里的键位表据此重建）。
    var revision by mutableIntStateOf(0)
        private set

    /// 导航键与数字键：不接受绑定，也不在设置里出现。
    /// 数字键要留给「按台号直跳」，绑成功能键会跟直播的输号打架。
    val locked: Set<Int> = setOf(4, 19, 20, 21, 22, 23, 82) + (7..16).toSet()

    /// 同义键：固定指向同一个动作，不参与改键。
    private val aliases: Map<Int, TvKeyAction> = mapOf(
        87 to TvKeyAction.NextChannel,
        88 to TvKeyAction.PrevChannel,
        126 to TvKeyAction.PlayPause,
        127 to TvKeyAction.PlayPause,
        172 to TvKeyAction.Signal,
        219 to TvKeyAction.Search,
        231 to TvKeyAction.Search,
    )

    fun codes(context: Context): Map<TvKeyAction, Int> {
        val prefs = context.getSharedPreferences(STORE, Context.MODE_PRIVATE)
        return TvKeyAction.entries.associateWith { action ->
            prefs.getInt(action.id, action.defaultCode)
        }
    }

    /// 键码 → 动作：播放器每个按键事件查一次这张表。
    fun load(context: Context): Map<Int, TvKeyAction> {
        val map = aliases.toMutableMap()
        codes(context).forEach { (action, code) ->
            if (code > 0) map[code] = action
        }
        return map
    }

    /// 绑一颗键：原来占着这颗键的动作会被解绑（置 0），避免一个键两件事。
    fun bind(context: Context, action: TvKeyAction, code: Int) {
        val prefs = context.getSharedPreferences(STORE, Context.MODE_PRIVATE)
        val editor = prefs.edit()
        codes(context).forEach { (other, bound) ->
            if (other != action && bound == code) editor.putInt(other.id, 0)
        }
        editor.putInt(action.id, code)
        editor.apply()
        revision += 1
    }

    fun reset(context: Context) {
        context.getSharedPreferences(STORE, Context.MODE_PRIVATE).edit().clear().apply()
        revision += 1
    }

    /// 抢键之前先看看这颗键现在归谁：设置页要用它提示「已从 XX 拿过来」。
    fun ownerOf(context: Context, code: Int): TvKeyAction? =
        codes(context).entries.firstOrNull { it.value == code }?.key

    /// 某个动作当前占着的全部键码（含同义键）：面板里做硬拦截时查同一张表。
    fun codesOf(context: Context, action: TvKeyAction): Set<Int> =
        load(context).filterValues { it == action }.keys

    /// 键名：设置页与说明都用它，免得界面上出现裸键码。
    fun keyName(code: Int): String = when (code) {
        0 -> "未绑定"
        in 7..16 -> "${code - 7}"
        4 -> "返回"
        19 -> "上键"
        20 -> "下键"
        21 -> "左键"
        22 -> "右键"
        23 -> "OK"
        82 -> "菜单"
        84 -> "语音"
        85 -> "播放暂停"
        86 -> "停止"
        87 -> "下一个"
        88 -> "上一个"
        89 -> "快退"
        90 -> "快进"
        126 -> "播放"
        127 -> "暂停"
        130 -> "录制"
        165 -> "信息"
        166 -> "CH-"
        167 -> "CH+"
        172 -> "节目单"
        175 -> "音效"
        183 -> "红色键"
        184 -> "绿色键"
        185 -> "黄色键"
        186 -> "蓝色键"
        219, 231 -> "语音助手"
        229 -> "上一频道"
        else -> "键码 $code"
    }
}