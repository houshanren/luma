import Foundation
import Observation
import PlaybackCore
import LumaLiveSubtitle

/// 直播字幕的会话状态：谁在听、听出了什么、什么时候撤掉。
///
/// 字幕不跟播放器时间轴：直播没有可对比的进度条，起播缓冲还会让音频整体滞后。
/// 所以这里只保留最近十几条，界面按「这条什么时候识别出来」决定要不要上屏。
@MainActor
@Observable
final class LiveSubtitleController {
    enum State: Equatable {
        case off
        case preparing
        case running
        case failed(String)
    }

    private(set) var state: State = .off
    /// 最近的几条字幕（按到达顺序），只为界面取用与排查，不长期累积。
    private(set) var recent: [LiveSubtitleCue] = []

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var engine: LiveSubtitleEngine?
    @ObservationIgnored private var relay: HLSRelay?
    /// 最近一条字幕到达的时间：上屏新鲜度按它算，不按音频时间轴算。
    /// 直播起播要缓冲十几秒，按音频时间会比墙钟整段落后，导致明明识别出来了却不显示。
    @ObservationIgnored private var lastCueAt: Date?

    var isOn: Bool {
        switch state {
        case .preparing, .running: return true
        case .off, .failed: return false
        }
    }

    /// 播什么就听什么：任何直播频道都可以开自动字幕。
    func supports(_ channel: TVChannel) -> Bool {
        LiveSubtitleAssets.isReady
    }

    func toggle(_ channel: TVChannel, streamURL: URL) {
        if isOn {
            stop()
        } else {
            start(channel, streamURL: streamURL)
        }
    }

    func start(_ channel: TVChannel, streamURL: URL) {
        stop()
        guard LiveSubtitleAssets.isReady,
              let ffmpeg = LiveSubtitleAssets.ffmpeg,
              let whisper = LiveSubtitleAssets.whisperModel,
              let opus = LiveSubtitleAssets.opusDirectory else {
            state = .failed(LiveSubtitleAssets.missingHint)
            return
        }

        state = .preparing
        recent = []
        lastCueAt = nil
        let headers = channel.headers
        // 中文台只做识别；其余频道按英文识别后再译成中文。
        let needsTranslation = channel.region != .mainland
        let language = needsTranslation ? "en" : "zh"
        NSLog("LumaSubtitle: start %@ %@", channel.name, streamURL.absoluteString)

        task = Task { [weak self] in
            do {
                // 模型加载要一两秒，放后台，别把播放画面卡住。
                let prepared = try await Task.detached { () -> (WhisperASR, OpusMT?) in
                    let asr = try WhisperASR(modelPath: whisper, useGPU: true)
                    let mt = needsTranslation ? try OpusMT(directory: opus) : nil
                    return (asr, mt)
                }.value
                guard let self, !Task.isCancelled else { return }

                // 走本机中转：内置 ffmpeg 的 TLS 栈读不动大部分 CDN 的分片。
                let relay = HLSRelay(headers: headers)
                self.relay = relay
                let local = try relay.localURL(for: streamURL)
                // 识别只要音轨，不需要高清：固定到码率最低的子列表。
                // 否则 ffmpeg 默认挑 1080p，分片几 MB，经中转下载比实时还慢，永远出不了声。
                let input = await LiveSubtitleEngine.lowestBitrateVariant(of: local, headers: headers)

                let engine = LiveSubtitleEngine(ffmpeg: ffmpeg,
                                                streamURL: input.absoluteString,
                                                language: language,
                                                asr: prepared.0,
                                                translator: prepared.1)
                self.engine = engine
                self.state = .running
                NSLog("LumaSubtitle: running %@", input.absoluteString)

                for await cue in engine.cues() {
                    guard !Task.isCancelled else { return }
                    self.recent.append(cue)
                    self.lastCueAt = Date()
                    NSLog("LumaSubtitle: cue %.1f-%.1f %@", cue.start, cue.end, cue.display)
                    if self.recent.count > 12 {
                        self.recent.removeFirst(self.recent.count - 12)
                    }
                }
                guard !Task.isCancelled else { return }
                self.finish(.failed("直播流已断开"))
            } catch {
                guard let self, !Task.isCancelled else { return }
                NSLog("LumaSubtitle: 启动失败 %@", error.localizedDescription)
                self.finish(.failed(error.localizedDescription))
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        engine?.stop()
        engine = nil
        relay?.stop()
        relay = nil
        state = .off
        recent = []
        lastCueAt = nil
    }

    /// 现在该显示的字幕：最后一条还没过期的。
    func currentCue(now: Date = Date()) -> LiveSubtitleCue? {
        guard state == .running, let cue = recent.last, let at = lastCueAt else { return nil }
        // 按「这条什么时候识别出来」算新鲜度：每 5 秒一块，留 8 秒余量，
        // 上一条一直挂到新的一条顶上来；直播停住超过 8 秒就自动撤掉。
        return now.timeIntervalSince(at) <= 8 ? cue : nil
    }

    private func finish(_ state: State) {
        task = nil
        engine?.stop()
        engine = nil
        relay?.stop()
        relay = nil
        recent = []
        lastCueAt = nil
        self.state = state
    }
}