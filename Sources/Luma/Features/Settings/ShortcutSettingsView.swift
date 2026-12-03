import SwiftUI
import AppKit

/// 设置 › 快捷键：可视化列出可自定义的按键，点按按键即可重新录制。
struct ShortcutSettingsView: View {
    @ObservedObject private var shortcuts = ShortcutStore.shared
    @Environment(\.colorScheme) private var scheme

    @State private var query = ""
    @State private var recording: ShortcutAction?
    /// 鼠标悬停的行：给出可点击录制的位置反馈。
    @State private var hovered: ShortcutAction?
    @State private var message: String?
    @State private var keyMonitor: Any?
    /// 录制时按下的组合实时画成键帽，松手前就知道自己按了什么。
    @State private var recordingPreview: [String] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                searchBar
                if let message {
                    notice(message)
                }
                if !conflicts.isEmpty {
                    conflictCard
                }
                ForEach(visibleContexts) { context in
                    groupCard(context)
                }
                if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    fixedGroupsSection
                    menuReference
                    reservedSection
                }
                footer
            }
            .padding(20)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.never)
        .background {
            LinearGradient(colors: [LumaBrand.violet.opacity(scheme == .dark ? 0.10 : 0.05),
                                    LumaBrand.cyan.opacity(scheme == .dark ? 0.06 : 0.03)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        .onDisappear(perform: stopRecording)
    }

    // MARK: - 搜索

    private var searchBar: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            TextField("搜索动作或按键", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .disabled(recording != nil)
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(Color.primary.opacity(scheme == .dark ? 0.10 : 0.05),
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func notice(_ text: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10.5))
                .foregroundStyle(LumaBrand.amber)
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button {
                message = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .background(LumaBrand.amber.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(LumaBrand.amber.opacity(0.30), lineWidth: 0.8)
        }
    }

    // MARK: - 分组

    private var visibleContexts: [ShortcutContext] {
        ShortcutContext.allCases.filter { !filteredActions($0).isEmpty }
    }

    private func filteredActions(_ context: ShortcutContext) -> [ShortcutAction] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !text.isEmpty else { return context.actions }
        return context.actions.filter { action in
            action.title.lowercased().contains(text)
                || action.detail.lowercased().contains(text)
                || shortcuts.binding(for: action).display.lowercased().contains(text)
        }
    }

    private func groupCard(_ context: ShortcutContext) -> some View {
        let actions = filteredActions(context)
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: context.symbol)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(context.tint)
                    .frame(width: 20, height: 20)
                    .background(context.tint.opacity(0.14),
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(context.title)
                            .font(.system(size: 12, weight: .semibold))
                        Text(context.subtitle)
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Text("\(actions.count) 项可改 · \(fixedRows(context).count) 项固定")
                    .font(.system(size: 9.5, design: .rounded))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)

            Divider().opacity(0.4)

            ForEach(actions) { action in
                row(action)
                Divider()
                    .padding(.leading, 48)
                    .opacity(0.28)
            }

            let fixed = fixedRows(context)
            ForEach(Array(fixed.enumerated()), id: \.offset) { index, item in
                fixedRow(item)
                if index < fixed.count - 1 {
                    Divider()
                        .padding(.leading, 48)
                        .opacity(0.28)
                }
            }
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(scheme == .dark ? 0.15 : 0.06), lineWidth: 0.7)
        }
    }

    private func row(_ action: ShortcutAction) -> some View {
        let isRecording = recording == action
        let binding = shortcuts.binding(for: action)
        return HStack(spacing: 11) {
            Image(systemName: action.symbol)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(action.context.tint)
                .frame(width: 25, height: 25)
                .background(action.context.tint.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous))

            // 标题与说明同一行，按键列靠右对齐：每行一条，扫读更快。
            Text(action.title)
                .font(.system(size: 12.5, weight: .medium))
                .fixedSize(horizontal: true, vertical: false)
            Text(action.detail)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 8)

            if isRecording {
                recordingPill
            } else {
                Button {
                    beginRecording(action)
                } label: {
                    KeycapView(text: binding.display)
                }
                .buttonStyle(.plain)
                .help("点击后按下新快捷键；Delete 恢复默认")
            }

            if shortcuts.isCustomized(action), !isRecording {
                Button {
                    shortcuts.reset(action)
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("恢复默认（\(action.defaultBinding.display)）")
            } else if !isRecording {
                Color.clear.frame(width: 18, height: 18)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(isRecording
                    ? Color.accentColor.opacity(0.08)
                    : (hovered == action ? Color.primary.opacity(0.045) : Color.clear))
        .contentShape(Rectangle())
        .onHover { inside in
            if inside {
                hovered = action
            } else if hovered == action {
                hovered = nil
            }
        }
        .animation(.easeOut(duration: 0.12), value: hovered == action)
    }

    private var recordingPill: some View {
        HStack(spacing: 5) {
            if recordingPreview.isEmpty {
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.7)
                Text("按下新按键…")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.accentColor)
            } else {
                // 按到一半就把组合画出来，确认没按错再松手。
                ForEach(Array(recordingPreview.enumerated()), id: \.offset) { _, key in
                    KeycapView(text: key)
                }
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 22)
        .background(Color.accentColor.opacity(0.12), in: Capsule())
        .overlay {
            Capsule().strokeBorder(Color.accentColor.opacity(0.45), lineWidth: LumaControlMetrics.border)
        }
        .animation(.easeOut(duration: 0.1), value: recordingPreview)
    }

    // MARK: - 冲突

    /// 同一场景里被两处占用的组合：只列用户改过的，避免默认值互相误报。
    private var conflicts: [(ShortcutAction, ShortcutAction)] {
        var found: [(ShortcutAction, ShortcutAction)] = []
        for action in ShortcutAction.allCases {
            guard let other = shortcuts.conflict(for: shortcuts.binding(for: action), in: action) else { continue }
            guard shortcuts.isCustomized(action) || shortcuts.isCustomized(other) else { continue }
            let exists = found.contains {
                ($0.0 == action && $0.1 == other) || ($0.0 == other && $0.1 == action)
            }
            if !exists {
                found.append((action, other))
            }
        }
        return found
    }

    private var conflictCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(LumaBrand.amber)
                Text("\(conflicts.count) 组按键冲突")
                    .font(.system(size: 11, weight: .semibold))
                Spacer()
                Button {
                    resolveConflicts()
                } label: {
                    Text("恢复冲突项默认")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
            }
            ForEach(Array(conflicts.enumerated()), id: \.offset) { _, pair in
                HStack(spacing: 5) {
                    Text(pair.0.title)
                        .font(.system(size: 10.5))
                    KeycapView(text: shortcuts.binding(for: pair.0).display, subdued: true)
                    Text("与")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                    Text(pair.1.title)
                        .font(.system(size: 10.5))
                    KeycapView(text: shortcuts.binding(for: pair.1).display, subdued: true)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(LumaBrand.amber.opacity(0.10),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(LumaBrand.amber.opacity(0.28), lineWidth: 0.8)
        }
    }

    /// 冲突项里把自定义的那一侧恢复默认，两边都改过就都恢复。
    private func resolveConflicts() {
        for pair in conflicts {
            if shortcuts.isCustomized(pair.0) { shortcuts.reset(pair.0) }
            if shortcuts.isCustomized(pair.1) { shortcuts.reset(pair.1) }
        }
    }

    // MARK: - 固定按键与只读清单

    private struct FixedRow {
        let title: String
        let keys: [String]
    }

    private struct FixedBlock {
        let title: String?
        let rows: [FixedRow]
    }

    private func fixedRows(_ context: ShortcutContext) -> [FixedRow] {
        switch context {
        case .gallery:
            return [
                FixedRow(title: "快速查看", keys: ["Space"]),
                FixedRow(title: "移动选择", keys: ["←", "→", "↑", "↓"]),
                FixedRow(title: "移到最近删除", keys: ["⌘⌫"])
            ]
        case .viewer:
            return [
                FixedRow(title: "收起查看器", keys: ["Space"]),
                FixedRow(title: "连拍播放", keys: ["P"]),
                FixedRow(title: "上一张 / 下一张", keys: ["←", "→"])
            ]
        case .video:
            return [
                FixedRow(title: "收起查看器", keys: ["Space"]),
                FixedRow(title: "播放 / 暂停备用", keys: ["↩"]),
                FixedRow(title: "切换字幕", keys: ["S"]),
                FixedRow(title: "切换音轨", keys: ["A"]),
                FixedRow(title: "播放信息", keys: ["I"]),
                FixedRow(title: "上一帧 / 下一帧", keys: [",", "."])
            ]
        case .slideshow:
            return [FixedRow(title: "退出", keys: ["Esc"])]
        }
    }

    private func fixedRow(_ item: FixedRow) -> some View {
        HStack(spacing: 11) {
            Image(systemName: "lock")
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(.quaternary)
                .frame(width: 25)
            Text(item.title)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            HStack(spacing: 4) {
                ForEach(Array(item.keys.enumerated()), id: \.offset) { _, key in
                    KeycapView(text: key, subdued: true)
                }
            }
            Color.clear.frame(width: 18, height: 18)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    /// 电视直播 / 影院与资源 / 整理工作室 / 编辑器：不开放录制，只做说明。
    private var fixedGroupsSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            readonlyCard(title: "电视直播", note: "固定 · 不开放录制", blocks: [
                FixedBlock(title: nil, rows: [
                    FixedRow(title: "换台", keys: ["↑", "↓"]),
                    FixedRow(title: "频道号", keys: ["0", "…", "9"]),
                    FixedRow(title: "节目单", keys: ["E"]),
                    FixedRow(title: "收藏频道", keys: ["S"]),
                    FixedRow(title: "回到直播", keys: ["L"]),
                    FixedRow(title: "时移步进 / 切换线路", keys: ["←", "→"]),
                    FixedRow(title: "逐层退出", keys: ["Esc"])
                ])
            ], hint: "直播沿用遥控语义：S 是收藏，不是字幕；数字键连续输入会在设定时长后跳台。")

            readonlyCard(title: "影院与资源", note: "固定 · 只读", blocks: [
                FixedBlock(title: nil, rows: [
                    FixedRow(title: "选择结果", keys: ["↑", "↓"]),
                    FixedRow(title: "打开详情", keys: ["↩"]),
                    FixedRow(title: "直接播放", keys: ["⌘", "↩"]),
                    FixedRow(title: "搜索当前影院", keys: ["⌘", "F"]),
                    FixedRow(title: "关闭详情 / 清空选择", keys: ["Esc"])
                ])
            ])

            readonlyCard(title: "整理工作室", note: "固定 · 只读", blocks: [
                FixedBlock(title: nil, rows: [
                    FixedRow(title: "选择", keys: ["←", "→", "⌘A"]),
                    FixedRow(title: "打开所选", keys: ["Space", "↩"]),
                    FixedRow(title: "评分", keys: ["0", "…", "5"]),
                    FixedRow(title: "旗标", keys: ["P", "X", "U"]),
                    FixedRow(title: "色标", keys: ["6", "7", "8", "9"]),
                    FixedRow(title: "切换维度", keys: ["⌘", "1", "…", "4"]),
                    FixedRow(title: "缩略图大小", keys: ["⌘", "=", "⌘", "-"]),
                    FixedRow(title: "取消选择", keys: ["Esc"])
                ])
            ])

            readonlyCard(title: "编辑器", note: "固定 · 只读", blocks: [
                FixedBlock(title: nil, rows: [
                    FixedRow(title: "按住查看原图", keys: ["\\"]),
                    FixedRow(title: "撤销 / 重做", keys: ["⌘", "Z", "⇧", "⌘", "Z"]),
                    FixedRow(title: "关闭编辑器", keys: ["Esc"])
                ])
            ])
        }
    }

    private func readonlyCard(title: String,
                              note: String,
                              blocks: [FixedBlock],
                              hint: String? = nil) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .background(Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                Spacer(minLength: 0)
                Text(note)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)

            Divider().opacity(0.4)

            ForEach(Array(blocks.enumerated()), id: \.offset) { blockIndex, block in
                if let blockTitle = block.title {
                    Text(blockTitle)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.top, blockIndex == 0 ? 8 : 12)
                        .padding(.bottom, 3)
                }
                ForEach(Array(block.rows.enumerated()), id: \.offset) { index, item in
                    fixedRow(item)
                    if index < block.rows.count - 1 {
                        Divider().padding(.leading, 48).opacity(0.28)
                    }
                }
            }

            if let hint {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                    Text(hint)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
            }
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(scheme == .dark ? 0.15 : 0.06), lineWidth: 0.7)
        }
    }

    // MARK: - 菜单快捷键

    private var menuReference: some View {
        readonlyCard(title: "菜单快捷键", note: "完整只读 · 由系统菜单固定", blocks: [
            FixedBlock(title: "文件与图库", rows: [
                FixedRow(title: "撤销 / 重做", keys: ["⌘", "Z", "⇧", "⌘", "Z"]),
                FixedRow(title: "新建相簿 / 智能相簿", keys: ["⇧", "⌘", "N", "⌥", "⇧", "⌘", "N"]),
                FixedRow(title: "导入照片 / 从「照片」导入", keys: ["⌘", "I", "⌥", "⌘", "I"]),
                FixedRow(title: "新建图库", keys: ["⌥", "⌘", "N"]),
                FixedRow(title: "其他图库 / 切换图库", keys: ["⌘", "O", "⌥", "⌘", "O"]),
                FixedRow(title: "在「照片」中打开图库", keys: ["⇧", "⌘", "O"]),
                FixedRow(title: "导出所选 / 压缩所选", keys: ["⌘", "E", "⇧", "⌘", "K"]),
                FixedRow(title: "选择全部", keys: ["⌥", "⌘", "A"]),
                FixedRow(title: "加载 / 更换星图资料库", keys: ["⇧", "⌘", "L"])
            ]),
            FixedBlock(title: "照片", rows: [
                FixedRow(title: "返回上一级", keys: ["⌘", "["]),
                FixedRow(title: "编辑", keys: ["⌥", "⌘", "E"]),
                FixedRow(title: "收藏 / 隐藏", keys: ["⇧", "⌘", "F", "⇧", "⌘", "H"]),
                FixedRow(title: "复制 / 粘贴编辑点", keys: ["⌥", "⌘", "C", "⌥", "⌘", "V"]),
                FixedRow(title: "向右 / 向左旋转", keys: ["⌘", "R", "⌥", "⌘", "R"]),
                FixedRow(title: "复制照片 / 粘贴", keys: ["⌘", "D", "⌘", "V"]),
                FixedRow(title: "打印 / 幻灯片播放", keys: ["⌘", "P", "⌥", "⌘", "P"]),
                FixedRow(title: "添加关键词 / 在访达中显示", keys: ["⌘", "K", "⇧", "⌘", "R"]),
                FixedRow(title: "评分", keys: ["⌥", "0", "…", "⌥", "5"]),
                FixedRow(title: "留用 / 排除旗标", keys: ["⌥", "P", "⌥", "X"]),
                FixedRow(title: "色标", keys: ["⌥", "6", "…", "⌥", "9"]),
                FixedRow(title: "批量更改", keys: ["⌥", "⌘", "B"]),
                FixedRow(title: "移到最近删除 / 永久删除", keys: ["⌘", "⌫", "⌥", "⌘", "⌫"])
            ]),
            FixedBlock(title: "视频与显示", rows: [
                FixedRow(title: "上一个 / 下一个视频", keys: ["⌘", "↑", "⌘", "↓"]),
                FixedRow(title: "搜索 / 快捷键面板", keys: ["⌘", "F", "⌘", "/"]),
                FixedRow(title: "助手侧栏 / 浮窗 / 工作台", keys: ["⌘", "J", "⇧", "⌘", "J", "⌥", "⌘", "J"]),
                FixedRow(title: "信息面板 / 胶片条 / 边栏", keys: ["⇧", "⌘", "I", "⌥", "⌘", "T", "⌃", "⌘", "S"]),
                FixedRow(title: "缩略图放大 / 缩小 / 默认", keys: ["⌘", "=", "⌘", "-", "⌘", "0"])
            ]),
            FixedBlock(title: "系统", rows: [
                FixedRow(title: "设置", keys: ["⌘", ","]),
                FixedRow(title: "关闭窗口 / 最小化 / 退出", keys: ["⌘", "W", "⌘", "M", "⌘", "Q"])
            ])
        ])
    }

    // MARK: - 保留键

    private var reservedSection: some View {
        readonlyCard(title: "保留键", note: "录制时直接拒绝并说明原因", blocks: [
            FixedBlock(title: nil, rows: [
                FixedRow(title: "打开 / 收起", keys: ["Space", "↩"]),
                FixedRow(title: "移动、翻页与快进快退", keys: ["←", "→", "↑", "↓"]),
                FixedRow(title: "取消、退出、逐层返回", keys: ["Esc"]),
                FixedRow(title: "视频字幕 / 音轨（直播里 S 是收藏）", keys: ["S", "A"]),
                FixedRow(title: "视频播放信息", keys: ["I"]),
                FixedRow(title: "逐帧；图库里「.」是收藏", keys: [",", "."]),
                FixedRow(title: "查看器连拍播放", keys: ["P"]),
                FixedRow(title: "电视直播频道号", keys: ["0", "…", "9"]),
                FixedRow(title: "编辑器按住看原图", keys: ["\\"]),
                FixedRow(title: "系统菜单组合", keys: ["⌘"])
            ])
        ], hint: "录制时按到这些键，会直接提示它被哪个操作占用，不会写入冲突的组合。")
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Text("同场景内不能重复；空格、方向键、Esc、A / S / I 等固定键在录制时会直接拒绝并说明原因。")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button {
                stopRecording()
                shortcuts.resetAll()
            } label: {
                Text("恢复全部默认")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(shortcuts.customizedCount > 0 ? Color.accentColor : Color.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.7)
                    }
            }
            .buttonStyle(.plain)
            .disabled(shortcuts.customizedCount == 0)
        }
        .padding(.top, 2)
    }

    // MARK: - 录制

    private func beginRecording(_ action: ShortcutAction) {
        stopRecording()
        message = nil
        recording = action
        recordingPreview = []
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            recordingPreview = previewKeys(for: event, flags: flags)

            if event.keyCode == 53 {
                stopRecording()
                return nil
            }
            if event.keyCode == 51, flags.isEmpty {
                shortcuts.reset(action)
                stopRecording()
                return nil
            }
            if flags.contains(.command) {
                // 不拦 ⌘Q，避免录制状态下连退出都被吃掉。
                if event.keyCode == 12 { return event }
                message = "⌘ 组合留给系统菜单，请换一个组合"
                return nil
            }
            if let reserved = ShortcutAction.reservedReason(keyCode: event.keyCode, context: action.context) {
                message = reserved + "，请换一个按键"
                return nil
            }

            let binding = ShortcutBinding(event: event)
            if let other = shortcuts.conflict(for: binding, in: action) {
                message = "与「\(other.title)」冲突，请换一个按键"
                return nil
            }
            shortcuts.set(binding, for: action)
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        recording = nil
        message = nil
        recordingPreview = []
    }

    /// 把当前按键拆成键帽文本：修饰键在前，主键在后。
    private func previewKeys(for event: NSEvent, flags: NSEvent.ModifierFlags) -> [String] {
        var keys: [String] = []
        if flags.contains(.control) { keys.append("⌃") }
        if flags.contains(.option) { keys.append("⌥") }
        if flags.contains(.shift) { keys.append("⇧") }
        if flags.contains(.command) { keys.append("⌘") }
        if let characters = event.charactersIgnoringModifiers,
           let scalar = characters.unicodeScalars.first,
           !CharacterSet.controlCharacters.contains(scalar),
           characters != " " {
            keys.append(characters.uppercased())
        }
        return keys
    }
}

// MARK: - 键帽

private struct KeycapView: View {
    let text: String
    var subdued = false
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    private var lifts: Bool { hovering && !subdued }

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(lifts ? Color.accentColor
                                   : (subdued ? Color.secondary : Color.primary.opacity(0.85)))
            .padding(.horizontal, 7)
            .frame(height: 21)
            .background {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(scheme == .dark ? Color.white.opacity(lifts ? 0.16 : 0.10)
                                          : Color.white.opacity(0.92))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(lifts ? Color.accentColor.opacity(0.40) : Color.primary.opacity(0.12),
                                  lineWidth: 0.7)
            }
            .shadow(color: .black.opacity(scheme == .dark ? 0.32 : 0.08), radius: 1, y: 1)
            .offset(y: lifts ? -0.6 : 0)
            .animation(.easeOut(duration: 0.12), value: hovering)
            .onHover { hovering = $0 }
    }
}
