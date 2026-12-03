import AppKit
import SwiftUI
import LumaContentCore
import LumaSourceKit


/// 详情页正文的滚动偏移：图集页头用它做「向下滚动时收缩」。
struct CatalogDetailScrollKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}


/// 图集网格在滚动坐标系里的位置与宽度：用来估算当前可见的格子，提前预取缩略图。
struct CatalogGalleryFrameKey: PreferenceKey {
    static var defaultValue: CGRect = .zero

    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next != .zero { value = next }
    }
}
