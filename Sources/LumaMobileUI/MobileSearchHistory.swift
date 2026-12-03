#if os(iOS)
import Foundation
import Observation

/// 搜索历史：最近搜过的关键词，切换页签 / 重开 App 都还在。
///
/// - 只留最近 40 个，重复词提到最前（不区分大小写）；
/// - 界面默认露出前 10 个，其余折叠，可展开、可单条删除、可清空。
@Observable
final class MobileSearchHistory {
    static let shared = MobileSearchHistory()

    /// 最多保留多少条。
    static let limit = 40
    /// 默认露出的条数，其余收起。
    static let collapsedCount = 10

    private static let key = "luma.search.history.v1"

    private(set) var words: [String]

    private init() {
        words = UserDefaults.standard.stringArray(forKey: Self.key) ?? []
    }

    /// 记一条：去掉首尾空白、忽略空串；同一个词只留一条并提到最前。
    func record(_ raw: String) {
        let word = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { return }
        var next = words.filter { $0.caseInsensitiveCompare(word) != .orderedSame }
        next.insert(word, at: 0)
        if next.count > Self.limit {
            next.removeLast(next.count - Self.limit)
        }
        guard next != words else { return }
        words = next
        persist()
    }

    func remove(_ word: String) {
        let next = words.filter { $0.caseInsensitiveCompare(word) != .orderedSame }
        guard next.count != words.count else { return }
        words = next
        persist()
    }

    func clear() {
        guard !words.isEmpty else { return }
        words = []
        persist()
    }

    private func persist() {
        UserDefaults.standard.set(words, forKey: Self.key)
    }
}
#endif