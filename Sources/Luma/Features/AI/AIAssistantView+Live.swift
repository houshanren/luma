import SwiftUI
import AppKit

extension AIAssistantView {

    // MARK: - 实时时间线

    var liveStreamingRow: some View {
        HStack(alignment: .top, spacing: 10) {
            miniAvatar(tint: Color.accentColor, icon: "sparkles")
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Text(isInspector ? "助手" : "智能助手")
                        .font(.system(size: 12, weight: .semibold))
                    Text(store.aiActivity ?? "正在回答")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    takeoverButton
                    elapsedLabel
                }
                if !store.aiStreamingReasoning.isEmpty {
                    DisclosureGroup {
                        Text(store.aiStreamingReasoning)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 3)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "brain")
                                .font(.system(size: 9, weight: .semibold))
                            Text("思考中")
                                .font(.system(size: 10, weight: .medium))
                        }
                        .foregroundStyle(.secondary)
                    }
                }
                Text(store.aiStreamingText.isEmpty ? "正在思考…" : store.aiStreamingText + " ▍")
                    .font(.system(size: 12.5))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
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

    var liveToolSteps: some View {
        VStack(alignment: .leading, spacing: 4) {
            // 明确写成「工具调用」：同一个助手在一次回答里连续调用工具，不是多个 Agent。
            HStack(spacing: 4) {
                Image(systemName: "wrench.and.screwdriver")
                    .font(.system(size: 8.5, weight: .semibold))
                Text("工具调用")
                    .font(.system(size: 9.5, weight: .semibold))
            }
            .foregroundStyle(.tertiary)
            .padding(.bottom, 1)
            ForEach(Array(store.aiToolSteps.suffix(8))) { step in
                HStack(spacing: 6) {
                    Image(systemName: step.status == .running
                          ? "circle.dotted"
                          : step.status == .done ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(step.status == .running ? Color.accentColor
                                         : step.status == .done ? .green : .red)
                    Text(step.title)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    if !step.detail.isEmpty {
                        Text(step.detail)
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if let duration = step.duration {
                        Text(String(format: "%.1fs", duration))
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - 接管

    var takeoverButton: some View {
        Button {
            store.requestAITakeover()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: store.aiTakeoverRequested ? "hourglass" : "hand.raised")
                    .font(.system(size: 9, weight: .semibold))
                Text(store.aiTakeoverRequested ? "等待暂停" : "接管")
                    .font(.system(size: 9.5, weight: .medium))
            }
            .foregroundStyle(Color.primary.opacity(0.7))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Color.primary.opacity(0.06), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(store.aiTakeoverPaused)
        .help("暂停 AI，自己动手处理；完成后再决定继续或结束")
    }

    var takeoverBar: some View {
        HStack(spacing: 9) {
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 1) {
                Text("你已接管，AI 暂停中")
                    .font(.system(size: 11.5, weight: .semibold))
                Text("可以先去图库、影院或电视里处理；完成后选择继续或结束。")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            Button("结束任务") {
                store.endAITaskFromTakeover()
            }
            .buttonStyle(.plain)
            .font(.system(size: 10.5))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(0.06), in: Capsule())

            Button("继续执行") {
                store.resumeAITaskFromTakeover()
            }
            .buttonStyle(.plain)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Color.orange, in: Capsule())
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(Color.orange.opacity(0.28), lineWidth: 1)
        )
    }
}
