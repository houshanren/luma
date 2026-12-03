#if os(iOS)
import SwiftUI
import LumaDomain
import LumaDesign
import LumaGrid
import LumaMobileKit

/// 主机图库 → `LumaGrid` 的桥。iPhone 与 iPad 共用同一套网格与缩略图管线：
/// 主机给的是 `HostAssetSummary`（字符串 id + 已预取的 UIImage），网格层要的是 `PhotoItem`（UUID）。
///
/// 两边靠两张表互查。必须放在引用类型里——注入的闭包捕获的是同一个实例，
/// 值类型会在注入那一刻被复制成旧快照。
@MainActor
final class MobileHostGridBridge {
    private(set) var assetIDs: [UUID: String] = [:]
    private(set) var assets: [String: HostAssetSummary] = [:]

    /// 主机的 [主机资产] → 网格的 [PhotoItem]。顺序即展示顺序。
    func photos(for list: [HostAssetSummary]) -> [PhotoItem] {
        var ids: [UUID: String] = [:]
        var table: [String: HostAssetSummary] = [:]
        let photos = list.map { asset -> PhotoItem in
            let item = PhotoItem(filename: asset.name,
                                 originalName: asset.name,
                                 capturedAt: Date(timeIntervalSince1970: TimeInterval(asset.capturedAtEpoch)),
                                 pixelWidth: asset.width,
                                 pixelHeight: asset.height,
                                 fileSize: 0,
                                 kind: asset.isVideo ? .video : .photo,
                                 isFavorite: asset.isFavorite,
                                 duration: asset.isVideo ? Double(asset.durationMs) / 1000 : nil)
            ids[item.id] = asset.id
            table[asset.id] = asset
            return item
        }
        assetIDs = ids
        assets = table
        return photos
    }

    func asset(for photoID: UUID) -> HostAssetSummary? {
        guard let id = assetIDs[photoID] else { return nil }
        return assets[id]
    }

    /// 主机缩略图是快照之后批量预取的：格子先出现、图稍后到。
    /// 这里等一会儿再给结果，而不是立刻当作失败。
    func installThumbnailLoader(model: MobileHostModel) {
        let bridge = self
        ThumbnailLoaderRegistry.load = { photo, _, _, onQuick in
            guard let assetID = bridge.assetIDs[photo.id] else { return nil }
            for _ in 0..<40 {
                if let image = model.thumbnails[assetID] {
                    onQuick(image)
                    return image
                }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            return nil
        }
    }
}
#endif