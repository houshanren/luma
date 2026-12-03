import SwiftUI
import AppKit

extension AIAssistantView {

    /// 执行轨迹里的合并项：相同文字只显示一次并计数。
    struct TraceItem: Identifiable {
        let text: String
        let count: Int
        var id: String { text }
    }

    func condensedTrace(_ items: [AIChatMessage]) -> [TraceItem] {
        var order: [String] = []
        var counts: [String: Int] = [:]
        for message in items {
            let text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            if counts[text] == nil { order.append(text) }
            counts[text, default: 0] += 1
        }
        return order.map { TraceItem(text: $0, count: counts[$0] ?? 1) }
    }

    func traceIcon(_ text: String) -> String {
        if text.hasPrefix("查看") { return "folder" }
        if text.hasPrefix("读取") { return "list.bullet" }
        if text.hasPrefix("搜索") { return "magnifyingglass" }
        if text.hasPrefix("写回") || text.contains("匹配") { return "arrow.triangle.merge" }
        if text.hasPrefix("播放") { return "play.fill" }
        if text.hasPrefix("选中") { return "cursorarrow" }
        if text.hasPrefix("压缩") || text.hasPrefix("美化") { return "wand.and.rays" }
        if text.hasPrefix("已") { return "checkmark" }
        return "circle"
    }

    func traceSummary(_ items: [TraceItem]) -> String {
        items.prefix(3)
            .map { $0.count > 1 ? "\($0.text) ×\($0.count)" : $0.text }
            .joined(separator: "  ·  ")
    }

    /// 一段连续的工具回执：合并重复步骤、默认折叠，只展示可读摘要。
    func actionGroupRow(key: String, items: [AIChatMessage]) -> some View {
        let trace = condensedTrace(items)
        let collapsed = collapsedActionGroups.contains(key)
            || (items.count > 4 && !expandedActionGroups.contains(key))
        return HStack(alignment: .top, spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.green.opacity(0.12))
                    .frame(width: 24, height: 24)
                Image(systemName: "checkmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(Color.green)
            }

            VStack(alignment: .leading, spacing: 7) {
                Button {
                    withAnimation(settings.motion.layout) {
                        if collapsed {
                            collapsedActionGroups.remove(key)
                            expandedActionGroups.insert(key)
                        } else {
                            expandedActionGroups.remove(key)
                            collapsedActionGroups.insert(key)
                        }
                    }
                } label: {
                    HStack(spacing: 7) {
                        Text("工具调用")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("\(items.count) 次")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.05), in: Capsule())
                        if trace.count < items.count {
                            Text("\(trace.count) 类")
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(.tertiary)
                        }
                        if collapsed, !trace.isEmpty {
                            Text(traceSummary(trace))
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help(trace.map(\.text).joined(separator: "\n"))
                                .padding(.leading, 2)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: collapsed ? "chevron.down" : "chevron.up")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
                .buttonStyle(.plain)
                .help(collapsed ? "展开工具调用" : "收起工具调用")

                if !collapsed {
                    VStack(spacing: 0) {
                        ForEach(Array(trace.prefix(30).enumerated()), id: \.element.id) { index, item in
                            if index > 0 {
                                Divider()
                                    .opacity(0.35)
                                    .padding(.leading, 20)
                            }
                            HStack(alignment: .center, spacing: 8) {
                                Image(systemName: traceIcon(item.text))
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                                    .frame(width: 12)
                                Text(item.text)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .textSelection(.enabled)
                                    .help(item.text)
                                if item.count > 1 {
                                    Text("×\(item.count)")
                                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                                        .foregroundStyle(.tertiary)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Color.primary.opacity(0.05), in: Capsule())
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 5)
                        }
                        if trace.count > 30 {
                            Text("还有 \(trace.count - 30) 类操作…")
                                .font(.system(size: 10))
                                .foregroundStyle(.tertiary)
                                .padding(.top, 4)
                        }
                    }
                    .padding(.leading, 1)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.035),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.primary.opacity(0.07), lineWidth: 1)
            )
        }
        .padding(.leading, 32)
    }

    /// 单条回执的兜底渲染（连续回执会走 actionGroupRow）。
    func actionRow(_ message: AIChatMessage) -> some View {
        actionGroupRow(key: "actions-" + message.id.uuidString, items: [message])
    }

    var thinkingRow: some View {
        HStack(alignment: .top, spacing: 10) {
            miniAvatar(tint: Color.accentColor, icon: "sparkles")

            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Text("智能助手")
                        .font(.system(size: 12, weight: .semibold))
                    Text(store.aiActivity ?? "正在思考")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    elapsedLabel
                }

                HStack(spacing: 9) {
                    ThinkingDots()
                    Text(store.aiToolSteps.isEmpty ? "正在为你执行，稍候…" : "正在调用工具…")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 10)
                .background(Color.primary.opacity(0.045),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color.primary.opacity(0.07), lineWidth: 1)
                )

                if !store.aiToolSteps.isEmpty {
                    liveToolSteps
                }
            }
        }
    }
}
