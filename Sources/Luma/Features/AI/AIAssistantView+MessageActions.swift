import SwiftUI
import AppKit

extension AIAssistantView {

    /// 运行中已用时：让长任务有进度感。
    var elapsedLabel: some View {
        TimelineView(.periodic(from: thinkingStartedAt, by: 1)) { context in
            let seconds = max(0, Int(context.date.timeIntervalSince(thinkingStartedAt)))
            Text(seconds < 60 ? "\(seconds)s" : "\(seconds / 60)m\(seconds % 60)s")
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(.tertiary)
        }
    }

    var lastAssistantID: UUID? {
        store.aiMessages.last(where: { $0.role == .assistant })?.id
    }

    /// 思考摘要：默认折叠，避免挤占回答；端点不返回 reasoning 时不出现。
    func reasoningDisclosure(_ reasoning: String) -> some View {
        DisclosureGroup {
            Text(reasoning)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 4)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "brain")
                    .font(.system(size: 9, weight: .semibold))
                Text("思考过程")
                    .font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(.secondary)
        }
    }

    var lastUserID: UUID? {
        store.aiMessages.last(where: { $0.role == .user })?.id
    }

    /// 只对最后一条用户消息提供：截断后续回复后放回输入框，改完再发。
    func editButton(_ message: AIChatMessage) -> some View {
        Button {
            store.beginEditingAIMessage(message.id)
            inputFocused = true
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "pencil")
                    .font(.system(size: 8.5, weight: .semibold))
                Text("编辑重发")
                    .font(.system(size: 9.5, weight: .medium))
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Color.primary.opacity(0.05), in: Capsule())
        }
        .buttonStyle(.plain)
        .help("把这条消息放回输入框，这之后的回复会被移除")
    }

    /// 助手消息页脚：时间 · 用时 · 执行步数。
    func assistantMeta(_ message: AIChatMessage) -> String {
        var parts = [Self.timeFormatter.string(from: message.createdAt)]
        if let elapsed = message.elapsed, elapsed >= 0.1 {
            parts.append(String(format: "%.1fs", elapsed))
        }
        if let steps = message.toolSteps, steps > 0 {
            parts.append("工具 \(steps) 次")
        }
        if let prompt = message.promptTokens, let completion = message.completionTokens,
           prompt + completion > 0 {
            parts.append("\(prompt + completion) tok")
        }
        return parts.joined(separator: " · ")
    }

    func regenerateButton(_ message: AIChatMessage) -> some View {
        Button {
            store.regenerateAIResponse()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 8.5, weight: .semibold))
                Text(message.isError ? "重试" : "重新生成")
                    .font(.system(size: 9.5, weight: .medium))
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Color.primary.opacity(0.05), in: Capsule())
        }
        .buttonStyle(.plain)
        .help(message.isError ? "重试上一条请求" : "重新生成这条回复")
    }

    func copyButton(_ message: AIChatMessage) -> some View {
        Button {
            copy(message)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: copiedMessageID == message.id ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 8.5, weight: .semibold))
                Text(copiedMessageID == message.id ? "已复制" : "复制")
                    .font(.system(size: 9.5, weight: .medium))
            }
            .foregroundStyle(copiedMessageID == message.id ? Color.green : Color.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Color.primary.opacity(0.05), in: Capsule())
        }
        .buttonStyle(.plain)
        .help("复制这条消息")
    }

    func copy(_ message: AIChatMessage) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(message.text, forType: .string)
        withAnimation(settings.motion.hover) { copiedMessageID = message.id }
        store.showToast("已复制")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            if copiedMessageID == message.id {
                withAnimation(settings.motion.hover) { copiedMessageID = nil }
            }
        }
    }

    func miniAvatar(tint: Color, icon: String) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(
                    LinearGradient(colors: [tint.opacity(0.95), tint.opacity(0.55)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                )
                .frame(width: 24, height: 24)
                .shadow(color: tint.opacity(0.22), radius: 4, y: 1)
            Image(systemName: icon)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.white)
        }
    }
}
