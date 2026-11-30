import Foundation

/// AI 写操作的风险等级。决定审批方式与是否默认自动执行。
package enum AIRiskLevel: String, Codable, CaseIterable, Identifiable {
    /// 只读：检索、读取详情、查看节目单。
    case read
    /// 可逆写：评分、旗标、色标、关键词、标题、相簿加入 / 移出。
    case reversible
    /// 破坏性 / 批量：删除、压缩原文件、批量刮削、清空进度。
    case destructive
    /// 外部副作用：请求站点、下载、打开外链、播放。
    case external

    package var id: String { rawValue }

    package var title: String {
        switch self {
        case .read: return "只读"
        case .reversible: return "可逆"
        case .destructive: return "高风险"
        case .external: return "外部"
        }
    }

    package var symbol: String {
        switch self {
        case .read: return "eye"
        case .reversible: return "arrow.uturn.backward"
        case .destructive: return "exclamationmark.triangle"
        case .external: return "arrow.up.right.square"
        }
    }

    package var isWrite: Bool { self != .read }
}

/// 计划里的一步：用户先看做什么、影响什么、风险多大。
package struct AIPlanStep: Codable, Identifiable, Equatable {
    package var id = UUID()
    package var title: String
    package var detail: String
    package var tool: String?
    package var risk: AIRiskLevel

    package init(title: String,
                 detail: String = "",
                 tool: String? = nil,
                 risk: AIRiskLevel = .read) {
        self.title = title
        self.detail = detail
        self.tool = tool
        self.risk = risk
    }
}

package enum AIPlanStatus: String, Codable {
    case pending
    case approved
    case cancelled
}

/// 多步任务的计划卡。
package struct AIPlan: Codable, Identifiable, Equatable {
    package var id = UUID()
    package var summary: String
    package var steps: [AIPlanStep]
    package var status: AIPlanStatus = .pending
    package var createdAt = Date()

    package init(summary: String,
                 steps: [AIPlanStep],
                 status: AIPlanStatus = .pending) {
        self.summary = summary
        self.steps = steps
        self.status = status
    }

    package var writeStepCount: Int { steps.filter(\.risk.isWrite).count }
    package var highestRisk: AIRiskLevel {
        steps.map(\.risk).max { lhs, rhs in
            Self.rank(lhs) < Self.rank(rhs)
        } ?? .read
    }

    private static func rank(_ risk: AIRiskLevel) -> Int {
        switch risk {
        case .read: return 0
        case .reversible: return 1
        case .external: return 2
        case .destructive: return 3
        }
    }
}

/// 对话产出的可保存对象：相簿、片单、清理清单、报告、回忆影片。
package enum AIArtifactKind: String, Codable {
    case album
    case playlist
    case cleanupList
    case report
    case memoryMovie
    case cinemaReport
    case unknown

    package var title: String {
        switch self {
        case .album: return "相簿"
        case .playlist: return "片单"
        case .cleanupList: return "清理清单"
        case .report: return "报告"
        case .memoryMovie: return "回忆影片"
        case .cinemaReport: return "影院报告"
        case .unknown: return "成果"
        }
    }

    package var symbol: String {
        switch self {
        case .album: return "rectangle.stack.badge.plus"
        case .playlist: return "music.note.list"
        case .cleanupList: return "trash.slash"
        case .report: return "doc.text.magnifyingglass"
        case .memoryMovie: return "film.stack"
        case .cinemaReport: return "popcorn"
        case .unknown: return "shippingbox"
        }
    }
}

package struct AIArtifact: Codable, Identifiable, Equatable {
    package var id = UUID()
    package var kind: AIArtifactKind
    package var title: String
    package var detail: String
    package var count: Int
    package var photoIDs: [UUID]
    package var albumID: UUID?
    package var createdAt = Date()

    package init(kind: AIArtifactKind,
                 title: String,
                 detail: String = "",
                 count: Int = 0,
                 photoIDs: [UUID] = [],
                 albumID: UUID? = nil) {
        self.kind = kind
        self.title = title
        self.detail = detail
        self.count = count
        self.photoIDs = photoIDs
        self.albumID = albumID
    }
}

/// 跨对话保留的长期偏好。按图库保存，只作为「偏好」注入，不覆盖当前指令。
package struct AIMemoryNote: Codable, Identifiable, Equatable {
    package var id = UUID()
    package var text: String
    package var isEnabled = true
    package var createdAt = Date()
    package var updatedAt = Date()

    package init(text: String, isEnabled: Bool = true) {
        self.text = text
        self.isEnabled = isEnabled
    }
}

/// 上下文胶囊：让用户看见模型这次到底带了什么。
package enum AIContextKind: String, Codable, CaseIterable, Identifiable {
    case range
    case selection
    case search
    case cinema
    case viewer
    case clipboard
    case mention

    package var id: String { rawValue }

    package var title: String {
        switch self {
        case .range: return "当前范围"
        case .selection: return "选中"
        case .search: return "搜索"
        case .cinema: return "影院"
        case .viewer: return "查看器"
        case .clipboard: return "剪贴板"
        case .mention: return "指认"
        }
    }

    package var symbol: String {
        switch self {
        case .range: return "square.stack.3d.up"
        case .selection: return "cursorarrow.rays"
        case .search: return "magnifyingglass"
        case .cinema: return "film.stack"
        case .viewer: return "photo"
        case .clipboard: return "doc.on.clipboard"
        case .mention: return "at"
        }
    }
}

package struct AIContextCapsule: Identifiable, Equatable {
    package var id: String { kind.rawValue }
    package var kind: AIContextKind
    package var title: String
    package var detail: String
    package var isEnabled: Bool

    package init(kind: AIContextKind,
                 title: String,
                 detail: String = "",
                 isEnabled: Bool = true) {
        self.kind = kind
        self.title = title
        self.detail = detail
        self.isEnabled = isEnabled
    }
}

package enum AIToolStepStatus: String, Codable {
    case running
    case done
    case failed
}

/// 执行时间线的一步：运行中实时追加，结束后保留。
package struct AIToolStep: Identifiable, Equatable {
    package var id = UUID()
    package var title: String
    package var detail: String
    package var status: AIToolStepStatus
    package var startedAt = Date()
    package var duration: TimeInterval?

    package init(title: String,
                 detail: String = "",
                 status: AIToolStepStatus = .running) {
        self.title = title
        self.detail = detail
        self.status = status
    }
}

package enum AIErrorCode: String, Codable {
    case missingKey
    case invalidBaseURL
    case unauthorized
    case rateLimited
    case network
    case server
    case badResponse
    case toolFailed
    case permission
    case cancelled
    case unknown

    package var title: String {
        switch self {
        case .missingKey: return "缺少 API Key"
        case .invalidBaseURL: return "接口地址无效"
        case .unauthorized: return "凭据无效"
        case .rateLimited: return "请求过于频繁"
        case .network: return "网络不可用"
        case .server: return "服务端错误"
        case .badResponse: return "返回无法解析"
        case .toolFailed: return "工具执行失败"
        case .permission: return "没有权限"
        case .cancelled: return "已停止"
        case .unknown: return "未知错误"
        }
    }
}

package struct AIApprovalItem: Identifiable, Equatable {
    package var id: String
    package var title: String
    package var detail: String
    package var risk: AIRiskLevel

    package init(id: String,
                 title: String,
                 detail: String = "",
                 risk: AIRiskLevel) {
        self.id = id
        self.title = title
        self.detail = detail
        self.risk = risk
    }
}

package struct AIApprovalRequest: Identifiable, Equatable {
    package var id = UUID()
    package var title: String
    package var summary: String
    package var items: [AIApprovalItem]
    package var allowsTaskScope: Bool
    /// 本轮涉及的工具名；「始终允许」只记住其中可记忆的部分。
    package var toolNames: [String]
    /// 可被「始终允许」记住的工具：可逆写，不含外部连接器与高风险操作。
    package var memorableToolNames: [String]

    package init(title: String,
                 summary: String = "",
                 items: [AIApprovalItem],
                 allowsTaskScope: Bool = true,
                 toolNames: [String] = [],
                 memorableToolNames: [String] = []) {
        self.title = title
        self.summary = summary
        self.items = items
        self.allowsTaskScope = allowsTaskScope
        self.toolNames = toolNames
        self.memorableToolNames = memorableToolNames
    }

    package var highestRisk: AIRiskLevel {
        items.map(\.risk).max { lhs, rhs in
            Self.rank(lhs) < Self.rank(rhs)
        } ?? .read
    }

    private static func rank(_ risk: AIRiskLevel) -> Int {
        switch risk {
        case .read: return 0
        case .reversible: return 1
        case .external: return 2
        case .destructive: return 3
        }
    }
}

package enum AIApprovalDecision: String {
    case allowOnce
    case allowTask
    /// 记住本轮可记忆的工具，之后同类写操作不再确认。
    case allowAlways
    case deny
}

/// 对话里渲染的模块内容卡。照片走缩略图条，其余四个模块走这里。
package enum AIResultDomain: String, Codable, CaseIterable {
    case photo
    case cinema
    case catalog
    case networkCinema
    case tv

    package var title: String {
        switch self {
        case .photo: return "图库"
        case .cinema: return "影院"
        case .catalog: return "网络资源"
        case .networkCinema: return "网络影院"
        case .tv: return "网络电视"
        }
    }

    package var symbol: String {
        switch self {
        case .photo: return "photo.stack"
        case .cinema: return "popcorn"
        case .catalog: return "antenna.radiowaves.left.and.right"
        case .networkCinema: return "play.rectangle.on.rectangle"
        case .tv: return "tv"
        }
    }

    /// 影片海报是竖版，频道与资源是横版。
    package var isPortrait: Bool { self == .cinema || self == .networkCinema }
}

/// 内容卡的版式：同一份工具结果按类型走不同排版，而不是全塞进一张通用卡。
package enum AIResultPreviewKind: String, Codable {
    /// 影片：海报 + 元数据行。
    case movie
    /// 剧集：集数与观看进度。
    case series
    /// 频道 / 资源：横版行。
    case channel
    /// 节目单条目：频道 · 时段。
    case program
    /// 统计：匹配 / 未匹配的占比条。
    case stats
}

/// 卡片的轻重语气：只用于状态与进度，不做装饰色。
package enum AIResultTone: String, Codable {
    case normal
    case ok
    case warn
    case danger
}

/// 影片卡里的「键 - 值」行，例如 匹配 / 片源 / 位置 / 状态。
package struct AIResultMetaRow: Codable, Identifiable, Equatable {
    package var id: String { key }
    package var key: String
    package var value: String
    package var tone: AIResultTone

    package init(key: String, value: String, tone: AIResultTone = .normal) {
        self.key = key
        self.value = value
        self.tone = tone
    }
}

/// 统计卡里的一条占比：标签、数值、占比与语气。
package struct AIResultStat: Codable, Identifiable, Equatable {
    package var id: String { label }
    package var label: String
    package var value: String
    package var fraction: Double
    package var tone: AIResultTone

    package init(label: String,
                 value: String,
                 fraction: Double,
                 tone: AIResultTone = .normal) {
        self.label = label
        self.value = value
        self.fraction = fraction
        self.tone = tone
    }
}

/// 工具结果里可展示的一条内容：标题、副标题、海报、点击目标，以及卡片的版式数据。
package struct AIResultPreview: Codable, Identifiable, Equatable {
    package var id = UUID()
    package var domain: AIResultDomain
    package var title: String
    package var subtitle: String
    package var imageURL: String?
    package var photoID: UUID?
    package var targetID: String?
    /// 条目所属来源（网络资源 / 网络影院的源 UUID）：点击结果卡时据此直接进对应源的详情。
    package var sourceID: String?
    /// 版式；旧数据没有这个字段时按领域回退到海报卡。
    package var kind: AIResultPreviewKind?
    /// 右上角角标：直播 / 电影 / 未看等。
    package var badge: String?
    /// 影片 / 剧集的元数据行。
    package var metaRows: [AIResultMetaRow]?
    /// 统计卡的占比条。
    package var stats: [AIResultStat]?
    /// 观看进度 0…1，用于影片与剧集卡底部的细进度条。
    package var progress: Double?

    package init(domain: AIResultDomain,
                 title: String,
                 subtitle: String = "",
                 imageURL: String? = nil,
                 photoID: UUID? = nil,
                 targetID: String? = nil,
                 sourceID: String? = nil,
                 kind: AIResultPreviewKind? = nil,
                 badge: String? = nil,
                 metaRows: [AIResultMetaRow]? = nil,
                 stats: [AIResultStat]? = nil,
                 progress: Double? = nil) {
        self.domain = domain
        self.title = title
        self.subtitle = subtitle
        self.imageURL = imageURL
        self.photoID = photoID
        self.targetID = targetID
        self.sourceID = sourceID
        self.kind = kind
        self.badge = badge
        self.metaRows = metaRows
        self.stats = stats
        self.progress = progress
    }
}
