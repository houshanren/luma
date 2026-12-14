import SwiftUI
import LumaContentCore

/// 电视频道动作的唯一实现：窗口工具栏与画面 OSD 共用同一套按钮、同一顺序。
/// 顺序固定：线路 / 睡眠 / 录制 / 截帧 / 字幕 / 节目单 / 收藏。
struct TVChannelActionCluster: View {
    /// 放的位置不同，视觉不同，但动作与顺序完全一致。
    enum Style {
        case toolbar
        case overlay
    }

    @Environment(LibraryStore.self) private var store
    @Environment(IPTVBrowserModel.self) private var tv
    @Environment(ViewerModel.self) private var viewer

    let channel: TVChannel
    let photoID: UUID
    let isLive: Bool
    @Binding var showGuide: Bool
    var style: Style = .toolbar
    var onCapture: () -> Void

    private var lineIndex: Int { store.tvLineIndex(for: photoID) }
    private var lineCount: Int { store.tvLineCount(for: photoID) }
    private var isFavorite: Bool { tv.isFavorite(channel) }

    var body: some View {
        HStack(spacing: style == .overlay ? 4 : 1) {
            if isLive, lineCount > 1 { lineMenu }
            if isLive {
                sleepMenu
                button("record.circle", help: "录制 30 秒片段") {
                    TVClipRecorder.shared.record(channel: channel) { message in
                        store.showToast(message)
                    }
                }
            }
            button("camera", help: "截帧保存（连同频道 / 节目信息）", action: onCapture)
            if isLive {
                // 自动字幕：本机识别；英文频道再译成中文，中文频道直接出字幕。
                // 按钮始终显示：模型没装时点一下会弹「需要下载」，下载完自动开播字幕。
                let live = store.liveSubtitle
                let ready = LiveSubtitleAssets.isReady
                button(live.isOn ? "captions.bubble.fill" : "captions.bubble",
                       help: live.isOn
                             ? "关闭自动字幕 (C)"
                             : (ready ? "自动字幕：识别 + 英译中 · 本机离线 (C)"
                                      : "自动字幕：首次使用会下载识别与翻译模型 (C)"),
                       active: live.isOn) {
                    if live.isOn {
                        live.stop()
                        return
                    }
                    let playing = store.tvPlaybackChannel(for: photoID)?.streamURL ?? channel.streamURL
                    guard let url = URL(string: playing) else { return }
                    store.dependencyGate.ensure(.subtitles) {
                        ModelRegistry.setEnabled(true, for: .liveSubtitle)
                        store.showToast("自动字幕准备中…")
                        live.start(channel, streamURL: url)
                    }
                }
            }
            button(showGuide ? "sidebar.right" : "list.bullet.rectangle",
                   help: "节目单 (E)",
                   active: showGuide) {
                showGuide.toggle()
            }
            button(isFavorite ? "star.fill" : "star",
                   help: "收藏频道 (S)",
                   active: isFavorite) {
                tv.toggleFavorite(channel)
                store.showToast(tv.isFavorite(channel)
                                ? "已收藏 \(channel.name)"
                                : "已取消收藏 \(channel.name)")
            }
        }
    }

    // MARK: - 按钮

    @ViewBuilder
    private func button(_ symbol: String,
                        help: String,
                        active: Bool = false,
                        action: @escaping () -> Void) -> some View {
        switch style {
        case .toolbar:
            VideoDeckButton(icon: symbol, active: active, help: help, action: action)
        case .overlay:
            Button(action: action) {
                iconLabel(symbol, active: active)
            }
            .buttonStyle(.plain)
            .help(help)
        }
    }

    /// 线路选择：按接入平台分组，列出这个台在所有平台里的全部线路。
    private var lineMenu: some View {
        Menu {
            ForEach(store.tvLineGroups(for: photoID)) { group in
                Section {
                    ForEach(group.lines) { line in
                        Button {
                            store.selectTVLine(url: line.url, for: photoID)
                        } label: {
                            Text(line.url == activeURL ? "✓ \(line.title)" : line.title)
                        }
                    }
                } header: {
                    Text(group.sourceName)
                }
            }
        } label: {
            iconLabel("arrow.triangle.2.circlepath")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("选择线路 · 当前 \(lineIndex + 1)/\(lineCount)（← → 循环）")
    }

    private var activeURL: String {
        store.tvPlaybackChannel(for: photoID)?.streamURL ?? channel.streamURL
    }

    /// 睡眠定时：30 / 60 / 90 分钟后渐隐停止。
    private var sleepMenu: some View {
        Menu {
            ForEach([30, 60, 90], id: \.self) { minutes in
                Button("\(minutes) 分钟后停止") {
                    viewer.startTVSleepTimer(minutes: minutes)
                    store.showToast("已设置 \(minutes) 分钟睡眠定时")
                }
            }
            if viewer.tvSleepMinutes != nil {
                Divider()
                Button("关闭睡眠定时") {
                    viewer.cancelTVSleepTimer()
                    store.showToast("已关闭睡眠定时")
                }
            }
        } label: {
            iconLabel("moon.zzz", active: viewer.tvSleepMinutes != nil)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(viewer.tvSleepMinutes.map { "睡眠定时：\($0) 分钟后停止" } ?? "睡眠定时")
    }

    // MARK: - 图标样式

    @ViewBuilder
    private func iconLabel(_ symbol: String, active: Bool = false) -> some View {
        switch style {
        case .toolbar:
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(active ? Color.accentColor : Color.primary.opacity(0.82))
                .frame(width: 26, height: 24)
                .contentShape(Rectangle())
        case .overlay:
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(active ? TVBrand.gold : Color.white.opacity(0.82))
                .frame(width: 26, height: 24)
                .background(Color.white.opacity(0.10),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
    }
}
