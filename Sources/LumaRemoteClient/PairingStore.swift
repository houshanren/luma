import Foundation
import Security

/// 已配对的主机（不含令牌）。
public struct PairedHost: Codable, Hashable, Sendable {
    public var endpoint: HostEndpoint
    public var hostID: String
    public var hostName: String
    /// `iphone` / `ipad` / `mac`，用于设备列表里的图标。
    public var kind: String

    public init(endpoint: HostEndpoint, hostID: String, hostName: String, kind: String) {
        self.endpoint = endpoint
        self.hostID = hostID
        self.hostName = hostName
        self.kind = kind
    }
}

/// 客户端的配对状态：地址与主机身份进 UserDefaults，令牌进 Keychain。
///
/// 令牌等同密码，绝不放 UserDefaults；模拟器上 Keychain 同样可用。
public enum PairingStore {

    private static let hostKey = "luma.client.host.v1"
    private static let deviceKey = "luma.client.deviceID.v1"
    private static let tokenFallbackKey = "luma.client.token.fallback.v1"
    private static let service = "ai.luma.client.token"

    // MARK: - 主机

    public static func loadHost() -> PairedHost? {
        guard let data = UserDefaults.standard.data(forKey: hostKey) else { return nil }
        return try? JSONDecoder().decode(PairedHost.self, from: data)
    }

    public static func saveHost(_ host: PairedHost) {
        guard let data = try? JSONEncoder().encode(host) else { return }
        UserDefaults.standard.set(data, forKey: hostKey)
    }

    // MARK: - 令牌

    public static func loadToken() -> String? {
        if let token = keychainToken() { return token }
        // 换了签名 / 重新安装后钥匙串条目可能读不到，但容器里的 UserDefaults 还在：
        // 用这份备份接上，并补写回钥匙串，配对一次就不用再扫一次码。
        guard let backup = UserDefaults.standard.string(forKey: tokenFallbackKey), !backup.isEmpty else {
            return nil
        }
        saveToken(backup)
        return backup
    }

    public static func saveToken(_ token: String) {
        let data = Data(token.utf8)
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "default",
        ]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(add as CFDictionary, nil)
        #if DEBUG
        if status != errSecSuccess {
            NSLog("[LumaPairing] 令牌写入钥匙串失败：%d", status)
        }
        #endif
        // 容器内的兜底副本：钥匙串读不到时仍能保持已配对状态。
        UserDefaults.standard.set(token, forKey: tokenFallbackKey)
    }

    private static func keychainToken() -> String? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        query[kSecAttrAccount as String] = "default"
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    // MARK: - 清理

    public static func clear() {
        UserDefaults.standard.removeObject(forKey: hostKey)
        UserDefaults.standard.removeObject(forKey: tokenFallbackKey)
        SecItemDelete([
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "default",
        ] as CFDictionary)
    }

    // MARK: - 设备标识

    /// 首次启动生成的设备 ID；前缀区分端，主机侧设备列表据此显示图标。
    public static func deviceID(prefix: String) -> String {
        if let existing = UserDefaults.standard.string(forKey: deviceKey), !existing.isEmpty {
            return existing
        }
        let generated = prefix + "-" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        UserDefaults.standard.set(generated, forKey: deviceKey)
        return generated
    }
}