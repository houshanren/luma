#if os(iOS)
import Foundation
import LumaDomain
import Security

/// iPhone / iPad 侧的凭据保险库：与 mac 的 `LumaKeychainVault` **同一份存储格式**。
///
/// - 同一个钥匙串条目：service / account 来自 `CredentialVaultFormat`；
/// - 同一个值格式：`[String: Data]` 的 JSON，编解码也由 `CredentialVaultFormat` 提供；
/// - 同一套键名：网盘 `cloud.password.<账号 UUID>`、刮削 `cinema.scraper_tmdb_api_key`、
///   `cinema.scraper_douban_cookie`。三端读写同一把键，换端不用重新录入。
///
/// 跨 App 共享依赖「钥匙串共享」能力：两端都用同一个 Team 签名，并在 Info.plist 里
/// 写入相同的 `LumaKeychainGroup`（例如 `$(AppIdentifierPrefix)ai.luma.shared`）。
/// 没配置时退化为各自默认的访问组，格式仍然一致，只是条目互相不可见。
package enum MobileKeychainVault {
    static let service = CredentialVaultFormat.service
    static let account = CredentialVaultFormat.account

    private static let lock = NSLock()
    private static var cache: [String: Data]?

    /// 三端共享访问组：只在 Info.plist 显式配置时才带上，
    /// 否则模拟器与未开「钥匙串共享」的签名会直接返回 errSecMissingEntitlement。
    private static var accessGroup: String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "LumaKeychainGroup") as? String,
              !value.isEmpty else { return nil }
        // 允许写 $(AppIdentifierPrefix)xxx，没被替换时说明没有签名前缀，按默认组处理。
        guard !value.hasPrefix("$(") else { return nil }
        return value
    }

    // MARK: - 读写

    package static func data(for key: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return storageLocked()[key]
    }

    package static func string(for key: String) -> String? {
        guard let data = data(for: key) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    package static func has(_ key: String) -> Bool {
        data(for: key) != nil
    }

    @discardableResult
    package static func set(_ data: Data?, for key: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        var map = storageLocked()
        if let data {
            map[key] = data
        } else {
            guard map.removeValue(forKey: key) != nil else { return true }
        }
        return persistLocked(map)
    }

    @discardableResult
    package static func remove(_ key: String) -> Bool {
        set(nil, for: key)
    }

    // MARK: - 旧条目一次性迁移

    /// 旧版本每个字段一个钥匙串条目；这里按需读取一次，迁进保险库并留下标记。
    /// 迁移成功后旧条目保留不删（删除本身还可能触发一次授权）。
    package static func migrateLegacyItem(service: String,
                                  account: String,
                                  to key: String,
                                  marker: String) {
        lock.lock()
        defer { lock.unlock() }
        var map = storageLocked()
        if map[marker] != nil { return }
        if map[key] == nil, let legacy = readItem(service: service, account: account) {
            map[key] = legacy
        }
        map[marker] = Data()
        persistLocked(map)
    }

    // MARK: - 内部

    /// 调用方必须持有锁。
    private static func storageLocked() -> [String: Data] {
        if let cache { return cache }
        var map: [String: Data] = [:]
        if let data = readItem(service: service, account: account),
           let decoded = CredentialVaultFormat.decode(data) {
            map = decoded
        }
        cache = map
        return map
    }

    /// 调用方必须持有锁。
    @discardableResult
    private static func persistLocked(_ incoming: [String: Data]) -> Bool {
        cache = incoming
        guard let data = CredentialVaultFormat.encode(incoming) else { return false }
        return writeItem(data, service: service, account: account)
    }

    private static func baseQuery(service: String, account: String) -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        if let accessGroup { query[kSecAttrAccessGroup as String] = accessGroup }
        return query
    }

    private static func readItem(service: String, account: String) -> Data? {
        var query = baseQuery(service: service, account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return data
    }

    @discardableResult
    private static func writeItem(_ data: Data, service: String, account: String) -> Bool {
        let query = baseQuery(service: service, account: account)
        let attributes: [String: Any] = [kSecValueData as String: data,
                                         kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
        let updated = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updated == errSecSuccess { return true }
        if updated != errSecItemNotFound { return false }
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}
#endif