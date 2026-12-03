import Foundation
import LumaDomain

/// 本机调试 / 运营用的签发结构。
/// 发码方是自有站点而不是主机，所以签发不进 `/v1` 契约，客户端也不需要这个类型。
public struct HostSkillIssueRequest: Codable {
    public var sources: [SkillSourceConfig]
    public var ttlSeconds: Int?
    public var oneTime: Bool?

    public init(sources: [SkillSourceConfig], ttlSeconds: Int? = nil, oneTime: Bool? = nil) {
        self.sources = sources
        self.ttlSeconds = ttlSeconds
        self.oneTime = oneTime
    }
}

public struct HostSkillIssueResponse: Codable {
    public var code: String
    public var codeID: String
    public var expiresAtEpoch: Int
    public var sources: [SkillSourcePreview]

    public init(code: String, codeID: String, expiresAtEpoch: Int, sources: [SkillSourcePreview]) {
        self.code = code
        self.codeID = codeID
        self.expiresAtEpoch = expiresAtEpoch
        self.sources = sources
    }
}

/// 安装器在哪个线程执行。
/// 生产走主队列（源模型是 `@MainActor`）；检查用例在主线程同步等待 HTTP，
/// 再切主队列会互锁，所以用 `inline` 在连接线程直接执行。
public enum HostSkillInstallerThread {
    case inline
    case mainQueue
}

/// 把 `SkillCodeStore` 接到 `/v1/skills/*` 上。
///
/// 线程模型：HTTP 在后台线程，源落库要走 `@MainActor` 的 UI 模型，
/// 因此安装器默认统一在主队列上同步执行。
public final class HostSkillService {

    public static let resolvePath = "/v1/skills/resolve"
    public static let applyPath = "/v1/skills/apply"
    public static let revokePath = "/v1/skills/revoke"
    public static let historyPath = "/v1/skills/history"
    public static let issuePath = "/v1/skills/issue"

    private let store: SkillCodeStore
    private let installer: (SkillSourceConfig) throws -> Bool
    private let installerThread: HostSkillInstallerThread

    /// - Parameter allowIssue: 仅在调试 / 运营场景打开签发路由。
    private let allowIssue: Bool

    public init(store: SkillCodeStore,
                allowIssue: Bool = false,
                installerThread: HostSkillInstallerThread = .mainQueue,
                installer: @escaping (SkillSourceConfig) throws -> Bool) {
        self.store = store
        self.allowIssue = allowIssue
        self.installerThread = installerThread
        self.installer = installer
    }

    public func register(on server: HostHTTPServer) {
        server.route("POST", Self.resolvePath) { [weak self] request in
            guard let self else { return .error(500, "service released") }
            return self.handleResolve(request)
        }
        server.route("POST", Self.applyPath) { [weak self] request in
            guard let self else { return .error(500, "service released") }
            return self.handleApply(request)
        }
        server.route("POST", Self.revokePath) { [weak self] request in
            guard let self else { return .error(500, "service released") }
            return self.handleRevoke(request)
        }
        server.route("GET", Self.historyPath) { [weak self] request in
            guard let self else { return .error(500, "service released") }
            return self.handleHistory(request)
        }
        guard allowIssue else { return }
        server.route("POST", Self.issuePath) { [weak self] request in
            guard let self else { return .error(500, "service released") }
            return self.handleIssue(request)
        }
    }

    // MARK: - 路由

    private func handleResolve(_ request: HostHTTPRequest) -> HostHTTPResponse {
        guard let body = request.decodeBody(SkillCodeResolveRequest.self) else {
            return .error(400, "请求体不是合法的 SkillCodeResolveRequest")
        }
        do {
            return .json(try store.resolve(code: body.code,
                                           deviceID: body.deviceID,
                                           devicePublicKey: body.devicePublicKey))
        } catch let error as SkillCodeError {
            return Self.failure(error)
        } catch {
            return .error(500, "兑换失败")
        }
    }

    private func handleApply(_ request: HostHTTPRequest) -> HostHTTPResponse {
        guard let body = request.decodeBody(SkillCodeApplyRequest.self) else {
            return .error(400, "请求体不是合法的 SkillCodeApplyRequest")
        }
        do {
            let result = try store.consume(codeID: body.codeID,
                                           deviceID: body.deviceID,
                                           sources: body.sources) { [installer, installerThread] config in
                switch installerThread {
                case .inline:
                    return try installer(config)
                case .mainQueue:
                    return try Self.installOnMain(config, using: installer)
                }
            }
            return .json(result)
        } catch let error as SkillCodeError {
            return Self.failure(error)
        } catch {
            return .error(500, "写入源失败")
        }
    }

    private func handleRevoke(_ request: HostHTTPRequest) -> HostHTTPResponse {
        guard let body = request.decodeBody(SkillCodeRevokeRequest.self) else {
            return .error(400, "请求体不是合法的 SkillCodeRevokeRequest")
        }
        store.revoke(codeID: body.codeID)
        return .json(HostErrorBody(error: "revoked"))
    }

    private func handleHistory(_ request: HostHTTPRequest) -> HostHTTPResponse {
        guard let deviceID = request.query["deviceID"], !deviceID.isEmpty else {
            return .error(400, "缺少 deviceID")
        }
        return .json(SkillCodeHistoryResponse(items: store.history(deviceID: deviceID)))
    }

    private func handleIssue(_ request: HostHTTPRequest) -> HostHTTPResponse {
        guard let body = request.decodeBody(HostSkillIssueRequest.self) else {
            return .error(400, "请求体不是合法的签发请求")
        }
        do {
            let issued = try store.issue(sources: body.sources,
                                         ttlSeconds: body.ttlSeconds ?? 24 * 3600,
                                         oneTime: body.oneTime ?? true)
            return .json(HostSkillIssueResponse(code: issued.code,
                                                codeID: issued.codeID,
                                                expiresAtEpoch: issued.expiresAtEpoch,
                                                sources: issued.previews))
        } catch let error as SkillCodeError {
            return Self.failure(error)
        } catch {
            return .error(500, "签发失败")
        }
    }

    // MARK: - 辅助

    /// 源落库要碰 `@MainActor` 的浏览模型，统一切到主队列同步执行。
    private static func installOnMain(_ config: SkillSourceConfig,
                                      using installer: (SkillSourceConfig) throws -> Bool) throws -> Bool {
        if Thread.isMainThread {
            return try installer(config)
        }
        return try DispatchQueue.main.sync {
            try installer(config)
        }
    }

    private static func failure(_ error: SkillCodeError) -> HostHTTPResponse {
        let status: Int
        switch error.failure.code {
        case .invalidFormat, .signatureInvalid:
            status = 400
        case .expired, .alreadyUsed, .deviceMismatch:
            status = 409
        case .rateLimited:
            status = 429
        case .network:
            status = 500
        }
        return .json(error.failure, status: status)
    }
}