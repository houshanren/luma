import SwiftUI
import LumaMobileKit
import LumaMobileUI

/// iPad 外壳：侧栏 + 右侧详情栏的三栏布局，见 `LumaMobileUI/PadRootView`。
@main
struct LumaPadApp: App {
    var body: some Scene {
        WindowGroup {
            LumaLaunchGate {
                PadRootView(model: MobileHostModel(devicePrefix: "ipad", deviceKind: .ipad))
            }
        }
    }
}