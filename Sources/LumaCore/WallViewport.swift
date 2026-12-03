import CoreGraphics
import Foundation

/// 滚动速度档位。对应系统「照片」预取策略里的 stopped / slow / medium / fast 四档。
package enum WallScrollRegime: Int, Comparable {
    case stopped
    case slow
    case medium
    case fast

    package static func < (lhs: WallScrollRegime, rhs: WallScrollRegime) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// 网格视口的瞬时状态：只写字段，不参与 SwiftUI 观察。
///
/// 为什么用引用类型而不是 `@State`：视口中心、可见数量、速度在滚动时每帧都变；
/// 走可观察属性会让整页网格重新求值（见 `GalleryScrollBookkeeping` 的同类说明）。
///
/// 单元格取图时只读这里算一个「离视口中心多远」的优先级，
/// 调度器按这个优先级排队（对应官方 `PXGThumbnailRequestQueue.sortRequests`）。
package final class WallViewportState {
    package static let shared = WallViewportState()

    /// 视口中心对应的照片下标；-1 表示当前网格没有上报（例如人物详情等小网格）。
    package private(set) var centerIndex = -1
    /// 当前网格的列数。
    package private(set) var columns = 0
    /// 视口内的格子数量。
    package private(set) var visibleCount = 0
    /// 当前滚动速度档。
    package private(set) var regime: WallScrollRegime = .stopped
    /// 最近一次上报时间：切换页面后旧视口不能继续决定优先级。
    private var updatedAt: TimeInterval = 0
    /// 分段头高度（由视图实测一次后回填）：把滚动偏移换算成照片下标时要减掉它。
    package private(set) var sectionHeaderHeight: CGFloat = 0

    package init() {}

    package func reportSectionHeaderHeight(_ height: CGFloat) {
        guard height.isFinite, height >= 0, abs(height - sectionHeaderHeight) > 0.5 else { return }
        sectionHeaderHeight = height
    }

    package func update(centerIndex: Int, columns: Int, visibleCount: Int, regime: WallScrollRegime) {
        self.centerIndex = centerIndex
        self.columns = max(0, columns)
        self.visibleCount = max(0, visibleCount)
        self.regime = regime
        self.updatedAt = ProcessInfo.processInfo.systemUptime
    }

    /// 视口是否仍然可信：超过 2 秒没有上报（切到别的页面 / 停止滚动）就按「未知」处理，
    /// 让所有格子回到同一优先级，避免用上一页的中心位置饿死当前页。
    private var isFresh: Bool {
        centerIndex >= 0 && ProcessInfo.processInfo.systemUptime - updatedAt < 2
    }

    /// 离视口中心多少个格子。未上报视口时返回 0（按可见处理，不能把图饿死）。
    package func distance(forIndex index: Int) -> CGFloat {
        guard isFresh, index >= 0 else { return 0 }
        return CGFloat(abs(index - centerIndex))
    }

    /// 0 = 视口内，1 = 近带，2 = 远带。
    ///
    /// 甩动时把「可见」的判定收紧：此时只有真正在屏幕里的格子值得优先解码，
    /// 其余排到近带，避免快速滚动时几百个刚出屏的请求堵在前面。
    package func priority(forIndex index: Int) -> Int {
        guard isFresh, index >= 0 else { return 0 }
        let half = regime == .fast
            ? max(1, visibleCount / 3)
            : max(1, visibleCount / 2)
        let distance = abs(index - centerIndex)
        if distance <= half { return 0 }
        if distance <= half * 2 + max(columns, 1) { return 1 }
        return 2
    }
}