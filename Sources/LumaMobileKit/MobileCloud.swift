#if os(iOS)
import Foundation
import Observation
import Security
import UIKit
import LumaDomain
import LumaSourceKit

/// 本机保存的网盘账号。密码只进钥匙串，配置文件里不落明文。
package struct MobileCloudAccount: Identifiable, Codable, Hashable {
    package var id: UUID = UUID()
    package var name: String
    package var baseURL: String
    package var username: String
    package var allowsInsecureTLS = false
    /// 目前只接 WebDAV；云盘（阿里 / 夸克 / 115 / 百度）后续接在同一张表里。
    package var kind = "webdav"

    package var kindTitle: String { kind == "webdav" ? "WebDAV" : kind }

    /// 同一条挂载的身份：主机和手机各自生成 UUID 时，靠「种类 + 地址 + 用户名」认出是同一条，
    /// 不会因为两端 id 不同而把同一台 NAS 列两遍。
    package var identityKey: String {
        let base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if base.isEmpty {
            return "\(kind)|\(name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
        }
        return "\(kind)|\(base)|\(user)"
    }

    package init(id: UUID = UUID(), name: String, baseURL: String, username: String,
                 allowsInsecureTLS: Bool = false, kind: String = "webdav") {
        self.id = id
        self.name = name
        self.baseURL = baseURL
        self.username = username
        self.allowsInsecureTLS = allowsInsecureTLS
        self.kind = kind
    }
}

/// 网盘密码：与 mac 共用同一个凭据保险库和同一套键名（`cloud.password.<账号 UUID>`），
/// 另外按「地址 + 用户名」再存一份登录键，这样即使两端本地生成的账号 UUID 不同，
/// 同一台 NAS 的密码也能直接复用。
package enum MobileCloudKeychain {
    private static let legacyService = "ai.luma.mobile.cloud"
    private static let migrationPrefix = "__meta.iosLegacy.cloud."

    private static func uuidKey(_ id: UUID) -> String {
        CredentialVaultFormat.cloudPassword(id: id)
    }

    private static func loginKey(baseURL: String, username: String) -> String {
        let normalized = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            + "|" + username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return CredentialVaultFormat.cloudPrefix + "login." + MobileCache.hash(normalized)
    }

    package static func save(_ value: String, for id: UUID, baseURL: String = "", username: String = "") {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            delete(for: id, baseURL: baseURL, username: username)
            return
        }
        let data = Data(trimmed.utf8)
        MobileKeychainVault.set(data, for: uuidKey(id))
        if !baseURL.isEmpty || !username.isEmpty {
            MobileKeychainVault.set(data, for: loginKey(baseURL: baseURL, username: username))
        }
    }

    package static func load(for id: UUID, baseURL: String = "", username: String = "") -> String? {
        if let value = MobileKeychainVault.string(for: uuidKey(id)) { return value }
        if !baseURL.isEmpty || !username.isEmpty {
            let key = loginKey(baseURL: baseURL, username: username)
            if let value = MobileKeychainVault.string(for: key) { return value }
        }
        return legacyValue(for: id)
    }

    package static func delete(for id: UUID, baseURL: String = "", username: String = "") {
        MobileKeychainVault.remove(uuidKey(id))
        if !baseURL.isEmpty || !username.isEmpty {
            MobileKeychainVault.remove(loginKey(baseURL: baseURL, username: username))
        }
    }

    /// 旧版本每台网盘一个钥匙串条目：第一次读到就搬进保险库，旧条目保留不删。
    private static func legacyValue(for id: UUID) -> String? {
        MobileKeychainVault.migrateLegacyItem(service: legacyService,
                                              account: id.uuidString,
                                              to: uuidKey(id),
                                              marker: migrationPrefix + id.uuidString)
        return MobileKeychainVault.string(for: uuidKey(id))
    }
}

/// 网盘账号清单：本端持有，不经过主机。
@MainActor
@Observable
package final class MobileCloudStore {
    package static let shared = MobileCloudStore()

    package private(set) var accounts: [MobileCloudAccount] = []
    package private(set) var lastError: String?

    private let defaultsKey = "luma.mobile.cloud.accounts.v1"

    init() {
        load()
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let list = try? JSONDecoder().decode([MobileCloudAccount].self, from: data) else {
            accounts = []
            return
        }
        // 以前主机下发的挂载是按 id 增量补进来的：主机那边换过一次 id，本机就多一份同样的网盘。
        // 读盘时按身份收一次口，历史里已经堆出来的重复也不再显示。
        let unique = Self.deduped(list)
        accounts = unique
        if unique.count != list.count { persist() }
    }

    /// 同一个身份只留第一条（先来的那条带着已有的登录态）。
    private static func deduped(_ list: [MobileCloudAccount]) -> [MobileCloudAccount] {
        var seen = Set<String>()
        return list.filter { seen.insert($0.identityKey).inserted }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(accounts) else { return }
        UserDefaults.standard.set(data, forKey: defaultsKey)
    }

    package func add(_ account: MobileCloudAccount, password: String) {
        accounts.append(account)
        MobileCloudKeychain.save(password, for: account.id,
                                 baseURL: account.baseURL, username: account.username)
        persist()
    }

    /// 主机在线时同步网盘挂载：按主机挂载 id 增量补齐，密码落进同一套保险库，
    /// 已经存在的账号保持本机设置不变。主机离线不影响这些账号。
    package func applyHostMounts(_ mounts: [HostCloudSource]) {
        var changed = false
        for mount in mounts
        where !accounts.contains(where: { $0.id == mount.id || $0.identityKey == mountIdentityKey(mount) }) {
            let account = MobileCloudAccount(id: mount.id,
                                             name: mount.name,
                                             baseURL: mount.baseURL,
                                             username: mount.username,
                                             allowsInsecureTLS: mount.trustSelfSigned,
                                             kind: mount.kind)
            accounts.append(account)
            if !mount.password.isEmpty {
                MobileCloudKeychain.save(mount.password, for: account.id,
                                         baseURL: account.baseURL, username: account.username)
            }
            changed = true
        }
        if changed { persist() }
    }

    /// 主机挂载的身份口径：与本机账号同一套，主机重新生成 id 也不会认成新挂载。
    private func mountIdentityKey(_ mount: HostCloudSource) -> String {
        MobileCloudAccount(id: mount.id, name: mount.name, baseURL: mount.baseURL,
                           username: mount.username, allowsInsecureTLS: mount.trustSelfSigned,
                           kind: mount.kind).identityKey
    }

    package func remove(_ account: MobileCloudAccount) {
        accounts.removeAll { $0.id == account.id }
        MobileCloudKeychain.delete(for: account.id,
                                   baseURL: account.baseURL, username: account.username)
        persist()
    }

    package func client(for account: MobileCloudAccount) -> WebDAVClient? {
        guard account.kind == "webdav" else { return nil }
        return WebDAVClient(baseURLString: account.baseURL,
                            username: account.username,
                            password: MobileCloudKeychain.load(for: account.id,
                                                               baseURL: account.baseURL,
                                                               username: account.username) ?? "",
                            allowsSelfSignedCertificate: account.allowsInsecureTLS)
    }

    /// 图片按「账号 + 路径」缓存：内存 + 磁盘，翻页与重开 App 都不用重新下载。
    package private(set) var imageCache: [String: UIImage] = [:]

    package func cachedImage(account: MobileCloudAccount, path: String) async -> UIImage? {
        let memoryKey = "\(account.id.uuidString)|\(path)"
        if let hit = imageCache[memoryKey] { return hit }
        let diskKey = "cloud|\(account.id.uuidString)|\(path)"
        guard let data = await MobileCache.read(.cloudImages, key: diskKey),
              let image = UIImage(data: data) else { return nil }
        storeImage(image, account: account, path: path)
        return image
    }

    package func storeImage(_ image: UIImage, account: MobileCloudAccount, path: String) {
        if imageCache.count > 120 { imageCache.removeAll() }
        imageCache["\(account.id.uuidString)|\(path)"] = image
    }

    /// 从网络拿到的原图：内存留一份，磁盘也留一份。
    package func storeImageData(_ data: Data, account: MobileCloudAccount, path: String) {
        guard let image = UIImage(data: data) else { return }
        storeImage(image, account: account, path: path)
        MobileCache.writeSoon(.cloudImages,
                              key: "cloud|\(account.id.uuidString)|\(path)",
                              data: data)
    }
}

/// 网盘文件类型判定：视频走播放器，图片走看图，其余给「不支持」。
package enum MobileCloudFileKind {
    case folder
    case video
    case image
    case other

    package static func of(_ entry: CloudEntry) -> MobileCloudFileKind {
        if entry.isDirectory { return .folder }
        if entry.isVideo { return .video }
        let ext = (entry.name as NSString).pathExtension.lowercased()
        let images: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "webp", "gif", "avif", "bmp", "tiff"]
        return images.contains(ext) ? .image : .other
    }
}
#endif
