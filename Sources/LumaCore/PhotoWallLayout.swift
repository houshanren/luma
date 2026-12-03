import CoreGraphics

/// 网格的一段（通常是一个月）。`measuredHeight` 为 nil 时按行数估算。
package struct WallSectionSpec: Equatable {
    package let id: String
    package let itemCount: Int
    /// 进入过视口后回填的实测高度（含段头）；nil = 用估算。
    package let measuredHeight: CGFloat?

    package init(id: String, itemCount: Int, measuredHeight: CGFloat? = nil) {
        self.id = id
        self.itemCount = itemCount
        self.measuredHeight = measuredHeight
    }
}

/// 网格尺寸：列数、行高（含行间距）、段头高度。
package struct WallMetrics: Equatable {
    package let columns: Int
    package let rowHeight: CGFloat
    package let headerHeight: CGFloat

    package init(columns: Int, rowHeight: CGFloat, headerHeight: CGFloat = 0) {
        self.columns = max(1, columns)
        self.rowHeight = max(1, rowHeight)
        self.headerHeight = max(0, headerHeight)
    }

    package func rows(for count: Int) -> Int {
        guard count > 0 else { return 0 }
        return (count + columns - 1) / columns
    }

    /// 未实测时的高度估算：段头 + 行高 × 行数。
    package func estimatedHeight(for count: Int) -> CGFloat {
        headerHeight + CGFloat(rows(for: count)) * rowHeight
    }
}

package struct WallSectionGeometry: Equatable {
    package let id: String
    /// 段在内容坐标里的上沿。
    package let top: CGFloat
    package let height: CGFloat
    package let isMeasured: Bool
    /// 段内第一张照片在整页序列里的全局下标。
    package let firstItemIndex: Int
    package let itemCount: Int

    package var bottom: CGFloat { top + height }
    package var isEmpty: Bool { itemCount <= 0 }
}

/// 一个锚点：某段的某个 item 在视口顶部的相对位置（0 = 刚好贴住顶部）。
/// 换页 / 换档后按锚点还原，对应官方的 `createAnchorForScrollingToSectionIndexPath:`。
package struct WallAnchor: Equatable {
    package let sectionID: String
    package let itemIndex: Int
    package let fraction: CGFloat

    package init(sectionID: String, itemIndex: Int, fraction: CGFloat) {
        self.sectionID = sectionID
        self.itemIndex = max(0, itemIndex)
        self.fraction = min(max(0, fraction), 1)
    }
}

/// 照片墙的纯计算布局：只回答「偏移 ↔ 下标 ↔ 矩形」三件映射，不依赖 SwiftUI。
///
/// 与系统「照片」的对应关系：
/// - 分段与估算高度：`PXPhotosSectionedLayout` 的 `_shouldFaultInSection:` /
///   `didFaultInSublayout:atIndex:fromEstimatedContentSize:`；
/// - 行式网格：`PXGGridLayout` 只按行给出可视范围内需要装载的 item。
package struct PhotoWallLayout {
    package let metrics: WallMetrics
    package let sections: [WallSectionGeometry]
    package let contentHeight: CGFloat
    package let itemCount: Int

    package init(metrics: WallMetrics, sections specs: [WallSectionSpec]) {
        self.metrics = metrics
        var geometry: [WallSectionGeometry] = []
        geometry.reserveCapacity(specs.count)
        var top: CGFloat = 0
        var firstItem = 0
        for spec in specs {
            let count = max(0, spec.itemCount)
            let height = spec.measuredHeight ?? metrics.estimatedHeight(for: count)
            geometry.append(WallSectionGeometry(id: spec.id,
                                               top: top,
                                               height: height,
                                               isMeasured: spec.measuredHeight != nil,
                                               firstItemIndex: firstItem,
                                               itemCount: count))
            top += height
            firstItem += count
        }
        self.sections = geometry
        self.contentHeight = top
        self.itemCount = firstItem
    }

    package var isEmpty: Bool { itemCount <= 0 }

    /// 落在某个偏移上的段下标（二分）。偏移超出范围时收敛到首 / 末段。
    package func sectionIndex(at offset: CGFloat) -> Int? {
        guard !sections.isEmpty else { return nil }
        if offset <= 0 { return 0 }
        if offset >= contentHeight { return sections.count - 1 }
        var low = 0
        var high = sections.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if sections[mid].top <= offset {
                low = mid
            } else {
                high = mid - 1
            }
        }
        return low
    }

    /// 偏移处应该显示的第一张照片（全局下标）。
    /// 落在段头区域时返回该段第一张；空段会被跳过。
    package func itemIndex(at offset: CGFloat) -> Int? {
        guard !isEmpty, let start = sectionIndex(at: offset) else { return nil }
        let clamped = min(max(0, offset), max(0, contentHeight - 0.001))

        // 从命中的段往后找第一个非空段；都没命中则回退到最后一个非空段。
        var index = start
        while index < sections.count, sections[index].isEmpty { index += 1 }
        if index >= sections.count {
            index = start
            while index >= 0, sections[index].isEmpty { index -= 1 }
            guard index >= 0 else { return nil }
        }
        let section = sections[index]
        let local = clamped - section.top - metrics.headerHeight
        guard local > 0 else { return section.firstItemIndex }
        let row = min(Int(local / metrics.rowHeight), max(0, metrics.rows(for: section.itemCount) - 1))
        let result = section.firstItemIndex + row * metrics.columns
        return min(result, section.firstItemIndex + section.itemCount - 1)
    }

    /// 某张照片所在行的上沿。用于换档后按锚点还原滚动位置。
    package func offset(ofItemIndex index: Int) -> CGFloat? {
        guard index >= 0, index < itemCount,
              let section = sections.first(where: {
                  index >= $0.firstItemIndex && index < $0.firstItemIndex + $0.itemCount
              }) else { return nil }
        let local = index - section.firstItemIndex
        let row = local / metrics.columns
        return section.top + metrics.headerHeight + CGFloat(row) * metrics.rowHeight
    }

    package func anchor(at offset: CGFloat) -> WallAnchor? {
        guard let index = itemIndex(at: offset),
              let section = sections.first(where: {
                  index >= $0.firstItemIndex && index < $0.firstItemIndex + $0.itemCount
              }),
              let rowTop = self.offset(ofItemIndex: index) else { return nil }
        let fraction = (offset - rowTop) / metrics.rowHeight
        return WallAnchor(sectionID: section.id,
                          itemIndex: index - section.firstItemIndex,
                          fraction: fraction)
    }

    package func offset(for anchor: WallAnchor) -> CGFloat? {
        guard let section = sections.first(where: { $0.id == anchor.sectionID }),
              anchor.itemIndex < section.itemCount else { return nil }
        let row = anchor.itemIndex / metrics.columns
        return section.top + metrics.headerHeight
            + CGFloat(row) * metrics.rowHeight
            + anchor.fraction * metrics.rowHeight
    }

    /// 与矩形相交的照片下标范围（用于预取带 / 渲染范围）。
    package func itemRange(in rect: CGRect) -> Range<Int> {
        guard !isEmpty else { return 0..<0 }
        let start = itemIndex(at: rect.minY) ?? 0
        let lastOffset = max(rect.minY, rect.maxY - 0.001)
        let last = itemIndex(at: lastOffset) ?? start
        let end = min(itemCount, last + metrics.columns)
        return start..<max(start, end)
    }
}