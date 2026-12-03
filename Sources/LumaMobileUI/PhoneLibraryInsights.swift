#if os(iOS)
import SwiftUI
import LumaDomain
import LumaMobileKit

// MARK: - 设置类页面的导航壳

/// 回忆 / 最近删除 / 体检 / 设置这四个页面既能以 sheet 打开（iPhone），
/// 也能被 iPad 侧栏 push 进来。`embedded` 为 true 时不再自带 `NavigationStack`。
struct PhoneEmbeddedPage<Content: View>: View {
    let embedded: Bool
    let content: Content

    init(embedded: Bool, @ViewBuilder content: () -> Content) {
        self.embedded = embedded
        self.content = content()
    }

    var body: some View {
        if embedded {
            content
        } else {
            NavigationStack { content }
        }
    }
}

// MARK: - 本机资产网格（回忆 / 最近删除 / 体检共用）

private struct LocalPreviewTarget: Identifiable {
    let index: Int
    var id: Int { index }
}

struct PhoneLocalAssetGrid: View {
    let assets: [MobileLocalAsset]
    var columns: Int = 4
    var limit: Int = 300

    @Environment(\.phoneTheme) private var theme
    @State private var viewer: LocalPreviewTarget?

    private var shown: [MobileLocalAsset] { Array(assets.prefix(limit)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: columns),
                      spacing: 3) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, asset in
                    Button {
                        viewer = LocalPreviewTarget(index: index)
                    } label: {
                        tile(asset)
                    }
                    .buttonStyle(.plain)
                }
            }
            if assets.count > shown.count {
                Text("还有 \(assets.count - shown.count) 项，先在照片 App 里查看")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 6)
            }
        }
        .fullScreenCover(item: $viewer) { target in
            PhoneLocalViewer(assets: shown, startIndex: target.index)
        }
    }

    private func tile(_ asset: MobileLocalAsset) -> some View {
        ZStack(alignment: .bottomTrailing) {
            theme.surface2
            MobileLocalThumb(asset: asset, pixel: 320)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            if asset.isVideo {
                Text(timecode(asset.durationMs))
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 4))
                    .padding(5)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }

    private func timecode(_ ms: Int) -> String {
        let seconds = max(0, ms / 1000)
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

// MARK: - 回忆详情

struct PhoneMemoryView: View {
    let memory: MobileMemory

    @Environment(\.dismiss) private var dismiss
    @Environment(\.phoneTheme) private var theme

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(memory.subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.text3)
                    PhoneLocalAssetGrid(assets: memory.assets, columns: 3, limit: 600)
                }
                .padding(.horizontal, PhoneSpacing.page)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .background(theme.bg)
            .navigationTitle(memory.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
    }
}

// MARK: - 最近删除

struct PhoneRecentlyDeletedView: View {
    /// iPad 侧栏 push 进来时为 true：不再自带 `NavigationStack`，交给外层提供。
    var embedded: Bool = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.phoneTheme) private var theme
    @State private var local = MobileLocalLibrary.shared
    @State private var preview: MobileTrashEntry?

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 3), count: 4)

    var body: some View {
        PhoneEmbeddedPage(embedded: embedded) { page }
            .presentationDetents([.large])
            .sheet(item: $preview) { entry in
                trashPreview(entry)
            }
    }

    private var page: some View {
        ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    if local.trash.isEmpty {
                        PhoneEmptyState(icon: "trash",
                                        title: "还没有删除记录",
                                        message: "在拾光里删除的本机照片会记在这里；照片本体进入系统「最近删除」，保留 30 天。")
                            .padding(.top, 24)
                    } else {
                        LazyVGrid(columns: columns, spacing: 3) {
                            ForEach(local.trash) { entry in
                                Button {
                                    preview = entry
                                } label: {
                                    trashTile(entry)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, PhoneSpacing.page)
                    }
                    Text("iOS 不向第三方 App 开放系统「最近删除」；这里只显示在拾光里删掉的记录。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.text4)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 4)
                }
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .background(theme.bg)
            .navigationTitle("最近删除")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !embedded {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { dismiss() }
                    }
                }
            }
            .task { local.loadTrashIfNeeded() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(local.trash.count)")
                    .font(.system(size: 30, weight: .semibold).monospacedDigit())
                    .foregroundStyle(theme.text)
                Text("项删除记录")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.text3)
                Spacer()
            }
            Text("照片已进入系统「最近删除」，30 天内在照片 App 里还能恢复。")
                .font(.system(size: 11))
                .foregroundStyle(theme.text4)
            Button {
                local.openPhotosApp()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.up.forward.app")
                        .font(.system(size: 11, weight: .semibold))
                    Text("去照片 App 恢复")
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(theme.accent)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(theme.accentSoft, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(theme.line, lineWidth: 0.5)
        }
        .padding(.horizontal, PhoneSpacing.page)
    }

    private func trashTile(_ entry: MobileTrashEntry) -> some View {
        ZStack(alignment: .bottomTrailing) {
            theme.surface2
            if let image = local.trashImage(for: entry) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: entry.isVideo ? "video" : "photo")
                    .font(.system(size: 18))
                    .foregroundStyle(theme.text4)
            }
            if entry.isVideo {
                Text("视频")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 4))
                    .padding(5)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }

    private func trashPreview(_ entry: MobileTrashEntry) -> some View {
        VStack(spacing: 14) {
            Capsule().fill(theme.line2).frame(width: 36, height: 4).padding(.top, 8)
            if let image = local.trashImage(for: entry) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 360)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            } else {
                PhoneEmptyState(icon: "photo", title: "没有保留缩略图",
                                message: "原片已经在系统「最近删除」里，请去照片 App 查看。")
            }
            VStack(spacing: 4) {
                Text(entry.name)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(theme.text)
                    .lineLimit(2)
                Text(entry.deletedAt.formatted(date: .abbreviated, time: .shortened) + " 删除")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
            }
            Button {
                local.openPhotosApp()
            } label: {
                Text("去照片 App 恢复")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 42)
                    .background(theme.accent, in: Capsule())
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 20)
        .background(theme.bg)
        .presentationDetents([.medium])
        .presentationBackground(theme.bg)
    }
}

// MARK: - 图库体检

struct PhoneHealthView: View {
    /// iPad 侧栏 push 进来时为 true：不再自带 `NavigationStack`，交给外层提供。
    var embedded: Bool = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.phoneTheme) private var theme
    @State private var local = MobileLocalLibrary.shared
    @State private var issues: [MobileHealthIssue] = []
    @State private var isScanning = false
    @State private var didScan = false
    @State private var scanTotal = 0

    var body: some View {
        PhoneEmbeddedPage(embedded: embedded) { page }
            .presentationDetents([.large])
    }

    private var page: some View {
        ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    summary
                    if isScanning {
                        PhoneLoadingCard(title: "正在体检本机图库",
                                         message: "只读元数据，不会上传或改动照片。")
                            .padding(.horizontal, PhoneSpacing.page)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(issues) { issue in
                                NavigationLink(value: issue) {
                                    row(issue)
                                }
                                .buttonStyle(.plain)
                                .disabled(issue.assets.isEmpty)
                                if issue.id != issues.last?.id {
                                    Divider()
                                        .overlay(theme.line)
                                        .padding(.leading, 54)
                                }
                            }
                        }
                        .background(theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(theme.line, lineWidth: 0.5)
                        }
                        .padding(.horizontal, PhoneSpacing.page)

                        Text("只做提示，不会自动删除或移动任何照片。")
                            .font(.system(size: 10.5))
                            .foregroundStyle(theme.text4)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.top, 4)
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .background(theme.bg)
            .navigationTitle("图库体检")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: MobileHealthIssue.self) { issue in
                PhoneHealthIssueView(issue: issue)
            }
            .toolbar {
                if !embedded {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { dismiss() }
                    }
                }
            }
            .task { await scanIfNeeded() }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(scanTotal)")
                    .font(.system(size: 30, weight: .semibold).monospacedDigit())
                    .foregroundStyle(theme.text)
                Text("项本机照片与视频")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.text3)
                Spacer()
            }
            Text("体检只看这台手机上的照片；主机图库不受影响。")
                .font(.system(size: 11))
                .foregroundStyle(theme.text4)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(theme.line, lineWidth: 0.5)
        }
        .padding(.horizontal, PhoneSpacing.page)
    }

    private func row(_ issue: MobileHealthIssue) -> some View {
        HStack(spacing: 11) {
            RoundedRectangle(cornerRadius: 9)
                .fill(theme.surface2)
                .frame(width: 32, height: 32)
                .overlay {
                    Image(systemName: issue.kind.symbol)
                        .font(.system(size: 13))
                        .foregroundStyle(issue.assets.isEmpty ? theme.text4 : theme.text2)
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(issue.kind.title)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(issue.assets.isEmpty ? theme.text3 : theme.text)
                Text(issue.kind.detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Text(issue.assets.isEmpty ? "—" : "\(issue.assets.count) 项")
                .font(.system(size: 11.5).monospacedDigit())
                .foregroundStyle(theme.text3)
            if !issue.assets.isEmpty {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.text4)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .contentShape(Rectangle())
    }

    private func scanIfNeeded() async {
        guard !didScan, !isScanning else { return }
        isScanning = true
        // 先把加载态铺出来，再读元数据；几万张的库里也不会白屏。
        await Task.yield()
        local.refreshAccess()
        let archive = local.archiveSnapshots()
        scanTotal = archive.count
        issues = MobileHealthScanner.scan(archive)
        isScanning = false
        didScan = true
    }
}

struct PhoneHealthIssueView: View {
    let issue: MobileHealthIssue

    @Environment(\.dismiss) private var dismiss
    @Environment(\.phoneTheme) private var theme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("\(issue.assets.count) 项 · \(issue.kind.detail)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.text3)
                PhoneLocalAssetGrid(assets: issue.assets, columns: 4, limit: 600)
            }
            .padding(.horizontal, PhoneSpacing.page)
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .background(theme.bg)
        .navigationTitle(issue.kind.title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(false)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("完成") { dismiss() }
            }
        }
    }
}

// MARK: - 图库设置

struct PhoneLibrarySettingsView: View {
    var hostTotal: Int = 0
    /// iPad 侧栏 push 进来时为 true：不再自带 `NavigationStack`，交给外层提供。
    var embedded: Bool = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.phoneTheme) private var theme
    @State private var local = MobileLocalLibrary.shared

    @AppStorage(SettingsKeys.mobileLibraryColumns) private var columns = 3
    @AppStorage(SettingsKeys.mobileLibraryVideoBadge) private var videoBadge = true
    @AppStorage(SettingsKeys.mobileLibrarySyncedBadge) private var syncedBadge = true

    var body: some View {
        PhoneEmbeddedPage(embedded: embedded) { page }
            .presentationDetents([.large])
    }

    private var page: some View {
        ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    section("显示") {
                        PhoneSheetRow(icon: "square.grid.3x3",
                                      title: "网格列数",
                                      subtitle: "照片页「网格」布局的密度",
                                      value: "\(columns) 列") {
                            columns = columns >= 5 ? 3 : columns + 1
                        }
                        PhoneToggleRow(title: "视频时长角标",
                                       subtitle: "在缩略图右下角显示时长",
                                       isOn: $videoBadge)
                        PhoneToggleRow(title: "已回传云勾",
                                       subtitle: "标出已经回到 Mac 的本机照片",
                                       isOn: $syncedBadge)
                    }

                    section("图库") {
                        PhoneSheetRow(icon: "photo.on.rectangle",
                                      title: "本机照片",
                                      subtitle: "手机相册里能读到的条目",
                                      value: "\(local.total) 项")
                        PhoneSheetRow(icon: "externaldrive.connected.to.line.below",
                                      title: "主机图库",
                                      subtitle: local.access.canRead ? "已连接时与主机合并显示" : "本机相册未授权",
                                      value: "\(hostTotal) 项")
                        PhoneSheetRow(icon: "trash",
                                      title: "最近删除",
                                      subtitle: "系统回收站，保留 30 天",
                                      value: "\(local.trashCount) 项")
                    }

                    Text("这些设置只影响这台 iPhone 的图库显示，不会改动主机上的照片。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.text4)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 2)
                }
                .padding(.horizontal, PhoneSpacing.page)
                .padding(.top, 10)
                .padding(.bottom, 28)
            }
            .background(theme.bg)
            .navigationTitle("图库设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !embedded {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { dismiss() }
                    }
                }
            }
    }

    private func section<Content: View>(_ title: String,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(theme.text4)
                .padding(.leading, 4)
            VStack(spacing: 0) { content() }
                .padding(.horizontal, 12)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(theme.line, lineWidth: 0.5)
                }
        }
    }
}
#endif