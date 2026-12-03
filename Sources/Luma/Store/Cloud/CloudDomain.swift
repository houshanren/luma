import Foundation
import Observation
import LumaSourceKit

/// 网盘域模型：连接 / 凭据这一层的动作与校验。
///
/// 与 `LibraryStore` 分开的理由：这些动作只做「验证凭据 → 写回挂载表 → 跳转」，
/// 不参与图库索引与网格刷新。以前它们是 `LibraryStore` 的扩展散在四个文件里，
/// 每接入一个新网盘就要再开一个 `LibraryStore+Xxx.swift`——正是 B1 要停下来的方向。
///
/// 仍然持有 `store`：挂载表、目录缓存、提示条、导航都是图库实例上的状态。
/// 这一轮只把**动作**搬过来；被视图直接读、参与 Observation 追踪的派生属性
/// （`isWeChatLocalMount`、`weChatLocalSummary`）留在 Store，避免观察链被切断。
@MainActor
@Observable
final class CloudDomain {
    @ObservationIgnored unowned let store: LibraryStore

    init(store: LibraryStore) {
        self.store = store
    }

    // MARK: - 115 网盘（Cookie 直连）

    /// 用根目录列表验证 Cookie 是否可用，并顺带给出内容概况。
    /// 传入 `mountID` 时，验证过程中服务端轮换的 Cookie 会直接写回该挂载。
    func testPan115Cookie(_ cookie: String, mountID: UUID? = nil) async -> (ok: Bool, message: String) {
        let normalized = Pan115Drive.normalizedCookie(cookie)
        guard !normalized.isEmpty else { return (false, "请先粘贴浏览器 Cookie") }
        do {
            let entries = try await Pan115Drive.list(cookie: normalized,
                                                     folderID: Pan115Drive.rootID,
                                                     mountID: mountID)
            let folders = entries.filter { $0.isDirectory }.count
            let media = entries.filter { !$0.isDirectory && $0.isMedia }.count
            return (true, "连接成功：根目录 \(folders) 个文件夹、\(media) 个媒体文件")
        } catch let error as CloudOAuthError where error.requiresReauth {
            return (false, "Cookie 已失效：请重新登录 115.com 后复制新的 Cookie")
        } catch {
            return (false, "连接失败：\(error.localizedDescription)")
        }
    }

    /// 添加或更新 115 网盘连接。个人网盘通常只用一个账号，因此已存在时直接替换 Cookie。
    @discardableResult
    func registerPan115Mount(cookie: String,
                             name: String = "115 网盘",
                             scopes: [CloudScopeRoot]? = nil,
                             excludes: [CloudScopeRoot]? = nil) -> String? {
        let normalized = Pan115Drive.normalizedCookie(cookie)
        guard !normalized.isEmpty else { return "请先粘贴浏览器 Cookie" }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmedName.isEmpty ? "115 网盘" : trimmedName

        if let existing = store.cloudMounts.first(where: { $0.kind == .pan115 }) {
            store.updateCloudMountAccess(existing.id, scopes: scopes, excludes: excludes)
            CloudCredentials.setPassword(normalized, for: existing.id)
            store.cloudDirectoryCache = store.cloudDirectoryCache
                .filter { !$0.key.hasPrefix(existing.id.uuidString) }
            store.cloudVisibleCacheKey = nil
            store.landOnCloudMount(existing.id)
            store.showToast("已更新「\(existing.name)」的 Cookie")
            return nil
        }

        let mount = CloudMount(kind: .pan115, name: finalName, authMode: .cookie,
                               scopeRoots: scopes ?? [], excludedRoots: excludes ?? [])
        CloudCredentials.setPassword(normalized, for: mount.id)
        store.cloudMounts.append(mount)
        store.saveCloudMounts()
        store.showToast("已连接「\(finalName)」")
        store.navigate(to: .cloudMount(mount.id))
        return nil
    }

    // MARK: - 夸克网盘（Cookie 直连）

    /// 用根目录列表验证 Cookie 是否可用，并顺带给出内容概况。
    /// 传入 `mountID` 时，验证过程中服务端轮换的 Cookie 会直接写回该挂载。
    func testQuarkCookie(_ cookie: String, mountID: UUID? = nil) async -> (ok: Bool, message: String) {
        let normalized = QuarkDrive.normalizedCookie(cookie)
        guard !normalized.isEmpty else { return (false, "请先粘贴浏览器 Cookie") }
        do {
            let entries = try await QuarkDrive.list(cookie: normalized, folderID: "0", mountID: mountID)
            let folders = entries.filter { $0.isDirectory }.count
            let media = entries.filter { !$0.isDirectory && $0.isMedia }.count
            return (true, "连接成功：根目录 \(folders) 个文件夹、\(media) 个媒体文件")
        } catch let error as CloudOAuthError where error.requiresReauth {
            return (false, "Cookie 已失效：请重新登录 pan.quark.cn 后复制新的 Cookie")
        } catch {
            return (false, "连接失败：\(error.localizedDescription)")
        }
    }

    /// 添加或更新夸克网盘连接。个人网盘通常只用一个账号，因此已存在时直接替换 Cookie。
    @discardableResult
    func registerQuarkMount(cookie: String,
                            name: String = "夸克网盘",
                            scopes: [CloudScopeRoot]? = nil,
                            excludes: [CloudScopeRoot]? = nil) -> String? {
        let normalized = QuarkDrive.normalizedCookie(cookie)
        guard !normalized.isEmpty else { return "请先粘贴浏览器 Cookie" }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmedName.isEmpty ? "夸克网盘" : trimmedName

        if let existing = store.cloudMounts.first(where: { $0.kind == .quark }) {
            store.updateCloudMountAccess(existing.id, scopes: scopes, excludes: excludes)
            CloudCredentials.setPassword(normalized, for: existing.id)
            store.cloudDirectoryCache = store.cloudDirectoryCache
                .filter { !$0.key.hasPrefix(existing.id.uuidString) }
            store.cloudVisibleCacheKey = nil
            store.landOnCloudMount(existing.id)
            store.showToast("已更新「\(existing.name)」的 Cookie")
            return nil
        }

        let mount = CloudMount(kind: .quark, name: finalName, authMode: .cookie,
                               scopeRoots: scopes ?? [], excludedRoots: excludes ?? [])
        CloudCredentials.setPassword(normalized, for: mount.id)
        store.cloudMounts.append(mount)
        store.saveCloudMounts()
        store.showToast("已连接「\(finalName)」")
        store.navigate(to: .cloudMount(mount.id))
        return nil
    }

    // MARK: - 阿里云盘（Cookie / refresh_token 直连）

    /// 用根目录列表验证 Cookie / refresh_token 是否可用。
    func testAliyunCookie(_ input: String) async -> (ok: Bool, message: String) {
        do {
            let token = try await AliyunCookieAuth.token(from: input)
            let drives = try await AliyunOAuth.drives(accessToken: token.accessToken)
            guard !drives.isEmpty else { throw CloudOAuthError.api("未获取到网盘信息") }
            var folders = 0
            var media = 0
            for drive in drives {
                let entries = try await AliyunOAuth.list(driveID: drive.id,
                                                         parentID: "root",
                                                         accessToken: token.accessToken)
                folders += entries.filter { $0.isDirectory }.count
                media += entries.filter { !$0.isDirectory && $0.isMedia }.count
            }
            let names = drives.map(\.label).joined(separator: " / ")
            return (true, "连接成功：\(names)，根目录合计 \(folders) 个文件夹、\(media) 个媒体文件")
        } catch let error as CloudOAuthError where error.requiresReauth {
            return (false, "登录凭据已失效：请打开 https://alist.nn.ci/tool/aliyundrive/request 重新扫码，复制新的 refresh_token")
        } catch {
            return (false, "连接失败：\(error.localizedDescription)")
        }
    }

    /// 添加或更新阿里云盘的 Cookie 连接。
    func registerAliyunCookieMount(input: String,
                                   name: String = "阿里云盘",
                                   scopes: [CloudScopeRoot]? = nil,
                                   excludes: [CloudScopeRoot]? = nil) async -> String? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "请先粘贴 Cookie 或 refresh_token" }

        let token: CloudToken
        let info: (driveID: String, name: String?)
        do {
            token = try await AliyunCookieAuth.token(from: text)
            info = try await AliyunOAuth.driveInfo(accessToken: token.accessToken)
        } catch {
            return error.localizedDescription
        }

        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmedName.isEmpty ? "阿里云盘" : trimmedName

        if let existing = store.cloudMounts.first(where: { $0.kind == .aliyun && $0.authMode == .cookie }) {
            store.updateCloudMountAccess(existing.id, scopes: scopes, excludes: excludes)
            if let index = store.cloudMounts.firstIndex(where: { $0.id == existing.id }) {
                store.cloudMounts[index].remoteDriveID = info.driveID
                if !trimmedName.isEmpty { store.cloudMounts[index].name = finalName }
            }
            CloudCredentials.setPassword(text, for: existing.id)
            CloudOAuthStore.saveToken(token, mountID: existing.id)
            store.cloudDirectoryCache = store.cloudDirectoryCache
                .filter { !$0.key.hasPrefix(existing.id.uuidString) }
            store.cloudVisibleCacheKey = nil
            store.saveCloudMounts()
            store.landOnCloudMount(existing.id)
            store.showToast("已更新「\(store.cloudMounts.first(where: { $0.id == existing.id })?.name ?? finalName)」的登录凭据")
            return nil
        }

        let mount = CloudMount(kind: .aliyun,
                               name: finalName,
                               remoteDriveID: info.driveID,
                               authMode: .cookie,
                               scopeRoots: scopes ?? [],
                               excludedRoots: excludes ?? [])
        CloudCredentials.setPassword(text, for: mount.id)
        CloudOAuthStore.saveToken(token, mountID: mount.id)
        store.cloudMounts.append(mount)
        store.saveCloudMounts()
        store.showToast("已连接「\(finalName)」")
        store.navigate(to: .cloudMount(mount.id))
        return nil
    }

    // MARK: - 扫码登录（网页令牌）

    /// 扫码拿到的 refresh_token：换一次网页令牌并读根目录，验证凭据可用。
    /// 不写任何挂载，供向导在「确认」之前做校验。
    func validateAliyunWebCredential(refreshToken: String) async
        -> (ok: Bool, message: String, token: CloudToken?, driveID: String?) {
        let text = refreshToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            return (false, "没有拿到有效的登录凭据，请重新扫码", nil, nil)
        }
        do {
            var token = try await AliyunWebDrive.refresh(refreshToken: text)
            let drives = try await AliyunWebDrive.drives(accessToken: token.accessToken)
            guard let first = drives.first else {
                throw CloudOAuthError.api("未获取到网盘信息")
            }
            let entries = try await AliyunWebDrive.list(driveID: first.id,
                                                        parentID: "root",
                                                        accessToken: token.accessToken)
            let folders = entries.filter(\.isDirectory).count
            let media = entries.filter { !$0.isDirectory && $0.isMedia }.count
            token.driveID = first.id
            return (true,
                    "扫码成功：\(first.label)根目录 \(folders) 个文件夹、\(media) 个媒体文件",
                    token,
                    first.id)
        } catch let error as CloudOAuthError where error.requiresReauth {
            return (false, "登录凭据已失效，请重新扫码", nil, nil)
        } catch {
            return (false, "登录失败：\(error.localizedDescription)", nil, nil)
        }
    }

    /// 添加或更新扫码接入的阿里云盘：令牌与 refresh_token 都写回同一个挂载。
    @discardableResult
    func registerAliyunWebMount(token: CloudToken,
                                driveID: String?,
                                name: String = "阿里云盘",
                                scopes: [CloudScopeRoot]? = nil,
                                excludes: [CloudScopeRoot]? = nil) -> String? {
        var stored = token
        if let driveID, !driveID.isEmpty { stored.driveID = driveID }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmedName.isEmpty ? "阿里云盘" : trimmedName

        func applyCredential(to id: UUID) {
            if let refresh = stored.refreshToken, !refresh.isEmpty {
                CloudCredentials.setPassword(refresh, for: id)
            }
            CloudOAuthStore.saveToken(stored, mountID: id)
        }

        if let existing = store.cloudMounts.first(where: { $0.kind == .aliyun }) {
            store.updateCloudMountAccess(existing.id, scopes: scopes, excludes: excludes)
            if let index = store.cloudMounts.firstIndex(where: { $0.id == existing.id }) {
                store.cloudMounts[index].authMode = .webQR
                if let driveID, !driveID.isEmpty { store.cloudMounts[index].remoteDriveID = driveID }
                if !trimmedName.isEmpty { store.cloudMounts[index].name = finalName }
            }
            applyCredential(to: existing.id)
            store.cloudDirectoryCache = store.cloudDirectoryCache
                .filter { !$0.key.hasPrefix(existing.id.uuidString) }
            store.cloudVisibleCacheKey = nil
            store.saveCloudMounts()
            store.landOnCloudMount(existing.id)
            store.showToast("已通过扫码连接「\(existing.name)」")
            return nil
        }

        let mount = CloudMount(kind: .aliyun,
                               name: finalName,
                               remoteDriveID: driveID,
                               authMode: .webQR,
                               scopeRoots: scopes ?? [],
                               excludedRoots: excludes ?? [])
        applyCredential(to: mount.id)
        store.cloudMounts.append(mount)
        store.saveCloudMounts()
        store.showToast("已连接「\(finalName)」")
        store.navigate(to: .cloudMount(mount.id))
        return nil
    }

    /// 向导「接入范围」的目录读取：扫码凭据走网页接口，其余走开放平台。
    /// 只有一个盘时直接读取真实根目录；多个盘才显示盘列表作为虚拟根。
    func aliyunScopeFolders(cookie: String, containerID: String,
                            preferWeb: Bool) async throws -> [CloudEntry] {
        func webEntries() async throws -> [CloudEntry] {
            let token = try await AliyunWebDrive.refresh(refreshToken: cookie)
            let drives = try await AliyunWebDrive.drives(accessToken: token.accessToken)
            guard !drives.isEmpty else {
                throw CloudOAuthError.api("未获取到网盘信息")
            }
            if containerID.isEmpty {
                if drives.count == 1, let drive = drives.first {
                    return try await AliyunWebDrive.list(driveID: drive.id,
                                                         parentID: "root",
                                                         accessToken: token.accessToken)
                }
                return drives.map {
                    CloudEntry(path: "\($0.id)|root",
                               name: $0.label,
                               isDirectory: true,
                               size: 0,
                               modifiedAt: nil,
                               contentType: nil)
                }
            }
            guard let target = AliyunOAuth.splitPath(containerID, fallbackDrive: nil) else {
                throw CloudOAuthError.api("阿里云盘目录无效，请返回根目录重新进入")
            }
            return try await AliyunWebDrive.list(driveID: target.drive,
                                                 parentID: target.fileID,
                                                 accessToken: token.accessToken)
        }
        func platformEntries() async throws -> [CloudEntry] {
            try await CloudSetupBrowser.folders(flow: .aliyunCookie,
                                                cookie: cookie,
                                                containerID: containerID)
        }
        if preferWeb {
            do {
                let entries = try await webEntries()
                Diagnostics.record("阿里云盘范围读取通道=web container=\(containerID.isEmpty ? "root" : containerID) 条目=\(entries.count)")
                return entries
            } catch {
                Diagnostics.record("阿里云盘范围读取 web 失败，改用开放平台：\(error.localizedDescription)")
            }
            return try await platformEntries()
        }
        do {
            return try await platformEntries()
        } catch {
            let platformError = error
            Diagnostics.record("阿里云盘范围读取开放平台失败，改用 web：\(platformError.localizedDescription)")
            do {
                return try await webEntries()
            } catch {
                Diagnostics.record("阿里云盘范围读取 web 也失败：\(error.localizedDescription)")
                throw platformError
            }
        }
    }

    // MARK: - 微信本地目录

    /// 切换微信虚拟相簿（来源 / 按月）；`nil` 回到「全部内容」。
    func selectWeChatLocalFilter(_ filter: WeChatLocalFilter?) {
        guard let mountID = store.currentCloudMountID else { return }
        store.clearTransientBrowsingState()
        store.cloudModel.selectedFolderPath = nil
        store.cloudModel.overview = nil
        store.cloudModel.scope = .all
        store.cloudModel.localFilter = filter
        store.cloudVisibleCacheKey = nil
        store.cloudScopeCountsCacheKey = nil
        store.cloudModel.tasks.cancel(.cloudThumbnailPrefetch)
        store.presentCloudAlbumPhotos(mountID: mountID)
    }
}