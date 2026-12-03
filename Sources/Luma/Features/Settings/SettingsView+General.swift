import SwiftUI
import AppKit
import CoreGraphics
import LumaContentCore

extension SettingsView {
    // MARK: - 常规

    var generalPage: some View {
        Form {
            Section("打开方式") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("双击照片时")
                            .font(.system(size: 12, weight: .medium))
                        Text(settings.photoOpenMode.title)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                    HStack(spacing: 8) {
                        ForEach(PhotoOpenMode.allCases) { mode in
                            OpenModeTile(mode: mode,
                                         selected: settings.photoOpenMode == mode,
                                         previewing: hoveringOpenMode == mode) {
                                settings.photoOpenMode = mode
                            }
                            .onHover { inside in
                                if inside {
                                    hoveringOpenMode = mode
                                } else if hoveringOpenMode == mode {
                                    hoveringOpenMode = nil
                                }
                            }
                        }
                    }
                    OpenModePreview(mode: hoveringOpenMode ?? settings.photoOpenMode,
                                    hovering: hoveringOpenMode != nil)
                        .animation(.easeOut(duration: 0.16), value: hoveringOpenMode)
                }
                .id("sec-open")
                Text("按住 ⌥ 双击，始终用系统应用打开，不改这里的选择。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }

            Section("启动与提醒") {
                VStack(alignment: .leading, spacing: 0) {
                    SettingsTimelineRow(step: 1, title: "启动时",
                                        detail: "决定打开后停在哪个页面",
                                        isLast: false) {
                        Picker("", selection: Binding(
                            get: { settings.startupRestoreLastPage },
                            set: { settings.startupRestoreLastPage = $0 }
                        )) {
                            Text("恢复上次页面").tag(true)
                            Text("图库首页").tag(false)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 190)
                    }
                    SettingsTimelineRow(step: 2, title: "打开最近的图库",
                                        detail: "跳过启动页，直接进入",
                                        isLast: false) {
                        Toggle("", isOn: Bindable(settings).openRecentLibrary)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                    }
                    SettingsTimelineRow(step: 3, title: "任务完成提醒",
                                        detail: "导入、刮削、识别结束各提醒一次",
                                        isLast: false) {
                        Toggle("", isOn: Bindable(settings).taskCompletionNotifications)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                    }
                    SettingsTimelineRow(step: 4, title: "自动检查更新",
                                        detail: "只读取版本号，不上传任何内容",
                                        isLast: true) {
                        Toggle("", isOn: Bindable(settings).autoCheckUpdates)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                    }
                }
                .id("sec-startup")
            }

            Section {
                ModuleSwitchGrid(density: .settings)
                    .padding(.vertical, 2)
                    .id("sec-modules")
            } header: {
                HStack(alignment: .firstTextBaseline) {
                    Text("功能模块")
                    Text("已启用 \(enabledModuleCount) / \(Self.trackedModuleCount)")
                        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Color.accentColor.opacity(0.10), in: Capsule())
                    Spacer()
                    Text("关闭后入口与搜索结果一起隐藏")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.tertiary)
                }
            }

            Section("权限与隐私") {
                permissionRow(
                    icon: "photo.on.rectangle",
                    title: "系统「照片」访问",
                    detail: "只读访问，不修改 Apple 原图",
                    pane: "Privacy_Photos"
                )
                permissionRow(
                    icon: "network",
                    title: "本地网络",
                    detail: "用于 NAS、WebDAV 与电视源",
                    pane: "Privacy_LocalNetwork"
                )
                Text("权限由 macOS 管理；关闭后重新打开会再询问一次。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .id("sec-privacy")
            }
        }
        .scrollContentBackground(.hidden)
        .formStyle(.grouped)
        .onChange(of: settings.moduleTelevision) { _, visible in
            guard !visible else { return }
            store.tvModel.cancelLoading()
            leaveModuleIfNeeded()
        }
        .onChange(of: settings.moduleCloud) { _, _ in leaveModuleIfNeeded() }
        .onChange(of: settings.moduleLocal) { _, _ in leaveModuleIfNeeded() }
        .onChange(of: settings.moduleCatalog) { _, _ in leaveModuleIfNeeded() }
        .onChange(of: settings.moduleCinema) { _, _ in leaveModuleIfNeeded() }
    }

    func infoRow<Trailing: View>(icon: String,
                                         title: String,
                                         detail: String,
                                         @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
                .background(Color.primary.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.vertical, 1.5)
        .settingsRowHover()
    }

    /// Form 分节标题：图标徽章 + 标题 + 一句说明，和 AI 页的编号段落保持同一套语法。
    func sectionHeader(_ title: String, icon: String, note: String) -> some View {
        HStack(spacing: 7) {
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.accentColor.opacity(0.13))
                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }
            .frame(width: 19, height: 19)
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
            Text(note)
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.top, 2)
    }

    func permissionRow(icon: String,
                               title: String,
                               detail: String,
                               pane: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
                .background(Color.primary.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                Text(detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text("由系统管理")
                .font(.system(size: 9.5, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Color.primary.opacity(0.06), in: Capsule())
            Button("打开") { openPrivacyPane(pane) }
                .controlSize(.small)
        }
        .settingsRowHover()
    }

    func openPrivacyPane(_ anchor: String) {
        let raw = "x-apple.systempreferences:com.apple.preference.security?\(anchor)"
        guard let url = URL(string: raw) else { return }
        NSWorkspace.shared.open(url)
    }

    /// 关掉某个模块时，如果正停在它的页面上就退回图库，避免留下一个进不去的页面。
    func leaveModuleIfNeeded() {
        switch store.sidebarItem {
        case .cloudMount(let id), .cloudCinema(let id):
            // 本地目录与网盘共用 cloudMount 通道，按 kind 决定属于哪个开关。
            let isLocal = store.cloudMounts.first { $0.id == id }?.kind == .localDirectory
            if isLocal ? !localModule : !cloudModule { store.navigate(to: .library) }
        case .cloudCinemaAll:
            if !cloudModule { store.navigate(to: .library) }
        case .cloudStorages:
            if !cloudModule { store.navigate(to: .library) }
        case .localStorages:
            if !localModule { store.navigate(to: .library) }
        case .catalogSources, .catalogSource:
            if !catalogModule { store.navigate(to: .library) }
        case .networkCinema:
            if !cinemaModule { store.navigate(to: .library) }
        case .iptv:
            if !showTelevision { store.navigate(to: .library) }
        default:
            break
        }
    }
}


/// 缩略图密度选项：用一排小竖条示意每行张数，选中的用强调色玻璃底。
struct DensityChip: View {
    let columns: Int
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                VStack(spacing: 1.5) {
                    ForEach(0..<2, id: \.self) { _ in
                        HStack(spacing: 1.5) {
                            ForEach(0..<min(columns, 10), id: \.self) { _ in
                                RoundedRectangle(cornerRadius: 0.8, style: .continuous)
                                    .fill(selected ? Color.accentColor.opacity(0.85)
                                                   : Color.secondary.opacity(0.32))
                                    .frame(width: columns > 8 ? 2.2 : 3, height: 4)
                            }
                        }
                    }
                }
                .frame(height: 10)
                Text("\(columns) 张")
                    .font(.system(size: 10.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                    .monospacedDigit()
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.045))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.08),
                                  lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .help("每行 \(columns) 张")
        .accessibilityLabel("每行 \(columns) 张")
    }
}


/// 打开方式选项：图标 + 短标题的玻璃卡片，选中的用强调色描边与浅底。
struct OpenModeTile: View {
    let mode: PhotoOpenMode
    let selected: Bool
    var previewing = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: mode.icon)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    .frame(height: 18)
                Text(mode.shortTitle)
                    .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.85))
                    .lineLimit(1)
                Text(mode.detail)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected
                          ? AnyShapeStyle(LinearGradient(colors: [Color.accentColor.opacity(0.16),
                                                                  Color.accentColor.opacity(0.06)],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                          : AnyShapeStyle(Color.primary.opacity(0.04)))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor.opacity(0.55)
                                           : (previewing ? Color.accentColor.opacity(0.30)
                                                         : Color.primary.opacity(0.08)),
                                  lineWidth: selected ? 1.2 : 0.8)
            }
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.accentColor)
                        .background(Circle().fill(Color(nsColor: .windowBackgroundColor)).padding(1))
                        .padding(6)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(mode.title)
    }
}


/// 打开方式示意：左边是双击的照片，右边是它会被送到哪里；悬停任意卡片即时切换。
struct OpenModePreview: View {
    let mode: PhotoOpenMode
    let hovering: Bool

    var body: some View {
        HStack(spacing: 9) {
            ZStack(alignment: .bottomTrailing) {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
                    .frame(width: 34, height: 24)
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(LinearGradient(colors: [Color.accentColor.opacity(0.55),
                                                  LumaBrand.cyan.opacity(0.35)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 22, height: 15)
                Image(systemName: "cursorarrow.click.2")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(2.5)
                    .background(Color.accentColor, in: Circle())
                    .offset(x: 3, y: 3)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.6)
            }

            Image(systemName: "arrow.right")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(hovering ? Color.accentColor : Color.secondary.opacity(0.55))

            Image(systemName: mode == .systemApp ? "macwindow.on.rectangle"
                                  : mode == .editor ? "slider.horizontal.3" : "rectangle.inset.filled")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 24, height: 19)
                .background(Color.accentColor.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 4, style: .continuous))

            Text(mode.detail)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(hovering ? 0.05 : 0.028),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}


/// 启动流程时间轴：编号 + 竖线，把四条平行开关串成一条顺序。
struct SettingsTimelineRow<Trailing: View>: View {
    let step: Int
    let title: String
    let detail: String
    let isLast: Bool
    let trailing: Trailing

    init(step: Int,
         title: String,
         detail: String,
         isLast: Bool,
         @ViewBuilder trailing: () -> Trailing) {
        self.step = step
        self.title = title
        self.detail = detail
        self.isLast = isLast
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 0) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.14))
                        .frame(width: 16, height: 16)
                    Text("\(step)")
                        .font(.system(size: 8.5, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.accentColor)
                }
                if !isLast {
                    Rectangle()
                        .fill(Color.primary.opacity(0.10))
                        .frame(width: 1)
                        .frame(maxHeight: .infinity)
                }
            }
            .frame(width: 16)

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 12.5, weight: .medium))
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                trailing
            }
            .padding(.bottom, isLast ? 0 : 10)
        }
        .padding(.top, 1)
        .settingsRowHover()
    }
}
