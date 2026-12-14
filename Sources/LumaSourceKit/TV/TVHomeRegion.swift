import Foundation
import LumaContentCore

/// 用户所在地的省级行政区（「浙江」这种两字简称）。
///
/// 地方台面板用它把「我在的省」排在省份胶囊第一位——和电视端同一套规则。
/// 探测顺序与电视端一致（myip.ipip.net → api.vore.top），结果缓存 7 天；
/// 探测失败只是不置顶，不影响面板本身。
package enum TVHomeRegion {
    private static let provinceKey = "luma.tv.homeProvince"
    private static let stampKey = "luma.tv.homeProvinceCheckedAt"
    private static let maxAge: TimeInterval = 7 * 24 * 3600

    private static let endpoints = [
        "https://myip.ipip.net",
        "https://api.vore.top/api/IPdata"
    ]

    /// 上次探测到的省份（还没探测过时为 nil）。
    package static var cached: String? {
        UserDefaults.standard.string(forKey: provinceKey)
    }

    /// 缓存过期才联网；解析不出省份时保留上一次的结果。
    package static func detectIfNeeded() async -> String? {
        let stamp = UserDefaults.standard.double(forKey: stampKey)
        if cached != nil, Date().timeIntervalSince1970 - stamp < maxAge { return cached }
        for endpoint in endpoints {
            guard let text = try? await fetch(endpoint) else { continue }
            guard let province = province(in: text) else { continue }
            UserDefaults.standard.set(province, forKey: provinceKey)
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: stampKey)
            return province
        }
        return cached
    }

    /// 从 IP 归属地接口的原文里认出省份：「来自于：浙江 杭州 联通」/ `"info1":"浙江省"` 都能认。
    static func province(in text: String) -> String? {
        let province = TVProvinces.province(for: text)
        guard let province, province != TVProvinces.central, province != TVProvinces.other else {
            return nil
        }
        return province
    }

    private static func fetch(_ address: String) async throws -> String {
        guard let url = URL(string: address) else { throw SourceError.parse("归属地地址无效") }
        let response = try await HTTPSourceTransport.shared.send(
            HTTPTransportRequest(url: url, timeout: 8),
            profile: .luma,
            retryPolicy: HTTPRetryPolicy(maxRetries: 0, baseDelay: 0.5)
        )
        guard let text = response.text else { throw SourceError.parse("归属地接口不是文本") }
        return text
    }
}