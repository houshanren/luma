import SwiftUI
import PlaybackCore

/// 电视 OSD：叠在播放画面上的一层频道语义，不接管播放器本身。
/// 频道信息与动作都收在窗口工具栏里；画面只保留节目单抽屉。
/// 信息贴边、中间留空，保证不遮住画面主体。
struct TVPlaybackOverlay: View {
    @Environment(LibraryStore.self) private var store
    @Environment(IPTVBrowserModel.self) private var tv

    let channel: TVChannel
    let photoID: UUID
    let isLive: Bool
    let controlsVisible: Bool
    @Binding var showGuide: Bool
    let model: VideoPlayerModel
    /// 全部线路失败：只保留顶部频道信息，收起抽屉。
    var failureMode: Bool = false
    /// 频道级动作（截帧 / 节目单 / 收藏频道）是否已经由窗口工具栏承载：
    /// 工具栏可见时不再在画面里重复一份，全屏或独立查看器时仍保留。
    var usesWindowToolbarActions: Bool = false
    /// 截帧：把当前画面连同频道 / 节目信息存下来。
    var onCaptureFrame: () -> Void = {}

    @State private var dayOffset = 0
    /// 节目单里正在悬停的节目：行底色与操作胶囊只在悬停时抬起。
    @State private var hoveredProgramID: String?

    private var currentProgram: TVEPGProgram? { tv.currentProgram(for: channel) }

    /// 回看时真正在播的那一档：名字与时间取播放器里的这一条，
    /// 不能拿「这个台现在直播的节目」顶替，否则 OSD 会张冠李戴。
    private var catchupProgram: TVEPGProgram? {
        guard channel.isCatchUp, let photo = store.tvPlaybackPhoto(for: photoID) else { return nil }
        let start = photo.capturedAt
        return TVEPGProgram(id: "catchup-\(photo.id.uuidString)",
                            channelID: channel.tvgID ?? channel.id,
                            title: photo.title ?? channel.name,
                            start: start,
                            end: start.addingTimeInterval(max(photo.duration ?? 0, 60)))
    }

    /// OSD 与节目单共用的「这一档」：直播看当前节目，回看看真正点开的那档。
    private var displayProgram: TVEPGProgram? { catchupProgram ?? currentProgram }
    private var lineCount: Int { store.tvLineCount(for: photoID) }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                // 全屏 / 独立查看器没有窗口工具栏：在画面左上角补一条紧凑频道信息，
                // 频道号、台标、Now & Next、线路读数一个不少。
                if !usesWindowToolbarActions {
                    HStack(spacing: 0) {
                        compactInfoBar
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 10)
                    .transition(.opacity)
                }
                Spacer(minLength: 0)
                // 频道信息与动作都已经并入窗口工具栏；画面在全屏 / 独立查看器时
                // 才补一小块操作胶囊，其余情况保持干净的纯画面。
                if !usesWindowToolbarActions, controlsVisible, !failureMode {
                    HStack {
                        Spacer(minLength: 0)
                        actionDock
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 8)
                    .transition(.opacity)
                }
                // 字幕状态：起流 / 识别都要十几秒，给一条明确的反馈，
                // 免得用户以为按钮没生效。
                if store.liveSubtitle.isOn, !failureMode {
                    HStack(spacing: 0) {
                        liveSubtitleStatus
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 8)
                }
            }

            if showGuide, !failureMode {
                GeometryReader { proxy in
                    HStack(spacing: 0) {
                        Spacer(minLength: 0)
                        // 概念 B：抽屉宽 392px，窄屏不超过画面 46%，只覆盖右侧。
                        guideDrawer(width: min(392, max(288, proxy.size.width * 0.46)),
                                    maxHeight: max(300, proxy.size.height - 28))
                            .padding(.vertical, 14)
                            .padding(.trailing, 14)
                    }
                }
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: controlsVisible)
        .animation(.easeOut(duration: 0.22), value: showGuide)
        .task { tv.loadEPGIfNeeded() }
        .onAppear { dayOffset = catchupDayOffset }
        .onChange(of: showGuide) { _, open in
            // 打开「节目信息」时按需检查节目单：内存缓存够新就直接用，
            // 过期才把刷新排进后台任务，不挡播放。
            if open { tv.loadEPGIfNeeded() }
        }
        .onChange(of: currentProgram?.id) { _, _ in
            // 直播节目切换时把抽屉拉回「今天」；回看停在它自己的那一天。
            if !channel.isCatchUp, dayOffset != 0, currentProgram != nil { dayOffset = 0 }
        }
        .onChange(of: photoID) { _, _ in
            // 换到回看时，抽屉直接翻到这档节目播出的那一天。
            dayOffset = catchupDayOffset
        }
        .onChange(of: tv.reminderNotice) { _, notice in
            guard let notice else { return }
            store.showToast(notice)
            tv.clearReminderNotice()
        }
    }

    // MARK: - 画面左上角紧凑频道信息

    /// 只在没有窗口工具栏时出现：全屏沉浸或独立查看器窗口。
    private var compactInfoBar: some View {
        HStack(spacing: 9) {
            Text(tv.channelNumberLabel(for: channel))
                .font(.system(size: 19, weight: .black, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
                .fixedSize()

            TVLogoImage(urlString: channel.logoURL,
                        size: CGSize(width: 42, height: 20),
                        cornerRadius: 4)
                .fixedSize()

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(channel.name)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if channel.isCatchUp {
                        Text("回看")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(.white.opacity(0.75))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Color.white.opacity(0.16),
                                        in: Capsule(style: .continuous))
                    } else {
                        TVLiveBadge()
                    }
                }
                HStack(spacing: 5) {
                    if let program = displayProgram {
                        Text(program.title)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.white.opacity(0.82))
                            .lineLimit(1)
                        Text(clock(program.start) + " – " + clock(program.end))
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.55))
                            .fixedSize()
                    } else {
                        Text("暂无节目单")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                    Text("·")
                        .foregroundStyle(.white.opacity(0.35))
                    Text("\(lineCount) 线路 · \(channel.isHLS ? "HLS" : "HTTP")")
                        .font(.system(size: 9))
                        .foregroundStyle(.white.opacity(0.55))
                        .fixedSize()
                    // 卡顿计数：本次播放卡过几次，直接写在频道舱里，反馈时一眼能看到。
                    if store.tvLiveStallCount(for: photoID) > 0 {
                        Text("· 卡 \(store.tvLiveStallCount(for: photoID)) 次")
                            .font(.system(size: 9))
                            .foregroundStyle(TVBrand.warning.opacity(0.9))
                            .fixedSize()
                    }
                }
            }

            // 节目进度：与工具栏频道舱同一条细线。回看有自己的进度条，这里不再画「节目已播比例」。
            if !channel.isCatchUp {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.16))
                        Capsule().fill(TVBrand.wave)
                            .frame(width: max(0, proxy.size.width
                                              * (displayProgram.map(programProgress) ?? 0)))
                    }
                }
                .frame(width: 110, height: 2)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.ultraThinMaterial)
                .environment(\.colorScheme, .dark)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.6)
        }
        .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
    }

    // MARK: - 画面操作胶囊

    /// 自动字幕的当前阶段：准备模型 / 正在听 / 已开启。
    private var liveSubtitleStatus: some View {
        let live = store.liveSubtitle
        let text: String
        let tint: Color
        switch live.state {
        case .preparing:
            text = "自动字幕 · 准备模型…"
            tint = TVBrand.gold
        case .running:
            text = live.recent.isEmpty ? "自动字幕 · 正在听…" : "自动字幕 · 已开启"
            tint = live.recent.isEmpty ? TVBrand.gold : TVBrand.wave
        case .failed:
            text = "自动字幕 · 已停止"
            tint = TVBrand.signal
        case .off:
            text = ""
            tint = .clear
        }
        return HStack(spacing: 5) {
            Circle().fill(tint).frame(width: 4, height: 4)
            Text(text)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.82))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.black.opacity(0.42), in: Capsule(style: .continuous))
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5)
        }
        .fixedSize()
    }

    /// 画面右下角的一小块操作胶囊：线路 / 睡眠 / 录制 / 截帧 / 字幕 / 节目单 / 收藏。
    /// 频道号、台名、Now & Next 与线路读数已经并入窗口工具栏的「频道舱」，
    /// 这里只保留可点的动作，不再单独占一条信息卡。
    private var actionDock: some View {
        topBarActions
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .environment(\.colorScheme, .dark)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.6)
            }
            .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
    }

    private var topBarActions: some View {
        // 与窗口工具栏共用同一个动作组：线路 / 睡眠 / 录制 / 截帧 / 字幕 / 节目单 / 收藏
        // 的位置和图标不会再随入口不同而漂移。
        TVChannelActionCluster(channel: channel,
                               photoID: photoID,
                               isLive: isLive,
                               showGuide: $showGuide,
                               style: .overlay,
                               onCapture: onCaptureFrame)
    }

    // MARK: - 节目单抽屉（影院放映单）

    private func guideDrawer(width: CGFloat, maxHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            guideHeader

            dayChips
                .padding(.horizontal, 16)
                .padding(.bottom, 12)

            Rectangle()
                .fill(LinearGradient(colors: [TVBrand.gold.opacity(0.22),
                                              Color.white.opacity(0.04)],
                                     startPoint: .leading,
                                     endPoint: .trailing))
                .frame(height: 0.7)

            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    if dayPrograms.isEmpty {
                        VStack(spacing: 7) {
                            Image(systemName: tv.isLoadingEPG ? "hourglass" : "calendar.badge.exclamationmark")
                                .font(.system(size: 18, weight: .light))
                                .foregroundStyle(TVBrand.gold.opacity(0.55))
                            Text(tv.isLoadingEPG ? "正在读取节目单…" : "这一天还没有节目单")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.white.opacity(0.45))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 34)
                    } else {
                        TimelineView(.periodic(from: .now, by: 30)) { _ in
                            LazyVStack(spacing: 1) {
                                ForEach(dayPrograms) { program in
                                    programRow(program)
                                        .id(program.id)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                        }
                    }
                }
                .onAppear {
                    if let target = scrollTargetID {
                        proxy.scrollTo(target, anchor: .center)
                    }
                }
                .onChange(of: dayOffset) { _, _ in
                    if let target = scrollTargetID {
                        proxy.scrollTo(target, anchor: .center)
                    }
                }
                .onChange(of: scrollTargetID) { _, target in
                    // 节目单是异步到的：目标节目出现后再补一次滚动。
                    guard let target else { return }
                    proxy.scrollTo(target, anchor: .center)
                }
            }
            .frame(maxHeight: .infinity)

            guideFooter
        }
        .frame(width: width)
        .frame(maxHeight: maxHeight)
        .background { guideDrawerBackground }
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.7)
        }
        .overlay(alignment: .top) {
            LinearGradient(colors: [TVBrand.gold.opacity(0.30), .clear],
                           startPoint: .leading, endPoint: .trailing)
                .frame(height: 0.8)
                .padding(.horizontal, 24)
        }
        .shadow(color: .black.opacity(0.55), radius: 30, y: 14)
    }

    /// 抽屉头：英文 kicker + 台名衬线大字 + 日期与节目数，像一张影院放映单。
    private var guideHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Text("PROGRAM GUIDE")
                    .font(.system(size: 8.5, weight: .bold))
                    .tracking(2.2)
                    .foregroundStyle(TVBrand.gold.opacity(0.9))
                Rectangle()
                    .fill(TVBrand.gold.opacity(0.28))
                    .frame(width: 18, height: 0.7)
                Text("\(dayPrograms.count) 个节目")
                    .font(.system(size: 8.5, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.34))
                Spacer(minLength: 0)
                Button {
                    showGuide = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white.opacity(0.65))
                        .frame(width: 22, height: 22)
                        .background(Color.white.opacity(0.07), in: Circle())
                        .overlay {
                            Circle().strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
                        }
                }
                .buttonStyle(.plain)
                .help("收起节目单 (E)")
            }

            HStack(spacing: 9) {
                TVLogoImage(urlString: channel.logoURL,
                            size: CGSize(width: 38, height: 21),
                            cornerRadius: 4)
                    .padding(4)
                    .background(Color.white.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.07), lineWidth: 0.5)
                    }

                VStack(alignment: .leading, spacing: 2) {
                    Text(channel.name)
                        .font(.system(size: 21, weight: .bold, design: .serif))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text(dayTitle(dayOffset))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.62))
                        Circle()
                            .fill(Color.white.opacity(0.25))
                            .frame(width: 2.5, height: 2.5)
                        Text(dayCaption)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.4))
                    }
                }
                Spacer(minLength: 0)
                if channel.isCatchUp {
                    Text("回看")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(TVBrand.onGold)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(TVBrand.gold.opacity(0.9), in: Capsule(style: .continuous))
                } else if isLive, dayOffset == 0 {
                    TVLiveBadge()
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    private var dayChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(dayOffsets, id: \.self) { offset in
                    let active = dayOffset == offset
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) { dayOffset = offset }
                    } label: {
                        HStack(spacing: 4) {
                            if active {
                                Circle()
                                    .fill(TVBrand.gold)
                                    .frame(width: 3.5, height: 3.5)
                            }
                            Text(dayTitle(offset))
                                .font(.system(size: 10.5, weight: active ? .semibold : .medium))
                        }
                        .foregroundStyle(active ? TVBrand.gold : Color.white.opacity(0.55))
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(active ? TVBrand.gold.opacity(0.14) : Color.white.opacity(0.045),
                                    in: Capsule(style: .continuous))
                        .overlay {
                            Capsule(style: .continuous)
                                .strokeBorder(active ? TVBrand.gold.opacity(0.50)
                                                     : Color.white.opacity(0.06),
                                              lineWidth: 0.6)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.trailing, 2)
        }
    }

    private func programRow(_ program: TVEPGProgram) -> some View {
        let live = program.isLive && dayOffset == 0
        let past = program.end <= Date()
        let future = program.start > Date()
        let catchUp = past && !(channel.catchUpSource ?? "").isEmpty
        let reminded = tv.isReminded(program)
        let hovered = hoveredProgramID == program.id
        let playable = catchUp || future
        let progress = programProgress(program)
        let remaining = max(0, Int(program.end.timeIntervalSinceNow / 60))

        return Button {
            if catchUp {
                showGuide = false
                store.openTVCatchup(channel, program: program)
            } else if future {
                tv.toggleReminder(program, channel: channel)
            }
        } label: {
            HStack(spacing: 0) {
                Text(clock(program.start))
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(live ? TVBrand.signal
                                          : Color.white.opacity(past ? 0.30 : 0.55))
                    .frame(width: 42, alignment: .trailing)
                    .padding(.trailing, 9)

                // 时间轴：一根细脊 + 每档一个节点，正在播的节点带一层红光。
                ZStack {
                    Rectangle()
                        .fill(Color.white.opacity(0.07))
                        .frame(width: 1)
                    if live {
                        Circle()
                            .fill(TVBrand.signal.opacity(0.16))
                            .frame(width: 15, height: 15)
                    }
                    Circle()
                        .fill(live ? TVBrand.signal
                                   : (past ? TVBrand.gold.opacity(0.70)
                                           : Color.white.opacity(0.22)))
                        .frame(width: live ? 6 : 4.5, height: live ? 6 : 4.5)
                }
                .frame(width: 14)
                .padding(.trailing, 9)

                VStack(alignment: .leading, spacing: 3) {
                    Text(program.title)
                        .font(.system(size: live ? 12.5 : 11.5,
                                     weight: live ? .semibold : .regular,
                                     design: live ? .serif : .default))
                        .foregroundStyle(.white.opacity(live ? 0.96 : 0.78))
                        .lineLimit(1)

                    HStack(spacing: 5) {
                        Text("\(max(1, Int(program.duration / 60))) 分钟")
                        if live {
                            Text("· 已播 \(Int(progress * program.duration / 60)) 分钟")
                            Text("· 还剩 \(remaining) 分钟")
                                .foregroundStyle(TVBrand.gold.opacity(0.72))
                        } else if let subtitle = program.subtitle, !subtitle.isEmpty {
                            Text("· \(subtitle)")
                                .lineLimit(1)
                        }
                    }
                    .font(.system(size: 9))
                    .foregroundStyle(.white.opacity(0.32))
                    .lineLimit(1)

                    if live {
                        GeometryReader { proxy in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.10))
                                Capsule()
                                    .fill(LinearGradient(colors: [TVBrand.signal,
                                                                  TVBrand.gold.opacity(0.85)],
                                                         startPoint: .leading,
                                                         endPoint: .trailing))
                                    .frame(width: max(2, proxy.size.width * progress))
                            }
                        }
                        .frame(height: 2)
                        .padding(.top, 2)
                    }
                }

                Spacer(minLength: 6)

                guideStatusPill(live: live, past: past,
                                catchUp: catchUp, reminded: reminded)
                    .opacity(hovered || live || reminded ? 1 : 0.82)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, live ? 10 : 7)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(live
                          ? AnyShapeStyle(LinearGradient(colors: [TVBrand.signal.opacity(0.15),
                                                                  TVBrand.gold.opacity(0.035)],
                                                         startPoint: .leading,
                                                         endPoint: .trailing))
                          : AnyShapeStyle(hovered ? Color.white.opacity(0.045) : Color.clear))
            }
            .overlay {
                if live || hovered {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(live ? TVBrand.signal.opacity(0.22)
                                           : Color.white.opacity(0.07),
                                      lineWidth: 0.6)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!playable)
        .onHover { inside in
            if inside {
                hoveredProgramID = program.id
            } else if hoveredProgramID == program.id {
                hoveredProgramID = nil
            }
        }
        .help(future
              ? (reminded ? "点击取消开播提醒" : "节目开播时用系统通知提醒")
              : (catchUp ? "回看 \(program.title)" : program.title))
    }

    /// 行尾状态胶囊：直播用红、可回看用金、可预约用中性白。
    private func guideStatusPill(live: Bool, past: Bool,
                                 catchUp: Bool, reminded: Bool) -> some View {
        let color = statusColor(live: live, past: past, catchUp: catchUp, reminded: reminded)
        return HStack(spacing: 3.5) {
            if live {
                Circle()
                    .fill(color)
                    .frame(width: 4, height: 4)
            }
            Text(statusText(live: live, past: past, catchUp: catchUp, reminded: reminded))
                .font(.system(size: 8.5, weight: .semibold))
                .tracking(live ? 0.8 : 0)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(color.opacity(live ? 0.14 : 0.08), in: Capsule(style: .continuous))
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(color.opacity(0.22), lineWidth: 0.5)
        }
        .fixedSize()
    }

    private var guideFooter: some View {
        HStack(spacing: 10) {
            guideLegendDot(TVBrand.gold.opacity(0.8), "可回看")
            guideLegendDot(TVBrand.signal, "正在播")
            guideLegendDot(Color.white.opacity(0.28), "可预约")
            Spacer(minLength: 0)
            Text("E")
                .font(.system(size: 8, weight: .bold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.5))
                .padding(.horizontal, 4)
                .padding(.vertical, 1.5)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 3))
            Text("收起")
                .font(.system(size: 8.5))
                .foregroundStyle(.white.opacity(0.28))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(Color.black.opacity(0.18))
        .overlay(alignment: .top) {
            Rectangle().fill(Color.white.opacity(0.05)).frame(height: 0.6)
        }
    }

    private func guideLegendDot(_ color: Color, _ title: String) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 4, height: 4)
            Text(title)
                .font(.system(size: 8.5))
                .foregroundStyle(.white.opacity(0.35))
        }
    }

    /// 抽屉底：深色玻璃 + 左上暖金环境光 + 右下一点信号红，和影院的海报灯箱同一套语言。
    private var guideDrawerBackground: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(.ultraThinMaterial)
                .environment(\.colorScheme, .dark)
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.07, green: 0.075, blue: 0.11).opacity(0.72),
                                              Color.black.opacity(0.78)],
                                     startPoint: .topLeading,
                                     endPoint: .bottomTrailing))
            RadialGradient(colors: [TVBrand.gold.opacity(0.11), .clear],
                           center: .topLeading, startRadius: 0, endRadius: 300)
            RadialGradient(colors: [TVBrand.signal.opacity(0.07), .clear],
                           center: .bottomTrailing, startRadius: 0, endRadius: 260)
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    /// 抽屉副标题：日期 + 星期，不再重复「今天」。
    private var dayCaption: String {
        let calendar = Calendar.current
        guard let date = calendar.date(byAdding: .day, value: -dayOffset, to: Date()) else { return "" }
        return date.formatted(.dateTime.month(.defaultDigits).day().weekday(.wide))
    }

    // MARK: - 数据

    /// 节目单抽屉要滚到哪一条：回看滚到真正在播的那档，直播滚到当前节目。
    private var scrollTargetID: String? {
        if channel.isCatchUp, let photo = store.tvPlaybackPhoto(for: photoID) {
            return dayPrograms.first {
                abs($0.start.timeIntervalSince(photo.capturedAt)) < 120
            }?.id
        }
        return currentProgram?.id
    }

    /// 回看节目所在的日期偏移（0 = 今天，1 = 昨天…）。
    private var catchupDayOffset: Int {
        guard channel.isCatchUp, let photo = store.tvPlaybackPhoto(for: photoID) else { return 0 }
        let calendar = Calendar.current
        return calendar.dateComponents([.day],
                                       from: calendar.startOfDay(for: photo.capturedAt),
                                       to: calendar.startOfDay(for: Date())).day ?? 0
    }

    private var dayPrograms: [TVEPGProgram] {
        let calendar = Calendar.current
        guard let day = calendar.date(byAdding: .day, value: -dayOffset, to: Date()) else { return [] }
        let start = calendar.startOfDay(for: day)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return [] }
        return tv.programs(for: channel)
            .filter { $0.start >= start && $0.start < end }
            .sorted { $0.start < $1.start }
    }

    private var dayOffsets: [Int] {
        let supportsCatchUp = !(channel.catchUpSource ?? "").isEmpty
        // 正数 = 过去（回看天数由源声明），负数 = 未来（预约）。
        // 与节目回看页一致：前天 / 昨天 / 今天 / 明天 / 后天。
        let past = supportsCatchUp ? min(6, channel.effectiveCatchUpDays - 1) : 0
        if channel.isCatchUp {
            // 回看只翻过去：默认停在它播出的那一天，也能继续往前翻。
            return Array(0...max(past, min(6, catchupDayOffset)))
        }
        return Array(-2...past)
    }

    private func dayTitle(_ offset: Int) -> String {
        switch offset {
        case -2: return "后天"
        case -1: return "明天"
        case 0: return "今天"
        case 1: return "昨天"
        default:
            let calendar = Calendar.current
            guard let date = calendar.date(byAdding: .day, value: -offset, to: Date()) else { return "今天" }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "zh_CN")
            formatter.dateFormat = "EEE"
            return formatter.string(from: date)
        }
    }

    private func statusText(live: Bool, past: Bool, catchUp: Bool, reminded: Bool) -> String {
        if live { return "直播" }
        if past { return catchUp ? "回看" : "已结束" }
        return reminded ? "已预约" : "预约"
    }

    private func statusColor(live: Bool, past: Bool, catchUp: Bool, reminded: Bool) -> Color {
        if live { return TVBrand.signal }
        if past { return catchUp ? TVBrand.gold.opacity(0.92) : Color.white.opacity(0.32) }
        return reminded ? TVBrand.gold : Color.white.opacity(0.45)
    }

    private func programProgress(_ program: TVEPGProgram) -> Double {
        let now = Date()
        guard program.end > program.start else { return 0 }
        return min(1, max(0, now.timeIntervalSince(program.start) / program.duration))
    }

    private func clock(_ date: Date) -> String {
        Self.clockFormatter.string(from: date)
    }

    private static let clockFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
}
