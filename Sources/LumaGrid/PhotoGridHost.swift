import SwiftUI
import Observation
import LumaCore
import LumaDomain

/// 网格组件与宿主之间的唯一交互面。
///
/// 组件层（`PhotoCell` / 各类网格 / 框选）只读这里的展示参数并回调这里的动作，
/// 不直接持有 `LibraryStore`、`AppSettings` 或 `SelectionModel`。
/// 具体实现由组合根在启动时填好并注入给视图树。这里用 `@Observable`：
/// 视图按实际读到的属性建立依赖，改了哪个字段只刷新读到它的视图，
/// 不再让一次广播把所有网格消费者一起重算。
@MainActor
@Observable
package final class PhotoGridHost {
    // MARK: 展示参数

    /// 网格目标单元格边长（跟随工具栏缩放）。
    package var thumbSize: Double = 160
    /// 小封面圆角。
    package var smallCoverRadius: CGFloat = 6
    /// 强调色（悬停描边、光晕）。
    package var accentColor: Color = .accentColor
    /// 缩略图信息浮层开关。
    package var metadata = MetadataOptions()
    /// 悬停动效。
    package var hoverAnimation: Animation?
    /// 布局 / 切换动效。
    package var layoutAnimation: Animation?
    /// 双击打开方式。
    package var photoOpenMode: PhotoOpenMode = .viewer

    /// 视口的瞬时状态（滚动时每帧写字段）。单元格取图时读它算优先级，
    /// 不参与 Observation，改动不会让整页网格重新求值。
    package var viewport: WallViewportState { WallViewportState.shared }

    // MARK: 选中

    package var selectedIDs: Set<UUID> = []

    /// 指针当前停在哪一格。只给键盘兜底用（空格 / 回车在没有选中项时打开指针下的照片），
    /// 单元格本身不读它，所以不会因为悬停变化把整墙重新求值。
    package var hoveredPhotoID: UUID?

    // MARK: 交互

    package var handleTap: (UUID) -> Void = { _ in }
    package var setSelectionAnchor: (UUID) -> Void = { _ in }
    package var setSelectedIDs: (Set<UUID>) -> Void = { _ in }
    package var clearSelection: () -> Void = {}
    package var openPhoto: (UUID, PhotoOpenMode) -> Void = { _, _ in }
    package var openViewer: (UUID, [PhotoItem]) -> Void = { _, _ in }
    /// 拖拽落在某个格子上：返回是否已处理（相簿 / 系统相簿内排序）。
    package var handleCellDrop: ([NSItemProvider], UUID, Bool) -> Bool = { _, _, _ in false }
    /// 照片右键菜单（菜单实现留在 App 侧，组件只负责挂载）。
    package var contextMenu: (PhotoItem, Set<UUID>) -> AnyView = { _, _ in
        AnyView(EmptyView())
    }

    package init() {}
}
