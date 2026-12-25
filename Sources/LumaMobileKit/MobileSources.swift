#if os(iOS)
import Foundation
import Observation
import LumaContentCore
import LumaDomain

/// 读文件失败统一抛 `SourceError`（`LumaContentCore`）：mac 的源接入用的是同一套错误模型，
/// 两端对「文件坏了 / 版本太新 / 没内容 / 读不到」给出同一句话。

/// 本地持久化的三组配置：和 macOS 一份源文件一一对应。
private struct MobileSourceArchive: Codable {
    var catalogSources: [CatalogSource] = []
    var cinemaSources: [CatalogSource] = []
    var television: [TVPlaylist] = []
}

/// iOS 端的源清单：自己持有、自己持久化，不依赖主机。
/// `luma.sources` 文件可直接从文件 App、AirDrop 或「我的 iPhone › 拾光」导入。
///
/// 分享文件的格式（范围枚举 / 文件外壳 / 编解码）在 `LumaDomain/SourceTransfer`，
/// 与 mac 共用同一份定义，这里只做「读到哪、写到哪、怎么提示」。
@MainActor
@Observable
package final class MobileSourceStore {
    package static let shared = MobileSourceStore()

    package private(set) var localCatalogSources: [CatalogSource] = []
    package private(set) var localCinemaSources: [CatalogSource] = []
    package private(set) var localTelevision: [TVPlaylist] = []
    /// 主机上配好的源：连着主机时排在本机源前面（主机为主、本机为辅），离线自动回落本机。
    package private(set) var hostSnapshot: HostSourcesResponse?
    /// 最近一次导入 / 删除的一行结果，界面直接做 toast。
    package private(set) var lastMessage: String?
    /// 自动续期回来的 Cookie：主机下发的源改不到主机那份，先在本机内存里覆盖，
    /// 下次请求就带上新的登录态（本机源则直接写回并落盘）。
    private var refreshedCookies: [UUID: (cookie: String, expiresAt: Date?)] = [:]

    /// 展示用的源清单：主机在前，本机同名源让位给主机。
    package var catalogSources: [CatalogSource] { merge(local: localCatalogSources,
                                                host: hostSnapshot?.catalog ?? [],
                                                scope: .catalogResource) }
    package var cinemaSources: [CatalogSource] { merge(local: localCinemaSources,
                                               host: hostSnapshot?.cinema ?? [],
                                               scope: .networkCinema) }
    package var television: [TVPlaylist] {
        // 主机下发的源只带地址：分享包那种「文本内嵌在本机」的源，主机上往往只有
        // `inline://…` 这样的占位地址。直接让主机那份盖住本机那份，手机会拿到一个
        // 没有播放列表文本的源，拉取时报 unsupported URL。同址时把本机的内嵌文本补回来。
        let allHost = hostSnapshot?.television ?? []
        let host = allHost.filter { !isHiddenHost($0.id, .television) }
        var merged: [TVPlaylist] = []
        for var item in host {
            if item.inlinePlaylist?.isEmpty ?? true,
               let local = localTelevision.first(where: {
                   !$0.urlString.isEmpty && $0.urlString == item.urlString
               }),
               let inline = local.inlinePlaylist, !inline.isEmpty {
                item.inlinePlaylist = inline
            }
            merged.append(item)
        }
        let hostURLs = Set(host.map(\.urlString).filter { !$0.isEmpty })
        return merged + localTelevision.filter { $0.urlString.isEmpty || !hostURLs.contains($0.urlString) }
    }

    package var hasHostSources: Bool { hostSnapshot?.isEmpty == false }

    package func isHostSource(_ id: UUID) -> Bool {
        guard let hostSnapshot else { return false }
        return hostSnapshot.cinema.contains { $0.id == id }
            || hostSnapshot.catalog.contains { $0.id == id }
            || hostSnapshot.television.contains { $0.id == id }
    }

    /// 按范围判断这条源是否来自主机快照：删除时要决定是删本机文件还是调主机接口。
    private func hostContains(_ id: UUID, _ scope: SourceTransferScope) -> Bool {
        guard let snapshot = hostSnapshot else { return false }
        switch scope {
        case .catalogResource: return snapshot.catalog.contains { $0.id == id }
        case .networkCinema: return snapshot.cinema.contains { $0.id == id }
        case .television: return snapshot.television.contains { $0.id == id }
        }
    }

    private func hostKind(_ scope: SourceTransferScope) -> HostSourceKind {
        switch scope {
        case .catalogResource: return .catalog
        case .networkCinema: return .cinema
        case .television: return .television
        }
    }

    /// toast 里的名字：本机副本优先，其次主机快照（要在移除数组之前取）。
    private func displayName(_ id: UUID, _ scope: SourceTransferScope) -> String? {
        switch scope {
        case .catalogResource:
            return localCatalogSources.first { $0.id == id }?.name
                ?? hostSnapshot?.catalog.first { $0.id == id }?.name
        case .networkCinema:
            return localCinemaSources.first { $0.id == id }?.name
                ?? hostSnapshot?.cinema.first { $0.id == id }?.name
        case .television:
            return localTelevision.first { $0.id == id }?.name
                ?? hostSnapshot?.television.first { $0.id == id }?.name
        }
    }

    /// 主机在线时同步一份源清单；离线（或未配对）传 nil，界面立刻只剩本机源。
    package func applyHostSnapshot(_ snapshot: HostSourcesResponse?) {
        hostSnapshot = snapshot
    }

    private func merge(local: [CatalogSource], host: [CatalogSource],
                       scope: SourceTransferScope) -> [CatalogSource] {
        let visibleHost = host.filter { !isHiddenHost($0.id, scope) }
        let hostKeys = Set(visibleHost.map { "\($0.host)|\($0.name)" })
        let merged = visibleHost + local.filter { !hostKeys.contains("\($0.host)|\($0.name)") }
        guard !refreshedCookies.isEmpty else { return merged }
        return merged.map { source in
            guard let fresh = refreshedCookies[source.id] else { return source }
            var copy = source
            copy.cookie = fresh.cookie
            copy.cookieExpiresAt = fresh.expiresAt
            return copy
        }
    }

    private func hiddenKey(_ id: UUID, _ scope: SourceTransferScope) -> String {
        "\(scope.rawValue):\(id.uuidString)"
    }

    private func isHiddenHost(_ id: UUID, _ scope: SourceTransferScope) -> Bool {
        hiddenHostKeys.contains(hiddenKey(id, scope))
    }

    private func hideHostSource(_ id: UUID, _ scope: SourceTransferScope) {
        hiddenHostKeys.insert(hiddenKey(id, scope))
        UserDefaults.standard.set(Array(hiddenHostKeys).sorted(), forKey: Self.hiddenHostKey)
    }

    private var loaded = false

    /// 「主机上还在、但本机不想再看到」的源：主机离线或版本太旧时删不掉主机那份，
    /// 先在本机记一条墓碑，重连 / 重启后也不会又冒出来。格式「scope:uuid」。
    private static let hiddenHostKey = "luma.mobile.hiddenHostSources.v1"
    private var hiddenHostKeys: Set<String> = []

    private var archiveURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("LumaMobile", isDirectory: true)
            .appendingPathComponent("sources.json")
    }

    private var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    init() {
        hiddenHostKeys = Set(UserDefaults.standard.stringArray(forKey: Self.hiddenHostKey) ?? [])
        reload()
    }

    // MARK: - 读取 / 写入

    package func reload() {
        defer { loaded = true }
        guard let data = try? Data(contentsOf: archiveURL) else {
            localCatalogSources = []
            localCinemaSources = []
            localTelevision = []
            return
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let archive = try? decoder.decode(MobileSourceArchive.self, from: data) else { return }
        localCatalogSources = archive.catalogSources
        localCinemaSources = archive.cinemaSources
        localTelevision = archive.television
    }

    /// 首次启动扫描「文稿」目录里的 json：用户把配置 AirDrop 到「文件」后放进拾光文件夹即可。
    package func importDocumentsIfNeeded() {
        if !loaded { reload() }
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: documentsURL,
                                                      includingPropertiesForKeys: nil) else { return }
        let candidates = files.filter { $0.pathExtension.lowercased() == "json" }
        guard !candidates.isEmpty else { return }
        var messages: [String] = []
        for file in candidates {
            do {
                let data = try Data(contentsOf: file)
                messages.append(try importData(data))
                try? fm.removeItem(at: file)
            } catch {
                messages.append("\(file.lastPathComponent)：\(error.localizedDescription)")
            }
        }
        if !messages.isEmpty { lastMessage = messages.joined(separator: " · ") }
    }

    // MARK: - 导入

    @discardableResult
    package func importFile(at url: URL) throws -> String {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw SourceError.unavailable("读不到文件：\(error.localizedDescription)")
        }
        return try importData(data)
    }

    @discardableResult
    package func importData(_ data: Data) throws -> String {
        let header = try decodedHeader(data)

        var added = 0
        var updated = 0
        var skipped = 0

        switch header.scope {
        case .catalogResource:
            let items = try decodeItems(CatalogSource.self, data: data)
            let result = CatalogSourceMerge.apply(items, to: localCatalogSources)
            localCatalogSources = result.list
            added = result.added
            updated = result.updated
            skipped = result.list.count - items.count
        case .networkCinema:
            let items = try decodeItems(CatalogSource.self, data: data)
            let result = CatalogSourceMerge.apply(items, to: localCinemaSources)
            localCinemaSources = result.list
            added = result.added
            updated = result.updated
            skipped = result.list.count - items.count
        case .television:
            let items = try decodeItems(TVPlaylist.self, data: data)
            let known = Set(localTelevision.map(\.id))
            let fresh = items.filter { !known.contains($0.id) }
            skipped = items.count - fresh.count
            localTelevision.append(contentsOf: fresh)
            added = fresh.count
        }

        guard added > 0 || updated > 0 || skipped > 0 else { throw SourceError.parse("文件里没有可导入的配置。") }
        persist()

        // 导入以文件为准：同一个站覆盖本机旧配置，未出现的本机源原样保留。
        var parts: [String] = []
        if updated > 0 { parts.append("更新 \(updated) 个") }
        if added > 0 { parts.append("新增 \(added) 个") }
        if skipped > 0 { parts.append("保留 \(skipped) 个本机独有") }
        let summary = parts.isEmpty ? "没有变化" : parts.joined(separator: "，")
        lastMessage = "\(header.scope.title) · \(summary)"
        return lastMessage ?? summary
    }

    /// 只读外壳：格式标记与版本号都由共享层判定，两端对同一份文件给出同样的结论。
    private func decodedHeader(_ data: Data) throws -> SourceTransferHeader {
        guard let header = SourceTransferJSON.header(of: data),
              header.format == SourceTransferJSON.format else {
            throw SourceError.parse("文件格式不正确，或者不是拾光导出的配置。")
        }
        guard header.version <= SourceTransferJSON.supportedVersion else {
            throw SourceError.unsupported("配置版本过新，请更新拾光后再导入。")
        }
        return header
    }

    private func decodeItems<T: Codable>(_ type: T.Type, data: Data) throws -> [T] {
        guard let items = SourceTransferJSON.items(T.self, from: data) else {
            throw SourceError.parse("文件格式不正确，或者不是拾光导出的配置。")
        }
        return items
    }

    private func persist() {
        let archive = MobileSourceArchive(catalogSources: localCatalogSources,
                                          cinemaSources: localCinemaSources,
                                          television: localTelevision)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(archive) else { return }
        let url = archiveURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    // MARK: - 技能码装源

    /// 技能码解出来的源装进本机：返回 true 表示新增，false 表示已存在。
    /// 去重口径与 mac 一致：网页源按「站点 host + 名称」，电视源按播放列表地址。
    @discardableResult
    package func installSkillSource(_ config: SkillSourceConfig) throws -> Bool {
        switch config.kind {
        case .cinema, .catalog:
            let baseURL = (config.baseURL ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !baseURL.isEmpty else { throw SourceError.parse("文件里没有可导入的配置。") }
            let host = (URLComponents(string: baseURL)?.host ?? baseURL).lowercased()
            let isCinema = config.kind == .cinema
            let list = isCinema ? localCinemaSources : localCatalogSources
            guard !list.contains(where: { $0.host == host && $0.name == config.name }) else { return false }

            let source = CatalogSource(name: config.name,
                                       kind: CatalogProviderKind(rawValue: config.provider ?? "") ?? .maccms,
                                       baseURL: baseURL,
                                       apiBase: config.apiBase,
                                       addressPageURL: config.addressPageURL,
                                       userAgent: config.userAgent ?? "",
                                       referer: config.referer ?? "",
                                       cookie: config.cookie,
                                       artworkKey: config.artworkKey,
                                       artworkIV: config.artworkIV,
                                       allowsInsecureTLS: config.allowsInsecureTLS,
                                       categories: [],
                                       isEnabled: true)
            if isCinema {
                localCinemaSources.append(source)
            } else {
                localCatalogSources.append(source)
            }
            persist()
            return true
        case .television:
            let urlString = (config.playlistURL ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let inline = (config.inlinePlaylist ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !urlString.isEmpty || !inline.isEmpty else { throw SourceError.parse("文件里没有可导入的配置。") }
            if !urlString.isEmpty, localTelevision.contains(where: { $0.urlString == urlString }) { return false }

            var playlist = TVPlaylist(id: UUID(),
                                      name: config.name,
                                      urlString: urlString,
                                      region: TVRegion(rawValue: config.region ?? "") ?? .mainland,
                                      isEnabled: true,
                                      epgURLString: config.epgURL)
            if !inline.isEmpty { playlist.inlinePlaylist = inline }
            localTelevision.append(playlist)
            persist()
            return true
        }
    }

    // MARK: - 修改

    /// 按 id 找一条源（含主机下发的）：自动续期后视图手里可能还拿着旧副本，用它换新的。
    package func source(id: UUID) -> CatalogSource? {
        catalogSources.first { $0.id == id } ?? cinemaSources.first { $0.id == id }
    }

    /// 自动续期拿到的 Cookie：本机源写回并落盘；主机下发的源只在本机覆盖。
    package func applyRefreshedCookie(sourceID: UUID, cookie: String, expiresAt: Date?) {
        func update(_ list: inout [CatalogSource]) -> Bool {
            guard let index = list.firstIndex(where: { $0.id == sourceID }) else { return false }
            list[index].cookie = cookie
            list[index].cookieExpiresAt = expiresAt
            return true
        }
        var written = false
        if update(&localCatalogSources) { written = true }
        if update(&localCinemaSources) { written = true }
        if written {
            refreshedCookies[sourceID] = nil
            persist()
        } else {
            refreshedCookies[sourceID] = (cookie, expiresAt)
        }
    }

    package func sources(for scope: SourceTransferScope) -> [CatalogSource] {
        switch scope {
        case .catalogResource: return catalogSources
        case .networkCinema: return cinemaSources
        case .television: return []
        }
    }

    package func setEnabled(_ enabled: Bool, sourceID: UUID, scope: SourceTransferScope) {
        func update(_ list: inout [CatalogSource]) {
            guard let index = list.firstIndex(where: { $0.id == sourceID }) else { return }
            list[index].isEnabled = enabled
        }
        switch scope {
        case .catalogResource: update(&localCatalogSources)
        case .networkCinema: update(&localCinemaSources)
        case .television: break
        }
        persist()
    }

    /// 删除一条源：本机导入的直接落盘；主机下发的先真调主机接口删掉（Mac 同步消失）。
    /// 主机离线或版本太旧删不动主机那份时，退回「本机隐藏」并如实说明没有同步。
    /// 返回给界面 toast 的一句话。
    @discardableResult
    package func remove(sourceID: UUID, scope: SourceTransferScope) async -> String {
        let name = displayName(sourceID, scope) ?? "\(scope.title)源"
        let livesOnHost = hostContains(sourceID, scope)
        localCatalogSources.removeAll { $0.id == sourceID }
        localCinemaSources.removeAll { $0.id == sourceID }
        localTelevision.removeAll { $0.id == sourceID }

        var message = "已删除 \(name)"
        if livesOnHost {
            do {
                guard let host = MobileHostModel.active else { throw CancellationError() }
                try await host.deleteHostSource(kind: hostKind(scope), id: sourceID)
                message = "已删除 \(name) · Mac 上的源同步移除"
            } catch {
                hideHostSource(sourceID, scope)
                message = "已从本机移除 \(name) · Mac 未同步"
            }
        }
        lastMessage = message
        persist()
        return message
    }

    package func setEnabled(_ enabled: Bool, playlistID: UUID) {
        guard let index = localTelevision.firstIndex(where: { $0.id == playlistID }) else { return }
        localTelevision[index].isEnabled = enabled
        persist()
    }

    /// 优选源：同一时间只有一个，和 mac 的「优选源」是同一个字段（`isPreferred`）。
    package func setPreferredPlaylist(_ id: UUID?) {
        guard id == nil || localTelevision.contains(where: { $0.id == id }) else { return }
        for index in localTelevision.indices {
            localTelevision[index].isPreferred = (localTelevision[index].id == id)
        }
        persist()
    }

    /// 当前优选源（已启用的那个）。
    package var preferredPlaylistID: UUID? {
        television.first { $0.prefersSource && $0.isEnabled }?.id
            ?? television.first { $0.prefersSource }?.id
    }
}
#endif
