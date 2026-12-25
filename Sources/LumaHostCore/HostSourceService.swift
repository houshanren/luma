import Foundation
import LumaDomain

/// `/v1/sources`：把主机上已经配好的源清单发给客户端，并受理客户端发起的删除。
///
/// 快照与删除都由宿主 App 在主队列上执行（源模型与设置都是 `@MainActor`），
/// 这里只负责路由与编码，不碰任何模型。
public final class HostSourceService {

    public static let path = HostProtocolRules.sourcesPath
    public static let deletePath = HostProtocolRules.sourcesDeletePath

    private let snapshot: () -> HostSourcesResponse
    /// 删主机自己配置的那条源；返回 false 表示主机上本来就没有。
    private let remove: (HostSourceKind, UUID) -> Bool

    // 快照类型（HostSourcesResponse）是 package 可见性，初始化器取同一可见性。
    package init(snapshot: @escaping () -> HostSourcesResponse,
                 remove: @escaping (HostSourceKind, UUID) -> Bool) {
        self.snapshot = snapshot
        self.remove = remove
    }

    public func register(on server: HostHTTPServer) {
        server.route("GET", Self.path) { [weak self] _ in
            guard let self else { return .error(500, "service released") }
            return .json(self.snapshot())
        }
        server.route("POST", Self.deletePath) { [weak self] request in
            guard let self else { return .error(500, "service released") }
            guard let body = request.decodeBody(HostSourceDeleteRequest.self) else {
                return .error(400, "删除请求格式不对")
            }
            let removed = self.remove(body.kind, body.id)
            return .json(HostSourceDeleteResponse(removed: removed, kind: body.kind, id: body.id))
        }
    }
}