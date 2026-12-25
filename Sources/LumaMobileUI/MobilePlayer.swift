#if os(iOS)
import SwiftUI
import AVFoundation
import AVKit
import CoreImage
import Observation
import UIKit
import LumaDomain
import LumaMobileKit
import LumaSourceKit
import LumaRemoteClient
import PlaybackCore

/// 本机回环地址不能再套一层 HLS 中转（主机 /v1 或已经中转过的播放列表）。
enum MobileRelayPolicy {
    static func isLoopback(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return host == "127.0.0.1" || host == "localhost" || host == "::1" || host == "[::1]"
    }
}

/// 一条播放目标：普通 URL + 请求头。主机票据只是可选来源，本端源直连同样走这里。
struct MobilePlaybackTarget: Identifiable, Hashable {
    var title: String
    var subtitle: String?
    var url: String
    var headers: [String: String] = [:]
    /// 播放地址没有文件名时（主机 `/v1/video?id=...`）用它补容器扩展名，
    /// 否则 AVFoundation 判定不了格式会直接报「Cannot Open」。
    var containerExtension: String? = nil
    /// 弹幕取源用的主机条目 id：主机按它找同目录旁挂弹幕，或按条目名去 B 站匹配。
    var danmakuAssetID: String? = nil
    /// 源允许不受信任的证书时，资源读取器也照此放行。
    var trustSelfSigned: Bool = false
    /// 条目续看：传了源与条目 id，播放器会把进度写进本机续看记录。
    var progressSourceID: UUID?
    var progressItemID: String?
    var progressEpisode: Int = 0
    var progressCoverURL: String = ""
    /// 直播频道：播放中点「节目单」按这个频道拉 EPG，过去时段的节目还能直接回看。
    var guide: MobilePlaybackGuide?
    /// 直播换源：同名频道在各源里的线路，多于一条时控制条上出现「线路」菜单。
    var lines: [MobileTVLine] = []
    /// 直播上下文：有值时播放器顶栏显示「台号 + 台标 + 台名 + 直播/回看 + 节目」，
    /// 并提供上一台 / 下一台与频道带换台。
    var tv: MobileTVPlaybackContext?
    /// 刮削详情：有值时播放器多一个「本集详情」按钮，不打断画面就能看简介 / 演员 / 标签。
    var episodeInfo: MobileEpisodeInfo?
    /// 竖屏素材（短剧 / 竖拍）：进播放器直接竖屏，不再等画面宽高量出来再转，
    /// 避免「先横一下再竖回来」。用户在播放器里手动切方向仍然有效。
    var prefersPortrait: Bool = false

    var id: String { url + "|" + title }
}

/// 直播播放上下文：频道舱展示与换台都从这里取。
struct MobileTVPlaybackContext: Hashable {
    /// 当前台（回看时也是这一台）。
    var channel: MobileChannel
    /// 台号：频道墙里的稳定序号（从 1 起）。
    var number: Int
    var isCatchUp: Bool
    /// 回看真正在播的那一档；直播为空，由节目单实时算。
    var catchUpTitle: String?
    var catchUpWindow: String?
    /// 换台列表：当前频道墙（已按台号排序）。
    var wall: [MobileChannel]
    var playlists: [TVPlaylist]
    var epgURLString: String?
}

extension MobilePlaybackTarget {
    /// 直播：频道墙 + 各源线路一起带进播放器。
    static func tvLive(channel: MobileChannel,
                       wall: [MobileChannel],
                       playlists: [TVPlaylist],
                       epgURLString: String?) -> MobilePlaybackTarget {
        let number = channel.tv.channelNumberValue
            ?? (wall.firstIndex { $0.id == channel.id } ?? 0) + 1
        var target = MobilePlaybackTarget(title: channel.name,
                                          subtitle: channel.group,
                                          url: channel.url,
                                          headers: channel.headers,
                                          guide: MobilePlaybackGuide(channelName: channel.name,
                                                                     tv: channel.tv,
                                                                     epgURLString: epgURLString))
        target.lines = MobileIPTVClient.playbackLines(for: channel, playlists: playlists)
        // 手动换过线路就固定下来：有些清单的默认线路是错的，用户切对一次不该每回都重切。
        if let remembered = MobileTVLineMemory.url(for: channel),
           let index = target.lines.firstIndex(where: { $0.url == remembered }) {
            let line = target.lines.remove(at: index)
            target.lines.insert(line, at: 0)
            target.url = line.url
            target.headers = line.headers
        }
        target.tv = MobileTVPlaybackContext(channel: channel,
                                            number: number,
                                            isCatchUp: false,
                                            catchUpTitle: nil,
                                            catchUpWindow: nil,
                                            wall: wall,
                                            playlists: playlists,
                                            epgURLString: epgURLString)
        return target
    }

    /// 回看：节目名与时间随 target 一起带进播放器，顶栏不会再显示当前直播节目。
    static func tvCatchUp(channel: MobileChannel,
                          program: TVEPGProgram,
                          wall: [MobileChannel],
                          playlists: [TVPlaylist],
                          epgURLString: String?,
                          window: String) -> MobilePlaybackTarget? {
        guard let template = channel.tv.catchUpSource, !template.isEmpty else { return nil }
        // 回看也按每条直播线路各拼一份：主镜像挂了还能换，不必退回节目单。
        var lines: [MobileTVLine] = []
        var seen = Set<String>()
        for line in MobileIPTVClient.playbackLines(for: channel, playlists: playlists) {
            var variant = channel.tv
            variant.streamURL = line.url
            variant.headers = line.headers
            guard let built = TVCatchupTemplate.build(template: template,
                                                      program: program,
                                                      channel: variant)?.absoluteString,
                  seen.insert(built).inserted else { continue }
            lines.append(MobileTVLine(url: built,
                                      headers: line.headers,
                                      isHLS: true,
                                      sourceName: line.sourceName,
                                      quality: line.quality))
        }
        guard let primary = lines.first else { return nil }
        let number = channel.tv.channelNumberValue
            ?? (wall.firstIndex { $0.id == channel.id } ?? 0) + 1
        var target = MobilePlaybackTarget(title: channel.name,
                                          subtitle: "\(window) 回看",
                                          url: primary.url,
                                          headers: primary.headers.isEmpty ? channel.headers : primary.headers,
                                          guide: MobilePlaybackGuide(channelName: channel.name,
                                                                     tv: channel.tv,
                                                                     epgURLString: epgURLString))
        target.lines = lines
        target.tv = MobileTVPlaybackContext(channel: channel,
                                            number: number,
                                            isCatchUp: true,
                                            catchUpTitle: program.title,
                                            catchUpWindow: window,
                                            wall: wall,
                                            playlists: playlists,
                                            epgURLString: epgURLString)
        return target
    }

    /// 回看入口：源声明了 `catchup-source` 就走模板；央视 1–17 / 5+ 走官方 VOD。
    /// 官方回看要先按节目 vid 换地址，所以整条链路是 async；解析失败返回 nil 交给调用方提示。
    static func tvCatchUpResolved(channel: MobileChannel,
                                  program: TVEPGProgram,
                                  wall: [MobileChannel],
                                  playlists: [TVPlaylist],
                                  epgURLString: String?,
                                  window: String) async -> MobilePlaybackTarget? {
        if let target = tvCatchUp(channel: channel,
                                  program: program,
                                  wall: wall,
                                  playlists: playlists,
                                  epgURLString: epgURLString,
                                  window: window) {
            return target
        }
        guard let key = TVCNTVCatchUp.channelKey(name: channel.name, tvgID: channel.tv.tvgID),
              let url = await TVCNTVCatchUp.resolveURL(channelKey: key, start: program.start)
        else { return nil }
        let headers = TVCNTVCatchUp.headers()
        let number = channel.tv.channelNumberValue
            ?? (wall.firstIndex { $0.id == channel.id } ?? 0) + 1
        var target = MobilePlaybackTarget(title: channel.name,
                                          subtitle: "\(window) 回看",
                                          url: url,
                                          headers: headers,
                                          guide: MobilePlaybackGuide(channelName: channel.name,
                                                                     tv: channel.tv,
                                                                     epgURLString: epgURLString))
        target.lines = [MobileTVLine(url: url,
                                     headers: headers,
                                     isHLS: true,
                                     sourceName: "央视官方回看",
                                     quality: nil)]
        target.tv = MobileTVPlaybackContext(channel: channel,
                                            number: number,
                                            isCatchUp: true,
                                            catchUpTitle: program.title,
                                            catchUpWindow: window,
                                            wall: wall,
                                            playlists: playlists,
                                            epgURLString: epgURLString)
        return target
    }

    /// 上一台 / 下一台：首尾相接，方便从最后一台回到第一台。
    func tvTarget(offset: Int) -> MobilePlaybackTarget? {
        guard let tv, !tv.wall.isEmpty,
              let index = tv.wall.firstIndex(where: { $0.id == tv.channel.id }) else { return nil }
        let next = tv.wall[(index + offset + tv.wall.count) % tv.wall.count]
        return tvTarget(channel: next)
    }

    /// 换到指定台（频道带点选）。
    func tvTarget(channel: MobileChannel) -> MobilePlaybackTarget? {
        guard let tv else { return nil }
        return .tvLive(channel: channel,
                       wall: tv.wall,
                       playlists: tv.playlists,
                       epgURLString: tv.epgURLString)
    }
}

/// 本集详情：从详情页带进播放器的只读快照，播放中不再发请求。
struct MobileEpisodeInfo: Hashable {
    var itemTitle: String
    var episodeLabel: String
    var coverURL: String = ""
    var rating: String?
    var duration: String?
    var synopsis: String?
    var facts: [MobileEpisodeFact] = []
    var cast: [String] = []
    var tags: [String] = []
}

struct MobileEpisodeFact: Identifiable, Hashable {
    var label: String
    var value: String
    var id: String { "\(label)|\(value)" }
}

/// 直播播放时带上的频道上下文：节目单与回看都从这里来。
struct MobilePlaybackGuide: Hashable {
    var channelName: String
    var tv: TVChannel
    var epgURLString: String?
}

@MainActor
@Observable
final class MobilePlayerModel {
    let player = AVPlayer()

    init() {
        // 允许 AirPlay 把视频交给外部设备；显式写下默认值，避免系统版本差异。
        player.allowsExternalPlayback = true
        // 投屏状态一变就重建 item：AirPlay 的接收端会自己拉流，
        // 必须给它原始公网地址，本机回环中转在 Mac 上等于指向它自己。
        externalObservation = player.observe(\.isExternalPlaybackActive, options: [.new]) { [weak self] player, _ in
            let active = player.isExternalPlaybackActive
            Task { @MainActor in self?.externalPlaybackDidChange(active) }
        }
    }
    var isPlaying = false
    var isBuffering = false
    var duration: Double = 0
    var position: Double = 0
    var errorText: String?
    /// 正片播完：播放器据此弹「下一集」倒计时，自动续播由界面层驱动。
    var ended = false
    var speed: Float = 1
    var isFit = false
    /// 画面显示方式：和 Mac 共用同一套 `VideoFramingMode`，手机只开放「适应 / 填充」两档。
    var framingMode: VideoFramingMode { isFit ? .fill : .fit }
    var isReady = false
    /// 本次播放累计的卡顿次数：频道舱显示「卡 N 次」，用户反馈时一眼能看到。
    var liveStallCount = 0
    /// 「小卡不断」已经主动换过一次线路：每台只换一次，避免在几条烂线之间来回跳。
    private var slowSwitchDone = false
    /// 断网恢复监听：直播停住后网络回来自动重试当前线路。
    private var networkRecovery: NetworkRecoveryMonitor?
    /// 画面是竖的（手机竖拍 / 竖屏短剧）：进播放器就保持竖屏，不再一律转横屏。
    var isPortraitVideo = false
    /// 已经量到画面尺寸；换片时会先归零，拿到新画面再纠正方向。
    var orientationKnown = false
    var resumeHint: String?
    /// 拖动进度时的缩略图预览：画面 + 目标时间。
    var previewImage: UIImage?
    var previewTime: Double = 0

    /// 可选音轨 / 内嵌字幕，对齐 mac 的轨道切换。
    var audioOptions: [AVMediaSelectionOption] = []
    var selectedAudio: AVMediaSelectionOption?
    var legibleOptions: [AVMediaSelectionOption] = []
    var selectedLegible: AVMediaSelectionOption?

    var isPipAvailable = false
    var isPipActive = false
    var volume: Double = 1 {
        didSet { player.volume = Float(volume) }
    }
    var isMuted = false {
        didSet { player.isMuted = isMuted }
    }

    private var timeObserver: Any?
    private var statusObservation: NSKeyValueObservation?
    private var rateObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    /// 直播断流：AVPlayerItem 不会进 .failed，只会发这个通知；不接就永远停在最后一帧。
    private var failedEndObserver: NSObjectProtocol?
    /// 播放看门狗：连上但不说话的死线路不会报错，只能按数据是否在动判死。
    /// 直播与点播共用，只是阈值不同。
    private var playbackWatchdog: Task<Void, Never>?
    /// 整轮重试：全部线路试完算一轮，带退避最多再来两轮，60 秒内有效。
    private var lineRounds = 0
    private var recoverySince: Date?
    /// 同一次故障只允许一个入口推进线路（看门狗 / status / 断流通知可能同时到）。
    private var lastAdvanceAt = Date.distantPast
    /// 手动换线路：下一次 load 保留已失败线路，避免自动顺延又回到刚失败的那条。
    private var keepFailuresOnNextLoad = false
    private var currentURL: String?
    /// 当前真正在播的地址：自动换线路后 target.url 还是用户点的那条，界面读数要跟这里走。
    private(set) var activeURL: String?
    private var currentTarget: MobilePlaybackTarget?
    /// 这个频道已经试过、播不出来的线路：自动顺延时不再重复。
    private var failedLineURLs: Set<String> = []
    /// 点播类目标：同一条线路只重试一次，再失败才顺延到下一条。
    private var didSameLineRetry = false
    /// 点播类目标的自动换线节流：60 秒内最多 3 次，避免在几条坏线之间来回弹提示。
    private var autoSwitches: [Date] = []
    /// 频道健康：同一次播放只记一次失败，避免一次点击内每条备用线路都记一遍。
    private var didRecordHealthFailure = false
    /// 直链带请求头播放时，资源读取器必须活到会话结束。
    private var assetLoader: CloudAssetResourceLoader?
    /// 远端 HLS 的本机中转：绕开系统代理、补齐 UA / Referer。
    private var hlsRelay: HLSRelay?
    /// 上次看到哪儿：按播放地址记在本机，下次进来直接续播。
    private var bookmarkKey: String?
    private var lastBookmarkSaved: Double = 0
    private var lastProgressSaved: Double = 0
    private var audioGroup: AVMediaSelectionGroup?
    private var legibleGroup: AVMediaSelectionGroup?
    private var pipController: AVPictureInPictureController?
    private var pipObservers: [NSKeyValueObservation] = []
    /// 进度预览：取帧统一交给 `MobileScrubFrames`，这里只保留一次在途请求。
    private var previewTask: Task<Void, Never>?
    private var lastPreviewRequest: Double = -1
    /// HLS 带请求头失败后是否已经退回裸地址：只退一次，避免来回重试。
    private var didFallbackToPlainURL = false
    /// AirPlay 正在用外部设备播放：此时必须把原始公网地址交给接收端，
    /// 本机 `127.0.0.1` 中转在 Mac / 电视上指回它自己，画面自然出不来。
    private var isExternalPlaybackActive = false
    private var externalObservation: NSKeyValueObservation?
    /// 投屏切换时重建 item：跳过「按上次进度续播」，保持当前时间点。
    private var suppressResumeOnce = false

    private static let bookmarkStoreKey = "luma.play.bookmarks.v1"
    /// AVFoundation 未公开的请求头注入键；HLS 的分片请求只能靠它带上 UA / Referer。
    private static let headerFieldsKey = "AVURLAssetHTTPHeaderFieldsKey"

    /// 秒数 → `mm:ss` / `h:mm:ss`。
    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "00:00" }
        let total = Int(seconds)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%02d:%02d", minutes, secs)
    }

    /// 诊断日志里的地址：去掉 query / 片段，短时效票据不落盘。
    private static func redactedURL(_ raw: String) -> String {
        guard !raw.isEmpty, var components = URLComponents(string: raw) else { return raw }
        components.query = nil
        components.fragment = nil
        return components.string ?? raw
    }

    private func savedPosition(for key: String) -> Double? {
        let store = UserDefaults.standard.dictionary(forKey: Self.bookmarkStoreKey) as? [String: Double]
        return store?[key]
    }

    private func storePosition(_ seconds: Double, for key: String) {
        guard seconds > 5 else { return }
        var store = UserDefaults.standard.dictionary(forKey: Self.bookmarkStoreKey) as? [String: Double] ?? [:]
        store[key] = seconds
        if store.count > 200 { store.removeAll() }
        UserDefaults.standard.set(store, forKey: Self.bookmarkStoreKey)
    }

    func load(_ target: MobilePlaybackTarget) {
        load(target, isAutoRetry: false)
    }

    /// - isAutoRetry：自动换线路 / 去掉请求头重试：保留已失败线路记录，避免死循环。
    private func load(_ target: MobilePlaybackTarget, isAutoRetry: Bool) {
        let sameURL = currentURL == target.url
        currentURL = target.url
        activeURL = target.url
        currentTarget = target
        if !isAutoRetry {
            // 换台 / 重新点播才算新的一台：小卡换线与卡顿计数都从零开始。
            slowSwitchDone = false
            liveStallCount = 0
        }
        if !isAutoRetry {
            if keepFailuresOnNextLoad {
                keepFailuresOnNextLoad = false
            } else {
                failedLineURLs.removeAll()
                lineRounds = 0
                recoverySince = nil
            }
            lastAdvanceAt = .distantPast
            // 新的一次播放：同线重试、换线节流与健康记账都重新开始。
            didSameLineRetry = false
            autoSwitches.removeAll()
            didRecordHealthFailure = false
        }
        // 同一个地址只换上下文（例如换台后线路没变 / 直播切到同一档）：
        // 顶栏信息要跟着更新，但不必重新装片。
        guard !sameURL else { return }
        playbackWatchdog?.cancel()
        playbackWatchdog = nil
        networkRecovery?.stop()
        networkRecovery = nil
        // 起播就留一条足迹：历史里「点开过」不取决于看了多久，
        // 后面的进度再按秒数补上，看完则自动清掉。
        if let sourceID = target.progressSourceID, let itemID = target.progressItemID {
            MobileProgressStore.shared.recordVisit(sourceID: sourceID,
                                                   itemID: itemID,
                                                   episode: target.progressEpisode,
                                                   title: target.title,
                                                   coverURL: target.progressCoverURL)
        }
        didFallbackToPlainURL = false
        bookmarkKey = target.url
        resumeHint = nil
        errorText = nil
        ended = false
        isReady = false
        orientationKnown = false
        configureAudioSession()
        // 起播留痕：诊断日志按时间线还原「点了什么、落到哪条地址、是什么场景」。
        let scene = target.tv.map { $0.isCatchUp ? "回看" : "直播" } ?? "点播"
        MobilePlaybackDiag.shared.log("起播", "\(scene) · \(target.title) · \(Self.redactedURL(target.url))")
        guard let url = URL(string: target.url) else {
            errorText = "地址无效"
            return
        }
        // 直链 MP4 需要 Referer / UA 时，用共享的资源读取器转发：
        // AVFoundation 的 `AVURLAssetHTTPHeaderFieldsKey` 在 iOS 26 上会整条拒绝（Cannot Open）。
        // HLS 的分片请求仍然直连，绝大多数 CDN 不需要额外请求头。
        hlsRelay?.stop()
        hlsRelay = nil
        assetLoader?.invalidate()
        assetLoader = nil
        // 投屏中（AirPlay 到 Mac / 电视）：换成原始地址，接收端不经过本机回环。
        let item = makeItem(for: target,
                            url: url,
                            useRelay: !isExternalPlaybackActive,
                            allowLocalProxy: !isExternalPlaybackActive)
        item.audioTimePitchAlgorithm = .spectral
        // 直播：不攒 16 秒缓冲（否则画面比直播慢十几秒），拿到首段就出画；
        // 点播 / 回看保持长缓冲，和 Mac 端一致。
        let live = isLiveTarget(target)
        applyLiveTuning(to: item, live: live)
        previewTask?.cancel()
        previewImage = nil
        lastPreviewRequest = -1
        player.replaceCurrentItem(with: item)
        observe(item)
        // 立刻开始量画面宽高：等 readyToPlay 再量的话，网络片源要几百毫秒，
        // 这期间会被当成横屏先转一次，竖屏素材就会「先横一下再转回来」。
        resolveOrientation(item)
        bindTimeObserver()
        player.play()
        isPlaying = true
        // 起播前先转圈：片源首帧常常要等几秒，不给反馈就像点了没反应。
        isBuffering = true
        startWatchdog(for: item, target: target)
        startNetworkRecovery()
    }

    /// 断网恢复：直播停住后网络回来，自动重试当前线路（与电视端行为一致）。
    /// 正在播的不打断，只在「真的停住 / 报错」时重试一次。
    private func startNetworkRecovery() {
        networkRecovery?.stop()
        networkRecovery = nil
        guard let target = currentTarget, isLiveTarget(target) else { return }
        networkRecovery = NetworkRecoveryMonitor { [weak self] in
            guard let self, let target = self.currentTarget, self.isLiveTarget(target) else { return }
            let stuck = self.errorText != nil || self.isBuffering || !self.isReady
            guard stuck else { return }
            NSLog("[LumaTV] 网络恢复，重试当前直播线路 %@", target.title)
            MobilePlaybackDiag.shared.log("断网恢复", target.title)
            self.retry()
        }
    }

    /// 按场景组装 `AVPlayerItem`：
    /// - 普通播放：远端 HLS 走本机回环中转（补 UA / Referer、绕开系统代理）；
    ///   带请求头的直链走资源读取器。
    /// - AirPlay 投屏：接收端自己按地址拉流，回环地址在它那边指向它自己，
    ///   所以一律给原始公网地址（请求头无法随 AirPlay 传过去）。
    private func makeItem(for target: MobilePlaybackTarget,
                          url: URL,
                          useRelay: Bool,
                          allowLocalProxy: Bool) -> AVPlayerItem {
        let isHLS = target.url.lowercased().contains(".m3u8")
        // 远端 HLS 一律走本机中转：既补 UA / Referer，也用中转的并行预取。
        // 本机回环地址（主机 /v1 或已在别处中转过的）不能再套一层。
        let scheme = url.scheme?.lowercased() ?? ""
        let remote = (scheme == "http" || scheme == "https") && !MobileRelayPolicy.isLoopback(url)
        if useRelay, isHLS, remote {
            let relay = HLSRelay(headers: target.headers)
            if let local = try? relay.localURL(for: url) {
                hlsRelay = relay
                return AVPlayerItem(asset: AVURLAsset(url: local))
            }
            relay.stop()
        }
        if allowLocalProxy, !target.headers.isEmpty, !isHLS,
           let made = CloudAssetResourceLoader.makeAsset(upstreamURL: url,
                                                         headers: target.headers,
                                                         trustSelfSigned: target.trustSelfSigned,
                                                         pathExtension: target.containerExtension) {
            assetLoader = made.loader
            return AVPlayerItem(asset: made.asset)
        }
        if !target.headers.isEmpty, useRelay {
            // HLS 的分片都是相对地址，只能直连；把 UA / Referer 挂在资产上。
            // 短剧 CDN 很多会校验 Referer，不带就直接 403。
            return AVPlayerItem(asset: AVURLAsset(url: url,
                                                  options: [Self.headerFieldsKey: target.headers]))
        }
        return AVPlayerItem(asset: AVURLAsset(url: url))
    }

    /// AirPlay 开关切换：同一个时间点重装一条地址，避免黑屏 / 无声。
    private func externalPlaybackDidChange(_ active: Bool) {
        guard active != isExternalPlaybackActive else { return }
        isExternalPlaybackActive = active
        guard let target = currentTarget, let url = URL(string: target.url) else { return }
        // 本来就是裸地址：投屏不需要重装，避免多余的一次起播等待。
        if active, hlsRelay == nil, assetLoader == nil, target.headers.isEmpty { return }
        let seconds = player.currentTime().seconds
        let playing = player.rate > 0 || isPlaying
        hlsRelay?.stop()
        hlsRelay = nil
        assetLoader?.invalidate()
        assetLoader = nil
        suppressResumeOnce = true
        let item = makeItem(for: target, url: url, useRelay: !active, allowLocalProxy: !active)
        item.audioTimePitchAlgorithm = .spectral
        let live = isLiveTarget(target)
        applyLiveTuning(to: item, live: live)
        player.replaceCurrentItem(with: item)
        observe(item)
        resolveOrientation(item)
        isBuffering = true
        if seconds.isFinite, seconds > 0 {
            player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
            position = seconds
        }
        if playing {
            player.play()
            isPlaying = true
        }
    }

    /// 缓冲档位：与 Mac 共用 `SettingsKeys.videoBufferProfile`，没设过就用共享默认档。
    private var bufferProfile: BufferProfile {
        let raw = UserDefaults.standard.string(forKey: SettingsKeys.videoBufferProfile) ?? ""
        return BufferProfile(rawValue: raw) ?? .defaultProfile
    }

    /// 直播台（不是回看）：直播不攒长缓冲，拿到首段就出画。
    private func isLiveTarget(_ target: MobilePlaybackTarget) -> Bool {
        guard let tv = target.tv else { return false }
        return !tv.isCatchUp
    }

    /// 装载直播 / 点播的缓冲策略。
    /// 直播额外停在离实播边缘 9 秒：这些源分片 8~17 秒、单段要下 3~6 秒，
    /// 贴边只剩不到一个分片储备，一抖就欠载。与电视端 `targetOffsetMs` 同一口径。
    private func applyLiveTuning(to item: AVPlayerItem, live: Bool) {
        item.preferredForwardBufferDuration = live ? 0 : bufferProfile.forwardBufferDuration
        player.automaticallyWaitsToMinimizeStalling = !live
        guard live else { return }
        item.configuredTimeOffsetFromLive = CMTime(seconds: LivePlaybackTuning.edgeOffset,
                                                   preferredTimescale: 600)
        item.automaticallyPreservesTimeOffsetFromLive = true
    }

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback)
        try? session.setActive(true)
    }

    private func observe(_ item: AVPlayerItem) {
        // 换片会重建观察者：旧的必须先摘掉，否则断流通知会打到上一部片上。
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        if let failedEndObserver { NotificationCenter.default.removeObserver(failedEndObserver) }
        statusObservation = item.observe(\.status, options: [.new, .initial]) { [weak self] item, _ in
            Task { @MainActor in
                guard let self else { return }
                switch item.status {
                case .readyToPlay:
                    // 自动换线路后旧 item 的 ready 回调可能晚到：只认当前装片，
                    // 否则会把上一部片的出画记到新线路上。
                    guard self.player.currentItem === item else { return }
                    self.isReady = true
                    self.isBuffering = false
                    // 出画成功：诊断留痕，直播频道顺手把健康档案清零。
                    MobilePlaybackDiag.shared.log("出画", self.currentTarget?.title ?? "-")
                    self.recordTVHealthSuccess()
                    let seconds = item.duration.seconds
                    self.duration = seconds.isFinite && seconds > 0 ? seconds : 0
                    self.resolveOrientation(item)
                    self.loadMediaOptions(item)
                    // 投屏切换是同一个播放会话，不能在这里跳回上次的续播点。
                    if self.suppressResumeOnce {
                        self.suppressResumeOnce = false
                    } else if let key = self.bookmarkKey,
                       let saved = self.savedPosition(for: key),
                       saved > 20,
                       self.duration == 0 || saved < self.duration - 20 {
                        self.player.seek(to: CMTime(seconds: saved, preferredTimescale: 600))
                        self.position = saved
                        self.resumeHint = "已从 \(Self.clock(saved)) 继续"
                    }
                    self.player.play()
                case .failed:
                    // 自动换线路后旧 item 的失败回调可能晚到：只认当前装片。
                    guard self.player.currentItem === item else { return }
                    self.handleLineFailure(item.error)
                default:
                    break
                }
            }
        }
        rateObservation = player.observe(\.rate, options: [.new]) { [weak self] player, _ in
            Task { @MainActor in self?.isPlaying = player.rate > 0 }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.isPlaying = false
                self?.position = self?.duration ?? 0
                // 播完不直接退窗：界面层按队列决定是弹「下一集倒计时」还是停在结尾。
                self?.ended = true
            }
        }
        // 直播断流不会让 status 变 failed，只会发这个通知：不接就永远转圈。
        failedEndObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] note in
            Task { @MainActor in
                guard let self, self.player.currentItem === item else { return }
                let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
                self.handleLineFailure(error)
            }
        }
    }

    /// 带请求头的 HLS 偶尔会被 AVFoundation 整条拒绝（Cannot Open）：
    /// 退回不带请求头的裸地址再试一次，能放的先放出来。
    private func retryWithoutHeadersIfNeeded() -> Bool {
        guard !didFallbackToPlainURL,
              let target = currentTarget,
              !target.headers.isEmpty else { return false }
        var plain = target
        plain.headers = [:]
        // 同一个地址也要重新装片：把 currentURL 清掉，否则 load 会当成「只换上下文」直接返回。
        currentURL = nil
        load(plain, isAutoRetry: true)
        didFallbackToPlainURL = true
        return true
    }

    /// 点播类目标（影院 / 网盘 / 主机直链）：先在同一条线路上重试一次。
    /// 起播失败常常是握手 / 分片地址过期，重装一次就能救回来，不必急着换线。
    /// 直播保持原逻辑：直接顺延下一条，不在死线路上多等。
    private func retrySameLineOnce() -> Bool {
        guard let target = currentTarget, target.tv == nil, !didSameLineRetry else { return false }
        didSameLineRetry = true
        MobilePlaybackDiag.shared.log("同线重试", target.title)
        resumeHint = "正在重试当前线路"
        // 同一个地址也要重新装片：把 currentURL 清掉，否则 load 会当成「只换上下文」直接返回。
        currentURL = nil
        load(target, isAutoRetry: true)
        return true
    }

    /// 点播类目标的自动换线节流：60 秒内最多 3 次，避免在几条坏线之间来回弹提示。
    /// 直播不设这道闸——它本来就靠一轮轮试线路找回可用源，另有轮次与 60 秒总时限兜底。
    private func canAutoSwitch(_ now: Date) -> Bool {
        autoSwitches.removeAll { now.timeIntervalSince($0) > 60 }
        return autoSwitches.count < 3
    }

    /// 出画成功：电视直播的频道健康档案清零；点播目标不涉及。
    private func recordTVHealthSuccess() {
        guard let channel = currentTarget?.tv?.channel.tv else { return }
        MobileTVChannelHealth.shared.recordSuccess(channel: channel)
    }

    /// 播放失败且准备换线：记一次失败。同一次播放只记一次，
    /// 否则一个频道挂 4 条线路会被一次性记 4 次失败，直接被当成死台。
    private func recordTVHealthFailureIfNeeded() {
        guard !didRecordHealthFailure, let channel = currentTarget?.tv?.channel.tv else { return }
        didRecordHealthFailure = true
        MobileTVChannelHealth.shared.recordFailure(channel: channel)
        MobilePlaybackDiag.shared.log("健康失败", channel.name)
    }

    /// 一条线路播不了：自动顺延到下一条线路；全部试完再带退避重来，
    /// 最多 3 轮 / 60 秒，避免在死源上无限重连。
    @discardableResult
    private func advanceToNextLine(reason: String = "线路不通") -> Bool {
        guard let target = currentTarget, !target.lines.isEmpty else { return false }
        let now = Date()
        guard now.timeIntervalSince(lastAdvanceAt) > 0.6 else { return false }
        // 点播类目标 60 秒内最多自动换 3 次；超了就停在错误卡片，别一直弹「已切到 X」。
        guard target.tv != nil || canAutoSwitch(now) else {
            MobilePlaybackDiag.shared.log("换线达上限", "\(target.title) · 60 秒内已切 3 次")
            return false
        }
        lastAdvanceAt = now
        if recoverySince == nil { recoverySince = now }
        failedLineURLs.insert(target.url)
        let failedSources = Set(target.lines
            .filter { failedLineURLs.contains($0.url) }
            .map(\.sourceName))
        let untried = target.lines.filter { !failedLineURLs.contains($0.url) }
        // 先换到「还没失败的源」：同一源的镜像往往一起失效，逐个试只是多等几秒。
        if let next = untried.first(where: { !failedSources.contains($0.sourceName) })
            ?? untried.first {
            if target.tv == nil { autoSwitches.append(now) }
            recordTVHealthFailureIfNeeded()
            var retry = target
            retry.url = next.url
            retry.headers = next.headers
            didFallbackToPlainURL = false
            // 新线路当作新的一次起播：同线重试的额度也要恢复。
            didSameLineRetry = false
            load(retry, isAutoRetry: true)
            resumeHint = "线路异常 · 已切到 \(next.sourceName)"
            MobilePlaybackDiag.shared.log("换线",
                                          "\(target.title) · \(reason) · \(next.sourceName) · \(Self.redactedURL(next.url))")
            return true
        }
        // 一轮试完：直播隔 1.2 秒再来一轮等源站恢复；点播已经做过同线重试，直接进错误态。
        guard target.tv != nil else { return false }
        let elapsed = now.timeIntervalSince(recoverySince ?? now)
        guard lineRounds < 2, elapsed < 60 else { return false }
        lineRounds += 1
        failedLineURLs.removeAll()
        let round = lineRounds + 1
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard let self, let target = self.currentTarget else { return }
            // 期间自己恢复了就不打断。
            guard self.errorText != nil || !self.isReady else { return }
            let first = target.lines.first
            var retry = target
            retry.url = first?.url ?? target.url
            retry.headers = first?.headers ?? target.headers
            self.didFallbackToPlainURL = false
            self.didSameLineRetry = false
            self.resumeHint = "正在重试第 \(round) 轮"
            MobilePlaybackDiag.shared.log("整轮重试", "\(target.title) · 第 \(round) 轮")
            self.load(retry, isAutoRetry: true)
        }
        return true
    }

    /// status.failed / 断流通知 / 看门狗共用：点播先同线重试，再试裸地址，再换线，最后才亮错误卡片。
    private func handleLineFailure(_ error: Error?, reason: String? = nil) {
        let text = reason ?? failureReason(error)
        let title = currentTarget?.title ?? "-"
        MobilePlaybackDiag.shared.log("播放失败",
                                      "\(title) · \(text) · \(Self.redactedURL(activeURL ?? currentURL ?? ""))")
        if retrySameLineOnce() { return }
        if retryWithoutHeadersIfNeeded() { return }
        if advanceToNextLine(reason: text) { return }
        recordTVHealthFailureIfNeeded()
        isBuffering = false
        errorText = text
        isPlaying = false
        MobilePlaybackDiag.shared.log("进入错误态", "\(title) · \(text)")
    }

    /// 错误码 → 用户能看懂的一行原因。
    private func failureReason(_ error: Error?) -> String {
        guard let error = error as NSError? else { return "无响应" }
        if let status = Self.httpStatus(in: error) { return "返回 \(status)" }
        switch error.code {
        case -1001: return "超时"
        case -1004, -1005, -1009: return "无法连接"
        case -11800, -11828, -12927: return "编码不兼容"
        default: return error.domain == NSURLErrorDomain ? "网络错误" : "无响应"
        }
    }

    private static func httpStatus(in error: NSError) -> Int? {
        let text = error.localizedDescription
        guard let range = text.range(of: #"HTTP \d{3}"#, options: .regularExpression) else { return nil }
        return Int(text[range].drop { !$0.isNumber })
    }

    /// 播放看门狗：所有目标都跑，阈值按「是不是直播」区分。
    /// - 直播 / 回看（`target.tv != nil`）：3.5 秒无数据 / 24 秒未出画 / 直播出画后 8 秒不前进，
    ///   与原先完全一致，不降低直播体验。
    /// - 点播 / 影院 / 网盘 / 主机直链：起播 10 秒未出画、播放中 12 秒位置不前进、
    ///   缓冲 20 秒没有新数据，都交给同线重试 / 顺延下一条。
    /// 与 Mac 的 `runLiveWatchdog` 同一套账本（直播部分）：单次卡顿 ≥2 秒记一次，
    /// 120 秒内卡满 3 次换线；落后实播边缘 >20 秒追帧；每 30 秒留一行诊断。
    private func startWatchdog(for item: AVPlayerItem, target: MobilePlaybackTarget) {
        let isLive = target.tv != nil
        // 直播靠换线路兜底，没有可选线路就不必空转；点播即使只有一条地址也要盯着。
        if isLive, target.lines.isEmpty { return }
        let isCatchup = target.tv?.isCatchUp ?? false
        playbackWatchdog = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: 300_000_000)
            let started = Date()
            var lastDataAt = started
            // 位置真正往前走的时间：点播据此判断「画面是不是卡死了」。
            var lastProgressAt = started
            var lastTime = item.currentTime().seconds
            if !lastTime.isFinite { lastTime = 0 }
            var lastBuffered = Self.bufferedEnd(item)
            var sawData = false
            var stallBeganAt: Date?
            var stallStarts: [Date] = []
            var lastCatchUpAt = Date.distantPast
            var heartbeatAt = started
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled, self.player.currentItem === item else { return }
                guard self.errorText == nil else { return }
                // 用户暂停：位置本来就不动，重置计时。
                guard self.isPlaying || self.isBuffering else {
                    lastDataAt = Date()
                    lastProgressAt = Date()
                    lastTime = item.currentTime().seconds
                    lastBuffered = Self.bufferedEnd(item)
                    stallBeganAt = nil
                    continue
                }
                let now = Date()
                let time = item.currentTime().seconds
                let buffered = Self.bufferedEnd(item)
                var moving = false
                if time.isFinite, time > lastTime + 0.01 {
                    lastTime = time
                    lastProgressAt = now
                    moving = true
                }
                if buffered > lastBuffered + 0.01 {
                    lastBuffered = buffered
                    moving = true
                }
                if moving {
                    lastDataAt = now
                    sawData = true
                    // 数据重新动起来 = 一次卡顿结束；够长才记账。
                    if let began = stallBeganAt {
                        let cost = now.timeIntervalSince(began)
                        if cost >= LivePlaybackTuning.slowStallSeconds {
                            self.liveStallCount += 1
                            stallStarts.append(now)
                            stallStarts.removeAll {
                                now.timeIntervalSince($0) > LivePlaybackTuning.slowStallWindow
                            }
                            if !isCatchup, !self.slowSwitchDone,
                               stallStarts.count >= LivePlaybackTuning.slowStallLimit {
                                self.slowSwitchDone = true
                                NSLog("[LumaTV] %@ 两分钟内卡 %d 次，换下一条线路",
                                      target.title, stallStarts.count)
                                self.handleLineFailure(nil, reason: "连续卡顿")
                                return
                            }
                        }
                        stallBeganAt = nil
                    }
                } else if stallBeganAt == nil {
                    stallBeganAt = now
                }
                if self.isReady {
                    if isLive {
                        if !isCatchup, now.timeIntervalSince(lastDataAt) >= 8 {
                            self.handleLineFailure(nil, reason: "画面卡住")
                            return
                        }
                        // 追帧：落后实播边缘太多就跳到边缘前一段（AVPlayer 不会自己追）。
                        if !isCatchup,
                           now.timeIntervalSince(lastCatchUpAt) >= LivePlaybackTuning.catchUpCooldown {
                            let edge = Self.seekableEnd(item)
                            let behind = edge - time
                            if edge > 0, time.isFinite, behind > LivePlaybackTuning.behindLiveLimit {
                                lastCatchUpAt = now
                                NSLog("[LumaTV] %@ 落后实播 %.0fs，追到边缘前 %.0fs",
                                      target.title, behind, LivePlaybackTuning.edgeOffset)
                                await self.player.seek(to: CMTime(seconds: max(0, edge - LivePlaybackTuning.edgeOffset),
                                                                preferredTimescale: 600),
                                                     toleranceBefore: .zero, toleranceAfter: .zero)
                            }
                        }
                    } else {
                        // 点播：位置 12 秒不前进 = 欠载卡死；20 秒连缓冲都没长 = 这条线路已经断了。
                        if now.timeIntervalSince(lastProgressAt) >= 12 {
                            self.handleLineFailure(nil, reason: "播放卡住")
                            return
                        }
                        if now.timeIntervalSince(lastDataAt) >= 20 {
                            self.handleLineFailure(nil, reason: "缓冲超时")
                            return
                        }
                    }
                } else if isLive {
                    if !sawData, now.timeIntervalSince(started) >= (isCatchup ? 8 : 3.5) {
                        self.handleLineFailure(nil, reason: "无响应")
                        return
                    }
                    if now.timeIntervalSince(started) >= 24 {
                        self.handleLineFailure(nil, reason: "起播超时")
                        return
                    }
                } else if now.timeIntervalSince(started) >= 10 {
                    // 点播：10 秒还没出画，先同线重试，再不济换下一条。
                    self.handleLineFailure(nil, reason: "起播超时")
                    return
                }
                if now.timeIntervalSince(heartbeatAt) >= 30 {
                    heartbeatAt = now
                    NSLog("[LumaTV] %@ 运行 %.0fs · 卡顿 %d 次 · %@",
                          target.title, now.timeIntervalSince(started),
                          self.liveStallCount, self.activeURL ?? target.url)
                }
            }
        }
    }

    private static func bufferedEnd(_ item: AVPlayerItem) -> Double {
        guard let range = item.loadedTimeRanges.last?.timeRangeValue else { return 0 }
        let end = range.end.seconds
        return end.isFinite ? end : 0
    }

    /// 可 seek 区间末尾 = 实播边缘：直播追帧据此判断落后了多少。
    private static func seekableEnd(_ item: AVPlayerItem) -> Double {
        let ends = item.seekableTimeRanges.compactMap { value -> Double? in
            let range = value.timeRangeValue
            let end = CMTimeGetSeconds(CMTimeAdd(range.start, range.duration))
            return end.isFinite ? end : nil
        }
        return ends.max() ?? 0
    }

    /// 按视频真实宽高判断横竖：竖屏素材（短剧 / 竖拍）就留在竖屏，横屏影视才转过去。
    /// `presentationSize` 在 readyToPlay 时通常已有；个别容器要等轨道信息，再补一次。
    private func resolveOrientation(_ item: AVPlayerItem) {
        let size = item.presentationSize
        if size.width > 0, size.height > 0 {
            isPortraitVideo = size.height > size.width
            orientationKnown = true
            return
        }
        Task { @MainActor [weak self] in
            guard let self, self.player.currentItem === item else { return }
            guard let track = try? await item.asset.loadTracks(withMediaType: .video).first,
                  let natural = try? await track.load(.naturalSize),
                  let transform = try? await track.load(.preferredTransform) else { return }
            guard self.player.currentItem === item else { return }
            let applied = natural.applying(transform)
            self.isPortraitVideo = abs(applied.height) > abs(applied.width)
            self.orientationKnown = true
        }
    }

    private func loadMediaOptions(_ item: AVPlayerItem) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let group = try? await item.asset.loadMediaSelectionGroup(for: .audible),
               self.player.currentItem === item {
                self.audioGroup = group
                self.audioOptions = group.options
                self.selectedAudio = item.currentMediaSelection.selectedMediaOption(in: group)
            }
            if let group = try? await item.asset.loadMediaSelectionGroup(for: .legible),
               self.player.currentItem === item {
                self.legibleGroup = group
                self.legibleOptions = group.options
                self.selectedLegible = item.currentMediaSelection.selectedMediaOption(in: group)
            }
        }
    }

    private func bindTimeObserver() {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        let interval = CMTime(seconds: 0.4, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor in
                guard let self else { return }
                let seconds = time.seconds
                if seconds.isFinite {
                    self.position = seconds
                    if let key = self.bookmarkKey, abs(seconds - self.lastBookmarkSaved) >= 5 {
                        self.lastBookmarkSaved = seconds
                        self.storePosition(seconds, for: key)
                    }
                    if abs(seconds - self.lastProgressSaved) >= 15 {
                        self.lastProgressSaved = seconds
                        self.saveProgress(seconds)
                    }
                }
                self.isBuffering = self.isPlaying && self.player.currentItem?.isPlaybackLikelyToKeepUp == false
                if self.duration <= 0, let total = self.player.currentItem?.duration.seconds, total.isFinite, total > 0 {
                    self.duration = total
                }
            }
        }
    }

    func togglePlay() {
        if isPlaying {
            player.pause()
        } else {
            if duration > 0, position >= duration - 0.4 {
                player.seek(to: .zero)
            }
            player.play()
        }
    }

    func seek(to seconds: Double) {
        // 统一走共享时间轴：NaN / 无穷大与越界都在这里被夹住。
        let target = PlaybackTimeline().clamp(seconds, duration: duration)
        // 播放中放宽到 0.1 秒容差：精确落帧在 HLS 上要等关键帧解码，拖动明显变慢；
        // 暂停时才保持精确，保证截图 / 字幕对齐。
        let tolerance: CMTime = player.rate > 0
            ? CMTime(seconds: 0.1, preferredTimescale: 600)
            : .zero
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: tolerance, toleranceAfter: tolerance)
        position = target
        // 从结尾往回拖 = 重新看这一段：播完状态与倒计时一并取消。
        if ended, target < max(0, duration - 1) { ended = false }
    }

    func skip(_ delta: Double) {
        seek(to: position + delta)
    }

    /// 拖动进度时取一帧预览：mac 上拖动时间轴也是这张缩略图。
    /// 本地文件与直链 MP4 走 `AVAssetImageGenerator`；HLS 这类流式片源改用影子播放器读帧，
    /// 否则分片常伪装成 .jpeg，取帧要么报错要么一直不回调。
    func requestPreview(at seconds: Double) {
        guard let item = player.currentItem, duration > 0 else { return }
        previewTime = max(0, min(seconds, duration))
        guard abs(previewTime - lastPreviewRequest) >= 0.5 else { return }
        lastPreviewRequest = previewTime
        previewTask?.cancel()
        let asset = item.asset
        let target = currentTarget
        // 取帧用原始地址：本机中转的 127.0.0.1 地址给第二个播放器 / 取帧器时拉不动，
        // 请求发出去了内容也到不了（模拟器上必现）。带请求头的片源把头发在资产上。
        let upstream = target.flatMap { URL(string: $0.url) } ?? (asset as? AVURLAsset)?.url
        let source = MobileScrubSource(
            url: upstream,
            headers: target?.headers ?? [:]
        )
        let desired = previewTime
        let total = duration
        previewTask = Task { @MainActor [weak self] in
            let image = await MobileScrubFrames.shared.image(for: source,
                                                             asset: asset,
                                                             seconds: desired,
                                                             duration: total)
            guard !Task.isCancelled, let image else { return }
            self?.previewImage = image
        }
    }

    func setSpeed(_ value: Float) {
        speed = value
        player.defaultRate = value
        if isPlaying { player.rate = value }
    }

    func setVolume(_ value: Double) {
        volume = min(max(value, 0), 1)
        if volume > 0 { isMuted = false }
    }

    func toggleMute() {
        isMuted.toggle()
    }

    // MARK: - 轨道

    func selectAudio(_ option: AVMediaSelectionOption?) {
        guard let group = audioGroup, let item = player.currentItem else { return }
        item.select(option, in: group)
        selectedAudio = option
    }

    func selectLegible(_ option: AVMediaSelectionOption?) {
        guard let group = legibleGroup, let item = player.currentItem else { return }
        item.select(option, in: group)
        selectedLegible = option
    }

    // MARK: - 画中画

    func attachPip(layer: AVPlayerLayer) {
        guard AVPictureInPictureController.isPictureInPictureSupported(),
              let controller = AVPictureInPictureController(playerLayer: layer) else { return }
        pipController = controller
        pipObservers = [
            controller.observe(\.isPictureInPicturePossible, options: [.new, .initial]) { [weak self] controller, _ in
                Task { @MainActor in self?.isPipAvailable = controller.isPictureInPicturePossible }
            },
            controller.observe(\.isPictureInPictureActive, options: [.new, .initial]) { [weak self] controller, _ in
                Task { @MainActor in self?.isPipActive = controller.isPictureInPictureActive }
            }
        ]
    }

    func togglePip() {
        guard let pipController else { return }
        if pipController.isPictureInPictureActive {
            pipController.stopPictureInPicture()
        } else if pipController.isPictureInPicturePossible {
            pipController.startPictureInPicture()
        }
    }

    /// 手动换线：下一次 load 不清空已失败线路，自动顺延不会又回到刚失败的那条。
    func preserveFailedLinesOnNextLoad() {
        keepFailuresOnNextLoad = true
    }

    func retry() {
        guard currentURL != nil else { return }
        keepFailuresOnNextLoad = false
        let target = currentTarget ?? MobilePlaybackTarget(title: "", subtitle: nil, url: currentURL ?? "")
        currentURL = nil
        load(target)
    }

    /// 写条目续看记录：第几集、第几秒，详情页据此显示「继续看」。
    private func saveProgress(_ seconds: Double) {
        guard let target = currentTarget,
              let sourceID = target.progressSourceID,
              let itemID = target.progressItemID else { return }
        MobileProgressStore.shared.save(sourceID: sourceID,
                                        itemID: itemID,
                                        episode: target.progressEpisode,
                                        seconds: seconds,
                                        duration: duration,
                                        title: target.title,
                                        coverURL: target.progressCoverURL)
    }

    func teardown() {
        saveProgress(position)
        if let key = bookmarkKey {
            if duration > 0, position >= duration - 5 {
                // 看完了：清掉续播点，下次从头开始。
                var store = UserDefaults.standard.dictionary(forKey: Self.bookmarkStoreKey) as? [String: Double] ?? [:]
                store.removeValue(forKey: key)
                UserDefaults.standard.set(store, forKey: Self.bookmarkStoreKey)
            } else {
                storePosition(position, for: key)
            }
        }
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        statusObservation = nil
        rateObservation = nil
        pipObservers.removeAll()
        pipController = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        if let failedEndObserver { NotificationCenter.default.removeObserver(failedEndObserver) }
        failedEndObserver = nil
        playbackWatchdog?.cancel()
        playbackWatchdog = nil
        networkRecovery?.stop()
        networkRecovery = nil
        externalObservation = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        assetLoader?.invalidate()
        assetLoader = nil
        hlsRelay?.stop()
        hlsRelay = nil
        previewTask?.cancel()
        MobileScrubFrames.shared.stopShadow()
    }
}

/// 全局播放器：挂在根视图最上层，任何页面点播放都交给它。
/// 不弹新的全屏 VC —— 系统对 fullScreenCover 的方向支持只有竖屏，横屏就转不过去；
/// 直接铺在根视图上，横屏、AirPlay、画中画都能正常工作。
@MainActor
@Observable
final class MobilePlaybackCenter {
    var target: MobilePlaybackTarget?
    /// 剧集队列：播放器据此提供选集、上一集 / 下一集。
    private(set) var queue: MobilePlaybackQueue?

    func play(_ target: MobilePlaybackTarget, queue: MobilePlaybackQueue? = nil) {
        self.target = target
        self.queue = queue
    }

    func advance(_ delta: Int) async {
        guard let queue, let next = await queue.advance(delta) else { return }
        target = next
    }

    /// 选集面板里直接跳到某一集。
    func select(_ index: Int) async {
        guard let queue, let next = await queue.select(index) else { return }
        target = next
    }

    func close() {
        target = nil
        queue = nil
    }
}

/// 播放器独立窗口：层级高于普通页面、sheet 与 fullScreenCover。
///
/// 之前播放器铺在根视图 ZStack 上，从搜索弹层等模态里点播放时会被压在下面：
/// 声音已经出来，画面却还停在详情页，退到桌面只剩画中画窗口。
/// 这里改成单独一层 UIWindow，从任何入口点播放都保证看到同一个全屏播放器。
@MainActor
final class PlayerWindowPresenter {
    static let shared = PlayerWindowPresenter()

    private var window: UIWindow?

    func show(center: MobilePlaybackCenter, client: HostClient?) {
        guard window == nil else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else {
            return
        }
        let host = PlayerHostingController(rootView: PlayerWindowRoot(center: center, client: client))
        host.view.backgroundColor = .black
        let win = UIWindow(windowScene: scene)
        win.rootViewController = host
        win.windowLevel = .alert + 1
        win.backgroundColor = .black
        win.isHidden = false
        window = win
    }

    func hide() {
        guard let window else { return }
        window.isHidden = true
        window.rootViewController = nil
        self.window = nil
    }
}

/// 播放窗口里的根视图：内容完全由 `MobilePlaybackCenter` 驱动，
/// 目标清空（用户关闭 / 换片失败退出）时把窗口一起收掉。
private struct PlayerWindowRoot: View {
    let center: MobilePlaybackCenter
    let client: HostClient?

    var body: some View {
        Group {
            if let target = center.target {
                MobilePlayerView(target: target,
                                 queue: center.queue,
                                 onClose: { center.close() },
                                 onNext: center.queue?.canNext == true
                                     ? { Task { await center.advance(1) } } : nil,
                                 onPrevious: center.queue?.canPrevious == true
                                     ? { Task { await center.advance(-1) } } : nil,
                                 onSelectEpisode: { index in await center.select(index) },
                                 onPlayTarget: { next in center.play(next) },
                                 client: client)
                    .ignoresSafeArea()
            } else {
                Color.clear
            }
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onChange(of: center.target == nil) { _, empty in
            guard empty else { return }
            // 不在自己的更新周期里拆窗口，下一帧再收。
            Task { @MainActor in
                // 手机上回到页面时先摆正竖屏：横屏看完退出，不会先闪一帧横屏详情页。
                if UIDevice.current.userInterfaceIdiom == .phone {
                    PlayerOrientation.apply(.portrait)
                }
                PlayerWindowPresenter.shared.hide()
            }
        }
    }
}

/// 窗口的根控制器：播放器要能横屏、隐藏状态栏与 Home 指示条。
private final class PlayerHostingController<Content: View>: UIHostingController<Content> {
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .allButUpsideDown }
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
}

/// 剧集游标：记住当前第几集，按需解析某一集的真实播放地址。
/// 标题一并带上，播放器里的选集面板不用再回详情页取数据。
@MainActor
@Observable
final class MobilePlaybackQueue {
    private let count: Int
    let titles: [String]
    private let resolve: (Int) async -> MobilePlaybackTarget?
    private(set) var index: Int
    /// 正在解析某一集地址（选集面板上显示转圈）。
    private(set) var loadingIndex: Int?

    init(index: Int,
         count: Int,
         titles: [String] = [],
         resolve: @escaping (Int) async -> MobilePlaybackTarget?) {
        self.index = index
        self.count = count
        self.titles = titles
        self.resolve = resolve
    }

    var canNext: Bool { index + 1 < count }
    var canPrevious: Bool { index > 0 }
    var total: Int { count }
    var current: Int { index }

    func title(at index: Int) -> String {
        guard index >= 0, index < titles.count else { return "第 \(index + 1) 集" }
        return titles[index]
    }

    func advance(_ delta: Int) async -> MobilePlaybackTarget? {
        await select(index + delta)
    }

    func select(_ targetIndex: Int) async -> MobilePlaybackTarget? {
        guard targetIndex >= 0, targetIndex < count, targetIndex != index else { return nil }
        guard loadingIndex == nil else { return nil }
        loadingIndex = targetIndex
        defer { loadingIndex = nil }
        guard let target = await resolve(targetIndex) else { return nil }
        index = targetIndex
        return target
    }
}

/// 全屏播放器：点按显隐控制条，双击播放/暂停，左右半边上下滑调亮度与音量，
/// 横向滑动拖进度，底部可切倍速 / 音轨 / 字幕 / 画面比例，支持画中画与续播。
struct MobilePlayerView: View {
    let target: MobilePlaybackTarget
    var queue: MobilePlaybackQueue?
    var onClose: (() -> Void)?
    var onNext: (() -> Void)?
    var onPrevious: (() -> Void)?
    var onSelectEpisode: ((Int) async -> Void)?
    var onPlayTarget: ((MobilePlaybackTarget) -> Void)?
    /// 弹幕要经主机取（旁挂文件 / B 站），没连主机时只是没有弹幕，不影响播放。
    var client: HostClient?
    @State private var model = MobilePlayerModel()
    @State private var showChrome = true
    @State private var hideTask: Task<Void, Never>?
    @State private var dragging = false
    @State private var dragValue: Double = 0
    /// 进度条这一条只认横向拖动：手指上下滑（亮度 / 音量）时不改进度。
    @State private var timelineDragging = false
    @State private var mode: GestureMode?
    /// 长按倍速：按住 0.4 秒后临时 2×，松手恢复原来的速度。
    @State private var boosting = false
    @State private var boostRestore: Float = 1
    @State private var pressBoostTask: Task<Void, Never>?
    @State private var hud: HUD?
    @State private var hudTask: Task<Void, Never>?
    @State private var brightness: Double = Double(UIScreen.main.brightness)
    /// 默认按竖屏排版：竖屏素材（短剧 / 竖拍）进来就直接是竖屏，
/// 横屏素材量出宽高后再转过去，不会先横一下再竖回来。
    @State private var landscape = false
    /// 用户手动切过方向后，就不再按视频比例自动纠正。
    @State private var orientationLocked = false
    /// 投屏面板正在展示：控制条先不自动隐藏，面板关掉后再重新计时。
    @State private var pickingRoute = false
    @State private var showEpisodes = false
    @State private var showGuide = false
    /// 换台面板：频道带（上一台 / 下一台 + 横向频道列表）。
    @State private var showChannels = false
    /// 本集详情：有刮削数据时才出现入口。
    @State private var showInfo = false
    @State private var infoExpanded = false
    /// 锁定：屏蔽手势与控制条，只留一颗解锁按钮。
    @State private var locked = false
    /// 锁定提示只在刚锁定时露几秒，之后点屏幕才再出来。
    @State private var showLockBadge = false
    @State private var lockBadgeTask: Task<Void, Never>?
    /// 竖屏时音量滑杆藏在图标后面，点开才出现。
    @State private var showVolumeSlider = false
    @State private var guideData: TVEPGData?
    @State private var guideLoading = false
    /// 央视官方回看的查询计数：查完一次自增，节目行里的「回看」角标重算一次。
    @State private var cntvTick = 0
    /// 节目单里未来时段的「预约」：本地通知，不用主机在线。
    @State private var reminders = MobileTVReminders.shared
    /// 预约结果提示：播放器没有 toast，就地露两秒。
    @State private var guideNotice: String?
    /// 自动下一集倒计时：正片播完且队列还有下一集时从 8 开始倒数。
    @State private var nextCountdown: Int?
    @State private var nextTask: Task<Void, Never>?
    @AppStorage(SettingsKeys.mobilePiP) private var pipEnabled = true

    /// 弹幕：轨道、字号、透明度、占屏比例、速度都记在本机。
    @State private var danmaku = MobileDanmakuStore()
    @State private var showDanmaku = false
    @AppStorage(SettingsKeys.mobileDanmakuEnabled) private var danmakuEnabled = false
    @AppStorage(SettingsKeys.mobileDanmakuSize) private var danmakuSize = 25.0
    @AppStorage(SettingsKeys.mobileDanmakuOpacity) private var danmakuOpacity = 0.9
    @AppStorage(SettingsKeys.mobileDanmakuArea) private var danmakuArea = 0.66
    @AppStorage(SettingsKeys.mobileDanmakuSpeed) private var danmakuSpeed = 1.0

    private let ink = Color(red: 0.039, green: 0.043, blue: 0.051)

    private enum GestureMode { case seek, brightness, volume }

    private struct HUD: Equatable {
        var symbol: String
        var text: String
        var progress: Double
    }

    var body: some View {
        ZStack {
            ink.ignoresSafeArea()
            PlayerLayerView(player: model.player, mode: model.framingMode) { layer in
                if pipEnabled { model.attachPip(layer: layer) }
            }
            .ignoresSafeArea()

            // 弹幕压在画面上、控制条下面；不拦手势，点一下就照常显隐控制条。
            if danmakuEnabled, !danmaku.isEmpty {
                DanmakuOverlay(player: model.player,
                               timeline: danmaku.timeline,
                               revision: danmaku.loadedKey,
                               fontSize: danmakuSize,
                               opacity: danmakuOpacity,
                               area: danmakuArea,
                               speed: danmakuSpeed)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }

            GeometryReader { proxy in
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(dragGesture(size: proxy.size))
                    // 双击左 / 中 / 右三分：后退 10 秒 / 播放暂停 / 前进 10 秒，和手机上的习惯一致。
                    .onTapGesture(count: 2, coordinateSpace: .local) { location in
                        handleDoubleTap(at: location, size: proxy.size)
                    }
                    .onTapGesture { toggleChrome() }
                    // 长按 2 倍速：松手回到原来的速度。
                    .onLongPressGesture(minimumDuration: 0.4,
                                        maximumDistance: 14,
                                        pressing: { pressing in handlePress(pressing) },
                                        perform: {})
            }
            // 锁定后整块交互层失效：只剩右上角的解锁按钮能点。
            .allowsHitTesting(!locked)

            // 左边缘右滑返回：全屏播放器最常见的退出方式。
            if !locked {
                HStack(spacing: 0) {
                    Color.clear
                        .frame(width: 24)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 12)
                                .onEnded { value in
                                    guard value.translation.width > 70,
                                          abs(value.translation.height) < 90 else { return }
                                    close()
                                }
                        )
                    Spacer(minLength: 0)
                }
                .ignoresSafeArea()
            }

            if locked {
                // 锁定时点一下画面：把锁提示叫回来（跟控制条同一套「点一下就出来」的逻辑）。
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { revealLockBadge() }
            }

            if model.isBuffering || (!model.isReady && model.errorText == nil) {
                VStack(spacing: 9) {
                    ProgressView().tint(.white).scaleEffect(1.2)
                    Text("正在缓冲…")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.72))
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 14))
            }

            if let hud {
                hudView(hud, image: mode == .seek ? model.previewImage : nil)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }

            if let resume = model.resumeHint {
                resumePill(resume)
                    .allowsHitTesting(false)
                    .padding(.bottom, 120)
                    .transition(.opacity)
            }

            if let error = model.errorText {
                errorCard(error)
            }

            // 正片播完：下一集倒计时。独立于控制条显示，控制条自动隐藏也不影响。
            if let seconds = nextCountdown, model.errorText == nil {
                nextEpisodeCard(seconds: seconds)
                    .padding(.bottom, 116)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .transition(.opacity)
                    .zIndex(3)
            }

            if showVolumeSlider && showChrome && !locked && !showEpisodes && !showGuide && !showInfo && !showDanmaku && !showChannels {
                volumePopover
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.trailing, 20)
                    .padding(.bottom, 96)
                    .transition(.opacity)
                    .zIndex(4)
            }

            if locked, showLockBadge {
                lockedBadge
                    .transition(.opacity)
            } else if !locked && showChrome && !showEpisodes && !showGuide && !showInfo && !showDanmaku && !showChannels {
                chrome.transition(.opacity)
            }

            if showEpisodes || showGuide || showInfo || showDanmaku || showChannels {
                // 面板打开时压暗画面：点空白处收起面板，同时把控制条放回来。
                Color.black.opacity(0.42)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { closePanels() }
                    .zIndex(2)
            }

            if showEpisodes, let queue {
                episodePanel(queue)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(3)
            }

            if showGuide {
                guidePanel
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(3)
            }

            if showInfo, let info = target.episodeInfo {
                episodeInfoPanel(info)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(3)
            }

            if showDanmaku {
                danmakuPanel
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(3)
            }

            if showChannels {
                channelDial
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(3)
            }
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onAppear {
            // 播放期间不自动锁屏：看直播 / 长片时不用隔一会儿戳一下屏幕。
            UIApplication.shared.isIdleTimerDisabled = true
            model.load(target)
            // 竖屏素材第一帧就锁竖屏，不给系统沿用上一页横屏的机会。
            if target.prefersPortrait {
                landscape = false
                PlayerOrientation.apply(.portrait)
            }
            #if DEBUG
            // 截图用：SIMCTL_CHILD_LUMA_DEV_KEEP_CHROME=1 时不自动收控制条。
            if ProcessInfo.processInfo.environment["LUMA_DEV_KEEP_CHROME"] != "1" { scheduleHide() }
            #else
            scheduleHide()
            #endif
            scheduleResumeHintDismiss()
            #if DEBUG
            // 截图用：SIMCTL_CHILD_LUMA_DEV_PLAY_DANMAKU=1 直接铺一屏弹幕（不进网络）
            if ProcessInfo.processInfo.environment["LUMA_DEV_PLAY_DANMAKU"] != nil {
                danmakuEnabled = true
                danmaku.seedDemo()
                if ProcessInfo.processInfo.environment["LUMA_DEV_PLAY_DANMAKU"] == "panel" {
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 900_000_000)
                        showDanmaku = true
                    }
                }
            } else {
                loadDanmaku()
            }
            #else
            loadDanmaku()
            #endif
            // 方向交给画面本身：量出宽高才决定横屏还是竖屏。
            // 量不到（个别流要久一点）就保持进入时的竖屏，竖屏素材不会先横一下再转回来。
            Task { @MainActor in
                for _ in 0..<6 {
                    if model.orientationKnown || orientationLocked { break }
                    try? await Task.sleep(nanoseconds: 250_000_000)
                }
                applyAutoOrientation()
            }
            #if DEBUG
            // 截图用：SIMCTL_CHILD_LUMA_DEV_PLAY_PANEL=episodes / guide / info / channels 直接展开对应面板
            if let panel = ProcessInfo.processInfo.environment["LUMA_DEV_PLAY_PANEL"],
               ["episodes", "guide", "info", "channels"].contains(panel) {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 600_000_000)
                    showChrome = false
                    switch panel {
                    case "episodes": showEpisodes = true
                    case "guide": showGuide = true
                    case "channels": showChannels = true
                    default: showInfo = true
                    }
                }
            }
            // 截图用：SIMCTL_CHILD_LUMA_DEV_PLAY_SCRUB=0.4 直接停在拖动预览
            if let raw = ProcessInfo.processInfo.environment["LUMA_DEV_PLAY_SCRUB"],
               let fraction = Double(raw) {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    // 等时长就绪：网络片源 3 秒时可能还没拿到 duration，按 0 拖就没意义。
                    var waited = 0
                    while model.duration <= 0, waited < 30 {
                        waited += 1
                        try? await Task.sleep(nanoseconds: 300_000_000)
                    }
                    dragging = true
                    dragValue = model.duration * fraction
                    model.requestPreview(at: dragValue)
                    bumpChrome()
                }
            }
            // 截图用：SIMCTL_CHILD_LUMA_DEV_PLAY_LOCK=1 直接进锁定态
            if ProcessInfo.processInfo.environment["LUMA_DEV_PLAY_LOCK"] == "1" {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    lockScreen()
                }
            }
            // 截图用：SIMCTL_CHILD_LUMA_DEV_PLAY_VOLUME=1 展开音量滑杆
            if ProcessInfo.processInfo.environment["LUMA_DEV_PLAY_VOLUME"] == "1" {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 900_000_000)
                    showVolumeSlider = true
                    model.setVolume(0.42)
                }
            }
            #endif
        }
        .onDisappear {
            pressBoostTask?.cancel()
            nextTask?.cancel()
            nextTask = nil
            model.teardown()
            UIApplication.shared.isIdleTimerDisabled = false
            PlayerOrientation.apply(.portrait)
        }
        .onChange(of: target) { oldValue, newValue in
            // 上一集 / 下一集 / 换台：同一个播放器里直接换片，不再重建界面。
            pressBoostTask?.cancel()
            // 换集 / 换台：上一集残留的倒计时一并作废。
            nextTask?.cancel()
            nextTask = nil
            nextCountdown = nil
            if boosting {
                model.setSpeed(boostRestore)
                boosting = false
            }
            model.load(newValue)
            showChrome = true
            showGuide = false
            showChannels = false
            showInfo = false
            infoExpanded = false
            showDanmaku = false
            locked = false
            showLockBadge = false
            lockBadgeTask?.cancel()
            showVolumeSlider = false
            // 只有真的换了地址才丢节目单：同一地址只更新频道舱信息时保留已加载的 EPG。
            if oldValue.url != newValue.url { guideData = nil }
            // 换片后重新按新画面判断方向。
            orientationLocked = false
            scheduleHide()
            loadDanmaku()
        }
        .onChange(of: model.orientationKnown) { _, known in
            guard known else { return }
            applyAutoOrientation()
        }
        .onChange(of: model.resumeHint) { _, hint in
            // 自动换线路 / 续播的提示：出现后几秒自动收掉。
            if hint != nil { scheduleResumeHintDismiss() }
        }
        // 播不了就把画面转回竖屏：错误卡片按竖屏阅读，别横着杵在那儿。
        .onChange(of: model.errorText) { _, text in
            guard text != nil, !orientationLocked else { return }
            landscape = false
            PlayerOrientation.apply(.portrait)
        }
        // 播完且有下一集：起 8 秒倒计时，到期自动续播。
        .onChange(of: model.ended) { _, ended in
            if ended {
                startNextCountdown()
            } else {
                nextTask?.cancel()
                nextTask = nil
                nextCountdown = nil
            }
        }
        .onChange(of: danmakuEnabled) { _, on in
            guard on else { return }
            loadDanmaku()
        }
        .task(id: target.url) {
            // 顶栏要显示「正在播什么」，进播放器就把节目单铺到内存；
            // 12 小时内命中本地快照，不会为了一行字去下载整份 XMLTV。
            guard let guide = target.guide else { return }
            await loadGuide(guide)
        }
        .animation(.easeOut(duration: 0.2), value: showChrome)
        .animation(.easeOut(duration: 0.22), value: showEpisodes)
        .animation(.easeOut(duration: 0.22), value: showGuide)
        .animation(.easeOut(duration: 0.15), value: hud)
    }

    /// 横屏影视转横屏，竖屏素材（短剧 / 竖拍）就留在竖屏；用户手动切过则不再干预。
    private func applyAutoOrientation() {
        guard !orientationLocked else { return }
        // 竖屏素材：不用等宽高，直接竖屏，进播放器第一帧就是对的。
        if target.prefersPortrait {
            landscape = false
            PlayerOrientation.apply(.portrait)
            return
        }
        // 播放失败就别再转横屏：错误卡片留在竖屏，用户能正常读完。
        if model.errorText != nil {
            landscape = false
            PlayerOrientation.apply(.portrait)
            return
        }
        // 宽高还没量出来就别转：保持进入时的竖屏，避免先横后竖闪一下。
        guard model.orientationKnown else { return }
        let portrait = model.isPortraitVideo
        landscape = !portrait
        PlayerOrientation.apply(portrait ? .portrait : .landscapeRight)
    }

    // MARK: - 手势

    /// 双击左中右三分：后退 10 秒 / 播放暂停 / 前进 10 秒。
    private func handleDoubleTap(at point: CGPoint, size: CGSize) {
        let third = max(size.width / 3, 1)
        if point.x < third {
            model.skip(-10)
            flashSeek(-10)
        } else if point.x > third * 2 {
            model.skip(10)
            flashSeek(10)
        } else {
            model.togglePlay()
            bumpChrome()
        }
    }

    private func flashSeek(_ delta: Double) {
        beginHud(HUD(symbol: delta > 0 ? "goforward.10" : "gobackward.10",
                     text: delta > 0 ? "快进 10 秒" : "快退 10 秒",
                     progress: model.duration > 0 ? model.position / model.duration : 0))
        fadeHud()
    }

    /// 长按倍速：延迟 0.4 秒确认是「按住」而不是「点一下」，避免轻点闪一下 2×。
    private func handlePress(_ pressing: Bool) {
        pressBoostTask?.cancel()
        guard pressing else {
            guard boosting else { return }
            model.setSpeed(boostRestore)
            boosting = false
            fadeHud()
            return
        }
        pressBoostTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled, !boosting else { return }
            boostRestore = model.speed
            boosting = true
            model.setSpeed(max(2, model.speed))
            beginHud(HUD(symbol: "forward.fill", text: "2× 倍速播放", progress: 1))
        }
    }

    private func dragGesture(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .local)
            .onChanged { value in
                if mode == nil {
                    // 先等手指走出一小段，再按「哪个方向明显更大」定轴。
                    // 上下滑时常见的斜向偏移不能把模式误判成拖进度条。
                    let dx = abs(value.translation.width)
                    let dy = abs(value.translation.height)
                    guard max(dx, dy) >= 18 else { return }
                    if dx > dy * 1.4 {
                        guard model.duration > 0 else { return }
                        mode = .seek
                        beginHud(HUD(symbol: "arrow.left.and.right",
                                     text: MobilePlayerModel.clock(model.position),
                                     progress: model.duration > 0 ? model.position / model.duration : 0))
                        dragging = true
                        dragValue = model.position
                    } else if dy > dx * 1.2 {
                        mode = value.startLocation.x < size.width / 2 ? .brightness : .volume
                        bumpChrome()
                    } else {
                        return
                    }
                }
                switch mode {
                case .seek:
                    guard model.duration > 0 else { return }
                    let delta = Double(value.translation.width / max(size.width, 1)) * 180
                    let target = min(max(model.position + delta, 0), model.duration)
                    dragValue = target
                    model.requestPreview(at: target)
                    updateHud(HUD(symbol: delta >= 0 ? "goforward" : "gobackward",
                                  text: "\(MobilePlayerModel.clock(target)) / \(MobilePlayerModel.clock(model.duration))",
                                  progress: target / model.duration))
                case .brightness:
                    let next = min(max(brightness - Double(value.translation.height) / max(size.height, 1), 0.02), 1)
                    brightness = next
                    UIScreen.main.brightness = CGFloat(next)
                    updateHud(HUD(symbol: "sun.max.fill",
                                  text: "\(Int(next * 100))%",
                                  progress: next))
                case .volume:
                    let next = min(max(model.volume - Double(value.translation.height) / max(size.height, 1), 0), 1)
                    model.setVolume(next)
                    updateHud(HUD(symbol: next == 0 ? "speaker.slash.fill" : "speaker.wave.3.fill",
                                  text: "\(Int(next * 100))%",
                                  progress: next))
                case .none:
                    break
                }
            }
            .onEnded { value in
                // 纵向为主的这次手势一律不跳进度：宁可不动，也不让亮度 / 音量误触快进快退。
                let horizontal = abs(value.translation.width) > abs(value.translation.height)
                if mode == .seek, dragging, horizontal {
                    model.seek(to: dragValue)
                }
                dragging = false
                mode = nil
                bumpChrome()
                fadeHud()
            }
    }

    private func beginHud(_ value: HUD) {
        hudTask?.cancel()
        hud = value
    }

    private func updateHud(_ value: HUD) {
        hud = value
    }

    private func fadeHud() {
        hudTask?.cancel()
        hudTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled else { return }
            hud = nil
            if mode == .brightness { brightness = Double(UIScreen.main.brightness) }
        }
    }

    private func close() {
        if let onClose {
            onClose()
        } else {
            PlayerOrientation.apply(.portrait)
        }
    }

    // MARK: - 控制层

    private var chrome: some View {
        VStack {
            topBar
            Spacer()
            centerControls
            Spacer()
            bottomBar
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .background(
            // 只压很薄的一层渐变保证可读，不再盖整块深色板。
            LinearGradient(colors: [.black.opacity(0.42), .clear, .black.opacity(0.58)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        )
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Button { close() } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if let tv = target.tv {
                tvDeck(tv)
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    Text(target.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if let subtitle = target.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.6))
                            .lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 6)
            // 右上角：投屏 / 旋转 / 画中画 / 锁定。
            // 只排图标、不加底板，画面透出来；按钮之间留足间距，不会点错。
            HStack(spacing: 6) {
                // 投屏：系统 AirPlay 面板，附近电视 / Apple TV 直接选。
                RoutePickerView { presenting in
                    pickingRoute = presenting
                    if presenting {
                        // 面板开着的时候控制条一直留着，别在选设备时消失。
                        hideTask?.cancel()
                        showChrome = true
                    } else {
                        // 关掉面板后多等一会儿再收，给「换设备 / 断开」留出操作时间。
                        scheduleHide(after: 9)
                    }
                }
                .frame(width: 34, height: 34)

                chromeIcon(landscape ? "rectangle.portrait.rotate" : "rectangle.landscape.rotate") {
                    orientationLocked = true
                    landscape.toggle()
                    PlayerOrientation.apply(landscape ? .landscapeRight : .portrait)
                    bumpChrome()
                }

                if model.isPipAvailable {
                    chromeIcon(model.isPipActive ? "pip.exit" : "pip.enter") {
                        model.togglePip()
                        bumpChrome()
                    }
                }

                // 锁定：隐藏所有控制与手势，只留右上角的解锁按钮，防误触。
                chromeIcon("lock.fill") { lockScreen() }
            }
            .padding(3)
            .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
        }
    }

    /// 顶栏的「频道舱」：与 Mac 的 TVToolbarDeck 对齐——
    /// 台号 + 台标 + 台名 + 直播/回看 + 节目名与时间，点一下打开频道带换台。
    private func tvDeck(_ tv: MobileTVPlaybackContext) -> some View {
        HStack(spacing: 7) {
            Text(tv.channel.tv.channelNumberLabel ?? String(format: "%02d", tv.number))
                .font(.system(size: 19, weight: .black, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(MobileBrand.gold)
                .fixedSize()

            TVPlaybackLogo(channel: tv.channel, size: 34)

            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 5) {
                    Text(tv.channel.name)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .layoutPriority(2)
                    if tv.isCatchUp {
                        Text("回看")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(MobileBrand.gold)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(MobileBrand.gold.opacity(0.18),
                                        in: Capsule(style: .continuous))
                    } else {
                        // 与 Mac 的频道舱一致：直播只留一颗信号点，把宽度让给台名。
                        Circle()
                            .fill(Color(red: 0.95, green: 0.29, blue: 0.25))
                            .frame(width: 5.5, height: 5.5)
                            .overlay {
                                Circle().strokeBorder(.white.opacity(0.5), lineWidth: 0.5)
                            }
                    }
                }
                HStack(spacing: 5) {
                    if tv.isCatchUp {
                        if let title = tv.catchUpTitle {
                            Text(title)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.white.opacity(0.82))
                                .lineLimit(1)
                        }
                        if let window = tv.catchUpWindow {
                            Text(window)
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.5))
                                .fixedSize()
                        }
                    } else if let program = nowProgram {
                        Text(program.title)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.white.opacity(0.82))
                            .lineLimit(1)
                        Text(Self.tvClock.string(from: program.start) + "–"
                             + Self.tvClock.string(from: program.end))
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.5))
                            .fixedSize()
                    } else {
                        Text("直播中")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.white.opacity(0.55))
                        // 卡顿计数：本次播放卡过几次，反馈时一眼能看到。
                        if model.liveStallCount > 0 {
                            Text("· 卡 \(model.liveStallCount) 次")
                                .font(.system(size: 9))
                                .foregroundStyle(Color.orange.opacity(0.9))
                                .fixedSize()
                        }
                    }
                }
            }

            if tv.wall.count > 1 {
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white.opacity(0.5))
                    .padding(.leading, 1)
            }
        }
        .layoutPriority(1)
        .contentShape(Rectangle())
        .onTapGesture { openChannelDial() }
    }

    private static let tvClock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    /// 顶栏的一颗图标：不加底板，靠投影保证在亮画面上也看得清。
    private func chromeIcon(_ symbol: String, active: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(active ? MobileBrand.gold : .white.opacity(0.92))
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var centerControls: some View {
        let canSwitchChannel = (target.tv?.wall.count ?? 0) > 1
        return HStack(spacing: 18) {
            // 上一集 / 上一台放在中央两侧：追剧与换台时手不用在顶栏找。
            if canSwitchChannel {
                centerSkip("backward.end.fill", enabled: true) { switchTV(-1) }
            } else if let queue, queue.canPrevious || queue.canNext {
                centerSkip("backward.end.fill", enabled: queue.canPrevious) {
                    onPrevious?()
                    bumpChrome()
                }
            }

            Button { model.togglePlay(); bumpChrome() } label: {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(.white)
                    .frame(width: 64, height: 64)
                    .background(.white.opacity(0.12), in: Circle())
                    .overlay(Circle().stroke(.white.opacity(0.18), lineWidth: 0.75))
                    .shadow(color: .black.opacity(0.25), radius: 12, y: 3)
            }
            .buttonStyle(.plain)

            if canSwitchChannel {
                centerSkip("forward.end.fill", enabled: true) { switchTV(1) }
            } else if let queue, queue.canPrevious || queue.canNext {
                centerSkip("forward.end.fill", enabled: queue.canNext) {
                    onNext?()
                    bumpChrome()
                }
            }
        }
    }

    /// 上一台 / 下一台：首尾相接。
    private func switchTV(_ offset: Int) {
        guard let next = target.tvTarget(offset: offset) else { return }
        onPlayTarget?(next)
        bumpChrome()
    }

    /// 频道带里点选某一台。
    private func switchTV(to channel: MobileChannel) {
        guard let next = target.tvTarget(channel: channel) else { return }
        closePanels()
        onPlayTarget?(next)
    }

    /// 中央的上一集 / 下一集：玻璃圆钮，不可用时压暗。
    private func centerSkip(_ symbol: String, enabled: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(enabled ? 0.92 : 0.26))
                .frame(width: 34, height: 34)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().stroke(.white.opacity(0.12), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private var bottomBar: some View {
        VStack(spacing: 6) {
            if dragging, let image = model.previewImage {
                previewCard(image)
                    .transition(.opacity)
            }

            // 时间 + 进度：上下集已经在中央两侧，这里只留最干净的一条。
            HStack(spacing: 10) {
                Text(MobilePlayerModel.clock(dragging ? dragValue : model.position))
                    .frame(width: 52, alignment: .leading)

                timeline

                Text(MobilePlayerModel.clock(model.duration))
                    .frame(width: 52, alignment: .trailing)
            }
            .font(.system(size: 11.5, weight: .medium).monospacedDigit())
            .foregroundStyle(.white.opacity(0.75))

            toolDock
        }
    }

    /// 进度条：自绘一条暮金轨道，未播放部分留一层薄白，拖动时拇指变大并出缩略图。
    private var timeline: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let duration = max(model.duration, 1)
            let value = dragging ? dragValue : model.position
            let fraction = min(max(value / duration, 0), 1)
            let knob: CGFloat = dragging ? 15 : 10
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.white.opacity(0.22))
                    .frame(height: 3.5)
                Capsule()
                    .fill(LinearGradient(colors: [MobileBrand.gold, MobileBrand.amber],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(0, width * fraction), height: 3.5)
                Circle()
                    .fill(.white)
                    .frame(width: knob, height: knob)
                    .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                    .offset(x: min(max(width * fraction - knob / 2, 0), width - knob))
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        guard model.duration > 0 else { return }
                        // 进度条只接横向拖动：上下滑是亮度 / 音量，不能顺带跳进度。
                        if !timelineDragging {
                            let dx = abs(gesture.translation.width)
                            let dy = abs(gesture.translation.height)
                            if dy > 8, dy > dx { return }
                            guard dx >= 6 else { return }
                            timelineDragging = true
                        }
                        dragging = true
                        dragValue = duration * min(max(gesture.location.x / width, 0), 1)
                        model.requestPreview(at: dragValue)
                    }
                    .onEnded { gesture in
                        defer { timelineDragging = false }
                        guard model.duration > 0 else { return }
                        let dx = abs(gesture.translation.width)
                        let dy = abs(gesture.translation.height)
                        // 点一下也算跳转；竖向滑动则整次忽略。
                        let isTap = dx < 6 && dy < 6
                        guard timelineDragging || isTap else { return }
                        dragValue = duration * min(max(gesture.location.x / width, 0), 1)
                        dragging = false
                        model.seek(to: dragValue)
                        bumpChrome()
                    }
            )
        }
        .frame(height: 24)
    }

    /// 工具行：贴着进度条平铺，没有底板、没有浮层，画面始终透出来。
    /// 图标 + 一行释义，等宽排列，一眼知道每个按钮做什么。
    private var toolDock: some View {
        HStack(spacing: 0) {
            if target.episodeInfo != nil {
                dockButton("text.book.closed", "详情", tint: MobileBrand.gold) {
                    openInfo()
                }
            }

            // 只有一集（电影 / 单片）就不给「选集」占位置。
            if let queue, queue.total > 1 {
                dockButton("rectangle.grid.2x2", "选集", active: showEpisodes) {
                    showGuide = false
                    showInfo = false
                    showDanmaku = false
                    showVolumeSlider = false
                    showChannels = false
                    showEpisodes.toggle()
                    if showEpisodes { showChrome = false } else { bumpChrome() }
                }
            }

            dockMenu(model.speed == 1 ? "倍速" : String(format: "%g× 倍速", model.speed),
                     symbol: "speedometer",
                     active: model.speed != 1) {
                ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { value in
                    Button {
                        model.setSpeed(Float(value))
                        bumpChrome()
                    } label: {
                        Label(value == 1 ? "正常速度" : String(format: "%g×", value),
                              systemImage: model.speed == Float(value) ? "checkmark" : "speedometer")
                    }
                }
            }

            if model.audioOptions.count > 1 {
                dockMenu("音轨", symbol: "waveform") {
                    ForEach(Array(model.audioOptions.enumerated()), id: \.offset) { _, option in
                        Button {
                            model.selectAudio(option)
                            bumpChrome()
                        } label: {
                            Label(option.displayName,
                                  systemImage: model.selectedAudio == option ? "checkmark" : "waveform")
                        }
                    }
                }
            }

            // 没有字幕轨就不给「字幕」占位置，与「只有一集不显示选集」保持一致。
            if !model.legibleOptions.isEmpty {
                dockMenu("字幕", symbol: "captions.bubble",
                         active: model.selectedLegible != nil) {
                    Button {
                        model.selectLegible(nil)
                        bumpChrome()
                    } label: {
                        Label("关闭字幕", systemImage: model.selectedLegible == nil ? "checkmark" : "captions.bubble")
                    }
                    ForEach(Array(model.legibleOptions.enumerated()), id: \.offset) { _, option in
                        Button {
                            model.selectLegible(option)
                            bumpChrome()
                        } label: {
                            Label(option.displayName,
                                  systemImage: model.selectedLegible == option ? "checkmark" : "captions.bubble")
                        }
                    }
                }
            }

            // 弹幕：只有这一集真有弹幕才给按钮，没有就整颗不显示，与字幕一致。
            if !danmaku.isEmpty {
                dockButton("text.bubble", "弹幕", active: danmakuEnabled) {
                    toggleDanmakuPanel()
                }
            }

            // 标签写「点下去会发生什么」：铺满 / 适应，不再用含义模糊的名词。
            dockButton(model.framingMode == .fill ? "rectangle.arrowtriangle.2.outward"
                                                  : "rectangle.arrowtriangle.2.inward",
                       model.framingMode == .fill ? VideoFramingMode.fit.title
                                                  : VideoFramingMode.fill.title) {
                model.isFit.toggle()
                bumpChrome()
            }

            // 音量：点开一根可拖的竖滑杆，拖动即改大小；点上面的喇叭切换静音。
            dockButton(model.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                       model.isMuted ? "取消静音" : "音量",
                       active: model.isMuted || showVolumeSlider) {
                withAnimation(.easeOut(duration: 0.16)) { showVolumeSlider.toggle() }
                bumpChrome()
            }

            if let tv = target.tv, tv.wall.count > 1 {
                dockButton("tv", "换台 \(String(format: "%02d", tv.number))", active: showChannels) {
                    openChannelDial()
                }
            }

            if target.guide != nil {
                dockButton("list.bullet.rectangle", "节目单", active: showGuide) {
                    showEpisodes = false
                    showInfo = false
                    showDanmaku = false
                    showVolumeSlider = false
                    showChannels = false
                    showGuide.toggle()
                    if showGuide { showChrome = false } else { bumpChrome() }
                }
            }

            // 换源：同名频道在其它源里的线路（带各自的请求头），断流时不用退出重进。
            if target.lines.count > 1 {
                dockMenu("线路 \(lineIndex + 1)/\(target.lines.count)",
                         symbol: "arrow.triangle.2.circlepath") {
                    ForEach(lineGroups) { group in
                        Section(group.sourceName) {
                            ForEach(group.lines) { line in
                                Button {
                                    switchLine(line)
                                } label: {
                                    Label(line.title,
                                          systemImage: line.url == (model.activeURL ?? target.url)
                                            ? "checkmark"
                                            : "dot.radiowaves.left.and.right")
                                }
                            }
                        }
                    }
                }
            }
        }
        .padding(.top, 0)
    }

    private func dockButton(_ symbol: String, _ title: String,
                            active: Bool = false, tint: Color? = nil,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            dockLabel(symbol, title, active: active, tint: tint)
        }
        .buttonStyle(.plain)
    }

    private func dockMenu<Content: View>(_ title: String, symbol: String,
                                         active: Bool = false,
                                         @ViewBuilder content: @escaping () -> Content) -> some View {
        Menu(content: content) {
            dockLabel(symbol, title, active: active)
        }
    }

    private func dockLabel(_ symbol: String, _ title: String,
                           active: Bool, tint: Color? = nil) -> some View {
        VStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(active
                                 ? MobileBrand.gold
                                 : (tint ?? .white.opacity(0.88)))
            Text(title)
                .font(.system(size: 9, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(active ? MobileBrand.gold : .white.opacity(0.72))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
    }

    /// 拖动进度时浮在时间轴上方的缩略图：画面 + 目标时间 + 当前集数。
    private func previewCard(_ image: UIImage) -> some View {
        VStack(spacing: 5) {
            Image(uiImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 150, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .stroke(.white.opacity(0.18), lineWidth: 0.5)
                )
            HStack(spacing: 5) {
                Text(MobilePlayerModel.clock(model.previewTime))
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                if let subtitle = target.subtitle, !subtitle.isEmpty {
                    Text("· \(subtitle)")
                        .font(.system(size: 9))
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(.black.opacity(0.6), in: Capsule())
        }
        .padding(6)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .shadow(color: .black.opacity(0.4), radius: 12, y: 6)
    }

    // MARK: - 选集面板

    /// 选集抽屉：底部一张半透明卡片，5 列排集数，当前集反白并带进度点。
    /// 打开时自动滚到正在播的那一集，长剧也不用从头翻。
    private func episodePanel(_ queue: MobilePlaybackQueue) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Image(systemName: "rectangle.grid.2x2.fill")
                            .font(.system(size: 11, weight: .semibold))
                        Text("选集")
                            .font(.system(size: 14, weight: .bold))
                    }
                    .foregroundStyle(.white)
                    Text("正在播 \(queue.title(at: queue.current)) · 共 \(queue.total) 集")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    stepButton("backward.end.fill", enabled: queue.canPrevious) {
                        Task { await onSelectEpisode?(queue.current - 1) }
                    }
                    stepButton("forward.end.fill", enabled: queue.canNext) {
                        Task { await onSelectEpisode?(queue.current + 1) }
                    }
                }
                Button {
                    closePanels()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.8))
                        .frame(width: 30, height: 30)
                        .background(.white.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 5),
                              spacing: 7) {
                        ForEach(0..<queue.total, id: \.self) { index in
                            episodeCell(index, queue: queue)
                                .id(index)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(maxHeight: 150)
                .onAppear {
                    proxy.scrollTo(queue.current, anchor: .center)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: 620)
        .background(.black.opacity(0.86), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(.white.opacity(0.12), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.4), radius: 22, y: 10)
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
        .frame(maxHeight: .infinity, alignment: .bottom)
    }

    private func stepButton(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(enabled ? .white : .white.opacity(0.28))
                .frame(width: 32, height: 30)
                .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private func episodeCell(_ index: Int, queue: MobilePlaybackQueue) -> some View {
        let current = queue.current == index
        let loading = queue.loadingIndex == index
        let title = queue.title(at: index)
        // 站点给了自定义名字（合集 / 特别篇）才在数字下面显示；自动的「第 N 集」不重复。
        let showsTitle = !title.isEmpty && !(title.hasPrefix("第") && title.hasSuffix("集"))
        return Button {
            guard !current else {
                closePanels()
                return
            }
            Task { await onSelectEpisode?(index) }
        } label: {
            VStack(spacing: 1) {
                if loading {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(.white)
                } else {
                    Text("\(index + 1)")
                        .font(.system(size: 14, weight: current ? .bold : .medium).monospacedDigit())
                    if showsTitle {
                        Text(title)
                            .font(.system(size: 7.5))
                            .lineLimit(1)
                            .minimumScaleFactor(0.55)
                            .opacity(0.75)
                    }
                }
            }
            .foregroundStyle(current ? Color.black : .white.opacity(0.92))
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(
                current ? Color.white : Color.white.opacity(0.10),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay {
                if current {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(.white.opacity(0.6), lineWidth: 0.5)
                }
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - 节目单面板

    // MARK: - 换源

    /// 当前播的是第几条线路。自动顺延后以播放器真实地址为准。
    private var lineIndex: Int {
        let active = model.activeURL ?? target.url
        return target.lines.firstIndex { $0.url == active } ?? 0
    }

    /// 「线路」菜单里的一条源分组：同名频道可能来自多个直播源。
    private struct MobileLineGroup: Identifiable {
        var sourceName: String
        var lines: [MobileTVLine]
        var id: String { sourceName }
    }

    private var lineGroups: [MobileLineGroup] {
        var groups: [MobileLineGroup] = []
        for line in target.lines {
            if let index = groups.firstIndex(where: { $0.sourceName == line.sourceName }) {
                groups[index].lines.append(line)
            } else {
                groups.append(MobileLineGroup(sourceName: line.sourceName, lines: [line]))
            }
        }
        return groups
    }

    /// 换到另一条线路：同一个播放器里换片，画面与控制条都不重建。
    private func switchLine(_ line: MobileTVLine) {
        guard line.url != target.url else { return }
        // 记住这次的选择：下次播这个台直接用它，不用再手动切。
        if let channel = target.tv?.channel {
            MobileTVLineMemory.remember(line.url, for: channel)
        }
        var next = target
        next.url = line.url
        next.headers = line.headers
        // 手动换线后仍保留「哪些线路已经失败」：自动顺延不能再回到刚失败的那条。
        model.preserveFailedLinesOnNextLoad()
        onPlayTarget?(next)
        bumpChrome()
    }

    private var guidePrograms: [TVEPGProgram] {
        guard let guide = target.guide, let data = guideData else { return [] }
        return MobileEPG.programs(for: guide.tv, in: data)
    }

    private var nowProgram: TVEPGProgram? {
        let now = Date()
        return guidePrograms.first { $0.start <= now && $0.end > now }
    }

    // MARK: - 换台面板（频道带）

    private func openChannelDial() {
        guard target.tv != nil else { return }
        showEpisodes = false
        showGuide = false
        showInfo = false
        showDanmaku = false
        showVolumeSlider = false
        withAnimation(.easeOut(duration: 0.18)) { showChannels.toggle() }
        if showChannels { showChrome = false } else { bumpChrome() }
    }

    @ViewBuilder
    private var channelDial: some View {
        if let tv = target.tv {
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "tv")
                        .font(.system(size: 11, weight: .semibold))
                    Text("换台")
                        .font(.system(size: 13.5, weight: .bold))
                    Spacer(minLength: 0)
                    Text("\(tv.wall.count) 个频道")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.45))
                    Button {
                        closePanels()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.8))
                            .frame(width: 28, height: 28)
                            .background(.white.opacity(0.12), in: Circle())
                    }
                    .buttonStyle(.plain)
                }
                .foregroundStyle(.white)

                // 上一台 / 当前台 / 下一台：这一行只做「现在在哪」，把高度让给下面的频道带。
                HStack(spacing: 10) {
                    dialStep("chevron.backward", label: "上一台") { switchTV(-1) }
                    VStack(spacing: 1) {
                        Text(String(format: "%02d", tv.number))
                            .font(.system(size: 21, weight: .black, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(MobileBrand.gold)
                        Text(tv.channel.name)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(dialProgramSummary(tv))
                            .font(.system(size: 9))
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    dialStep("chevron.forward", label: "下一台") { switchTV(1) }
                }

                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 10) {
                            ForEach(tv.wall) { channel in
                                channelChip(channel, in: tv)
                                    .id(channel.id)
                            }
                        }
                        .padding(.horizontal, 2)
                        .padding(.vertical, 2)
                    }
                    .onAppear { proxy.scrollTo(tv.channel.id, anchor: .center) }
                }
                .frame(height: 116)
            }
            .padding(12)
            .frame(maxWidth: 560)
            .background(.black.opacity(0.88), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(.white.opacity(0.12), lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(0.4), radius: 22, y: 10)
            .padding(.horizontal, 16)
            .padding(.bottom, 14)
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
    }

    private func dialProgramSummary(_ tv: MobileTVPlaybackContext) -> String {
        if tv.isCatchUp {
            return [tv.catchUpTitle, tv.catchUpWindow].compactMap { $0 }.joined(separator: " · ")
        }
        return nowProgram?.title ?? "直播中"
    }

    private func dialStep(_ symbol: String, label: String,
                          action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold))
                Text(label)
                    .font(.system(size: 9, weight: .medium))
            }
            .foregroundStyle(.white.opacity(0.85))
            .frame(width: 50, height: 54)
            .background(.white.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func channelChip(_ channel: MobileChannel,
                             in tv: MobileTVPlaybackContext) -> some View {
        let current = channel.id == tv.channel.id
        let number = (tv.wall.firstIndex { $0.id == channel.id } ?? 0) + 1
        return Button {
            switchTV(to: channel)
        } label: {
            VStack(spacing: 5) {
                Text(String(format: "%02d", number))
                    .font(.system(size: 12,
                                  weight: current ? .bold : .medium,
                                  design: .rounded).monospacedDigit())
                    .foregroundStyle(current ? MobileBrand.gold : .white.opacity(0.55))
                TVPlaybackLogo(channel: channel, size: 40)
                // 台名放得下一行也放得下两行：固定两行高度，卡片高度才整齐。
                Text(channel.name)
                    .font(.system(size: 10.5))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(current ? .white : .white.opacity(0.62))
                    .lineLimit(2)
                    .frame(width: 72, height: 27, alignment: .top)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 6)
            .background(current ? MobileBrand.gold.opacity(0.15) : Color.white.opacity(0.05),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(current ? MobileBrand.gold.opacity(0.55)
                                          : Color.white.opacity(0.08),
                                  lineWidth: 0.7)
            }
        }
        .buttonStyle(.plain)
    }

    /// 直播时点节目单：当前节目 + 时间轴。已经播完的节目有回看就点着看。
    private var guidePanel: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Image(systemName: "list.bullet.rectangle")
                            .font(.system(size: 11, weight: .semibold))
                        Text("节目单")
                            .font(.system(size: 14, weight: .bold))
                    }
                    .foregroundStyle(.white)
                    Text(target.guide?.channelName ?? target.title)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Button {
                    closePanels()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.8))
                        .frame(width: 30, height: 30)
                        .background(.white.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)
            }

            if let guideNotice {
                Text(guideNotice)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(MobileBrand.gold)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity)
            }

            if guideLoading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).tint(.white)
                    Text("正在读今天的节目单…")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.7))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            } else if guidePrograms.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "calendar.badge.exclamationmark")
                        .font(.system(size: 20))
                        .foregroundStyle(.white.opacity(0.4))
                    Text("这个频道暂时没有节目单")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.75))
                    Text("源里声明 EPG（url-tvg / x-tvg-url）后这里会按时间排好。")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.45))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 22)
            } else {
                if let tv = target.tv, tv.isCatchUp {
                    // 回看时这里绝不能显示「这个台正在直播的节目」，要和顶栏一致。
                    catchupNowCard(tv)
                } else if let now = nowProgram {
                    nowCard(now)
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 1) {
                            ForEach(guidePrograms) { program in
                                programRow(program)
                                    .id(program.id)
                            }
                        }
                    }
                    .frame(maxHeight: 176)
                    .onAppear {
                        if let now = nowProgram { proxy.scrollTo(now.id, anchor: .center) }
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: 560)
        .background(.black.opacity(0.86), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(.white.opacity(0.12), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.4), radius: 22, y: 10)
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
        .frame(maxHeight: .infinity, alignment: .bottom)
    }

    /// 当前节目：大标题 + 已播时间轴，一眼看到还剩多久。
    private func nowCard(_ program: TVEPGProgram) -> some View {
        let total = max(program.end.timeIntervalSince(program.start), 1)
        let elapsed = min(max(Date().timeIntervalSince(program.start), 0), total)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle().fill(Color.green).frame(width: 5, height: 5)
                Text("正在播")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.green)
                Spacer()
                Text("\(MobilePlayerModel.clock(elapsed)) / \(MobilePlayerModel.clock(total))")
                    .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.5))
            }
            Text(program.title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(2)
            Capsule()
                .fill(.white.opacity(0.16))
                .frame(height: 3)
                .overlay(alignment: .leading) {
                    GeometryReader { proxy in
                        Capsule()
                            .fill(.white.opacity(0.9))
                            .frame(width: proxy.size.width * (elapsed / total), height: 3)
                    }
                }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }

    /// 回看中的这一档：用播放器带进来的节目名与时间，不再拿直播节目顶替。
    private func catchupNowCard(_ tv: MobileTVPlaybackContext) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 9.5, weight: .semibold))
                Text("正在回看")
                    .font(.system(size: 9.5, weight: .semibold))
                Spacer()
                if let window = tv.catchUpWindow {
                    Text(window)
                        .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.5))
                }
            }
            .foregroundStyle(MobileBrand.gold)
            Text(tv.catchUpTitle ?? tv.channel.name)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(2)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MobileBrand.gold.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
    }

    private func programRow(_ program: TVEPGProgram) -> some View {
        let now = Date()
        let live = program.isLive
        let ended = program.end <= now
        let future = program.start > now
        let catchupable = target.guide.map {
            TVCNTVCatchUp.canCatchUp(channel: $0.tv, program: program)
        } ?? false
        _ = cntvTick
        let reminded = reminders.isReminded(programID: program.id)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        return HStack(spacing: 10) {
            Text("\(formatter.string(from: program.start))")
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(live ? Color.green : .white.opacity(0.45))
                .frame(width: 40, alignment: .leading)
            Text(program.title)
                .font(.system(size: 12, weight: live ? .semibold : .regular))
                .foregroundStyle(live ? .white : .white.opacity(ended ? 0.45 : 0.85))
                .lineLimit(1)
            Spacer(minLength: 0)
            if catchupable {
                HStack(spacing: 3) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 9, weight: .semibold))
                    Text("回看").font(.system(size: 9))
                }
                .foregroundStyle(.white.opacity(0.55))
            } else if live {
                Text("直播中")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(.green)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Color.green.opacity(0.16), in: Capsule())
            } else if future {
                // 还没开播：直接排一条本地提醒，到点通知，点通知进来就是这一台。
                Button {
                    toggleReminder(program)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: reminded ? "bell.fill" : "bell")
                            .font(.system(size: 9, weight: .semibold))
                        Text(reminded ? "已预约" : "预约")
                            .font(.system(size: 9.5, weight: .medium))
                    }
                    .foregroundStyle(reminded ? MobileBrand.gold : .white.opacity(0.7))
                    .padding(.horizontal, 7)
                    .frame(height: 22)
                    .background(.white.opacity(reminded ? 0.1 : 0.12), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .contentShape(Rectangle())
        .onTapGesture {
            guard catchupable else { return }
            playCatchup(program)
        }
    }

    /// 预约未来节目：只排本地通知，不依赖主机。
    private func toggleReminder(_ program: TVEPGProgram) {
        guard let guide = target.guide else { return }
        let ref = MobileTVProgramRef(programID: program.id,
                                     title: program.title,
                                     channelID: guide.tv.tvgID?.isEmpty == false ? guide.tv.tvgID! : guide.channelName,
                                     channelName: guide.channelName,
                                     start: program.start,
                                     end: program.end,
                                     catchUpAvailable: TVCNTVCatchUp.supports(guide.tv))
        Task {
            let message = await reminders.toggleReminder(ref)
            guideNotice = message
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if guideNotice == message { guideNotice = nil }
        }
    }

    private func playCatchup(_ program: TVEPGProgram) {
        guard let guide = target.guide else { return }
        let window = Self.tvClock.string(from: program.start)
            + "–" + Self.tvClock.string(from: program.end)
        closePanels()
        // 直播进来的：把频道墙一起带到回看 target，顶栏仍显示台号 / 台标，回看也还能换台。
        if let tv = target.tv {
            Task { @MainActor in
                guard let next = await MobilePlaybackTarget.tvCatchUpResolved(channel: tv.channel,
                                                                              program: program,
                                                                              wall: tv.wall,
                                                                              playlists: tv.playlists,
                                                                              epgURLString: tv.epgURLString,
                                                                              window: window) else {
                    guideNotice = "这档节目暂时不能回看"
                    return
                }
                onPlayTarget?(next)
            }
            return
        }
        // 旧路径兜底：没有频道墙上下文时仍按节目单回看（央视走官方 VOD）。
        Task { @MainActor in
            if let template = guide.tv.catchUpSource, !template.isEmpty,
               let url = TVCatchupTemplate.build(template: template,
                                                 program: program,
                                                 channel: guide.tv) {
                onPlayTarget?(MobilePlaybackTarget(title: guide.channelName,
                                                   subtitle: "\(window) 回看",
                                                   url: url.absoluteString,
                                                   headers: guide.tv.headers,
                                                   guide: guide))
                return
            }
            guard let key = TVCNTVCatchUp.channelKey(name: guide.channelName, tvgID: guide.tv.tvgID),
                  let url = await TVCNTVCatchUp.resolveURL(channelKey: key, start: program.start) else {
                guideNotice = "这档节目暂时不能回看"
                return
            }
            onPlayTarget?(MobilePlaybackTarget(title: guide.channelName,
                                               subtitle: "\(window) 回看",
                                               url: url,
                                               headers: TVCNTVCatchUp.headers(),
                                               guide: guide))
        }
    }

    private func loadGuide(_ guide: MobilePlaybackGuide) async {
        let urlString = guide.epgURLString?.isEmpty == false
            ? guide.epgURLString!
            : TVPlaylist.supplementEPGURLString
        // 预缓存过就先铺出来：打开节目单不再等一份几十 MB 的 XMLTV。
        if let snapshot = await MobileEPG.cachedSnapshot(urlString: urlString),
           !snapshot.data.programs.isEmpty {
            guideData = snapshot.data
        }
        guideLoading = guideData == nil
        defer { guideLoading = false }
        // 12 小时内直接用本地那份；过期或没缓存才联网。
        if let data = await MobileEPG.refreshIfNeeded(urlString: urlString),
           !data.programs.isEmpty {
            guideData = data
        }
        // 央视官方回看：把当前频道近三天的回放清单预热一遍，节目行才敢标「回看」。
        if let key = TVCNTVCatchUp.channelKey(name: guide.channelName, tvgID: guide.tv.tvgID) {
            let today = Calendar.current.startOfDay(for: Date())
            for offset in 0...2 {
                guard let day = Calendar.current.date(byAdding: .day, value: -offset, to: today) else { continue }
                await TVCNTVCatchUp.vodStarts(channelKey: key, day: day)
            }
            cntvTick &+= 1
        }
    }

    // MARK: - 弹幕设置

    /// 弹幕面板：开关 + 排布（字号 / 透明度 / 占屏 / 速度）+ 当前来源。
    /// 默认值都给好，进播放器不用调，想调才打开。
    private var danmakuPanel: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Image(systemName: "text.bubble")
                            .font(.system(size: 11, weight: .semibold))
                        Text("弹幕")
                            .font(.system(size: 14, weight: .bold))
                    }
                    .foregroundStyle(.white)
                    Text(danmakuStatus)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
                Toggle("", isOn: $danmakuEnabled)
                    .labelsHidden()
                    .tint(MobileBrand.gold)
                    .scaleEffect(0.86, anchor: .trailing)
                Button {
                    closePanels()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.8))
                        .frame(width: 30, height: 30)
                        .background(.white.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)
            }

            if danmakuEnabled {
                danmakuSlider("字号", value: $danmakuSize, range: 16...36, format: "%.0f")
                danmakuSlider("透明度", value: $danmakuOpacity, range: 0.25...1, format: "%.0f%%", scale: 100)
                danmakuAreaChips
                danmakuSlider("速度", value: $danmakuSpeed, range: 0.6...1.8, format: "%.1f×")
            }

            if danmaku.isLoading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).tint(.white)
                    Text("正在取弹幕…")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.7))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if let note = danmaku.note {
                Text(note)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.6))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(14)
        .frame(maxWidth: 620)
        .background(.black.opacity(0.86), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(.white.opacity(0.12), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.4), radius: 22, y: 10)
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
        .frame(maxHeight: .infinity, alignment: .bottom)
    }

    private var danmakuStatus: String {
        if !danmakuEnabled { return "已关闭 · 打开后按上次的排布显示" }
        if danmaku.isEmpty { return "这一集还没有弹幕源" }
        return "\(danmaku.source?.label ?? "弹幕") · \(danmaku.count) 条"
    }

    private func danmakuSlider(_ title: String,
                               value: Binding<Double>,
                               range: ClosedRange<Double>,
                               format: String,
                               scale: Double = 1) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.7))
                .frame(width: 44, alignment: .leading)
            Slider(value: value, in: range)
                .tint(MobileBrand.gold)
            Text(String(format: format, value.wrappedValue * scale))
                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.8))
                .frame(width: 38, alignment: .trailing)
        }
    }

    private var danmakuAreaChips: some View {
        HStack(spacing: 8) {
            Text("显示区域")
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.7))
                .frame(width: 44, alignment: .leading)
            ForEach([(0.33, "1/4 屏"), (0.66, "半屏"), (1.0, "全屏")], id: \.0) { item in
                let selected = abs(danmakuArea - item.0) < 0.01
                Button {
                    danmakuArea = item.0
                } label: {
                    Text(item.1)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(selected ? .black : .white.opacity(0.8))
                        .padding(.horizontal, 11)
                        .frame(height: 28)
                        .background(selected ? MobileBrand.gold : Color.white.opacity(0.1),
                                    in: Capsule())
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: - 本集详情 / 锁定

    /// 本集详情：底部一张玻璃卡片，封面 + 评分 + 简介 + 演员 + 信息 + 标签。
    /// 数据来自详情页带进来的刮削快照，播放中不再发请求，打开是瞬间的。
    private func episodeInfoPanel(_ info: MobileEpisodeInfo) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                if !info.coverURL.isEmpty {
                    RemoteArtwork(urlString: info.coverURL, aspect: 2.0 / 3.0)
                        .frame(width: 58, height: 86)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .stroke(.white.opacity(0.16), lineWidth: 0.5)
                        )
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text(info.itemTitle)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    Text(info.episodeLabel)
                        .font(.system(size: 11.5))
                        .foregroundStyle(MobileBrand.gold.opacity(0.9))
                    HStack(spacing: 6) {
                        if let rating = info.rating, !rating.isEmpty {
                            infoChip("★ \(rating)")
                        }
                        if let duration = info.duration, !duration.isEmpty {
                            infoChip(duration)
                        }
                    }
                }
                Spacer(minLength: 4)

                Button {
                    closePanels()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.8))
                        .frame(width: 30, height: 30)
                        .background(.white.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let synopsis = info.synopsis, !synopsis.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(synopsis)
                                .font(.system(size: 12.5))
                                .foregroundStyle(.white.opacity(0.78))
                                .lineSpacing(3)
                                .lineLimit(infoExpanded ? nil : 3)
                            Button {
                                withAnimation(.easeOut(duration: 0.2)) { infoExpanded.toggle() }
                            } label: {
                                HStack(spacing: 3) {
                                    Text(infoExpanded ? "收起" : "展开全部")
                                        .font(.system(size: 11, weight: .medium))
                                    Image(systemName: infoExpanded ? "chevron.up" : "chevron.down")
                                        .font(.system(size: 8, weight: .bold))
                                }
                                .foregroundStyle(MobileBrand.gold)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if !info.cast.isEmpty {
                        VStack(alignment: .leading, spacing: 7) {
                            infoSection("演职人员", trailing: "\(info.cast.count) 人")
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 12) {
                                    ForEach(info.cast, id: \.self) { name in
                                        VStack(spacing: 4) {
                                            ZStack {
                                                Circle().fill(.white.opacity(0.10))
                                                Text(String(name.prefix(1)))
                                                    .font(.system(size: 15, weight: .semibold))
                                                    .foregroundStyle(MobileBrand.gold)
                                            }
                                            .frame(width: 40, height: 40)
                                            .overlay(Circle().stroke(.white.opacity(0.10), lineWidth: 0.5))
                                            Text(name)
                                                .font(.system(size: 9.5))
                                                .foregroundStyle(.white.opacity(0.6))
                                                .lineLimit(1)
                                                .frame(width: 48)
                                        }
                                    }
                                }
                            }
                        }
                    }

                    if !info.facts.isEmpty {
                        VStack(alignment: .leading, spacing: 7) {
                            infoSection("信息")
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8),
                                                GridItem(.flexible(), spacing: 8)],
                                      alignment: .leading, spacing: 7) {
                                ForEach(info.facts) { fact in
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(fact.label)
                                            .font(.system(size: 9.5))
                                            .foregroundStyle(.white.opacity(0.42))
                                        Text(fact.value)
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(.white.opacity(0.85))
                                            .lineLimit(2)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(8)
                                    .background(.white.opacity(0.07),
                                                in: RoundedRectangle(cornerRadius: 9))
                                }
                            }
                        }
                    }

                    if !info.tags.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            infoSection("标签")
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(info.tags, id: \.self) { tag in
                                        Text(tag)
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(.white.opacity(0.72))
                                            .padding(.horizontal, 9)
                                            .frame(height: 24)
                                            .background(.white.opacity(0.08), in: Capsule())
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.bottom, 2)
            }
            .frame(maxHeight: 300)
        }
        .padding(16)
        .frame(maxWidth: 620)
        .background(.black.opacity(0.88), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(.white.opacity(0.12), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.45), radius: 24, y: 12)
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
        .frame(maxHeight: .infinity, alignment: .bottom)
    }

    private func infoChip(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(MobileBrand.gold)
            .padding(.horizontal, 7)
            .frame(height: 20)
            .background(MobileBrand.gold.opacity(0.14), in: Capsule())
    }

    private func infoSection(_ title: String, trailing: String? = nil) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 10, weight: .bold))
                .kerning(1)
                .foregroundStyle(.white.opacity(0.42))
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.white.opacity(0.35))
            }
        }
    }

    /// 锁定时唯一留在屏幕上的东西：一颗胶囊，点一下解锁。
    private var lockedBadge: some View {
        Button { unlockScreen() } label: {
            HStack(spacing: 6) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 12, weight: .semibold))
                Text("已锁定 · 点按解锁")
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(.white.opacity(0.9))
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.16), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .padding(.top, 14)
        .padding(.trailing, 18)
    }

    // MARK: - 浮层

    /// 音量滑杆：竖着拖，数字实时跟着变；点喇叭切静音。
    private var volumePopover: some View {
        VStack(spacing: 8) {
            Text("\(Int((model.isMuted ? 0 : model.volume) * 100))")
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.75))

            GeometryReader { geo in
                let height = max(geo.size.height, 1)
                let level = model.isMuted ? 0 : model.volume
                ZStack(alignment: .bottom) {
                    Capsule()
                        .fill(.white.opacity(0.22))
                        .frame(width: 4, height: height)
                    Capsule()
                        .fill(LinearGradient(colors: [MobileBrand.gold, MobileBrand.amber],
                                             startPoint: .bottom, endPoint: .top))
                        .frame(width: 4, height: max(2, height * level))
                    Circle()
                        .fill(.white)
                        .frame(width: 12, height: 12)
                        .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
                        .offset(y: -(height * level - 6))
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            model.setVolume(1 - value.location.y / height)
                        }
                )
            }
            .frame(width: 22, height: 104)

            Button { model.toggleMute() } label: {
                Image(systemName: model.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(model.isMuted ? MobileBrand.gold : .white.opacity(0.8))
                    .frame(width: 26, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 11)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous)
            .stroke(.white.opacity(0.14), lineWidth: 0.5))
    }

    private func hudView(_ value: HUD, image: UIImage? = nil) -> some View {
        VStack(spacing: 8) {
            if let image {
                // 拖动进度时给一帧画面：只看时间很难判断要停在哪。
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 168, height: 94)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(.white.opacity(0.22), lineWidth: 0.6)
                    }
            } else {
                Image(systemName: value.symbol)
                    .font(.system(size: 18, weight: .semibold))
            }
            Text(value.text)
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
            Capsule()
                .fill(.white.opacity(0.25))
                .frame(width: 96, height: 4)
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(.white)
                        .frame(width: 96 * min(max(value.progress, 0), 1), height: 4)
                }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 14))
    }

    /// 播完自动续播：队列还有下一集才起倒计时，否则停在结尾等用户自己操作。
    private func startNextCountdown() {
        guard let queue, queue.canNext, onNext != nil else {
            nextCountdown = nil
            return
        }
        nextTask?.cancel()
        nextCountdown = 8
        nextTask = Task { @MainActor in
            while let value = nextCountdown, value > 0 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled else { return }
                nextCountdown = value - 1
            }
            guard !Task.isCancelled, nextCountdown == 0 else { return }
            nextCountdown = nil
            nextTask = nil
            onNext?()
        }
    }

    private func cancelNextCountdown() {
        nextTask?.cancel()
        nextTask = nil
        nextCountdown = nil
    }

    /// 立即播放：和倒计时自然到期走同一条路。
    private func playNextNow() {
        cancelNextCountdown()
        onNext?()
    }

    /// 播完续播卡片：下一集标题 + 剩余秒数 + 两个出口。
    private func nextEpisodeCard(seconds: Int) -> some View {
        let title = queue.map { $0.title(at: $0.current + 1) } ?? "下一集"
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(seconds > 0 ? "\(seconds) 秒后播放下一集" : "正在播放下一集")
                    .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
                Text(title)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.62))
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button("取消") { cancelNextCountdown() }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.72))
                .buttonStyle(.plain)
            Button("立即播放") { playNextNow() }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, 13)
                .padding(.vertical, 7)
                .background(.white, in: Capsule())
                .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 0.6)
        }
        .padding(.horizontal, 24)
    }

    private func resumePill(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.black.opacity(0.6), in: Capsule())
    }

    private func errorCard(_ message: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 22))
                .foregroundStyle(.orange)
            Text(target.lines.count > 1 ? "这个频道的线路都播不了" : "这条线路播不了")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.65))
                .multilineTextAlignment(.center)
            HStack(spacing: 10) {
                Button("重试") { model.retry() }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(.white, in: Capsule())
                // 断流最常见的原因是这条线路挂了：直接给一条换源的出口。
                if target.lines.count > 1 {
                    Button("换线路") {
                        let next = target.lines[(lineIndex + 1) % target.lines.count]
                        switchLine(next)
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(MobileBrand.gold, in: Capsule())
                }
                Button("关闭") { close() }
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.8))
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(.white.opacity(0.15), in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
        }
        .padding(22)
        .frame(maxWidth: 280)
        .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 18))
    }

    private func toggleChrome() {
        guard !locked else { return }
        showChrome.toggle()
        if showChrome { scheduleHide() } else { showVolumeSlider = false }
    }

    private func bumpChrome() {
        guard !locked else { return }
        showChrome = true
        scheduleHide()
    }

    /// 收起选集 / 节目单 / 本集详情 / 弹幕面板，把控制条放回来。
    private func closePanels() {
        showEpisodes = false
        showGuide = false
        showChannels = false
        showInfo = false
        showDanmaku = false
        showVolumeSlider = false
        infoExpanded = false
        bumpChrome()
    }

    private func toggleDanmakuPanel() {
        showEpisodes = false
        showGuide = false
        showChannels = false
        showInfo = false
        showVolumeSlider = false
        showDanmaku.toggle()
        if showDanmaku { showChrome = false } else { bumpChrome() }
    }

    /// 弹幕取源：本机文件看同目录，主机条目交给 `/v1/danmaku`。
    /// 进播放器就先静默取一次：只有真取到弹幕才显示工具行的「弹幕」按钮，
    /// 开关只管是否铺到画面上，不再决定要不要发请求。
    private func loadDanmaku() {
        let assetID = target.danmakuAssetID
        let localURL = URL(string: target.url)
        Task { @MainActor in
            await danmaku.load(assetID: assetID, localURL: localURL, client: client)
        }
    }

    private func openInfo() {
        showEpisodes = false
        showGuide = false
        showChannels = false
        showDanmaku = false
        showVolumeSlider = false
        showInfo.toggle()
        if showInfo { showChrome = false } else { bumpChrome() }
    }

    /// 锁定：收起所有控制与面板，只留右上角一颗解锁按钮，防止看片时误触。
    private func lockScreen() {
        hideTask?.cancel()
        showEpisodes = false
        showGuide = false
        showChannels = false
        showInfo = false
        showDanmaku = false
        showChrome = false
        showVolumeSlider = false
        locked = true
        revealLockBadge()
    }

    private func unlockScreen() {
        locked = false
        lockBadgeTask?.cancel()
        showLockBadge = false
        bumpChrome()
    }

    /// 锁提示露出来几秒就收；之后点画面再来一次，和其余浮层一个节奏。
    private func revealLockBadge() {
        lockBadgeTask?.cancel()
        withAnimation(.easeOut(duration: 0.16)) { showLockBadge = true }
        lockBadgeTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard !Task.isCancelled, locked else { return }
            withAnimation(.easeIn(duration: 0.2)) { showLockBadge = false }
        }
    }

    private func scheduleHide(after seconds: Double = 3.5) {
        hideTask?.cancel()
        #if DEBUG
        // 截图用：SIMCTL_CHILD_LUMA_DEV_PLAY_CHROME=1 让控制条常驻，方便检查排版。
        if ProcessInfo.processInfo.environment["LUMA_DEV_PLAY_CHROME"] == "1" {
            showChrome = true
            return
        }
        #endif
        hideTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(max(seconds, 0.2) * 1_000_000_000))
            // 拖动、投屏面板、选集 / 节目单 / 详情 / 音量开着、锁定时都不收控制条。
            guard !Task.isCancelled, !dragging, !pickingRoute,
                  !showEpisodes, !showGuide, !showInfo, !showVolumeSlider, !locked else { return }
            showChrome = false
            showVolumeSlider = false
        }
    }

    private func scheduleResumeHintDismiss() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            model.resumeHint = nil
        }
    }
}

/// 系统 AirPlay 面板：附近电视 / Apple TV 直接选，投屏后控制条仍留在手上。
/// 面板展开 / 收起由 delegate 回报：展开时不收控制条，收起后多等一会儿。
private struct RoutePickerView: UIViewRepresentable {
    var onPresenting: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPresenting: onPresenting)
    }

    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.activeTintColor = .white
        view.prioritizesVideoDevices = true
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {
        view.tintColor = .white
        view.activeTintColor = .white
        view.prioritizesVideoDevices = true
        context.coordinator.onPresenting = onPresenting
    }

    final class Coordinator: NSObject, AVRoutePickerViewDelegate {
        var onPresenting: (Bool) -> Void

        init(onPresenting: @escaping (Bool) -> Void) {
            self.onPresenting = onPresenting
        }

        func routePickerViewWillBeginPresentingRoutes(_ routePickerView: AVRoutePickerView) {
            Task { @MainActor in onPresenting(true) }
        }

        func routePickerViewDidEndPresentingRoutes(_ routePickerView: AVRoutePickerView) {
            Task { @MainActor in onPresenting(false) }
        }
    }
}

/// 播放器的方向控制：进播放器自动横屏，退出回竖屏，右上角也能手动切。
private enum PlayerOrientation {
    static func apply(_ mask: UIInterfaceOrientationMask) {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }) else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { error in
            NSLog("[LumaPlayer] 旋转失败：%@", error.localizedDescription)
        }
    }
}

/// AVPlayerLayer 的 SwiftUI 桥：`VideoFramingMode` 控制等比适应 / 填充，并把图层交给画中画控制器。
private struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer
    let mode: VideoFramingMode
    let onLayer: (AVPlayerLayer) -> Void

    func makeUIView(context: Context) -> PlayerContainerView {
        let view = PlayerContainerView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = mode.gravity
        let layer = view.playerLayer
        DispatchQueue.main.async { onLayer(layer) }
        return view
    }

    func updateUIView(_ view: PlayerContainerView, context: Context) {
        view.playerLayer.player = player
        view.playerLayer.videoGravity = mode.gravity
    }

    final class PlayerContainerView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}

// MARK: - 进度预览取帧

/// 取帧用的片源描述：只有地址与请求头。
/// 这里刻意不用正片的本机中转：`127.0.0.1` 的地址交给第二个播放器 / 取帧器时，
/// 请求能发出去、内容却回不来，item 会永远停在 unknown（模拟器上必现）。
struct MobileScrubSource {
    var url: URL?
    var headers: [String: String] = [:]

    /// 片源要不要绕过 ImageGenerator：HLS、以及没有常见文件扩展名的接口地址都是流式。
    var isStreaming: Bool {
        guard let url, !url.isFileURL else { return false }
        if url.absoluteString.lowercased().contains(".m3u8") { return true }
        return !Self.progressiveExtensions.contains(url.pathExtension.lowercased())
    }

    /// 缓存 / 冷却的键：地址 + 请求头，换片换源都能区分开。
    var identity: String {
        guard let url else { return "asset" }
        let head = headers.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: "&")
        return head.isEmpty ? url.absoluteString : "\(url.absoluteString)#\(head)"
    }

    private static let progressiveExtensions: Set<String> = ["mp4", "mov", "m4v"]
}

/// 拖动进度条时的画面预览：按「片源 + 采样段」缓存，来回滑动不再重复解码。
///
/// 本地文件与直链 MP4 走 `AVAssetImageGenerator`；HLS 这类流式片源改用影子播放器读帧——
/// 网络 HLS 的分片常被命名成 .jpeg，ImageGenerator 要么直接报错，要么一直不回调。
@MainActor
final class MobileScrubFrames {
    static let shared = MobileScrubFrames()

    private var images: [String: UIImage] = [:]
    private var order: [String] = []
    /// 取不到帧的片源：只做 8 秒冷却，不永久拉黑。
    /// 拖动过程中上一次取帧会被取消，取消同样拿不到画面——以前把它记成「不支持」，
    /// 于是第一次拖动之后这条片源就再也不出预览了。
    private var failedAt: [String: Date] = [:]
    private var shadow: MobileScrubShadowPlayer?
    private var shadowKey: String?

    private static let failureCooldown: TimeInterval = 8

    /// 一段距离一帧：和 mac 端同一套密度，短片段 1 秒一帧，长片 10 秒一帧。
    static func sampleInterval(duration: Double) -> Double {
        if duration <= 180 { return 1 }
        if duration <= 600 { return 2 }
        if duration <= 1800 { return 5 }
        return 10
    }

    static func sampleSeconds(_ seconds: Double, duration: Double) -> Double {
        guard duration > 0 else { return 0 }
        let interval = sampleInterval(duration: duration)
        let clamped = max(0, min(duration, seconds))
        return min(duration, floor(clamped / interval) * interval + interval / 2)
    }

    func image(for source: MobileScrubSource,
               asset: AVAsset,
               seconds: Double,
               duration: Double) async -> UIImage? {
        let target = Self.sampleSeconds(seconds, duration: duration)
        let identity = source.identity
        let key = "\(identity)#\(Int((target * 1000).rounded()))"
        if let cached = images[key] { return cached }
        if let at = failedAt[identity], Date().timeIntervalSince(at) < Self.failureCooldown { return nil }

        let frame: UIImage?
        if source.isStreaming {
            frame = await shadowImage(source, at: target)
        } else {
            frame = await generatorImage(asset: asset, at: target)
        }
        // 被取消是拖动中的正常现象，不能算这条片源取不到帧。
        guard !Task.isCancelled else { return nil }
        guard let frame else {
            failedAt[identity] = Date()
            return nil
        }
        failedAt.removeValue(forKey: identity)
        images[key] = frame
        order.append(key)
        // 只留最近 80 帧：一帧 480×270 的位图约 500KB，再多就没必要了。
        while order.count > 80 {
            images[order.removeFirst()] = nil
        }
        return frame
    }

    /// 播放结束 / 换片时把影子播放器放掉，别让它继续占解码器；顺带清掉冷却。
    func stopShadow() {
        shadow?.stop()
        shadow = nil
        shadowKey = nil
        failedAt.removeAll()
    }

    private func generatorImage(asset: AVAsset, at seconds: Double) async -> UIImage? {
        guard seconds.isFinite, seconds >= 0 else { return nil }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 480, height: 270)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 1, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 1, preferredTimescale: 600)
        let time = CMTime(seconds: seconds, preferredTimescale: 600)
        // 限时 2 秒：个别容器上取帧会一直不回调，等它只会让预览迟迟不出来。
        return await withCheckedContinuation { continuation in
            let once = MobileScrubOnce(continuation)
            generator.generateCGImageAsynchronously(for: time) { image, _, _ in
                guard let image else { return once.finish(nil) }
                once.finish(UIImage(cgImage: image))
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                generator.cancelAllCGImageGeneration()
                once.finish(nil)
            }
        }
    }

    private func shadowImage(_ source: MobileScrubSource, at seconds: Double) async -> UIImage? {
        guard source.url != nil else { return nil }
        let identity = source.identity
        if shadowKey != identity {
            shadow?.stop()
            shadow = MobileScrubShadowPlayer(source: source)
            shadowKey = identity
        }
        return await shadow?.image(at: seconds)
    }
}

/// 影子播放器：静音播到目标时间点，再从 `AVPlayerItemVideoOutput` 读一帧。
@MainActor
private final class MobileScrubShadowPlayer {
    private let item: AVPlayerItem
    private let player: AVPlayer
    private let output: AVPlayerItemVideoOutput
    private let context = CIContext(options: [.useSoftwareRenderer: false])

    init?(source: MobileScrubSource) {
        guard let url = source.url else { return nil }
        // 带请求头的片源把头发在资产上：CDN 校验 Referer 时不带就是 403。
        let asset: AVAsset = source.headers.isEmpty
            ? AVURLAsset(url: url)
            : AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": source.headers])

        item = AVPlayerItem(asset: asset)
        output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        player = AVPlayer(playerItem: item)
        player.isMuted = true
        player.actionAtItemEnd = .pause
    }

    func stop() {
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    /// seek 到目标时间点后最多等 6 秒：拿不到就放弃，不阻塞后续拖动。
    func image(at seconds: Double, timeout: TimeInterval = 6) async -> UIImage? {
        let time = CMTime(seconds: seconds, preferredTimescale: 600)
        // 先 play 起来：没起播的 player 不会往 videoOutput 送帧。
        player.play()
        defer { player.pause() }
        // 必须等就绪再 seek：HLS 未就绪就 seek，item 会一直停在 unknown 不往下加载。
        let readyDeadline = Date().addingTimeInterval(8)
        while item.status == .unknown, Date() < readyDeadline, !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        guard item.status != .failed, !Task.isCancelled else { return nil }
        await player.seek(to: time,
                          toleranceBefore: CMTime(seconds: 1, preferredTimescale: 600),
                          toleranceAfter: CMTime(seconds: 1, preferredTimescale: 600))
        guard !Task.isCancelled else { return nil }
        // seek 之后再 play 一次：部分 HLS 在暂停态会停掉拉流。
        player.play()
        if item.outputs.isEmpty { item.add(output) }

        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if Task.isCancelled { return nil }
            if item.status == .failed { return nil }
            let itemTime = player.currentTime()
            if output.hasNewPixelBuffer(forItemTime: itemTime),
               let buffer = output.copyPixelBuffer(forItemTime: itemTime, itemTimeForDisplay: nil),
               let image = makeImage(buffer) {
                return image
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return nil
    }

    private func makeImage(_ buffer: CVPixelBuffer) -> UIImage? {
        let ciImage = CIImage(cvPixelBuffer: buffer)
        guard let cgImage = context.createCGImage(ciImage, from: ciImage.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

/// 保证回调只恢复一次：取帧回调与超时计时器可能先后到达。
private final class MobileScrubOnce: @unchecked Sendable {
    private var continuation: CheckedContinuation<UIImage?, Never>?
    private let lock = NSLock()

    init(_ continuation: CheckedContinuation<UIImage?, Never>) {
        self.continuation = continuation
    }

    func finish(_ image: UIImage?) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: image)
    }
}

/// 播放器里的台标：深色底 + 台标图，没有台标就用台名首字。
/// 不依赖 phoneTheme——播放器是独立窗口，环境里没有页面主题。
private struct TVPlaybackLogo: View {
    let channel: MobileChannel
    var size: CGFloat = 34

    @State private var image: UIImage?

    private var monogram: String {
        let cleaned = channel.name
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "-", with: "")
        return String(cleaned.prefix(2)).uppercased()
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(Color.white.opacity(0.12))
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(size * 0.13)
            } else {
                Text(monogram)
                    .font(.system(size: size * 0.32, weight: .bold))
                    .foregroundStyle(.white.opacity(0.9))
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .padding(size * 0.12)
            }
        }
        .frame(width: size, height: size)
        .overlay {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5)
        }
        .task(id: channel.logo ?? "") {
            guard let logo = channel.logo, !logo.isEmpty else {
                image = nil
                return
            }
            image = await MobileArtworkCache.shared.image(forURL: logo)
        }
    }
}

/// 直播线路记忆：同一个台手动换过线路后，下次直接用它。
/// 按台名归一化存地址：换源 / 清单重建后，只要新清单里还有这条线路就仍然生效。
enum MobileTVLineMemory {
    private static let key = "luma.tv.lineMemory"

    private static func load() -> [String: String] {
        UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
    }

    static func url(for channel: MobileChannel) -> String? {
        let name = TVChannel.normalizedName(channel.name)
        guard !name.isEmpty else { return nil }
        return load()[name]
    }

    static func remember(_ url: String, for channel: MobileChannel) {
        let name = TVChannel.normalizedName(channel.name)
        guard !name.isEmpty, !url.isEmpty else { return }
        var map = load()
        map[name] = url
        UserDefaults.standard.set(map, forKey: key)
    }
}
#endif