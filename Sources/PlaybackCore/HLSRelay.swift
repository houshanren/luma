import Foundation
import Darwin

/// 远端 HLS 的本机中转。
///
/// 为什么需要它：
/// - 影视站的 CDN 经常校验 UA / Referer，AVPlayer 自己发的请求带不上这些头；
/// - 系统开了 HTTP 代理（Clash 之类）时，AVPlayer 走 HTTP/2 会被部分 CDN 直接
///   `RST_STREAM`，播放器只报「网络连接中断」，同一地址用 URLSession 却能正常拉。
///
/// 做法：起一个只听 127.0.0.1 的小服务，AVPlayer 请求本机地址；服务用 URLSession
/// （显式关掉代理）去拉上游，播放列表里的分片 / 密钥 / 子列表全部改写成中转地址。
public final class HLSRelay {

    public static let localPath = "/p"

    private let headers: [String: String]
    /// 直连会话：显式关掉系统代理。
    private let directSession: URLSession
    /// 兜底会话：沿用系统代理（有些 CDN 反而只有代理能到）。
    private let systemSession: URLSession
    private let lock = NSLock()
    private var listenFD: Int32 = -1
    private var closingFD: Int32 = -1
    private(set) public var port: UInt16 = 0

    public init(headers: [String: String]) {
        self.headers = headers
        let configuration = URLSessionConfiguration.ephemeral
        // 空字典 = 不走任何代理；设为 nil 会继承系统代理，这正是要绕开的。
        configuration.connectionProxyDictionary = [:]
        configuration.timeoutIntervalForRequest = 25
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpShouldSetCookies = false
        self.directSession = URLSession(configuration: configuration)
        self.systemSession = URLSession(configuration: .ephemeral)
    }

    deinit {
        stop()
    }

    // MARK: - 对外

    /// 上游地址 → 本机地址；首次调用时才绑定端口。
    public func localURL(for upstream: URL) throws -> URL {
        let port = try ensureStarted()
        let token = Self.token(for: upstream.absoluteString)
        guard let url = URL(string: "http://127.0.0.1:\(port)\(Self.localPath)?u=\(token)") else {
            throw RelayError.invalidURL
        }
        return url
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

    public var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return listenFD >= 0
    }

    // MARK: - 播放列表改写

    /// 把播放列表里的每一行地址、以及 `URI="…"` 属性都换成中转地址。
    /// 相对地址按 `base` 解析；已经是中转地址的行保持原样。
    public static func rewritePlaylist(_ text: String,
                                       base: URL,
                                       localPrefix: String) -> String {
        var output: [String] = []
        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                output.append(line)
                continue
            }
            if trimmed.hasPrefix("#") {
                output.append(rewriteAttributes(in: line, base: base, localPrefix: localPrefix))
                continue
            }
            guard !trimmed.hasPrefix(localPrefix),
                  let absolute = URL(string: trimmed, relativeTo: base)?.absoluteURL else {
                output.append(line)
                continue
            }
            output.append(localPrefix + token(for: absolute.absoluteString))
        }
        return output.joined(separator: "\n")
    }

    /// 改写一行里的 `URI="…"`（KEY / MAP / 媒体源都会用到，一行可能有多个）。
    static func rewriteAttributes(in line: String, base: URL, localPrefix: String) -> String {
        let pattern = #"URI="([^"]*)""#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return line }
        let ns = line as NSString
        let matches = regex.matches(in: line, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return line }

        var result = ""
        var cursor = 0
        for match in matches {
            let gap = match.range.location - cursor
            if gap > 0 {
                result += ns.substring(with: NSRange(location: cursor, length: gap))
            }
            let raw = ns.substring(with: match.range(at: 1))
            if raw.hasPrefix(localPrefix) {
                result += ns.substring(with: match.range)
            } else if let absolute = URL(string: raw, relativeTo: base)?.absoluteURL {
                result += "URI=\"\(localPrefix)\(token(for: absolute.absoluteString))\""
            } else {
                result += ns.substring(with: match.range)
            }
            cursor = match.range.location + match.range.length
        }
        if cursor < ns.length {
            result += ns.substring(from: cursor)
        }
        return result
    }

    /// base64url（去掉 `=`），作为 `?u=` 的参数不会碰到转义问题。
    public static func token(for urlString: String) -> String {
        Data(urlString.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func upstream(forToken token: String) -> String? {
        var text = token
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while text.count % 4 != 0 { text += "=" }
        guard let data = Data(base64Encoded: text) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    // MARK: - 本机服务

    private func ensureStarted() throws -> UInt16 {
        lock.lock()
        defer { lock.unlock() }
        if listenFD >= 0 { return port }

        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw RelayError.startFailed }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, listen(fd, 16) == 0 else {
            close(fd)
            throw RelayError.startFailed
        }

        var actual = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &actual) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &length)
            }
        }
        port = UInt16(bigEndian: actual.sin_port)
        listenFD = fd
        Thread.detachNewThread { [weak self] in self?.acceptLoop() }
        return port
    }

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
        var timeout = timeval(tv_sec: 8, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout,
                   socklen_t(MemoryLayout<timeval>.size))
        var noPipe: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &noPipe,
                   socklen_t(MemoryLayout<Int32>.size))
        var sendTimeout = timeval(tv_sec: 30, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &sendTimeout,
                   socklen_t(MemoryLayout<timeval>.size))

        var request = Data()
        var buffer = [UInt8](repeating: 0, count: 8 * 1024)
        while request.range(of: Data("\r\n\r\n".utf8)) == nil {
            let count = buffer.withUnsafeMutableBytes { raw in
                Darwin.read(client, raw.baseAddress, raw.count)
            }
            guard count > 0 else { return }
            request.append(buffer, count: count)
            if request.count > 64 * 1024 { return }
        }
        let head = String(decoding: request, as: UTF8.self)
        let firstLine = head.components(separatedBy: "\r\n").first ?? ""
        let parts = firstLine.split(separator: " ")
        guard parts.count >= 2 else {
            sendResponse(client, status: "400 Bad Request", contentType: "text/plain",
                         body: Data(), headOnly: false)
            return
        }
        let method = String(parts[0]).uppercased()
        let target = String(parts[1])
        guard let components = URLComponents(string: "http://127.0.0.1" + target),
              components.path == Self.localPath,
              let raw = components.queryItems?.first(where: { $0.name == "u" })?.value,
              let upstreamString = Self.upstream(forToken: raw),
              let upstream = URL(string: upstreamString) else {
            sendResponse(client, status: "400 Bad Request", contentType: "text/plain",
                         body: Data("bad relay target".utf8), headOnly: method == "HEAD")
            return
        }

        switch fetch(upstream) {
        case .success(let payload):
            sendResponse(client, status: "200 OK", contentType: payload.contentType,
                         body: payload.body, headOnly: method == "HEAD")
        case .failure(let failure):
            sendResponse(client, status: "502 Bad Gateway", contentType: "text/plain",
                         body: Data(failure.message.utf8), headOnly: method == "HEAD")
        }
    }

    /// 先直连；直连失败再退回系统代理——两条路都试过才报错。
    private func fetch(_ upstream: URL) -> Result<RelayPayload, RelayFailure> {
        switch fetchOnce(upstream, session: directSession) {
        case .success(let payload):
            return .success(payload)
        case .failure(let error):
            switch fetchOnce(upstream, session: systemSession) {
            case .success(let payload): return .success(payload)
            case .failure: return .failure(error)
            }
        }
    }

    private func fetchOnce(_ upstream: URL, session: URLSession) -> Result<RelayPayload, RelayFailure> {
        var request = URLRequest(url: upstream)
        request.timeoutInterval = 25
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        if request.value(forHTTPHeaderField: "Accept") == nil {
            request.setValue("*/*", forHTTPHeaderField: "Accept")
        }

        let box = PayloadBox()
        let semaphore = DispatchSemaphore(value: 0)
        session.dataTask(with: request) { data, response, error in
            defer { semaphore.signal() }
            if let error {
                box.result = .failure(RelayFailure("上游请求失败：\(error.localizedDescription)"))
                return
            }
            guard let data, let http = response as? HTTPURLResponse else {
                box.result = .failure(RelayFailure("上游没有响应"))
                return
            }
            guard (200..<300).contains(http.statusCode) else {
                box.result = .failure(RelayFailure("上游返回 \(http.statusCode)"))
                return
            }
            let mime = http.mimeType?.lowercased() ?? ""
            let text = String(decoding: data.prefix(16), as: UTF8.self)
            let isPlaylist = upstream.path.lowercased().hasSuffix(".m3u8")
                || text.hasPrefix("#EXTM3U")
                || mime.contains("mpegurl")
            if isPlaylist, let content = String(data: data, encoding: .utf8) {
                let prefix = "http://127.0.0.1:\(self.port)\(Self.localPath)?u="
                // 上游可能 302 到别的域名：相对地址要按最终地址解析，不能按原始地址。
                let base = http.url ?? upstream
                let rewritten = Self.rewritePlaylist(content,
                                                     base: base,
                                                     localPrefix: prefix)
                box.result = .success(RelayPayload(contentType: "application/vnd.apple.mpegurl",
                                              body: Data(rewritten.utf8)))
            } else {
                box.result = .success(RelayPayload(contentType: mime.isEmpty ? "application/octet-stream" : mime,
                                              body: data))
            }
        }.resume()

        if semaphore.wait(timeout: .now() + 30) == .timedOut {
            return .failure(RelayFailure("上游请求超时"))
        }
        return box.result ?? .failure(RelayFailure("上游没有响应"))
    }

    private func sendResponse(_ client: Int32,
                              status: String,
                              contentType: String,
                              body: Data,
                              headOnly: Bool) {
        var header = "HTTP/1.1 \(status)\r\n"
        header += "Content-Type: \(contentType)\r\n"
        header += "Content-Length: \(body.count)\r\n"
        header += "Cache-Control: no-cache\r\n"
        header += "Access-Control-Allow-Origin: *\r\n"
        header += "Connection: close\r\n\r\n"
        var packet = Data(header.utf8)
        if !headOnly { packet.append(body) }
        packet.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let sent = Darwin.write(client,
                                        raw.baseAddress!.advanced(by: offset),
                                        raw.count - offset)
                guard sent > 0 else { return }
                offset += sent
            }
        }
    }
}

fileprivate struct RelayPayload {
    var contentType: String
    var body: Data
}

private final class PayloadBox: @unchecked Sendable {
    var result: Result<RelayPayload, RelayFailure>?
}

public enum RelayError: Error {
    case invalidURL
    case startFailed
}

private struct RelayFailure: Error {
    let message: String

    init(_ message: String) {
        self.message = message
    }
}