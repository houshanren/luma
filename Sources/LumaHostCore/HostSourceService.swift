import Foundation
import LumaDomain

/// `/v1/sources`：把主机上已经配好的源清单发给客户端。
///
/// 快照由宿主 App 在主队列上组装（源模型与设置都是 `@MainActor`），
/// 这里只负责路由与编码，不碰任何模型。
public final class HostSourceService {

    public static let path = "/v1/sources"

    private let snapshot: () -> HostSourcesResponse

    // 快照类型（HostSourcesResponse）是 package 可见性，初始化器取同一可见性。
    package init(snapshot: @escaping () -> HostSourcesResponse) {
        self.snapshot = snapshot
    }

    public func register(on server: HostHTTPServer) {
        server.route("GET", Self.path) { [weak self] _ in
            guard let self else { return .error(500, "service released") }
            return .json(self.snapshot())
        }
    }
}