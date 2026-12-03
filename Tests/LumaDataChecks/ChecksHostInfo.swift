import Foundation
import LumaDomain
import LumaHostCore
import TestSupport

/// `GET /v1/info` 的 HTTP 集成检查：客户端连上主机后的第一个请求。
func runHostInfoHTTPChecks() {
    let server = HostHTTPServer(host: "127.0.0.1", port: 0)
    let snapshot = HostInfoSnapshot(hostName: "客厅 Mac mini",
                                    platform: "macOS",
                                    appVersion: "1.2.3",
                                    libraryName: "家庭图库",
                                    assetCount: 1247,
                                    videoCount: 35,
                                    catalogSourceCount: 3,
                                    televisionPlaylistCount: 2,
                                    features: HostFeatureFlags(library: true,
                                                               cinema: true,
                                                               catalog: false,
                                                               television: true,
                                                               cloud: false),
                                    startedAtEpoch: 1_796_000_000)
    let service = HostInfoService(snapshot: { snapshot }, thread: .inline)
    service.register(on: server)

    let port: UInt16
    do {
        port = try server.start()
    } catch {
        expect(false, "info 服务启动失败：\(error)")
        return
    }
    defer { server.stop() }
    let base = "http://127.0.0.1:\(port)"

    let result = httpRequest(base + HostInfoService.infoPath, method: "GET", body: nil)
    expectEqual(result.status, 200, "info 返回 200")
    expectEqual(result.status == 200, true, "info 不需要鉴权")

    guard let info = try? JSONDecoder().decode(HostInfoResponse.self, from: result.data) else {
        expect(false, "info 响应无法解码：\(String(decoding: result.data, as: UTF8.self))")
        return
    }

    expectEqual(info.protocolVersion, HostProtocolRules.version, "协议版本")
    expectEqual(info.hostName, "客厅 Mac mini", "主机名")
    expectEqual(info.platform, "macOS", "平台标识")
    expectEqual(info.appVersion, "1.2.3", "应用版本")
    expectEqual(info.libraryName, "家庭图库", "图库名")
    expectEqual(info.assetCount, 1247, "照片总数")
    expectEqual(info.videoCount, 35, "视频总数")
    expectEqual(info.catalogSourceCount, 3, "影院源数量")
    expectEqual(info.televisionPlaylistCount, 2, "电视播放列表数量")
    expectEqual(info.startedAtEpoch, 1_796_000_000, "启动时间")

    // 能力位：客户端据此隐藏入口，少一位或多一位都会渲染出不该有的入口。
    expect(info.features.library, "能力位 library 恒开")
    expect(info.features.cinema, "能力位 cinema")
    expect(!info.features.catalog, "能力位 catalog 关闭")
    expect(info.features.television, "能力位 television")
    expect(!info.features.cloud, "能力位 cloud 关闭")

    // 响应里不能出现图库路径这类主机侧细节。
    let text = String(decoding: result.data, as: UTF8.self)
    expect(!text.contains("/Users/"), "info 响应不含本机路径")

    // 同一路径换方法必须 404，避免客户端误用 GET 之外的方法时被静默接受。
    let post = httpRequest(base + HostInfoService.infoPath, method: "POST", body: Data("{}".utf8))
    expectEqual(post.status, 404, "info 不接受 POST")
}