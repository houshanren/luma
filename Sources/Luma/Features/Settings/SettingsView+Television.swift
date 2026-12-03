import SwiftUI
import AppKit
import CoreGraphics
import LumaContentCore

extension SettingsView {

    // MARK: - 电视直播

    var televisionPage: some View {
        Form {
            Section("打开时") {
                Picker("进入网络电视先看到", selection: Binding(
                    get: { store.tvModel.hubTab },
                    set: { store.tvModel.setHubTab($0) }
                )) {
                    Text("夜航").tag(TVHubTab.tonight)
                    Text("节目回看").tag(TVHubTab.guide)
                    Text("直播").tag(TVHubTab.channels)
                }
                .pickerStyle(.segmented)
                .id("sec-tv-open")
                Text("决定进直播时第一屏是夜航推荐、节目单还是频道列表。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }

            Section("节目单与回看") {
                HStack(spacing: 8) {
                    ForEach(TVGuideMode.allCases) { mode in
                        GuideModeTile(mode: mode,
                                      selected: (TVGuideMode(rawValue: tvGuideModeRaw) ?? .timeline) == mode) {
                            tvGuideModeRaw = mode.rawValue
                        }
                    }
                }
                .id("sec-tv-guide")
                Text("时间轴适合看今晚；传送门按主题聚合；时间环适合快速翻台。回看与追剧仍在节目单里操作。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Section("电视播放") {
                Picker("默认线路", selection: Bindable(settings).tvPreferBestSource) {
                    Text("最优源").tag(true)
                    Text("本台线路").tag(false)
                }
                .pickerStyle(.segmented)
                Text("最优源：同名频道在多个电视源里都有时，自动挑画质最高的一条；画面探测也按画质排序。"
                     + "选「本台线路」则先用频道所属源的线路，播放失败再顺延。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text("数字键换台缓冲")
                            .font(.system(size: 12))
                        Text("连续输入多位频道号时等这么久再跳台")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    HStack(spacing: 3) {
                        ForEach(["1", "0", "3"], id: \.self) { key in
                            Text(key)
                                .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                                .foregroundStyle(.secondary)
                                .frame(width: 17, height: 18)
                                .background(Color.primary.opacity(0.07),
                                            in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        }
                        Image(systemName: "arrow.right")
                            .font(.system(size: 7.5, weight: .bold))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 2)
                        Text("频道 103")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    Picker("", selection: Bindable(settings).tvDigitBufferSeconds) {
                        Text("1 秒").tag(1.0)
                        Text("1.5 秒").tag(1.5)
                        Text("2 秒").tag(2.0)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 168)
                }
                .id("sec-tv-play")
                Text("画面、音频与缓冲档位统一在「播放」页。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }

            Section {
                if tvCacheStats.isEmpty {
                    // 统计在读磁盘：先摆骨架行，别让整段突然出现。
                    ForEach(0..<3, id: \.self) { _ in
                        HStack(spacing: 10) {
                            SettingsSkeleton(width: 24, height: 24)
                            VStack(alignment: .leading, spacing: 4) {
                                SettingsSkeleton(width: 96, height: 9)
                                SettingsSkeleton(width: 140, height: 7)
                            }
                            Spacer(minLength: 8)
                            SettingsSkeleton(width: 46, height: 9)
                        }
                        .padding(.vertical, 3)
                    }
                }
                ForEach(tvCacheStats) { stat in
                    HStack(spacing: 10) {
                        Image(systemName: stat.symbol)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.secondary)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 1.5) {
                            Text(stat.title)
                                .font(.system(size: 12, weight: .medium))
                            Text(stat.detail)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                            if let policy = stat.policy {
                                Text(policy)
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(.tertiary)
                            }
                            if let limit = tvCacheLimitBytes(stat.kind), let bytes = stat.sizeBytes {
                                cacheBar(bytes,
                                         max: max(limit, bytes),
                                         color: tvCacheTint(stat.kind))
                            }
                        }
                        Spacer(minLength: 8)
                        Text(stat.sizeText)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                        if stat.canClear {
                            Button("清理") { clearTVCache(stat.kind) }
                                .controlSize(.small)
                                .disabled(tvCacheBusy)
                        }
                    }
                    .settingsRowHover()
                }

                limitPicker(title: "台标上限",
                            options: TVStorageCenter.logoLimitOptions,
                            selection: $tvLogoLimit,
                            unit: "MB") { value in
                    TVStorageCenter.setLogoLimitMB(value)
                    Task { await refreshTVCache() }
                }
                limitPicker(title: "画面截帧上限",
                            options: TVStorageCenter.previewLimitOptions,
                            selection: $tvPreviewLimit,
                            unit: "MB") { value in
                    TVStorageCenter.setPreviewLimitMB(value)
                    Task { await refreshTVCache() }
                }
                limitPicker(title: "节目单保留",
                            options: TVStorageCenter.epgRetentionOptions,
                            selection: $tvEPGRetention,
                            unit: "天") { value in
                    TVStorageCenter.setEPGRetentionDays(value)
                    Task { await refreshTVCache() }
                }

                HStack {
                    Spacer()
                    Button("全部清理") { clearAllTVCaches() }
                        .controlSize(.small)
                        .disabled(tvCacheBusy)
                }
            } header: {
                Text("直播缓存")
                    .id("sec-tv-cache")
            } footer: {
                Text("清理不会删除电视源；台标 / 截帧达到上限后淘汰最久未用的，节目单超过保留天数自动清理。")
            }
        }
        .scrollContentBackground(.hidden)
        .formStyle(.grouped)
    }

    func limitPicker(title: String,
                             options: [Int],
                             selection: Binding<Int>,
                             unit: String,
                             onPick: @escaping (Int) -> Void) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 12))
            Spacer()
            Picker("", selection: Binding(
                get: { selection.wrappedValue },
                set: { value in
                    selection.wrappedValue = value
                    onPick(value)
                }
            )) {
                ForEach(options, id: \.self) { value in
                    Text(value == 0 ? "不限" : "\(value) \(unit)").tag(value)
                }
            }
            .labelsHidden()
            .frame(width: 130)
        }
    }

    /// 统计要扫台标 / 截帧 / 节目单三个目录，放到后台算，回来再写 `@State`。
    func refreshTVCache() async {
        tvLogoLimit = TVStorageCenter.logoLimitMB
        tvPreviewLimit = TVStorageCenter.previewLimitMB
        tvEPGRetention = TVStorageCenter.epgRetentionDays
        let sourceCount = store.tvModel.playlists.count
        tvCacheStats = await Task.detached(priority: .utility) {
            TVStorageCenter.stats(probeRecords: 0, sourceCount: sourceCount)
        }.value
    }

    func clearTVCache(_ kind: TVCacheKind) {
        guard !tvCacheBusy else { return }
        tvCacheBusy = true
        Task { @MainActor in
            await TVStorageCenter.clear(kind, model: store.tvModel)
            tvCacheBusy = false
            await refreshTVCache()
        }
    }

    func clearAllTVCaches() {
        guard !tvCacheBusy else { return }
        tvCacheBusy = true
        Task { @MainActor in
            await TVStorageCenter.clearAll(model: store.tvModel)
            tvCacheBusy = false
            await refreshTVCache()
        }
    }

    /// 台标 / 截帧按 MB 上限画占用条；节目单按天保留，没有字节上限。
    func tvCacheLimitBytes(_ kind: TVCacheKind) -> Int64? {
        switch kind {
        case .logos:
            return tvLogoLimit > 0 ? Int64(tvLogoLimit) * 1_048_576 : nil
        case .previews:
            return tvPreviewLimit > 0 ? Int64(tvPreviewLimit) * 1_048_576 : nil
        default:
            return nil
        }
    }

    func tvCacheTint(_ kind: TVCacheKind) -> Color {
        switch kind {
        case .channels: return LumaBrand.violet
        case .epg: return LumaBrand.amber
        case .logos: return LumaBrand.cyan
        case .previews: return LumaBrand.mint
        case .probes, .localPlaylists: return .secondary
        }
    }
}


/// 节目单模式卡：每张卡里画一张迷你示意，选之前就知道长什么样。
struct GuideModeTile: View {
    let mode: TVGuideMode
    let selected: Bool
    let action: () -> Void

    private var tint: Color {
        selected ? Color.accentColor : Color.secondary.opacity(0.42)
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                preview
                    .frame(height: 28)
                Text(mode.title)
                    .font(.system(size: 11, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.8))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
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
                        .font(.system(size: 9.5))
                        .foregroundStyle(Color.accentColor)
                        .background(Circle().fill(Color(nsColor: .windowBackgroundColor)).padding(1))
                        .padding(5)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(mode.title)
        .settingsHoverLift()
    }

    @ViewBuilder
    private var preview: some View {
        switch mode {
        case .timeline:
            VStack(alignment: .leading, spacing: 3) {
                ForEach(0..<3, id: \.self) { row in
                    HStack(spacing: 2) {
                        RoundedRectangle(cornerRadius: 1, style: .continuous)
                            .fill(tint.opacity(0.45))
                            .frame(width: 9, height: 4)
                        RoundedRectangle(cornerRadius: 1, style: .continuous)
                            .fill(tint)
                            .frame(width: CGFloat(17 - row * 3), height: 4)
                        RoundedRectangle(cornerRadius: 1, style: .continuous)
                            .fill(tint.opacity(0.30))
                            .frame(width: 8, height: 4)
                    }
                }
            }
        case .portal:
            VStack(spacing: 3) {
                ForEach(0..<2, id: \.self) { _ in
                    HStack(spacing: 3) {
                        ForEach(0..<3, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                .fill(tint.opacity(0.55))
                                .frame(width: 14, height: 7)
                        }
                    }
                }
            }
        case .ring:
            ZStack {
                Circle()
                    .strokeBorder(tint.opacity(0.28), lineWidth: 2)
                    .frame(width: 22, height: 22)
                Circle()
                    .trim(from: 0.1, to: 0.62)
                    .stroke(tint, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                    .frame(width: 22, height: 22)
                    .rotationEffect(.degrees(-90))
                Circle()
                    .fill(tint)
                    .frame(width: 3.5, height: 3.5)
            }
        }
    }
}


/// 添加来源的品牌卡：色块 + 首字母标识，比通用 SF Symbol 更有辨识度。
struct SourceBrandTile: View {
    let monogram: String
    let tint: Color
    let title: String
    let detail: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                Text(monogram)
                    .font(.system(size: monogram.count > 1 ? 9 : 11, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(LinearGradient(colors: [tint, tint.opacity(0.65)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .shadow(color: tint.opacity(0.35), radius: 4, y: 1)
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(Color.primary.opacity(0.04),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(tint.opacity(0.16), lineWidth: 0.8)
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .settingsHoverLift()
        .help(detail)
    }
}


/// 阈值示例：一排小柱按当前阈值亮灭，调滑杆时能立刻看到「会留下几个」。
struct ThresholdSample: View {
    let threshold: Double

    /// 阈值大于 0.5 时按相似度取样，否则按分类置信度取样。
    private var scores: [Double] {
        threshold > 0.5
            ? [0.76, 0.82, 0.85, 0.88, 0.90, 0.93, 0.95, 0.97]
            : [0.08, 0.12, 0.18, 0.22, 0.26, 0.31, 0.36, 0.39]
    }

    private var isSimilarity: Bool { threshold > 0.5 }

    var body: some View {
        let kept = scores.filter { $0 >= threshold }.count
        HStack(spacing: 4) {
            Text("示例")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
            ForEach(Array(scores.enumerated()), id: \.offset) { _, score in
                Capsule()
                    .fill(score >= threshold ? Color.accentColor.opacity(0.75)
                                             : Color.primary.opacity(0.10))
                    .frame(width: 11, height: score >= threshold ? 7 : 4)
            }
            Text(isSimilarity
                 ? "会归入相似组 \(kept) / \(scores.count)"
                 : "会写入标签 \(kept) / \(scores.count)")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
            Spacer(minLength: 0)
        }
        .frame(height: 10)
        .animation(.easeOut(duration: 0.12), value: threshold)
    }
}
