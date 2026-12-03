#if os(iOS)
import SwiftUI
import LumaMobileKit

/// 网格里的本机缩略图：滚动时按需向 PhotoKit 取，取到之前留底色占位。
struct MobileLocalThumb: View {
    let asset: MobileLocalAsset
    var pixel: CGFloat = 400
    var contentMode: ContentMode = .fill

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            }
        }
        .task(id: asset.id) {
            image = await MobileLocalLibrary.shared.thumbnail(for: asset, pixel: pixel)
        }
    }
}
#endif
