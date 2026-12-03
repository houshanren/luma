import Foundation
import LumaDomain
import LumaHostCore
import TestSupport

/// 配对与令牌校验的 HTTP 集成检查。
///
/// 覆盖：公开路由免鉴权、配对码一次性、令牌放行、撤销后失效、限流、令牌不落明文。
func runHostAuthHTTPChecks() {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("luma-auth-checks-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let devicesURL = directory.appendingPathComponent("Devices.json")

    let deviceStore = HostDeviceStore(storageURL: devicesURL)
    let server = HostHTTPServer(host: "127.0.0.1", port: 0)
    let auth = HostAuthService(store: deviceStore, hostName: { "客厅 Mac mini" })
    auth.attach(to: server)
    auth.register(on: server)

    // 一条受保护的业务路由 + 一条公开路由，用来验证鉴权确实按路径分类。
    // 两个 service 都要留强引用：注册进服务器的是弱捕获的闭包。
    let skills = HostSkillService(store: SkillCodeStore(), allowIssue: false, installerThread: .inline) { _ in true }
    skills.register(on: server)
    let snapshot = HostInfoSnapshot(hostName: "客厅 Mac mini",
                                    platform: "macOS",
                                    appVersion: "1.0",
                                    libraryName: "家庭图库",
                                    assetCount: 1,
                                    videoCount: 0,
                                    catalogSourceCount: 0,
                                    televisionPlaylistCount: 0,
                                    features: HostFeatureFlags(library: true,
                                                               cinema: false,
                                                               catalog: false,
                                                               television: false,
                                                               cloud: false),
                                    startedAtEpoch: 1_796_000_000)
    let infoService = HostInfoService(snapshot: { snapshot }, thread: .inline)
    infoService.register(on: server)

    let port: UInt16
    do {
        port = try server.start()
    } catch {
        expect(false, "鉴权服务启动失败：\(error)")
        return
    }
    defer { server.stop() }
    let base = "http://127.0.0.1:\(port)"

    // 1. 公开路由：配对前就能读
    let info = httpRequest(base + HostProtocolRules.infoPath, method: "GET", body: nil)
    expectEqual(info.status, 200, "info 免鉴权")

    // 2. 受保护路由：无令牌一律 401，且不区分「路由是否存在」
    let devicesWithout = httpRequest(base + HostProtocolRules.devicesPath, method: "GET", body: nil)
    expectEqual(devicesWithout.status, 401, "设备列表无令牌返回 401")
    let unknownWithout = httpRequest(base + "/v1/not-exist", method: "GET", body: nil)
    expectEqual(unknownWithout.status, 401, "未注册路径在无令牌时也返回 401")

    // 3. 没有生成过配对码：任何码都换不到令牌
    let noCode = pair(base, code: "123456", deviceID: "device-auth-1")
    expectEqual(noCode.status, 401, "未生成配对码时配对失败")

    // 4. 配对码形态：6 位十进制、首位非 0
    let pairing = auth.makePairingCode()
    expectEqual(pairing.code.count, 6, "配对码 6 位")
    expect(pairing.code.allSatisfy { $0.isASCII && $0.isNumber }, "配对码全是数字")
    expect(!pairing.code.hasPrefix("0"), "配对码首位非 0")

    // 5. 错码 → 401
    let wrong = pair(base, code: "000000", deviceID: "device-auth-1")
    expectEqual(wrong.status, 401, "配对码错误返回 401")

    // 6. 正确码 → 令牌
    let paired = pair(base, code: pairing.code, deviceID: "device-auth-1", name: "书房 Windows")
    expectEqual(paired.status, 200, "配对返回 200")
    guard let response = try? JSONDecoder().decode(HostPairResponse.self, from: paired.data) else {
        expect(false, "配对响应无法解码：\(String(decoding: paired.data, as: UTF8.self))")
        return
    }
    expect(response.token.count >= 40, "令牌长度足够")
    expect(response.hostID.hasPrefix("host-"), "主机 ID 带 host- 前缀")
    expectEqual(response.hostName, "客厅 Mac mini", "配对响应带回主机名")
    expectEqual(response.protocolVersion, HostProtocolRules.version, "配对响应协议版本")
    expect(response.pairedAtEpoch > 0, "配对时间已填")

    // 7. 码一次性：同码再配对必须失败
    let reuse = pair(base, code: pairing.code, deviceID: "device-auth-2")
    expectEqual(reuse.status, 401, "配对码用过即作废")

    // 8. 令牌放行受保护路由
    let devices = httpRequest(base + HostProtocolRules.devicesPath, method: "GET", body: nil, token: response.token)
    expectEqual(devices.status, 200, "设备列表带令牌返回 200")
    if let list = try? JSONDecoder().decode(HostDeviceListResponse.self, from: devices.data) {
        expectEqual(list.items.count, 1, "已配对设备 1 台")
        expectEqual(list.items.first?.name, "书房 Windows", "设备名")
        expectEqual(list.items.first?.kind, .windows, "设备类型")
    } else {
        expect(false, "设备列表无法解码")
    }

    let history = httpRequest(base + HostSkillService.historyPath + "?deviceID=device-auth-1",
                              method: "GET", body: nil, token: response.token)
    expectEqual(history.status, 200, "技能码历史带令牌返回 200")
    let historyWithout = httpRequest(base + HostSkillService.historyPath + "?deviceID=device-auth-1",
                                     method: "GET", body: nil)
    expectEqual(historyWithout.status, 401, "技能码历史无令牌返回 401")

    // 9. 令牌不落明文：落盘文件里不能出现令牌本身
    let disk = (try? String(contentsOf: devicesURL, encoding: .utf8)) ?? ""
    expect(disk.contains("device-auth-1"), "设备记录已落盘")
    expect(!disk.contains(response.token), "落盘文件不含令牌明文")

    // 10. 换一个 store 实例也能读到同一台主机与设备
    let reopened = HostDeviceStore(storageURL: devicesURL)
    expectEqual(reopened.hostID, response.hostID, "主机 ID 落盘可复用")
    expectEqual(reopened.devices().count, 1, "设备落盘可复用")

    // 11. 撤销：令牌立即失效
    guard let revokeBody = try? JSONEncoder().encode(HostUnpairRequest(deviceID: "device-auth-1")) else {
        expect(false, "撤销请求编码失败")
        return
    }
    let revoke = httpRequest(base + HostProtocolRules.unpairPath, method: "POST",
                             body: revokeBody, token: response.token)
    expectEqual(revoke.status, 200, "撤销返回 200")
    let afterRevoke = httpRequest(base + HostProtocolRules.devicesPath, method: "GET",
                                  body: nil, token: response.token)
    expectEqual(afterRevoke.status, 401, "撤销后旧令牌失效")

    // 12. 限流：窗口内错满 5 次后，即使码正确也返回 429
    let fresh = auth.makePairingCode()
    // 前面已经有 3 次失败（无码、错码、复用），再错 2 次刚好到阈值。
    for index in 0..<2 {
        let attempt = pair(base, code: "000000", deviceID: "device-auth-\(index)")
        expectEqual(attempt.status, 401, "第 \(index + 1) 次错码返回 401")
    }
    let blocked = pair(base, code: fresh.code, deviceID: "device-auth-blocked")
    expectEqual(blocked.status, 429, "错码过多后返回 429")
}

/// 发一次配对请求。
private func pair(_ base: String,
                  code: String,
                  deviceID: String,
                  name: String = "测试设备") -> (status: Int, data: Data) {
    let body = HostPairRequest(code: code, deviceID: deviceID, deviceName: name, deviceKind: .windows)
    guard let encoded = try? JSONEncoder().encode(body) else { return (0, Data()) }
    return httpRequest(base + HostProtocolRules.pairPath, method: "POST", body: encoded)
}