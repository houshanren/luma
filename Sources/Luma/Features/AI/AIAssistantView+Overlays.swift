import SwiftUI
import AppKit

extension AIAssistantView {

    // MARK: - 审批

    func aiQuestionOverlay(_ question: AIQuestionRequest) -> some View {
        ZStack {
            Color.black.opacity(0.18)
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 9) {
                    humanLoopIcon("questionmark.bubble")
                    VStack(alignment: .leading, spacing: 2) {
                        humanLoopEyebrow("人在回路 · 需要你决定")
                        Text("回答后继续执行")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    Spacer(minLength: 0)
                }

                Text(question.question)
                    .font(.system(size: 12.5))
                    .fixedSize(horizontal: false, vertical: true)

                if !question.options.isEmpty {
                    VStack(spacing: 6) {
                        ForEach(Array(question.options.enumerated()), id: \.offset) { index, option in
                            questionOptionRow(index: index, option: option)
                        }
                    }
                }

                HStack(spacing: 8) {
                    TextField("也可以自己输入…", text: $questionDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                        .focused($questionFocused)
                        .onSubmit { submitQuestion() }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(Color.primary.opacity(0.05),
                                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    Button("回答") {
                        submitQuestion()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.accentColor, in: Capsule())
                    .disabled(questionDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .opacity(questionDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.5 : 1)
                }

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("没有合适的？")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Button("让助手保守继续") {
                        store.resolveAIQuestion(nil)
                        questionDraft = ""
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                }
            }
            .padding(16)
            .frame(maxWidth: 480)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.accentColor.opacity(0.18), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.18), radius: 24, y: 10)
            .padding(18)
        }
        .onAppear {
            questionDraft = ""
            hoveredQuestionOption = nil
            questionFocused = true
        }
    }

    /// 追问选项：带序号的整行按钮，悬停只做高亮，点一下即回答。
    func questionOptionRow(index: Int, option: String) -> some View {
        let hovered = hoveredQuestionOption == option
        return Button {
            submitQuestion(option)
        } label: {
            HStack(spacing: 8) {
                humanLoopNumber(index)
                Text(option)
                    .font(.system(size: 11.5, weight: .medium))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Image(systemName: "arrow.turn.down.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(hovered ? Color.accentColor : Color.secondary.opacity(0.55))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.accentColor.opacity(hovered ? 0.12 : 0.06),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(Color.accentColor.opacity(hovered ? 0.30 : 0.12), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { inside in
            withAnimation(settings.motion.hover) {
                hoveredQuestionOption = inside ? option : nil
            }
        }
    }

    func submitQuestion(_ answer: String? = nil) {
        let text = (answer ?? questionDraft).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        store.resolveAIQuestion(text)
        questionDraft = ""
    }

    func aiApprovalOverlay(_ request: AIApprovalRequest) -> some View {
        ZStack {
            Color.black.opacity(0.16)
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 9) {
                    humanLoopIcon("checkmark.shield",
                                  tint: request.highestRisk == .destructive ? .red : .accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        humanLoopEyebrow("人在回路 · 等你批准",
                                         tint: request.highestRisk == .destructive ? .red : .accentColor)
                        Text(request.title)
                            .font(.system(size: 13.5, weight: .semibold))
                    }
                    Spacer(minLength: 0)
                    riskPill(request.highestRisk)
                }

                if !request.summary.isEmpty {
                    Text(request.summary)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(request.items) { item in
                            HStack(alignment: .top, spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(.system(size: 11.5, weight: .medium))
                                    if !item.detail.isEmpty {
                                        Text(item.detail)
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer(minLength: 4)
                                riskPill(item.risk)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 7)
                            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                    }
                }
                .frame(maxHeight: 230)

                Text("允许后仍可在对话里撤销可逆操作；高风险操作会保留检查点。")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)

                HStack(spacing: 8) {
                    Button("取消") {
                        store.resolveAIApproval(.deny)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)

                    Spacer(minLength: 0)

                    if request.allowsTaskScope {
                        Button("本次都允许") {
                            store.resolveAIApproval(.allowTask)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                    }

                    if !request.memorableToolNames.isEmpty {
                        Button("始终允许") {
                            store.resolveAIApproval(.allowAlways)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                        .help("记住这些可逆写工具，之后同类操作不再确认；可在助手设置 › 安全中清除。高风险与外部连接器不会被记住。")
                    }

                    Button("允许") {
                        store.resolveAIApproval(.allowOnce)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Color.accentColor, in: Capsule())
                }
            }
            .padding(16)
            .frame(maxWidth: 520)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke((request.highestRisk == .destructive ? Color.red : Color.accentColor).opacity(0.18),
                            lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.18), radius: 24, y: 10)
            .padding(18)
        }
    }
}
