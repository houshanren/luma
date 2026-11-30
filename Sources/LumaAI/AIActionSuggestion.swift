import Foundation

/// 回答末尾「可选：① …；② …」里每一项的可执行性校验。
///
/// 模型给每项附一个方括号标识，例如 `收藏这 3 张 [photo.favorite]`、`按地点建相簿 [album.create]`。
/// 标识必须是动作注册表里的 `domain.action`，或当前可用的基础能力名。
/// 标识对不上就说明这一步当前做不到，界面不再把它渲染成按钮，只留在正文里提示。
package enum AIActionSuggestion {
    package enum Verdict: Equatable {
        /// 命中真实写动作 `domain.action`。
        case action(String)
        /// 命中当前可用的基础能力。
        case capability(String)
        /// 没有标识：无法判断，保持原有行为。
        case unmarked
        /// 有标识但当前不可执行。
        case unsupported(String)

        package var isClickable: Bool {
            if case .unsupported = self { return false }
            return true
        }
    }

    /// 解析后的一项：`index` 只给按钮编号，`title` 是点击后直接发给助手的指令。
    package struct Item: Equatable {
        package let index: Int
        package let title: String
        package let marker: String?
    }

    /// 一次「可选：…」解析的结果：可点项与降级为文字的项分开。
    package struct List: Equatable {
        package let choices: [Item]
        package let dropped: [String]
    }

    private static let marks: Set<Character> = ["①", "②", "③", "④", "⑤", "⑥", "⑦", "⑧", "⑨", "⑩"]
    private static let trimmings = CharacterSet.whitespaces
        .union(CharacterSet(charactersIn: "；;，,。.、"))

    /// 把「可选：」后面的整段拆成逐项并校验。2–6 项才成立，单项或超长返回空。
    package static func parseList(_ segment: String, webEnabled: Bool) -> List {
        var raw: [String] = []
        if segment.contains(where: { marks.contains($0) }) {
            var current = ""
            for character in segment {
                if marks.contains(character) {
                    if !current.isEmpty { raw.append(current) }
                    current = ""
                } else {
                    current.append(character)
                }
            }
            if !current.isEmpty { raw.append(current) }
        } else {
            raw = segment.split(whereSeparator: { $0 == "；" || $0 == ";" }).map(String.init)
        }

        let items = raw
            .map { stripPrefix($0.trimmingCharacters(in: trimmings)) }
            .filter { !$0.isEmpty }
        guard (2...6).contains(items.count) else { return List(choices: [], dropped: []) }

        var choices: [Item] = []
        var dropped: [String] = []
        for item in items {
            let (title, marker) = split(item)
            if verdict(for: marker, webEnabled: webEnabled).isClickable {
                choices.append(Item(index: choices.count, title: title, marker: marker))
            } else {
                dropped.append(title)
            }
        }
        return List(choices: choices, dropped: dropped)
    }

    /// 去掉「1. 」「2、」这类序号前缀。
    private static func stripPrefix(_ item: String) -> String {
        let digits = item.prefix(while: { $0.isNumber })
        guard !digits.isEmpty, digits.count <= 2 else { return item }
        let rest = item.dropFirst(digits.count)
        for separator in [". ", "、", ")", "）", ": ", "："] where rest.hasPrefix(separator) {
            return String(rest.dropFirst(separator.count)).trimmingCharacters(in: .whitespaces)
        }
        return item
    }

    /// 从一项建议里抽出尾部标识：`… [photo.favorite]` → 文本 + `photo.favorite`。
    /// 只接受 ASCII 的「域.动作」或纯能力名，避免把正文里的方括号误当成标识。
    package static func split(_ raw: String) -> (title: String, marker: String?) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasSuffix("]"), let open = trimmed.lastIndex(of: "[") else {
            return (trimmed, nil)
        }
        let inner = trimmed[trimmed.index(after: open)..<trimmed.index(before: trimmed.endIndex)]
        let marker = inner.trimmingCharacters(in: .whitespaces)
        guard !marker.isEmpty,
              marker.allSatisfy({
                  $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "_" || $0 == "-")
              }) else { return (trimmed, nil) }
        let title = String(trimmed[trimmed.startIndex..<open])
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "，,；;、。：:"))
        guard !title.isEmpty else { return (trimmed, nil) }
        return (title, marker)
    }

    /// 校验标识：先按动作 id，再按能力目录。
    /// 裸词不在能力目录里时当作正文强调（`.unmarked`），只有「域.动作」形式才会判为不可执行，
    /// 避免把「整理成 [合集] 相簿」这类写法误降级。
    package static func verdict(for marker: String?, webEnabled: Bool) -> Verdict {
        guard let marker, !marker.isEmpty else { return .unmarked }
        if AICommandRegistry.descriptor(id: marker) != nil {
            return .action(marker)
        }
        if AICapabilityCatalog.capability(id: marker) != nil {
            return AICapabilityCatalog.availableIDs(webEnabled: webEnabled).contains(marker)
                ? .capability(marker)
                : .unsupported(marker)
        }
        return marker.contains(".") ? .unsupported(marker) : .unmarked
    }
}
