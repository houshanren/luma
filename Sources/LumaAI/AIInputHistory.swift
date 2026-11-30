import Foundation

/// 输入框历史翻查（↑ / ↓）的纯逻辑。
///
/// 视图只负责把返回值写回输入框，翻查规则集中在这里，LumaAIChecks 可以直接断言：
/// - ↑ 空输入才载入最近一条，正在编辑时把按键让给光标；
/// - 已在翻查时继续往更早走；
/// - ↓ 回到更新的一条，越过最新一条时还原开始翻查前的草稿；
/// - 手动编辑到与历史项不同即退出翻查。
package struct AIInputHistory {
    /// 当前停在历史第几条（0 = 最近）；nil 表示不在翻查。
    package private(set) var index: Int?
    /// 开始翻查前输入框里的内容。↑ 只在空白输入时启动（有内容时让给光标），
    /// 所以这里通常是空白；保留它是为了越到最新一条时原样还原，不做隐式清空。
    package private(set) var draft = ""

    package init() {}

    /// 收集历史提问：新 → 旧、去空、去重，最多 `limit` 条。
    package static func collect(_ questions: [String], limit: Int = 50) -> [String] {
        var seen = Set<String>()
        var items: [String] = []
        for question in questions {
            let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, seen.insert(text).inserted else { continue }
            items.append(text)
            if items.count >= limit { break }
        }
        return items
    }

    /// ↑：返回要写回输入框的文字；nil 表示这次按键不处理。
    package mutating func back(history: [String], currentInput: String) -> String? {
        guard !history.isEmpty else { return nil }
        if let index, history.indices.contains(index) {
            let next = min(history.count - 1, index + 1)
            self.index = next
            return history[next]
        }
        // 正在编辑时把 ↑ 留给光标，不打断输入。
        guard currentInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        draft = currentInput
        index = 0
        return history[0]
    }

    /// ↓：返回更新的一条；越过最新一条时返回草稿。
    package mutating func forward(history: [String]) -> String? {
        guard let index else { return nil }
        if index > 0, history.indices.contains(index - 1) {
            let next = index - 1
            self.index = next
            return history[next]
        }
        self.index = nil
        return draft
    }

    /// 输入被用户改动：与当前历史项不一致时退出翻查。
    package mutating func edited(_ text: String, history: [String]) {
        guard let index else { return }
        guard history.indices.contains(index), text == history[index] else {
            self.index = nil
            return
        }
    }

    package mutating func reset() {
        index = nil
        draft = ""
    }
}

/// 停止生成时把原提问放回输入框的判定：只在输入框为空时回填，
/// 不覆盖用户已经重新写下的新问题。
package enum AIStopPromptRestore {
    package static func prompt(lastPrompt: String,
                               currentInput: String,
                               wasResponding: Bool) -> String? {
        guard wasResponding else { return nil }
        let question = lastPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return nil }
        guard currentInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return question
    }
}
