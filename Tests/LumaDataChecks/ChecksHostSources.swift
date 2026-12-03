import Foundation
import LumaDomain
import TestSupport

/// 主机模块开关的硬边界：设置里关掉的模块，`/v1/sources` 里一条都不留。
///
/// 开关由主机读取后传给 `gated(...)`，客户端拿到的就是裁剪后的响应，
/// 不存在「先下发、客户端自己隐藏」的中间态。
func runHostSourcesGateChecks() {
    let cinema = CatalogSource(name: "影院源",
                               kind: .maccms,
                               baseURL: "https://cinema.example.com",
                               userAgent: "Luma",
                               referer: "",
                               categories: [])
    let catalog = CatalogSource(name: "资源站",
                                kind: .huangguo,
                                baseURL: "https://catalog.example.com",
                                userAgent: "Luma",
                                referer: "",
                                categories: [])
    let tv = TVPlaylist(name: "央视", urlString: "https://tv.example.com/list.m3u", region: .mainland)
    let nas = HostCloudSource(id: UUID(),
                              kind: CloudKind.webdav.rawValue,
                              name: "家庭 NAS",
                              baseURL: "https://nas.example.com",
                              username: "luma",
                              password: "secret",
                              trustSelfSigned: false,
                              lastPath: "/")
    let local = HostCloudSource(id: UUID(),
                                kind: CloudKind.localDirectory.rawValue,
                                name: "微信文件夹",
                                baseURL: "/Users/luma/WeChat",
                                username: "",
                                password: "",
                                trustSelfSigned: false,
                                lastPath: "/")
    let full = HostSourcesResponse(cinema: [cinema],
                                   catalog: [catalog],
                                   television: [tv],
                                   cloud: [nas, local],
                                   scraper: HostScraperConfig(tmdbAPIKey: "tmdb-key", doubanCookie: "douban-cookie"),
                                   generatedAtEpoch: 1_796_000_000)

    // 全开：原样下发。
    let allOn = full.gated(cinema: true, catalog: true, television: true, cloud: true, local: true)
    expectEqual(allOn.cinema.count, 1, "影院开启时下发影院源")
    expectEqual(allOn.catalog.count, 1, "资源开启时下发资源站")
    expectEqual(allOn.television.count, 1, "电视开启时下发播放列表")
    expectEqual(allOn.cloud.count, 2, "网盘与本地目录开启时都下发")
    expectEqual(allOn.scraper.tmdbAPIKey, "tmdb-key", "影片模块开启时下发刮削凭据")

    // 全关：一条数据都不给，凭据也清空。
    let allOff = full.gated(cinema: false, catalog: false, television: false, cloud: false, local: false)
    expect(allOff.cinema.isEmpty, "影院关闭后不下发影院源")
    expect(allOff.catalog.isEmpty, "资源关闭后不下发资源站")
    expect(allOff.television.isEmpty, "电视关闭后不下发播放列表")
    expect(allOff.cloud.isEmpty, "网盘与本地目录关闭后不下发挂载")
    expect(allOff.scraper.isEmpty, "影片模块全关后不下发刮削凭据")
    expect(allOff.isEmpty, "全关时整份源清单为空")

    // 只开影院：网盘挂载与刮削凭据里的 TMDB 仍在，其余模块不下发。
    let cinemaOnly = full.gated(cinema: true, catalog: false, television: false, cloud: false, local: false)
    expectEqual(cinemaOnly.cinema.count, 1, "只开影院时保留影院源")
    expect(cinemaOnly.catalog.isEmpty, "只开影院时资源站不下发")
    expect(cinemaOnly.television.isEmpty, "只开影院时电视不下发")
    expect(cinemaOnly.cloud.isEmpty, "只开影院时网盘挂载不下发")
    expectEqual(cinemaOnly.scraper.tmdbAPIKey, "tmdb-key", "只开影院时刮削凭据照常下发")

    // 网盘与本地目录分属两个开关：本地目录关闭时只留网盘。
    let cloudOnly = full.gated(cinema: false, catalog: false, television: false, cloud: true, local: false)
    expectEqual(cloudOnly.cloud.count, 1, "本地存储关闭后只剩网盘挂载")
    expectEqual(cloudOnly.cloud.first?.kind, CloudKind.webdav.rawValue, "留下的是网盘挂载")

    let localOnly = full.gated(cinema: false, catalog: false, television: false, cloud: false, local: true)
    expectEqual(localOnly.cloud.count, 1, "网络存储关闭后只剩本地目录")
    expectEqual(localOnly.cloud.first?.kind, CloudKind.localDirectory.rawValue, "留下的是本地目录")
    expectEqual(localOnly.scraper.tmdbAPIKey, "tmdb-key", "本地目录开启时刮削凭据照常下发")
}