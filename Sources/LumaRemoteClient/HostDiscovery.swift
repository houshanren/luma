import Foundation
import Network
import Observation

/// 局域网里发现的一台拾光主机。
public struct DiscoveredHost: Identifiable, Hashable, Sendable {
    /// 主机身份（Bonjour TXT 的 `id`）：与配对时拿到的 `hostID` 一致，可用于自动重连。
    public let id: String
    public let name: String
    public let endpoint: HostEndpoint
    public let protocolVersion: Int
    public let requiresPairing: Bool

    public var address: String { endpoint.displayAddress }
}

/// 通过 Bonjour（`_luma._tcp`）找同一局域网里的 Mac 主机。
///
/// 用 `bonjourWithTXTRecord` 一次性拿到 TXT：地址、端口、身份都在里面，
/// 不需要再做 SRV / A 解析（`.local` 名称在部分路由器上解析不稳）。
@MainActor
@Observable
public final class HostDiscovery {

    public static let shared = HostDiscovery()

    public private(set) var hosts: [DiscoveredHost] = []
    public private(set) var isSearching = false
    public private(set) var lastError: String?

    private var browser: NWBrowser?
    private let queue = DispatchQueue(label: "ai.luma.host.discovery")

    public init() {}

    /// 开始找。重复调用无害。
    public func start() {
        guard browser == nil else { return }
        lastError = nil
        isSearching = true

        let parameters = NWParameters.tcp
        parameters.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_luma._tcp", domain: nil),
                                using: parameters)
        browser.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard let self else { return }
                switch state {
                case .failed(let error):
                    self.lastError = error.localizedDescription
                    self.isSearching = false
                case .cancelled:
                    self.isSearching = false
                default:
                    break
                }
            }
        }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let found = results.compactMap(Self.decode)
            Task { @MainActor in self?.absorb(found) }
        }
        browser.start(queue: queue)
        self.browser = browser
    }

    public func stop() {
        browser?.cancel()
        browser = nil
        isSearching = false
    }

    /// 按主机身份找：主机换了 IP 也能靠它把旧地址更新掉。
    public func host(id: String) -> DiscoveredHost? {
        hosts.first { $0.id == id }
    }

    // MARK: - 内部

    private func absorb(_ found: [DiscoveredHost]) {
        // 同一台主机可能同时经 Wi-Fi / 有线、或新旧两个服务广播：按身份去重，
        // 保留带真实 IP 的那条（TXT 里写了 ip 的才是当前版本的主机）。
        var unique: [String: DiscoveredHost] = [:]
        for host in found {
            guard let existing = unique[host.id] else {
                unique[host.id] = host
                continue
            }
            if existing.endpoint.host.hasSuffix(".local"), !host.endpoint.host.hasSuffix(".local") {
                unique[host.id] = host
            }
        }
        hosts = unique.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private nonisolated static func decode(_ result: NWBrowser.Result) -> DiscoveredHost? {
        guard case .service(let name, _, _, _) = result.endpoint else { return nil }

        var txt: [String: String] = [:]
        if case .bonjour(let record) = result.metadata {
            for key in ["id", "name", "ip", "port", "proto", "pair"] {
                switch record.getEntry(for: key) {
                case .string(let value)?: txt[key] = value
                case .data(let data)?: txt[key] = String(decoding: data, as: UTF8.self)
                default: break
                }
            }
        }

        // TXT 齐全才算一台拾光主机：缺 id / port 的多半是旧版本残留注册或别的服务，
        // 放进来只会变成一条点了也连不上的幽灵记录。
        guard let id = txt["id"], let port = Int(txt["port"] ?? ""), port > 0 else { return nil }

        // TXT 里有 IP 就用 IP；没有则退回服务名拼出的 `.local` 名称。
        let host = txt["ip"] ?? "\(name).local"
        return DiscoveredHost(id: id,
                              name: txt["name"] ?? name,
                              endpoint: HostEndpoint(host: host, port: port),
                              protocolVersion: Int(txt["proto"] ?? "") ?? 0,
                              requiresPairing: (txt["pair"] ?? "required") != "none")
    }
}