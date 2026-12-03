import SwiftUI
import AppKit

extension AIAssistantView {
    var header: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(
                        LinearGradient(colors: [Color.accentColor,
                                                Color.accentColor.opacity(0.62)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
                    .frame(width: 40, height: 40)
                    .shadow(color: Color.accentColor.opacity(0.35), radius: 9, y: 3)
                Image(systemName: "sparkles")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    Text(isInspector ? "助手" : "智能助手")
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                    if effectiveWidth >= 520 {
                        badge(store.aiConfig.provider.title)
                        badge(store.aiConfig.mode.title, icon: store.aiConfig.mode.symbol)
                            .help("当前模式：\(store.aiConfig.mode.detail)；可在输入框左侧切换")
                    }
                    if store.aiConfig.approval == .automatic {
                        HStack(spacing: 4) {
                            Image(systemName: "bolt.badge.automatic.fill")
                                .font(.system(size: 9, weight: .medium))
                            Text("自动应用")
                                .font(.system(size: 10, weight: .medium))
                        }
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Color.orange.opacity(0.12), in: Capsule())
                        .help("当前为自动应用：AI 写操作不再弹窗，可在助手设置 › 安全调整")
                    }
                }
                HStack(spacing: 6) {
                    // 侧栏只有 320–560pt，标题留白优先；把位置名放在工具提示里，避免被挤成「拾…」。
                    if !isInspector {
                        Text(contextAreaTitle)
                        Text("·")
                    }
                    Text("\(store.visibleCount.formatted()) 项")
                    Text("·")
                    Text("选中 \(store.selection.count)")
                }
                .font(.system(size: 12))
                .foregroundStyle(Color.primary.opacity(0.65))
                .lineLimit(1)
                .help("当前位置：\(contextAreaTitle)")
            }
            .layoutPriority(1)

            Spacer(minLength: 8)

            Button {
                showClearConfirm = true
            } label: {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .background(Color.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(store.aiMessages.isEmpty)
            .help("新对话（清空当前对话）")

            Button {
                openWindow(id: "ai-settings")
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .background(Color.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .help("助手设置：模型、对话、工具、技能、连接器、MCP、安全与自动化")

            if presentation.showsExpandAction {
                Button {
                    if let onExpand {
                        onExpand()
                    } else {
                        store.expandAISurface()
                    }
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .background(Color.primary.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain)
                .help(presentation == .inspector ? "展开为浮窗（⇧⌘J）" : "切换到浮窗（⇧⌘J）")
            }

            if !isInspector, let onCollapse {
                Button {
                    onCollapse()
                } label: {
                    Image(systemName: "sidebar.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .background(Color.primary.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain)
                .help("收进并排侧栏")
            }

            Button {
                // 收起时，如果正等计划 / 审批，先把这次任务收尾，避免后台悬挂。
                if store.aiPendingPlan != nil || store.aiPendingApproval != nil {
                    store.cancelAIPendingInteractions()
                }
                if let onClose {
                    onClose()
                } else if isInspector {
                    store.hideAISurface()
                } else {
                    dismiss()
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .background(Color.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .help(isInspector ? "收起侧边栏" : "关闭")
        }
        .padding(.horizontal, isCompact ? 14 : 20)
        .padding(.vertical, isCompact ? 12 : 15)
    }
}
