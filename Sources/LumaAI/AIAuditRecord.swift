import Foundation
import LumaDomain

/// 审计日志的一行：工具名、风险、成败、参数摘要与结果摘要。
/// 写入在 `LibraryStore+AIAudit`，这里只负责把 JSONL 读回可展示的结构。
package struct AIAuditRecord: Identifiable, Equatable, Sendable {
    package let id = UUID()
    package let at: Date?
    package let taskID: String
    package let tool: String
    package let risk: AIRiskLevel?
    package let isOK: Bool
    package let summary: String
    package let args: String

    package init?(jsonLine: String) {
        let trimmed = jsonLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let data = trimmed.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let tool = object["tool"] as? String,
              !tool.isEmpty else { return nil }
        at = (object["at"] as? String).flatMap { Self.parseDate($0) }
        taskID = object["task"] as? String ?? ""
        self.tool = tool
        risk = (object["risk"] as? String).flatMap(AIRiskLevel.init(rawValue:))
        isOK = object["ok"] as? Bool ?? true
        summary = object["summary"] as? String ?? ""
        args = object["args"] as? String ?? ""
    }

    /// 只读以外的风险都算写操作：可逆 / 高风险 / 外部。
    package var isWrite: Bool { risk?.isWrite ?? false }

    /// 解析整个日志文件：从新到旧，只保留前 `limit` 条。
    package static func parse(_ text: String, limit: Int = 300) -> [AIAuditRecord] {
        guard limit > 0 else { return [] }
        return text.split(separator: "\n", omittingEmptySubsequences: true)
            .suffix(limit)
            .reversed()
            .compactMap { AIAuditRecord(jsonLine: String($0)) }
    }

    private static let dateFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
}

extension AIAuditRecord {
    /// 写入端用默认选项（无毫秒）时也能解析：两种格式各试一次。
    static func parseDate(_ text: String) -> Date? {
        if let date = dateFormatter.date(from: text) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: text)
    }
}
