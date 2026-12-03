import Foundation
import Darwin

// MARK: - 主机 /v1 HTTP 服务基座
//
// 与 `PlaybackCore/LocalHLSServer` 同源：这里也用 BSD socket 而不是 NWListener，
// 因为 NWListener 在本机部分系统版本上创建会失败。
// 只实现 `/v1` 需要的最小子集：HTTP/1.1、Content-Length、JSON 响应、Connection: close。

public struct HostHTTPRequest {
    public let method: String
    public let path: String
    public let query: [String: String]
    public let headers: [String: String]
    public let body: Data
    /// 大文件上传（如 `/v1/imports`）：请求体已流式落盘，`body` 为空。
    /// 文件归服务端所有，处理完由接收线程删除。
    public let bodyFile: URL?
    /// 发起请求的对端 IP：审批卡用它告诉用户「是谁在敲门」。
    public let remoteAddress: String

    public init(method: String,
                path: String,
                query: [String: String],
                headers: [String: String],
                body: Data,
                bodyFile: URL? = nil,
                remoteAddress: String = "") {
        self.method = method
        self.path = path
        self.query = query
        self.headers = headers
        self.body = body
        self.bodyFile = bodyFile
        self.remoteAddress = remoteAddress
    }

    public func decodeBody<T: Decodable>(_ type: T.Type) -> T? {
        try? JSONDecoder().decode(type, from: body)
    }
}

public struct HostHTTPResponse {
    public var status: Int
    public var contentType: String
    public var body: Data
    /// 额外响应头（如 `Content-Range` / `Accept-Ranges`）。
    public var headers: [String: String]
    /// 非空时改为「按偏移读文件」：`/v1/asset`、`/v1/video` 用它在不整文件读入内存的前提下发片段。
    public var fileRange: (path: String, offset: Int64, length: Int64)?
    /// 非空时改为「把请求代理给上游」：BT 引擎的 Range 流端点用它在不缓冲整段的情况下转发，
    /// 状态码与 `Content-Range` / `Content-Type` 都按上游原样回给客户端。
    public var upstream: HostHTTPUpstream?

    public init(status: Int = 200,
                contentType: String = "application/json; charset=utf-8",
                body: Data = Data(),
                headers: [String: String] = [:],
                fileRange: (path: String, offset: Int64, length: Int64)? = nil,
                upstream: HostHTTPUpstream? = nil) {
        self.status = status
        self.contentType = contentType
        self.body = body
        self.headers = headers
        self.fileRange = fileRange
        self.upstream = upstream
    }

    /// 直接把客户端的请求转给上游：只补必要的请求头，响应头与正文完全透传。
    public static func proxy(_ upstream: HostHTTPUpstream) -> HostHTTPResponse {
        HostHTTPResponse(upstream: upstream)
    }

    public static func json<T: Encodable>(_ value: T, status: Int = 200) -> HostHTTPResponse {
        let data = (try? JSONEncoder().encode(value)) ?? Data()
        return HostHTTPResponse(status: status, body: data)
    }

    public static func error(_ status: Int, _ message: String) -> HostHTTPResponse {
        .json(HostErrorBody(error: message), status: status)
    }
}

public struct HostErrorBody: Codable {
    public let error: String
    public init(error: String) {
        self.error = error
    }
}

/// 由主机转发给上游的请求：BT 引擎的流端点需要按 Range 原样取字节。
public struct HostHTTPUpstream {
    public var url: URL
    public var headers: [String: String]

    public init(url: URL, headers: [String: String] = [:]) {
        self.url = url
        self.headers = headers
    }
}

public final class HostHTTPServer {

    public typealias Handler = (HostHTTPRequest) -> HostHTTPResponse

    private struct RouteKey: Hashable {
        let method: String
        let path: String
    }

    private let host: String
    private let requestedPort: UInt16
    private let lock = NSLock()
    private var routes: [RouteKey: Handler] = [:]
    /// 需要把请求体直接落盘的路径：上传几十 MB 的原片时不能整段读进内存。
    private var streamingPaths: Set<String> = []

    /// 令牌校验：返回 true 表示这次请求可以进路由。
    /// 为 nil 时不校验（开发主机不配对也能跑）。
    public var authenticator: ((HostHTTPRequest) -> Bool)?
    /// 每个请求完成后回调：路径、状态码、响应字节数。主机用它做菜单栏统计。
    /// 在服务线程上调用，接收方自己切队列。
    public var onServed: (@Sendable (String, Int, Int) -> Void)?
    /// 不需要令牌的路径，例如客户端配对前要先读的 `/v1/info` 与 `/v1/pair`。
    public var openPaths: Set<String> = []
    private var listenFD: Int32 = -1
    /// `stop()` 摘下的 fd 只由接收线程关闭，避免 fd 号被复用到别的 socket。
    private var closingFD: Int32 = -1
    public private(set) var port: UInt16 = 0

    /// - Parameters:
    ///   - host: `127.0.0.1` 只给本机；`0.0.0.0` 供局域网客户端访问。
    ///   - port: 0 表示随机端口。
    public init(host: String = "0.0.0.0", port: UInt16 = 0) {
        self.host = host
        self.requestedPort = port
    }

    deinit {
        stop()
    }

    public func route(_ method: String, _ path: String, handler: @escaping Handler) {
        lock.lock()
        routes[RouteKey(method: method.uppercased(), path: path)] = handler
        lock.unlock()
    }

    /// 让某个路径的请求体直接流式写入临时文件（处理完自动删除）。
    /// 用于原片上传：`Content-Length` 可能是几百 MB，不能先读进内存。
    public func enableStreaming(for path: String) {
        lock.lock()
        streamingPaths.insert(path)
        lock.unlock()
    }

    @discardableResult
    public func start() throws -> UInt16 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw HostHTTPError.socketUnavailable }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = requestedPort.bigEndian
        address.sin_addr.s_addr = inet_addr(host)
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, listen(fd, 32) == 0 else {
            close(fd)
            throw HostHTTPError.socketUnavailable
        }

        var actual = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &actual) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &length)
            }
        }
        port = UInt16(bigEndian: actual.sin_port)

        lock.lock()
        listenFD = fd
        lock.unlock()
        Thread.detachNewThread { [weak self] in self?.acceptLoop() }
        return port
    }

    public func stop() {
        lock.lock()
        let fd = listenFD
        listenFD = -1
        if fd >= 0 { closingFD = fd }
        lock.unlock()
        guard fd >= 0 else { return }
        shutdown(fd, SHUT_RDWR)
    }

    // MARK: - 接收

    private func acceptLoop() {
        defer { closeListenSocket() }
        while true {
            lock.lock()
            let fd = listenFD
            lock.unlock()
            guard fd >= 0 else { return }

            var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&descriptor, 1, 250)
            if ready < 0 {
                if errno == EINTR { continue }
                return
            }
            if ready == 0 { continue }
            if descriptor.revents & Int16(POLLNVAL) != 0 { return }

            lock.lock()
            let stillOpen = listenFD == fd
            lock.unlock()
            guard stillOpen else { return }

            let client = accept(fd, nil, nil)
            if client < 0 {
                if errno == EINTR { continue }
                return
            }
            let handler = self
            Thread.detachNewThread { handler.serve(client) }
        }
    }

    private func closeListenSocket() {
        lock.lock()
        var fd = listenFD
        listenFD = -1
        if fd < 0 {
            fd = closingFD
            closingFD = -1
        }
        lock.unlock()
        guard fd >= 0 else { return }
        close(fd)
    }

    private func serve(_ client: Int32) {
        defer { close(client) }

        var receiveTimeout = timeval(tv_sec: 10, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &receiveTimeout,
                   socklen_t(MemoryLayout<timeval>.size))
        var sendTimeout = timeval(tv_sec: 10, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &sendTimeout,
                   socklen_t(MemoryLayout<timeval>.size))
        // 客户端提前断开时没有 SO_NOSIGPIPE，下一次 write 会收到 SIGPIPE 直接杀进程。
        var noPipe: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &noPipe,
                   socklen_t(MemoryLayout<Int32>.size))

        guard let request = readRequest(client) else {
            write(HostHTTPResponse.error(400, "malformed request"), to: client)
            return
        }
        // 上传落盘的临时文件只服务这一次请求，处理完就删，避免堆积原片。
        defer {
            if let file = request.bodyFile {
                try? FileManager.default.removeItem(at: file)
            }
        }
        let response = handle(request)
        let proxied = write(response, to: client)
        let bytes = proxied ?? response.fileRange?.length ?? Int64(response.body.count)
        onServed?(request.path, response.status, Int(bytes))
    }

    private func readRequest(_ client: Int32) -> HostHTTPRequest? {
        var buffer = [UInt8](repeating: 0, count: 8 * 1024)
        var raw = Data()
        let separator = Data("\r\n\r\n".utf8)

        while raw.range(of: separator) == nil {
            let count = buffer.withUnsafeMutableBytes { pointer in
                Darwin.read(client, pointer.baseAddress, pointer.count)
            }
            guard count > 0 else { return nil }
            raw.append(buffer, count: count)
            if raw.count > 256 * 1024 { return nil }
        }

        guard let headerRange = raw.range(of: separator) else { return nil }
        let headerText = String(decoding: raw[..<headerRange.lowerBound], as: UTF8.self)
        var body = Data(raw[headerRange.upperBound...])

        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else { return nil }

        let method = String(parts[0]).uppercased()
        var target = String(parts[1])
        var query: [String: String] = [:]
        if let mark = target.firstIndex(of: "?") {
            let queryText = String(target[target.index(after: mark)...])
            target = String(target[..<mark])
            for pair in queryText.split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1)
                guard let name = kv.first else { continue }
                let value = kv.count > 1 ? String(kv[1]) : ""
                query[String(name)] = value.removingPercentEncoding ?? value
            }
        }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[name] = value
        }

        if let lengthText = headers["content-length"], let length = Int(lengthText), length > 0 {
            lock.lock()
            let streamsToFile = streamingPaths.contains(target)
            lock.unlock()

            if streamsToFile {
                // 原片上传：边读边写盘，内存里只留 8KB 缓冲。
                // 临时文件按 query 里的原始文件名保留扩展名，后面的入库管线靠它识别格式。
                let ext = Self.uploadExtension(name: query["name"],
                                               contentType: headers["content-type"])
                guard let file = Self.makeUploadFile(ext: ext),
                      let handle = try? FileHandle(forWritingTo: file) else { return nil }
                defer { try? handle.close() }
                if body.count > length { body = body.prefix(length) }
                if !body.isEmpty { try? handle.write(contentsOf: body) }
                var remaining = length - body.count
                body = Data()
                while remaining > 0 {
                    let count = buffer.withUnsafeMutableBytes { pointer in
                        Darwin.read(client, pointer.baseAddress, min(pointer.count, remaining))
                    }
                    guard count > 0 else {
                        try? FileManager.default.removeItem(at: file)
                        return nil
                    }
                    try? handle.write(contentsOf: Data(buffer[0..<count]))
                    remaining -= count
                }
                return HostHTTPRequest(method: method,
                                       path: target,
                                       query: query,
                                       headers: headers,
                                       body: Data(),
                                       bodyFile: file,
                                       remoteAddress: Self.peerAddress(client))
            }

            while body.count < length {
                let count = buffer.withUnsafeMutableBytes { pointer in
                    Darwin.read(client, pointer.baseAddress, pointer.count)
                }
                guard count > 0 else { return nil }
                body.append(buffer, count: count)
            }
            if body.count > length { body = body.prefix(length) }
        }

        return HostHTTPRequest(method: method,
                               path: target,
                               query: query,
                               headers: headers,
                               body: body,
                               remoteAddress: Self.peerAddress(client))
    }

    /// 上传临时文件的后缀：优先用原始文件名，缺失时按 Content-Type 兜底。
    private static func uploadExtension(name: String?, contentType: String?) -> String {
        if let name, !name.isEmpty {
            let ext = (name as NSString).pathExtension.lowercased()
            if !ext.isEmpty, ext.count <= 8,
               ext.allSatisfy({ $0.isLetter || $0.isNumber }) {
                return ext
            }
        }
        switch contentType?.lowercased() {
        case "image/heic", "image/heif": return "heic"
        case "image/jpeg": return "jpg"
        case "image/png": return "png"
        case "video/quicktime": return "mov"
        case "video/mp4": return "mp4"
        default: return "dat"
        }
    }

    private static func makeUploadFile(ext: String) -> URL? {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LumaUploads", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("upload-\(UUID().uuidString).\(ext)")
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { return nil }
        return url
    }

    /// 取对端 IPv4 文本；拿不到就回空串，审批卡会退回「局域网设备」。
    private static func peerAddress(_ client: Int32) -> String {
        var address = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let result = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getpeername(client, $0, &length)
            }
        }
        guard result == 0 else { return "" }
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                let ok = getnameinfo(sockaddrPointer,
                                     length,
                                     &host,
                                     socklen_t(host.count),
                                     nil, 0, NI_NUMERICHOST) == 0
                return ok ? String(cString: host) : ""
            }
        }
    }

    // MARK: - 分发与响应

    private func handle(_ request: HostHTTPRequest) -> HostHTTPResponse {
        lock.lock()
        let handler = routes[RouteKey(method: request.method, path: request.path)]
        let authenticator = self.authenticator
        let openPaths = self.openPaths
        lock.unlock()

        // 鉴权在路由之前：未持有令牌的请求连「路由是否存在」都不该知道。
        if let authenticator, !openPaths.contains(request.path) {
            guard authenticator(request) else {
                return .json(HostErrorBody(error: "unauthorized"), status: 401)
            }
        }

        guard let handler else {
            return .error(404, "no route for \(request.method) \(request.path)")
        }
        return handler(request)
    }

    /// 返回值为 nil 表示按普通响应写出；非 nil 时代理已完成，值是正文字节数。
    private func write(_ response: HostHTTPResponse, to client: Int32) -> Int64? {
        if let upstream = response.upstream {
            return HostUpstreamProxy.stream(upstream, to: client)
        }
        let contentLength = response.fileRange?.length ?? Int64(response.body.count)
        var head = "HTTP/1.1 \(response.status) \(Self.reason(for: response.status))\r\n"
        head += "Content-Type: \(response.contentType)\r\n"
        for (name, value) in response.headers.sorted(by: { $0.key < $1.key }) {
            head += "\(name): \(value)\r\n"
        }
        head += "Content-Length: \(contentLength)\r\n"
        head += "Connection: close\r\n\r\n"

        guard Self.send(Data(head.utf8), to: client) else { return nil }
        if let fileRange = response.fileRange {
            Self.send(file: fileRange, to: client)
        } else {
            _ = Self.send(response.body, to: client)
        }
        return nil
    }

    @discardableResult
    private static func send(_ data: Data, to client: Int32) -> Bool {
        guard !data.isEmpty else { return true }
        var complete = true
        data.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let sent = Darwin.write(client, raw.baseAddress!.advanced(by: offset), raw.count - offset)
                guard sent > 0 else {
                    complete = false
                    return
                }
                offset += sent
            }
        }
        return complete
    }

    /// 按 `offset / length` 分段读文件直接写 socket：整片原片不进内存。
    private static func send(file range: (path: String, offset: Int64, length: Int64), to client: Int32) {
        guard let handle = FileHandle(forReadingAtPath: range.path) else { return }
        defer { try? handle.close() }
        do {
            try handle.seek(toOffset: UInt64(max(0, range.offset)))
        } catch {
            return
        }
        var remaining = range.length
        while remaining > 0 {
            let chunkSize = Int(min(remaining, 256 * 1024))
            guard let chunk = try? handle.read(upToCount: chunkSize), !chunk.isEmpty else { return }
            guard send(chunk, to: client) else { return }
            remaining -= Int64(chunk.count)
        }
    }

    fileprivate static func reason(for status: Int) -> String {
        switch status {
        case 200: return "OK"
        case 206: return "Partial Content"
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        case 409: return "Conflict"
        case 429: return "Too Many Requests"
        case 500: return "Internal Server Error"
        default: return "Status"
        }
    }
}

public enum HostHTTPError: Error {
    case socketUnavailable
}

/// 把上游响应按原状态 / 原响应头 / 原正文转发给客户端。
/// 用途：BT 引擎的 Range 流端点不能先缓冲再回（可能是几十 GB），必须边收边写。
/// 上游若是 chunked，这里去掉 `Transfer-Encoding`，改用 `Connection: close` 划界。
private final class HostUpstreamProxy: NSObject, URLSessionDataDelegate {
    static func stream(_ upstream: HostHTTPUpstream, to client: Int32) -> Int64 {
        let proxy = HostUpstreamProxy(client: client)
        let configuration = URLSessionConfiguration.ephemeral
        // BT 的 Range 请求会阻塞到对应 piece 下载完成：冷门种子等几十秒是常态，
        // 30 秒会在真实场景里直接掐断。
        configuration.timeoutIntervalForRequest = 120
        configuration.timeoutIntervalForResource = 3600
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: configuration, delegate: proxy, delegateQueue: nil)
        proxy.session = session
        var request = URLRequest(url: upstream.url)
        for (name, value) in upstream.headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        let task = session.dataTask(with: request)
        proxy.task = task
        task.resume()
        // 等 piece 时上游会阻塞：上限给到 1 小时，超时则由 serve() 关连接。
        _ = proxy.done.wait(timeout: .now() + 3600)
        session.invalidateAndCancel()
        return proxy.written
    }

    private let client: Int32
    private let done = DispatchSemaphore(value: 0)
    private var finished = false
    private var written: Int64 = 0
    private var session: URLSession?
    private var task: URLSessionDataTask?

    init(client: Int32) {
        self.client = client
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            finish()
            return
        }
        var head = "HTTP/1.1 \(http.statusCode) \(HostHTTPServer.reason(for: http.statusCode))\r\n"
        for (rawName, rawValue) in http.allHeaderFields {
            let name = String(describing: rawName)
            let value = String(describing: rawValue)
            switch name.lowercased() {
            case "connection", "transfer-encoding", "keep-alive", "content-length":
                // Content-Length 单独处理：上游给了就带，没给就按 close 划界。
                if name.lowercased() == "content-length" {
                    head += "Content-Length: \(value)\r\n"
                }
            default:
                head += "\(name): \(value)\r\n"
            }
        }
        head += "Connection: close\r\n\r\n"
        guard write(Data(head.utf8)) else {
            completionHandler(.cancel)
            finish()
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard !finished else { return }
        written += Int64(data.count)
        _ = write(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        finish()
    }

    private func write(_ data: Data) -> Bool {
        guard !data.isEmpty else { return true }
        return data.withUnsafeBytes { raw -> Bool in
            var offset = 0
            while offset < raw.count {
                let sent = Darwin.write(client, raw.baseAddress!.advanced(by: offset), raw.count - offset)
                guard sent > 0 else { return false }
                offset += sent
            }
            return true
        }
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        done.signal()
    }
}