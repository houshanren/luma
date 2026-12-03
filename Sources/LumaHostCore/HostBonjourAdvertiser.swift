import Foundation

/// 在局域网里广播 `_luma._tcp`：iPhone 打开配对页就能直接看到这台 Mac，
/// 不用手输 IP，也不用猜端口。
///
/// TXT 里带齐客户端要用的全部信息：
/// `id` 主机身份（与令牌绑定的 hostID 一致）、`name` 显示名、`proto` 协议版本、
/// `pair` 是否需要配对、`ip` / `port` 实际可连地址。
/// 把 ip 写进 TXT 是为了避开 `.local` 名称解析在各家路由器上的差异。
public final class HostBonjourAdvertiser: NSObject, NetServiceDelegate {

    public static let serviceType = "_luma._tcp."

    private var service: NetService?
    private var name: String
    private var port: UInt16
    private var txt: [String: String]
    /// 发布是否已经成功：TXT 只能在对端可见后更新，早于发布的改动先攒着。
    private var isPublished = false

    public init(name: String, port: UInt16, txt: [String: String]) {
        self.name = name
        self.port = port
        self.txt = txt
        super.init()
    }

    public func start() {
        stop()
        guard port > 0 else { return }
        let service = NetService(domain: "local.",
                                 type: Self.serviceType,
                                 name: name,
                                 port: Int32(port))
        service.delegate = self
        service.setTXTRecord(NetService.data(fromTXTRecord: Self.encode(txt)))
        // 只广播到常规局域网（Wi-Fi / 有线）；P2P（AWDL）留给隔空投送，这里不需要。
        service.includesPeerToPeer = false
        service.publish()
        self.service = service
    }

    public func stop() {
        service?.stop()
        service = nil
        isPublished = false
    }

    /// 地址或配对状态变了：同一个服务只换 TXT，不重新发布，手机那边不会闪一下。
    public func update(name: String? = nil, port: UInt16? = nil, txt: [String: String]? = nil) {
        if let name { self.name = name }
        if let port { self.port = port }
        if let txt { self.txt = txt }
        guard let service else { return }
        if let port, service.port != Int32(port) {
            // 端口变了只能重新发布（NetService 的 port 只读）。
            start()
            return
        }
        if isPublished {
            service.setTXTRecord(NetService.data(fromTXTRecord: Self.encode(self.txt)))
        }
    }

    public var isRunning: Bool { service != nil }

    // MARK: - NetServiceDelegate

    public func netServiceDidPublish(_ sender: NetService) {
        isPublished = true
        NSLog("[LumaHost] Bonjour 已发布：\(sender.name) · \(sender.type) · \(sender.port)")
    }

    public func netService(_ sender: NetService, didNotPublish errorDict: [String: NSNumber]) {
        isPublished = false
        NSLog("[LumaHost] Bonjour 发布失败：\(errorDict)")
    }

    // MARK: - TXT

    private static func encode(_ txt: [String: String]) -> [String: Data] {
        txt.mapValues { Data($0.utf8) }
    }
}