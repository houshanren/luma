import Foundation
import LumaDomain

/// `/v1` 调用失败：区分「连不上」与「主机拒绝」，客户端据此决定是提示检查网络还是重新配对。
public enum HostClientError: Error, LocalizedError {
    case transport(String)
    case unauthorized
    case status(Int, String)
    case decoding(String)

    public var errorDescription: String? {
        switch self {
        case .transport(let message): return message
        case .unauthorized: return "还没有配对，或令牌已失效。"
        case .status(let code, let message): return "主机返回 \(code)：\(message)"
        case .decoding(let message): return "响应解析失败：\(message)"
        }
    }
}

/// 一台已配对主机的轻客户端：配对、读信息、翻页、取缩略图与原片地址。
///
/// 只做网络与解码前的准备，不缓存内容：缓存属于各端的显示层。
/// `token` 由外部保存（iOS 用 Keychain），这里只在内存里带一次。
public struct HostClient: Sendable {
    public let endpoint: HostEndpoint
    public let deviceID: String
    public var token: String?

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = 15
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    /// 上传原片用的长超时会话：几十 MB 的视频在弱网下要传好几分钟。
    private static let uploadSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = 300
        configuration.timeoutIntervalForResource = 1800
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    public init(endpoint: HostEndpoint, deviceID: String, token: String? = nil) {
        self.endpoint = endpoint
        self.deviceID = deviceID
        self.token = token
    }

    // MARK: - 配对

    /// 用主机上显示的 6 位配对码换令牌。返回的令牌只在这一次可见。
    public static func pair(endpoint: HostEndpoint,
                            code: String,
                            deviceID: String,
                            deviceName: String,
                            kind: HostDeviceKind) async throws -> HostPairResponse {
        let body = HostPairRequest(code: code.trimmingCharacters(in: .whitespacesAndNewlines),
                                   deviceID: deviceID,
                                   deviceName: deviceName,
                                   deviceKind: kind)
        return try await post(endpoint: endpoint, path: HostRoutes.pair, body: body, token: nil)
    }

    /// 免输入配对第一步：主机登记一条请求并弹确认框，手机拿到两端同显的验证码。
    public static func requestPair(endpoint: HostEndpoint,
                                   deviceID: String,
                                   deviceName: String,
                                   kind: HostDeviceKind,
                                   clientToken: String) async throws -> HostPairPending {
        let body = HostPairRequestStart(deviceID: deviceID,
                                        deviceName: deviceName,
                                        deviceKind: kind,
                                        clientToken: clientToken)
        return try await post(endpoint: endpoint, path: HostRoutes.pairRequest, body: body, token: nil)
    }

    /// 免输入配对第二步：轮询结果。`approved` 时带回令牌。
    public static func pairStatus(endpoint: HostEndpoint,
                                  requestID: String,
                                  clientToken: String) async throws -> HostPairStatusResponse {
        let path = "\(HostRoutes.pairStatus)?id=\(escapePath(requestID))&token=\(escapePath(clientToken))"
        return try await get(endpoint: endpoint, path: path, token: nil)
    }

    /// 配对前的体检：能读到主机名与版本，说明地址与端口是真通的。
    public static func probe(endpoint: HostEndpoint) async throws -> HostInfoResponse {
        try await get(endpoint: endpoint, path: HostRoutes.info, token: nil)
    }

    private static func escapePath(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? value
    }

    // MARK: - 读

    public func info() async throws -> HostInfoResponse {
        try await Self.get(endpoint: endpoint, path: HostRoutes.info, token: token)
    }

    /// 主机上的源清单：影院 / 资源 / 电视 / 网盘与刮削凭据。
    /// 客户端据此按「主机为主、本机为辅」展示，播放仍由本端直连站点。
    package func sources() async throws -> HostSourcesResponse {
        try await Self.get(endpoint: endpoint, path: HostRoutes.sources, token: token)
    }

    /// 在主机上删掉一条源：主机真的从自己的源清单里移除并落盘，其它设备同步后也会消失。
    package func deleteSource(kind: HostSourceKind, id: UUID) async throws -> HostSourceDeleteResponse {
        try await Self.post(endpoint: endpoint,
                            path: HostRoutes.sourcesDelete,
                            body: HostSourceDeleteRequest(kind: kind, id: id),
                            token: token)
    }

    public func query(offset: Int, limit: Int = 60,
                      scope: String? = nil,
                      month: String? = nil) async throws -> HostQueryResponse {
        var path = "\(HostRoutes.query)?offset=\(offset)&limit=\(limit)"
        if let scope, !scope.isEmpty, let escaped = scope.addingPercentEncoding(withAllowedCharacters: .alphanumerics) {
            path += "&scope=\(escaped)"
        }
        if let month, !month.isEmpty {
            path += "&month=\(month)"
        }
        return try await Self.get(endpoint: endpoint, path: path, token: token)
    }

    /// 主机侧栏各分类的条目数；旧主机没有这个接口时返回 nil，客户端按「无角标」降级。
    public func libraryCounts() async throws -> HostLibraryCounts? {
        do {
            return try await Self.get(endpoint: endpoint,
                                      path: HostProtocolRules.libraryCountsPath,
                                      token: token)
        } catch let HostClientError.status(code, _) where code == 404 {
            return nil
        }
    }

    /// 侧栏分类目录（分组 / 顺序 / 标题 / 图标 / 计数）。
    /// 旧主机没有这个接口时返回 nil，客户端退回本地兜底清单。
    public func libraryCategories() async throws -> HostCategoryCatalog? {
        do {
            return try await Self.get(endpoint: endpoint,
                                      path: HostProtocolRules.libraryCategoriesPath,
                                      token: token)
        } catch let HostClientError.status(code, _) where code == 404 {
            return nil
        }
    }

    /// 主机相簿 / 文件夹目录（含每本数量与封面）。旧主机 404 时返回 nil。
    public func libraryAlbums() async throws -> HostAlbumCatalog? {
        do {
            return try await Self.get(endpoint: endpoint,
                                      path: HostProtocolRules.libraryAlbumsPath,
                                      token: token)
        } catch let HostClientError.status(code, _) where code == 404 {
            return nil
        }
    }

    public func detail(id: String) async throws -> HostAssetDetail {
        try await Self.get(endpoint: endpoint, path: "\(HostRoutes.detail)?id=\(escape(id))", token: token)
    }

    public func playbackTicket(id: String) async throws -> HostPlaybackTicket {
        try await Self.get(endpoint: endpoint, path: "\(HostRoutes.playback)?id=\(escape(id))", token: token)
    }

    /// 缩略图字节；主机说没有（404）时返回 nil。
    public func thumbnail(id: String, pixel: Int = 320) async throws -> Data? {
        guard let url = URL(string: "\(endpoint.baseURL.absoluteString)\(HostRoutes.thumb)?id=\(escape(id))&size=\(pixel)") else {
            throw HostClientError.transport("缩略图地址不合法")
        }
        let (data, response) = try await Self.perform(authorized(URLRequest(url: url)))
        if response.statusCode == 404 { return nil }
        try Self.ensureSuccess(response, data: data)
        return data
    }

    /// 原片地址：播放器可以直接用（需要带令牌的请求头时走 `authorizedRequest(for:)`）。
    public func mediaURL(for ticket: HostPlaybackTicket) -> URL? {
        URL(string: endpoint.baseURL.absoluteString + ticket.url)
    }

    /// 给播放器 / 图片下载用的带鉴权请求。
    public func authorizedRequest(for url: URL) -> URLRequest {
        authorized(URLRequest(url: url))
    }

    // MARK: - 写：相册回传

    /// 把一张原图 / 原片上传到主机。
    /// 主机按 SHA-256 内容哈希幂等入库：重复上传只返回已有条目，不会产生副本。
    public func importFile(at fileURL: URL,
                           name: String,
                           takenAtEpoch: Int) async throws -> HostImportResult {
        var components = URLComponents(string: endpoint.baseURL.absoluteString + HostRoutes.imports)
        components?.queryItems = [
            URLQueryItem(name: "name", value: name),
            URLQueryItem(name: "takenAt", value: "\(takenAtEpoch)")
        ]
        guard let url = components?.url else {
            throw HostClientError.transport("地址不合法")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await Self.upload(request, fromFile: fileURL)
        try Self.ensureSuccess(response, data: data)
        do {
            return try JSONDecoder().decode(HostImportResult.self, from: data)
        } catch {
            throw HostClientError.decoding(error.localizedDescription)
        }
    }

    /// 问主机上的 AI 助手：模型与 Key 都留在主机，手机只拿回答文本。
    /// 主机没配模型时返回 503，错误正文就是给人看的原因。
    /// 单独放宽超时：本机小模型回一句要几十秒，默认 15 秒会被切断。
    public func askAssistant(question: String, context: String?) async throws -> HostAssistantReply {
        guard let url = URL(string: endpoint.baseURL.absoluteString + HostRoutes.assistant) else {
            throw HostClientError.transport("地址不合法")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 180
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONEncoder().encode(
            HostAssistantRequest(question: question, context: context))
        let (data, response) = try await Self.perform(request)
        try Self.ensureSuccess(response, data: data)
        do {
            return try JSONDecoder().decode(HostAssistantReply.self, from: data)
        } catch {
            throw HostClientError.decoding(error.localizedDescription)
        }
    }

    /// 取弹幕：给条目 id 时主机找同目录旁挂文件；给 cid / bvid / 链接时主机代拉 B 站。
    /// 主机没找到也返回 200 + 空数组 + note，客户端据此显示原因。
    public func danmaku(id: String? = nil,
                        cid: String? = nil,
                        bvid: String? = nil,
                        link: String? = nil,
                        page: Int = 1) async throws -> HostDanmakuResponse {
        guard var components = URLComponents(string: endpoint.baseURL.absoluteString + HostRoutes.danmaku) else {
            throw HostClientError.transport("弹幕地址不合法")
        }
        var query: [URLQueryItem] = [URLQueryItem(name: "p", value: "\(max(1, page))")]
        if let id, !id.isEmpty { query.append(URLQueryItem(name: "id", value: id)) }
        if let cid, !cid.isEmpty { query.append(URLQueryItem(name: "cid", value: cid)) }
        if let bvid, !bvid.isEmpty { query.append(URLQueryItem(name: "bvid", value: bvid)) }
        if let link, !link.isEmpty { query.append(URLQueryItem(name: "url", value: link)) }
        components.queryItems = query
        guard let url = components.url else { throw HostClientError.transport("弹幕地址不合法") }
        var request = URLRequest(url: url)
        // 主机要去 B 站拉一趟，15 秒默认超时不够。
        request.timeoutInterval = 30
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await Self.perform(request)
        try Self.ensureSuccess(response, data: data)
        do {
            return try JSONDecoder().decode(HostDanmakuResponse.self, from: data)
        } catch {
            throw HostClientError.decoding(error.localizedDescription)
        }
    }

    // MARK: - 管道

    private func authorized(_ request: URLRequest) -> URLRequest {
        var copy = request
        if let token, !token.isEmpty {
            copy.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return copy
    }

    private func escape(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? value
    }

    private static func get<Response: Decodable>(endpoint: HostEndpoint,
                                                 path: String,
                                                 token: String?) async throws -> Response {
        guard let url = URL(string: endpoint.baseURL.absoluteString + path) else {
            throw HostClientError.transport("地址不合法")
        }
        var request = URLRequest(url: url)
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await perform(request)
        try ensureSuccess(response, data: data)
        do {
            return try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw HostClientError.decoding(error.localizedDescription)
        }
    }

    private static func post<Body: Encodable, Response: Decodable>(endpoint: HostEndpoint,
                                                                   path: String,
                                                                   body: Body,
                                                                   token: String?) async throws -> Response {
        guard let url = URL(string: endpoint.baseURL.absoluteString + path) else {
            throw HostClientError.transport("地址不合法")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONEncoder().encode(body)

        let (data, response) = try await perform(request)
        try ensureSuccess(response, data: data)
        do {
            return try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw HostClientError.decoding(error.localizedDescription)
        }
    }

    private static func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw HostClientError.transport("主机响应不是 HTTP")
            }
            return (data, http)
        } catch let error as HostClientError {
            throw error
        } catch {
            let host = request.url?.host ?? "主机"
            if let urlError = error as? URLError {
                switch urlError.code {
                case .timedOut:
                    throw HostClientError.transport("连不上 \(host)：主机一直没回应，可能正忙或网络不稳")
                case .cannotConnectToHost, .cannotFindHost, .networkConnectionLost, .notConnectedToInternet:
                    // 带上 URLError 码：连不上的原因里，跨网段被路由拦和自己填错地址是两回事，
                    // 只看一句「连不上」分不出来。
                    throw HostClientError.transport("连不上 \(host)：确认 Mac 开着「主机模式」，且这个地址在手机浏览器里能打开（错误 \(urlError.code.rawValue)）")
                default:
                    break
                }
            }
            throw HostClientError.transport("连不上 \(host)：\(error.localizedDescription)")
        }
    }

    /// 从文件上传：走 `uploadTask(with:fromFile:)`，原片不会整段进内存。
    private static func upload(_ request: URLRequest,
                               fromFile fileURL: URL) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await uploadSession.upload(for: request, fromFile: fileURL)
            guard let http = response as? HTTPURLResponse else {
                throw HostClientError.transport("主机响应不是 HTTP")
            }
            return (data, http)
        } catch let error as HostClientError {
            throw error
        } catch {
            throw HostClientError.transport("上传失败：\(error.localizedDescription)")
        }
    }

    private static func ensureSuccess(_ response: HTTPURLResponse, data: Data) throws {
        if (200..<300).contains(response.statusCode) { return }
        if response.statusCode == 401 { throw HostClientError.unauthorized }
        let text = String(decoding: data, as: UTF8.self)
        throw HostClientError.status(response.statusCode, text.isEmpty ? "无内容" : text)
    }
}