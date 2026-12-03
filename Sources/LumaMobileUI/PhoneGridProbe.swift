#if os(iOS)
import SwiftUI
import LumaDomain
import LumaDesign
import LumaGrid
import LumaMobileKit

/// 临时探针：用 Mac 上那套 `LumaGrid` 渲染主机图库。
///
/// 只为一件事——证明拆出来的 `LumaDesign` / `LumaGrid` 在 iPhone 上真的能链接、能出图。
/// 正式实现见 iPad 图库（`PadGalleryView`）与 `MobileHostGridBridge`。
/// 用 `SIMCTL_CHILD_LUMA_DEV_GRID=1` 直接打开。
struct PhoneGridProbe: View {
    let model: MobileHostModel

    @State private var host = PhotoGridHost()
    @State private var photos: [PhotoItem] = []
    @State private var bridge = MobileHostGridBridge()

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                SquarePhotoGrid(photos: photos,
                                availableWidth: proxy.size.width,
                                viewerContext: photos)
                    .environment(host)
                    .padding(.top, 8)
            }
            .scrollIndicators(.hidden)
        }
        .background(Color.lumaWindowBackground.ignoresSafeArea())
        .task {
            host.thumbSize = 118
            bridge.installThumbnailLoader(model: model)
            rebuild()
        }
        .onChange(of: model.assets.count) { _, _ in rebuild() }
    }

    private func rebuild() {
        photos = bridge.photos(for: model.assets)
    }
}
#endif