import Foundation
import LumaDomain

/// 一台已配对设备的落盘记录。
///
/// 只存令牌的 SHA-256：主机自己被偷也换不回可用令牌。`lastSeenEpoch` 用于设备卡排序，
/// 写盘按分钟节流，避免每个请求都碰磁盘。
public struct HostPairedDevice: Codable, Hashable {
    public var id: String
    public var name: String
    public var kind: HostDeviceKind
    public var tokenHash: String
    public var pairedAtEpoch: Int
    public var lastSeenEpoch: Int
    /// 暂停后令牌保留、请求拒绝；老版本落盘文件没有这个字段，解码时按「启用」处理。
    public var paused: Bool

    public init(id: String,
                name: String,
                kind: HostDeviceKind,
                tokenHash: String,
                pairedAtEpoch: Int,
                lastSeenEpoch: Int,
                paused: Bool = false) {
        self.id = id
        self.name = name
        self.kind = kind
        self.tokenHash = tokenHash
        self.pairedAtEpoch = pairedAtEpoch
        self.lastSeenEpoch = lastSeenEpoch
        self.paused = paused
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, kind, tokenHash, pairedAtEpoch, lastSeenEpoch, paused
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        kind = try container.decode(HostDeviceKind.self, forKey: .kind)
        tokenHash = try container.decode(String.self, forKey: .tokenHash)
        pairedAtEpoch = try container.decode(Int.self, forKey: .pairedAtEpoch)
        lastSeenEpoch = try container.decode(Int.self, forKey: .lastSeenEpoch)
        paused = try container.decodeIfPresent(Bool.self, forKey: .paused) ?? false
    }

    /// 对外形态：不含令牌哈希。
    public var info: HostDeviceInfo {
        HostDeviceInfo(id: id,
                       name: name,
                       kind: kind,
                       pairedAtEpoch: pairedAtEpoch,
                       lastSeenEpoch: lastSeenEpoch,
                       paused: paused)
    }
}

/// 配对设备表：`Application Support/Luma/Host/Devices.json`。
///
/// 同一个 `deviceID` 再次配对时覆盖旧记录（换令牌），因此客户端重装后
/// 拿同一台设备的 ID 也能清掉失效令牌。
public final class HostDeviceStore {

    private struct Snapshot: Codable {
        var hostID: String?
        var devices: [HostPairedDevice]
    }

    private let url: URL
    private let lock = NSLock()
    private var snapshot: Snapshot
    /// 上次落盘时各设备的 `lastSeenEpoch`，用来做一分钟节流。
    private var persistedSeen: [String: Int] = [:]
    private static let seenPersistInterval = 60

    public init(storageURL: URL) {
        self.url = storageURL
        self.snapshot = Self.load(from: storageURL)
    }

    /// 主机身份：只在第一次配对时生成，之后不变；客户端用它区分「同一台主机的缓存」。
    public var hostID: String {
        lock.lock()
        defer { lock.unlock() }
        if let existing = snapshot.hostID { return existing }
        let generated = "host-" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        snapshot.hostID = generated
        save()
        return generated
    }

    public func devices() -> [HostPairedDevice] {
        lock.lock()
        defer { lock.unlock() }
        return snapshot.devices.sorted { $0.pairedAtEpoch > $1.pairedAtEpoch }
    }

    public func device(id: String) -> HostPairedDevice? {
        lock.lock()
        defer { lock.unlock() }
        return snapshot.devices.first { $0.id == id }
    }

    public func device(tokenHash: String) -> HostPairedDevice? {
        lock.lock()
        defer { lock.unlock() }
        return snapshot.devices.first { $0.tokenHash == tokenHash }
    }

    /// 记录一次配对：同 ID 覆盖，旧令牌立即失效。
    @discardableResult
    public func register(id: String,
                         name: String,
                         kind: HostDeviceKind,
                         tokenHash: String,
                         now: Int = Int(Date().timeIntervalSince1970)) -> HostPairedDevice {
        let record = HostPairedDevice(id: id,
                                      name: name,
                                      kind: kind,
                                      tokenHash: tokenHash,
                                      pairedAtEpoch: now,
                                      lastSeenEpoch: now)
        lock.lock()
        snapshot.devices.removeAll { $0.id == id }
        snapshot.devices.append(record)
        persistedSeen[id] = now
        save()
        lock.unlock()
        return record
    }

    /// 更新最近活跃时间；同一分钟内不重复写盘。
    public func touch(id: String, now: Int = Int(Date().timeIntervalSince1970)) {
        lock.lock()
        guard let index = snapshot.devices.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return
        }
        snapshot.devices[index].lastSeenEpoch = now
        let shouldPersist = now - (persistedSeen[id] ?? 0) >= Self.seenPersistInterval
        if shouldPersist {
            persistedSeen[id] = now
            save()
        }
        lock.unlock()
    }

    @discardableResult
    public func revoke(id: String) -> Bool {
        lock.lock()
        let before = snapshot.devices.count
        snapshot.devices.removeAll { $0.id == id }
        let removed = snapshot.devices.count != before
        persistedSeen[id] = nil
        if removed { save() }
        lock.unlock()
        return removed
    }

    /// 暂停 / 恢复某台设备：令牌保留，暂停期间 `authorize` 直接拒绝。
    @discardableResult
    public func setPaused(id: String, paused: Bool) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let index = snapshot.devices.firstIndex(where: { $0.id == id }),
              snapshot.devices[index].paused != paused else { return false }
        snapshot.devices[index].paused = paused
        save()
        return true
    }

    // MARK: - 落盘

    private static func load(from url: URL) -> Snapshot {
        guard let data = try? Data(contentsOf: url),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data)
        else { return Snapshot(hostID: nil, devices: []) }
        return snapshot
    }

    /// 调用方必须已持有 `lock`。
    private func save() {
        let directory = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: url, options: .atomic)
    }
}