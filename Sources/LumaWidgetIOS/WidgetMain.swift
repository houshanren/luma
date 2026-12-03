import WidgetKit
import SwiftUI
import LumaWidgetUI

/// iPhone / iPad 主屏幕与锁屏小组件入口。
///
/// 与 macOS 的 `LumaWidget` 共用 `LumaWidgetUI`，四类小组件（图库 / 影院 / 电视 / 资源）
/// 的界面、时间线与快照读取只维护一份；这里只负责把 bundle 交给系统。
@main
struct LumaMobileWidgetBundle: WidgetBundle {
    var body: some Widget {
        LumaGalleryWidget()
        LumaCinemaWidget()
        LumaTVWidget()
        LumaResourcesWidget()
    }
}