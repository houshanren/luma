import Foundation

/// 台标地址归一化。
///
/// 2026-12 起 `live.fanmingming.com` 与 `live.fanmingming.cn` 都连不通（DNS 无响应），
/// 但同一份台标仓库在 jsDelivr 有镜像。清单里 130 台还写着旧地址，
/// 这里统一改写到镜像，macOS / iPhone / iPad 都不用让用户重新导入源。
package enum TVLogoURL {
    /// 旧站 → jsDelivr 镜像。`https://live.fanmingming.com/tv/CCTV1.png`
    /// → `https://cdn.jsdelivr.net/gh/fanmingming/live@main/tv/CCTV1.png`
    package static func normalized(_ urlString: String) -> String {
        var value = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return value }
        value = value.replacingOccurrences(of: "live.fanmingming.com/tv/",
                                           with: "cdn.jsdelivr.net/gh/fanmingming/live@main/tv/")
        value = value.replacingOccurrences(of: "live.fanmingming.cn/tv/",
                                           with: "cdn.jsdelivr.net/gh/fanmingming/live@main/tv/")
        if value.hasPrefix("http://cdn.jsdelivr.net/") {
            value = "https://" + value.dropFirst("http://".count)
        }
        return value
    }
}