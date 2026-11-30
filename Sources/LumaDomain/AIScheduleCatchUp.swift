import Foundation

/// 定时任务的补跑判定：App 关闭 / 休眠期间错过的触发点，回到前台只补一次，
/// 不会把错过的一周排成七次。规则放在这里，Store 只负责执行。
package enum AIScheduleCatchUp {
    /// 已到点、但还没跑的启用任务，按原定触发时间从早到晚排序。
    package static func missed(_ tasks: [AIScheduledTask], now: Date = Date()) -> [AIScheduledTask] {
        tasks
            .filter { task in
                guard task.isEnabled, let next = task.nextRunAt else { return false }
                return next <= now
            }
            .sorted { ($0.nextRunAt ?? .distantPast) < ($1.nextRunAt ?? .distantPast) }
    }

    /// 补跑时写进对话的提问前缀，和正常触发的「⏰ 标题」区分开。
    package static func promptPrefix(title: String) -> String {
        "⏰ 补跑 · \(title)："
    }
}
