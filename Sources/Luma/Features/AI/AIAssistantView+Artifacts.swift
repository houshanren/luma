import SwiftUI
import AppKit

extension AIAssistantView {

    func artifactLibraryCard(_ artifact: AIArtifact) -> some View {
        Button {
            store.openAIArtifact(artifact)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.accentColor.opacity(0.10))
                        .frame(width: 30, height: 30)
                    Image(systemName: artifact.kind.symbol)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(artifact.title)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    if !artifact.detail.isEmpty {
                        Text(artifact.detail)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    HStack(spacing: 5) {
                        Text(artifact.kind.title)
                        if artifact.count > 0 { Text("· \(artifact.count) 项") }
                        Text("·")
                        Text(artifact.createdAt.formatted(date: .abbreviated, time: .omitted))
                    }
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .padding(.top, 2)
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.035),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.primary.opacity(0.07), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("从成果物库移除", role: .destructive) {
                store.removeAIArtifact(artifact)
            }
        }
        .help("打开\(artifact.kind.title)")
    }

    func artifactStrip(_ artifacts: [AIArtifact]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(artifacts) { artifact in
                Button {
                    store.openAIArtifact(artifact)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: artifact.kind.symbol)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 24, height: 24)
                            .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(artifact.title)
                                .font(.system(size: 11.5, weight: .semibold))
                                .lineLimit(1)
                            if !artifact.detail.isEmpty {
                                Text(artifact.detail)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 4)
                        if artifact.count > 0 {
                            Text("\(artifact.count)")
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .foregroundStyle(.secondary)
                        }
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("打开\(artifact.kind.title)")
            }
            if store.aiArtifactLibrary.count > artifacts.count {
                Button {
                    store.showAIArtifactSheet = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "square.stack.3d.up")
                            .font(.system(size: 9, weight: .semibold))
                        Text("全部 \(store.aiArtifactLibrary.count) 个成果物")
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("打开成果物库")
            }
        }
    }

    func undoTaskButton(_ taskID: UUID?) -> some View {
        Button {
            store.undoAITask(taskID)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 9.5, weight: .semibold))
                Text("撤销本次修改")
                    .font(.system(size: 10.5, weight: .medium))
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(0.05), in: Capsule())
        }
        .buttonStyle(.plain)
        .help("撤销这次任务里所有可逆操作")
    }

    /// 错误卡的下一步：配置类直接送到设置页，其余先给重试。
    func aiErrorActions(_ code: AIErrorCode) -> some View {
        let needsSetup = code == .missingKey || code == .unauthorized || code == .invalidBaseURL
        return HStack(spacing: 7) {
            if needsSetup {
                Button {
                    openModelSettings()
                } label: {
                    Text("去配置模型")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.accentColor, in: Capsule())
                }
                .buttonStyle(.plain)
                .help("打开设置 › AI 助手，选择提供商并填写模型与 Key")

                retryButton
            } else {
                retryButton
                Button {
                    openWindow(id: "ai-settings")
                } label: {
                    Text("助手设置")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.accentColor.opacity(0.10), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("回答深度、审批、工具与安全设置")
            }

            Spacer(minLength: 0)
            Text(code.title)
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
        }
    }

    var retryButton: some View {
        Button {
            store.regenerateAIResponse()
        } label: {
            Text("重试")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.accentColor.opacity(0.10), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    /// 打开系统设置并落在「AI 助手」分页：写完 AppStorage 再开窗，首次打开就停在正确位置。
    func openModelSettings() {
        settingsTab = .assistant
        openSettings()
    }
}
