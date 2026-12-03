import AppKit
import SwiftUI
import LumaContentCore

extension SidebarView {
    // MARK: - Local storage

    /// 「本地存储」与「网络存储」对仗：管本机目录（微信 / 钉钉 / 飞书 / 任意文件夹），只读扫描。
    @ViewBuilder
    var localSection: some View {
        sectionHeader("本地存储", key: "local", topPadding: 8, isModule: true,
                      navigateTo: .localStorages) {
            Button("添加本地目录…") {
                store.presentCloudWizard(flow: .localDirectory)
            }
        }

        if !isCollapsed("local") {
            if localDirectoryDescriptors.isEmpty {
                Button {
                    store.presentCloudWizard(flow: .localDirectory)
                } label: {
                    HStack(spacing: LumaMetrics.sidebarRowSpacing) {
                        Image(systemName: "folder.badge.plus")
                            .font(.system(size: LumaMetrics.sidebarIconSize))
                            .foregroundStyle(.secondary)
                            .frame(width: LumaMetrics.sidebarIconColumn)
                        Text("添加本地目录…")
                            .font(.system(size: LumaMetrics.sidebarTextSize))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, LumaMetrics.sidebarRowVerticalPadding)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                ForEach(localDirectoryDescriptors) { descriptor in
                    if let mountID = descriptor.id.uuidValue,
                       let mount = cloud.mounts.first(where: { $0.id == mountID }) {
                        CloudMountSidebarRow(mount: mount,
                                             expandedMountID: $expandedCloudMountID)
                    }
                }
            }
        }
    }
}
