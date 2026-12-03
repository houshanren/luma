import CryptoKit
import Foundation
import LumaDomain

/// 主机上的一次性配对码。
public struct HostPairingCode: Equatable {
    public let code: String
    public let expiresAtEpoch: Int

    public init(code: String, expiresAtEpoch: Int) {
        self.code = code
        self.expiresAtEpoch = expiresAtEpoch
    }

    public func isExpired(now: Int = Int(Date().timeIntervalSince1970)) -> Bool {
        now >= expiresAtEpoch
    }

    public func remainingSeconds(now: Int = Int(Date().timeIntervalSince1970)) -> Int {
        max(0, expiresAtEpoch - now)
    }
}

/// 主机上待确认的一次免输入配对请求：菜单栏 / 弹窗拿它去问用户。
public struct HostPairApproval: Equatable, Identifiable, Sendable {
    public let id: String
    public let deviceID: String
    public let deviceName: String
    public let deviceKind: String
    /// 与手机屏幕上同显的 6 位验证码：用户核对两边是否一致再点允许。
    public let verifyCode: String
    public let requestedAtEpoch: Int
    public let expiresAtEpoch: Int
    /// 发起请求的对端 IP：审批卡用来提示「哪台设备在敲门」。
    public let remoteAddress: String

    public var isExpired: Bool { Int(Date().timeIntervalSince1970) >= expiresAtEpoch }

    public init(id: String,
                deviceID: String,
                deviceName: String,
                deviceKind: String,
                verifyCode: String,
                requestedAtEpoch: Int,
                expiresAtEpoch: Int,
                remoteAddress: String = "") {
        self.id = id
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.deviceKind = deviceKind
        self.verifyCode = verifyCode
        self.requestedAtEpoch = requestedAtEpoch
        self.expiresAtEpoch = expiresAtEpoch
        self.remoteAddress = remoteAddress
    }
}

/// `/v1` 的配对与令牌校验。
///
/// 流程：主机生成 6 位配对码（5 分钟、一次性）→ 客户端 `POST /v1/pair` 换令牌 →
/// 之后所有非公开路由都要求 `Authorization: Bearer <token>`。
///
/// 配对码只存在内存里：主机重启后旧码失效，客户端已持有的令牌仍然有效。
public final class HostAuthService {

    /// 配对码有效期：够走到另一台设备上输入，又不至于长时间挂在屏幕上。
    public static let pairingTTLSeconds = 300
    /// 免输入配对：用户在 Mac 上点「允许」的时间窗。
    public static let pairRequestTTLSeconds = 180
    /// 一分钟内允许的失败次数：防止局域网里穷举 6 位码。
    public static let maxFailures = 5
    public static let failureWindowSeconds = 60

    private struct PendingPairRequest {
        var approval: HostPairApproval
        let clientToken: String
        var state: HostPairState
        var response: HostPairResponse?
    }

    private let store: HostDeviceStore
    private let hostName: () -> String
    private let lock = NSLock()
    private var pairing: HostPairingCode?
    /// 最近的失败时间戳，用于滑动窗口限流。
    private var failureTimes: [Int] = []
    /// 免输入配对：正在等用户在 Mac 上确认的请求，按 requestID 索引。
    private var pendingRequests: [String: PendingPairRequest] = [:]
    /// 有新请求时通知界面（在主机的服务线程上回调，界面自己切主队列）。
    public var onPairRequest: (@Sendable (HostPairApproval) -> Void)?

    public init(store: HostDeviceStore, hostName: @escaping () -> String) {
        self.store = store
        self.hostName = hostName
    }

    /// 设备表也直接给 App 用：设置页列设备、撤销设备都走进程内调用，不必绕 HTTP。
    public var deviceStore: HostDeviceStore { store }

    // MARK: - 挂到服务器上

    /// 打开令牌校验：除 `HostProtocolRules.publicPaths` 外都要 Bearer。
    public func attach(to server: HostHTTPServer) {
        server.openPaths = HostProtocolRules.publicPaths.union([HostInfoService.rootPath])
        server.authenticator = { [weak self] request in
            self?.authorize(request) ?? false
        }
    }

    public func register(on server: HostHTTPServer) {
        server.route("POST", HostProtocolRules.pairPath) { [weak self] request in
            guard let self else { return .error(500, "service released") }
            return self.handlePair(request)
        }
        // 免输入配对：手机发起 → 主机弹确认 → 手机轮询拿令牌。
        server.route("POST", HostProtocolRules.pairRequestPath) { [weak self] request in
            guard let self else { return .error(500, "service released") }
            return self.handlePairRequestStart(request)
        }
        server.route("GET", HostProtocolRules.pairStatusPath) { [weak self] request in
            guard let self else { return .error(500, "service released") }
            return self.handlePairRequestStatus(request)
        }
        server.route("GET", HostProtocolRules.devicesPath) { [weak self] _ in
            guard let self else { return .error(500, "service released") }
            return .json(HostDeviceListResponse(items: self.store.devices().map(\.info)))
        }
        server.route("POST", HostProtocolRules.unpairPath) { [weak self] request in
            guard let self else { return .error(500, "service released") }
            guard let body = request.decodeBody(HostUnpairRequest.self) else {
                return .error(400, "请求体不是合法的 HostUnpairRequest")
            }
            guard self.store.revoke(id: body.deviceID) else {
                return .error(404, "设备不存在")
            }
            return .json(HostErrorBody(error: "revoked"))
        }
    }

    // MARK: - 配对码

    /// 生成新码：旧码立即作废，屏幕上只留一个。
    @discardableResult
    public func makePairingCode(now: Int = Int(Date().timeIntervalSince1970)) -> HostPairingCode {
        let code = HostPairingCode(code: Self.randomCode(), expiresAtEpoch: now + Self.pairingTTLSeconds)
        lock.lock()
        pairing = code
        lock.unlock()
        return code
    }

    /// 当前仍有效的码；过期自动丢弃。
    public func currentPairingCode(now: Int = Int(Date().timeIntervalSince1970)) -> HostPairingCode? {
        lock.lock()
        defer { lock.unlock() }
        guard let pairing, !pairing.isExpired(now: now) else {
            self.pairing = nil
            return nil
        }
        return pairing
    }

    public func clearPairingCode() {
        lock.lock()
        pairing = nil
        lock.unlock()
    }

    // MARK: - 令牌

    /// 请求是否持有有效令牌；顺带刷新设备的最近活跃时间。
    public func authorize(_ request: HostHTTPRequest) -> Bool {
        guard let header = request.headers["authorization"] else { return false }
        let parts = header.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard parts.count == 2, parts[0].lowercased() == "bearer" else { return false }
        let token = String(parts[1]).trimmingCharacters(in: .whitespaces)
        guard !token.isEmpty else { return false }
        guard let device = store.device(tokenHash: Self.hash(token)) else { return false }
        // 用户在主机上关掉的设备：令牌仍在，但请求一律拒绝。
        guard !device.paused else { return false }
        store.touch(id: device.id)
        return true
    }

    @discardableResult
    public func revoke(deviceID: String) -> Bool {
        store.revoke(id: deviceID)
    }

    /// 关闭 / 恢复某台设备的访问：只改暂停位，不动令牌。
    @discardableResult
    public func setPaused(deviceID: String, _ paused: Bool) -> Bool {
        store.setPaused(id: deviceID, paused: paused)
    }

    // MARK: - 路由

    private func handlePair(_ request: HostHTTPRequest) -> HostHTTPResponse {
        guard let body = request.decodeBody(HostPairRequest.self) else {
            return .error(400, "请求体不是合法的 HostPairRequest")
        }
        let deviceID = body.deviceID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !deviceID.isEmpty else { return .error(400, "缺少 deviceID") }

        let now = Int(Date().timeIntervalSince1970)
        guard !isRateLimited(now: now) else {
            return .error(429, "配对尝试过多，请稍后再试")
        }
        let code = body.code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let active = currentPairingCode(now: now), active.code == code else {
            recordFailure(now: now)
            return .error(401, "配对码不正确或已过期")
        }

        // 一次性：码用过即废，避免被同网段的第三台设备重放。
        clearPairingCode()

        let token = Self.randomToken()
        let name = body.deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        let record = store.register(id: deviceID,
                                    name: name.isEmpty ? body.deviceKind.rawValue : name,
                                    kind: body.deviceKind,
                                    tokenHash: Self.hash(token),
                                    now: now)
        let response = HostPairResponse(token: token,
                                        hostID: store.hostID,
                                        hostName: hostName(),
                                        protocolVersion: HostProtocolRules.version,
                                        pairedAtEpoch: record.pairedAtEpoch)
        return .json(response)
    }

    // MARK: - 免输入配对

    /// 手机发起「请求连接」：登记一条待确认请求，交给界面弹确认。
    private func handlePairRequestStart(_ request: HostHTTPRequest) -> HostHTTPResponse {
        guard let body = request.decodeBody(HostPairRequestStart.self) else {
            return .error(400, "请求体不是合法的 HostPairRequestStart")
        }
        let deviceID = body.deviceID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !deviceID.isEmpty else { return .error(400, "缺少 deviceID") }
        let clientToken = body.clientToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clientToken.count >= 16 else { return .error(400, "缺少 clientToken") }

        let now = Int(Date().timeIntervalSince1970)
        prunePending(now: now)

        // 同一台设备重复点「连接」：旧请求作废，屏幕上只留最新的那一条。
        lock.lock()
        pendingRequests = pendingRequests.filter { $0.value.approval.deviceID != deviceID }
        lock.unlock()

        let approval = HostPairApproval(id: Self.randomRequestID(),
                                        deviceID: deviceID,
                                        deviceName: body.deviceName.isEmpty
                                            ? body.deviceKind.rawValue
                                            : body.deviceName,
                                        deviceKind: body.deviceKind.rawValue,
                                        verifyCode: Self.randomCode(),
                                        requestedAtEpoch: now,
                                        expiresAtEpoch: now + Self.pairRequestTTLSeconds,
                                        remoteAddress: request.remoteAddress)
        lock.lock()
        pendingRequests[approval.id] = PendingPairRequest(approval: approval,
                                                          clientToken: clientToken,
                                                          state: .pending,
                                                          response: nil)
        lock.unlock()

        onPairRequest?(approval)
        return .json(HostPairPending(requestID: approval.id,
                                     verifyCode: approval.verifyCode,
                                     hostID: store.hostID,
                                     hostName: hostName(),
                                     expiresAtEpoch: approval.expiresAtEpoch))
    }

    /// 手机轮询：pending / approved（带令牌）/ denied / expired。
    private func handlePairRequestStatus(_ request: HostHTTPRequest) -> HostHTTPResponse {
        guard let requestID = request.query["id"],
              let clientToken = request.query["token"]
        else { return .error(400, "缺少 id 或 token") }

        let now = Int(Date().timeIntervalSince1970)
        prunePending(now: now)
        lock.lock()
        guard var pending = pendingRequests[requestID],
              pending.clientToken == clientToken else {
            lock.unlock()
            return .json(HostPairStatusResponse(state: .unknown))
        }
        if pending.state == .pending, now >= pending.approval.expiresAtEpoch {
            pending.state = .expired
        }
        let state = pending.state
        let pair = pending.response
        // 令牌只交付一次：手机取到后就删掉这条请求。
        if state != .pending {
            pendingRequests[requestID] = nil
        } else {
            pendingRequests[requestID] = pending
        }
        lock.unlock()
        return .json(HostPairStatusResponse(state: state, pair: pair))
    }

    /// 用户在 Mac 上点了「允许」：立刻登记设备并生成令牌，手机下一次轮询即可拿到。
    @discardableResult
    public func approvePairRequest(id: String) -> Bool {
        let now = Int(Date().timeIntervalSince1970)
        lock.lock()
        guard var pending = pendingRequests[id],
              pending.state == .pending,
              now < pending.approval.expiresAtEpoch else {
            lock.unlock()
            return false
        }
        let token = Self.randomToken()
        let kind = HostDeviceKind(rawValue: pending.approval.deviceKind) ?? .iphone
        let record = store.register(id: pending.approval.deviceID,
                                    name: pending.approval.deviceName,
                                    kind: kind,
                                    tokenHash: Self.hash(token),
                                    now: now)
        pending.state = .approved
        pending.response = HostPairResponse(token: token,
                                            hostID: store.hostID,
                                            hostName: hostName(),
                                            protocolVersion: HostProtocolRules.version,
                                            pairedAtEpoch: record.pairedAtEpoch)
        pendingRequests[id] = pending
        lock.unlock()
        return true
    }

    @discardableResult
    public func denyPairRequest(id: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard var pending = pendingRequests[id], pending.state == .pending else { return false }
        pending.state = .denied
        pendingRequests[id] = pending
        return true
    }

    /// 还在等用户确认的请求（菜单栏据此显示「有设备请求连接」）。
    public var pendingApprovals: [HostPairApproval] {
        prunePending(now: Int(Date().timeIntervalSince1970))
        lock.lock()
        defer { lock.unlock() }
        return pendingRequests.values
            .filter { $0.state == .pending }
            .map(\.approval)
            .sorted { $0.requestedAtEpoch < $1.requestedAtEpoch }
    }

    private func prunePending(now: Int) {
        lock.lock()
        pendingRequests = pendingRequests.filter { now < $0.value.approval.expiresAtEpoch + 60 }
        lock.unlock()
    }

    // MARK: - 限流

    private func isRateLimited(now: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        failureTimes.removeAll { now - $0 >= Self.failureWindowSeconds }
        return failureTimes.count >= Self.maxFailures
    }

    private func recordFailure(now: Int) {
        lock.lock()
        failureTimes.append(now)
        lock.unlock()
    }

    // MARK: - 随机与哈希

    /// 6 位十进制、首位非 0：与技能码同一手感，输入成本一致。
    private static func randomCode() -> String {
        String(Int.random(in: 100_000...999_999))
    }

    private static func randomToken() -> String {
        let key = SymmetricKey(size: .bits256)
        return key.withUnsafeBytes { bytes in
            Data(bytes)
                .base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
        }
    }

    /// 请求 ID：32 位十六进制，够随机，也方便放 URL query。
    private static func randomRequestID() -> String {
        SymmetricKey(size: .bits128).withUnsafeBytes { bytes in
            Data(bytes).map { String(format: "%02x", $0) }.joined()
        }
    }

    private static func hash(_ token: String) -> String {
        SHA256.hash(data: Data(token.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }
}