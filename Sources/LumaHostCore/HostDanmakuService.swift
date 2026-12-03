import Foundation
import LumaDomain
import PlaybackCore

/// 把弹幕接到 `GET /v1/danmaku` 上。
///
/// 两台来源按优先级取：
/// 1. 原片同目录的旁挂弹幕文件（`视频名.xml` / `.danmaku.xml` / `.ass` / `.json`）——
///    网盘资源最常见，零风控、零延迟。
/// 2. 按 `cid` / `bvid` / B 站链接去拉官方弹幕池（`comment.bilibili.com/{cid}.xml`）。
///    这一路受 B 站风控，失败只回说明，不影响正片播放。
public final class HostDanmakuService {

    public static let path = HostProtocolRules.danmakuPath
    /// 单次最多返回多少条：一条 2 小时的番剧也就几千条，上限只防极端文件。
    public static let maximumItems = 8000

    private let filePath: (String) -> String?
    private let session: URLSession

    /// - Parameter filePath: `(assetID) -> 原片路径`，由宿主 App 注入。
    public init(filePath: @escaping (String) -> String?,
                session: URLSession = .shared) {
        self.filePath = filePath
        self.session = session
    }

    public func register(on server: HostHTTPServer) {
        server.route("GET", Self.path) { [weak self] request in
            guard let self else { return .error(500, "service released") }
            return self.handle(request)
        }
    }

    // MARK: - 路由

    private func handle(_ request: HostHTTPRequest) -> HostHTTPResponse {
        let page = Int(request.query["p"] ?? "") ?? 1
        // cid / bvid 只走 B 站；url 既可能是 B 站视频页，也可能是任意弹幕文件直链。
        if let cid = request.query["cid"], !cid.trimmingCharacters(in: .whitespaces).isEmpty {
            return bilibili(raw: cid, page: page)
        }
        if let bvid = request.query["bvid"], !bvid.trimmingCharacters(in: .whitespaces).isEmpty {
            return bilibili(raw: bvid, page: page)
        }
        if let raw = request.query["url"], !raw.trimmingCharacters(in: .whitespaces).isEmpty {
            let lower = raw.lowercased()
            if Self.bvid(in: raw) != nil || lower.contains("bilibili.com/video") {
                return bilibili(raw: raw, page: page)
            }
            return remote(raw: raw)
        }

        guard let id = request.query["id"], !id.isEmpty else {
            return .error(400, "缺少 id，或 cid / bvid / url")
        }
        guard let path = filePath(id) else {
            return .json(HostDanmakuResponse(items: [], source: .sidecarXML,
                                             note: "这条在原片所在机器上取不到文件，没有弹幕可用。"))
        }
        guard let sidecar = DanmakuSidecar.locate(videoPath: path),
              let data = try? Data(contentsOf: sidecar) else {
            return .json(HostDanmakuResponse(items: [], source: .sidecarXML,
                                         note: "没有同名弹幕文件，这一集没有弹幕。"))
        }
        let items = DanmakuParser.parse(data: data, fileExtension: sidecar.pathExtension)
        guard !items.isEmpty else {
            return .json(HostDanmakuResponse(items: [], source: source(for: sidecar.pathExtension),
                                             note: "同名弹幕文件解析不出内容，可能不是弹幕 XML / ASS。"))
        }
        return .json(HostDanmakuResponse(items: Array(items.prefix(Self.maximumItems)),
                                         source: source(for: sidecar.pathExtension)))
    }

    private func source(for pathExtension: String) -> DanmakuSource {
        switch pathExtension.lowercased() {
        case "ass", "ssa": return .sidecarASS
        case "json": return .sidecarJSON
        default: return .sidecarXML
        }
    }

    // MARK: - B 站

    /// `raw` 可以是纯数字 cid、`BV1xx…`、或完整视频链接。
    private func bilibili(raw: String, page: Int) -> HostHTTPResponse {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let cid: Int
        if let value = Int(text), value > 0 {
            cid = value
        } else if let bvid = Self.bvid(in: text) {
            switch fetchCid(bvid: bvid, page: page) {
            case .success(let value): cid = value
            case .failure(let error): return .error(error.status, error.message)
            }
        } else {
            return .error(400, "认不出这个值：填 cid 数字、BV 号或 B 站视频链接")
        }

        switch fetchXML(cid: cid) {
        case .success(let data):
            let items = DanmakuParser.parseXML(data)
            guard !items.isEmpty else {
                return .json(HostDanmakuResponse(items: [], source: .bilibili,
                                                 note: "这条 B 站视频没有弹幕，或接口暂时被风控。"))
            }
            return .json(HostDanmakuResponse(items: Array(items.prefix(Self.maximumItems)),
                                             source: .bilibili))
        case .failure(let error):
            return .error(error.status, error.message)
        }
    }

    /// 任意弹幕文件直链：网盘分享的 XML、弹弹play 导出的 JSON、ASS 都认。
    private func remote(raw: String) -> HostHTTPResponse {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: text),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return .error(400, "弹幕链接不合法，只支持 http / https")
        }
        switch fetch(url, accept: "*/*", referer: "https://\(url.host ?? "www.bilibili.com")/") {
        case .success(let data):
            let items = DanmakuParser.parse(data: data)
            guard !items.isEmpty else {
                return .json(HostDanmakuResponse(items: [], source: .manual,
                                                 note: "这个链接里没解析出弹幕；支持 B 站 XML、弹弹play JSON 与弹幕 ASS。"))
            }
            return .json(HostDanmakuResponse(items: Array(items.prefix(Self.maximumItems)),
                                             source: .manual))
        case .failure(let error):
            return .error(error.status, "拉取弹幕链接失败：\(error.message)")
        }
    }

    private func fetchCid(bvid: String, page: Int) -> Result<Int, DanmakuFetchError> {
        let path = "https://api.bilibili.com/x/player/pagelist?bvid=\(bvid)"
        switch fetch(URL(string: path)!, accept: "application/json") {
        case .success(let data):
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let code = object["code"] as? Int else {
                return .failure(.message(502, "B 站分集接口返回了看不懂的内容"))
            }
            guard code == 0 else {
                return .failure(.message(502, "B 站分集接口拒绝了请求（code \(code)），可能被风控"))
            }
            guard let list = object["data"] as? [[String: Any]], !list.isEmpty else {
                return .failure(.message(404, "这个 BV 号下没有分集"))
            }
            let index = min(max(page, 1), list.count) - 1
            guard let cid = list[index]["cid"] as? Int else {
                return .failure(.message(502, "分集数据里没有 cid"))
            }
            return .success(cid)
        case .failure(let error):
            return .failure(error)
        }
    }

    private func fetchXML(cid: Int) -> Result<Data, DanmakuFetchError> {
        fetch(URL(string: "https://comment.bilibili.com/\(cid).xml")!, accept: "text/xml")
    }

    private func fetch(_ url: URL, accept: String, referer: String = "https://www.bilibili.com/") -> Result<Data, DanmakuFetchError> {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        // B 站对默认 UA 与空 Referer 会直接拒绝，这两条必须带。
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
                         forHTTPHeaderField: "User-Agent")
        request.setValue(referer, forHTTPHeaderField: "Referer")
        request.setValue(accept, forHTTPHeaderField: "Accept")

        let box = DataBox()
        let semaphore = DispatchSemaphore(value: 0)
        Task {
            do {
                let (data, response) = try await session.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                box.result = status == 200 ? .success(data)
                    : .failure(.message(502, "B 站接口返回 \(status)"))
            } catch {
                box.result = .failure(.message(502, "拉取 B 站弹幕失败：\(error.localizedDescription)"))
            }
            semaphore.signal()
        }
        if semaphore.wait(timeout: .now() + 25) == .timedOut {
            return .failure(.message(504, "拉取 B 站弹幕超时"))
        }
        return box.result ?? .failure(.message(504, "拉取 B 站弹幕超时"))
    }

    /// 从链接或裸 BV 号里提取 `BV` + 10 位。
    public static func bvid(in text: String) -> String? {
        guard let range = text.range(of: "BV[0-9A-Za-z]{10}", options: .regularExpression) else {
            return nil
        }
        return String(text[range])
    }
}

private final class DataBox: @unchecked Sendable {
    var result: Result<Data, DanmakuFetchError>?
}

public enum DanmakuFetchError: Error {
    case message(Int, String)

    var status: Int {
        switch self { case .message(let code, _): return code }
    }

    var message: String {
        switch self { case .message(_, let text): return text }
    }
}