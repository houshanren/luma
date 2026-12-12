package ai.luma.android.tv

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusDirection
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalFocusManager

/// 顶栏里可被寻址的控件。顶栏与侧栏两种排布共用同一批 id，
/// 所以「源 / 频道 / 筛选 / 搜索 / 栏目 / 我的 / 内容区」在任何排布下都是同一套规则。
internal sealed interface TvBarId {
    /// 左端入口：0 源 / 1 频道 / 2 筛选 / 3 搜索。
    data class Entry(val index: Int) : TvBarId

    /// 当前选中的栏目 tab（聚焦即切模式下它会随焦点变化）。
    data object Tab : TvBarId

    /// 右上角「我的」。
    data object Me : TvBarId

    /// 内容区（片单 / 详情）。
    data object Content : TvBarId
}

/// 焦点中枢：整个应用里「谁亮着、焦点该去哪儿」只在这里决定。
///
/// 规则（与 docs 对齐）：
/// 1. 顶栏所有控件互斥，同一时刻只有一个 active；
/// 2. 面板打开期间背景不可聚焦（overlayOpen），焦点属于面板；
/// 3. 关闭面板后焦点还给打开它的控件；控件已经不在了就回内容区。
@Stable
internal class TvFocusHub {

    /// 当前激活（实底）的控件。null = 顶栏没有控件亮着（焦点在内容区）。
    var active: TvBarId? by mutableStateOf(null)

    /// 面板打开时把激活钉住；null = 没有面板。
    var pinned: TvBarId? by mutableStateOf(null)

    /// 有面板 / 抽屉开着：顶栏与内容区一律不可聚焦，焦点只能在面板里。
    var overlayOpen: Boolean by mutableStateOf(false)

    /// 每个 id 的请求计数：控件侧用 LaunchedEffect 监听，计数变了就 requestFocus。
    private val ticks = mutableStateMapOf<TvBarId, Int>()

    fun tick(id: TvBarId): Int = ticks[id] ?: 0

    fun request(id: TvBarId) {
        ticks[id] = tick(id) + 1
    }

    /// 面板打开：激活钉在打开它的控件上，背景不可聚焦。
    fun open(opener: TvBarId) {
        pinned = opener
        active = opener
        overlayOpen = true
    }

    /// 面板关掉但没走到 restore（被另一个页面 / 面板接手）：把钉住的激活一并撤掉，
    /// 否则顶栏会一直停在这颗控件上，栏目 tab 再也不亮。
    fun release(opener: TvBarId) {
        if (pinned == opener) pinned = null
    }

    /// 面板关闭：原路返回。opener 已经不在了（换了布局 / 模式）就回内容区。
    /// `openerExists` 由调用方判断：顶栏卸载（详情页）时传 false。
    fun restore(opener: TvBarId, openerExists: Boolean = true) {
        pinned = null
        overlayOpen = false
        val target = if (openerExists) opener else TvBarId.Content
        active = target
        request(target)
    }
}

/// 面板根节点上的「焦点围栏」：面板开着时，方向键先按系统规则在面板内部走，
/// 只有当这一步会把焦点送出面板（贴着边按向外的方向）才原地退回。
///
/// 退回和判断都在同一次按键回调里完成，还没到绘制帧，所以屏幕上看不出焦点动过。
/// 用法：挂在面板最外层容器上，容器本身要是焦点节点（`focusGroup()` + `focusable()`）。
@Composable
internal fun Modifier.tvFocusFence(active: Boolean): Modifier {
    val focusManager = LocalFocusManager.current
    // 面板自己也是一个焦点节点：焦点被系统丢掉时，从这里把光标拉回面板。
    val panelFocus = remember { FocusRequester() }
    // 面板子树里有没有焦点：onFocusChanged 在焦点事务里同步回调，按键时读到的是最新值。
    var inside by remember { mutableStateOf(true) }
    // 焦点不在了就加一次「收回来」的请求。用计数而不是布尔，连续丢失也能重新触发。
    var recapture by remember { mutableIntStateOf(0) }
    // 回收时要看「此刻」还开着没有：面板已经在关了就别再抢焦点，否则会和还焦点打架。
    val stillActive by rememberUpdatedState(active)
    LaunchedEffect(recapture) {
        if (recapture <= 0) return@LaunchedEffect
        // 等一帧：焦点丢失往往是因为聚焦节点刚被重组掉，当帧请求会落空。
        androidx.compose.runtime.withFrameNanos { }
        if (stillActive) runCatching { panelFocus.requestFocus() }
    }
    return this
        .focusRequester(panelFocus)
        .onFocusChanged {
            inside = it.hasFocus
            // 面板开着却没有焦点 = 聚焦节点被页面切换 / 列表刷新重组掉了，
            // 或者被系统分给了别的窗口。不收回来的话，下一键就打到背后的片单上。
            if (active && !it.hasFocus) recapture += 1
        }
        .onKeyEvent { event ->
            if (!active || event.type != KeyEventType.KeyDown) return@onKeyEvent false
            val direction = event.key.focusDirection() ?: return@onKeyEvent false
            // 焦点已经不在了：这一键不按方向走，先收回面板。
            if (!inside) {
                recapture += 1
                return@onKeyEvent true
            }
            // 默认的方向键移动由这里代劳：先走一步，再判断有没有走出面板。
            focusManager.moveFocus(direction)
            if (!inside) {
                focusManager.moveFocus(direction.inverse())
                // 连退都退不回来（面板外没有可聚焦节点）：再收一次。
                if (!inside) recapture += 1
            }
            true
        }
}

private fun Key.focusDirection(): FocusDirection? = when (this) {
    Key.DirectionUp -> FocusDirection.Up
    Key.DirectionDown -> FocusDirection.Down
    Key.DirectionLeft -> FocusDirection.Left
    Key.DirectionRight -> FocusDirection.Right
    else -> null
}

private fun FocusDirection.inverse(): FocusDirection = when (this) {
    FocusDirection.Up -> FocusDirection.Down
    FocusDirection.Down -> FocusDirection.Up
    FocusDirection.Left -> FocusDirection.Right
    FocusDirection.Right -> FocusDirection.Left
    else -> this
}