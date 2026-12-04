#if os(iOS)
import SwiftUI
import LumaMobileKit

/// 网格里的本机缩略图：滚动时按需向 PhotoKit 取，取到之前留底色占位。
struct MobileLocalThumb: View {
    let asset: MobileLocalAsset
    var pixel: CGFloat = 400
    var contentMode: ContentMode = .fill

    @State private var image: UIImage?
    /// 当前图对应的键：格子被复用成另一张照片时，旧图不能先闪一下。
    @State private var loadedKey: String?

    private var key: String { "\(asset.id)|\(Int(pixel))" }

    var body: some View {
        ZStack {
            if let image, loadedKey == key {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            }
        }
        .task(id: key) {
            // 命中缓存就直接上屏：来回滑动时不再出现「先空一下再出图」。
            if let hit = MobileLocalLibrary.shared.cachedThumbnail(for: asset, pixel: pixel) {
                image = hit
                loadedKey = key
                return
            }
            // 快速滑动时给一点缓冲：还没停稳就被取消的格子，不再向 PhotoKit 发请求，
            // 否则一次快滑能堆出几十个解码任务，主线程跟着一起卡。
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled else { return }
            let fetched = await MobileLocalLibrary.shared.thumbnail(for: asset, pixel: pixel)
            guard !Task.isCancelled else { return }
            image = fetched
            loadedKey = key
        }
    }
}
#endif