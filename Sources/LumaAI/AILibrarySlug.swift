import Foundation

/// 图库名 → `library:` ref 的稳定组件。
/// 只用于生成可读、可跨轮引用的 slug；不包含绝对路径，避免把用户目录暴露给模型。
package enum AILibrarySlug {
    package static func make(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var result = ""
        var lastWasDash = false
        for character in trimmed {
            if character == " " || character == "\t" || character == "-" || character == "_" {
                if !result.isEmpty, !lastWasDash {
                    result.append("-")
                    lastWasDash = true
                }
            } else if character == "/" || character == "\\" || character == ":" {
                continue
            } else {
                result.append(character)
                lastWasDash = false
            }
        }
        while result.hasSuffix("-") { result.removeLast() }
        return result.isEmpty ? "library" : result
    }
}
