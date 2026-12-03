#if os(iOS)
import Foundation

/// 两端共用的能力清单：iPhone 的 Tab、iPad 的侧栏与「整理」都从这里取标题、图标与状态，
/// 避免出现「iPhone 有入口、iPad 没有」的偏差。
///
/// 状态含义：
/// - `ready`：已实现，直接进；
/// - `building`：实现中，界面显示标签但不隐藏；
/// - `planned`：规划中，默认隐藏（例如保险库）。
package struct MobileCapability: Identifiable, Hashable {
    package enum State: String, Hashable {
        case ready
        case building
        case planned
    }

    /// 入口标识。两端各自把它映射到自己的导航结构。
    package enum Entry: String, Hashable {
        case gallery
        case videos
        case albums
        case people
        case places
        case scenes
        case keywords
        case favorites
        case collections
        case revisit
        case duplicates
        case ocr
        case screenshots
        case portraits
        case edited
        case recentViewed
        case recentSaved
        case hidden
        case imports
        case wechatAll
        case wechatChatImages
        case wechatChatVideos
        case wechatMoments
        case wechatFavorites
        case wechatThumbs
        case wechatCovers
        case cinema
        case cloudCinema
        case networkResource
        case networkCinema
        case tv
        case tvSources
        case devices
        case skillCode
        case memories
        case recent
        case health
        case settings
        case assistant
        case vault
        case share
    }

    package let entry: Entry
    package let title: String
    package let icon: String
    package let state: State

    package var id: String { entry.rawValue }

    package init(entry: Entry, title: String, icon: String, state: State) {
        self.entry = entry
        self.title = title
        self.icon = icon
        self.state = state
    }
}

package extension MobileCapability {
    /// 清单顺序即导航顺序；`planned` 的默认不展示。
    static let all: [MobileCapability] = [
        MobileCapability(entry: .gallery, title: "所有照片", icon: "photo.on.rectangle.angled", state: .ready),
        MobileCapability(entry: .videos, title: "视频", icon: "film", state: .ready),
        MobileCapability(entry: .albums, title: "相簿", icon: "rectangle.stack", state: .ready),
        MobileCapability(entry: .people, title: "人物", icon: "person.2", state: .ready),
        MobileCapability(entry: .places, title: "地点", icon: "mappin.and.ellipse", state: .ready),
        MobileCapability(entry: .scenes, title: "场景", icon: "leaf", state: .ready),
        MobileCapability(entry: .keywords, title: "关键词", icon: "number", state: .ready),
        MobileCapability(entry: .favorites, title: "个人收藏", icon: "heart.fill", state: .ready),
        MobileCapability(entry: .collections, title: "精选集", icon: "square.stack.3d.up", state: .ready),
        MobileCapability(entry: .revisit, title: "值得重看", icon: "clock.arrow.circlepath", state: .ready),
        MobileCapability(entry: .duplicates, title: "重复项目", icon: "square.on.square", state: .ready),
        MobileCapability(entry: .ocr, title: "包含文字", icon: "text.viewfinder", state: .ready),
        MobileCapability(entry: .screenshots, title: "截屏", icon: "camera.viewfinder", state: .ready),
        MobileCapability(entry: .portraits, title: "人像", icon: "person.crop.rectangle", state: .ready),
        MobileCapability(entry: .edited, title: "最近编辑", icon: "wand.and.stars", state: .ready),
        MobileCapability(entry: .recentViewed, title: "最近查看", icon: "eye", state: .ready),
        MobileCapability(entry: .recentSaved, title: "最近保存", icon: "square.and.arrow.down", state: .ready),
        MobileCapability(entry: .hidden, title: "已隐藏", icon: "eye.slash", state: .ready),
        MobileCapability(entry: .imports, title: "导入项目", icon: "square.and.arrow.down.on.square", state: .ready),
        MobileCapability(entry: .wechatAll, title: "微信图片", icon: "message", state: .ready),
        MobileCapability(entry: .wechatChatImages, title: "聊天图片", icon: "photo.on.rectangle", state: .ready),
        MobileCapability(entry: .wechatChatVideos, title: "聊天视频", icon: "video", state: .ready),
        MobileCapability(entry: .wechatMoments, title: "朋友圈", icon: "circle.dashed.inset.filled", state: .ready),
        MobileCapability(entry: .wechatFavorites, title: "微信收藏", icon: "bookmark", state: .ready),
        MobileCapability(entry: .wechatThumbs, title: "聊天缩略图", icon: "rectangle.on.rectangle", state: .ready),
        MobileCapability(entry: .wechatCovers, title: "视频封面", icon: "photo", state: .ready),
        MobileCapability(entry: .cinema, title: "本地影院", icon: "play.rectangle", state: .ready),
        MobileCapability(entry: .cloudCinema, title: "网盘影院", icon: "externaldrive.connected.to.line.below", state: .ready),
        MobileCapability(entry: .networkResource, title: "网络资源", icon: "link", state: .ready),
        MobileCapability(entry: .networkCinema, title: "网络影院", icon: "server.rack", state: .ready),
        MobileCapability(entry: .tv, title: "直播与节目单", icon: "tv", state: .ready),
        MobileCapability(entry: .tvSources, title: "直播源", icon: "antenna.radiowaves.left.and.right", state: .ready),
        MobileCapability(entry: .devices, title: "主机与设备", icon: "desktopcomputer", state: .ready),
        MobileCapability(entry: .skillCode, title: "技能码添加源", icon: "key", state: .ready),
        MobileCapability(entry: .memories, title: "回忆", icon: "sparkles.rectangle.stack", state: .ready),
        MobileCapability(entry: .recent, title: "最近删除", icon: "trash", state: .ready),
        MobileCapability(entry: .health, title: "图库体检", icon: "stethoscope", state: .ready),
        MobileCapability(entry: .settings, title: "图库设置", icon: "slider.horizontal.3", state: .ready),
        MobileCapability(entry: .assistant, title: "AI 助手", icon: "sparkles", state: .building),
        MobileCapability(entry: .share, title: "分享与导出", icon: "square.and.arrow.up", state: .planned),
        MobileCapability(entry: .vault, title: "保险库", icon: "lock.shield", state: .planned)
    ]

    /// 默认展示的入口：`planned` 一律不出现。
    static var visible: [MobileCapability] {
        all.filter { $0.state != .planned }
    }

    static func capability(_ entry: Entry) -> MobileCapability? {
        all.first { $0.entry == entry }
    }
}

package extension MobileCapability.Entry {
    /// 主机 `/v1/query?scope=` 的分类键；nil 表示这一项不是主机分类。
    /// 两端共用一份映射，避免「iPad 有、iPhone 没有」。
    var hostScope: String? {
        switch self {
        case .gallery: return "all"
        case .videos: return "videos"
        case .screenshots: return "screenshots"
        case .portraits: return "portraits"
        case .favorites: return "favorites"
        case .revisit: return "revisit"
        case .duplicates: return "duplicates"
        case .ocr: return "ocr"
        case .edited: return "edited"
        case .recentViewed: return "recentlyViewed"
        case .recentSaved: return "recentlySaved"
        case .hidden: return "hidden"
        case .imports: return "imports"
        case .wechatAll: return "wechatAll"
        case .wechatChatImages: return "wechat:chatImages"
        case .wechatChatVideos: return "wechat:chatVideos"
        case .wechatMoments: return "wechat:moments"
        case .wechatFavorites: return "wechat:favorites"
        case .wechatThumbs: return "wechat:cacheThumbs"
        case .wechatCovers: return "wechat:videoCovers"
        default: return nil
        }
    }
}
#endif