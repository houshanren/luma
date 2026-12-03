import SwiftUI
import AppKit
import CoreGraphics
import LumaContentCore

extension SettingsView {

    // MARK: - 外观

    var appearancePage: some View {
        Form {
            Section("主题") {
                HStack(spacing: 8) {
                    ForEach(AppAppearance.allCases) { mode in
                        IconChoiceTile(icon: mode.symbol,
                                       title: mode.title,
                                       detail: appearanceDetail(mode),
                                       selected: settings.appearance == mode) {
                            settings.appearance = mode
                        }
                    }
                }
                .id("sec-theme")
                Text("跟随系统时会自动切换浅色与深色；也可以固定为其中一种。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)

                Divider()

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("强调色")
                        .font(.system(size: 12))
                    Text("按钮、选中态与侧边栏高亮")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                    Spacer(minLength: 0)
                }

                HStack(spacing: 9) {
                    ForEach(AppAccent.allCases) { item in
                        if item == .custom {
                            customAccentSwatch
                        } else {
                            Button {
                                settings.accent = item
                            } label: {
                                ZStack {
                                    Circle()
                                        .fill(item.swatch)
                                        .frame(width: 24, height: 24)
                                    if settings.accent == item {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(.white)
                                    }
                                }
                                .overlay {
                                    Circle()
                                        .strokeBorder(Color.primary.opacity(settings.accent == item ? 0.35 : 0.08),
                                                      lineWidth: 1)
                                }
                                .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .help(item.title)
                        }
                    }
                    Spacer(minLength: 0)
                }

                accentPreviewBar
            }

            Section("动效") {
                HStack(spacing: 8) {
                    ForEach(MotionPreset.allCases) { preset in
                        MotionTile(preset: preset,
                                   detail: motionShortDetail(preset),
                                   selected: settings.motion == preset) {
                            settings.motion = preset
                        }
                    }
                }
                .id("sec-motion")
                Text(settings.motion.detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }

            Section("卡片与侧边栏") {
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: settings.cardRadius)
                        .fill(
                            LinearGradient(colors: [Color.accentColor.opacity(0.55), Color.accentColor.opacity(0.18)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing)
                        )
                        .frame(width: 96, height: 62)
                        .overlay {
                            RoundedRectangle(cornerRadius: settings.cardRadius)
                                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
                        }
                        .help("双击恢复 14 pt")
                        .onTapGesture(count: 2) {
                            withAnimation(.easeOut(duration: 0.18)) { settings.cardCornerRadius = 14 }
                        }
                        .animation(.easeOut(duration: 0.12), value: settings.cardCornerRadius)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("卡片圆角")
                                .font(.system(size: 12))
                            Text("相簿、精选集与网盘封面同步")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.tertiary)
                            Spacer()
                            Text("\(Int(settings.cardCornerRadius)) pt")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: Bindable(settings).cardCornerRadius, in: 0...28)
                    }
                }
                Toggle("卡片悬停时轻微放大", isOn: Bindable(settings).hoverLift)
                pageResetRow("恢复外观默认（主题、强调色、动效、圆角）") {
                    appearanceDefaults()
                }
            }
            .id("sec-cards")
        }
        .scrollContentBackground(.hidden)
        .formStyle(.grouped)
    }

    /// 自定义强调色：取色器叠在色块上，点开就是系统取色面板。
    var customAccentSwatch: some View {
        ZStack {
            Circle()
                .fill(Color(lumaHex: settings.customAccentHex) ?? .accentColor)
                .frame(width: 24, height: 24)
            if settings.accent == .custom {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
            }
            ColorPicker("", selection: Binding(
                get: { Color(lumaHex: settings.customAccentHex) ?? .accentColor },
                set: { value in
                    settings.customAccentHex = value.lumaHexString
                    settings.accent = .custom
                }
            ), supportsOpacity: false)
            .labelsHidden()
            .frame(width: 26, height: 26)
            .opacity(0.001)
        }
        .overlay {
            Circle()
                .strokeBorder(settings.accent == .custom
                              ? Color.accentColor.opacity(0.85)
                              : Color.primary.opacity(0.10),
                              lineWidth: settings.accent == .custom ? 1.6 : 1)
        }
        .help("自定义强调色")
    }

    /// 选色时的实时样片：按钮 / 选中项 / 徽标，一眼看到实际效果。
    var accentPreviewBar: some View {
        HStack(spacing: 8) {
            Text("预览")
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
            Text("按钮")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color.accentColor, in: Capsule())
            Text("选中项")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Color.accentColor.opacity(0.14), in: Capsule())
                .overlay {
                    Capsule().strokeBorder(Color.accentColor.opacity(0.45), lineWidth: 0.8)
                }
            HStack(spacing: 4) {
                Image(systemName: "checkmark.seal.fill")
                Text("徽标")
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(Color.accentColor)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.03),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .animation(.easeOut(duration: 0.16), value: settings.accent)
    }

    /// 每页底部的「恢复本页默认」：只回滚这一页真的拥有、且默认值明确的项。
    func pageResetRow(_ title: String, action: @escaping () -> Void) -> some View {
        HStack {
            Spacer()
            Button {
                withAnimation(.easeOut(duration: 0.18)) { action() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 8.5, weight: .semibold))
                    Text(title)
                        .font(.system(size: 10))
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 3.5)
                .background(Color.primary.opacity(0.05), in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 4)
    }

    func appearanceDefaults() {
        settings.appearance = .light
        settings.accent = .blue
        settings.motion = .silky
        settings.cardCornerRadius = 14
        settings.hoverLift = true
    }

    func browsingDefaults() {
        settings.defaultGridColumns = 8
        settings.defaultCardColumns = 5
        settings.viewerLayout = .window
        settings.showInfoOnOpen = false
        settings.viewerFilmstrip = false
        settings.viewerBackdrop = true
        settings.viewerGestures = true
    }

    func appearanceDetail(_ mode: AppAppearance) -> String {
        switch mode {
        case .system: return "跟随系统 · 当前\(scheme == .dark ? "深色" : "浅色")"
        case .light: return "始终使用浅色"
        case .dark: return "始终使用深色"
        }
    }

    func motionShortDetail(_ preset: MotionPreset) -> String {
        switch preset {
        case .silky: return "弹性收尾"
        case .standard: return "短而平滑"
        case .quick: return "几乎瞬时"
        case .off: return "不做过渡"
        }
    }

    // MARK: - 浏览

    static let gridDensityPresets = [4, 5, 6, 8, 10]
    static let cardDensityPresets = [3, 4, 5, 6, 8]

    func densityOptions(current: Int, presets: [Int]) -> [Int] {
        var options = presets
        if !options.contains(current) { options.append(current) }
        return options.sorted()
    }

    func densityHeader(_ title: String, columns: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
            Text("每行 \(columns) 张")
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
    }

    func densityPicker(current: Int,
                               presets: [Int],
                               action: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 8) {
            ForEach(densityOptions(current: current, presets: presets), id: \.self) { columns in
                DensityChip(columns: columns, selected: columns == current) {
                    action(columns)
                }
            }
        }
    }

    /// 「标题 + 说明 + 一排小卡片」的通用列：两列并排时各自等宽，卡片自动均分宽度。
    func displayStyleColumn<Content: View>(title: String,
                                                   detail: String,
                                                   @ViewBuilder tiles: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                Text(detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            HStack(spacing: 6) { tiles() }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}


struct IconChoiceTile: View {
    let icon: String
    let title: String
    let detail: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    .frame(height: 19)
                Text(title)
                    .font(.system(size: 12, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.85))
                    .lineLimit(1)
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected
                          ? AnyShapeStyle(LinearGradient(colors: [Color.accentColor.opacity(0.17),
                                                                  Color.accentColor.opacity(0.07)],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                          : AnyShapeStyle(Color.primary.opacity(0.04)))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.08),
                                  lineWidth: selected ? 1.2 : 0.8)
            }
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.accentColor)
                        .background(Circle().fill(Color(nsColor: .windowBackgroundColor)).padding(1))
                        .padding(6)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .settingsHoverLift()
    }
}


/// 纯文字单选卡：标题 + 一行说明，选中时强调色描边。
struct OptionTile: View {
    let title: String
    let detail: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 12, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.85))
                    .lineLimit(1)
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected
                          ? AnyShapeStyle(LinearGradient(colors: [Color.accentColor.opacity(0.17),
                                                                  Color.accentColor.opacity(0.07)],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                          : AnyShapeStyle(Color.primary.opacity(0.04)))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.08),
                                  lineWidth: selected ? 1.2 : 0.8)
            }
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.accentColor)
                        .background(Circle().fill(Color(nsColor: .windowBackgroundColor)).padding(1))
                        .padding(5)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .settingsHoverLift()
    }
}


/// 紧凑开关卡：标题与开关同一行，小字在下。
struct ToggleTile: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Toggle("", isOn: $isOn)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .allowsHitTesting(false)
                }
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isOn ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.035))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(isOn ? Color.accentColor.opacity(0.42) : Color.primary.opacity(0.07),
                                  lineWidth: 0.9)
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .settingsHoverLift()
    }
}


/// 带小示意图的单选卡片：图在上、标题在下，选中时用强调色玻璃底。
struct ChoiceTile<Preview: View>: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    let preview: Preview

    init(title: String,
         selected: Bool,
         action: @escaping () -> Void,
         @ViewBuilder preview: () -> Preview) {
        self.title = title
        self.selected = selected
        self.action = action
        self.preview = preview()
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                preview
                    .frame(height: 30)
                Text(title)
                    .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.8))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected
                          ? AnyShapeStyle(LinearGradient(colors: [Color.accentColor.opacity(0.16),
                                                                  Color.accentColor.opacity(0.06)],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                          : AnyShapeStyle(Color.primary.opacity(0.04)))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.08),
                                  lineWidth: selected ? 1.2 : 0.8)
            }
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.accentColor)
                        .background(Circle().fill(Color(nsColor: .windowBackgroundColor)).padding(1))
                        .padding(5)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .settingsHoverLift()
        .accessibilityLabel(title)
    }
}


/// 网格 / 相簿 / 人物 / 查看器的迷你示意图。
struct MiniLayoutPreview: View {
    enum Kind {
        case actualGrid, squareGrid, masonry, list
        case albumGrid, albumList, collage
        case peopleCircle, peopleRounded
        case windowViewer, fullscreenViewer
    }

    let kind: Kind
    @Environment(\.colorScheme) private var scheme

    private var line: Color { Color.primary.opacity(0.28) }
    private var fill: Color { Color.primary.opacity(scheme == .dark ? 0.20 : 0.11) }

    var body: some View {
        HStack(spacing: 3) {
            switch kind {
            case .actualGrid:
                tile(width: 9, height: 20)
                tile(width: 9, height: 14)
                tile(width: 9, height: 23)
            case .squareGrid:
                tile(width: 13, height: 13)
                tile(width: 13, height: 13)
                tile(width: 13, height: 13)
            case .masonry:
                VStack(spacing: 3) {
                    tile(width: 10, height: 12)
                    tile(width: 10, height: 15)
                }
                VStack(spacing: 3) {
                    tile(width: 10, height: 16)
                    tile(width: 10, height: 11)
                }
                VStack(spacing: 3) {
                    tile(width: 10, height: 9)
                    tile(width: 10, height: 18)
                }
            case .list:
                VStack(spacing: 4) {
                    listRow
                    listRow
                    listRow
                }
            case .albumGrid:
                tile(width: 18, height: 13)
                tile(width: 18, height: 13)
            case .albumList:
                VStack(spacing: 4) {
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 2).fill(fill).frame(width: 10, height: 10)
                        Capsule().fill(line).frame(width: 22, height: 2.5)
                    }
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 2).fill(fill).frame(width: 10, height: 10)
                        Capsule().fill(line).frame(width: 22, height: 2.5)
                    }
                }
            case .collage:
                tile(width: 13, height: 28)
                VStack(spacing: 3) {
                    tile(width: 13, height: 12)
                    tile(width: 13, height: 12)
                }
            case .peopleCircle:
                Circle().fill(fill).frame(width: 15, height: 15)
                Circle().fill(fill).frame(width: 15, height: 15)
                Circle().fill(fill).frame(width: 15, height: 15)
            case .peopleRounded:
                RoundedRectangle(cornerRadius: 4).fill(fill).frame(width: 15, height: 15)
                RoundedRectangle(cornerRadius: 4).fill(fill).frame(width: 15, height: 15)
                RoundedRectangle(cornerRadius: 4).fill(fill).frame(width: 15, height: 15)
            case .windowViewer:
                HStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 2).fill(fill).frame(width: 9, height: 26)
                    RoundedRectangle(cornerRadius: 2).fill(fill).frame(width: 22, height: 26)
                    RoundedRectangle(cornerRadius: 2).fill(fill).frame(width: 9, height: 26)
                }
            case .fullscreenViewer:
                RoundedRectangle(cornerRadius: 2).fill(fill).frame(width: 40, height: 26)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func tile(width: CGFloat, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
            .fill(fill)
            .frame(width: width, height: height)
    }

    private var listRow: some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2).fill(fill).frame(width: 9, height: 9)
            Capsule().fill(line).frame(width: 34, height: 2.5)
        }
    }
}


/// 带小示意的开关卡：示意在上，标题与开关同行，小字在下。
struct VisualToggleCard<Preview: View>: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool
    let preview: Preview

    init(title: String,
         detail: String,
         isOn: Binding<Bool>,
         @ViewBuilder preview: () -> Preview) {
        self.title = title
        self.detail = detail
        self._isOn = isOn
        self.preview = preview()
    }

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                preview
                    .frame(height: 24)
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Toggle("", isOn: $isOn)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .allowsHitTesting(false)
                }
                Text(detail)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isOn ? Color.accentColor.opacity(0.07) : Color.primary.opacity(0.03))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(isOn ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.07),
                                  lineWidth: 0.8)
            }
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
