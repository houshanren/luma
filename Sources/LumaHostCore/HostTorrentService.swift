import Darwin
import Foundation

#if os(macOS)

// MARK: - rqbit 引擎
//
// 主机侧内嵌一个 rqbit 进程：它负责 DHT / tracker / piece 选择，
// 并把种子文件暴露成标准 Range HTTP 端点。播放层拿到的仍然只是一个"可 Range 读取的地址"，
// 与网盘直链走同一条 RemoteRangeSource → ffmpeg → HLS 链路。
//
// 进程模型与内置 ffmpeg 一致：二进制由 App 注入，主机负责起停与转发；
// 客户端（iPhone / iPad）只通过 /v1 拿流，不感知 BT。

public struct HostTorrentFile: Codable, Sendable, Equatable {
    public var index: Int
    public var name: String
    public var length: Int64
    public var isVideo: Bool
    /// 引擎是否勾选了这个文件（多文件种子默认只勾视频与字幕）。
    public var included: Bool?
}

public struct HostTorrentItem: Codable, Sendable, Equatable {
    public var id: Int
    public var infoHash: String
    public var name: String
    public var progressBytes: Int64
    public var totalBytes: Int64
    public var finished: Bool
    public var downloadSpeed: String?
    public var peers: Int?
    /// rqbit 原样返回的状态：`live` / `paused` / `initializing`。
    public var state: String?
    public var files: [HostTorrentFile]
    /// 实际落盘目录（设置过自定义保存位置时与默认目录不同）。
    public var outputFolder: String?
    /// 数值化下载速度：用来算 ETA 与速度曲线。
    public var downloadBytesPerSecond: Double?
    /// 上传读数（做种 / 边下边播时其它人从你这里取片）。
    public var uploadSpeed: String?
    public var uploadedBytes: Int64?
    /// 引擎报的错误（磁盘写满、路径不可写等）；nil 表示正常。
    public var errorMessage: String?

    /// 默认播放入口：体积最大的视频文件。种子里的 nfo / 样张 / 字幕不参与。
    public var primaryVideoFile: HostTorrentFile? {
        files.filter(\.isVideo).max(by: { $0.length < $1.length })
    }

    /// 剩余时间（秒）：只有正在下载、速度已知时才有意义。
    public var etaSeconds: Int? {
        guard !finished, totalBytes > progressBytes,
              let speed = downloadBytesPerSecond, speed > 1 else { return nil }
        return Int(Double(totalBytes - progressBytes) / speed)
    }
}

public enum HostTorrentError: Error, LocalizedError {
    case engineMissing(String)
    case engineUnavailable(String)
    case api(String)
    case metadataTimeout

    public var errorDescription: String? {
        switch self {
        case .engineMissing(let path): return "BT 引擎不存在：\(path)"
        case .engineUnavailable(let reason): return "BT 引擎启动失败：\(reason)"
        case .api(let message): return "BT 引擎返回错误：\(message)"
        case .metadataTimeout: return "种子元数据超时（磁力可能没有可用 peer）"
        }
    }
}

public final class HostTorrentEngine {
    /// rqbit 只监听回环：客户端经主机 /v1 转发，不直接连引擎。
    public private(set) var apiBase: URL
    public private(set) var port: UInt16 = 0

    private let binary: URL
    private let downloadDirectory: URL
    private let sessionDirectory: URL
    private let log: (String) -> Void
    private var process: Process?
    private let lock = NSLock()

    /// 新种子的落盘目录；nil = 引擎启动时指定的默认目录。
    /// 通过 rqbit 的 `output_folder` 参数逐条传入，只影响之后新加的任务。
    public var outputFolder: URL?

    /// 进程内唯一实例：主机 `/v1` 与磁力播放共用同一个 rqbit。
    /// 两个实例会抢同一份 Downloads / Session（互相覆盖 .part 与持久化文件），
    /// 也会让进度、做种状态各算各的。
    private static let sharedLock = NSLock()
    private static var sharedInstance: HostTorrentEngine?

    public static func shared(binary: URL,
                              downloadDirectory: URL,
                              sessionDirectory: URL,
                              log: @escaping (String) -> Void = { _ in }) -> HostTorrentEngine {
        sharedLock.lock()
        defer { sharedLock.unlock() }
        if let sharedInstance { return sharedInstance }
        let engine = HostTorrentEngine(binary: binary,
                                       downloadDirectory: downloadDirectory,
                                       sessionDirectory: sessionDirectory,
                                       log: log)
        sharedInstance = engine
        return engine
    }

    /// 已经在跑的共享实例；没有就返回 nil（用于「只暂停、不顺手拉起引擎」的场景）。
    public static var currentlyRunning: HostTorrentEngine? {
        sharedLock.lock()
        defer { sharedLock.unlock() }
        guard let sharedInstance, sharedInstance.isRunning else { return nil }
        return sharedInstance
    }

    public init(binary: URL,
                downloadDirectory: URL,
                sessionDirectory: URL,
                port: UInt16 = 0,
                log: @escaping (String) -> Void = { _ in }) {
        self.binary = binary
        self.downloadDirectory = downloadDirectory
        self.sessionDirectory = sessionDirectory
        self.port = port
        self.apiBase = URL(string: "http://127.0.0.1:\(port)")!
        self.log = log
    }

    public var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return process?.isRunning == true
    }

    public func start() throws {
        guard FileManager.default.isExecutableFile(atPath: binary.path) else {
            throw HostTorrentError.engineMissing(binary.path)
        }
        if isRunning { return }
        try? FileManager.default.createDirectory(at: downloadDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: sessionDirectory, withIntermediateDirectories: true)
        // 强杀 App（点崩溃、`build.sh preview` 重启）不会走到 stop()：上一次的子进程会留在后台，
        // 和新实例抢同一份 Downloads。启动前按 pidfile 收掉自己留下的那个。
        terminateStaleProcess()
        if port == 0 { port = Self.freePort() }
        apiBase = URL(string: "http://127.0.0.1:\(port)")!

        let process = Process()
        process.executableURL = binary
        // 对等连接端口也要错开：同一台机器上可能还跑着用户的 BT 客户端，
        // rqbit 默认 4240 被占用时会直接起不来。
        let peerPort = Self.freePort()
        process.arguments = [
            "-v", "warn",
            "--http-api-listen-addr", "127.0.0.1:\(port)",
            "--listen-port", "\(peerPort)",
            // 公网 tracker 通常给 1800 秒的重连间隔；peer 掉线后要等半小时才会再找到人。
            // 磁力播放是「随点随看」，把刷新压到 2 分钟，弱 swarm 下恢复得快得多。
            "-i", "120s",
            // DHT 的 UDP 端口会写进持久化文件；同一台机器起第二个实例（或用户的 BT 客户端占着旧端口）
            // 会直接 bind 失败。不持久化路由表，每次重新选端口。
            "--disable-dht-persistence",
            "server", "start", downloadDirectory.path,
            "--persistence-location", sessionDirectory.path
        ]
        // 引擎日志不参与播放诊断：写进独立文件，主 App 日志只留起停事实。
        let logURL = sessionDirectory.appendingPathComponent("rqbit.log")
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        if let handle = try? FileHandle(forWritingTo: logURL) {
            process.standardOutput = handle
            process.standardError = handle
        }
        process.terminationHandler = { [weak self] terminated in
            self?.log("BT 引擎退出 status=\(terminated.terminationStatus)")
        }
        do {
            try process.run()
        } catch {
            throw HostTorrentError.engineUnavailable(error.localizedDescription)
        }
        lock.lock()
        self.process = process
        lock.unlock()
        writePID(process.processIdentifier)
        log("BT 引擎启动 127.0.0.1:\(port)")

        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            // 只探监听是否就绪：此时还没有种子，不必逐个取快照（每个快照要两次 HTTP）。
            if (try? call("/torrents", timeout: 2)) != nil { return }
            Thread.sleep(forTimeInterval: 0.05)
        }
        throw HostTorrentError.engineUnavailable("15 秒内没有监听 \(port)")
    }

    public func stop() {
        lock.lock()
        let process = self.process
        self.process = nil
        lock.unlock()
        guard let process, process.isRunning else { return }
        process.terminate()
        process.waitUntilExit()
        try? FileManager.default.removeItem(at: pidFileURL)
        log("BT 引擎已停止")
    }

    // MARK: - 残留进程

    private var pidFileURL: URL { sessionDirectory.appendingPathComponent("rqbit.pid") }

    private func writePID(_ pid: Int32) {
        try? "\(pid)".write(to: pidFileURL, atomically: true, encoding: .utf8)
    }

    /// 只收自己记下的那个进程：先核对可执行文件确实是 rqbit，再发 SIGTERM。
    /// 用户自己装的 rqbit / 其它 App 的实例不在这个 pidfile 里，不会被误杀。
    private func terminateStaleProcess() {
        guard let text = try? String(contentsOf: pidFileURL, encoding: .utf8),
              let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)),
              pid > 0, pid != getpid() else { return }
        var path = [CChar](repeating: 0, count: Int(PATH_MAX))
        let length = proc_pidpath(pid, &path, UInt32(path.count))
        guard length > 0,
              URL(fileURLWithPath: String(cString: path)).lastPathComponent == "rqbit" else {
            try? FileManager.default.removeItem(at: pidFileURL)
            return
        }
        kill(pid, SIGTERM)
        for _ in 0..<10 where kill(pid, 0) == 0 {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if kill(pid, 0) == 0 { kill(pid, SIGKILL) }
        try? FileManager.default.removeItem(at: pidFileURL)
    }

    // MARK: - 种子

    public func addTorrentFile(_ url: URL) throws -> HostTorrentItem {
        try addTorrent(data: Data(contentsOf: url))
    }

    /// 直接给种子字节：搜索结果的 `.torrent` 地址由调用方先取回，再交给引擎。
    public func addTorrent(data: Data) throws -> HostTorrentItem {
        // overwrite=true：同一个种子再添加一次（比如暂停后重播、或缓存被清理后重下）时，
        // 磁盘上还留着同名文件，不带这个参数引擎会直接 400。
        let response = try call(addTorrentPath,
                                method: "POST",
                                body: data,
                                contentType: "application/x-bittorrent",
                                timeout: 30)
        let id = try Self.torrentID(from: response)
        return try selectVideos(in: try waitForMetadata(id: id))
    }

    public func addMagnet(_ magnet: String) throws -> HostTorrentItem {
        try prepare(id: queueMagnet(magnet))
    }

    /// 只把磁力交给引擎，不等元数据，立刻返回任务 id。
    ///
    /// 等元数据最长要 45 秒（磁力没有 peer 时一直等不到），界面不能一直没反应：
    /// 「加入任务」先入队立刻回话，需要播放时再单独等元数据。
    public func queueMagnet(_ magnet: String) throws -> Int {
        let response = try call(addTorrentPath,
                                method: "POST",
                                body: Data(magnet.utf8),
                                // 不显式声明 text/plain：rqbit 的添加接口按表单语义解析正文，
                                // 带这个头会被当成表单字段缺失而拒绝。
                                contentType: nil,
                                // 等元数据的时间上限：有 peer 的种子通常一两秒就回来
                                //（实测热门种子 0.5s），完全没 peer 的磁力不该让界面干等半分钟。
                                timeout: 15)
        return try Self.torrentID(from: response)
    }

    /// 等元数据到位、只勾选视频文件。`queueMagnet` 之后调用。
    public func prepare(id: Int) throws -> HostTorrentItem {
        try selectVideos(in: try waitForMetadata(id: id))
    }

    /// 添加种子的地址：设置了保存位置时带上 rqbit 的 `output_folder`。
    private var addTorrentPath: String {
        var path = "/torrents?list_only=false&overwrite=true"
        guard let folder = outputFolder else { return path }
        let allowed = CharacterSet.urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=?#+"))
        guard let encoded = folder.path.addingPercentEncoding(withAllowedCharacters: allowed) else {
            return path
        }
        return path + "&output_folder=\(encoded)"
    }

    public func items() throws -> [HostTorrentItem] {
        let data = try call("/torrents", timeout: 10)
        let listed = try JSONDecoder().decode(ListResponse.self, from: data)
        return listed.torrents.compactMap { try? snapshot(id: $0.id) }
    }

    public func snapshot(id: Int) throws -> HostTorrentItem {
        let details = try JSONDecoder().decode(DetailsResponse.self, from: call("/torrents/\(id)", timeout: 10))
        let statsData = try? call("/torrents/\(id)/stats/v1", timeout: 10)
        var stats: StatsResponse?
        if let statsData {
            do {
                stats = try JSONDecoder().decode(StatsResponse.self, from: statsData)
            } catch {
                log("BT stats 解析失败：\(error)")
            }
        } else {
            log("BT stats 请求失败 id=\(id)")
        }
        return HostTorrentItem(id: details.id,
                               infoHash: details.infoHash,
                               name: details.name,
                               progressBytes: stats?.progressBytes ?? 0,
                               totalBytes: stats?.totalBytes ?? details.files.reduce(0) { $0 + $1.length },
                               finished: stats?.finished ?? false,
                               downloadSpeed: stats?.live?.downloadSpeed?.humanReadable,
                               peers: stats?.live?.snapshot?.peerStats?.live,
                               state: stats?.state,
                               files: details.files.enumerated().map { index, file in
                                   HostTorrentFile(index: index,
                                                   name: file.name,
                                                   length: file.length,
                                                   isVideo: Self.videoExtensions.contains(
                                                       (file.name as NSString).pathExtension.lowercased()),
                                                   included: file.included)
                               },
                               outputFolder: details.outputFolder,
                               downloadBytesPerSecond: stats?.live?.downloadSpeed?.bytesPerSecond,
                               uploadSpeed: stats?.live?.uploadSpeed?.humanReadable,
                               uploadedBytes: stats?.uploadedBytes,
                               errorMessage: stats?.error)
    }

    public func startTorrent(id: Int) throws { _ = try call("/torrents/\(id)/start", method: "POST", timeout: 10) }
    public func pauseTorrent(id: Int) throws { _ = try call("/torrents/\(id)/pause", method: "POST", timeout: 10) }
    /// 忘掉种子（保留已下载文件）。rqbit 只提供 POST /torrents/{id}/forget，DELETE 会 405。
    public func forget(id: Int) throws { _ = try call("/torrents/\(id)/forget", method: "POST", timeout: 10) }

    /// 全局限速（字节/秒）；nil = 不限。rqbit 会对之后的分片调度立即生效。
    public func setSpeedLimit(downloadBytesPerSecond: Int64?,
                              uploadBytesPerSecond: Int64? = nil) throws {
        let payload: [String: Any] = [
            "download_bps": downloadBytesPerSecond.map { $0 as Any } ?? NSNull(),
            "upload_bps": uploadBytesPerSecond.map { $0 as Any } ?? NSNull()
        ]
        let body = try JSONSerialization.data(withJSONObject: payload)
        _ = try call("/torrents/limits",
                     method: "POST",
                     body: body,
                     contentType: "application/json",
                     timeout: 10)
    }

    /// 下载根目录：缓存清理据此定位每个种子的落盘位置。
    public var downloadsDirectory: URL { downloadDirectory }

    public func streamURL(id: Int, file: Int) -> URL {
        URL(string: "/torrents/\(id)/stream/\(file)", relativeTo: apiBase)?.absoluteURL ?? apiBase
    }

    /// 判断地址是不是本机 BT 引擎的流端点：播放层据此开启「起步预读」，
    /// 其它远端源（网盘 / 直链）不受影响。
    public static func isStreamURL(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased(),
              host == "127.0.0.1" || host == "localhost" || host == "::1" else { return false }
        let parts = url.path.split(separator: "/")
        return parts.count >= 4 && parts[0] == "torrents" && parts[2] == "stream"
    }

    // MARK: - 元数据

    /// 多文件种子只勾选视频：样张 / nfo / 外挂字幕不占带宽，进度也按视频统计。
    /// 单文件种子与「整包都是视频」的种子不额外发请求。
    private func selectVideos(in item: HostTorrentItem) throws -> HostTorrentItem {
        let videos = item.files.filter(\.isVideo)
        guard item.files.count > 1, !videos.isEmpty, videos.count < item.files.count else {
            return item
        }
        let indices = videos.map(\.index)
        let body = try JSONSerialization.data(withJSONObject: ["only_files": indices])
        _ = try call("/torrents/\(item.id)/update_only_files",
                     method: "POST", body: body,
                     contentType: "application/json", timeout: 10)
        log("BT 只选视频 \(indices.count)/\(item.files.count) 个文件 id=\(item.id)")
        return (try? snapshot(id: item.id)) ?? item
    }

    /// 磁力加进来时 details 往往还是空的：等 files 出现再交给播放层，
    /// 否则界面会拿不到文件列表、也不知道该播哪一个。
    private func waitForMetadata(id: Int) throws -> HostTorrentItem {
        let deadline = Date().addingTimeInterval(45)
        while Date() < deadline {
            // 轮询只读 details（一次请求）；stats 慢一步，留到拿到元数据后再取一次快照。
            if let detailsData = try? call("/torrents/\(id)", timeout: 5),
               let details = try? JSONDecoder().decode(DetailsResponse.self, from: detailsData),
               !details.files.isEmpty,
               let item = try? snapshot(id: id) {
                return item
            }
            Thread.sleep(forTimeInterval: 0.15)
        }
        throw HostTorrentError.metadataTimeout
    }

    private static func torrentID(from data: Data) throws -> Int {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = object["id"] as? Int else {
            throw HostTorrentError.api(String(decoding: data.prefix(200), as: UTF8.self))
        }
        return id
    }

    // MARK: - HTTP

    private func call(_ path: String,
                      method: String = "GET",
                      body: Data? = nil,
                      contentType: String? = nil,
                      timeout: TimeInterval) throws -> Data {
        guard let url = URL(string: path, relativeTo: apiBase)?.absoluteURL else {
            throw HostTorrentError.api("非法路径 \(path)")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        if let body {
            request.httpBody = body
            if let contentType { request.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        }
        let semaphore = DispatchSemaphore(value: 0)
        var result: Result<Data, Error> = .failure(HostTorrentError.api("没有响应"))
        let task = URLSession.shared.dataTask(with: request) { data, response, error in
            if let error {
                result = .failure(error)
            } else if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                let text = data.map { String(decoding: $0.prefix(300), as: UTF8.self) } ?? ""
                result = .failure(HostTorrentError.api("HTTP \(http.statusCode) \(text)"))
            } else {
                result = .success(data ?? Data())
            }
            semaphore.signal()
        }
        task.resume()
        _ = semaphore.wait(timeout: .now() + timeout + 5)
        return try result.get()
    }

    /// 起引擎前先占一个空闲端口，避免与 rqbit 默认 3030 或用户其它服务冲突。
    private static func freePort() -> UInt16 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return 0 }
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else { return 0 }
        var actual = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &actual) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
        }
        return UInt16(bigEndian: actual.sin_port)
    }

    private static let videoExtensions: Set<String> = [
        "mp4", "m4v", "mov", "mkv", "webm", "avi", "ts", "m2ts", "mts", "flv", "wmv", "mpg", "mpeg"
    ]

    // MARK: - 响应模型

    private struct ListResponse: Decodable {
        struct Item: Decodable { var id: Int }
        var torrents: [Item]
    }

    private struct DetailsResponse: Decodable {
        struct File: Decodable {
            var name: String
            var length: Int64
            var included: Bool?
        }
        var id: Int
        var infoHash: String
        var name: String
        var files: [File]
        var outputFolder: String?

        enum CodingKeys: String, CodingKey {
            case id, name, files
            case infoHash = "info_hash"
            case outputFolder = "output_folder"
        }
    }

    private struct StatsResponse: Decodable {
        struct Live: Decodable {
            struct Speed: Decodable {
                var humanReadable: String
                /// rqbit 的 MB/s 读数：用来算 ETA 与速度曲线。
                var mbps: Double?
                enum CodingKeys: String, CodingKey { case humanReadable = "human_readable", mbps }

                var bytesPerSecond: Double? { mbps.map { $0 * 1_000_000 } }
            }
            struct Snapshot: Decodable {
                struct PeerStats: Decodable { var live: Int? }
                var peerStats: PeerStats?
            }
            var downloadSpeed: Speed?
            var uploadSpeed: Speed?
            var snapshot: Snapshot?
            enum CodingKeys: String, CodingKey {
                case downloadSpeed = "download_speed"
                case uploadSpeed = "upload_speed"
                case snapshot
            }
        }
        /// `initializing` / `live` / `paused`。
        var state: String?
        var progressBytes: Int64
        var totalBytes: Int64
        var finished: Bool
        var uploadedBytes: Int64?
        var error: String?
        var live: Live?
        enum CodingKeys: String, CodingKey {
            case progressBytes = "progress_bytes"
            case totalBytes = "total_bytes"
            case uploadedBytes = "uploaded_bytes"
            case state, finished, live, error
        }
    }
}

// MARK: - /v1 路由

public final class HostTorrentService {
    public static let listPath = "/v1/torrents"
    public static let controlPath = "/v1/torrent/control"
    public static let streamPath = "/v1/torrent/stream"
    public static let searchPath = "/v1/torrent/search"
    public static let sourcesPath = "/v1/torrent/sources"

    private let engine: HostTorrentEngine
    private let search: TorrentSearchService?

    public init(engine: HostTorrentEngine, search: TorrentSearchService? = nil) {
        self.engine = engine
        self.search = search
    }

    public func register(on server: HostHTTPServer) {
        server.route("GET", Self.listPath) { [weak self] request in
            guard let self else { return .error(500, "service released") }
            return self.handleList(request)
        }
        server.route("POST", Self.listPath) { [weak self] request in
            guard let self else { return .error(500, "service released") }
            return self.handleAdd(request)
        }
        server.route("POST", Self.controlPath) { [weak self] request in
            guard let self else { return .error(500, "service released") }
            return self.handleControl(request)
        }
        server.route("GET", Self.streamPath) { [weak self] request in
            guard let self else { return .error(500, "service released") }
            return self.handleStream(request)
        }
        server.route("GET", Self.searchPath) { [weak self] request in
            guard let self else { return .error(500, "service released") }
            return self.handleSearch(request)
        }
        server.route("GET", Self.sourcesPath) { [weak self] request in
            guard let self else { return .error(500, "service released") }
            return self.handleSources(request)
        }
    }

    private func handleSearch(_ request: HostHTTPRequest) -> HostHTTPResponse {
        guard let search else { return .error(503, "搜索未启用") }
        let keyword = (request.query["q"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return .error(400, "需要 q") }
        let sourceID = request.query["source"].flatMap { $0.isEmpty ? nil : $0 }

        // 路由跑在连接线程上：这里阻塞等异步搜索，最多 12 秒（服务内部每源 8 秒超时）。
        let box = SearchResultBox()
        let semaphore = DispatchSemaphore(value: 0)
        Task {
            box.value = await search.search(query: keyword, sourceID: sourceID, timeout: 8)
            semaphore.signal()
        }
        _ = semaphore.wait(timeout: .now() + 12)
        guard let response = box.value else { return .error(504, "搜索超时") }
        return .json(response)
    }

    private func handleSources(_ request: HostHTTPRequest) -> HostHTTPResponse {
        guard let search else { return .error(503, "搜索未启用") }
        return .json(search.availableSources())
    }

    private struct ControlBody: Decodable {
        var id: Int
        var action: String
    }

    private struct ListBody: Encodable {
        var torrents: [HostTorrentItem]
    }

    private func handleList(_ request: HostHTTPRequest) -> HostHTTPResponse {
        guard engine.isRunning else { return .error(503, "BT 引擎未就绪") }
        do {
            return .json(ListBody(torrents: try engine.items()))
        } catch {
            return .error(503, error.localizedDescription)
        }
    }

    /// 添加：优先 body 里的种子字节，其次 `magnet`，最后主机本地 `path`（.torrent 文件）。
    private func handleAdd(_ request: HostHTTPRequest) -> HostHTTPResponse {
        guard engine.isRunning else { return .error(503, "BT 引擎未就绪") }
        do {
            let contentType = request.headers["content-type"]?.lowercased() ?? ""
            let item: HostTorrentItem
            if contentType.contains("bittorrent"), !request.body.isEmpty {
                let temporary = FileManager.default.temporaryDirectory
                    .appendingPathComponent("luma-torrent-\(UUID().uuidString).torrent")
                try request.body.write(to: temporary)
                defer { try? FileManager.default.removeItem(at: temporary) }
                item = try engine.addTorrentFile(temporary)
            } else if let magnet = request.query["magnet"], !magnet.isEmpty {
                item = try engine.addMagnet(magnet)
            } else if let path = request.query["path"], !path.isEmpty {
                item = try engine.addTorrentFile(URL(fileURLWithPath: path))
            } else {
                return .error(400, "缺少种子：body / magnet / path 至少一个")
            }
            return .json(item)
        } catch {
            return .error(502, error.localizedDescription)
        }
    }

    private func handleControl(_ request: HostHTTPRequest) -> HostHTTPResponse {
        guard engine.isRunning else { return .error(503, "BT 引擎未就绪") }
        guard let body = request.decodeBody(ControlBody.self) else {
            return .error(400, "需要 {id, action}")
        }
        do {
            switch body.action.lowercased() {
            case "start": try engine.startTorrent(id: body.id)
            case "pause": try engine.pauseTorrent(id: body.id)
            case "forget": try engine.forget(id: body.id)
            default: return .error(400, "未知动作 \(body.action)")
            }
            return .json(["ok": true])
        } catch {
            return .error(502, error.localizedDescription)
        }
    }

    /// 流：把客户端的 Range 原样带给引擎，状态码与 Content-Range 原样回。
    private func handleStream(_ request: HostHTTPRequest) -> HostHTTPResponse {
        guard engine.isRunning else { return .error(503, "BT 引擎未就绪") }
        guard let idText = request.query["id"], let id = Int(idText),
              let fileText = request.query["file"], let file = Int(fileText) else {
            return .error(400, "需要 id 与 file")
        }
        var headers: [String: String] = [:]
        if let range = request.headers["range"], !range.isEmpty {
            headers["Range"] = range
        }
        return .proxy(HostHTTPUpstream(url: engine.streamURL(id: id, file: file), headers: headers))
    }
}

/// 搜索路由的跨线程结果槽：阻塞等待异步搜索，避免在 @Sendable 闭包里改局部 var。
private final class SearchResultBox: @unchecked Sendable {
    var value: TorrentSearchResponse?
}

#endif