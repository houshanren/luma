import Foundation

/// 侧边栏的分组视角：按来源（默认）或按内容类型聚合。
///
/// - `bySource`：图库 / 本地存储 / 网络存储 / 网络资源 / 网络影院 / 网络电视，一级节点是「来源」。
/// - `byContent`：图片 / 视频 / 影院 / 资源 / 电视，一级节点是「内容类型」，
///   二级节点是该类型下所有来源的合并入口。
///
/// 视角随当前图库保存：不同图库接入的来源不同，共用一份容易互相干扰。
package enum SidebarLayoutMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case bySource
    case byContent

    package var id: String { rawValue }

    package var title: String {
        switch self {
        case .bySource: return "来源"
        case .byContent: return "聚合"
        }
    }

    package var detail: String {
        switch self {
        case .bySource: return "按图库、存储与站点分组"
        case .byContent: return "把全部来源的同类内容合并在一起"
        }
    }

    package var symbol: String {
        switch self {
        case .bySource: return "square.stack.3d.up"
        case .byContent: return "square.grid.2x2"
        }
    }
}

/// 聚合视角里「图片 / 视频」的二级筛选条件。
///
/// 只保存原始值，不引用视图层类型：`SidebarItem` 需要 `Codable` 落盘，
/// 媒体类型、场景、时间与视频分档都以各自 `rawValue` 记录。
/// 二级分类只描述内容本身，不描述内容存在哪个来源。
package enum AggregateFilter: Hashable, Codable, Sendable {
    /// 全部图片 / 全部视频。
    case all
    /// 媒体类型（`MediaTypeKey.rawValue`）。
    case mediaType(String)
    /// 端侧识别出的场景（`SceneCatalog` 的分类 id）。
    case scene(String)
    /// 微信目录识别出的内容场景（`WeChatLocalSource.rawValue`）。
    case weChat(String)
    /// 微信「聊天图片 · 按月」的某个月份（目录名 `yyyy-MM`）。
    case weChatMonth(String)
    /// 拍摄年份。
    case year(Int)
    /// 视频时长档（`VideoDurationBucket.rawValue`）。
    case duration(String)
    /// 视频画质档（`VideoResolutionBucket.rawValue`）。
    case resolution(String)

    package var mediaTypeKey: MediaTypeKey? {
        guard case .mediaType(let raw) = self else { return nil }
        return MediaTypeKey(rawValue: raw)
    }
}

/// 视频时长分档：按 `duration` 切，拿不到时长的条目不进任何一档。
package enum VideoDurationBucket: String, CaseIterable, Identifiable, Sendable {
    case clip
    case short
    case medium
    case long

    package var id: String { rawValue }

    package var title: String {
        switch self {
        case .clip: return "30 秒内"
        case .short: return "30 秒 – 3 分钟"
        case .medium: return "3 – 20 分钟"
        case .long: return "20 分钟以上"
        }
    }

    package func matches(seconds: Double?) -> Bool {
        guard let seconds, seconds > 0 else { return false }
        switch self {
        case .clip: return seconds < 30
        case .short: return seconds >= 30 && seconds < 180
        case .medium: return seconds >= 180 && seconds <= 1200
        case .long: return seconds > 1200
        }
    }
}

/// 视频画质分档：只按像素宽度判定，与影院的分辨率筛选同一套阈值。
package enum VideoResolutionBucket: String, CaseIterable, Identifiable, Sendable {
    case uhd4k
    case fullHD
    case sd

    package var id: String { rawValue }

    package var title: String {
        switch self {
        case .uhd4k: return "4K"
        case .fullHD: return "1080P / 2K"
        case .sd: return "720P 及以下"
        }
    }

    package func matches(width: Int) -> Bool {
        guard width > 0 else { return false }
        switch self {
        case .uhd4k: return width >= 3000
        case .fullHD: return width >= 1800 && width < 3000
        case .sd: return width < 1800
        }
    }
}

/// 聚合视角的一级内容类型。侧边栏按它生成分区，页面按它取数据。
package enum SidebarContentAxis: String, CaseIterable, Identifiable, Sendable {
    case photos
    case videos
    case cinema
    case resources
    case television

    package var id: String { rawValue }

    package var title: String {
        switch self {
        case .photos: return "图片"
        case .videos: return "视频"
        case .cinema: return "影院"
        case .resources: return "资源"
        case .television: return "电视"
        }
    }

    package var symbol: String {
        switch self {
        case .photos: return "photo.on.rectangle"
        case .videos: return "video"
        case .cinema: return "film.stack"
        case .resources: return "play.rectangle.on.rectangle"
        case .television: return "tv"
        }
    }

    /// 分区在侧边栏里的折叠键：与来源视角的键互不影响。
    package var sectionKey: String { "agg.\(rawValue)" }
}