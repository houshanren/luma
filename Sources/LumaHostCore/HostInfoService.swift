import Foundation
import LumaDomain

/// `/v1/info` 的响应数据：由 App 侧按当前图库状态现算，主机层不认识 Store。
public struct HostInfoSnapshot {
    public var hostName: String
    public var platform: String
    public var appVersion: String
    public var libraryName: String
    public var assetCount: Int
    public var videoCount: Int
    public var catalogSourceCount: Int
    public var televisionPlaylistCount: Int
    public var features: HostFeatureFlags
    public var startedAtEpoch: Int

    public init(hostName: String,
                platform: String,
                appVersion: String,
                libraryName: String,
                assetCount: Int,
                videoCount: Int,
                catalogSourceCount: Int,
                televisionPlaylistCount: Int,
                features: HostFeatureFlags,
                startedAtEpoch: Int) {
        self.hostName = hostName
        self.platform = platform
        self.appVersion = appVersion
        self.libraryName = libraryName
        self.assetCount = assetCount
        self.videoCount = videoCount
        self.catalogSourceCount = catalogSourceCount
        self.televisionPlaylistCount = televisionPlaylistCount
        self.features = features
        self.startedAtEpoch = startedAtEpoch
    }
}

/// 快照在哪个线程取。
/// 生产环境要读 `@MainActor` 的 Store，走主队列；检查用例在主线程同步等待 HTTP，
/// 再切主队列会互锁，所以用 `inline` 在连接线程直接取。
public enum HostInfoThread {
    case inline
    case mainQueue
}

/// 把「当前主机状态」接到 `GET /v1/info` 上。
///
/// 客户端连上主机后先打这个接口：确认协议版本、拿到主机名与体量、按能力位渲染入口。
/// 只读、无鉴权，也不返回任何图库路径或源地址。
public final class HostInfoService {

    public static let infoPath = HostProtocolRules.infoPath
    /// 浏览器探活页：手输地址时先在手机浏览器里打开这一页，
    /// 能亮就说明网络是通的，剩下连不上的问题不在网络上。
    public static let rootPath = "/"

    private let snapshot: () -> HostInfoSnapshot
    private let thread: HostInfoThread

    public init(snapshot: @escaping () -> HostInfoSnapshot, thread: HostInfoThread = .mainQueue) {
        self.snapshot = snapshot
        self.thread = thread
    }

    public func register(on server: HostHTTPServer) {
        server.route("GET", Self.infoPath) { [weak self] _ in
            guard let self else { return .error(500, "service released") }
            return self.handleInfo()
        }
        server.route("GET", Self.rootPath) { [weak self] _ in
            guard let self else { return .error(500, "service released") }
            return self.handleRoot()
        }
    }

    /// 根路径不是接口，只是给人看的：之前这里鉴权先拦一道 401，
    /// 浏览器里看着像「打不开」，反而把网络问题的主次搞反了。
    private func handleRoot() -> HostHTTPResponse {
        let snapshot = readSnapshot()
        let html = """
        <!doctype html>
        <html lang="zh-CN"><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <title>拾光主机</title>
        <style>
        body{margin:0;padding:40px 24px;font:16px/1.6 -apple-system,system-ui,sans-serif;
        color:#1c1c1e;background:#f7f7f8;text-align:center}
        h1{font-size:20px;margin:0 0 6px}
        .name{color:#6b7280;margin:0 0 24px}
        .card{max-width:420px;margin:0 auto;background:#fff;border-radius:14px;
        padding:20px;box-shadow:0 1px 3px rgba(0,0,0,.08);text-align:left;font-size:14px}
        .ok{color:#12833b;font-weight:600}
        a{color:#2563eb;text-decoration:none}
        </style></head>
        <body>
        <h1>拾光主机运行中</h1>
        <p class="name">\(snapshot.hostName)</p>
        <div class="card">
        <p><span class="ok">这台设备已经连到主机。</span></p>
        <p>协议版本 v\(HostProtocolRules.version) · 图库 \(snapshot.assetCount) 项 · 视频 \(snapshot.videoCount) 部</p>
        <p>在 App 里连不上时，先确认这一页能打开，再去「我的 › 主机」扫 Mac 上的二维码。</p>
        <p><a href="/v1/info">/v1/info</a></p>
        </div>
        </body></html>
        """
        return HostHTTPResponse(contentType: "text/html; charset=utf-8",
                                body: Data(html.utf8),
                                headers: ["Cache-Control": "no-store"])
    }

    private func handleInfo() -> HostHTTPResponse {
        let snapshot = readSnapshot()
        let response = HostInfoResponse(protocolVersion: HostProtocolRules.version,
                                        hostName: snapshot.hostName,
                                        platform: snapshot.platform,
                                        appVersion: snapshot.appVersion,
                                        libraryName: snapshot.libraryName,
                                        assetCount: snapshot.assetCount,
                                        videoCount: snapshot.videoCount,
                                        catalogSourceCount: snapshot.catalogSourceCount,
                                        televisionPlaylistCount: snapshot.televisionPlaylistCount,
                                        features: snapshot.features,
                                        startedAtEpoch: snapshot.startedAtEpoch)
        return .json(response)
    }

    private func readSnapshot() -> HostInfoSnapshot {
        switch thread {
        case .inline:
            return snapshot()
        case .mainQueue:
            if Thread.isMainThread { return snapshot() }
            return DispatchQueue.main.sync(execute: snapshot)
        }
    }
}