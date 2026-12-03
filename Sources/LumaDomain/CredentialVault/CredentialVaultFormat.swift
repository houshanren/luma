import Foundation

/// 三端凭据保险库共用的那一条钥匙串条目、值格式与键名。
///
/// mac 与 iPhone / iPad 读写的是同一个 service / account，值都是
/// `JSONEncoder` 编码的 `[String: Data]`；键名也必须一致，换端才不用重新录一遍。
/// 各端只保留平台差异：`SecItem*` 调用、访问组、旧条目迁移历史。
package enum CredentialVaultFormat {
    package static let service = "com.baymax.luma.credentials"
    package static let account = "vault"

    // MARK: - 键名

    /// 网盘凭据统一挂在 `cloud.` 下（mac 的 `CloudSecretStore` 加的就是这个前缀）。
    package static let cloudPrefix = "cloud."
    package static let passwordKeyPrefix = "password."

    /// 一台网盘的密码键：`cloud.password.<账号 UUID>`。
    package static func cloudPassword(id: UUID) -> String {
        "cloud.password.\(id.uuidString)"
    }

    /// 刮削 / 影院凭据挂在 `cinema.` 下（mac 的 `CinemaKeychain` 加的就是这个前缀）。
    package static let cinemaPrefix = "cinema."

    /// 刮削凭据：mac 的 `CinemaKeychain` 与 iOS 的 `MobileScrapeConfig` 用同一把键。
    package static let scraperTMDBKey = cinemaPrefix + "scraper_tmdb_api_key"
    package static let scraperDoubanCookie = cinemaPrefix + "scraper_douban_cookie"

    /// 保险库内部元数据键统一以 `__` 开头，业务键不会与之冲突。
    package static let metaPrefix = "__meta."
    /// 「用户明确放弃迁移」的标记前缀。
    package static let blockedPrefix = "__blocked."

    // MARK: - 值格式

    package static func encode(_ storage: [String: Data]) -> Data? {
        try? JSONEncoder().encode(storage)
    }

    package static func decode(_ data: Data) -> [String: Data]? {
        try? JSONDecoder().decode([String: Data].self, from: data)
    }
}