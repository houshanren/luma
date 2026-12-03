import Foundation
import LumaDomain

// 分享文件的格式（scope 枚举 / 文件外壳 / 编解码）在 `LumaDomain/SourceTransfer`：
// mac 与 iOS 交换的是同一个 `luma.sources` 文件，两端各写一份必然漂移。
// 这里只保留 mac 菜单需要的结果类型。

/// 导入结果：菜单据此提示「新增多少 / 跳过多少 / 失败原因」。
struct SourceTransferOutcome {
    var added = 0
    var skipped = 0
    var error: String?

    static func failure(_ message: String) -> SourceTransferOutcome {
        SourceTransferOutcome(error: message)
    }

    var summary: String {
        if let error { return error }
        if added == 0 {
            return skipped > 0 ? "没有新增：\(skipped) 个已经存在" : "文件里没有可导入的配置"
        }
        return skipped > 0
            ? "已导入 \(added) 个，跳过 \(skipped) 个已存在"
            : "已导入 \(added) 个"
    }
}