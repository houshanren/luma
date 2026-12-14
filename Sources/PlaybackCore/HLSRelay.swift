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
    /// 播放列表短缓存：点播列表不会变，缓存 4 秒；直播 / EVENT 列表每 2 秒更新，
    /// 缓存太久会把画面拖后。
    private let playlistLock = NSLock()
    /// 播放列表回源串行化：同一条列表同时只让一个请求出去，其余的等它落缓存。
    private let playlistFetchLock = NSLock()
    private var playlistCache: [String: (at: Date, payload: RelayPayload, ttl: TimeInterval)] = [:]
    private var listenFD: Int32 = -1
    private var closingFD: Int32 = -1
    private(set) public var port: UInt16 = 0

    // MARK: - 分片预取（对标 mpv / Infuse 的多连接读前缓存）

    /// 实测这条源：单连接 6 个 2 秒分片串行要 20.3 秒（0.59× 实时，必然卡）；
    /// 6 路并行只要 8.5 秒（1.4× 实时，还留 40% 余量）。所以用 6 路，
    /// 再多就是给源站无谓加压（8 路实测已几乎没有增益）。
    private static let prefetchConcurrency = 6
    /// 预取的目标前向时长：按分片实际时长换算成片数。
    ///
    /// 固定 10 片在两种源上都不合适：2 秒分片只有 20 秒（长片 5000+ 分片时略紧），
    /// 10.4 秒分片却是 104 秒（多拉 5 倍数据，白占带宽和内存）。
    private static let prefetchTargetSeconds = 24.0
    private static let prefetchDepthMin = 4
    private static let prefetchDepthMax = 12
    /// 短剧 / 短片：整条只有几分钟，用 24 秒窗口太保守。
    /// 实测一集 2–3 分钟的短剧，把预取放到 120 秒，切下一集、往回拖基本不用等。
    private static let shortClipSeconds = 600.0
    private static let shortClipPrefetchSeconds = 120.0
    private static let shortClipDepthMax = 80

    /// 分片缓存与预取状态共用一把锁。
    private let cacheLock = NSLock()
    private var segmentCache: [String: CachedSegment] = [:]
    /// FIFO 顺序：播放按分片顺序消费，先插入的通常已经在播放位置之后。
    private var segmentCacheOrder: [String] = []
    private var segmentCacheBytes = 0
    /// 96MB ≈ 150 个 600KB 分片，远超 10 个预取窗口，回退余量足够。
    private static let segmentCacheLimit = 96 * 1024 * 1024
    /// 媒体播放列表里的平均分片时长（秒）：预取窗口按秒换算，不按固定片数。
    /// 解析列表时更新，读取都在 `cacheLock` 内。
    private var segmentSeconds: Double = 2
    /// 点播列表的总时长（秒）：只有带 ENDLIST / VOD 标记的列表才算得准，
    /// 直播列表是滑动窗口，置 0 表示「不知道总长」。
    private var playlistSeconds: Double = 0
    /// 当前预取窗口片数：24 秒 ÷ 分片时长，限制在 4…12 片。
    /// 短片（≤10 分钟）放宽到 120 秒，覆盖大半集短剧。
    private var prefetchDepth: Int {
        let short = playlistSeconds > 0 && playlistSeconds <= Self.shortClipSeconds
        let target = short ? Self.shortClipPrefetchSeconds : Self.prefetchTargetSeconds
        let raw = Int((target / max(segmentSeconds, 0.5)).rounded(.up))
        let cap = short ? Self.shortClipDepthMax : Self.prefetchDepthMax
        return min(cap, max(Self.prefetchDepthMin, raw))
    }
    /// 媒体播放列表里的分片顺序：预取按它往后排。
    ///
    /// 必须按列表分开存：多码率源（missav 的 360p / 480p / 720p）会先后送来好几条
    /// 媒体列表，只记最后一条的话，播放器一换码率就查不到分片序号，预取整个停摆
    /// （实测只剩 1.5 秒缓冲、停滞 28 秒）。
    private var segmentOrders: [String: [String]] = [:]
    private var segmentIndex: [String: SegmentSlot] = [:]
    /// 某个分片属于哪条媒体列表、在列表里的第几片。
    private struct SegmentSlot {
        let playlist: String
        let index: Int
    }
    /// 已排进预取队列 / 正在下载的分片，避免同一地址重复拉。
    private var inFlightSegments: Set<String> = []
    private var segmentWaiters: [String: [DispatchSemaphore]] = [:]
    /// 当前播放位置对应的上游分片地址：预取窗口以它为基准。
    private var playheadKey: String?
    /// 首片还没交给播放器：这段时间只给首片一路连接，避免 6 路抢带宽拖慢起播。
    /// 首片送出后（或跳转后）就可以放心把窗口开满。
    private var firstSegmentPending = true
    /// 上一次交给播放器的分片序号：用来识别「拖到别处」，取消旧位置的预取。
    private var lastServedIndex: Int?
    private var lastServedPlaylist: String?
    /// 在途预取任务：跳转时可以直接 cancel，让新位置的请求不用排在旧分片后面。
    private let taskLock = NSLock()
    private var prefetchTasks: [String: URLSessionDataTask] = [:]
    private var closed = false
    /// 会话是否已经失效：任务创建要和 `invalidateAndCancel` 串行，见 stop()。
    private let lifecycleLock = NSLock()
    private var sessionsInvalidated = false

    /// 统一的任务创建入口：已停止时返回 nil，绝不向失效会话提交任务。
    private func startTask(_ session: URLSession,
                           _ request: URLRequest,
                           prepare: ((URLSessionDataTask) -> Void)? = nil,
                           handler: ((Data?, URLResponse?, Error?) -> Void)? = nil) -> URLSessionDataTask? {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }
        guard !sessionsInvalidated else { return nil }
        let task = handler.map { session.dataTask(with: request, completionHandler: $0) }
            ?? session.dataTask(with: request)
        prepare?(task)
        task.resume()
        return task
    }
    /// 播放调参用的轻量打点：设了 `LUMA_RELAY_DEBUG=1` 才输出，正常播放零开销。
    private static let debugEnabled = ProcessInfo.processInfo.environment["LUMA_RELAY_DEBUG"] == "1"

    private static func debugLog(_ text: @autoclosure () -> String) {
        guard debugEnabled else { return }
        NSLog("[Relay] %@", text())
    }

    /// 直连不通的主机：madou 的 dash 域名直连是黑洞（SYN 十几秒才超时），
    /// 只有系统代理能到。学到之后这条源的所有分片直接走代理，
    /// 否则每片都先白等一次超时，起播直接拖到几十秒（实测 25 秒 × 两轮请求头）。
    private let routingLock = NSLock()
    private var directBlockedHosts: Set<String> = []

    private func isDirectBlocked(_ host: String) -> Bool {
        guard !host.isEmpty else { return false }
        routingLock.lock()
        defer { routingLock.unlock() }
        return directBlockedHosts.contains(host)
    }

    private func markDirect(_ host: String, blocked: Bool) {
        guard !host.isEmpty else { return }
        routingLock.lock()
        if blocked { directBlockedHosts.insert(host) } else { directBlockedHosts.remove(host) }
        routingLock.unlock()
    }

    private let prefetchQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "luma.hls.prefetch"
        queue.qualityOfService = .userInitiated
        return queue
    }()

    /// 流式转发共用会话：以前每个分片都新建一个 URLSession，连接池和 TLS 会话
    /// 都复用不了，每片都要重新握手；这里按 task id 把回调路由给各自的转发器。
    private let streamHub = StreamHub()
    private let directStreamSession: URLSession
    private let systemStreamSession: URLSession
    /// 分片预取专用会话池：一个并发槽一条会话。
    ///
    /// URLSession 对同一主机默认复用**一条** HTTP/2 连接，6 路分片全挤在这条连接上，
    /// 被 Cloudflare 的连接级流控卡到 ~250KB/s（实测 6 片 24 秒内容要 9.4 秒）；
    /// 同样的 6 片用 6 个 curl（各开一条 TCP）只要 5.7 秒。所以每个槽单独一条会话，
    /// 6 路就是 6 条连接，预取速度和并行度才真正对得上。
    private let prefetchDirectSessions: [URLSession]
    private let prefetchSystemSessions: [URLSession]
    private let slotLock = NSLock()
    private var nextSlot = 0

    public init(headers: [String: String]) {
        self.headers = headers
        let configuration = URLSessionConfiguration.ephemeral
        // 空字典 = 不走任何代理；设为 nil 会继承系统代理，这正是要绕开的。
        configuration.connectionProxyDictionary = [:]
        configuration.timeoutIntervalForRequest = 25
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpShouldSetCookies = false
        // 预取要多路并发：每路一条连接，实测单连接吃不满源站带宽。
        configuration.httpMaximumConnectionsPerHost = 8
        self.directSession = URLSession(configuration: configuration)
        let systemConfiguration = URLSessionConfiguration.ephemeral
        systemConfiguration.httpMaximumConnectionsPerHost = 8
        self.systemSession = URLSession(configuration: systemConfiguration)
        self.directStreamSession = URLSession(configuration: configuration,
                                              delegate: streamHub,
                                              delegateQueue: nil)
        self.systemStreamSession = URLSession(configuration: systemConfiguration,
                                              delegate: streamHub,
                                              delegateQueue: nil)
        self.prefetchDirectSessions = (0..<Self.prefetchConcurrency).map { _ in
            URLSession(configuration: configuration)
        }
        self.prefetchSystemSessions = (0..<Self.prefetchConcurrency).map { _ in
            URLSession(configuration: systemConfiguration)
        }
        prefetchQueue.maxConcurrentOperationCount = Self.prefetchConcurrency
    }

    deinit {
        stop()
    }

    // MARK: - 对外

    /// 上游地址 → 本机地址；首次调用时才绑定端口。
    public func localURL(for upstream: URL) throws -> URL {
        let port = try ensureStarted()
        let token = Self.token(for: upstream.absoluteString)
        guard let url = URL(string: "http://127.0.0.1:\(port)\(Self.localPath)?u=\(token)"
                + Self.extensionSuffix(for: upstream)) else {
            throw RelayError.invalidURL
        }
        prewarm(upstream)
        return url
    }

    /// 提前把播放列表拉下来。
    ///
    /// 播放器拿到中转地址后还要自己请求一次列表：两小时片源的媒体列表有
    /// 300–600KB、一次要 1–3 秒（实测 341KB 列表 1.16s，595KB 列表 2.8s），
    /// 这段时间画面只能黑着。这里在交付地址的同时就开始拉，列表进缓存、
    /// 分片顺序登记好、首片预取也跟着开跑，播放器来要时直接命中。
    /// 拉失败不影响播放：播放器的请求会照常回源。
    private func prewarm(_ upstream: URL) {
        guard Self.looksLikePlaylist(upstream) else { return }
        prefetchQueue.addOperation { [weak self] in
            guard let self, !self.isClosed else { return }
            guard case .success(let payload) = self.fetchPlaylist(upstream) else { return }
            // 主列表（多码率）只是清单：顺着第一条子列表再拉一层，
            // 才是播放器真正会用到的分片列表。
            guard let text = String(data: payload.body, encoding: .utf8) else { return }
            guard text.contains("#EXT-X-STREAM-INF"),
                  // 必须按「任意换行符」切：CRLF 在 Swift 里是一个字符（\r\n），
                  // 用 split(separator: "\n") 切不开，整行会被当成以 # 开头的标签而跳过。
                  let first = text.split(whereSeparator: \.isNewline)
                      .map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) })
                      .first(where: { !$0.isEmpty && !$0.hasPrefix("#") }),
                  let variant = Self.upstream(forLocalLine: first, base: upstream) else { return }
            _ = self.fetchPlaylist(variant)
        }
    }

    private var isClosed: Bool {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return closed
    }

    /// 把列表里的一行地址还原成上游地址；已经是中转地址就拆出原始地址。
    private static func upstream(forLocalLine line: String, base: URL) -> URL? {
        if line.contains(localPath + "?u=") {
            guard let components = URLComponents(string: line),
                  let raw = components.queryItems?.first(where: { $0.name == "u" })?.value,
                  let original = upstream(forToken: raw) else { return nil }
            return URL(string: original)
        }
        return URL(string: line, relativeTo: base)?.absoluteURL
    }

    public func stop() {
        cacheLock.lock()
        closed = true
        segmentCache.removeAll(keepingCapacity: false)
        segmentOrders.removeAll(keepingCapacity: false)
        segmentIndex.removeAll(keepingCapacity: false)
        inFlightSegments.removeAll(keepingCapacity: false)
        let waiters = segmentWaiters.values.flatMap { $0 }
        segmentWaiters.removeAll(keepingCapacity: false)
        segmentCacheOrder.removeAll(keepingCapacity: false)
        segmentCacheBytes = 0
        playheadKey = nil
        cacheLock.unlock()
        prefetchQueue.cancelAllOperations()
        cancelActivePrefetches()
        for waiter in waiters { waiter.signal() }
        streamHub.cancelAll()
        // 任务创建与 invalidate 必须在同一把锁里：stop() 之后播放器仍可能再发一两个分片请求，
        // 落到已失效的会话上 URLSession 会抛 `Task created in a session that has been invalidated`
        // （NSGenericException，Swift 接不住，真机直接闪退）。
        lifecycleLock.lock()
        sessionsInvalidated = true
        directStreamSession.invalidateAndCancel()
        systemStreamSession.invalidateAndCancel()
        directSession.invalidateAndCancel()
        systemSession.invalidateAndCancel()
        for session in prefetchDirectSessions { session.invalidateAndCancel() }
        for session in prefetchSystemSessions { session.invalidateAndCancel() }
        lifecycleLock.unlock()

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
            // 必须同时去掉 \r：不少源站用 CRLF，只 trim .whitespaces 会把 \r 留在地址里，
            // 改写成中转地址后就变成 `...m3u8%0D`，播放器请求直接 502。
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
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
            output.append(localPrefix + token(for: absolute.absoluteString)
                          + extensionSuffix(for: absolute))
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
                result += "URI=\"\(localPrefix)\(token(for: absolute.absoluteString))"
                    + "\(extensionSuffix(for: absolute))\""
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

    /// 中转地址末尾补一个假扩展名（`&e=.ts`），只为过 ffmpeg 的扩展名白名单。
    ///
    /// ffmpeg 7/8 的 HLS 解复用器会按**地址字符串**里的扩展名拦分片
    /// （"Filename extension … blocked for security reasons"），而中转地址是
    /// `/p?u=<token>` 这种没有扩展名的形式；`-allowed_extensions ALL` 在 8.0 上
    /// 不再生效，所以把真实扩展名作为参数补在末尾。服务端只认 `u`，多余参数直接忽略；
    /// 这个后缀只是给地址字符串用的，不会改变实际请求内容。
    static func extensionSuffix(for url: URL) -> String {
        let allowed: Set<String> = ["m3u8", "ts", "m4s", "mp4", "m4a", "aac", "mp3", "vtt", "key"]
        let ext = url.pathExtension.lowercased()
        return "&e=." + (allowed.contains(ext) ? ext : "ts")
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

        // 播放列表要改写字幕 / 分片地址，只能整份取回；分片与密钥边下边发，
        // 不要等整段落盘再回给播放器——2 秒分片有 600KB+，源站单连接 ~113KB/s，
        // 等整段落盘就是 5 秒以上的首字节延迟，播放器只能一直转圈。
        if Self.looksLikePlaylist(upstream) {
            switch fetchPlaylist(upstream) {
            case .success(let payload):
                Self.debugLog("列表 \(upstream.lastPathComponent) \(payload.body.count)B")
                sendResponse(client, status: "200 OK", contentType: payload.contentType,
                             body: payload.body, headOnly: method == "HEAD")
            case .failure(let failure):
                sendResponse(client, status: "502 Bad Gateway", contentType: "text/plain",
                             body: Data(failure.message.utf8), headOnly: method == "HEAD")
            }
        } else {
            serveSegment(client, upstream, method: method)
        }
    }

    // MARK: - 分片缓存与预取

    /// 分片优先从预取缓存回；缓存没有且正在预取就等它，否则沿用流式转发。
    /// AVPlayer 必须拿到一整个分片才能解码，所以「先下完整片再回」不会推迟出画面，
    /// 却能让后续分片命中缓存，不再受单连接 ~113KB/s 的限制。
    private func serveSegment(_ client: Int32, _ upstream: URL, method: String) {
        let key = upstream.absoluteString
        var jumped = false
        cacheLock.lock()
        playheadKey = key
        let depth = prefetchDepth
        if let slot = segmentIndex[key] {
            // 只有同一条列表里的序号差才算「拖到别处」：换码率时序号会从 0 重新数。
            if lastServedPlaylist == slot.playlist, let last = lastServedIndex,
               abs(slot.index - last) > depth {
                jumped = true
            }
            lastServedIndex = slot.index
            lastServedPlaylist = slot.playlist
        }
        // 拖到别处：目标片还没下来，先只开一路拉它，其余连接等它完成再补满。
        // 否则 6 路一起从新位置往后拉，播放器等的那一片反而排在队尾（长片拖动最明显）。
        if jumped { firstSegmentPending = true }
        cacheLock.unlock()
        // 拖到别的位置：旧位置的预取已经没用了，还会占住 6 条连接让新位置排队。
        // 只取消离新位置超过预取窗口的任务，新位置附近的保留。
        if jumped, let slot = segmentIndex[key] {
            cancelStalePrefetches(around: slot)
            schedulePrefetchWindow(includeCurrent: true, limit: 1)
        } else {
            schedulePrefetchWindow()
        }

        if let cached = cachedSegment(key) {
            Self.debugLog("命中 \(upstream.lastPathComponent) \(cached.data.count)B")
            cacheLock.lock()
            firstSegmentPending = false
            cacheLock.unlock()
            sendResponse(client, status: "200 OK", contentType: cached.contentType,
                         body: cached.data, headOnly: method == "HEAD")
            if jumped { schedulePrefetchWindow() }
            return
        }
        // 未命中也不要另开一条流式连接：拖动的瞬间播放器会一次要好几个分片，
        // 每个都直连就会把源站连接数打爆（实测 8 路直接流 + 6 路预取后整源掉速）。
        // 统一排进同一个预取池，最多 6 条连接，谁先到先回。
        ensurePrefetching(key)
        let waitStarted = Date()
        if let data = waitForPrefetched(key, timeout: 10) {
            Self.debugLog("等预取 \(upstream.lastPathComponent) "
                + "\(Int(Date().timeIntervalSince(waitStarted) * 1000))ms")
            cacheLock.lock()
            firstSegmentPending = false
            cacheLock.unlock()
            sendResponse(client, status: "200 OK",
                         contentType: Self.contentType(for: upstream, data: data),
                         body: data, headOnly: method == "HEAD")
            if jumped { schedulePrefetchWindow() }
            return
        }
        Self.debugLog("流式 \(upstream.lastPathComponent)")
        stream(client, upstream, method: method)
    }

    /// 只把这一片排进预取池，不另开连接；已经在队列里就直接复用。
    private func ensurePrefetching(_ key: String) {
        var shouldStart = false
        cacheLock.lock()
        if !closed, segmentCache[key] == nil, !inFlightSegments.contains(key) {
            inFlightSegments.insert(key)
            shouldStart = true
        }
        cacheLock.unlock()
        if shouldStart { enqueuePrefetch(key) }
    }

    private func cachedSegment(_ key: String) -> CachedSegment? {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return segmentCache[key]
    }

    /// 等正在预取的分片落缓存。只有确实在预取时才等，否则立刻走流式转发。
    private func waitForPrefetched(_ key: String, timeout: TimeInterval) -> Data? {
        cacheLock.lock()
        if let cached = segmentCache[key] {
            cacheLock.unlock()
            return cached.data
        }
        guard inFlightSegments.contains(key), !closed else {
            cacheLock.unlock()
            return nil
        }
        let semaphore = DispatchSemaphore(value: 0)
        segmentWaiters[key, default: []].append(semaphore)
        cacheLock.unlock()
        _ = semaphore.wait(timeout: .now() + timeout)
        cacheLock.lock()
        let cached = segmentCache[key]
        if var list = segmentWaiters[key], let index = list.firstIndex(where: { $0 === semaphore }) {
            list.remove(at: index)
            segmentWaiters[key] = list.isEmpty ? nil : list
        }
        cacheLock.unlock()
        return cached?.data
    }

    /// 把播放头后面的分片排进预取队列：并发窗口没满时才补，完成一个补一个。
    /// `limit` 用来做「首片优先」：播放列表刚到、播放器还没拿到第一片时，
    /// 只开一路把当前片拉下来，其余连接等它完成后再开——否则 6 路一起抢带宽，
    /// 第一片反而要等 7 秒（实测），起播被无谓拖慢。
    private func schedulePrefetchWindow(includeCurrent: Bool = false, limit: Int? = nil) {
        var starts: [String] = []
        cacheLock.lock()
        guard !closed, let head = playheadKey, let slot = segmentIndex[head],
              let order = segmentOrders[slot.playlist] else {
            cacheLock.unlock()
            return
        }
        // 起播阶段当前片还在下载：先别加新连接，把带宽留给它。
        // 首片送出后不再限制，拖动后要尽快把后面几片并行拉起来。
        if firstSegmentPending, inFlightSegments.contains(head) {
            cacheLock.unlock()
            return
        }
        let first = includeCurrent ? slot.index : slot.index + 1
        let upper = min(order.count, slot.index + 1 + prefetchDepth)
        var slots = min(Self.prefetchConcurrency, limit ?? Self.prefetchConcurrency)
            - inFlightSegments.count
        var cursor = first
        while cursor < upper, slots > 0 {
            let next = order[cursor]
            cursor += 1
            if segmentCache[next] != nil || inFlightSegments.contains(next) { continue }
            inFlightSegments.insert(next)
            starts.append(next)
            slots -= 1
        }
        cacheLock.unlock()
        for key in starts { enqueuePrefetch(key) }
    }

    private func enqueuePrefetch(_ key: String) {
        guard let url = URL(string: key) else { return }
        slotLock.lock()
        let slot = nextSlot % Self.prefetchConcurrency
        nextSlot += 1
        slotLock.unlock()
        prefetchQueue.addOperation { [weak self] in
            guard let self else { return }
            // 停止时 download 里的会话会被 invalidate，任务立刻以错误返回；
            // 这里不需要额外判断取消，只要别把结果再写进缓存。
            let started = Date()
            let data = self.download(url, key: key, slot: slot)
            if let data {
                Self.debugLog("预取 \(key.split(separator: "/").last ?? "") \(data.count)B "
                    + "\(Int(Date().timeIntervalSince(started) * 1000))ms")
            }
            self.cacheLock.lock()
            self.inFlightSegments.remove(key)
            if let data, !self.closed { self.storeSegmentLocked(key, data: data) }
            let waiters = self.segmentWaiters.removeValue(forKey: key) ?? []
            self.cacheLock.unlock()
            for waiter in waiters { waiter.signal() }
            if data != nil { self.schedulePrefetchWindow() }
        }
    }

    private func storeSegmentLocked(_ key: String, data: Data) {
        guard segmentCache[key] == nil else { return }
        segmentCache[key] = CachedSegment(data: data,
                                          contentType: Self.contentType(for: URL(string: key), data: data))
        segmentCacheOrder.append(key)
        segmentCacheBytes += data.count
        while segmentCacheBytes > Self.segmentCacheLimit, let oldest = segmentCacheOrder.first {
            segmentCacheOrder.removeFirst()
            if let removed = segmentCache.removeValue(forKey: oldest) {
                segmentCacheBytes -= removed.data.count
            }
        }
    }

    /// 预取走会话池：一个并发槽一条会话，HTTP/2 才不会把 6 路分片复用到同一条连接上。
    ///
    /// 直连失败过一次的主机后续只走系统代理：madou 这类源直连是黑洞，
    /// 每片都先白等 8 秒的话，一集 10 分钟片要白等好几分钟。
    private func download(_ url: URL, key: String, slot: Int) -> Data? {
        let host = url.host ?? ""
        let skipDirect = isDirectBlocked(host)
        var attempts: [(session: URLSession, direct: Bool)] = []
        if !skipDirect { attempts.append((prefetchDirectSessions[slot], true)) }
        attempts.append((prefetchSystemSessions[slot], false))
        for (attemptIndex, attempt) in attempts.enumerated() {
            variantLoop: for (variantIndex, variant) in headerVariants.enumerated() {
                let started = Date()
                let outcome = fetchData(makeRequest(url, headers: variant),
                                        session: attempt.session, timeout: 8, key: key)
                if let data = outcome.data {
                    if attempt.direct { markDirect(host, blocked: false) }
                    Self.debugLog("下载 \(url.lastPathComponent) 线路#\(attemptIndex) "
                        + "请求头#\(variantIndex) \(Int(Date().timeIntervalSince(started) * 1000))ms")
                    return data
                }
                // 只有传输层失败才判定直连不可达；403 / 404 是站点策略，换线路也没用。
                if attempt.direct, outcome.transportFailed {
                    markDirect(host, blocked: true)
                    break variantLoop
                }
                Self.debugLog("失败 \(url.lastPathComponent) 线路#\(attemptIndex) "
                    + "请求头#\(variantIndex) \(Int(Date().timeIntervalSince(started) * 1000))ms")
            }
        }
        return nil
    }

    /// 一次分片下载的结果：`transportFailed` 区分「线路不通」和「站点拒绝」。
    private struct FetchOutcome {
        var data: Data?
        var transportFailed = false
    }

    private func fetchData(_ request: URLRequest,
                           session: URLSession,
                           timeout: TimeInterval,
                           key: String) -> FetchOutcome {
        let box = DataBox()
        let state = OutcomeState()
        let semaphore = DispatchSemaphore(value: 0)
        guard let task = startTask(session, request, prepare: { [weak self] task in
            self?.taskLock.lock()
            self?.prefetchTasks[key] = task
            self?.taskLock.unlock()
        }, handler: { data, response, error in
            defer { semaphore.signal() }
            if error != nil { state.transport = true }
            guard error == nil,
                  let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  let data, !data.isEmpty else { return }
            box.data = data
        }) else { return FetchOutcome(data: nil, transportFailed: true) }
        if semaphore.wait(timeout: .now() + timeout) == .timedOut {
            task.cancel()
            removePrefetchTask(key)
            return FetchOutcome(data: nil, transportFailed: true)
        }
        removePrefetchTask(key)
        return FetchOutcome(data: box.data, transportFailed: state.transport)
    }

    private func removePrefetchTask(_ key: String) {
        taskLock.lock()
        prefetchTasks.removeValue(forKey: key)
        taskLock.unlock()
    }

    /// 拖动到别处后，取消距离新播放位置超过预取窗口的分片：释放连接，避免新位置排队。
    private func cancelStalePrefetches(around slot: SegmentSlot) {
        taskLock.lock()
        let snapshot = prefetchTasks
        taskLock.unlock()
        var canceled: [String] = []
        var waitersToSignal: [DispatchSemaphore] = []
        cacheLock.lock()
        for key in snapshot.keys {
            // 只清理同一条媒体列表里的分片：别的码率本来就该在换码率时保留几片。
            guard let keySlot = segmentIndex[key], keySlot.playlist == slot.playlist,
                  abs(keySlot.index - slot.index) > prefetchDepth else { continue }
            inFlightSegments.remove(key)
            if let list = segmentWaiters.removeValue(forKey: key) { waitersToSignal += list }
            canceled.append(key)
        }
        cacheLock.unlock()
        taskLock.lock()
        for key in canceled {
            prefetchTasks[key]?.cancel()
            prefetchTasks.removeValue(forKey: key)
        }
        taskLock.unlock()
        for waiter in waitersToSignal { waiter.signal() }
    }

    /// 停止时取消所有在途预取，让阻塞的下载线程立刻返回。
    private func cancelActivePrefetches() {
        taskLock.lock()
        let tasks = Array(prefetchTasks.values)
        prefetchTasks.removeAll(keepingCapacity: true)
        taskLock.unlock()
        for task in tasks { task.cancel() }
        cacheLock.lock()
        inFlightSegments.removeAll(keepingCapacity: true)
        let waiters = segmentWaiters.values.flatMap { $0 }
        segmentWaiters.removeAll(keepingCapacity: true)
        cacheLock.unlock()
        for waiter in waiters { waiter.signal() }
    }

    /// 媒体播放列表里的分片顺序记下来，并立刻预热第一批分片。
    /// 主播放列表（#EXT-X-STREAM-INF）只是码率清单，不能拿它的行当分片。
    private func registerMediaPlaylist(_ text: String, base: URL) {
        guard text.contains("#EXTINF") else { return }
        guard !text.contains("#EXT-X-STREAM-INF") else { return }
        // 字节区间分片是同一个文件的不同区间：按整文件预取只会重复拉同一份数据。
        guard !text.contains("#EXT-X-BYTERANGE") else { return }

        var segments: [String] = []
        var seen = Set<String>()
        var totalSeconds = 0.0
        var infoCount = 0
        // CRLF 在 Swift 里是一个字符（\r\n），用 split(separator: "\n") 切不开：
        // 分片地址会粘在上一条 #EXTINF 后面被整行跳过，导致这条源完全没有预取。
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("#EXTINF:") {
                let raw = trimmed.dropFirst("#EXTINF:".count).split(separator: ",").first ?? ""
                if let value = Double(raw.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    totalSeconds += value
                    infoCount += 1
                }
                continue
            }
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { continue }
            guard let absolute = URL(string: trimmed, relativeTo: base)?.absoluteURL else { continue }
            let key = absolute.absoluteString
            if seen.insert(key).inserted { segments.append(key) }
        }
        guard !segments.isEmpty else { return }

        cacheLock.lock()
        if infoCount > 0 {
            // 预取窗口按秒算：2 秒分片和 10 秒分片要用不同的片数。
            segmentSeconds = min(12, max(0.5, totalSeconds / Double(infoCount)))
        }
        // 只有点播列表的总时长可信；直播是滚动窗口，不能让预取窗口被它带偏。
        let isVOD = text.contains("#EXT-X-ENDLIST") || text.contains("#EXT-X-PLAYLIST-TYPE:VOD")
        playlistSeconds = isVOD ? totalSeconds : 0
        let playlistKey = base.absoluteString
        if segmentOrders[playlistKey] != segments {
            // 只保留最近几条列表（多码率最多 4～5 条），换码率时旧列表继续可用。
            if segmentOrders.count > 6 { segmentOrders.removeAll(keepingCapacity: true) }
            segmentOrders[playlistKey] = segments
            for (offset, key) in segments.enumerated() {
                segmentIndex[key] = SegmentSlot(playlist: playlistKey, index: offset)
            }
            // 起播前的第一份列表才需要「首片优先」；播放中换码率别把并发窗口收回去。
            if playheadKey == nil { firstSegmentPending = true }
        }
        // 播放头已经落在别的码率列表里时不要被抢走：换码率由播放器的请求来驱动。
        if let head = playheadKey, segmentIndex[head] != nil {
            // 播放头还在已登记的列表里：保持位置不变。
        } else {
            playheadKey = segments.first
        }
        cacheLock.unlock()
        // 首片只开一路，尽快出画面；它完成后会自动补满并发窗口。
        schedulePrefetchWindow(includeCurrent: true, limit: 1)
    }

    /// 按分片后缀给出 Content-Type：缓存只存字节，回给播放器时要还原正确的类型。
    private static func contentType(for url: URL?) -> String {
        switch url?.pathExtension.lowercased() ?? "" {
        case "ts": return "video/mp2t"
        case "m4s", "mp4", "m4v": return "video/mp4"
        case "aac", "m4a": return "audio/mp4"
        case "vtt", "webvtt": return "text/vtt"
        case "key": return "application/octet-stream"
        default: return "application/octet-stream"
        }
    }

    /// 有分片字节时按魔数校正类型：surrit（missav）把 TS 分片命名成 `.jpeg`，
    /// 只按后缀会回 `application/octet-stream`，播放器会反复重取首片。
    private static func contentType(for url: URL?, data: Data) -> String {
        if data.count > 8 {
            if data[data.startIndex] == 0x47 { return "video/mp2t" }
            if data[data.startIndex] == 0xFF, data[data.startIndex + 1] == 0xD8 {
                return "image/jpeg"
            }
            if data[data.startIndex + 4..<data.startIndex + 8] == Data("ftyp".utf8) {
                return "video/mp4"
            }
        }
        return contentType(for: url)
    }

    /// 播放列表按地址缓存：这条源的主播放列表 687KB，播放器每次刷新都重下要 5 秒。
    /// 点播（ENDLIST / PLAYLIST-TYPE:VOD）不会变，按分钟级缓存——以前只缓存 8 秒，
    /// 片长两小时、列表 595KB 的源起播要 20 秒，全是同一条列表被反复重下；
    /// 直播列表随时更新，只能用半秒缓存。
    private func fetchPlaylist(_ upstream: URL) -> Result<RelayPayload, RelayFailure> {
        let key = upstream.absoluteString
        playlistLock.lock()
        if let cached = playlistCache[key], Date().timeIntervalSince(cached.at) < cached.ttl {
            playlistLock.unlock()
            return .success(cached.payload)
        }
        playlistLock.unlock()
        // 同一条列表并发请求只回源一次：播放器起播瞬间会连发两三个列表请求，
        // 每个都去拉 595KB 的列表，等于给源站加压又拖慢自己。
        playlistFetchLock.lock()
        defer { playlistFetchLock.unlock() }
        playlistLock.lock()
        if let cached = playlistCache[key], Date().timeIntervalSince(cached.at) < cached.ttl {
            playlistLock.unlock()
            return .success(cached.payload)
        }
        playlistLock.unlock()
        let result = fetch(upstream)
        if case .success(let payload) = result {
            // 这条源的点播列表也有 1MB、要拉 3.5 秒；没有 ENDLIST 但声明了 VOD 同样可以缓存。
            let isVOD = payload.body.range(of: Data("#EXT-X-ENDLIST".utf8)) != nil
                || payload.body.range(of: Data("#EXT-X-PLAYLIST-TYPE:VOD".utf8)) != nil
            // 点播列表一旦拿到就永久缓存（本次播放期间）：madou 的地址带 100 秒 JWT，
            // 列表过期后再回源只会拿到 404「您没有权限」，两小时的片子播到第 5 分钟就断。
            // 分片地址本身不需要 token，留着首份列表反而能一直播下去。
            let ttl: TimeInterval = isVOD ? .infinity : 0.5
            playlistLock.lock()
            if playlistCache.count > 16 { playlistCache.removeAll(keepingCapacity: true) }
            playlistCache[key] = (Date(), payload, ttl)
            playlistLock.unlock()
        }
        return result
    }

    private static func looksLikePlaylist(_ url: URL) -> Bool {
        url.path.lowercased().hasSuffix(".m3u8")
            || (url.query?.lowercased().contains("m3u8") ?? false)
    }

    /// 分片流式转发：响应头一到就回给播放器，之后逐块转写，首字节延迟从秒级降到毫秒级。
    private func stream(_ client: Int32, _ upstream: URL, method: String) {
        // 有些 CDN 会拒绝站点 Referer（直接 RST / 403），去掉 Referer 反而能过；
        // 另一些必须带。按「带 → 不带」的组合都试一遍，任一路写出数据就停。
        var sessions: [URLSession] = []
        if !isDirectBlocked(upstream.host ?? "") { sessions.append(directStreamSession) }
        sessions.append(systemStreamSession)
        for session in sessions {
            for variant in headerVariants {
                if streamOnce(client, upstream, method: method, session: session, headers: variant) {
                    return
                }
            }
        }
        sendResponse(client, status: "502 Bad Gateway", contentType: "text/plain",
                     body: Data("上游不可用".utf8), headOnly: method == "HEAD")
    }

    private func streamOnce(_ client: Int32,
                            _ upstream: URL,
                            method: String,
                            session: URLSession,
                            headers: [String: String]) -> Bool {
        let forwarder = StreamForwarder(client: client, method: method, headers: headers)
        let request = makeRequest(upstream, headers: headers)
        guard let task = startTask(session, request, prepare: { [weak self] task in
            self?.streamHub.register(forwarder, for: task)
        }) else { return false }
        forwarder.wait()
        streamHub.unregister(task)
        return forwarder.sentAnything
    }

    /// 先直连；直连失败再退回系统代理——两条路都试过才报错。
    ///
    /// 直连只给 5 秒：有的站（madou 的 dash 域名）直连是黑洞，SYN 一直不回来，
    /// 等满 25 秒才切代理，用户看到的就是黑屏 20 多秒。健康的源出列表只要 0.3–3 秒，
    /// 5 秒足够分辨；超时后这条主机会被记住，后面的分片直接走代理。
    /// 代理那一轮仍给满 25 秒，因为部分 CDN 出列表本身就要 3–5 秒。
    private func fetch(_ upstream: URL) -> Result<RelayPayload, RelayFailure> {
        var lastError: RelayFailure?
        let host = upstream.host ?? ""
        var routes: [(session: URLSession, timeout: TimeInterval)] = []
        if !isDirectBlocked(host) { routes.append((directSession, 5.0)) }
        routes.append((systemSession, 25.0))
        for (routeIndex, route) in routes.enumerated() {
            variantLoop: for variant in headerVariants {
                switch fetchOnce(upstream, session: route.session, headers: variant,
                                 timeout: route.timeout) {
                case .success(let payload):
                    // 直连能出列表就记下来：同一个主机的分片也大概率直连可用。
                    if routeIndex == 0, isDirectBlocked(host) { markDirect(host, blocked: false) }
                    return .success(payload)
                case .failure(let error):
                    lastError = error
                    // 超时 / 连不上：这条线路已经废了，别再拿第二个请求头白等一轮。
                    if routeIndex == 0, error.transport {
                        markDirect(host, blocked: true)
                        break variantLoop
                    }
                }
            }
        }
        return .failure(lastError ?? RelayFailure("上游不可用"))
    }

    /// 构造上游请求；headers 由调用方按「带 / 不带 Referer」两种组合传入。
    private func makeRequest(_ upstream: URL, headers: [String: String]) -> URLRequest {
        var request = URLRequest(url: upstream)
        request.timeoutInterval = 25
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        if request.value(forHTTPHeaderField: "Accept") == nil {
            request.setValue("*/*", forHTTPHeaderField: "Accept")
        }
        return request
    }

    /// 去掉容易被 CDN 拒绝的 Referer / Origin 后的请求头。
    private var relaxedHeaders: [String: String] {
        headers.filter { key, _ in
            key.caseInsensitiveCompare("Referer") != .orderedSame
                && key.caseInsensitiveCompare("Origin") != .orderedSame
        }
    }

    /// 先带完整请求头，失败再试去掉 Referer / Origin；只有确实存在这类头时才多试一轮。
    private var headerVariants: [[String: String]] {
        let relaxed = relaxedHeaders
        return relaxed.count == headers.count ? [headers] : [headers, relaxed]
    }

    private func fetchOnce(_ upstream: URL,
                           session: URLSession,
                           headers: [String: String],
                           timeout: TimeInterval = 25) -> Result<RelayPayload, RelayFailure> {
        var request = makeRequest(upstream, headers: headers)
        request.timeoutInterval = timeout

        let box = PayloadBox()
        let semaphore = DispatchSemaphore(value: 0)
        guard let _ = startTask(session, request, handler: { data, response, error in
            defer { semaphore.signal() }
            if let error {
                box.result = .failure(RelayFailure("上游请求失败：\(error.localizedDescription)",
                                                  transport: true))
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
                // 媒体播放列表是分片的唯一可靠顺序来源：拿到就立刻开始多路预取，
                // 不要等播放器一个个来要（单连接 113KB/s 追不上 322KB/s 的码率）。
                self.registerMediaPlaylist(content, base: base)
                box.result = .success(RelayPayload(contentType: "application/vnd.apple.mpegurl",
                                              body: Data(rewritten.utf8)))
            } else {
                box.result = .success(RelayPayload(contentType: mime.isEmpty ? "application/octet-stream" : mime,
                                              body: data))
            }
        }) else { return .failure(RelayFailure("中转已停止")) }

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

private struct CachedSegment {
    var data: Data
    var contentType: String
}

/// 流式会话的共享委托：按 task id 把回调路由给各自的分片转发器。
/// 以前每个分片都新建一个 URLSession（连委托一起），连接池和 TLS 会话都复用不了，
/// 每片都要重新握手；共享会话之后分片之间能复用同一条上游连接。
private final class StreamHub: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var forwarders: [Int: StreamForwarder] = [:]

    func register(_ forwarder: StreamForwarder, for task: URLSessionTask) {
        lock.lock()
        forwarders[task.taskIdentifier] = forwarder
        lock.unlock()
    }

    func unregister(_ task: URLSessionTask) {
        lock.lock()
        forwarders.removeValue(forKey: task.taskIdentifier)
        lock.unlock()
    }

    /// 换片 / 停止时把所有在途转发标记作废，让阻塞的转发线程立刻返回。
    func cancelAll() {
        lock.lock()
        let all = Array(forwarders.values)
        forwarders.removeAll()
        lock.unlock()
        for forwarder in all { forwarder.abort() }
    }

    private func forwarder(for task: URLSessionTask) -> StreamForwarder? {
        lock.lock()
        defer { lock.unlock() }
        return forwarders[task.taskIdentifier]
    }

    func urlSession(_ session: URLSession,
                    dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let forwarder = forwarder(for: dataTask) else {
            completionHandler(.cancel)
            return
        }
        forwarder.handle(response: response, completionHandler: completionHandler)
    }

    func urlSession(_ session: URLSession,
                    dataTask: URLSessionDataTask,
                    didReceive data: Data) {
        forwarder(for: dataTask)?.handle(data: data)
    }

    func urlSession(_ session: URLSession,
                    task: URLSessionTask,
                    didCompleteWithError error: Error?) {
        forwarder(for: task)?.handleComplete()
    }

    /// 302 到别的域名时 URLSession 会丢掉自定义头，这里补回去（Referer / UA 校验的源必需）。
    func urlSession(_ session: URLSession,
                    task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        var redirected = request
        if let headers = forwarder(for: task)?.headers {
            for (key, value) in headers {
                redirected.setValue(value, forHTTPHeaderField: key)
            }
        }
        completionHandler(redirected)
    }
}

/// 把上游响应边收边写回本机客户端。
/// 以前是「整段落盘再回复」，600KB 的分片要 5 秒才出第一个字节，播放器只能一直转圈；
/// 边下边发之后，播放器拿到的节奏和直连源站一样。
private final class StreamForwarder: @unchecked Sendable {
    let headers: [String: String]
    private let client: Int32
    private let method: String
    private let done = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var headerSent = false
    private var finished = false
    private var aborted = false
    private var sent = false

    init(client: Int32, method: String, headers: [String: String]) {
        self.client = client
        self.method = method
        self.headers = headers
    }

    var sentAnything: Bool {
        lock.lock()
        defer { lock.unlock() }
        return sent
    }

    func wait() { done.wait() }

    func handle(response: URLResponse,
                completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard !isAborted,
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            // 交回上层换另一条会话重试；这里不写任何字节。
            completionHandler(.cancel)
            return
        }
        let type = http.mimeType ?? "application/octet-stream"
        var header = "HTTP/1.1 200 OK\r\nContent-Type: \(type)\r\n"
        if http.expectedContentLength >= 0 {
            header += "Content-Length: \(http.expectedContentLength)\r\n"
        }
        header += "Accept-Ranges: bytes\r\n"
        header += "Cache-Control: no-cache\r\n"
        header += "Access-Control-Allow-Origin: *\r\n"
        header += "Connection: close\r\n\r\n"
        write(Data(header.utf8))
        lock.lock()
        headerSent = true
        sent = true
        lock.unlock()
        completionHandler(method == "HEAD" ? .cancel : .allow)
    }

    func handle(data: Data) {
        lock.lock()
        let ready = headerSent && !aborted
        lock.unlock()
        guard ready else { return }
        write(data)
    }

    func handleComplete() {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        lock.unlock()
        done.signal()
    }

    /// 停止时唤醒所有阻塞在 wait() 上的线程，并禁止后续写入已关闭的客户端。
    func abort() {
        lock.lock()
        aborted = true
        let wasFinished = finished
        finished = true
        lock.unlock()
        if !wasFinished { done.signal() }
    }

    private var isAborted: Bool {
        lock.lock()
        defer { lock.unlock() }
        return aborted
    }

    private func write(_ data: Data) {
        guard !data.isEmpty else { return }
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var offset = 0
            while offset < raw.count {
                let sent = Darwin.write(client, base.advanced(by: offset), raw.count - offset)
                guard sent > 0 else { return }
                offset += sent
            }
        }
    }
}

private final class PayloadBox: @unchecked Sendable {
    var result: Result<RelayPayload, RelayFailure>?
}

private final class DataBox: @unchecked Sendable {
    var data: Data?
}

/// 下载回调与等待线程之间传「是不是传输层失败」。
private final class OutcomeState: @unchecked Sendable {
    var transport = false
}

public enum RelayError: Error {
    case invalidURL
    case startFailed
}

private struct RelayFailure: Error {
    let message: String
    /// 传输层失败（超时 / 连不上 / DNS）：只有这类失败才说明「这条线路不通」；
    /// 403 / 404 是站点策略，换代理也不会变。
    var transport = false

    init(_ message: String, transport: Bool = false) {
        self.message = message
        self.transport = transport
    }
}