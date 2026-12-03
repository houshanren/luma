import SwiftUI
import AppKit
import CoreGraphics
import LumaContentCore

extension SettingsView {

    var browsingPage: some View {
        @Bindable var store = store
        return Form {
            Section("侧边栏") {
                infoRow(icon: store.sidebarLayoutMode.symbol,
                        title: "分组视角",
                        detail: store.sidebarLayoutMode.detail) {
                    Picker("", selection: $store.sidebarLayoutMode) {
                        ForEach(SidebarLayoutMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 170)
                }
                infoRow(icon: "sparkles", title: "助手入口", detail: "固定后显示在侧边栏最底部") {
                    Toggle("", isOn: Binding(
                        get: { store.isPinned(.system("assistant")) },
                        set: { _ in store.togglePin(.system("assistant")) }))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                }
            }

            Section("图片列表") {
                VStack(alignment: .leading, spacing: 8) {
                    densityHeader("新页面默认", columns: settings.defaultGridColumns)
                    densityPicker(current: settings.defaultGridColumns, presets: Self.gridDensityPresets) {
                        settings.defaultGridColumns = $0
                    }
                    .id("sec-grid")
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("第一次打开某个类型、相簿或文件夹时使用这个张数；已单独调整过的页面保持各自记忆。")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Button("应用到所有页面") {
                            store.applyDefaultThumbSizeToAllScopes()
                        }
                        .controlSize(.small)
                    }
                }

                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text("显示形式")
                            .font(.system(size: 12, weight: .medium))
                        Text("张数按窗口宽度换算")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                    }
                    Spacer(minLength: 8)
                    HStack(spacing: 7) {
                        ForEach(Self.aspectOrder) { aspect in
                            ChoiceTile(title: aspectShortTitle(aspect),
                                       selected: store.thumbnailAspect == aspect,
                                       action: { store.thumbnailAspect = aspect }) {
                                MiniLayoutPreview(kind: miniKind(for: aspect))
                            }
                            .frame(width: 92)
                        }
                    }
                }
            }

            Section("排序与角标") {
                infoRow(icon: "calendar", title: "分组方式", detail: "图片列表按什么分段") {
                    Picker("", selection: $store.grouping) {
                        ForEach(GridGrouping.allCases) { grouping in
                            Text(grouping.title).tag(grouping)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 190)
                }
                infoRow(icon: "arrow.up.arrow.down", title: "排序方式", detail: store.sortKey.directionTitle) {
                    Picker("", selection: $store.sortKey) {
                        ForEach(SortKey.allCases) { key in
                            Text(key.title).tag(key)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 140)
                }
                infoRow(icon: "arrow.up", title: "升序排列", detail: "关闭则从新到旧") {
                    Toggle("", isOn: $store.sortAscending)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                }
                Text("当前：\(store.sortKey.title) · \(store.sortAscending ? "升序" : "降序") · 新打开的页面沿用同一组")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .id("sec-sort")

                visionDivider

                HStack(spacing: 8) {
                    Text("缩略图角标")
                        .font(.system(size: 12, weight: .medium))
                    Text("已开启 \(metadataEnabledCount) / 12 项")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("简洁") { settings.metadata = metadataOptions(for: .minimal) }
                    Button("标准") { settings.metadata = metadataOptions(for: .standard) }
                    Button("全部") { settings.metadata = metadataOptions(for: .full) }
                }
                .controlSize(.small)

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 4),
                          alignment: .leading,
                          spacing: 7) {
                    metadataChip("标题", isOn: Bindable(settings).metadata.title)
                    metadataChip("拍摄日期", isOn: Bindable(settings).metadata.capturedDate)
                    metadataChip("文件类型", isOn: Bindable(settings).metadata.fileType)
                    metadataChip("个人收藏", isOn: Bindable(settings).metadata.favorite)
                    metadataChip("已编辑", isOn: Bindable(settings).metadata.edited)
                    metadataChip("视频时长", isOn: Bindable(settings).metadata.duration)
                    metadataChip("相机", isOn: Bindable(settings).metadata.camera)
                    metadataChip("分辨率", isOn: Bindable(settings).metadata.resolution)
                    metadataChip("文件大小", isOn: Bindable(settings).metadata.fileSize)
                    metadataChip("关键词", isOn: Bindable(settings).metadata.keywords)
                    metadataChip("位置", isOn: Bindable(settings).metadata.location)
                    metadataChip("来源", isOn: Bindable(settings).metadata.source)
                }
                Text("也可以在「显示 › 元数据」或工具栏的排序菜单里快速切换。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }

            Section("相簿与分类") {
                VStack(alignment: .leading, spacing: 8) {
                    densityHeader("新页面默认", columns: settings.defaultCardColumns)
                    densityPicker(current: settings.defaultCardColumns, presets: Self.cardDensityPresets) {
                        settings.defaultCardColumns = $0
                    }
                    .id("sec-albums")
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("相簿、文件夹、媒体类型、场景、更多项目与关键词共用这组卡片大小。")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Button("应用到所有页面") {
                            store.applyDefaultCardColumnsToAllScopes()
                        }
                        .controlSize(.small)
                    }
                }

                visionDivider

                // 相簿总览与人物头像都是两张 / 三张小卡片：并排成两栏，一屏就能看完。
                HStack(alignment: .top, spacing: 18) {
                    displayStyleColumn(title: "相簿总览", detail: "网格 / 列表 / 拼贴墙") {
                        ForEach(AlbumDisplayStyle.allCases) { style in
                            ChoiceTile(title: style.title,
                                       selected: store.albumDisplayStyle == style,
                                       action: { store.albumDisplayStyle = style }) {
                                MiniLayoutPreview(kind: miniKind(for: style))
                            }
                        }
                    }
                    displayStyleColumn(title: "人物头像", detail: "圆角大小跟随卡片圆角") {
                        ForEach(PeopleDisplayStyle.allCases) { style in
                            ChoiceTile(title: style.title,
                                       selected: store.peopleDisplayStyle == style,
                                       action: { store.peopleDisplayStyle = style }) {
                                MiniLayoutPreview(kind: miniKind(for: style))
                            }
                        }
                    }
                }
            }

            Section("查看器与幻灯片") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("浏览方式")
                            .font(.system(size: 12, weight: .medium))
                        Text(settings.viewerLayout.detail)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .id("sec-viewer")
                    HStack(spacing: 8) {
                        ForEach(ViewerLayout.allCases) { layout in
                            ChoiceTile(title: layout.title,
                                       selected: settings.viewerLayout == layout,
                                       action: { settings.viewerLayout = layout }) {
                                MiniLayoutPreview(kind: layout == .window ? .windowViewer : .fullscreenViewer)
                            }
                        }
                    }
                }

                visionDivider

                LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading),
                                    GridItem(.flexible(), alignment: .leading)],
                          alignment: .leading,
                          spacing: 8) {
                    FeatureToggleCard(symbol: "info.circle",
                                      title: "信息面板",
                                      detail: "文件名、尺寸、相机参数",
                                      isOn: Bindable(settings).showInfoOnOpen)
                    FeatureToggleCard(symbol: "rectangle.bottomthird.inset.filled",
                                      title: "胶片条",
                                      detail: "底部缩略图，随时开关",
                                      isOn: Bindable(settings).viewerFilmstrip)
                    FeatureToggleCard(symbol: "rectangle.inset.filled",
                                      title: "背景虚化",
                                      detail: "照片铺满舞台，竖图不留白",
                                      isOn: Bindable(settings).viewerBackdrop)
                    FeatureToggleCard(symbol: "hand.draw",
                                      title: "手势",
                                      detail: "捏合缩放、拖动平移",
                                      isOn: Bindable(settings).viewerGestures)
                }

                visionDivider

                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text("幻灯片停留")
                            .font(.system(size: 12))
                        Text("1–10 秒，Ken Burns 缓慢推进")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Slider(value: $slideshowInterval, in: 1...10, step: 1)
                        .frame(width: 180)
                    Text("\(Int(slideshowInterval)) 秒")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(width: 40, alignment: .trailing)
                }
                Toggle("Ken Burns 动态效果", isOn: $slideshowKenBurns)
                pageResetRow("恢复浏览默认（张数、查看器、幻灯片）") {
                    browsingDefaults()
                }
            }
        }
        .scrollContentBackground(.hidden)
        .formStyle(.grouped)
    }

    var metadataEnabledCount: Int {
        let m = settings.metadata
        let flags = [m.title, m.capturedDate, m.fileType,
                     m.favorite, m.edited, m.duration,
                     m.camera, m.resolution, m.fileSize, m.keywords, m.location, m.source]
        return flags.filter { $0 }.count
    }

    func metadataGroup<Content: View>(title: String,
                                              @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading),
                                GridItem(.flexible(), alignment: .leading)],
                      alignment: .leading,
                      spacing: 7) {
                content()
            }
            .toggleStyle(.checkbox)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    func metadataOptions(for preset: MetadataPreset) -> MetadataOptions {
        var options = MetadataOptions()
        switch preset {
        case .minimal:
            options.favorite = false
            options.duration = false
        case .standard:
            break
        case .full:
            options.title = true
            options.capturedDate = true
            options.keywords = true
            options.edited = true
            options.fileType = true
            options.favorite = true
            options.location = true
            options.resolution = true
            options.fileSize = true
            options.camera = true
            options.source = true
            options.duration = true
        }
        return options
    }

    func metadataChip(_ title: String, isOn: Binding<Bool>) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: isOn.wrappedValue ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(isOn.wrappedValue ? Color.accentColor : Color.secondary.opacity(0.45))
                Text(title)
                    .font(.system(size: 10.5, weight: isOn.wrappedValue ? .medium : .regular))
                    .foregroundStyle(isOn.wrappedValue ? Color.primary : Color.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 25)
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isOn.wrappedValue ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(isOn.wrappedValue ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.07),
                                  lineWidth: 0.8)
            }
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    /// HTML 稿里的顺序：完整 → 方形 → 瀑布流 → 列表。
    static let aspectOrder: [ThumbnailAspect] = [.actual, .square, .masonry, .list]

    func aspectShortTitle(_ aspect: ThumbnailAspect) -> String {
        switch aspect {
        case .actual: return "完整"
        case .square: return "方形"
        case .masonry: return "瀑布流"
        case .list: return "列表"
        }
    }

    func miniKind(for aspect: ThumbnailAspect) -> MiniLayoutPreview.Kind {
        switch aspect {
        case .actual: return .actualGrid
        case .square: return .squareGrid
        case .masonry: return .masonry
        case .list: return .list
        }
    }

    func miniKind(for style: AlbumDisplayStyle) -> MiniLayoutPreview.Kind {
        switch style {
        case .grid: return .albumGrid
        case .list: return .albumList
        case .collage: return .collage
        }
    }

    func miniKind(for style: PeopleDisplayStyle) -> MiniLayoutPreview.Kind {
        switch style {
        case .circle: return .peopleCircle
        case .roundedSquare: return .peopleRounded
        }
    }
}


/// 比例预设：用真实比例的小画框表示，比一排文字更快分辨。
struct AspectPresetTile: View {
    let preset: VideoAspectPreset
    let selected: Bool
    let action: () -> Void

    private var frameSize: CGSize {
        let box = CGSize(width: 34, height: 21)
        guard let ratio = preset.ratio else { return box }
        if ratio > box.width / box.height {
            return CGSize(width: box.width, height: max(8, box.width / ratio))
        }
        return CGSize(width: max(7, box.height * ratio), height: box.height)
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                ZStack {
                    if preset.ratio == nil {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .strokeBorder(Color.secondary.opacity(0.45),
                                          style: StrokeStyle(lineWidth: 1, dash: [2.5, 2]))
                            .frame(width: 34, height: 21)
                    }
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(selected ? Color.accentColor.opacity(0.65)
                                       : Color.primary.opacity(0.20))
                        .frame(width: frameSize.width, height: frameSize.height)
                }
                .frame(width: 36, height: 23)
                Text(preset.title)
                    .font(.system(size: 9, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(selected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.035),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.07),
                                  lineWidth: 0.8)
            }
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(preset.ratio == nil ? "保持片源比例，不裁剪" : "在显示层裁成 \(preset.title)")
    }
}
