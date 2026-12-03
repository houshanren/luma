import Foundation

/// 主机能力：与 `HostFeatureFlags` 的五个字段一一对应。
/// 客户端不自己记「哪些页签」——页签该不该出现由这里的能力位决定。
public enum HostCapability: String, CaseIterable, Sendable {
    case library
    case cinema
    /// 网络资源（资源站）。
    case catalog
    case television
    /// 网络存储（网盘）。
    case cloud
}

/// `/v1/info` 的两个判定：协议版本对不对得上、主机开了哪些能力。
///
/// 这是 mac / iOS / Android / Windows 共用的**唯一**一份判定：
/// 三端各写一遍「这个功能你这版没有」，迟早会出现一端能点、一端点进去报错。
/// 纯逻辑，不含平台假设，也不碰网络。
public enum HostCompatibility {
    public enum Status: Equatable, Sendable {
        case compatible
        /// 主机协议比本端旧：该升级的是运行主机的那台 Mac。
        case hostOutdated
        /// 主机协议比本端新：该升级的是这台设备。
        case clientOutdated
    }

    /// 协议版本是「破坏性改动才 +1」，所以只有完全相等才算兼容。
    public static func status(hostVersion: Int,
                              clientVersion: Int = HostProtocolRules.version) -> Status {
        if hostVersion == clientVersion { return .compatible }
        return hostVersion < clientVersion ? .hostOutdated : .clientOutdated
    }

    /// 版本不一致时给人看的一句话；一致时返回 nil。
    public static func message(_ status: Status) -> String? {
        switch status {
        case .compatible:
            return nil
        case .hostOutdated:
            return "这台 Mac 上的拾光版本偏旧，更新后再连。"
        case .clientOutdated:
            return "设备上的拾光版本偏旧，更新 App 后再连。"
        }
    }
}

public extension HostInfoResponse {
    /// 与主机的协议兼容情况。
    var compatibility: HostCompatibility.Status {
        HostCompatibility.status(hostVersion: protocolVersion)
    }

    /// 主机声明这个能力可用吗。只回答「主机怎么说」，本端要不要露出还要看本地设置。
    func hostEnables(_ capability: HostCapability) -> Bool {
        switch capability {
        case .library: return features.library
        case .cinema: return features.cinema
        case .catalog: return features.catalog
        case .television: return features.television
        case .cloud: return features.cloud
        }
    }
}