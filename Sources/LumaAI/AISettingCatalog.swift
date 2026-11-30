import Foundation

/// `operate(app.setting.set)` 的白名单：只允许改语义清晰、可逆、即时可见的设置。
/// 凭据、AI 权限与分析参数不在允许范围，避免模型改到影响隐私或数据语义的键。
package enum AISettingCatalog {
    package enum ValueKind: Equatable {
        case boolean
        case integer(ClosedRange<Int>)
        case option([String])
    }

    package struct Entry: Equatable {
        package let key: String
        package let summary: String
        package let kind: ValueKind
    }

    package static let entries: [Entry] = [
        Entry(key: "appearance",
              summary: "外观：system / light / dark",
              kind: .option(["system", "light", "dark"])),
        Entry(key: "grid_columns",
              summary: "照片网格每行张数：2–8",
              kind: .integer(2...8)),
        Entry(key: "video.autoplay",
              summary: "打开视频时自动播放",
              kind: .boolean),
        Entry(key: "video.mute_by_default",
              summary: "视频默认静音开始",
              kind: .boolean),
        Entry(key: "viewer.filmstrip",
              summary: "查看器底部显示缩略图胶片条",
              kind: .boolean)
    ]

    package static var keys: [String] { entries.map(\.key) }

    package static func entry(key: String) -> Entry? {
        entries.first { $0.key == key }
    }

    /// 值校验：通过返回 nil，否则返回给模型看的错误文案。
    package static func validate(key: String, value: Any) -> String? {
        guard let entry = entry(key: key) else {
            return "不支持的设置键「\(key)」；可用：\(keys.joined(separator: " / "))"
        }
        switch entry.kind {
        case .boolean:
            guard value is Bool else { return "\(key) 需要 true / false" }
        case .integer(let range):
            guard let number = value as? Int, range.contains(number) else {
                return "\(key) 需要在 \(range.lowerBound)–\(range.upperBound) 之间"
            }
        case .option(let options):
            guard let text = value as? String, options.contains(text) else {
                return "\(key) 只能是 \(options.joined(separator: " / "))"
            }
        }
        return nil
    }
}
