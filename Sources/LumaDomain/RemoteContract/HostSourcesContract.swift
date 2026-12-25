import Foundation

// MARK: - 主机源快照（/v1/sources）
//
// 客户端连上主机后，第一件想知道的事是「这台主机上有哪些源、哪些账号」。
// 这里把主机上已经配置好的影院 / 资源 / 电视 / 网盘源一次性发给客户端，
// 客户端按「主机为主、本机为辅」的顺序展示，播放仍由客户端直连站点。
//
// 只读、需要设备令牌；响应里含源地址与登录态，属于已配对设备之间共享的内容。

/// 一条网盘挂载。密码单独带出来：客户端要在本机重建挂载，缺了它只能列不能进。
package struct HostCloudSource: Codable, Hashable, Identifiable {
    package var id: UUID
    package var kind: String
    package var name: String
    package var baseURL: String
    package var username: String
    package var password: String
    package var trustSelfSigned: Bool
    package var lastPath: String

    package init(id: UUID,
                 kind: String,
                 name: String,
                 baseURL: String,
                 username: String,
                 password: String,
                 trustSelfSigned: Bool,
                 lastPath: String) {
        self.id = id
        self.kind = kind
        self.name = name
        self.baseURL = baseURL
        self.username = username
        self.password = password
        self.trustSelfSigned = trustSelfSigned
        self.lastPath = lastPath
    }
}

/// 刮削配置：主机的 TMDB / 豆瓣凭据，客户端可以直接拿去用，不必在两台机器上各配一次。
package struct HostScraperConfig: Codable, Hashable {
    package var tmdbAPIKey: String
    package var doubanCookie: String

    package init(tmdbAPIKey: String, doubanCookie: String) {
        self.tmdbAPIKey = tmdbAPIKey
        self.doubanCookie = doubanCookie
    }

    package var isEmpty: Bool { tmdbAPIKey.isEmpty && doubanCookie.isEmpty }
}

/// 主机源的三个范围：删除请求要说明删的是哪一份清单，避免 UUID 撞车时删错。
package enum HostSourceKind: String, Codable, Sendable {
    case cinema, catalog, television
}

/// `POST /v1/sources/delete`：客户端在源清单里删掉一条「主机配置的」源。
///
/// 只删主机那份，本机导入的源由客户端自己落盘，不走这条接口。
package struct HostSourceDeleteRequest: Codable, Sendable {
    package var kind: HostSourceKind
    package var id: UUID

    package init(kind: HostSourceKind, id: UUID) {
        self.kind = kind
        self.id = id
    }
}

/// 删除结果：`removed == false` 表示主机上已经没有这条（重复删 / 别处已删）。
package struct HostSourceDeleteResponse: Codable, Sendable {
    package var removed: Bool
    package var kind: HostSourceKind
    package var id: UUID

    package init(removed: Bool, kind: HostSourceKind, id: UUID) {
        self.removed = removed
        self.kind = kind
        self.id = id
    }
}

/// `GET /v1/sources` 响应：主机当前的源清单。
///
/// `cinema` / `catalog` 直接复用客户端自己的 `CatalogSource`，两端字段一致，
/// 免得再维护一份平行结构；`categories` 会被清空，骨架由客户端自己拉。
package struct HostSourcesResponse: Codable, Hashable {
    package var cinema: [CatalogSource]
    package var catalog: [CatalogSource]
    package var television: [TVPlaylist]
    package var cloud: [HostCloudSource]
    package var scraper: HostScraperConfig
    package var generatedAtEpoch: Int

    package init(cinema: [CatalogSource],
                 catalog: [CatalogSource],
                 television: [TVPlaylist],
                 cloud: [HostCloudSource],
                 scraper: HostScraperConfig,
                 generatedAtEpoch: Int) {
        self.cinema = cinema
        self.catalog = catalog
        self.television = television
        self.cloud = cloud
        self.scraper = scraper
        self.generatedAtEpoch = generatedAtEpoch
    }

    package var isEmpty: Bool {
        cinema.isEmpty && catalog.isEmpty && television.isEmpty && cloud.isEmpty
    }

    /// 按主机上的模块开关裁剪：关掉的模块返回空，客户端拿不到该模块的任何一条数据。
    ///
    /// 开关是主机侧的真实边界，不是让客户端「拿到后自己隐藏」——源地址、账号与凭据
    /// 一旦下发就已经泄漏了。网盘与本地目录共用 `cloud` 挂载表，按挂载种类分摊：
    /// `localDirectory` 归本地存储，其余归网络存储；刮削凭据只服务于影片浏览，
    /// 影院 / 网盘 / 本地目录全关时一并清空。
    package func gated(cinema cinemaEnabled: Bool,
                       catalog catalogEnabled: Bool,
                       television televisionEnabled: Bool,
                       cloud cloudEnabled: Bool,
                       local localEnabled: Bool) -> HostSourcesResponse {
        var copy = self
        if !cinemaEnabled { copy.cinema = [] }
        if !catalogEnabled { copy.catalog = [] }
        if !televisionEnabled { copy.television = [] }
        if !(cloudEnabled && localEnabled) {
            copy.cloud = cloud.filter { mount in
                mount.kind == CloudKind.localDirectory.rawValue ? localEnabled : cloudEnabled
            }
        }
        if !cinemaEnabled, !cloudEnabled, !localEnabled {
            copy.scraper = HostScraperConfig(tmdbAPIKey: "", doubanCookie: "")
        }
        return copy
    }
}