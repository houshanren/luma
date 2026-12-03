#if os(iOS)
import Foundation
import SwiftUI
import UIKit
import LumaDomain
import LumaMobileKit


// MARK: - 回传面板

/// 图库顶部卡片点开的回传面板：大数字、进度、缩略图多选、一键开始。
struct PhoneUploadSheet: View {
    let model: MobileHostModel

    @Environment(\.phoneTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    @State private var queue = MobileUploadQueue.shared
    @State private var local = MobileLocalLibrary.shared
    @State private var selection: Set<String> = []
    @State private var seeded = false

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 4)

    private var selectable: [MobileUploadQueue.Item] {
        queue.items.filter { !$0.phase.isFinished }
    }

    private var selectedAssets: [MobileLocalAsset] {
        selectable.filter { selection.contains($0.id) }.map(\.asset)
    }

    var body: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(theme.line2)
                .frame(width: 36, height: 4)
                .padding(.top, 8)

            header
            hero
            content
            bottomBar
        }
        .background(theme.bg)
        .presentationBackground(theme.bg)
        .presentationDetents([.large, .fraction(0.86)])
        .presentationCornerRadius(PhoneSpacing.sheetRadius)
        .presentationDragIndicator(.hidden)
        .task {
            if !local.access.canRead {
                await local.prepare()
            }
            queue.scan()
            seedSelection()
        }
        .onChange(of: queue.items.count) { _, _ in seedSelection() }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text("相册回传")
                    .font(PhoneFont.sheetTitle)
                    .foregroundStyle(theme.text)
                Text("原图直传主机 · 内容哈希去重")
                    .font(PhoneFont.caption)
                    .foregroundStyle(theme.text3)
            }
            Spacer()
            Button("关闭") { dismiss() }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(theme.accent)
        }
        .padding(.horizontal, 18)
        .padding(.top, 12)
    }

    private var hero: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(queue.pendingCount)")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundStyle(theme.accent)
                    .contentTransition(.numericText())
                Text("张待回传")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.text3)
            }
            Rectangle()
                .fill(theme.line2)
                .frame(width: 0.5, height: 34)
            VStack(alignment: .leading, spacing: 5) {
                Label(model.isOnline ? "已连接 \(model.host?.hostName ?? "Mac")" : "主机未连接",
                      systemImage: model.isOnline ? "wifi" : "wifi.slash")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(model.isOnline ? theme.ok : theme.text3)
                Text("已同步 \(queue.syncedCount) 张 · 重复的会自动跳过")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: 16)
                .fill(LinearGradient(colors: [theme.accentSoft, theme.surface2],
                                     startPoint: .topLeading,
                                     endPoint: .bottomTrailing))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 16).strokeBorder(theme.line, lineWidth: 0.5)
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
    }

    @ViewBuilder
    private var content: some View {
        if local.access == .denied {
            PhoneEmptyState(icon: "photo.badge.exclamationmark",
                            title: "本机相册没打开",
                            message: "允许访问本机照片后，才能把原图回传到 Mac。",
                            actionTitle: "去设置") {
                local.openSettings()
            }
            .padding(.top, 26)
            Spacer(minLength: 0)
        } else if queue.isScanning && queue.items.isEmpty {
            PhoneLoadingCard(title: "正在读本机相册", message: "只读元数据，很快就好。")
                .padding(.top, 24)
            Spacer(minLength: 0)
        } else if queue.items.isEmpty {
            PhoneEmptyState(icon: "checkmark.seal",
                            title: "全部回传完成",
                            message: "本机相册里的照片与视频都已经在主机上了。新拍的内容会自动出现在这里。")
                .padding(.top, 26)
            Spacer(minLength: 0)
        } else {
            if queue.isRunning { progressBar }
            ScrollView {
                LazyVGrid(columns: columns, spacing: 4) {
                    ForEach(queue.items) { item in
                        cell(item)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 10)
                .padding(.bottom, 12)
            }
        }
    }

    private var progressBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("正在回传 \(min(queue.completed + 1, queue.total))/\(queue.total)")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(theme.text)
                Text(queue.currentName)
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(theme.surface2)
                    Capsule()
                        .fill(theme.accent)
                        .frame(width: max(4, proxy.size.width * queue.progress))
                }
            }
            .frame(height: 4)
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
    }

    private func cell(_ item: MobileUploadQueue.Item) -> some View {
        let selected = selection.contains(item.id)
        let locked = item.phase.isFinished || queue.isRunning
        return ZStack(alignment: .bottomLeading) {
            MobileLocalThumb(asset: item.asset, pixel: 240)
                .frame(maxWidth: .infinity)
                .aspectRatio(1, contentMode: .fill)
                .clipped()
            LinearGradient(colors: [.clear, .black.opacity(0.42)], startPoint: .center, endPoint: .bottom)
            phaseBadge(item.phase)
                .padding(5)
            if !locked {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 17))
                    .foregroundStyle(selected ? theme.accent : .white.opacity(0.9))
                    .shadow(color: .black.opacity(0.35), radius: 2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(5)
            }
            if !selected && !locked {
                Color.black.opacity(0.25)
            }
            if item.asset.isVideo {
                Image(systemName: "video.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(.white)
                    .padding(4)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onTapGesture {
            guard !locked else { return }
            if selection.contains(item.id) { selection.remove(item.id) }
            else { selection.insert(item.id) }
        }
    }

    @ViewBuilder
    private func phaseBadge(_ phase: MobileUploadQueue.Phase) -> some View {
        switch phase {
        case .queued:
            EmptyView()
        case .uploading:
            ProgressView()
                .controlSize(.mini)
                .tint(.white)
        case .done:
            badge("已回传", color: theme.ok)
        case .duplicate:
            badge("已存在", color: theme.text2)
        case .failed:
            badge("失败", color: theme.danger)
        }
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 8.5, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(color.opacity(0.92), in: Capsule())
    }

    private var bottomBar: some View {
        VStack(spacing: 8) {
            if let message = queue.lastMessage {
                Text(message)
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 12) {
                Button(allSelected ? "取消全选" : "全选") {
                    if allSelected {
                        selection.removeAll()
                    } else {
                        selection = Set(selectable.map(\.id))
                    }
                }
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(theme.text2)
                .disabled(queue.isRunning || selectable.isEmpty)

                Spacer()

                if queue.isRunning {
                    Button("停止") { queue.cancel() }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.danger)
                        .padding(.horizontal, 18)
                        .frame(height: 38)
                        .background(theme.surface2, in: Capsule())
                } else {
                    Button {
                        queue.start(assets: selectedAssets, model: model)
                    } label: {
                        Text(selectedAssets.isEmpty ? "选择要回传的照片" : "回传 \(selectedAssets.count) 张")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(model.isOnline ? Color.white : theme.text3)
                            .padding(.horizontal, 20)
                            .frame(height: 38)
                            .background(model.isOnline ? theme.accent : theme.surface2, in: Capsule())
                    }
                    .disabled(selectedAssets.isEmpty || !model.isOnline)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
        .padding(.bottom, 18)
        .background(theme.bg)
    }

    private var allSelected: Bool {
        !selectable.isEmpty && selectable.allSatisfy { selection.contains($0.id) }
    }

    private func seedSelection() {
        guard !seeded else { return }
        guard !queue.items.isEmpty else { return }
        selection = Set(selectable.map(\.id))
        seeded = true
    }
}
#endif