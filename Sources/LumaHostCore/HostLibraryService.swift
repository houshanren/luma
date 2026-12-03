import Foundation
import LumaDomain

/// 一页图库内容：条目 + 总数。总数为 0 时客户端显示空态。
public struct HostAssetPage {
    public var items: [HostAssetSummary]
    public var total: Int

    public init(items: [HostAssetSummary], total: Int) {
        self.items = items
        self.total = total
    }
}

/// 回调在哪个线程取数据。
/// 生产环境要读 `@MainActor` 的 Store 与缩略图缓存，走主队列；
/// 检查用例在主线程同步等 HTTP，再切主队列会互锁，所以用 `inline`。
public enum HostLibraryThread {
    case inline
    case mainQueue
}

/// 一条可播放 / 可下载的原片：只给路径与类型，由服务按 Range 读盘。
public struct HostAssetFile {
    public var path: String
    public var contentType: String

    public init(path: String, contentType: String) {
        self.path = path
        self.contentType = contentType
    }
}

/// 把「图库分页」与「缩略图字节」接到 `/v1/query`、`/v1/thumb` 上。
///
/// 主机层不认识 Store，也不做解码：分页内容与缩略图都由 App 侧注入闭包现取。
/// 缩略图按请求的边长档位生成，客户端拿到的永远是 JPEG。
public final class HostLibraryService {

    public static let queryPath = HostProtocolRules.queryPath
    public static let thumbPath = HostProtocolRules.thumbPath
    public static let detailPath = HostProtocolRules.detailPath
    public static let playbackPath = HostProtocolRules.playbackPath
    public static let assetPath = HostProtocolRules.assetPath
    public static let videoPath = HostProtocolRules.videoPath

    private let page: (Int, Int) -> HostAssetPage
    /// 带分类（scope / month）的分页；为 nil 时忽略 scope，退回全库分页。
    private let scopedPage: ((String?, String?, Int, Int) -> HostAssetPage)?
    /// 侧栏分类计数；为 nil 时不注册 `/v1/library/counts`。
    private let counts: (() -> HostLibraryCounts)?
    /// 侧栏分类目录（分组 / 顺序 / 标题 / 图标 / 计数）；为 nil 时不注册 `/v1/library/categories`。
    private let categories: (() -> HostCategoryCatalog)?
    /// 相簿 / 文件夹目录；为 nil 时不注册 `/v1/library/albums`。
    private let albums: (() -> HostAlbumCatalog)?
    private let thumbnail: (String, Int) -> Data?
    private let detail: ((String) -> HostAssetDetail?)?
    private let playback: ((String) -> HostPlaybackTicket?)?
    private let assetFile: ((String) -> HostAssetFile?)?
    /// 慢速取片：系统图库里的视频没有现成文件路径，要等 PhotoKit 交出素材。
    /// 只在快速路径取不到时调用，且跑在请求线程上（不占主线程）。
    private let slowAssetFile: ((String) -> HostAssetFile?)?
    private let thread: HostLibraryThread

    /// - Parameters:
    ///   - page: `(offset, limit) -> 一页内容`；offset 超出总数时返回空数组。
    ///   - thumbnail: `(assetID, maxPixel) -> JPEG 字节`；取不到返回 nil（响应 404）。
    ///   - detail: `(assetID) -> 详情`；为 nil 时不注册 `/v1/asset/detail`。
    ///   - playback: `(assetID) -> 播放票据`；为 nil 时不注册 `/v1/playback`。
    ///   - assetFile: `(assetID) -> 原片路径`；为 nil 时不注册 `/v1/asset` 与 `/v1/video`。
    ///   - slowAssetFile: `(assetID) -> 原片路径（可能等待 PhotoKit）`；快速路径 404 后再试。
    public init(page: @escaping (Int, Int) -> HostAssetPage,
                scopedPage: ((String?, String?, Int, Int) -> HostAssetPage)? = nil,
                counts: (() -> HostLibraryCounts)? = nil,
                categories: (() -> HostCategoryCatalog)? = nil,
                albums: (() -> HostAlbumCatalog)? = nil,
                thumbnail: @escaping (String, Int) -> Data?,
                detail: ((String) -> HostAssetDetail?)? = nil,
                playback: ((String) -> HostPlaybackTicket?)? = nil,
                assetFile: ((String) -> HostAssetFile?)? = nil,
                slowAssetFile: ((String) -> HostAssetFile?)? = nil,
                thread: HostLibraryThread = .mainQueue) {
        self.page = page
        self.scopedPage = scopedPage
        self.counts = counts
        self.categories = categories
        self.albums = albums
        self.thumbnail = thumbnail
        self.detail = detail
        self.playback = playback
        self.assetFile = assetFile
        self.slowAssetFile = slowAssetFile
        self.thread = thread
    }

    public func register(on server: HostHTTPServer) {
        server.route("GET", Self.queryPath) { [weak self] request in
            guard let self else { return .error(500, "service released") }
            return self.handleQuery(request)
        }
        server.route("GET", Self.thumbPath) { [weak self] request in
            guard let self else { return .error(500, "service released") }
            return self.handleThumb(request)
        }
        if counts != nil {
            server.route("GET", HostProtocolRules.libraryCountsPath) { [weak self] _ in
                guard let self, let counts = self.counts else { return .error(503, "counts unavailable") }
                return .json(self.run(counts))
            }
        }
        if categories != nil {
            server.route("GET", HostProtocolRules.libraryCategoriesPath) { [weak self] _ in
                guard let self, let categories = self.categories else {
                    return .error(503, "categories unavailable")
                }
                return .json(self.run(categories))
            }
        }
        if albums != nil {
            server.route("GET", HostProtocolRules.libraryAlbumsPath) { [weak self] _ in
                guard let self, let albums = self.albums else {
                    return .error(503, "albums unavailable")
                }
                return .json(self.run(albums))
            }
        }
        guard detail != nil, playback != nil, assetFile != nil else { return }
        server.route("GET", Self.detailPath) { [weak self] request in
            guard let self else { return .error(500, "service released") }
            return self.handleDetail(request)
        }
        server.route("GET", Self.playbackPath) { [weak self] request in
            guard let self else { return .error(500, "service released") }
            return self.handlePlayback(request)
        }
        for path in [Self.assetPath, Self.videoPath] {
            server.route("GET", path) { [weak self] request in
                guard let self else { return .error(500, "service released") }
                return self.handleMedia(request)
            }
        }
    }

    // MARK: - 路由

    private func handleQuery(_ request: HostHTTPRequest) -> HostHTTPResponse {
        let offset = max(0, Int(request.query["offset"] ?? "") ?? 0)
        let requested = Int(request.query["limit"] ?? "") ?? HostProtocolRules.defaultQueryLimit
        let limit = min(max(requested, 1), HostProtocolRules.maximumQueryLimit)
        let scope = request.query["scope"].flatMap { $0.isEmpty ? nil : $0 }
        let month = request.query["month"].flatMap { $0.isEmpty ? nil : $0 }

        let result = run {
            if let scopedPage {
                return scopedPage(scope, month, offset, limit)
            }
            return page(offset, limit)
        }
        let response = HostQueryResponse(items: result.items,
                                         offset: offset,
                                         limit: limit,
                                         total: result.total)
        return .json(response)
    }

    private func handleThumb(_ request: HostHTTPRequest) -> HostHTTPResponse {
        guard let id = request.query["id"], !id.isEmpty else {
            return .error(400, "缺少 id")
        }
        let requested = Int(request.query["size"] ?? "") ?? HostProtocolRules.defaultThumbPixel
        let pixel = min(max(requested, HostProtocolRules.minimumThumbPixel),
                        HostProtocolRules.maximumThumbPixel)

        guard let data = run({ thumbnail(id, pixel) }), !data.isEmpty else {
            return .error(404, "缩略图不可用")
        }
        return HostHTTPResponse(status: 200, contentType: "image/jpeg", body: data)
    }

    // MARK: - 详情与播放

    private func handleDetail(_ request: HostHTTPRequest) -> HostHTTPResponse {
        guard let id = request.query["id"], !id.isEmpty else { return .error(400, "缺少 id") }
        guard let detail, let value = run({ detail(id) }) else { return .error(404, "内容不存在") }
        return .json(value)
    }

    private func handlePlayback(_ request: HostHTTPRequest) -> HostHTTPResponse {
        guard let id = request.query["id"], !id.isEmpty else { return .error(400, "缺少 id") }
        guard let playback, let ticket = run({ playback(id) }) else {
            return .error(404, "内容不存在")
        }
        return .json(ticket)
    }

    /// 按 Range 发原片：整片不进内存，播放器可以边下边播。
    private func handleMedia(_ request: HostHTTPRequest) -> HostHTTPResponse {
        guard let id = request.query["id"], !id.isEmpty else { return .error(400, "缺少 id") }
        guard let assetFile else { return .error(404, "内容不存在") }
        // 快速路径：普通图库 / 网盘条目本来就有文件路径。
        var resolved = run { assetFile(id) }
        // 系统「照片」里的视频没有文件路径，交给慢速路径等 PhotoKit 交出素材。
        if resolved == nil, let slowAssetFile {
            resolved = slowAssetFile(id)
        }
        guard let file = resolved else { return .error(404, "内容不存在") }
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
              let size = (attributes[.size] as? NSNumber)?.int64Value else {
            return .error(404, "文件不存在")
        }
        var headers = ["Accept-Ranges": "bytes"]
        var offset: Int64 = 0
        var length = size
        var status = 200
        if let header = request.headers["range"], let range = Self.parseRange(header, total: size) {
            offset = range.start
            length = range.end - range.start + 1
            status = 206
            headers["Content-Range"] = "bytes \(range.start)-\(range.end)/\(size)"
        }
        return HostHTTPResponse(status: status,
                                contentType: file.contentType,
                                headers: headers,
                                fileRange: (file.path, offset, length))
    }

    /// `bytes=start-end`；只支持单段，格式不认识就退回整文件。
    static func parseRange(_ header: String, total: Int64) -> (start: Int64, end: Int64)? {
        guard total > 0 else { return nil }
        guard header.lowercased().hasPrefix("bytes=") else { return nil }
        let spec = header.dropFirst("bytes=".count)
            .split(separator: ",")
            .first
            .map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        let parts = spec.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        if parts[0].isEmpty {
            guard let suffix = Int64(parts[1]), suffix > 0 else { return nil }
            return (max(0, total - suffix), total - 1)
        }
        guard let start = Int64(parts[0]), start < total else { return nil }
        var end = total - 1
        if !parts[1].isEmpty, let explicit = Int64(parts[1]) {
            end = min(explicit, total - 1)
        }
        guard end >= start else { return nil }
        return (start, end)
    }

    // MARK: - 线程

    private func run<T>(_ work: () -> T) -> T {
        switch thread {
        case .inline:
            return work()
        case .mainQueue:
            if Thread.isMainThread { return work() }
            return DispatchQueue.main.sync(execute: work)
        }
    }
}