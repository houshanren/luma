import Foundation
import LumaDomain
import LumaHostCore
import TestSupport

/// `/v1/imports` 的 HTTP 集成检查：鉴权、原片流式落盘、结果回包。
func runHostImportHTTPChecks() {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("luma-import-checks-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    let server = HostHTTPServer(host: "127.0.0.1", port: 0)
    let auth = HostAuthService(store: HostDeviceStore(storageURL: directory.appendingPathComponent("Devices.json"))) {
        "检查 Mac"
    }
    auth.attach(to: server)
    auth.register(on: server)

    // 512KB 伪原片：跨多个 8KB 读块，验证流式落盘没有截断。
    let payload = Data((0..<(512 * 1024)).map { UInt8($0 % 251) })
    var receivedSize = -1
    var receivedName: String?
    var receivedTakenAt = -1
    let imports = HostImportService { fileURL, name, takenAt in
        receivedSize = (try? Data(contentsOf: fileURL).count) ?? -1
        receivedName = name
        receivedTakenAt = takenAt ?? -1
        return HostImportResult(assetID: "asset-imported",
                                duplicate: false,
                                title: name ?? "照片",
                                total: 1)
    }
    imports.register(on: server)

    let port: UInt16
    do {
        port = try server.start()
    } catch {
        expect(false, "回传服务启动失败：\(error)")
        return
    }
    defer { server.stop() }
    let base = "http://127.0.0.1:\(port)"

    let path = HostProtocolRules.importsPath + "?name=IMG_9999.HEIC&takenAt=1796000000"
    let anonymous = uploadRequest(base + path, payload: payload, token: nil)
    expectEqual(anonymous.status, 401, "未配对不能回传")

    guard let token = pairToken(base, auth: auth) else {
        expect(false, "配对拿不到令牌，回传检查跳过")
        return
    }
    let result = uploadRequest(base + path, payload: payload, token: token)
    expectEqual(result.status, 200, "回传返回 200")
    let decoded = try? JSONDecoder().decode(HostImportResult.self, from: result.data)
    expectEqual(decoded?.assetID ?? "", "asset-imported", "回传结果带回资产 id")
    expectEqual(receivedSize, payload.count, "原片完整落盘")
    expectEqual(receivedName ?? "", "IMG_9999.HEIC", "原始文件名透传")
    expectEqual(receivedTakenAt, 1_796_000_000, "拍摄时间透传")
}

/// 回传用同步上传：带上原片字节与 Bearer 令牌。
private func uploadRequest(_ url: String,
                           payload: Data,
                           token: String?) -> (status: Int, data: Data) {
    guard let target = URL(string: url) else { return (0, Data()) }
    var request = URLRequest(url: target, timeoutInterval: 10)
    request.httpMethod = "POST"
    request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
    if let token {
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    }
    request.httpBody = payload

    let configuration = URLSessionConfiguration.ephemeral
    configuration.connectionProxyDictionary = [:]
    configuration.waitsForConnectivity = false
    let session = URLSession(configuration: configuration)

    let semaphore = DispatchSemaphore(value: 0)
    var status = 0
    var data = Data()
    session.dataTask(with: request) { responseData, response, _ in
        status = (response as? HTTPURLResponse)?.statusCode ?? 0
        data = responseData ?? Data()
        semaphore.signal()
    }.resume()
    semaphore.wait()
    session.finishTasksAndInvalidate()
    return (status, data)
}