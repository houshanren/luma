import Foundation
import LumaDomain
import LumaHostCore
import TestSupport

/// `/v1/danmaku` 的 HTTP 集成检查：手机端播放时只认这一个接口。
/// 这里只验旁挂文件这一路（B 站要联网，不放进常跑用例）。
func runHostDanmakuHTTPChecks() {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("luma-danmaku-http-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }

    let video = folder.appendingPathComponent("电影.mp4")
    FileManager.default.createFile(atPath: video.path, contents: Data())
    let sidecar = folder.appendingPathComponent("电影.xml")
    let xml = """
    <i>
      <d p="3.5,1,25,16777215,1700000000,0,aaa,1">第一发</d>
      <d p="9.0,5,25,255,1700000001,0,bbb,2">顶部一条</d>
    </i>
    """
    try? Data(xml.utf8).write(to: sidecar)

    let server = HostHTTPServer(host: "127.0.0.1", port: 0)
    server.openPaths = [HostProtocolRules.danmakuPath]
    let service = HostDanmakuService(filePath: { id in
        id == "asset-1" ? video.path : nil
    })
    service.register(on: server)

    let port: UInt16
    do {
        port = try server.start()
    } catch {
        expect(false, "弹幕服务启动失败：\(error)")
        return
    }
    defer { server.stop() }
    let base = "http://127.0.0.1:\(port)"

    // 1. 有同名 XML：返回解析后的弹幕
    let hit = httpRequest(base + HostProtocolRules.danmakuPath + "?id=asset-1", method: "GET", body: nil)
    expectEqual(hit.status, 200, "命中旁挂文件返回 200")
    if let reply = try? JSONDecoder().decode(HostDanmakuResponse.self, from: hit.data) {
        expectEqual(reply.items.count, 2, "旁挂 XML 解析出两条")
        expectEqual(reply.source, .sidecarXML, "来源标记为同名 XML")
        expectEqual(reply.items.first?.time ?? -1, 3.5, "第一条出现时间正确")
        expectEqual(reply.items.last?.mode ?? .scroll, .top, "顶部弹幕 mode 正确")
        expectEqual(reply.note == nil, true, "命中时没有提示文案")
    } else {
        expect(false, "弹幕响应不是合法 JSON")
    }

    // 2. 条目取不到原片：仍返回 200 + 说明，客户端好直接展示
    let miss = httpRequest(base + HostProtocolRules.danmakuPath + "?id=asset-404", method: "GET", body: nil)
    expectEqual(miss.status, 200, "没有原片也返回 200")
    if let reply = try? JSONDecoder().decode(HostDanmakuResponse.self, from: miss.data) {
        expectEqual(reply.items.count, 0, "没有弹幕时条目为空")
        expect(reply.note?.isEmpty == false, "空结果带一条说明")
    } else {
        expect(false, "空弹幕响应不是合法 JSON")
    }

    // 3. 参数不对：400
    let empty = httpRequest(base + HostProtocolRules.danmakuPath, method: "GET", body: nil)
    expectEqual(empty.status, 400, "缺参数返回 400")
    let badCID = httpRequest(base + HostProtocolRules.danmakuPath + "?cid=abc", method: "GET", body: nil)
    expectEqual(badCID.status, 400, "认不出的 cid 返回 400")

    // 4. BV 号提取
    expectEqual(HostDanmakuService.bvid(in: "https://www.bilibili.com/video/BV1GJ411x7h7?p=2") ?? "",
                "BV1GJ411x7h7", "从链接里取出 BV 号")
    expectEqual(HostDanmakuService.bvid(in: "BV1GJ411x7h7") ?? "", "BV1GJ411x7h7", "裸 BV 号也能识别")
    expect(HostDanmakuService.bvid(in: "12345") == nil, "纯数字不当 BV 号")
}