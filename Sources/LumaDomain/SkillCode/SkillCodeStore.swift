import Foundation

// MARK: - 技能码服务端状态机
//
// 只做与存储无关的规则：签发、兑换、落库调度、撤销、限流。
// 真正的源写入由调用方通过 `SourceInstaller` 注入，因此这里不依赖 CatalogSource / TVPlaylist。
//
// 顺序上有个关键点：签发时还不知道用户设备公钥，所以码表里存的是源配置明文，
// 等客户端 resolve 带上公钥的那一刻才封装信封。这也让「同一码换设备无法复用」成立。

public struct SkillCodeError: Error, Equatable {
    public let failure: SkillCodeFailure
    public init(code: SkillCodeFailureCode, message: String) {
        self.failure = SkillCodeFailure(code: code, message: message)
    }
}

public final class SkillCodeStore {

    /// 把一条解密后的源写进主机。返回 true 表示新增，false 表示已存在被跳过。
    public typealias SourceInstaller = (SkillSourceConfig) throws -> Bool

    public struct Limits {
        /// 同一设备每小时最多尝试次数。
        public var attemptsPerHour = 10
        /// 连续失败多少次锁定。
        public var maxConsecutiveFailures = 5
        /// 锁定时长（秒）。
        public var lockSeconds = 15 * 60

        public init() {}
    }

    public struct Issued {
        public var code: String
        public var codeID: String
        public var expiresAtEpoch: Int
        public var previews: [SkillSourcePreview]
    }

    private struct Entry: Codable {
        var codeID: String
        var code: String
        var sources: [SkillSourceConfig]
        var previews: [SkillSourcePreview]
        var expiresAtEpoch: Int
        var oneTime: Bool
        var boundDeviceID: String?
        var consumedAtEpoch: Int?
        var revoked = false
    }

    /// 落盘结构：码表 + 使用记录。`codeByID` 在加载时重建，不必存。
    private struct Snapshot: Codable {
        var entries: [String: Entry] = [:]
        var history: [String: [SkillCodeHistoryItem]] = [:]
    }

    private let limits: Limits
    private let now: () -> Int
    private let makeCode: () -> String
    /// 码表落盘位置。为 nil 时纯内存，适合检查用例。
    private let storageURL: URL?

    private let lock = NSLock()
    private var entriesByCode: [String: Entry] = [:]
    private var codeByID: [String: String] = [:]
    private var attempts: [String: [Int]] = [:]
    private var consecutiveFailures: [String: Int] = [:]
    private var lockedUntil: [String: Int] = [:]
    private var history: [String: [SkillCodeHistoryItem]] = [:]

    /// - Parameters:
    ///   - storageURL: 落盘位置；nil 表示只放内存。
    ///   - now: 当前秒级时间戳，测试可注入。
    ///   - makeCode: 生成 5 位码，测试可注入；生产用随机数。
    public init(storageURL: URL? = nil,
                limits: Limits = Limits(),
                now: @escaping () -> Int = { Int(Date().timeIntervalSince1970) },
                makeCode: @escaping () -> String = SkillCodeStore.randomCode) {
        self.storageURL = storageURL
        self.limits = limits
        self.now = now
        self.makeCode = makeCode
        loadFromDisk()
    }

    /// 5 位十进制短码，10000–99999。
    public static func randomCode() -> String {
        String(Int.random(in: SkillCodeRules.minimumValue...SkillCodeRules.maximumValue))
    }

    // MARK: - 签发

    public func issue(sources: [SkillSourceConfig],
                      ttlSeconds: Int = 24 * 3600,
                      oneTime: Bool = true) throws -> Issued {
        guard !sources.isEmpty else {
            throw SkillCodeError(code: .invalidFormat, message: "没有可下发的源")
        }

        lock.lock()
        defer { lock.unlock() }

        var code = makeCode()
        var collisions = 0
        while entriesByCode[code] != nil {
            collisions += 1
            guard collisions <= 200 else {
                throw SkillCodeError(code: .invalidFormat, message: "短码空间已满")
            }
            code = makeCode()
        }

        let codeID = UUID().uuidString
        let expiresAt = now() + ttlSeconds
        let previews = sources.map(Self.preview(for:))
        entriesByCode[code] = Entry(codeID: codeID,
                                    code: code,
                                    sources: sources,
                                    previews: previews,
                                    expiresAtEpoch: expiresAt,
                                    oneTime: oneTime)
        codeByID[codeID] = code
        persistLocked()
        return Issued(code: code, codeID: codeID, expiresAtEpoch: expiresAt, previews: previews)
    }

    // MARK: - 兑换

    public func resolve(code rawCode: String,
                        deviceID: String,
                        devicePublicKey: String) throws -> SkillCodeResolveResponse {
        guard let code = SkillCodeRules.normalize(rawCode) else {
            throw SkillCodeError(code: .invalidFormat, message: "技能码格式不正确")
        }

        lock.lock()
        defer { lock.unlock() }

        let nowEpoch = now()
        try enforceRateLimit(deviceID: deviceID, now: nowEpoch)
        recordAttempt(deviceID: deviceID, now: nowEpoch)

        guard let entry = entriesByCode[code] else {
            registerFailure(deviceID: deviceID, now: nowEpoch)
            // 不给「不存在 / 已过期」的区分，避免被用来探测码空间。
            throw SkillCodeError(code: .expired, message: "技能码不可用")
        }
        if entry.revoked || nowEpoch > entry.expiresAtEpoch {
            registerFailure(deviceID: deviceID, now: nowEpoch)
            throw SkillCodeError(code: .expired, message: "技能码已过期")
        }
        if entry.consumedAtEpoch != nil {
            registerFailure(deviceID: deviceID, now: nowEpoch)
            throw SkillCodeError(code: .alreadyUsed, message: "技能码已被使用")
        }
        if let bound = entry.boundDeviceID, bound != deviceID {
            registerFailure(deviceID: deviceID, now: nowEpoch)
            throw SkillCodeError(code: .deviceMismatch, message: "技能码已在其他设备上使用")
        }

        let sealed: String
        do {
            sealed = try SkillCodeEnvelope.seal(entry.sources, devicePublicKeyBase64: devicePublicKey)
        } catch {
            throw SkillCodeError(code: .signatureInvalid, message: "设备公钥无法用于加密")
        }

        if entriesByCode[code]?.boundDeviceID == nil {
            entriesByCode[code]?.boundDeviceID = deviceID
            persistLocked()
        }
        consecutiveFailures[deviceID] = 0

        return SkillCodeResolveResponse(codeID: entry.codeID,
                                        expiresAtEpoch: entry.expiresAtEpoch,
                                        sealedPayload: sealed,
                                        sources: entry.previews)
    }

    // MARK: - 落库

    public func consume(codeID: String,
                        deviceID: String,
                        sources: [SkillSourceConfig],
                        installer: SourceInstaller) throws -> SkillCodeApplyResponse {
        lock.lock()
        guard let code = codeByID[codeID], let snapshot = entriesByCode[code] else {
            lock.unlock()
            throw SkillCodeError(code: .expired, message: "技能码不可用")
        }
        let nowEpoch = now()
        if snapshot.revoked || nowEpoch > snapshot.expiresAtEpoch {
            lock.unlock()
            throw SkillCodeError(code: .expired, message: "技能码已过期")
        }
        if snapshot.consumedAtEpoch != nil {
            lock.unlock()
            throw SkillCodeError(code: .alreadyUsed, message: "技能码已被使用")
        }
        if let bound = snapshot.boundDeviceID, bound != deviceID {
            lock.unlock()
            throw SkillCodeError(code: .deviceMismatch, message: "技能码已在其他设备上使用")
        }
        lock.unlock()

        // 写入在锁外进行：安装源可能涉及磁盘与网络。
        var addedCinema = 0
        var addedCatalog = 0
        var addedTelevision = 0
        var skipped = 0
        for config in sources {
            let added = (try? installer(config)) ?? false
            guard added else {
                skipped += 1
                continue
            }
            switch config.kind {
            case .cinema: addedCinema += 1
            case .catalog: addedCatalog += 1
            case .television: addedTelevision += 1
            }
        }

        lock.lock()
        entriesByCode[code]?.boundDeviceID = deviceID
        if snapshot.oneTime {
            entriesByCode[code]?.consumedAtEpoch = nowEpoch
        }
        history[deviceID, default: []].append(SkillCodeHistoryItem(codeID: codeID,
                                                          code: code,
                                                          usedAtEpoch: nowEpoch,
                                                          sourceCount: sources.count))
        persistLocked()
        lock.unlock()

        return SkillCodeApplyResponse(addedCinema: addedCinema,
                                      addedCatalog: addedCatalog,
                                      addedTelevision: addedTelevision,
                                      skipped: skipped)
    }

    // MARK: - 撤销与记录

    public func revoke(codeID: String) {
        lock.lock()
        defer { lock.unlock() }
        guard let code = codeByID[codeID] else { return }
        entriesByCode[code]?.revoked = true
        persistLocked()
    }

    public func history(deviceID: String) -> [SkillCodeHistoryItem] {
        lock.lock()
        defer { lock.unlock() }
        return history[deviceID] ?? []
    }

    // MARK: - 限流

    private func enforceRateLimit(deviceID: String, now nowEpoch: Int) throws {
        if let until = lockedUntil[deviceID], nowEpoch < until {
            throw SkillCodeError(code: .rateLimited, message: "尝试过于频繁，请稍后再试")
        }
        let recent = (attempts[deviceID] ?? []).filter { nowEpoch - $0 < 3600 }
        attempts[deviceID] = recent
        if recent.count >= limits.attemptsPerHour {
            throw SkillCodeError(code: .rateLimited, message: "尝试次数过多，请稍后再试")
        }
    }

    private func recordAttempt(deviceID: String, now nowEpoch: Int) {
        attempts[deviceID, default: []].append(nowEpoch)
    }

    private func registerFailure(deviceID: String, now nowEpoch: Int) {
        let count = (consecutiveFailures[deviceID] ?? 0) + 1
        consecutiveFailures[deviceID] = count
        if count >= limits.maxConsecutiveFailures {
            lockedUntil[deviceID] = nowEpoch + limits.lockSeconds
            consecutiveFailures[deviceID] = 0
        }
    }

    // MARK: - 持久化

    private func loadFromDisk() {
        guard let storageURL,
              let data = try? Data(contentsOf: storageURL),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data)
        else { return }

        let nowEpoch = now()
        // 过期超过一天的码没有保留价值，加载时顺手清掉，避免文件无限增长。
        let kept = snapshot.entries.filter { nowEpoch - $0.value.expiresAtEpoch < 24 * 3600 }
        entriesByCode = kept
        codeByID = Dictionary(uniqueKeysWithValues: kept.values.map { ($0.codeID, $0.code) })
        history = snapshot.history
    }

    /// 调用方必须已持有 `lock`。
    private func persistLocked() {
        guard let storageURL,
              let data = try? JSONEncoder().encode(Snapshot(entries: entriesByCode, history: history))
        else { return }
        try? FileManager.default.createDirectory(at: storageURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? data.write(to: storageURL, options: .atomic)
    }

    // MARK: - 预览

    /// 预览只给名称、类型、地区与提供方，绝不带地址与账号。
    static func preview(for config: SkillSourceConfig) -> SkillSourcePreview {
        SkillSourcePreview(id: config.id,
                           kind: config.kind,
                           name: config.name,
                           region: config.region,
                           detail: config.provider)
    }
}