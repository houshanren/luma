import SwiftUI

/// 本地存储总览：列出已接入的本机目录（微信 / 钉钉 / 飞书 / 任意文件夹）。
/// 与「网络存储」总览同级，但只有一页卡片墙，不引入云存储的分页胶囊。
struct LocalStoragesHubView: View {
    @Environment(LibraryStore.self) private var store

    private var localMounts: [CloudMount] {
        store.cloudMounts
            .filter { $0.kind == .localDirectory }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                if localMounts.isEmpty {
                    emptyState
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 12)],
                              alignment: .leading, spacing: 12) {
                        ForEach(localMounts) { mount in
                            card(mount)
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("本地存储")
                .font(.system(size: 17, weight: .semibold))
            Text("把微信、钉钉、飞书的数据目录，或任意本机文件夹接进来。拾光只读扫描，不修改、不移动、不删除原文件。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("添加本地目录…") {
                    store.presentCloudWizard(flow: .localDirectory)
                }
                .controlSize(.small)
                Text("微信目录需要「完全磁盘访问」权限；加密的 .dat 文件会被自动跳过。")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: "folder.badge.plus")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(.secondary)
            Text("还没有本地目录")
                .font(.system(size: 13, weight: .medium))
            Text("添加一个目录后，里面的图片与视频会以网格形式出现在侧边栏「本地存储」下。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .lumaCardSurface()
    }

    private func card(_ mount: CloudMount) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(LinearGradient(colors: [Color(red: 0.76, green: 0.63, blue: 0.46),
                                                      Color(red: 0.50, green: 0.39, blue: 0.28)],
                                             startPoint: .topLeading,
                                             endPoint: .bottomTrailing))
                    Image(systemName: "folder.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 32, height: 32)

                VStack(alignment: .leading, spacing: 2) {
                    Text(mount.name)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                    Text(mount.kind.title)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Menu {
                    Button("移除", role: .destructive) {
                        store.confirmRemoveCloudMount(mount.id)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("更多操作")
            }

            Text(mount.baseURL)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)

            HStack(spacing: 8) {
                Button("打开") {
                    store.navigate(to: .cloudMount(mount.id))
                }
                .controlSize(.small)
                Spacer()
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .lumaCardSurface()
    }
}
