import Foundation
import PlaybackCore

// MARK: - 主机信息契约
//
// `GET /v1/info` 是每个客户端连上主机后发的第一个请求，用来回答三件事：
//   1. 我连的是哪台主机、跑的是哪个版本；
//   2. 协议版本对不对（客户端按 `protocolVersion` 决定要不要降级）；
//   3. 这台主机开了哪些功能（客户端据此决定侧栏渲染哪些入口，不能强行打开）。
//
// 只读、无鉴权，响应里不带任何图库路径、账号与源地址。

/// 客户端可据以隐藏入口的功能位。
///
/// 键名与[跨端规则 §2](../docs/product/luma-cross-platform-rules-2026-11.md) 的功能注册表一致；
/// 新增功能只加字段，不改既有字段含义。
// @wire
public struct HostFeatureFlags: Codable, Hashable {
    /// 图库是基础模块，恒为 true，留着是为了让客户端少写一个特例。
    public var library: Bool
    public var cinema: Bool
    /// 网络资源（资源站）：关闭后影院来源里不出现「资源」。
    public var catalog: Bool
    public var television: Bool
    /// 网络存储（网盘）。
    public var cloud: Bool

    public init(library: Bool, cinema: Bool, catalog: Bool, television: Bool, cloud: Bool) {
        self.library = library
        self.cinema = cinema
        self.catalog = catalog
        self.television = television
        self.cloud = cloud
    }
}

/// `GET /v1/info` 响应。
// @wire
public struct HostInfoResponse: Codable, Hashable {
    /// 协议版本：客户端在协议不匹配时提示升级，而不是按旧格式硬解。
    public var protocolVersion: Int
    /// 主机名，用于设备状态卡与主机切换列表。
    public var hostName: String
    /// `macOS` / `windows`；同一套契约下不同主机的实现差异由它区分。
    public var platform: String
    public var appVersion: String
    /// 当前图库显示名（不含路径）。
    public var libraryName: String
    /// 当前图库的照片总数；系统图库分页时取该范围的总数。
    public var assetCount: Int
    public var videoCount: Int
    /// 已添加的网络影院 / 资源站源数量。
    public var catalogSourceCount: Int
    /// 已添加的电视播放列表数量。
    public var televisionPlaylistCount: Int
    public var features: HostFeatureFlags
    public var startedAtEpoch: Int

    public init(protocolVersion: Int,
                hostName: String,
                platform: String,
                appVersion: String,
                libraryName: String,
                assetCount: Int,
                videoCount: Int,
                catalogSourceCount: Int,
                televisionPlaylistCount: Int,
                features: HostFeatureFlags,
                startedAtEpoch: Int) {
        self.protocolVersion = protocolVersion
        self.hostName = hostName
        self.platform = platform
        self.appVersion = appVersion
        self.libraryName = libraryName
        self.assetCount = assetCount
        self.videoCount = videoCount
        self.catalogSourceCount = catalogSourceCount
        self.televisionPlaylistCount = televisionPlaylistCount
        self.features = features
        self.startedAtEpoch = startedAtEpoch
    }
}

// MARK: - 配对与设备令牌（/v1/pair）
//
// 主机在「多端访问」页显示一枚 6 位配对码；客户端拿码换设备令牌（Bearer），
// 之后除 `/v1/info` 与 `/v1/pair` 外的所有路由都要带令牌。
//
// 令牌是主机生成的随机串，客户端只负责保存；主机只存哈希，
// 因此配置文件泄露也换不回令牌本身。

/// 客户端设备类型：用于设备列表的图标与「谁在播」的展示。
// @wire
public enum HostDeviceKind: String, Codable {
    case mac
    case windows
    case iphone
    case ipad
    case androidPhone
    case androidTV
}

/// `POST /v1/pair` 请求。
// @wire
public struct HostPairRequest: Codable, Hashable {
    /// 主机上显示的 6 位配对码。
    public var code: String
    public var deviceID: String
    public var deviceName: String
    public var deviceKind: HostDeviceKind

    public init(code: String, deviceID: String, deviceName: String, deviceKind: HostDeviceKind) {
        self.code = code
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.deviceKind = deviceKind
    }
}

/// `POST /v1/pair` 响应。`token` 只在这一次返回，主机不再取回明文。
// @wire
public struct HostPairResponse: Codable, Hashable {
    public var token: String
    public var hostID: String
    public var hostName: String
    public var protocolVersion: Int
    public var pairedAtEpoch: Int

    public init(token: String,
                hostID: String,
                hostName: String,
                protocolVersion: Int,
                pairedAtEpoch: Int) {
        self.token = token
        self.hostID = hostID
        self.hostName = hostName
        self.protocolVersion = protocolVersion
        self.pairedAtEpoch = pairedAtEpoch
    }
}

/// `POST /v1/pair/request`：免输入的「请求连接」。
///
/// 客户端不猜配对码，而是让主机弹一次确认框：两端显示同一个 6 位验证码，
/// 用户在 Mac 上点「允许」即可。`clientToken` 是客户端自己生成的随机串，
/// 轮询结果时必须带上它，避免同网段的其他设备读到别人的令牌。
// @wire
public struct HostPairRequestStart: Codable, Hashable {
    public var deviceID: String
    public var deviceName: String
    public var deviceKind: HostDeviceKind
    public var clientToken: String

    public init(deviceID: String, deviceName: String, deviceKind: HostDeviceKind, clientToken: String) {
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.deviceKind = deviceKind
        self.clientToken = clientToken
    }
}

/// 请求已登记：主机正在等用户点「允许」。
// @wire
public struct HostPairPending: Codable, Hashable {
    public var requestID: String
    /// 两端同显的 6 位验证码：用户核对「屏幕上这两个数字是不是一样」。
    public var verifyCode: String
    public var hostID: String
    public var hostName: String
    public var expiresAtEpoch: Int

    public init(requestID: String, verifyCode: String, hostID: String,
                hostName: String, expiresAtEpoch: Int) {
        self.requestID = requestID
        self.verifyCode = verifyCode
        self.hostID = hostID
        self.hostName = hostName
        self.expiresAtEpoch = expiresAtEpoch
    }
}

/// 配对轮询的状态。
///
/// 特意放在顶层而不是嵌在 `HostPairStatusResponse` 里：契约生成器只认文件顶层的声明，
/// 嵌套枚举会被引用却不会被生成，Kotlin / C# 端会落到 `kotlin.collections.State` 上而编译失败。
// @wire
public enum HostPairState: String, Codable {
    case pending
    case approved
    case denied
    case expired
    case unknown
}

/// `GET /v1/pair/request/status`：轮询结果。
// @wire
public struct HostPairStatusResponse: Codable, Hashable {
    public var state: HostPairState
    /// 只有 `approved` 时带令牌，其余情况为空。
    public var pair: HostPairResponse?

    public init(state: HostPairState, pair: HostPairResponse? = nil) {
        self.state = state
        self.pair = pair
    }
}

/// 已配对设备（`GET /v1/devices`）。不含令牌与令牌哈希。
// @wire
public struct HostDeviceInfo: Codable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var kind: HostDeviceKind
    public var pairedAtEpoch: Int
    /// 最近一次带令牌请求的时间；从没请求过等于配对时间。
    public var lastSeenEpoch: Int
    /// 用户是否在主机上关闭了这台设备：关闭后令牌仍保留，但请求一律拒绝，重新打开即恢复。
    public var paused: Bool

    public init(id: String,
                name: String,
                kind: HostDeviceKind,
                pairedAtEpoch: Int,
                lastSeenEpoch: Int,
                paused: Bool = false) {
        self.id = id
        self.name = name
        self.kind = kind
        self.pairedAtEpoch = pairedAtEpoch
        self.lastSeenEpoch = lastSeenEpoch
        self.paused = paused
    }
}

// @wire
public struct HostDeviceListResponse: Codable, Hashable {
    public var items: [HostDeviceInfo]

    public init(items: [HostDeviceInfo]) {
        self.items = items
    }
}

/// `POST /v1/pair/revoke` 请求：按设备 ID 撤销令牌。
// @wire
public struct HostUnpairRequest: Codable, Hashable {
    public var deviceID: String

    public init(deviceID: String) {
        self.deviceID = deviceID
    }
}

// MARK: - 图库读取（/v1/query · /v1/thumb）
//
// 客户端只要两样东西就能画出网格：分页的条目摘要，和按 id 取的缩略图字节。
// 摘要里不含任何主机路径，缩略图也不带 EXIF。

/// 网格里一条内容的最小描述。
// @wire
public struct HostAssetSummary: Codable, Hashable, Identifiable {
    public var id: String
    /// 显示名：优先用户标题，其次原始文件名。
    public var name: String
    public var capturedAtEpoch: Int
    public var width: Int
    public var height: Int
    public var isVideo: Bool
    /// 视频时长毫秒；照片为 0。
    public var durationMs: Int
    public var isFavorite: Bool
    // 以下字段为 2026-12 新增：旧主机不返回时保持 nil，客户端按「未知」处理。
    /// 媒体形态：photo / video / live / panorama / selfie / animated / raw …
    public var mediaKind: String?
    public var isScreenshot: Bool?
    public var isEdited: Bool?
    public var isHidden: Bool?
    public var addedAtEpoch: Int?
    /// library / system / cloud / local / wechat
    public var source: String?
    /// 微信来源：chatImages / chatVideos / moments / favorites / cacheThumbs / videoCovers
    public var wechatSource: String?
    /// 微信聊天图片的自然月，例如 2025-08。
    public var wechatMonth: String?

    public init(id: String,
                name: String,
                capturedAtEpoch: Int,
                width: Int,
                height: Int,
                isVideo: Bool,
                durationMs: Int,
                isFavorite: Bool,
                mediaKind: String? = nil,
                isScreenshot: Bool? = nil,
                isEdited: Bool? = nil,
                isHidden: Bool? = nil,
                addedAtEpoch: Int? = nil,
                source: String? = nil,
                wechatSource: String? = nil,
                wechatMonth: String? = nil) {
        self.id = id
        self.name = name
        self.capturedAtEpoch = capturedAtEpoch
        self.width = width
        self.height = height
        self.isVideo = isVideo
        self.durationMs = durationMs
        self.isFavorite = isFavorite
        self.mediaKind = mediaKind
        self.isScreenshot = isScreenshot
        self.isEdited = isEdited
        self.isHidden = isHidden
        self.addedAtEpoch = addedAtEpoch
        self.source = source
        self.wechatSource = wechatSource
        self.wechatMonth = wechatMonth
    }
}

/// `GET /v1/library/counts` 响应：侧栏各分类的条目数。
/// 键沿用 `SystemQueryScope.rawKey`（all / videos / screenshots / favorites / …），
/// 微信来源使用 `wechat:<source>`，聊天图片月份放在 `wechatMonths`。
// @wire
public struct HostLibraryCounts: Codable, Hashable {
    public var counts: [String: Int]
    public var wechatMonths: [HostMonthCount]

    public init(counts: [String: Int], wechatMonths: [HostMonthCount]) {
        self.counts = counts
        self.wechatMonths = wechatMonths
    }
}

// @wire
public struct HostMonthCount: Codable, Hashable, Identifiable {
    public var month: String
    public var count: Int

    public var id: String { month }

    public init(month: String, count: Int) {
        self.month = month
        self.count = count
    }
}

/// `GET /v1/library/categories` 响应：侧栏分类目录。
/// 分组、顺序、标题、图标与计数都由主机决定，客户端只负责按这份清单渲染；
/// 计数为 0 的条目主机不会下发（工具页这类无计数的条目 `count == nil`，始终下发）。
// @wire
public struct HostCategoryCatalog: Codable, Hashable {
    public var groups: [HostCategoryGroup]
    /// 有内容的场景分类（scope 形如 `scene:people`），给场景目录页直接用。
    public var scenes: [HostCategoryItem]

    public init(groups: [HostCategoryGroup], scenes: [HostCategoryItem]) {
        self.groups = groups
        self.scenes = scenes
    }
}

// @wire
public struct HostCategoryGroup: Codable, Hashable, Identifiable {
    public var id: String
    public var title: String
    public var items: [HostCategoryItem]

    public init(id: String, title: String, items: [HostCategoryItem]) {
        self.id = id
        self.title = title
        self.items = items
    }
}

// @wire
public struct HostCategoryItem: Codable, Hashable, Identifiable {
    /// 客户端页面标识，与移动端侧栏条目一一对应（如 `allPhotos` / `wechatChatImages`）。
    public var id: String
    public var title: String
    public var icon: String
    /// `/v1/query?scope=` 的取值；nil 表示这一项不是按 scope 分页的页面。
    public var scope: String?
    /// 条目数；nil 表示不参与「为 0 隐藏」。
    public var count: Int?

    public init(id: String, title: String, icon: String, scope: String?, count: Int?) {
        self.id = id
        self.title = title
        self.icon = icon
        self.scope = scope
        self.count = count
    }
}

/// `GET /v1/library/albums` 响应：主机相簿 / 文件夹目录。
/// `id` 同时是 `/v1/query?scope=` 的取值（`systemAlbum-123` / `systemFolder-45` / `album-<uuid>`），
/// 客户端点开相簿就是按这个 scope 分页，数量与列表同一口径。
// @wire
public struct HostAlbumCatalog: Codable, Hashable {
    public var nodes: [HostAlbumNode]

    public init(nodes: [HostAlbumNode]) {
        self.nodes = nodes
    }
}

// @wire
public struct HostAlbumNode: Codable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var count: Int
    /// 封面条目（`HostAssetSummary.id`）；没有封面时为 nil。
    public var coverID: String?
    /// 所属文件夹的 id；根级为 nil。
    public var parentID: String?
    public var isFolder: Bool

    public init(id: String, name: String, count: Int,
                coverID: String?, parentID: String?, isFolder: Bool) {
        self.id = id
        self.name = name
        self.count = count
        self.coverID = coverID
        self.parentID = parentID
        self.isFolder = isFolder
    }
}

/// `GET /v1/query` 响应：一页条目 + 总数，客户端据此决定要不要继续滚。
// @wire
public struct HostQueryResponse: Codable, Hashable {
    public var items: [HostAssetSummary]
    public var offset: Int
    public var limit: Int
    /// 与 `HostInfoResponse.assetCount` 同一口径，避免两处数字不一致。
    public var total: Int

    public init(items: [HostAssetSummary], offset: Int, limit: Int, total: Int) {
        self.items = items
        self.offset = offset
        self.limit = limit
        self.total = total
    }
}

// MARK: - 相册回传

/// `POST /v1/imports` 响应。
///
/// 主机按 SHA-256 内容哈希做幂等键：同一张照片重复回传只返回已有条目，
/// 客户端据此把本地资产标记为「已回传」，不必再比对文件名。
// @wire
public struct HostImportResult: Codable, Hashable {
    /// 入库后的资产 id；系统照片图库模式下可能为空（异步入库，稍后同步即可见）。
    public var assetID: String
    /// 主机上已经有同一内容：本次没有产生副本。
    public var duplicate: Bool
    public var title: String
    /// 入库后的图库总数，客户端可以直接刷新计数。
    public var total: Int

    public init(assetID: String, duplicate: Bool, title: String, total: Int) {
        self.assetID = assetID
        self.duplicate = duplicate
        self.title = title
        self.total = total
    }
}

// MARK: - 单条详情与播放票据
//
// 网格只给摘要；点开一条才需要详情，播放前先换一张票据。
// 票据里是相对地址而不是绝对地址：客户端自己拼主机前缀，主机换端口不用改缓存。

/// `GET /v1/asset/detail?id=` 响应。缺的字段用空值，不隐藏字段。
/// 不含任何主机路径。
// @wire
public struct HostAssetDetail: Codable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var capturedAtEpoch: Int
    public var addedAtEpoch: Int
    public var width: Int
    public var height: Int
    public var fileSize: Int64
    public var isVideo: Bool
    public var durationMs: Int
    public var isFavorite: Bool
    /// 0–5；未知为 0。
    public var rating: Int
    public var cameraMake: String?
    public var cameraModel: String?
    public var lens: String?
    public var placeName: String?
    public var keywords: [String]

    public init(id: String,
                name: String,
                capturedAtEpoch: Int,
                addedAtEpoch: Int,
                width: Int,
                height: Int,
                fileSize: Int64,
                isVideo: Bool,
                durationMs: Int,
                isFavorite: Bool,
                rating: Int,
                cameraMake: String? = nil,
                cameraModel: String? = nil,
                lens: String? = nil,
                placeName: String? = nil,
                keywords: [String] = []) {
        self.id = id
        self.name = name
        self.capturedAtEpoch = capturedAtEpoch
        self.addedAtEpoch = addedAtEpoch
        self.width = width
        self.height = height
        self.fileSize = fileSize
        self.isVideo = isVideo
        self.durationMs = durationMs
        self.isFavorite = isFavorite
        self.rating = rating
        self.cameraMake = cameraMake
        self.cameraModel = cameraModel
        self.lens = lens
        self.placeName = placeName
        self.keywords = keywords
    }
}

/// `GET /v1/playback?id=` 响应：一次播放的取流票据。
///
/// `url` 是相对路径（如 `/v1/video?id=...`），配合设备令牌原样请求即可；
/// 票据本身只是「主机允许你现在播」的声明，真正的鉴权仍走 Bearer。
// @wire
public struct HostPlaybackTicket: Codable, Hashable {
    public var assetID: String
    public var url: String
    public var contentType: String
    public var expiresAtEpoch: Int
    public var supportsRange: Bool
    /// true 表示主机要现转码，客户端应准备更长的起播等待。
    public var isTranscoded: Bool

    public init(assetID: String,
                url: String,
                contentType: String,
                expiresAtEpoch: Int,
                supportsRange: Bool,
                isTranscoded: Bool) {
        self.assetID = assetID
        self.url = url
        self.contentType = contentType
        self.expiresAtEpoch = expiresAtEpoch
        self.supportsRange = supportsRange
        self.isTranscoded = isTranscoded
    }

    /// 播放地址不带文件名时（`/v1/video?id=...`），按 MIME 补一个容器扩展名：
    /// AVFoundation 靠它选解复用器，缺了会直接报「Cannot Open」。
    public var containerPathExtension: String? {
        switch contentType.lowercased() {
        case "video/mp4": return "mp4"
        case "video/quicktime": return "mov"
        case "video/x-m4v": return "m4v"
        case "video/webm": return "webm"
        case "video/x-matroska": return "mkv"
        default: return nil
        }
    }
}

/// 助手问答：手机只发问题与所在页面，模型与 Key 都留在主机。
public struct HostAssistantRequest: Codable {
    public var question: String
    /// 打开助手时所在的页签（library / tv / cinema / resource / me），用于给回答补上下文。
    public var context: String?

    public init(question: String, context: String? = nil) {
        self.question = question
        self.context = context
    }
}

public struct HostAssistantReply: Codable {
    public var answer: String
    /// 回答这轮用的引擎（如 `local · qwen2.5:3b`），排障时能看到是谁答的。
    public var engine: String?

    public init(answer: String, engine: String? = nil) {
        self.answer = answer
        self.engine = engine
    }
}

/// 弹幕：主机把旁挂文件或 B 站拉下来的结果统一成 `DanmakuItem` 发给客户端。
public struct HostDanmakuResponse: Codable {
    public var items: [DanmakuItem]
    /// 实际命中的来源，客户端据此显示「B 站 / 同名 XML」。
    public var source: DanmakuSource
    /// 没拿到时的说明（如同名文件不存在、B 站接口被风控）。
    public var note: String?

    public init(items: [DanmakuItem], source: DanmakuSource, note: String? = nil) {
        self.items = items
        self.source = source
        self.note = note
    }
}

/// `/v1` 的协议常量：不进 wire，但主机与各端客户端都按它比对版本。
public enum HostProtocolRules {
    /// 当前协议版本。破坏性改动才 +1；加字段不算。
    public static let version = 1
    public static let infoPath = "/v1/info"
    public static let pairPath = "/v1/pair"
    /// 免输入配对：发起与轮询（都在 `publicPaths` 里，配对前可访问）。
    public static let pairRequestPath = "/v1/pair/request"
    public static let pairStatusPath = "/v1/pair/request/status"
    public static let unpairPath = "/v1/pair/revoke"
    public static let devicesPath = "/v1/devices"
    public static let queryPath = "/v1/query"
    /// 主机源清单：读快照 / 删一条（删除会把 Mac 上的源一起删掉）。
    public static let sourcesPath = "/v1/sources"
    public static let sourcesDeletePath = "/v1/sources/delete"
    public static let thumbPath = "/v1/thumb"
    /// 侧栏分类计数：媒体形态、更多项目、微信来源。
    public static let libraryCountsPath = "/v1/library/counts"
    /// 侧栏分类目录：分组、顺序、标题、图标与计数都由主机决定。
    public static let libraryCategoriesPath = "/v1/library/categories"
    /// 主机相簿 / 文件夹目录（含每本数量与封面）。
    public static let libraryAlbumsPath = "/v1/library/albums"
    public static let assetPath = "/v1/asset"
    public static let videoPath = "/v1/video"
    public static let detailPath = "/v1/asset/detail"
    public static let playbackPath = "/v1/playback"
    /// 相册回传：手机把原图 / 原片 POST 上来，主机按内容哈希幂等入库。
    public static let importsPath = "/v1/imports"
    /// 助手问答：手机把问题发上来，主机用自己配好的模型回答。
    public static let assistantPath = "/v1/assistant"
    /// 弹幕：同名旁挂文件优先，其次按 cid / bvid 从 B 站拉。
    public static let danmakuPath = "/v1/danmaku"

    /// 播放票据的有效期：够客户端在拿到后立刻开始拉流。
    public static let playbackTicketTTLSeconds = 300

    /// 分页默认与上限：上限挡住「一次拉全库」的误用。
    public static let defaultQueryLimit = 60
    public static let maximumQueryLimit = 200
    /// 缩略图边长档位，客户端与服务端都用这组值。
    public static let defaultThumbPixel = 320
    public static let minimumThumbPixel = 64
    public static let maximumThumbPixel = 1024

    /// 配对前可访问的路由：客户端要先拿到主机名与版本，才谈得上配对。
    /// 免输入配对的两条路由也在这里：手机还没令牌，但需要发起请求并轮询结果。
    public static let publicPaths: Set<String> = [infoPath, pairPath, pairRequestPath, pairStatusPath]
}