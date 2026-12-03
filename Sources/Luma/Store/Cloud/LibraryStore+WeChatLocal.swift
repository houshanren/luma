import Foundation
import LumaSourceKit

/// 微信本地存储的虚拟相簿：来源筛选与「聊天图片 · 按月」聚合。
///
/// 这里只留被视图直接读、参与 Observation 追踪的派生属性；
/// 切换筛选这类动作在 `CloudDomain.selectWeChatLocalFilter`。
extension LibraryStore {

    /// 当前打开的是否为微信本机目录。
    var isWeChatLocalMount: Bool {
        guard let mount = cloudMounts.first(where: { $0.id == currentCloudMountID }) else { return false }
        return mount.kind == .localDirectory && WeChatLocalCatalog.isWeChat(root: mount.baseURL)
    }

    /// 来源计数与月份清单。以扫描清单的规模与末项路径作为缓存键：
    /// 扫描中每批清单都会增长，扫描结束后保持稳定，不会在视图重算时反复分类。
    var weChatLocalSummary: WeChatLocalSummary {
        guard isWeChatLocalMount else { return WeChatLocalSummary() }
        let key = [
            cloudModel.scanMountID?.uuidString ?? "",
            String(cloudModel.scanPhotos.count),
            cloudModel.scanPhotos.last?.cloudPath ?? ""
        ].joined(separator: "|")
        if cloudModel.weChatSummaryKey == key, let cached = cloudModel.weChatSummary {
            return cached
        }
        let summary = WeChatLocalCatalog.summary(for: cloudModel.scanPhotos)
        cloudModel.weChatSummary = summary
        cloudModel.weChatSummaryKey = key
        return summary
    }
}