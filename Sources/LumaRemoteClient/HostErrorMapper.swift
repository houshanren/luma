import Foundation

/// 主机报错的用户文案：唯一来源。
///
/// 主机是 mac，客户端是 iPhone / iPad（Android / Windows 的文案照这一份复刻）。
/// 这段翻译以前只写在 iOS 的一个本机工具里，别的端要再写一遍；
/// 现在它跟着 `HostClient` 同一个模块，客户端层拿到的就是同一套说法。
public enum HostErrorMapper {
    /// 主机的报错多半是英文的系统串（`Could not connect to the server.`）。
    /// 直接铺给用户既不友好也看不懂，这里按常见原因翻成一句能行动的话。
    public static func text(_ raw: String) -> String {
        let value = raw.lowercased()
        if value.contains("could not connect")
            || value.contains("connection refused")
            || value.contains("network connection was lost")
            || value.contains("cannot connect to host")
            || value.contains("unreachable") {
            return "Mac 现在没响应。确认它开着「拾光 · 主机模式」，手机和它在同一个 Wi-Fi。"
        }
        if value.contains("timed out") || value.contains("timeout") {
            return "主机回应超时，可能正在忙。稍等几秒再试一次。"
        }
        if value.contains("unauthorized") || value.contains("401") {
            return "配对已经失效，重新连一次这台 Mac 就好。"
        }
        if value.contains("not found") || value.contains("404") {
            return "主机上找不到这个接口，两端版本可能不一致，升级一下再试。"
        }
        if raw.isEmpty { return "主机暂时不可用，稍后再试。" }
        return raw
    }
}