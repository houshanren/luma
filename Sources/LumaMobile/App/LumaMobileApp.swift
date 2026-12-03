import SwiftUI
import LumaMobileKit
import LumaMobileUI

/// iPhone 外壳：只有入口与设备类型，界面全在 `LumaMobileUI/PhoneRootView`。
@main
struct LumaMobileApp: App {
    var body: some Scene {
        WindowGroup {
            LumaLaunchGate {
                PhoneRootView(model: MobileHostModel(devicePrefix: "iphone", deviceKind: .iphone))
            }
        }
    }
}