import WidgetKit
import SwiftUI
import LumaWidgetUI

/// 桌面小组件的入口：图库 / 影院 / 电视 / 资源。
///
/// 数据来自 App 侧写好的快照（`WidgetFeedStore`），小组件进程不碰图库数据库；
/// 四个组件的界面在 `LumaWidgetUI` 里与 iPhone / iPad 共用。
@main
struct LumaWidgetBundle: WidgetBundle {
    var body: some Widget {
        LumaGalleryWidget()
        LumaCinemaWidget()
        LumaTVWidget()
        LumaResourcesWidget()
    }
}