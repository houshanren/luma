import Foundation
import LumaDomain
import LumaHostCore
import TestSupport

/// `/v1/skills/*` 的 HTTP 集成检查：起一个真实服务，用 URLSession 走完整往返。
func runHostSkillHTTPChecks() {
    let device = SkillCodeEnvelope.makeDeviceKeyPair()
    let configs = [
        SkillSourceConfig(id: "src-cinema",
                          kind: .cinema,
                          name: "客厅 Emby",
                          region: "CN",
                          provider: "maccms",
                          baseURL: "https://secret-a.example",
                          apiBase: "https://secret-a.example/api.php/provide/vod/"),
        SkillSourceConfig(id: "src-tv",
                          kind: .television,
                          name: "央视 + 卫视",
                          region: "CN",
                          playlistURL: "https://secret-b.example/list.m3u")
    ]

    let server = HostHTTPServer(host: "127.0.0.1", port: 0)
    let store = SkillCodeStore(makeCode: { "80427" })
    let installedLock = NSLock()
    var installed: [String] = []
    let service = HostSkillService(store: store,
                                   allowIssue: true,
                                   installerThread: .inline) { config in
        installedLock.lock()
        installed.append(config.id)
        installedLock.unlock()
        return config.id != "src-tv"   // 模拟电视源已存在
    }
    service.register(on: server)

    let port: UInt16
    do {
        port = try server.start()
    } catch {
        expect(false, "HTTP 基座启动失败：\(error)")
        return
    }
    defer { server.stop() }
    let base = "http://127.0.0.1:\(port)"

    // 1. 签发
    guard let issueBody = try? JSONEncoder().encode(HostSkillIssueRequest(sources: configs)) else {
        expect(false, "签发请求编码失败")
        return
    }
    let issueResult = httpRequest(base + HostSkillService.issuePath, method: "POST", body: issueBody)
    expectEqual(issueResult.status, 200, "签发返回 200")
    guard let issued = try? JSONDecoder().decode(HostSkillIssueResponse.self, from: issueResult.data) else {
        expect(false, "签发响应无法解码：\(String(decoding: issueResult.data, as: UTF8.self))")
        return
    }
    expectEqual(issued.code.count, 5, "HTTP 签发 5 位码")

    // 2. 兑换
    guard let resolveBody = try? JSONEncoder().encode(SkillCodeResolveRequest(code: issued.code,
                                                                             deviceID: "device-http",
                                                                             devicePublicKey: device.publicKeyBase64)) else {
        expect(false, "兑换请求编码失败")
        return
    }
    let resolveResult = httpRequest(base + HostSkillService.resolvePath, method: "POST", body: resolveBody)
    expectEqual(resolveResult.status, 200, "兑换返回 200")
    guard let resolved = try? JSONDecoder().decode(SkillCodeResolveResponse.self, from: resolveResult.data),
          let opened = try? SkillCodeEnvelope.unseal(resolved.sealedPayload, devicePrivateKey: device.privateKey)
    else {
        expect(false, "兑换响应解封失败")
        return
    }
    expectEqual(opened.count, 2, "HTTP 兑换解出两条源")
    expect(!String(decoding: resolveResult.data, as: UTF8.self).contains("secret-a.example"),
           "兑换响应里没有明文地址")

    // 3. 落库
    guard let applyBody = try? JSONEncoder().encode(SkillCodeApplyRequest(codeID: resolved.codeID,
                                                                         deviceID: "device-http",
                                                                         sources: opened)) else {
        expect(false, "落库请求编码失败")
        return
    }
    let applyResult = httpRequest(base + HostSkillService.applyPath, method: "POST", body: applyBody)
    expectEqual(applyResult.status, 200, "落库返回 200")
    if let applied = try? JSONDecoder().decode(SkillCodeApplyResponse.self, from: applyResult.data) {
        expectEqual(applied.addedCinema, 1, "HTTP 落库影院计数")
        expectEqual(applied.skipped, 1, "HTTP 落库跳过已存在的源")
    } else {
        expect(false, "落库响应无法解码")
    }
    installedLock.lock()
    let installedCount = installed.count
    installedLock.unlock()
    expectEqual(installedCount, 2, "安装器收到两条源")

    // 4. 一次性：二次兑换必须是 409 + alreadyUsed
    let second = httpRequest(base + HostSkillService.resolvePath, method: "POST", body: resolveBody)
    expectEqual(second.status, 409, "二次兑换返回 409")
    if let failure = try? JSONDecoder().decode(SkillCodeFailure.self, from: second.data) {
        expectEqual(failure.code, .alreadyUsed, "二次兑换失败码 alreadyUsed")
    } else {
        expect(false, "失败响应无法解码")
    }

    // 5. 使用记录
    let history = httpRequest(base + HostSkillService.historyPath + "?deviceID=device-http",
                              method: "GET", body: nil)
    expectEqual(history.status, 200, "历史返回 200")
    if let historyBody = try? JSONDecoder().decode(SkillCodeHistoryResponse.self, from: history.data) {
        expectEqual(historyBody.items.count, 1, "HTTP 使用记录一条")
        expectEqual(historyBody.items.first?.sourceCount ?? -1, 2, "记录里的源数量")
    } else {
        expect(false, "历史响应无法解码")
    }

    // 6. 未注册路由
    let missing = httpRequest(base + "/v1/nope", method: "GET", body: nil)
    expectEqual(missing.status, 404, "未知路由返回 404")

    // 7. 缺参数
    let noDevice = httpRequest(base + HostSkillService.historyPath, method: "GET", body: nil)
    expectEqual(noDevice.status, 400, "历史缺 deviceID 返回 400")
}

// MARK: - 同步 HTTP 客户端
//
// 检查用例在主线程同步等待，所以这里不能用 async/await；同目录的 `ChecksHostInfo`
// 也复用这个客户端，故不加 `private`。

func httpRequest(_ url: String, method: String, body: Data?, token: String? = nil) -> (status: Int, data: Data) {
    guard let target = URL(string: url) else { return (0, Data()) }
    var request = URLRequest(url: target, timeoutInterval: 5)
    request.httpMethod = method
    if let body {
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    }
    if let token {
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    }

    let configuration = URLSessionConfiguration.ephemeral
    configuration.connectionProxyDictionary = [:]
    configuration.waitsForConnectivity = false
    let session = URLSession(configuration: configuration)

    let semaphore = DispatchSemaphore(value: 0)
    var status = 0
    var payload = Data()
    session.dataTask(with: request) { data, response, _ in
        status = (response as? HTTPURLResponse)?.statusCode ?? 0
        payload = data ?? Data()
        semaphore.signal()
    }.resume()
    semaphore.wait()
    session.finishTasksAndInvalidate()
    return (status, payload)
}