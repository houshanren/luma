import SwiftUI
import LumaMobileKit
import LumaMobileUI

/// iPhone 外壳：只有入口与设备类型，界面全在 `LumaMobileUI/PhoneRootView`。
@main
struct LumaMobileApp: App {
    init() {
        #if DEBUG
        // 真机播放基准：只有设了 LUMA_BENCH_URL 才生效，平时完全不参与。
        MobileBenchHarness.startIfRequested()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            LumaLaunchGate {
                PhoneRootView(model: MobileHostModel(devicePrefix: "iphone", deviceKind: .iphone))
            }
        }
    }
}