#if os(iOS)
import Foundation
import LumaContentCore
import LumaDomain
import LumaSourceKit

/// 刮削配置：TMDB 密钥与豆瓣登录态只存钥匙串，随时回填到设置页。
/// 解析落库仍由共享层负责，这里只做「本机持有凭据」这一层。
///
/// 键名与 mac 的 `CinemaKeychain` 完全一致（`cinema.scraper_tmdb_api_key` /
/// `cinema.scraper_douban_cookie`），存的又是同一份保险库，所以 mac / iPhone / iPad
/// 任意一端填过，另一端点开设置就能直接回填。
package enum MobileScrapeConfig {
    private static let tmdbVaultKey = CredentialVaultFormat.scraperTMDBKey
    private static let doubanVaultKey = CredentialVaultFormat.scraperDoubanCookie

    private static let legacyService = "ai.luma.mobile.scrape"
    private static let tmdbMigrationMarker = "__meta.iosLegacy.scrape.tmdb"
    private static let doubanMigrationMarker = "__meta.iosLegacy.scrape.douban"

    package static var tmdbKey: String {
        #if DEBUG
        // 截图与冒烟用：SIMCTL_CHILD_LUMA_DEV_TMDB_KEY=xxx 直接注入，不写钥匙串。
        if let injected = ProcessInfo.processInfo.environment["LUMA_DEV_TMDB_KEY"],
           !injected.isEmpty {
            return injected
        }
        #endif
        migrateIfNeeded()
        return MobileKeychainVault.string(for: tmdbVaultKey) ?? ""
    }

    package static var doubanCookie: String {
        migrateIfNeeded()
        return MobileKeychainVault.string(for: doubanVaultKey) ?? ""
    }

    package static var isTMDBConfigured: Bool {
        !tmdbKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    package static var isDoubanConfigured: Bool {
        !doubanCookie.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    package static func save(tmdbKey: String, doubanCookie: String) {
        write(tmdbKey, for: tmdbVaultKey)
        write(doubanCookie, for: doubanVaultKey)
    }

    /// 主机在线时采纳主机配好的刮削凭据：本机已经填过的不覆盖，留空的才补上。
    package static func adoptHostConfig(_ config: HostScraperConfig) {
        if tmdbKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !config.tmdbAPIKey.isEmpty {
            write(config.tmdbAPIKey, for: tmdbVaultKey)
        }
        if doubanCookie.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !config.doubanCookie.isEmpty {
            write(config.doubanCookie, for: doubanVaultKey)
        }
    }

    /// 只用来验证 Key 是否可用：拉一次 TMDB 配置接口，不做任何写操作。
    package static func testTMDB(_ key: String) async -> Result<String, Error> {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .failure(SourceError.unavailable("先填 TMDB API Key（v3）"))
        }
        do {
            _ = try await TMDBAPI(apiKey: trimmed).request(path: "/configuration", items: [])
            return .success("TMDB 连接正常")
        } catch let error as TMDBError {
            if case .http(401, _) = error {
                return .failure(SourceError.unavailable("Key 无效或已停用"))
            }
            return .failure(error)
        } catch {
            return .failure(error)
        }
    }

    // MARK: - 钥匙串

    private static func migrateIfNeeded() {
        MobileKeychainVault.migrateLegacyItem(service: legacyService,
                                              account: "tmdb",
                                              to: tmdbVaultKey,
                                              marker: tmdbMigrationMarker)
        MobileKeychainVault.migrateLegacyItem(service: legacyService,
                                              account: "douban",
                                              to: doubanVaultKey,
                                              marker: doubanMigrationMarker)
    }

    private static func write(_ value: String, for key: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            MobileKeychainVault.remove(key)
        } else {
            MobileKeychainVault.set(Data(trimmed.utf8), for: key)
        }
    }
}
#endif