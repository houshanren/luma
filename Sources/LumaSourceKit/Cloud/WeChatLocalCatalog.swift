import Foundation
import LumaDomain

/// 微信本机目录里的媒体来源。后缀按物理目录判定，判定不出来的一律返回 nil，
/// 由调用方按「未知来源」处理（默认照常展示）。
package enum WeChatLocalSource: String, CaseIterable, Identifiable {
    case chatImages
    case chatVideos
    case moments
    case favorites
    case cacheThumbs
    case videoCovers

    package var id: String { rawValue }

    package var title: String {
        switch self {
        case .chatImages: return "聊天图片"
        case .chatVideos: return "聊天视频"
        case .moments: return "朋友圈"
        case .favorites: return "微信收藏"
        case .cacheThumbs: return "聊天缩略图"
        case .videoCovers: return "视频封面"
        }
    }

    package var symbol: String {
        switch self {
        case .chatImages: return "photo.on.rectangle"
        case .chatVideos: return "video"
        case .moments: return "circle.dashed.inset.filled"
        case .favorites: return "bookmark"
        case .cacheThumbs: return "rectangle.on.rectangle"
        case .videoCovers: return "photo"
        }
    }

    /// 默认网格只展示用户内容；缩略图与孤儿封面属于辅助素材，需要显式进入。
    package var isPrimary: Bool {
        switch self {
        case .cacheThumbs, .videoCovers: return false
        case .chatImages, .chatVideos, .moments, .favorites: return true
        }
    }
}

/// 微信本地目录的虚拟相簿筛选：来源，或「聊天图片」的某个自然月。
package enum WeChatLocalFilter: Hashable {
    case source(WeChatLocalSource)
    case month(String)
}

package struct WeChatMonthCount: Identifiable, Hashable {
    package init(month: String, count: Int) {
        self.month = month
        self.count = count
    }

    package let month: String
    package let count: Int
    package var id: String { month }
}

package struct WeChatLocalSummary {
    package init() {}

    package var counts: [WeChatLocalSource: Int] = [:]
    package var months: [WeChatMonthCount] = []
    /// 默认网格的口径：全部媒体减去缩略图与孤儿封面。
    package var contentCount = 0

    package func count(_ source: WeChatLocalSource) -> Int { counts[source] ?? 0 }

    package var isEmpty: Bool {
        contentCount == 0 && count(.cacheThumbs) == 0 && count(.videoCovers) == 0
    }
}

/// 从路径反推微信媒体的来源与月份。
///
/// 依赖的是微信 4.x 的目录约定（已按本机 4.2.0 实测）：
/// - `msg/attach/<会话hash>/<yyyy-MM>/Img/...`
/// - `msg/video/<yyyy-MM>/NAME.mp4` 与 `NAME_thumb.jpg`
/// - `cache/<yyyy-MM>/Message/<会话>/Thumb/...`
/// - `cache/<yyyy-MM>/Sns/...`
/// - `business/favorite/...`
package enum WeChatLocalCatalog {

    package static func isWeChat(root: String) -> Bool {
        WeChatDirectoryLayout.isWeChat(root: root)
    }

    package static func classify(path: String) -> (source: WeChatLocalSource, month: String?)? {
        let parts = path.split(separator: "/").map(String.init)
        guard !parts.isEmpty else { return nil }
        let month = parts.first(where: isMonth)
        let name = (parts.last ?? "").lowercased()

        if parts.contains("favorite") { return (.favorites, nil) }
        // 微信 4.x 的聊天附件：图片在 `attach/.../<yyyy-MM>/Img`，
        // 视频在 `attach/.../<yyyy-MM>/Rec/.../V/*.mp4`（与 3.x 的 `msg/video` 不同）。
        if parts.contains("attach") {
            if parts.contains("Img") { return (.chatImages, month) }
            if parts.contains("V") {
                return (name.hasSuffix("_thumb.jpg") ? .videoCovers : .chatVideos, month)
            }
        }
        if parts.contains("video"), path.contains("msg/") {
            return (name.hasSuffix("_thumb.jpg") ? .videoCovers : .chatVideos, month)
        }
        // 朋友圈与聊天缓存都在 cache 下：用父级目录名区分，避免把视频号封面算进聊天。
        if parts.contains("cache") {
            if parts.contains("Sns") { return (.moments, month) }
            if parts.contains("Message") { return (.cacheThumbs, month) }
        }
        return nil
    }

    package static func summary(for photos: [PhotoItem]) -> WeChatLocalSummary {
        var summary = WeChatLocalSummary()
        var months: [String: Int] = [:]
        for photo in photos {
            guard let path = photo.cloudPath, let hit = classify(path: path) else { continue }
            summary.counts[hit.source, default: 0] += 1
            if hit.source == .chatImages, let month = hit.month {
                months[month, default: 0] += 1
            }
        }
        summary.contentCount = max(0, photos.count
                                  - summary.count(.cacheThumbs)
                                  - summary.count(.videoCovers))
        summary.months = months
            .map { WeChatMonthCount(month: $0.key, count: $0.value) }
            .sorted { $0.month > $1.month }
        return summary
    }

    package static func apply(_ photos: [PhotoItem], filter: WeChatLocalFilter?) -> [PhotoItem] {
        switch filter {
        case .none:
            // 默认不把缩略图与孤儿封面混进时间线；它们各有独立入口。
            return photos.filter { photo in
                guard let path = photo.cloudPath, let hit = classify(path: path) else { return true }
                return hit.source.isPrimary
            }
        case .source(let source):
            return photos.filter { photo in
                guard let path = photo.cloudPath, let hit = classify(path: path) else { return false }
                return hit.source == source
            }
        case .month(let month):
            return photos.filter { photo in
                guard let path = photo.cloudPath, let hit = classify(path: path) else { return false }
                return hit.source == .chatImages && hit.month == month
            }
        }
    }

    private static func isMonth(_ text: String) -> Bool {
        guard text.count == 7 else { return false }
        let index = text.index(text.startIndex, offsetBy: 4)
        guard text[index] == "-" else { return false }
        return Int(text.prefix(4)) != nil && Int(text.suffix(2)) != nil
    }
}
