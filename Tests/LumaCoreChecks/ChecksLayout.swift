import Foundation
import LumaCore
import PlaybackCore
import TestSupport

func runLayoutChecks() {

    expectEqual(ThumbnailSizing.bucket(for: 1), 128, "最小档位为 128")
    expectEqual(ThumbnailSizing.bucket(for: 128), 128, "128 命中自身档位")
    expectEqual(ThumbnailSizing.bucket(for: 129), 192, "129 向上取整到 192")
    expectEqual(ThumbnailSizing.bucket(for: 480), 512, "480 向上取整到 512")
    expectEqual(ThumbnailSizing.bucket(for: 5_000), 1024, "超出上限收敛到 1024")
    expectEqual(ThumbnailSizing.quickPixel, 192, "快速层固定 192")



    expectEqual(GridLayout.columns(contentWidth: 1000, targetSize: 200, spacing: 4), 4, "正方形网格列数")
    expectClose(GridLayout.squareCellWidth(contentWidth: 1000, columns: 4, spacing: 4), 247,
                accuracy: 0.01, "正方形格子边长")
    expectEqual(GridLayout.columns(contentWidth: 10, targetSize: 200, spacing: 4), 1, "窄容器至少一列")

    let filled = GridLayout.justifiedRows(aspects: [1.5, 1.5],
                                          width: 1000,
                                          targetHeight: 500,
                                          spacing: 4)
    expectEqual(filled.count, 1, "两张横图排成一行")
    if let row = filled.first {
        let total = row.reduce(0) { $0 + $1.width } + CGFloat(max(0, row.count - 1)) * 4
        expectClose(total, 1000, accuracy: 0.5, "已填满的行宽度等于容器")
        expectEqual(row.map(\.index), [0, 1], "保持原始顺序")
    }

    let single = GridLayout.justifiedRows(aspects: [4], width: 400, targetHeight: 300, spacing: 4)
    expectEqual(single.count, 1, "单张照片一行")
    if let item = single.first?.first {
        expectClose(item.width, 400, accuracy: 0.5, "单张超宽照片不越界")
        expectClose(item.height, 100, accuracy: 0.5, "高度按宽高比收敛")
    }

    expect(GridLayout.justifiedRows(aspects: [], width: 800, targetHeight: 200, spacing: 4).isEmpty,
           "空输入不产生行")

    let longRun = GridLayout.justifiedRows(aspects: Array(repeating: 4, count: 20),
                                           width: 4000, targetHeight: 10, spacing: 0)
    expect(longRun.allSatisfy { $0.count <= 8 }, "单行最多 8 张")



    let masonry = GridLayout.masonryColumns(aspects: [1, 2, 0.5, 1.5, 1, 1], columns: 3)
    expectEqual(masonry.count, 3, "瀑布流列数")
    expectEqual(masonry.flatMap { $0 }.sorted(), Array(0..<6), "每张照片只落进一列")
    expectEqual(masonry[0], [0, 4], "每次都落到当前最矮的列")
    expect(GridLayout.masonryColumns(aspects: [], columns: 3).allSatisfy(\.isEmpty),
           "空输入不产生照片")
    expectEqual(GridLayout.masonryColumns(aspects: [1, 2], columns: 1), [[0, 1]],
                "单列时保持原始顺序")



    let consecutive = TripSegmentation.spans(placeKeys: ["a", "a", "a"],
                                             dayOrdinals: [100, 101, 102])
    expectEqual(consecutive.count, 1, "同地点连续日期合并为一段")

    let gap = TripSegmentation.spans(placeKeys: ["a", "a", "a"],
                                     dayOrdinals: [100, 102, 103])
    expectEqual(gap, [0...0, 1...2], "隔天即另起一段")

    let moved = TripSegmentation.spans(placeKeys: ["a", "b", "b"],
                                       dayOrdinals: [100, 101, 102])
    expectEqual(moved, [0...0, 1...2], "地点变化即分段")

    expectEqual(TripSegmentation.spans(placeKeys: [], dayOrdinals: []), [], "空输入不产生行程段")
    expectEqual(TripSegmentation.spans(placeKeys: ["a"], dayOrdinals: [1]), [0...0], "单张照片单独成段")

    checkWallLayout()
}

/// 分段布局：段高估算、偏移↔下标、锚点还原、可见范围。
private func checkWallLayout() {
    let metrics = WallMetrics(columns: 4, rowHeight: 104, headerHeight: 60)
    let layout = PhotoWallLayout(metrics: metrics, sections: [
        WallSectionSpec(id: "a", itemCount: 10),                      // 3 行 → 60 + 312 = 372
        WallSectionSpec(id: "b", itemCount: 3, measuredHeight: 400)   // 实测优先
    ])

    expectClose(layout.sections[0].height, 372, accuracy: 0.01, "未实测段按行估算（含段头）")
    expect(layout.sections[0].isMeasured == false, "未实测段标记正确")
    expectClose(layout.sections[1].top, 372, accuracy: 0.01, "第二段从第一段底部开始")
    expectClose(layout.contentHeight, 772, accuracy: 0.01, "内容高度为两段之和")
    expect(layout.sections[1].isMeasured, "实测段标记正确")
    expectEqual(layout.itemCount, 13, "总张数")

    expectEqual(layout.itemIndex(at: 0), 0, "段头区域落在第一张")
    expectEqual(layout.itemIndex(at: 169), 4, "第一段第 2 行（60 + 104）")
    expectEqual(layout.itemIndex(at: 431), 10, "第二段段头仍算该段第一张")
    expectEqual(layout.itemIndex(at: 771), 10, "末段只有一行时收敛到该行首张")
    expectEqual(layout.itemIndex(at: -50), 0, "负偏移收敛到开头")

    expectClose(layout.offset(ofItemIndex: 10) ?? -1, 432, accuracy: 0.01, "第 11 张在第二段首行")
    expect(layout.offset(ofItemIndex: 13) == nil, "越界下标返回 nil")

    if let anchor = layout.anchor(at: 432) {
        expectEqual(anchor.sectionID, "b", "锚点落在第二段")
        expectEqual(anchor.itemIndex, 0, "锚点为段内第一张")
        expectClose(anchor.fraction, 0, accuracy: 0.01, "贴住行首时 fraction 为 0")
    } else {
        expect(false, "应能算出锚点")
    }
    if let round = layout.anchor(at: 432 + 52), let offset = layout.offset(for: round) {
        expectClose(offset, 484, accuracy: 0.01, "锚点与偏移可来回换算")
    } else {
        expect(false, "锚点换算应可还原")
    }
    expect(layout.offset(for: WallAnchor(sectionID: "missing", itemIndex: 0, fraction: 0)) == nil,
           "未知段返回 nil")

    let range = layout.itemRange(in: CGRect(x: 0, y: 0, width: 100, height: 800))
    expectEqual(range.lowerBound, 0, "可见范围从第一张开始")
    expectEqual(range.upperBound, 13, "可见范围覆盖到末尾")
    expect(layout.itemRange(in: CGRect(x: 0, y: 0, width: 100, height: 10)).upperBound
           <= metrics.columns, "只看见段头时范围不超过一行")

    let empty = PhotoWallLayout(metrics: metrics, sections: [])
    expect(empty.itemIndex(at: 0) == nil, "空布局没有下标")
    expect(empty.itemRange(in: .zero).isEmpty, "空布局范围为空")
}
