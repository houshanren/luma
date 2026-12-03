import Foundation

// MARK: - 技能码（/v1/skills）
//
// 这里是 /v1 契约的单一真源：Swift `Codable` 定义，Kotlin DTO 由
// `Tools/contract/gen_kotlin.py` 从带 `@wire` 标记的类型生成，不手写第二份。
//
// 契约类型必须 `public`：iOS / iPad 的 App target 在 Swift Package 之外，
// `package` 访问级别在那里不可见。
//
// 约定：
// - wire 类型只放存储属性，不放计算属性、方法、泛型与嵌套类型；
// - 时间一律用 `Int` 秒级时间戳，避免各端 `Date` 编码策略不一致；
// - 字段名即 JSON key，Kotlin 侧用 `@SerialName` 原样保留。

/// 技能码规则：5 位十进制数字，首位不为 0。码面只是索引，不承载明文源地址。
public enum SkillCodeRules {
    public static let digitCount = 5
    public static let minimumValue = 10000
    public static let maximumValue = 99999

    /// 去掉首尾空白后校验；合法返回规范化后的 5 位字符串，否则返回 nil。
    public static func normalize(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == digitCount,
              trimmed.allSatisfy({ $0.isASCII && $0.isNumber }),
              let first = trimmed.first,
              first != "0"
        else { return nil }
        return trimmed
    }

    public static func isValid(_ raw: String) -> Bool {
        normalize(raw) != nil
    }
}

/// 技能码能添加的三类源。
// @wire
public enum SkillSourceKind: String, Codable {
    case cinema
    case catalog
    case television
}

/// 兑换前展示给用户的源预览：只有名称、类型与地区，不含地址与账号。
// @wire
public struct SkillSourcePreview: Codable, Hashable, Identifiable {
    public var id: String
    public var kind: SkillSourceKind
    public var name: String
    public var region: String?
    public var detail: String?

    public init(id: String,
                kind: SkillSourceKind,
                name: String,
                region: String? = nil,
                detail: String? = nil) {
        self.id = id
        self.kind = kind
        self.name = name
        self.region = region
        self.detail = detail
    }
}

/// `POST /v1/skills/resolve` 请求。设备公钥用于解包内容密钥，换设备无法复用。
// @wire
public struct SkillCodeResolveRequest: Codable, Hashable {
    public var code: String
    public var deviceID: String
    public var devicePublicKey: String

    public init(code: String, deviceID: String, devicePublicKey: String) {
        self.code = code
        self.deviceID = deviceID
        self.devicePublicKey = devicePublicKey
    }
}

/// `POST /v1/skills/resolve` 响应：加密信封由客户端用设备私钥解包，服务端不下发明文。
// @wire
public struct SkillCodeResolveResponse: Codable, Hashable {
    public var codeID: String
    public var expiresAtEpoch: Int
    public var sealedPayload: String
    public var sources: [SkillSourcePreview]

    public init(codeID: String,
                expiresAtEpoch: Int,
                sealedPayload: String,
                sources: [SkillSourcePreview]) {
        self.codeID = codeID
        self.expiresAtEpoch = expiresAtEpoch
        self.sealedPayload = sealedPayload
        self.sources = sources
    }
}

/// 技能码解密后的单条源配置。
///
/// 服务端只保存与下发密文；客户端用设备私钥解出这个结构后提交给主机落库。
/// 三类源共用一种结构，由 `kind` 决定哪些可选字段有意义：
/// - `cinema` / `catalog`：`provider`、`baseURL`、`apiBase` 等，对应主机的 `CatalogSource`；
/// - `television`：`playlistURL`、`epgURL`、`inlinePlaylist`，对应主机的 `TVPlaylist`。
// @wire
public struct SkillSourceConfig: Codable, Hashable, Identifiable {
    public var id: String
    public var kind: SkillSourceKind
    public var name: String
    public var region: String?
    public var isEnabled: Bool
    /// 站点提供方：取值对齐 `CatalogProviderKind` 的 rawValue，主机据此选解析器。
    public var provider: String?
    public var baseURL: String?
    public var apiBase: String?
    public var addressPageURL: String?
    public var userAgent: String?
    public var referer: String?
    public var cookie: String?
    public var artworkKey: String?
    public var artworkIV: String?
    public var allowsInsecureTLS: Bool?
    public var playlistURL: String?
    public var epgURL: String?
    public var inlinePlaylist: String?

    public init(id: String,
                kind: SkillSourceKind,
                name: String,
                region: String? = nil,
                isEnabled: Bool = true,
                provider: String? = nil,
                baseURL: String? = nil,
                apiBase: String? = nil,
                addressPageURL: String? = nil,
                userAgent: String? = nil,
                referer: String? = nil,
                cookie: String? = nil,
                artworkKey: String? = nil,
                artworkIV: String? = nil,
                allowsInsecureTLS: Bool? = nil,
                playlistURL: String? = nil,
                epgURL: String? = nil,
                inlinePlaylist: String? = nil) {
        self.id = id
        self.kind = kind
        self.name = name
        self.region = region
        self.isEnabled = isEnabled
        self.provider = provider
        self.baseURL = baseURL
        self.apiBase = apiBase
        self.addressPageURL = addressPageURL
        self.userAgent = userAgent
        self.referer = referer
        self.cookie = cookie
        self.artworkKey = artworkKey
        self.artworkIV = artworkIV
        self.allowsInsecureTLS = allowsInsecureTLS
        self.playlistURL = playlistURL
        self.epgURL = epgURL
        self.inlinePlaylist = inlinePlaylist
    }
}

/// `POST /v1/skills/apply` 请求：客户端解密后把勾选的源提交给主机落库，幂等。
///
/// 主机持不到密文，也无法用客户端公钥解包，所以这里必须带解密后的完整配置，
/// 不能只传 id。
// @wire
public struct SkillCodeApplyRequest: Codable, Hashable {
    public var codeID: String
    public var deviceID: String
    public var sources: [SkillSourceConfig]

    public init(codeID: String, deviceID: String, sources: [SkillSourceConfig]) {
        self.codeID = codeID
        self.deviceID = deviceID
        self.sources = sources
    }
}

/// `POST /v1/skills/revoke` 请求：发码方撤销一个码。
// @wire
public struct SkillCodeRevokeRequest: Codable, Hashable {
    public var codeID: String

    public init(codeID: String) {
        self.codeID = codeID
    }
}

/// 本设备的一条使用记录：只记码与数量，不含源地址。
// @wire
public struct SkillCodeHistoryItem: Codable, Hashable {
    public var codeID: String
    public var code: String
    public var usedAtEpoch: Int
    public var sourceCount: Int

    public init(codeID: String, code: String, usedAtEpoch: Int, sourceCount: Int) {
        self.codeID = codeID
        self.code = code
        self.usedAtEpoch = usedAtEpoch
        self.sourceCount = sourceCount
    }
}

/// `GET /v1/skills/history` 响应。
// @wire
public struct SkillCodeHistoryResponse: Codable, Hashable {
    public var items: [SkillCodeHistoryItem]

    public init(items: [SkillCodeHistoryItem]) {
        self.items = items
    }
}

/// `POST /v1/skills/apply` 响应：按三类源分别计数，跳过项单独回报。
// @wire
public struct SkillCodeApplyResponse: Codable, Hashable {
    public var addedCinema: Int
    public var addedCatalog: Int
    public var addedTelevision: Int
    public var skipped: Int

    public init(addedCinema: Int,
                addedCatalog: Int,
                addedTelevision: Int,
                skipped: Int) {
        self.addedCinema = addedCinema
        self.addedCatalog = addedCatalog
        self.addedTelevision = addedTelevision
        self.skipped = skipped
    }
}

/// 技能码失败态。文案在各端本地化，wire 只传原因码。
// @wire
public enum SkillCodeFailureCode: String, Codable {
    case invalidFormat
    case expired
    case alreadyUsed
    case deviceMismatch
    case rateLimited
    case signatureInvalid
    case network
}

/// 失败响应体：`code` 供程序分支，`message` 只作兜底展示。
// @wire
public struct SkillCodeFailure: Codable, Hashable {
    public var code: SkillCodeFailureCode
    public var message: String

    public init(code: SkillCodeFailureCode, message: String) {
        self.code = code
        self.message = message
    }
}