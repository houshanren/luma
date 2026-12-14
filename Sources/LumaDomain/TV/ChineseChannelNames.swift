import Foundation

/// 中文台名归一：繁体转简体 + 港澳台常见别名。
///
/// iOS / iPad / macOS 共用。`StringTransform.traditionalChineseToSimplified` 由系统提供，
/// 不需要再维护一份繁体字表；别名只收「确实是同一频道」的写法。
package enum ChineseChannelNames {

    /// ICU 的 ID 转换器：系统自带，不用再维护繁体字表。
    private static let t2s = StringTransform(rawValue: "Traditional-Simplified")

    package static func simplified(_ text: String) -> String {
        text.applyingTransform(t2s, reverse: false) ?? text
    }

    /// 归一后的台名 → 统一名。
    private static let aliases: [String: String] = [
        "凤凰中文": "凤凰卫视中文台",
        "凤凰中文台": "凤凰卫视中文台",
        "凤凰卫视中文": "凤凰卫视中文台",
        "凤凰资讯": "凤凰卫视资讯台",
        "凤凰资讯台": "凤凰卫视资讯台",
        "凤凰卫视资讯": "凤凰卫视资讯台",
        "凤凰香港": "凤凰卫视香港台",
        "凤凰香港台": "凤凰卫视香港台",
        "凤凰卫视香港": "凤凰卫视香港台",
    ]

    package static func canonical(_ normalized: String) -> String {
        aliases[normalized] ?? normalized
    }
}