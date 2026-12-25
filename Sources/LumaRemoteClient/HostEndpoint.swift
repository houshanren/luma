import Foundation

/// 主机地址：`host`、`host:port`、`http://host:port` 都接受。
/// 客户端只连局域网明文 HTTP，端口缺省与主机设置页的默认值一致。
public struct HostEndpoint: Hashable, Sendable, Codable {
    public var host: String
    public var port: Int

    public static let defaultPort = 8790

    public init(host: String, port: Int = HostEndpoint.defaultPort) {
        self.host = host
        self.port = port
    }

    /// `/v1` 路径都相对这个地址拼。
    public var baseURL: URL {
        URL(string: "http://\(host):\(port)")!
    }

    public var displayAddress: String { "\(host):\(port)" }

    public static func parse(_ text: String) -> HostEndpoint? {
        var raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        if !raw.contains("://") { raw = "http://" + raw }
        guard let url = URL(string: raw), let host = url.host, !host.isEmpty else { return nil }
        let port = url.port ?? defaultPort
        guard (1...65535).contains(port) else { return nil }
        return HostEndpoint(host: host, port: port)
    }
}

/// `/v1` 的路径常量：与主机端 `HostProtocolRules` 保持一致。
public enum HostRoutes {
    public static let info = "/v1/info"
    public static let pair = "/v1/pair"
    /// 免输入配对：发起请求、轮询状态（都在主机的公开路由里）。
    public static let pairRequest = "/v1/pair/request"
    public static let pairStatus = "/v1/pair/request/status"
    public static let unpair = "/v1/pair/revoke"
    public static let devices = "/v1/devices"
    public static let query = "/v1/query"
    public static let thumb = "/v1/thumb"
    public static let asset = "/v1/asset"
    public static let video = "/v1/video"
    public static let detail = "/v1/asset/detail"
    public static let playback = "/v1/playback"
    /// 主机上已经配好的源清单（影院 / 资源 / 电视 / 网盘 + 刮削凭据）。
    public static let sources = "/v1/sources"
    /// 在主机上删掉一条源（会同步删 Mac 上的那一份）。
    public static let sourcesDelete = "/v1/sources/delete"
    /// 相册回传：单文件上传，主机按内容哈希幂等入库。
    public static let imports = "/v1/imports"
    /// 助手问答：问题发给主机，用主机配好的模型回答。
    public static let assistant = "/v1/assistant"
    /// 弹幕：按条目 id 找同名旁挂文件，或按 cid / bvid 从 B 站拉。
    public static let danmaku = "/v1/danmaku"
}