import Foundation

// MARK: - 错误

package enum CloudOAuthError: LocalizedError {
    case missingCredentials
    case unsupportedProvider
    case notAuthorized
    /// 钥匙串里的条目存在，但当前 App 无权读取（重新签名 / ACL 变化时会出现）。
    case keychainDenied(OSStatus)
    case invalidCallback
    case stateMismatch
    case cancelled
    case timeout
    case token(String)
    case api(String)

    package var errorDescription: String? {
        switch self {
        case .missingCredentials: return "请先填写该平台的 AppID / AppSecret"
        case .unsupportedProvider: return "该接入方式不支持此操作"
        case .notAuthorized: return "尚未授权或授权已失效，请重新登录"
        case .keychainDenied(let status):
            return "钥匙串里有授权，但当前 App 无权读取（错误码 \(status)）。"
                + "如果是 App 重新签名导致，请在系统弹窗里选择「始终允许」；否则点「重新登录」重新写入授权。"
        case .invalidCallback: return "授权回调无效，请重试"
        case .stateMismatch: return "授权校验失败（state 不一致），请重试"
        case .cancelled: return "已取消授权"
        case .timeout: return "等待授权超时，请重新发起"
        case .token(let message): return "获取令牌失败：\(message)"
        case .api(let message): return "接口请求失败：\(message)"
        }
    }

    /// 需要用户重新登录（或允许钥匙串访问）才能继续的错误。
    package var requiresReauth: Bool {
        switch self {
        case .notAuthorized, .keychainDenied:
            return true
        default:
            return false
        }
    }
}

// MARK: - 凭据与令牌

package struct CloudClientCredentials: Codable {
    package var clientID: String
    package var clientSecret: String
    /// 百度网盘专用：AppID 仅作为授权链接的 device_id，可留空。
    package var appID: String? = nil

    package init(clientID: String, clientSecret: String, appID: String? = nil) {
        self.clientID = clientID
        self.clientSecret = clientSecret
        self.appID = appID
    }
}

package struct CloudToken: Codable {
    package var accessToken: String
    package var refreshToken: String?
    package var expiresAt: Date
    package var accountName: String?
    package var driveID: String?

    package init(accessToken: String, refreshToken: String?, expiresAt: Date,
                 accountName: String? = nil, driveID: String? = nil) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.accountName = accountName
        self.driveID = driveID
    }
}