#if os(iOS)
import SwiftUI
import UIKit
import LumaDomain
import LumaRemoteClient
import LumaMobileKit
import PlaybackCore

/// 我的页：照 iOS「设置」的样子做分组列表。
/// 最外面只放常用的：主机、源与接入、播放投屏、回传、外观、功能拾起、缓存；
/// 诊断与开源许可收进「关于拾光」。
///
/// 所有二级页面都走 `NavigationStack` 原生 push，不再用弹窗；
/// 就像系统设置里点「通用 › 关于本机」那样，返回手势与标题栏都由系统负责。
struct PhoneMeView: View {
    let model: MobileHostModel
    @Binding var appearance: PhoneAppearance
    /// 电视足迹：切到「电视」页并把那条直播源选上。
    var onOpenTV: (TVPlaylist) -> Void = { _ in }

    @Environment(\.phoneTheme) private var theme
    @Environment(PhoneToast.self) private var toast

    /// 局域网发现：进「主机」页就开始扫，一有结果直接列出来。
    @State private var discovery = HostDiscovery.shared
    /// 手动填的地址记在本机：跨网段连过一次后，下次点开就带着上次那台 Mac。
    @AppStorage(SettingsKeys.mobileManualAddress) private var manualAddress = ""
    @State private var manualCode = ""
    @State private var showManual = false
    /// 本机在主机设备表里的名字：留空就用系统给的（真机上只有「iPhone」）。
    @AppStorage(MobileDeviceName.storageKey) private var deviceName = ""
    /// 等待确认的倒计时。
    @State private var hostNow = Date()

    @AppStorage(SettingsKeys.mobileAutoUpload) private var autoUpload = true
    @AppStorage(SettingsKeys.mobileWiFiOnly) private var wifiOnly = true
    @AppStorage(SettingsKeys.mobileMotion) private var motion = true
    @AppStorage(SettingsKeys.mobilePiP) private var pip = true
    /// AI 小球默认关闭：想用再从「外观与系统」里打开。
    @AppStorage(SettingsKeys.mobileAssistantOrb) private var assistantOrb = false
    @AppStorage(SettingsKeys.mobileNight) private var nightMode = false
    /// 播放缓冲：与 Mac 共用同一个设置键与三档定义。
    @AppStorage(SettingsKeys.videoBufferProfile) private var bufferProfileRaw = BufferProfile.defaultProfile.rawValue
    @AppStorage(SettingsKeys.mobileFeatureLibrary) private var featureLibrary = true
    @AppStorage(SettingsKeys.mobileFeatureTV) private var featureTV = true
    @AppStorage(SettingsKeys.mobileFeatureCinema) private var featureCinema = true
    @AppStorage(SettingsKeys.mobileFeatureResource) private var featureResource = true

    @AppStorage(SettingsKeys.mobileNotifyPremiere) private var notifyPremiere = true
    @AppStorage(SettingsKeys.mobileNotifyTransfer) private var notifyTransfer = true
    @AppStorage(SettingsKeys.mobileNotifyShare) private var notifyShare = true
    @AppStorage(SettingsKeys.mobileNotifyDeeplink) private var notifyDeeplink = true
    @AppStorage(SettingsKeys.mobileReduceTransparency) private var reducedTransparency = false

    @State private var showUnpair = false
    /// 相册回传面板：图库顶部与「我的」共用同一份队列。
    @State private var showUpload = false
    @State private var uploadQueue = MobileUploadQueue.shared
    @State private var cache = MobileCacheStore.shared
    @State private var sources = MobileSourceStore.shared
    @State private var cloud = MobileCloudStore.shared
    @State private var path: [MeRoute] = []
    /// 足迹条目的缓存版本号：每次回到「我的」重读一次，
    /// 刚看完的片子 / 台立刻反映到条数上。
    @State private var trailRevision = 0

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    hostRow
                    navRow("key.fill", .orange, "技能码",
                           subtitle: "一次性码 · 快速接入影院 / 资源 / 电视源", value: "兑换") {
                        path.append(.skillCode)
                    }
                }

                Section {
                    watchTrailRow
                }

                Section("常用") {
                    navRow("wand.and.stars", .purple, "刮削与资料",
                           subtitle: "TMDB · 豆瓣 · 密钥存钥匙串",
                           value: MobileScrapeConfig.isTMDBConfigured ? "已配置" : "未配置") {
                        path.append(.scrape)
                    }
                    navRow("film.stack.fill", .blue, "网络影院源",
                           value: countText(sources.sources(for: .networkCinema).count)) {
                        path.append(.sourceHub(.cinema))
                    }
                    navRow("play.rectangle.on.rectangle.fill", .indigo, "资源站",
                           value: countText(sources.sources(for: .catalogResource).count)) {
                        path.append(.sourceHub(.resource))
                    }
                    navRow("tv.fill", .green, "直播源",
                           value: countText(sources.television.count)) {
                        path.append(.sourceHub(.tv))
                    }
                    navRow("externaldrive.fill", .teal, "网盘",
                           value: countText(cloud.accounts.count)) {
                        path.append(.sourceHub(.cloud))
                    }
                }

                Section {
                    navRow("play.circle.fill", .blue, "播放与投屏",
                           subtitle: "字幕、音轨、画中画、横屏与 AirPlay") {
                        path.append(.playback)
                    }
                    navRow("arrow.up.circle.fill", .green, "相册回传",
                           subtitle: uploadQueue.pendingCount > 0
                               ? "\(uploadQueue.pendingCount) 张待回传 · 仅 Wi-Fi"
                               : "自动回传 · 仅 Wi-Fi · 编辑副本") {
                        path.append(.upload)
                    }
                    navRow("paintbrush.fill", .purple, "外观与系统",
                           subtitle: "深浅模式、强调色、动效、通知") {
                        path.append(.appearance)
                    }
                    navRow("internaldrive.fill", .gray, "缓存与清理",
                           value: cache.totalBytes > 0 ? cache.totalText : nil) {
                        path.append(.cache)
                    }
                    navRow("square.grid.2x2.fill", .orange, "功能拾起",
                           subtitle: "图库 / 电视 / 影院 / 资源 / 助手 / 回传", value: "自定义") {
                        path.append(.features)
                    }
                }

                Section {
                    navRow("info.circle.fill", .gray, "关于拾光",
                           subtitle: "版本、协议、令牌与诊断") {
                        path.append(.about)
                    }
                    Button {
                        showUnpair = true
                    } label: {
                        Text("退出连接")
                            .font(.system(size: 15))
                            .foregroundStyle(theme.danger)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .listStyle(.insetGrouped)
            .listSectionSpacing(12)
            .scrollContentBackground(.hidden)
            .listRowBackground(theme.surface)
            .background(theme.bg)
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: MeRoute.self) { route in
                page(for: route)
            }
        }
        .background(theme.bg)
        .onAppear { trailRevision += 1 }
        // 切去别的页签时收掉二级页：左右滑回来看到的是「我的」本身，不是上次的详情。
        .onReceive(NotificationCenter.default.publisher(for: .lumaPhoneTabChanged)) { note in
            let from = note.userInfo?["from"] as? String
            let to = note.userInfo?["to"] as? String
            if from == PhoneTab.me.rawValue, to != PhoneTab.me.rawValue {
                path.removeAll()
            }
        }
        .task { await cache.refresh() }
        .task {
            #if DEBUG
            // 截图用：SIMCTL_CHILD_LUMA_DEV_ME_PAGE=scrape / playback / cache
            if let raw = ProcessInfo.processInfo.environment["LUMA_DEV_ME_PAGE"],
               let target = MeRoute(devValue: raw) {
                path = [target]
            }
            #endif
        }
        .confirmationDialog("退出连接？", isPresented: $showUnpair, titleVisibility: .visible) {
            Button("退出连接", role: .destructive) {
                model.unpair()
                toast.show("已退出连接 · 需要时重新配对")
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("退出后需重新配对。主机上的照片与影片不会被删除。")
        }
    }

    // MARK: - 页面路由

    @ViewBuilder
    private func page(for route: MeRoute) -> some View {
        switch route {
        case .playback: playbackPage
        case .upload: uploadPage
        case .appearance: appearancePage
        case .cache: PhoneCachePage()
        case .theme: themePage
        case .appearanceMode: appearanceModePage
        case .notifications: notificationsPage
        case .features: featuresPage
        case .host: hostPage
        case .skillCode: MobileSkillCodePage(hostModel: model)
        case .about: aboutPage
        case .scrape: MobileScrapeSettingsPage()
        case .watchTrail:
            PhoneWatchTrailView(onOpen: { source, item in
                path.append(.catalogDetail(source, item))
            }, onOpenTV: onOpenTV)
        case .catalogDetail(let source, let item):
            MobileCatalogDetailView(source: source, item: item,
                                    onOpenPerson: nil,
                                    scope: mobileScope(for: source))
        case .sourceHub(let kind):
            MobileSourceHubSheet(kind: kind, embedded: true)
                .navigationTitle(kind.title)
                .navigationBarTitleDisplayMode(.inline)
        }
    }

    // MARK: - 顶部主机

    private var hostRow: some View {
        Button {
            path.append(.host)
        } label: {
            HStack(spacing: 12) {
                MobileBrandTile(size: 46)

                VStack(alignment: .leading, spacing: 3) {
                    Text(model.host?.hostName ?? "未配对主机")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(theme.text)
                    Text(hostSubtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(theme.text3)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.text4)
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var hostSubtitle: String {
        guard model.stage == .ready else { return model.statusText }
        // 刚连上还没读到读数：先把「正在读」说清楚，别让 0 张照片看着像空库。
        guard let info = model.info else {
            return model.isLoading ? "正在读取图库…" : (model.isOnline ? "已连接" : "已配对 · 离线")
        }
        let photos = info.assetCount
        let videos = info.videoCount
        let state = model.isOnline ? "已连接" : "离线缓存"
        return "\(info.libraryName) · \(photos) 张照片 · \(videos) 部影片 · \(state)"
    }

    // MARK: - 子页

    private var bufferProfile: BufferProfile {
        BufferProfile(rawValue: bufferProfileRaw) ?? .defaultProfile
    }

    private var playbackPage: some View {
        List {
            Section("播放") {
                valueRow("4k", .blue, "默认画质", value: "4K HDR")
                valueRow("captions.bubble.fill", .indigo, "默认字幕", value: "简体中文")
                valueRow("speaker.wave.2.fill", .teal, "默认音轨", value: "原声")
                valueRow("gauge.with.dots.needle.67percent", .orange, "默认倍速", value: "1.0×")
                Button {
                    let next: BufferProfile = switch bufferProfile {
                    case .thrifty: .balanced
                    case .balanced: .smooth
                    case .smooth: .thrifty
                    }
                    bufferProfileRaw = next.rawValue
                    toast.show("缓冲：\(next.title) · \(next.detail)")
                } label: {
                    valueRow("timer", .gray, "播放缓冲",
                             subtitle: "省流 / 均衡 / 流畅 · 与 Mac 端同一档位",
                             value: bufferProfile.title)
                }
                .buttonStyle(.plain)
                toggleRow("pip.fill", .purple, "画中画", "播放中上滑回桌面自动小窗", $pip)
            }
            Section {
                valueRow("airplayvideo", .blue, "AirPlay 投屏",
                         subtitle: "播放器右上角的投屏按钮，附近电视与 Apple TV 直接选")
                navRow("tv.fill", .green, "客厅电视", subtitle: "拾光 TV · 同一局域网") {
                    toast.show("还没有发现电视设备")
                }
                navRow("av.remote.fill", .gray, "电视遥控器", subtitle: "方向键、键盘、语音、投屏") {
                    toast.show("先配对电视才能遥控")
                }
            } header: {
                Text("投屏")
            } footer: {
                Text("播放时点右上角「投屏」即可选 AirPlay 设备；点「横屏」把画面转成横屏，退出播放器自动转回。")
            }
            Section("观看") {
                toggleRow("moon.fill", .indigo, "夜览", "整页压一层暖色，晚上看片不刺眼", $nightMode)
                navRow("bed.double.fill", .gray, "睡眠定时", subtitle: "播放结束自动暂停", value: "关闭") {
                    toast.show("睡眠定时：当前关闭")
                }
            }
        }
        .settingsListStyle(theme)
        .navigationTitle("播放与投屏")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var uploadPage: some View {
        List {
            Section {
                toggleRow("arrow.up.circle.fill", .green, "自动回传", "打开 App 即续传", $autoUpload)
                toggleRow("wifi", .blue, "仅 Wi-Fi 回传", "避免消耗移动流量", $wifiOnly)
            } header: {
                Text("回传")
            } footer: {
                Text("回传只上传原图与原片，编辑副本单独存一份，不覆盖主机上的原文件。")
            }
            Section {
                navRow("photo.on.rectangle.fill", .orange, "本机照片同步",
                       subtitle: "选择 / 全选 · 原图直传主机",
                       value: "\(uploadQueue.pendingCount) 项") {
                    showUpload = true
                }
                navRow("tray.and.arrow.up.fill", .indigo, "已回传",
                       subtitle: "内容哈希对齐，重复自动跳过",
                       value: "\(uploadQueue.syncedCount) 张") {
                    showUpload = true
                }
                navRow("doc.badge.plus", .teal, "编辑副本", subtitle: "永不覆盖原图 · 回传质量：高") {
                    toast.show("编辑副本偏好已保存")
                }
            }
        }
        .settingsListStyle(theme)
        .navigationTitle("相册回传")
        .navigationBarTitleDisplayMode(.inline)
        .task { uploadQueue.scan() }
        .sheet(isPresented: $showUpload) { PhoneUploadSheet(model: model) }
    }

    private var appearancePage: some View {
        List {
            Section {
                navRow("circle.lefthalf.filled", .gray, "深浅模式", value: appearance.label) {
                    path.append(.appearanceMode)
                }
                navRow("paintpalette.fill", .purple, "影院强调色", subtitle: "深色下暖金，浅色跟随主色", value: "自动") {
                    path.append(.theme)
                }
                toggleRow("sparkles", .pink, "动态效果", "尊重系统「减少动画」", $motion)
            } header: {
                Text("外观")
            }
            Section {
                toggleRow("sparkles", .orange, "问 AI 的球",
                          "浮在页面上 · 可拖动 · 默认关闭", $assistantOrb)
                navRow("bell.badge.fill", .red, "通知", subtitle: "开播提醒、回传完成、转码完成", value: "全部开启") {
                    path.append(.notifications)
                }
                navRow("lock.iphone", .green, "锁屏控制", subtitle: "封面、进度、下一集", value: "开") {
                    toast.show("锁屏控制已开启")
                }
                navRow("widget.small", .blue, "桌面小组件", subtitle: "继续观看 · 今晚节目 · 回传进度") {
                    toast.show("还没有添加小组件")
                }
            } header: {
                Text("系统能力")
            }
        }
        .settingsListStyle(theme)
        .navigationTitle("外观与系统")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var appearanceModePage: some View {
        List {
            Section {
                ForEach(PhoneAppearance.allCases) { item in
                    Button {
                        appearance = item
                        toast.show("主题已切换 · \(item.label)")
                    } label: {
                        HStack(spacing: 11) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.label)
                                    .font(.system(size: 15))
                                    .foregroundStyle(theme.text)
                                Text(item.detail)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(theme.text4)
                            }
                            Spacer(minLength: 6)
                            if item == appearance {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(theme.accent)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } footer: {
                Text("默认浅色。切换后全应用生效；影院、电视与资源一起跟随。")
            }
        }
        .settingsListStyle(theme)
        .navigationTitle("深浅模式")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var themePage: some View {
        List {
            Section {
                valueRow("circle.fill", .orange, "暖金 #E8B467", subtitle: "深色模式的上映、评分、选中态", value: "深色")
                valueRow("circle.fill", .blue, "主色 #2F6BFF", subtitle: "浅色模式的选中与主按钮", value: "浅色")
                valueRow("circle.fill", .green, "薄荷 #7FD1B9", subtitle: "完结、成功", value: "辅助")
                toggleRow("circle.lefthalf.filled", .gray, "降低透明度", "提升可读性", $reducedTransparency)
            } footer: {
                Text("深色下用暖金，浅色下跟随主色；播放器本身固定深色。")
            }
        }
        .settingsListStyle(theme)
        .navigationTitle("影院强调色")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var notificationsPage: some View {
        List {
            Section {
                toggleRow("bell.badge", .red, "开播提醒", "节目开始前 5 分钟", $notifyPremiere)
                toggleRow("arrow.up.circle", .green, "回传 / 转码进度", "后台任务通知", $notifyTransfer)
                toggleRow("square.and.arrow.down", .blue, "分享入库", "从系统分享面板发到拾光", $notifyShare)
                toggleRow("link", .indigo, "深链", "luma://cinema · luma://tv · luma://remote", $notifyDeeplink)
            } footer: {
                Text("全部使用 iOS 原生通知；关闭后不再打扰，功能本身仍可用。")
            }
        }
        .settingsListStyle(theme)
        .navigationTitle("通知")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var featuresPage: some View {
        List {
            Section {
                toggleRow("film.fill", .blue, "影院", "网盘 / 在线影院", $featureCinema)
                toggleRow("play.rectangle.on.rectangle.fill", .indigo, "资源站", "图集 / 影视资源索引", $featureResource)
                toggleRow("tv.fill", .green, "网络电视 IPTV", "直播、回看与节目单", $featureTV)
                toggleRow("photo.stack.fill", .orange, "图库", "照片网格与查看器", $featureLibrary)
                toggleRow("sparkles", .pink, "AI 助手", "全局光球 · 搜索、整理与计划执行", $assistantOrb)
                toggleRow("arrow.up.circle.fill", .teal, "相册回传", "本机照片同步到主机", $autoUpload)
            } footer: {
                Text("只保留你真正用的模块；关闭后页签即时隐藏，数据不删除。")
            }
        }
        .settingsListStyle(theme)
        .navigationTitle("功能拾起")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var hostPage: some View {
        List {
            if let prompt = model.pairingPrompt {
                Section {
                    pairingWaitBlock(prompt)
                } header: {
                    Text("等待确认")
                }
            } else if model.stage == .pairing {
                // 请求已经发出、Mac 还没弹框：先给一句明确反馈，别让人以为点空了。
                Section {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("正在联系主机…")
                                .font(.system(size: 15))
                                .foregroundStyle(theme.text)
                            Text("请求发出去了，稍等 Mac 上出现确认框。")
                                .font(.system(size: 11.5))
                                .foregroundStyle(theme.text4)
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("连接中")
                }
            } else {
                Section {
                    if discovery.hosts.isEmpty {
                        scanningRow
                    } else {
                        ForEach(discovery.hosts) { host in
                            discoveredHostRow(host)
                        }
                    }
                } header: {
                    HStack {
                        Text("附近的主机")
                        Spacer(minLength: 8)
                        Button {
                            refreshDiscovery()
                        } label: {
                            Label("刷新", systemImage: "arrow.clockwise")
                                .font(.system(size: 12))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(theme.accent)
                    }
                } footer: {
                    Text("两端连同一个 Wi-Fi；Mac 上打开菜单栏的「拾光 · 主机模式」后，主机会出现在这里。点一下，再在 Mac 上点「允许」即可。")
                }

                if let hint = discovery.lastError {
                    Section {
                        Text("查找主机失败：\(hint)")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.text4)
                    }
                }
                if case .failed(let message) = model.stage {
                    Section {
                        Label(HostErrorMapper.text(message),
                              systemImage: "exclamationmark.triangle")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.orange)
                        if let url = probeURL {
                            Button {
                                UIApplication.shared.open(url)
                            } label: {
                                Text("用浏览器打开主机地址，确认能不能通")
                                    .font(.system(size: 13))
                                    .foregroundStyle(theme.accent)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    } footer: {
                        Text("浏览器也打不开，多半是这台 Wi-Fi 开了「客户端隔离」（公司 / 酒店网络常见）：换一个网络，或用手机热点让两端待在一起。")
                    }
                }
            }

            if let host = model.host {
                Section {
                    // 整行可点：断线后点一下就能重新读，不用先断开再配对。
                    Button {
                        reconnect()
                    } label: {
                        HStack(spacing: 11) {
                            iconTile("desktopcomputer", .teal)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(host.hostName)
                                    .font(.system(size: 15))
                                    .foregroundStyle(theme.text)
                                Text("\(host.endpoint.displayAddress) · \(host.kind)")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(theme.text4)
                            }
                            Spacer(minLength: 6)
                            if model.isLoading {
                                ProgressView().controlSize(.small)
                            } else {
                                // 真实连接状态：连不上时这里是「离线」，不再谎报「已连接」。
                                Text(model.isOnline ? "在线" : "离线")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(model.isOnline ? theme.accent : theme.text4)
                                    .padding(.horizontal, 8)
                                    .frame(height: 22)
                                    .background(model.isOnline ? theme.accentSoft : theme.surface2,
                                                in: Capsule())
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(theme.accent)
                            }
                        }
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PhonePressStyle())
                    .disabled(model.isLoading)

                    Button {
                        model.unpair()
                        toast.show("已断开 · 需要时重新配对")
                    } label: {
                        Text("断开这台主机")
                            .font(.system(size: 15))
                            .foregroundStyle(theme.danger)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } header: {
                    Text(model.isOnline ? "已连接" : "已配对 · 离线")
                } footer: {
                    Text(model.isOnline
                         ? "点主机可以重新读取；iPhone 同一时刻只连一台主机，切换后缓存按主机分区。"
                         : "这台 Mac 现在没回应，下面看的是上次同步的缓存；点主机可以再连一次。")
                }
            }

            manualSection

            // 原来在「高级 › 设备状态」里，设备列表删掉后，改名挪到主机页。
            Section {
                TextField(MobileDeviceName.current, text: $deviceName)
                    .font(.system(size: 15))
                    .submitLabel(.done)
                    .onSubmit { saveDeviceName() }
            } header: {
                Text("本机名称")
            } footer: {
                Text("主机设备表里显示这个名字。系统不再把 iPhone 的真实名称交给 App，默认只能是「iPhone」；改完重新配对一次（「主机」页断开后再连）就会同步到 Mac。")
            }
        }
        .settingsListStyle(theme)
        .navigationTitle("主机")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            discovery.start()
            #if DEBUG
            // 验收用：SIMCTL_CHILD_LUMA_DEV_AUTOPAIR=1 直接对第一台主机发起配对。
            if ProcessInfo.processInfo.environment["LUMA_DEV_AUTOPAIR"] == "1" {
                for _ in 0..<20 {
                    if let host = discovery.hosts.first {
                        startPairing(host)
                        break
                    }
                    try? await Task.sleep(for: .milliseconds(500))
                }
            }
            #endif
            // 一次扫不到就再起一次：路由器偶尔会吞掉第一轮广播。
            try? await Task.sleep(for: .seconds(4))
            if discovery.hosts.isEmpty, model.pairingPrompt == nil {
                refreshDiscovery()
                // 还是空的多半是两端不在同一个网段（广播过不去）：
                // 把手动入口直接摊开，别让人再找一次。
                if discovery.hosts.isEmpty, model.host == nil {
                    showManual = true
                }
            }
        }
        .task(id: model.pairingPrompt?.verifyCode) {
            guard model.pairingPrompt != nil else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                hostNow = Date()
            }
        }
        .onDisappear {
            discovery.stop()
            model.cancelPairing()
        }
    }

    // MARK: - 主机页区块

    private var scanningRow: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            VStack(alignment: .leading, spacing: 2) {
                Text(discovery.isSearching ? "正在扫描同一 Wi-Fi 下的 Mac…" : "还没有发现主机")
                    .font(.system(size: 15))
                    .foregroundStyle(theme.text)
                Text("确认 Mac 已打开「主机模式」；两端不在同一个网段时，扫 Mac 设置页的二维码，或在下面手动填地址。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.text4)
            }
        }
        .padding(.vertical, 4)
    }

    private func discoveredHostRow(_ host: DiscoveredHost) -> some View {
        Button {
            startPairing(host)
        } label: {
            HStack(spacing: 11) {
                iconTile("desktopcomputer", .teal)
                VStack(alignment: .leading, spacing: 2) {
                    Text(host.name)
                        .font(.system(size: 15))
                        .foregroundStyle(theme.text)
                    Text(host.address)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(theme.text4)
                }
                Spacer(minLength: 6)
                Text(model.host?.hostID == host.id ? "已配对" : "连接")
                    .font(.system(size: 13))
                    .foregroundStyle(model.host?.hostID == host.id ? theme.text4 : theme.accent)
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(PhonePressStyle())
    }

    private func pairingWaitBlock(_ prompt: MobileHostModel.PairingPrompt) -> some View {
        VStack(spacing: 10) {
            Text("在「\(prompt.hostName)」上确认")
                .font(.system(size: 14))
                .foregroundStyle(theme.text)
            Text(prompt.verifyCode)
                .font(.system(size: 34, weight: .semibold, design: .monospaced))
                .tracking(8)
                .foregroundStyle(theme.text)
            Text("核对 Mac 上显示的数字与此处一致，然后点「允许」。")
                .font(.system(size: 12))
                .foregroundStyle(theme.text4)
                .multilineTextAlignment(.center)
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("等待确认 · 还剩 \(prompt.remainingSeconds(now: hostNow)) 秒")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.text4)
                    .monospacedDigit()
            }
            Button("取消等待") { model.cancelPairing() }
                .font(.system(size: 13))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }

    private var manualSection: some View {
        Section {
            DisclosureGroup(isExpanded: $showManual) {
                TextField("192.168.1.20:53652", text: $manualAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .font(.system(size: 15, design: .monospaced))
                TextField("6 位配对码", text: $manualCode)
                    .keyboardType(.numberPad)
                    .font(.system(size: 15, design: .monospaced))
                Button {
                    Task {
                        await model.pair(address: manualAddress,
                                         code: manualCode,
                                         deviceName: MobileDeviceName.current)
                    }
                } label: {
                    Text("连接")
                        .font(.system(size: 15))
                        .foregroundStyle(theme.accent)
                }
                .disabled(manualAddress.isEmpty || manualCode.count != 6)
            } label: {
                Label("手动添加主机", systemImage: "keyboard")
                    .font(.system(size: 15))
                    .foregroundStyle(theme.text)
            }
        } footer: {
            Text("扫 Mac「设置 › 多端访问」里的二维码会直接带地址与配对码连上来；跨网段（广播过不去）时用这条路，或者在这里填地址与 6 位配对码。配对码 5 分钟内有效。")
        }
    }

    /// 排障用：拿主机地址在浏览器里试一下，区分「App 有问题」还是「网络不通」。
    /// 打开根路径的探活页，比直接打 /v1/info 更容易看出是网络问题还是接口问题。
    private var probeURL: URL? {
        let endpoint = model.host?.endpoint ?? discovery.hosts.first?.endpoint
        guard let endpoint else { return nil }
        return URL(string: "http://\(endpoint.displayAddress)/")
    }

    private func startPairing(_ host: DiscoveredHost) {
        model.startPairing(host: host, deviceName: MobileDeviceName.current)
    }

    /// 已连接主机的手动重连：点一下立刻有转圈，结果用一条 toast 说清楚。
    private func reconnect() {
        guard !model.isLoading else { return }
        Task {
            await model.refresh()
            if model.isOnline {
                toast.show("已重新读取 \(model.info?.hostName ?? "主机")")
            } else if model.isOfflineSnapshot {
                toast.show("连不上主机 · 现在看的是本机缓存")
            } else {
                toast.show("主机没回应 · 确认 Mac 开着「主机模式」")
            }
        }
    }

    private func refreshDiscovery() {
        discovery.stop()
        discovery.start()
    }

    private func saveDeviceName() {
        let trimmed = deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        deviceName = trimmed
        toast.show(trimmed.isEmpty ? "已恢复默认名称" : "已改名为 \(trimmed)")
    }

    private var aboutPage: some View {
        List {
            Section {
                valueRow("desktopcomputer", .teal, "唯一数据源", value: model.host?.hostName ?? "未配对")
                valueRow("point.3.connected.trianglepath.dotted", .blue, "协议版本", value: "v1 · Bearer")
                valueRow("lock", .green, "令牌", subtitle: "只存在系统钥匙串", value: "已保存")
                valueRow("wand.and.stars", .purple, "凭据保险库", subtitle: "与 mac / iPad 同一把钥匙", value: "统一格式")
            } header: {
                Text("拾光 iOS 0.2 · 与主机共用 /v1 协议")
            }
            Section {
                Button {
                    toast.show("已复制诊断信息")
                } label: {
                    Text("复制诊断")
                        .font(.system(size: 15))
                        .foregroundStyle(theme.accent)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                navRow("waveform.path.ecg", .gray, "诊断日志", subtitle: "连接、播放、回传最近 7 天") {
                    toast.show("已生成诊断日志")
                }
                navRow("doc.text.fill", .gray, "开源许可", subtitle: "第三方组件与字体") {
                    toast.show("许可列表随包提供")
                }
            }
        }
        .settingsListStyle(theme)
        .navigationTitle("关于拾光")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - 行样式

    private func countText(_ count: Int) -> String {
        count > 0 ? "\(count) 个" : "未接入"
    }

    /// 行首图标：不再用整块高饱和底色，改成极淡的同色底 + 同色线条，
    /// 一页看下来只有一层灰阶和一个强调色，安静但不失辨识度。
    private func iconTile(_ symbol: String, _ color: Color) -> some View {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(color.opacity(theme.isDark ? 0.20 : 0.13))
            .frame(width: 29, height: 29)
            .overlay(Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(theme.isDark ? color.opacity(0.95) : color.opacity(0.85)))
    }

    /// 「观看足迹」入口：暗房胶片 + 最近三格的封面，比普通设置行更有存在感。
    /// 续看只在这里出现，首页不再铺一条大卡。
    private var watchTrailRow: some View {
        _ = trailRevision
        let all = WatchTrailEntries.load(limit: 200)
        let previews = Array(all.prefix(3))
        let parts = WatchTrailEntry.Kind.allCases.compactMap { kind -> String? in
            let count = all.filter { $0.kind == kind }.count
            return count > 0 ? "\(kind.title) \(count)" : nil
        }
        return Button {
            path.append(.watchTrail)
        } label: {
            HStack(spacing: 11) {
                iconTile("film.stack.fill", MobileBrand.amber)
                VStack(alignment: .leading, spacing: 2) {
                    Text("观看足迹")
                        .font(.system(size: 15))
                        .foregroundStyle(theme.text)
                    Text(all.isEmpty ? "看过的片子停在这里，下次接着走"
                                     : "\(all.count) 条足迹 · \(parts.joined(separator: " · "))")
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.text4)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                }
                Spacer(minLength: 6)
                if !previews.isEmpty {
                    HStack(spacing: 6) {
                        HStack(spacing: -9) {
                            ForEach(previews) { entry in
                                WatchTrailThumb(entry: entry, width: 24, height: 34)
                                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                                            .stroke(theme.surface, lineWidth: 1.5)
                                    }
                            }
                        }
                        if all.count > previews.count {
                            Text("+\(all.count - previews.count)")
                                .font(.system(size: 9, weight: .semibold).monospacedDigit())
                                .foregroundStyle(theme.text3)
                                .frame(width: 24, height: 34)
                                .background(theme.surface2,
                                            in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .stroke(theme.line, lineWidth: 0.5)
                                }
                        }
                    }
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.text4)
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func navRow(_ symbol: String, _ color: Color, _ title: String,
                        subtitle: String? = nil, value: String? = nil,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 11) {
                iconTile(symbol, color)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15))
                        .foregroundStyle(theme.text)
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.text4)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 6)
                if let value {
                    Text(value)
                        .font(.system(size: 13))
                        .foregroundStyle(theme.text4)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.text4)
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func valueRow(_ symbol: String, _ color: Color, _ title: String,
                          subtitle: String? = nil, value: String = "") -> some View {
        HStack(spacing: 11) {
            iconTile(symbol, color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 15)).foregroundStyle(theme.text)
                if let subtitle {
                    Text(subtitle).font(.system(size: 11.5)).foregroundStyle(theme.text4)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 6)
            if !value.isEmpty {
                Text(value).font(.system(size: 13)).foregroundStyle(theme.text4)
            }
        }
        .padding(.vertical, 2)
    }

    private func toggleRow(_ symbol: String, _ color: Color, _ title: String, _ subtitle: String,
                           _ binding: Binding<Bool>) -> some View {
        HStack(spacing: 11) {
            iconTile(symbol, color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 15)).foregroundStyle(theme.text)
                Text(subtitle).font(.system(size: 11.5)).foregroundStyle(theme.text4)
            }
            Spacer(minLength: 6)
            Toggle("", isOn: Binding(get: { binding.wrappedValue }, set: { newValue in
                binding.wrappedValue = newValue
                toast.show("\(newValue ? "已开启" : "已关闭") · \(title)")
            }))
            .labelsHidden()
            .tint(theme.accent)
        }
        .padding(.vertical, 2)
    }
}

/// 我的页里可以点进去的分组（全部原生 push）。
enum MeRoute: Hashable {
    case playback, upload, appearance
    case cache, theme, appearanceMode, notifications, features
    case host, skillCode, about, scrape
    case sourceHub(MobileSourceHubKind)
    case watchTrail
    case catalogDetail(CatalogSource, CatalogItem)

    /// 调试注入用：把短名映射成路由。
    init?(devValue raw: String) {
        switch raw {
        case "playback": self = .playback
        case "upload": self = .upload
        case "appearance": self = .appearance
        case "cache": self = .cache
        case "theme": self = .theme
        case "mode": self = .appearanceMode
        case "notifications": self = .notifications
        case "features": self = .features
        case "host": self = .host
        case "skillCode": self = .skillCode
        case "about": self = .about
        case "scrape": self = .scrape
        case "trail", "watchTrail": self = .watchTrail
        case "cinema": self = .sourceHub(.cinema)
        case "resource": self = .sourceHub(.resource)
        case "tv": self = .sourceHub(.tv)
        case "cloud": self = .sourceHub(.cloud)
        default: return nil
        }
    }
}

private extension View {
    /// 我的页二级页面统一的分组列表外观。
    func settingsListStyle(_ theme: PhoneTheme) -> some View {
        listStyle(.insetGrouped)
            .listSectionSpacing(12)
            .scrollContentBackground(.hidden)
            .listRowBackground(theme.surface)
            .background(theme.bg)
    }
}
#endif