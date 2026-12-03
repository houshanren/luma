#if os(iOS)
import Foundation
import CryptoKit
import LumaDomain
import LumaRemoteClient

/// 技能码：发码方签发的 5 位一次性码，用来把「网络影院 / 网络资源 / 网络电视」源装到这台设备。
///
/// 它接入的是**资源服务**，不是主机：码面不含地址与账号，配置用本机设备公钥封装，
/// 只有本机能解开。连着主机时顺带同步给主机一份，主机离线也能在本机用。
package enum MobileSkillCodeError: LocalizedError {
    case invalidFormat
    case noService
    case unsealFailed
    case rejected(String)

    package var errorDescription: String? {
        switch self {
        case .invalidFormat: return "技能码是 5 位数字，首位不为 0。"
        case .noService: return "还没有可用的发码服务：先连接主机，或填一个发码服务地址。"
        case .unsealFailed: return "这份技能码解不开：可能是发给别的设备的，或已经换过设备。"
        case .rejected(let message): return message
        }
    }
}

@MainActor
package enum MobileSkillCode {
    /// 发码服务地址：已连主机时用主机；也允许单独填一个（例如运营方的发码站点）。
    package static let serviceAddressKey = "luma.skillcode.service"
    private static let keyService = "ai.luma.client.skillcode"
    private static let keyAccount = "device-key"

    // MARK: - 设备密钥

    /// 设备公钥（x963 base64）：首次调用时生成密钥对，私钥只留在本机钥匙串。
    package static func devicePublicKey() -> String {
        devicePrivateKey().publicKey.x963Representation.base64EncodedString()
    }

    package static func devicePrivateKey() -> P256.KeyAgreement.PrivateKey {
        if let data = loadKeyData(), let key = try? P256.KeyAgreement.PrivateKey(rawRepresentation: data) {
            return key
        }
        let key = P256.KeyAgreement.PrivateKey()
        saveKeyData(key.rawRepresentation)
        return key
    }

    private static func loadKeyData() -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keyService,
            kSecAttrAccount as String: keyAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
    }

    private static func saveKeyData(_ data: Data) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keyService,
            kSecAttrAccount as String: keyAccount,
        ]
        SecItemDelete(query as CFDictionary)
        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(attributes as CFDictionary, nil)
    }

    // MARK: - 解析 / 应用

    package struct Resolved {
        package var response: SkillCodeResolveResponse
        package var configs: [SkillSourceConfig]

        package init(response: SkillCodeResolveResponse, configs: [SkillSourceConfig]) {
            self.response = response
            self.configs = configs
        }
    }

    /// 解析技能码：先走已配对的主机，其次走手填的发码服务地址。
    package static func resolve(code: String,
                                client: HostClient?,
                                serviceAddress: String) async throws -> Resolved {
        let normalized = SkillCodeRules.normalize(code)
        guard let normalized, SkillCodeRules.isValid(normalized) else {
            throw MobileSkillCodeError.invalidFormat
        }

        let body = SkillCodeResolveRequest(code: normalized,
                                           deviceID: client?.deviceID ?? MobileSkillCode.deviceID(),
                                           devicePublicKey: devicePublicKey())

        let endpoint: HostEndpoint?
        let token: String?
        if let client {
            endpoint = client.endpoint
            token = client.token
        } else if !serviceAddress.isEmpty, let parsed = HostEndpoint.parse(serviceAddress) {
            endpoint = parsed
            token = nil
        } else {
            throw MobileSkillCodeError.noService
        }
        guard let endpoint else { throw MobileSkillCodeError.noService }

        let data = try await post(endpoint: endpoint,
                                  path: "/v1/skills/resolve",
                                  body: body,
                                  token: token)
        guard let response = try? JSONDecoder().decode(SkillCodeResolveResponse.self, from: data) else {
            throw MobileSkillCodeError.rejected("发码服务的响应看不懂。")
        }
        guard let configs = try? SkillCodeEnvelope.unseal(response.sealedPayload,
                                                          devicePrivateKey: devicePrivateKey()),
              !configs.isEmpty else {
            throw MobileSkillCodeError.unsealFailed
        }
        return Resolved(response: response, configs: configs)
    }

    /// 连着主机时顺手同步给主机，让 mac 上也出现同一份源；失败不影响本机安装。
    package static func applyToHost(codeID: String, configs: [SkillSourceConfig], client: HostClient?) async {
        guard let client else { return }
        let body = SkillCodeApplyRequest(codeID: codeID,
                                         deviceID: client.deviceID,
                                         sources: configs)
        _ = try? await post(endpoint: client.endpoint,
                            path: "/v1/skills/apply",
                            body: body,
                            token: client.token)
    }

    package static func deviceID() -> String {
        let key = "luma.client.deviceID.v1"
        if let existing = UserDefaults.standard.string(forKey: key), !existing.isEmpty { return existing }
        let generated = "iphone-" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        UserDefaults.standard.set(generated, forKey: key)
        return generated
    }

    // MARK: - 兑换历史

    /// 一次兑换的记录：码、装进去的源、时间与发码服务都留下来。
    package struct HistoryEntry: Identifiable, Hashable, Codable {
        package var id = UUID()
        package var code: String
        package var sourceNames: [String]
        package var installedCount: Int
        package var redeemedAt: Date
        package var serviceName: String?

        package init(id: UUID = UUID(), code: String, sourceNames: [String],
                     installedCount: Int, redeemedAt: Date, serviceName: String?) {
            self.id = id
            self.code = code
            self.sourceNames = sourceNames
            self.installedCount = installedCount
            self.redeemedAt = redeemedAt
            self.serviceName = serviceName
        }
    }

    private static let historyKey = "luma.skillcode.history.v1"

    package static func history() -> [HistoryEntry] {
        guard let data = UserDefaults.standard.data(forKey: historyKey),
              let entries = try? JSONDecoder().decode([HistoryEntry].self, from: data) else { return [] }
        return entries
    }

    package static func record(_ entry: HistoryEntry) {
        var entries = history()
        entries.insert(entry, at: 0)
        if entries.count > 30 { entries.removeLast(entries.count - 30) }
        guard let data = try? JSONEncoder().encode(entries) else { return }
        UserDefaults.standard.set(data, forKey: historyKey)
    }

    // MARK: - 网络

    private static func post<T: Encodable>(endpoint: HostEndpoint,
                                           path: String,
                                           body: T,
                                           token: String?) async throws -> Data {
        guard let url = URL(string: path, relativeTo: endpoint.baseURL) else {
            throw MobileSkillCodeError.noService
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONEncoder().encode(body)
        request.timeoutInterval = 15

        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = false
        let session = URLSession(configuration: configuration)
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw MobileSkillCodeError.rejected("发码服务没有返回结果。")
            }
            guard (200..<300).contains(http.statusCode) else {
                let text = String(data: data, encoding: .utf8) ?? ""
                throw MobileSkillCodeError.rejected(describe(status: http.statusCode, body: text))
            }
            return data
        } catch let error as MobileSkillCodeError {
            throw error
        } catch {
            throw MobileSkillCodeError.rejected("连不上发码服务：\(error.localizedDescription)")
        }
    }

    private static func describe(status: Int, body: String) -> String {
        if body.contains("expired") { return "技能码已过期，让发码方重新发一个。" }
        if body.contains("alreadyUsed") { return "技能码已经用过了，一次性码不能重复兑换。" }
        if body.contains("deviceMismatch") { return "这个码是发给别的设备的。" }
        if body.contains("rateLimited") { return "试错次数太多，稍后再试。" }
        if status == 401 { return "发码服务要求先连接主机。" }
        return "发码服务返回 \(status)。"
    }
}
#endif