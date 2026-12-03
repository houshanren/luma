import SwiftUI
import AppKit
import CoreGraphics
import LumaContentCore

extension SettingsView {

    var storagePage: some View {
        Form {
            Section {
                connectedRow(
                    icon: "externaldrive",
                    badge: "盘",
                    tint: LumaBrand.violet,
                    title: "网络存储",
                    detail: cloud.networkMounts.isEmpty
                        ? "未连接 · 支持网盘、SMB 与 WebDAV"
                        : cloud.networkMounts.prefix(3).map(\.name).joined(separator: " · "),
                    online: !cloud.networkMounts.isEmpty,
                    action: "管理"
                ) { store.navigate(to: .cloudStorages) }

                connectedRow(
                    icon: "folder",
                    badge: "本",
                    tint: Color(red: 0.58, green: 0.50, blue: 0.42),
                    title: "本地存储",
                    detail: cloud.localMounts.isEmpty
                        ? "未接入 · 微信 / 钉钉 / 飞书或任意本机文件夹"
                        : cloud.localMounts.prefix(3).map(\.name).joined(separator: " · "),
                    online: !cloud.localMounts.isEmpty,
                    action: "管理"
                ) { store.navigate(to: .localStorages) }

                connectedRow(
                    icon: "square.grid.2x2",
                    badge: "站",
                    tint: LumaBrand.mint,
                    title: "网络资源",
                    detail: store.catalogModel.sources.isEmpty
                        ? "未连接 · 站点聚合与海报墙"
                        : "\(store.catalogModel.sources.count) 个站点",
                    online: !store.catalogModel.sources.isEmpty,
                    action: "管理"
                ) { store.navigate(to: .catalogSources) }

                connectedRow(
                    icon: "tv",
                    badge: "TV",
                    tint: LumaBrand.amber,
                    title: "网络电视",
                    detail: store.tvModel.playlists.isEmpty
                        ? "未连接 · M3U 播放列表"
                        : "\(store.tvModel.playlists.count) 个源 · \(store.tvModel.playlists.filter(\.isEnabled).count) 个已启用",
                    online: !store.tvModel.playlists.isEmpty,
                    action: "管理"
                ) { store.navigate(to: .iptv) }
            } header: {
                HStack(alignment: .firstTextBaseline) {
                    Text("已连接")
                    Spacer()
                    Text(connectedSourceCount > 0 ? "\(connectedSourceCount) 个来源正常" : "还没有连接来源")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.tertiary)
                }
                .id("sec-src-connected")
            }

            Section("添加来源") {
                HStack(spacing: 8) {
                    SourceBrandTile(monogram: "盘",
                                    tint: LumaBrand.violet,
                                    title: "网盘",
                                    detail: "阿里 / 百度 / 夸克 / 115") {
                        store.presentCloudWizard()
                    }
                    SourceBrandTile(monogram: "NAS",
                                    tint: LumaBrand.cyan,
                                    title: "NAS / WebDAV",
                                    detail: "SMB 与 WebDAV 直读") {
                        store.presentCloudWizard()
                    }
                    SourceBrandTile(monogram: "站",
                                    tint: LumaBrand.mint,
                                    title: "资源站",
                                    detail: "站点、片单与更新日历") {
                        store.presentCatalogWizard()
                    }
                    SourceBrandTile(monogram: "TV",
                                    tint: LumaBrand.amber,
                                    title: "电视源",
                                    detail: "M3U 地址或本地播放列表") {
                        store.tvModel.setEnabled(true)
                        store.tvModel.showWizard = true
                    }
                }
                .id("sec-src-add")
            }

            Section("星图资料库") {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text(AtlasCatalogLibrary.shared.isLoaded ? "catalog.sqlite" : "未加载星图资料库")
                            .font(.system(size: 12, weight: .medium))
                        Text(AtlasCatalogLibrary.shared.path ?? "星图不随安装包内置，需要手动选择一份资料库")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 8)
                    if let size = atlasFileSizeText {
                        Text(size)
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                    Button(AtlasCatalogLibrary.shared.isLoaded ? "更换…" : "加载…") {
                        AtlasCatalogLibrary.shared.presentPicker()
                    }
                    .controlSize(.small)
                    if AtlasCatalogLibrary.shared.isLoaded {
                        Button("在访达显示") { AtlasCatalogLibrary.shared.revealInFinder() }
                            .controlSize(.small)
                    }
                }
                .id("sec-src-atlas")
            }

            Section("当前图库") {
                HStack(spacing: 10) {
                    Image(systemName: "externaldrive")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Color.primary.opacity(0.06),
                                    in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text(store.containerLibraryPath.map { URL(fileURLWithPath: $0).lastPathComponent }
                             ?? "未连接图库容器")
                            .font(.system(size: 12, weight: .medium))
                        Text(store.containerLibraryPath ?? "系统「照片」图库使用系统存储")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 8)
                    Button("在访达显示") {
                        if let path = store.containerLibraryPath {
                            NSWorkspace.shared.selectFile(path, inFileViewerRootedAtPath: "")
                        }
                    }
                    .controlSize(.small)
                    .disabled(store.containerLibraryPath == nil)
                    Button("切换图库…") { store.presentLibraryPicker() }
                        .controlSize(.small)
                    Button("新建图库…") { store.beginNewLibraryFlow() }
                        .controlSize(.small)
                }
                Text("共 \(store.visibleCount.formatted()) 项 · 索引、标签与设置随这个图库保存")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .id("sec-library")
            }

            Section("导入与最近删除") {
                Toggle("将最后一层文件夹创建为相簿", isOn: Bindable(settings).importCreateAlbumsFromFolders)
                Toggle("保留上层文件夹结构", isOn: Bindable(settings).importPreserveFolderStructure)
                    .disabled(!settings.importCreateAlbumsFromFolders)
                Toggle("跳过完全相同的文件", isOn: Bindable(settings).importSkipExactDuplicates)
                Toggle("导入后校验拷贝", isOn: Bindable(settings).importVerifyCopies)
                Picker("最近删除保留", selection: Bindable(settings).trashRetentionDays) {
                    Text("7 天").tag(7)
                    Text("30 天").tag(30)
                    Text("90 天").tag(90)
                    Text("永不").tag(0)
                }
                .pickerStyle(.segmented)
                .id("sec-import")
            }

            Section("索引与备份") {
                VaultSettingsView()
                    .id("sec-vault")
            }

            Section {
                HStack(alignment: .center, spacing: 16) {
                    SettingsDonut(segments: [
                        (thumbnailCacheSize, Color.accentColor),
                        (videoCacheSize, LumaBrand.cyan),
                        (localModelBytes, LumaBrand.violet)
                    ])
                    .overlay {
                        VStack(spacing: 1) {
                            if statsReady {
                                Text(byteText(thumbnailCacheSize + videoCacheSize + localModelBytes))
                                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                            } else {
                                SettingsSkeleton(width: 36, height: 8)
                            }
                            Text("本机占用")
                                .font(.system(size: 8.5))
                                .foregroundStyle(.tertiary)
                        }
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        legendRow("缩略图缓存", bytes: thumbnailCacheSize, color: Color.accentColor)
                        legendRow("视频转码", bytes: videoCacheSize, color: LumaBrand.cyan)
                        legendRow("本地模型", bytes: localModelBytes, color: LumaBrand.violet)
                        Divider().opacity(0.35)
                        HStack(spacing: 5) {
                            Text("\(store.visibleCount.formatted()) 项")
                            Text("·")
                            Text("上次备份 \(lastBackupText)")
                        }
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 4)
                .id("sec-space")
            }
            .listRowBackground(Color.clear)

            Section {
                HStack(spacing: 10) {
                    Image(systemName: "photo.stack")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text("缩略图缓存")
                            .font(.system(size: 12, weight: .medium))
                        Text("系统照片与网盘缩略图 · 清理后自动重建")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                        cacheBar(thumbnailCacheSize,
                                 max: max(thumbnailCacheSize, videoCacheSize),
                                 color: .accentColor)
                    }
                    Spacer()
                    Text(byteText(thumbnailCacheSize))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Button("清理") {
                        Task {
                            // 删除在后台做完再归零，避免「界面显示已清空、文件还在」。
                            await store.clearCloudThumbnailCache()
                            await store.clearSystemThumbnailCache()
                            thumbnailCacheSize = 0
                        }
                    }
                    .controlSize(.small)
                }
                HStack(spacing: 10) {
                    Image(systemName: "play.rectangle")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text("视频转码缓存")
                            .font(.system(size: 12, weight: .medium))
                        Text("边下边播与完整转码的临时分片")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                        cacheBar(videoCacheSize,
                                 max: max(thumbnailCacheSize, videoCacheSize),
                                 color: LumaBrand.cyan)
                    }
                    Spacer()
                    Text(byteText(videoCacheSize))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Button("清理") {
                        VideoCache.luma.clear()
                        videoCacheSize = 0
                    }
                    .controlSize(.small)
                }
                HStack(spacing: 10) {
                    Image(systemName: "photo.stack")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text("海报缓存上限")
                            .font(.system(size: 12, weight: .medium))
                        Text("网络资源与影院的封面；超出后按最久未使用淘汰")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker("", selection: Binding(
                        get: { settings.posterCacheLimitGB },
                        set: { value in
                            settings.posterCacheLimitGB = value
                            CatalogArtworkCache.trimToLimit()
                        }
                    )) {
                        ForEach([1, 5, 10, 20, 50], id: \.self) { value in
                            Text("\(value) GB").tag(value)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 100)
                }
                HStack(spacing: 10) {
                    Image(systemName: "cpu")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text("本地模型")
                            .font(.system(size: 12, weight: .medium))
                        Text(localModelSizeText)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("管理") { selectedTab = .vision }
                        .controlSize(.small)
                }
            }

            Section("诊断") {
                HStack(spacing: 10) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text("导出诊断报告")
                            .font(.system(size: 12, weight: .medium))
                        Text(diagnosticsMessage ?? "只含版本、系统、图库路径与最近日志")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button("导出") {
                        let url = Diagnostics.exportReport(libraryPath: store.containerLibraryPath)
                        diagnosticsMessage = url == nil ? "导出失败，请查看日志" : "已导出到桌面"
                    }
                    .controlSize(.small)
                }
                HStack(spacing: 10) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text("AI 总结最近日志")
                            .font(.system(size: 12, weight: .medium))
                        Text("需要先在「智能」里配置模型")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(aiAssist.diagnosticsLoading ? "读日志中…" : "总结") {
                        Task { await store.summarizeDiagnostics() }
                    }
                    .controlSize(.small)
                    .disabled(aiAssist.diagnosticsLoading)
                }
                HStack(spacing: 10) {
                    Image(systemName: "sliders")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text("大图库自查")
                            .font(.system(size: 12, weight: .medium))
                        Text("测量关键词、搜索与重复分组耗时")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("开始") { showPerformance = true }
                        .controlSize(.small)
                        .id("sec-diagnose")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .formStyle(.grouped)
    }

    func connectedRow(icon: String,
                              badge: String? = nil,
                              tint: Color = .secondary,
                              title: String,
                              detail: String,
                              online: Bool = true,
                              action: String,
                              handler: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            if let badge {
                Text(badge)
                    .font(.system(size: badge.count > 1 ? 9 : 12.5, weight: .heavy, design: .rounded))
                    .foregroundStyle(tint)
                    .frame(width: 26, height: 26)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(tint.opacity(0.16)))
                    .overlay {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(tint.opacity(0.18), lineWidth: 0.6)
                    }
                    .overlay(alignment: .bottomTrailing) {
                        // 状态灯：有没有连上，不用读文字。
                        Circle()
                            .fill(online ? Color.green : Color.secondary.opacity(0.45))
                            .frame(width: 6, height: 6)
                            .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 1.2))
                            .offset(x: 2, y: 2)
                    }
            } else {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .background(Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 5) {
                    Text(title)
                        .font(.system(size: 12, weight: .medium))
                    Text(online ? "已连接" : "未连接")
                        .font(.system(size: 8.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(online ? Color.green : Color.secondary)
                        .padding(.horizontal, 4.5)
                        .padding(.vertical, 1)
                        .background((online ? Color.green : Color.secondary).opacity(0.10),
                                    in: Capsule())
                }
                Text(detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Button(action) { handler() }
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(Color.accentColor.opacity(0.10), in: Capsule())
                .overlay {
                    Capsule().strokeBorder(Color.accentColor.opacity(0.20), lineWidth: 0.6)
                }
                .buttonStyle(.plain)
        }
        .settingsRowHover()
    }

    /// 缓存占比条：宽度按各项缓存的最大值换算，和设计稿的空间总览一致。
    func cacheBar(_ value: Int64, max maxValue: Int64, color: Color) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.07))
                Capsule()
                    .fill(color.opacity(0.65))
                    .frame(width: max(4, proxy.size.width * CGFloat(Double(value) / Double(max(maxValue, 1)))))
            }
        }
        .frame(height: 3)
        .padding(.top, 3)
    }

    func byteText(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}


struct StorageStatTile: View {
    let title: String
    let value: String
    let unit: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if let unit {
                    Text(unit)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.6)
        }
    }
}
