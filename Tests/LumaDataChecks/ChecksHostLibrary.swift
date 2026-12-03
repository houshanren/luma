import Foundation
import LumaDomain
import LumaHostCore
import TestSupport

/// `/v1/query` 与 `/v1/thumb` 的 HTTP 集成检查：客户端画网格只依赖这两个接口。
func runHostLibraryHTTPChecks() {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("luma-library-checks-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    let assets = (0..<5).map { index in
        HostAssetSummary(id: "asset-\(index)",
                         name: "IMG_\(index).HEIC",
                         capturedAtEpoch: 1_796_000_000 + index * 60,
                         width: 4032,
                         height: 3024,
                         isVideo: index == 3,
                         durationMs: index == 3 ? 12_500 : 0,
                         isFavorite: index == 0)
    }

    let server = HostHTTPServer(host: "127.0.0.1", port: 0)
    let auth = HostAuthService(store: HostDeviceStore(storageURL: directory.appendingPathComponent("Devices.json"))) {
        "客厅 Mac mini"
    }
    auth.attach(to: server)
    auth.register(on: server)

    let library = HostLibraryService(page: { offset, limit in
        let slice = offset < assets.count ? Array(assets[offset..<min(assets.count, offset + limit)]) : []
        return HostAssetPage(items: slice, total: assets.count)
    }, thumbnail: { id, pixel in
        // 假 JPEG：只要头部字节对得上，客户端就能按图片处理。
        guard assets.contains(where: { $0.id == id }) else { return nil }
        let size = min(pixel, 64)
        return Data([0xFF, 0xD8, 0xFF, 0xE0]) + Data(repeating: UInt8(size % 256), count: 16)
    }, thread: .inline)
    library.register(on: server)

    let port: UInt16
    do {
        port = try server.start()
    } catch {
        expect(false, "图库服务启动失败：\(error)")
        return
    }
    defer { server.stop() }
    let base = "http://127.0.0.1:\(port)"

    // 1. 未配对不能读图库
    let anonymous = httpRequest(base + HostProtocolRules.queryPath, method: "GET", body: nil)
    expectEqual(anonymous.status, 401, "未配对查询图库返回 401")

    let token = pairToken(base, auth: auth)
    guard let token else {
        expect(false, "配对拿不到令牌，后续检查跳过")
        return
    }

    // 2. 默认分页
    let first = httpRequest(base + HostLibraryService.queryPath, method: "GET", body: nil, token: token)
    expectEqual(first.status, 200, "查询返回 200")
    guard let page = try? JSONDecoder().decode(HostQueryResponse.self, from: first.data) else {
        expect(false, "查询响应无法解码")
        return
    }
    expectEqual(page.total, assets.count, "总数")
    expectEqual(page.offset, 0, "默认从 0 开始")
    expectEqual(page.limit, HostProtocolRules.defaultQueryLimit, "默认分页大小")
    expectEqual(page.items.count, assets.count, "条目数")
    expectEqual(page.items.first?.name, "IMG_0.HEIC", "首条名称")
    expect(page.items[3].isVideo, "第四条标记为视频")
    expectEqual(page.items[3].durationMs, 12_500, "视频时长毫秒")
    expect(page.items[0].isFavorite, "收藏位")

    // 3. 翻页
    let second = httpRequest(base + HostLibraryService.queryPath + "?offset=3&limit=2",
                             method: "GET", body: nil, token: token)
    if let page2 = try? JSONDecoder().decode(HostQueryResponse.self, from: second.data) {
        expectEqual(page2.items.count, 2, "第二页取到 2 条")
        expectEqual(page2.items.first?.id, "asset-3", "第二页从第 4 条开始")
        expectEqual(page2.offset, 3, "回显 offset")
    } else {
        expect(false, "翻页响应无法解码")
    }

    // 4. 越界与非法分页
    let beyond = httpRequest(base + HostLibraryService.queryPath + "?offset=99",
                             method: "GET", body: nil, token: token)
    if let page3 = try? JSONDecoder().decode(HostQueryResponse.self, from: beyond.data) {
        expectEqual(page3.items.count, 0, "越界返回空数组而不是报错")
        expectEqual(page3.total, assets.count, "越界仍带总数")
    }
    let huge = httpRequest(base + HostLibraryService.queryPath + "?limit=9999",
                           method: "GET", body: nil, token: token)
    if let page4 = try? JSONDecoder().decode(HostQueryResponse.self, from: huge.data) {
        expectEqual(page4.limit, HostProtocolRules.maximumQueryLimit, "limit 被钳到上限")
    }

    // 5. 缩略图
    let thumb = httpRequest(base + HostLibraryService.thumbPath + "?id=asset-1&size=320",
                            method: "GET", body: nil, token: token)
    expectEqual(thumb.status, 200, "缩略图返回 200")
    expect(thumb.data.starts(with: [0xFF, 0xD8]), "缩略图是 JPEG")
    let noID = httpRequest(base + HostLibraryService.thumbPath, method: "GET", body: nil, token: token)
    expectEqual(noID.status, 400, "缺少 id 返回 400")
    let missing = httpRequest(base + HostLibraryService.thumbPath + "?id=nope",
                              method: "GET", body: nil, token: token)
    expectEqual(missing.status, 404, "不存在的 id 返回 404")
    let thumbAnonymous = httpRequest(base + HostLibraryService.thumbPath + "?id=asset-1",
                                     method: "GET", body: nil)
    expectEqual(thumbAnonymous.status, 401, "缩略图也要令牌")
}

/// 走一次配对，返回可用令牌。
func pairToken(_ base: String, auth: HostAuthService) -> String? {
    let code = auth.makePairingCode().code
    let body = HostPairRequest(code: code, deviceID: "device-library", deviceName: "检查设备", deviceKind: .ipad)
    guard let encoded = try? JSONEncoder().encode(body) else { return nil }
    let result = httpRequest(base + HostProtocolRules.pairPath, method: "POST", body: encoded)
    guard let response = try? JSONDecoder().decode(HostPairResponse.self, from: result.data) else { return nil }
    return response.token
}