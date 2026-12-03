import SwiftUI
import AppKit
import CoreGraphics
import LumaContentCore

extension SettingsView {

    // MARK: - 播放

    var playbackPage: some View {
        Form {
            Section {
                HStack(spacing: 8) {
                    ToggleTile(title: "自动播放",
                               detail: "打开即开始",
                               isOn: Bindable(settings).autoPlayVideo)
                    ToggleTile(title: "播完连播",
                               detail: "自动跳下一个视频",
                               isOn: Bindable(settings).autoPlayNextVideo)
                    ToggleTile(title: "循环",
                               detail: "单集循环播放",
                               isOn: Bindable(settings).loopVideoByDefault)
                    ToggleTile(title: "默认静音",
                               detail: "按 M 恢复",
                               isOn: Bindable(settings).muteVideoByDefault)
                }
                visionDivider
                    .padding(.vertical, 1)
                infoRow(icon: "speedometer",
                        title: "记忆倍速",
                        detail: "退出播放器时沿用当前倍速") {
                    Toggle("", isOn: Bindable(settings).videoRememberSpeed)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                Text("对图库、影院与网络资源全部生效。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            } header: {
                sectionHeader("起播", icon: "play.circle.fill", note: "打开、连播与倍速记忆")
                    .id("sec-play-start")
            }

            Section {
                infoRow(icon: "eye",
                        title: "查看完整 HDR",
                        detail: "预览也按 HDR 显示，不先压成 SDR") {
                    Toggle("", isOn: Bindable(settings).viewFullHDR)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                .id("sec-play-video")
                infoRow(icon: "sparkles.tv",
                        title: "HDR 片源",
                        detail: hdrDetail) {
                    Picker("", selection: Bindable(settings).videoHDRMode) {
                        ForEach(VideoHDRMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 250)
                    .help(settings.videoHDRMode.detail)
                }
                // 本机能不能真的走这条路，先在设置里说清楚，避免「开了没反应」。
                HStack(spacing: 6) {
                    capabilityPill("显示器 HDR", on: displaySupportsHDR,
                                   onText: "可输出", offText: "仅 SDR")
                    capabilityPill("杜比视界 P5", on: VideoSupport.supportsLibplacebo,
                                   onText: VideoSupport.dolbyVisionSupportText,
                                   offText: "缺 libplacebo")
                    Spacer(minLength: 0)
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("画面显示")
                            .font(.system(size: 12.5, weight: .medium))
                        Text("只改显示，不重编码")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                        Spacer(minLength: 0)
                    }
                    HStack(spacing: 8) {
                        ForEach(VideoFramingMode.allCases) { mode in
                            FramingTile(mode: mode,
                                        selected: settings.videoFramingMode == mode) {
                                settings.videoFramingMode = mode
                            }
                        }
                    }
                }

                infoRow(icon: "aspectratio",
                        title: "比例预设",
                        detail: "在显示层裁成固定比例，不改片源") {
                    HStack(spacing: 5) {
                        ForEach(VideoAspectPreset.allCases) { preset in
                            AspectPresetTile(preset: preset,
                                             selected: settings.videoAspectPreset == preset) {
                                settings.videoAspectPreset = preset
                            }
                        }
                    }
                }

                infoRow(icon: "arrow.triangle.2.circlepath",
                        title: "转码编码",
                        detail: "影响兼容性、体积与发热") {
                    Picker("", selection: Bindable(settings).videoTranscodeMode) {
                        ForEach(VideoTranscodeMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 220)
                    .help(settings.videoTranscodeMode.detail)
                }
                infoRow(icon: "cpu",
                        title: "优先系统硬解",
                        detail: "省电且快；个别显卡花屏时关闭") {
                    Toggle("", isOn: Bindable(settings).videoPreferHardwareDecoding)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                infoRow(icon: "display",
                        title: "按片源帧率切刷新率",
                        detail: "24p → 24Hz 可减少抖动") {
                    Toggle("", isOn: Bindable(settings).matchDisplayFrameRate)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                Text("个别显卡花屏时，同时关闭硬解与帧率匹配。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            } header: {
                sectionHeader("画面与解码", icon: "rectangle.on.rectangle", note: "HDR、显示方式与硬解")
            }

            Section {
                infoRow(icon: "hifispeaker.2",
                        title: "多声道输出",
                        detail: settings.audioDownmix == .source
                            ? "保留 5.1 / 7.1 源声道" : "统一混成 2.0，适合耳机") {
                    Picker("", selection: Bindable(settings).audioDownmix) {
                        ForEach(AudioDownmixMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 190)
                }
                infoRow(icon: "waveform",
                        title: "默认音轨",
                        detail: "没有匹配语言时回落到第一条") {
                    Picker("", selection: Bindable(settings).videoPreferredAudio) {
                        Text("原声").tag("original")
                        Text("国语").tag("zh")
                        Text("英语").tag("en")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 210)
                }
                infoRow(icon: "music.note",
                        title: "高倍速保持音调",
                        detail: "2× 以上不出现快放失真") {
                    Toggle("", isOn: Bindable(settings).preservePitchAtSpeed)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                infoRow(icon: "arrow.left.arrow.right",
                        title: "音轨即时切换",
                        detail: "一次装好全部音轨，切换不重载画面") {
                    Toggle("", isOn: Bindable(settings).instantAudioSwitch)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            } header: {
                sectionHeader("音频", icon: "speaker.wave.2.fill", note: "声道、音轨与变速")
                    .id("sec-play-audio")
            }

            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("网络缓冲")
                            .font(.system(size: 12, weight: .medium))
                        Text("仅远端片源")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                        Spacer(minLength: 0)
                    }
                    HStack(spacing: 8) {
                        ForEach(VideoBufferMode.allCases) { mode in
                            OptionTile(title: mode.title,
                                       detail: bufferDetail(mode),
                                       selected: settings.videoBufferMode == mode) {
                                settings.videoBufferMode = mode
                            }
                        }
                    }
                    Text(settings.videoBufferMode.detail)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)

                    // 当前档位到底用了多少：缓存占用与上限直接画出来。
                    HStack(spacing: 8) {
                        Text("已缓存")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                        ProgressView(value: bufferCacheFraction)
                            .progressViewStyle(.linear)
                            .controlSize(.mini)
                            .frame(width: 110)
                        Text("\(byteText(videoCacheSize)) / \(settings.videoCacheLimitGB) GB")
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Text("实测码率在播放信息（I）里看")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                    }
                }

                visionDivider

                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("快进 / 快退步长")
                            .font(.system(size: 12, weight: .medium))
                        Text("从走到冲，按习惯的节奏选")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                        Spacer(minLength: 0)
                    }
                    HStack(spacing: 8) {
                        speedSeekTile(seconds: 2, title: "慢走 · 2 秒", detail: "听清一句台词")
                        speedSeekTile(seconds: 3, title: "快走 · 3 秒", detail: "细看一个动作")
                        speedSeekTile(seconds: 5, title: "慢跑 · 5 秒", detail: "日常回看")
                        speedSeekTile(seconds: 10, title: "冲刺 · 10 秒", detail: "快速跳过一段")
                    }
                    HStack(spacing: 6) {
                        Text("其它步长")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                        Picker("", selection: Bindable(settings).videoSeekStep) {
                            ForEach([1.0, 2.0, 3.0, 5.0, 10.0, 15.0, 30.0], id: \.self) { value in
                                Text("\(Int(value)) 秒").tag(value)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 92)
                    }
                }

                visionDivider

                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("控制条")
                            .font(.system(size: 12, weight: .medium))
                        Text("播放控制出现在画面上的位置")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                        Spacer(minLength: 0)
                    }
                    HStack(spacing: 8) {
                        ForEach([VideoControlPlacement.topIntegrated, .floating]) { placement in
                            ControlPlacementTile(placement: placement,
                                                 selected: settings.videoControlPlacement == placement) {
                                settings.videoControlPlacement = placement
                            }
                        }
                    }
                    Text(settings.videoControlPlacement.detail)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                visionDivider

                HStack(spacing: 8) {
                    VisualToggleCard(title: "进度条悬停预览",
                                     detail: "指向进度条先看一帧",
                                     isOn: Bindable(settings).scrubPreviewEnabled) {
                        ScrubPreviewVisual()
                    }
                    FeatureToggleCard(symbol: "pip",
                                      title: "允许画中画",
                                      detail: "跳出窗口继续播放",
                                      isOn: Bindable(settings).videoPiPEnabled)
                    FeatureToggleCard(symbol: "play.square.stack",
                                      title: "系统媒体集成",
                                      detail: "控制中心与键盘媒体键",
                                      isOn: Bindable(settings).systemMediaIntegration)
                }

                visionDivider

                HStack(spacing: 10) {
                    Image(systemName: "externaldrive")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text("转码与边下边播缓存")
                            .font(.system(size: 12, weight: .medium))
                        Text("当前占用 \(ByteCountFormatter.string(fromByteCount: videoCacheSize, countStyle: .file)) · 超出按最久未用淘汰")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    HStack(spacing: 4) {
                        TextField("", value: Bindable(settings).videoCacheLimitGB, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 56)
                            .multilineTextAlignment(.trailing)
                            .onChange(of: settings.videoCacheLimitGB) { _, value in
                                if value < 1 { settings.videoCacheLimitGB = 1 }
                                if value > 999 { settings.videoCacheLimitGB = 999 }
                            }
                        Text("GB")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Button("清理") {
                        VideoCache.luma.clear()
                        videoCacheSize = 0
                    }
                    .controlSize(.small)
                }
                Text("字幕样式、自动挂载与字幕来源都在「影院 › 字幕」；起播、画面、音频与缓存只在这里定义一次。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                sectionHeader("网络与缓存", icon: "wifi", note: "缓冲、步长、控制条与画中画")
                    .id("sec-play-network")
            }
        }
        .scrollContentBackground(.hidden)
        .formStyle(.grouped)
    }

    /// 主屏能不能真的输出 HDR：EDR 余量 > 1 才算。
    var displaySupportsHDR: Bool {
        (NSScreen.main?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1) > 1.01
    }

    var bufferCacheFraction: Double {
        let limit = Double(max(settings.videoCacheLimitGB, 1)) * 1_073_741_824
        return min(1, max(0, Double(videoCacheSize) / limit))
    }

    /// 能力胶囊：绿＝本机可用，灰＝受限，一眼看出哪些开关真的会生效。
    func capabilityPill(_ title: String,
                                on: Bool,
                                onText: String,
                                offText: String) -> some View {
        let tint = on ? Color.green : Color.secondary
        return HStack(spacing: 4) {
            Image(systemName: on ? "checkmark.seal.fill" : "minus.circle")
                .font(.system(size: 9))
            Text("\(title)：\(on ? onText : offText)")
                .font(.system(size: 10, weight: .medium))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(tint.opacity(0.10), in: Capsule())
    }

    var hdrDetail: String {
        switch settings.videoHDRMode {
        case .automatic: return "HDR 屏保留，SDR 屏自动映射"
        case .toneMapSDR: return "统一映射到 SDR，颜色最稳"
        case .keepHDR: return "原样输出，适合 HDR 屏"
        }
    }

    func bufferDetail(_ mode: VideoBufferMode) -> String {
        switch mode {
        case .adaptive: return "弱网自动降档"
        case .smooth: return "优先不卡（默认）"
        case .balanced: return "画质与流畅兼顾"
        case .thrifty: return "最低带宽"
        }
    }

    func speedSeekTile(seconds: Double,
                               title: String,
                               detail: String) -> some View {
        SpeedSeekTile(seconds: seconds,
                      title: title,
                      detail: detail,
                      selected: abs(settings.videoSeekStep - seconds) < 0.01) {
            settings.videoSeekStep = seconds
        }
    }
}


/// 步长卡：人形 + 速度线，走得越快线条越密。
struct SpeedSeekTile: View {
    let seconds: Double
    let title: String
    let detail: String
    let selected: Bool
    let action: () -> Void

    private var figure: String {
        seconds >= 3 ? "figure.run" : "figure.walk"
    }

    private var trailCount: Int {
        switch seconds {
        case ..<3: return 1
        case ..<5: return 2
        case ..<10: return 3
        default: return 3
        }
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .center, spacing: 2) {
                    HStack(spacing: 2) {
                        ForEach(0..<trailCount, id: \.self) { index in
                            Capsule()
                                .fill(Color.accentColor.opacity(0.22 + Double(index) * 0.10))
                                .frame(width: seconds >= 10 ? 5 : 7, height: 2)
                        }
                    }
                    Image(systemName: figure)
                        .font(.system(size: 14, weight: .regular))
                        .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                }
                .frame(height: 24)
                Text(title)
                    .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.85))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected
                          ? AnyShapeStyle(LinearGradient(colors: [Color.accentColor.opacity(0.15),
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
        .settingsHoverLift()
    }
}


/// 控制条位置卡：顶栏融合 / 底部悬浮的迷你画面示意。
struct ControlPlacementTile: View {
    let placement: VideoControlPlacement
    let selected: Bool
    let action: () -> Void

    private var isTop: Bool { placement == .topIntegrated }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                videoMock
                Text(isTop ? "顶栏融合" : "底部悬浮")
                    .font(.system(size: 12, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.85))
                Text(isTop ? "并入窗口顶栏，画面完整，不遮挡字幕" : "深色悬浮条贴在画面底部，可拖动")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(9)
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
                        .padding(6)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    /// 一小格「视频画面」：深色画面 + 字幕条 + 对应位置的控制条。
    private var videoMock: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(LinearGradient(colors: [Color.black.opacity(0.80),
                                              Color.black.opacity(0.52)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))

            // 画面里的一点高光，避免整块死黑
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(Color.white.opacity(0.07))
                .frame(width: 46, height: 18)
                .offset(x: -38, y: 4)

            // 字幕条
            Capsule()
                .fill(Color.white.opacity(0.55))
                .frame(width: 52, height: 3)
                .offset(x: 18, y: isTop ? 9 : 4)

            if isTop {
                HStack(spacing: 3) {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 6, height: 6)
                    Capsule()
                        .fill(Color.primary.opacity(0.55))
                        .frame(width: 34, height: 3.5)
                    Capsule()
                        .fill(Color.primary.opacity(0.30))
                        .frame(width: 10, height: 3.5)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 4, weight: .bold))
                        .foregroundStyle(Color.primary.opacity(0.45))
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 3)
                .background(.ultraThinMaterial, in: Capsule())
                .frame(maxHeight: .infinity, alignment: .top)
                .padding(.top, 4)
            } else {
                VStack(spacing: 3) {
                    Spacer(minLength: 0)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color.black.opacity(0.62))
                        .frame(height: 15)
                        .overlay {
                            VStack(spacing: 2.5) {
                                HStack(spacing: 2) {
                                    Circle().fill(Color.white.opacity(0.85)).frame(width: 3.5, height: 3.5)
                                    Capsule().fill(Color.white.opacity(0.55)).frame(height: 1.6)
                                    Circle().fill(Color.white.opacity(0.85)).frame(width: 3.5, height: 3.5)
                                }
                                HStack(spacing: 2) {
                                    ForEach(0..<5, id: \.self) { index in
                                        Capsule()
                                            .fill(Color.white.opacity(index == 1 ? 0.75 : 0.35))
                                            .frame(width: index == 2 ? 9 : 5, height: 2.5)
                                    }
                                    Spacer(minLength: 0)
                                }
                            }
                            .padding(.horizontal, 5)
                        }
                        .padding(.horizontal, 3)
                }
                .padding(.bottom, 3)
            }
        }
        .frame(height: 40)
    }
}


/// 画面显示卡：一格迷你画面，适应留边 / 填充裁切 / 拉伸变形 / 原始 1:1。
struct FramingTile: View {
    let mode: VideoFramingMode
    let selected: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                frameMock
                    // 悬停时把示例画面推近一点，像真的在「试」这个显示方式。
                    .scaleEffect(hovering ? 1.06 : 1)
                    .animation(.easeOut(duration: 0.16), value: hovering)
                Text(mode.title)
                    .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.85))
                    .lineLimit(1)
                Text(shortDetail)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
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
        .help(mode.detail)
        .onHover { hovering = $0 }
        .settingsHoverLift()
    }

    private var shortDetail: String {
        switch mode {
        case .fit: return "完整画面留黑边"
        case .fill: return "铺满并裁掉边缘"
        case .stretch: return "铺满但会变形"
        case .actualSize: return "1:1 不缩放"
        }
    }

    /// 迷你画面：深色底 + 不同摆法的「片源」，让人一眼看出四种显示方式的差别。
    private var frameMock: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(LinearGradient(colors: [Color.black.opacity(0.82),
                                              Color.black.opacity(0.56)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            screen
        }
        .frame(height: 36)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5)
        }
    }

    @ViewBuilder
    private var screen: some View {
        switch mode {
        case .fit:
            // 画面完整落在框里，四周留黑边
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(Color.white.opacity(0.30))
                .frame(width: 52, height: 29)
        case .fill:
            // 画面比可见窗口大，只露出中间一块
            ZStack {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(Color.white.opacity(0.20))
                    .frame(width: 92, height: 48)
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.62), lineWidth: 0.8)
                    .frame(width: 58, height: 30)
            }
        case .stretch:
            // 圆被横向拉开，示意比例失真
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(Color.white.opacity(0.28))
                .frame(width: 88, height: 46)
                .overlay {
                    Circle()
                        .fill(Color.black.opacity(0.30))
                        .frame(width: 16, height: 16)
                        .scaleEffect(x: 1.7, y: 0.62)
                }
        case .actualSize:
            // 超出画面被裁切，只留 1:1 标识
            ZStack {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(Color.white.opacity(0.24))
                    .frame(width: 96, height: 40)
                Text("1:1")
                    .font(.system(size: 7.5, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.white.opacity(0.72))
            }
        }
    }
}


/// 悬停预览示意：进度条上方浮出该时间点的缩略帧。
struct ScrubPreviewVisual: View {
    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            VStack(spacing: 1) {
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(Color.accentColor.opacity(0.28))
                    .frame(width: 30, height: 16)
                    .overlay {
                        Image(systemName: "photo")
                            .font(.system(size: 7))
                            .foregroundStyle(Color.accentColor.opacity(0.8))
                    }
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.16)).frame(width: 58, height: 2.5)
                    Rectangle().fill(Color.accentColor).frame(width: 26, height: 2.5)
                    Circle().fill(Color.accentColor).frame(width: 6, height: 6).offset(x: 23)
                }
                .frame(width: 58)
            }
            Spacer(minLength: 0)
        }
    }
}
