import AppKit
import AVFoundation
import Foundation
import LumaDomain
import LumaSourceKit
import PlaybackCore

/// Mac 端播放基准：在「拾光」App 进程里用真实的取流适配器 + 本机中转 + AVPlayer 播一遍。
///
/// 为什么要放在 App 里而不是命令行：网络资源的播放地址带有时效 token（javgg 的
/// `v-acctoken`、madou 的 JWT），只能现取现播；而且这里跑的就是用户点开时的那条
/// `HLSRelay` + `AVPlayer` 路径，不是另写一套。
///
/// 只有设了 `LUMA_PLAY_BENCH` 才启动，平时完全不参与：
/// - `LUMA_PLAY_BENCH`：源文件路径（`StreamSource/Luma-网络资源.json`）
/// - `LUMA_PLAY_BENCH_KINDS`：只测这些 kind（逗号分隔）
/// - `LUMA_PLAY_BENCH_LIMIT`：每源取几条，默认 10
/// - `LUMA_PLAY_BENCH_SECONDS`：每条播多少秒，默认 25
/// - `LUMA_PLAY_BENCH_SEEK`：播到第 8 秒后拖到该比例（0~1，可选）
/// - `LUMA_PLAY_BENCH_OUT`：结果 JSON 路径，默认 `/tmp/luma_play_bench.json`
/// - `LUMA_PLAY_BENCH_QUIT=1`：跑完退出 App
enum PlaybackBenchHarness {
    /// NSLog 在重定向到文件时不一定会落盘（被统一日志接管），基准结果直接写文件更可靠。
    private static let logURL: URL = {
        let path = ProcessInfo.processInfo.environment["LUMA_PLAY_BENCH_LOG"]
            ?? "/tmp/luma_play_bench.log"
        FileManager.default.createFile(atPath: path, contents: nil)
        return URL(fileURLWithPath: path)
    }()

    private static let logHandle: FileHandle? = try? FileHandle(forWritingTo: logURL)

    private static func log(_ text: String) {
        NSLog("%@", text)
        guard let data = (text + "\n").data(using: .utf8) else { return }
        logHandle?.seekToEndOfFile()
        logHandle?.write(data)
    }

    static func startIfRequested() {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["LUMA_PLAY_BENCH"], !path.isEmpty else { return }
        let out = env["LUMA_PLAY_BENCH_OUT"] ?? "/tmp/luma_play_bench.json"
        let limit = Int(env["LUMA_PLAY_BENCH_LIMIT"] ?? "") ?? 10
        let seconds = Double(env["LUMA_PLAY_BENCH_SECONDS"] ?? "") ?? 25
        let seek = Double(env["LUMA_PLAY_BENCH_SEEK"] ?? "")
        let kinds = Set((env["LUMA_PLAY_BENCH_KINDS"] ?? "")
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
        Task.detached(priority: .userInitiated) {
            await run(path: path, out: out, limit: limit, seconds: seconds,
                      seek: seek, kinds: kinds)
            log("[PlayBench] 完成，结果写入 \(out)")
            if env["LUMA_PLAY_BENCH_QUIT"] == "1" {
                await MainActor.run { NSApp.terminate(nil) }
            }
        }
    }

    private static func run(path: String, out: String, limit: Int, seconds: Double,
                            seek: Double?, kinds: Set<String>) async {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let sources = SourceTransferJSON.items(CatalogSource.self, from: data) else {
            log("[PlayBench] 读不到源文件：\(path)")
            return
        }
        CatalogTrust.sync(sources: sources)
        var rows: [[String: Any]] = []
        for source in sources where kinds.isEmpty || kinds.contains(source.kind.rawValue) {
            guard let provider = CatalogProviders.provider(for: source.kind) else { continue }
            let items = (try? await provider.home(source: source))?.items ?? []
            for (offset, item) in items.prefix(limit).enumerated() {
                guard !item.isGallery(in: source) else { continue }
                var row: [String: Any] = ["source": source.kind.rawValue,
                                          "item": "item#\(offset + 1)"]
                do {
                    let detail = try await provider.detail(source: source, itemID: item.id)
                    guard let episode = detail.episodes.first else {
                        row["fail"] = "no_episode"
                        rows.append(row)
                        continue
                    }
                    let stream = try await provider.stream(source: source, episode: episode)
                    row["hls"] = stream.isHLS
                    row["host"] = stream.url.host ?? "-"
                    let result = await PlayProbe(stream: stream, seconds: seconds,
                                                 seek: seek).run()
                    for (key, value) in result { row[key] = value }
                } catch {
                    row["fail"] = "throw"
                    row["error"] = String(describing: error).prefix(160).description
                }
                rows.append(row)
                log("[PlayBench] \(source.kind.rawValue) / item#\(offset + 1) → \(row["fail"] ?? "ok")")
            }
        }
        if let payload = try? JSONSerialization.data(withJSONObject: rows,
                                                     options: [.prettyPrinted, .withoutEscapingSlashes]) {
            try? payload.write(to: URL(fileURLWithPath: out))
        }
    }
}

/// 一次真实播放：和中转走同一条路，用 AVPlayerLayer 的 `isReadyForDisplay` 记首帧。
@MainActor
private final class PlayProbe {
    private let stream: CatalogStream
    private let seconds: Double
    private let seekFraction: Double?
    private let player = AVPlayer()
    private var item: AVPlayerItem?
    private var relay: HLSRelay?
    private var layer: AVPlayerLayer?
    private var window: NSWindow?
    private var timer: Timer?
    private let t0 = Date()
    private var readyMs: Double?
    private var firstFrameMs: Double?
    private var lastTime = 0.0
    private var firstTickMs: Double?
    private var stallStart: Date?
    private var stalls: [Double] = []
    private var aheadSamples: [Double] = []
    private var minAhead = Double.greatestFiniteMagnitude
    private var seekTarget: Double?
    private var seekStartedAt: Date?
    private var seekResumeMs: Double?
    private var skipSeekJump = false
    private var didStart = false
    private var finished = false
    private var observations: [NSKeyValueObservation] = []
    private var continuation: CheckedContinuation<[String: Any], Never>?

    init(stream: CatalogStream, seconds: Double, seek: Double?) {
        self.stream = stream
        self.seconds = seconds
        self.seekFraction = seek
    }

    func run() async -> [String: Any] {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            start()
        }
        // 兜底：窗口关闭 / 任务取消时也要收尾。
        if !finished { finish() }
        return result
    }

    private var result: [String: Any] = [:]

    private func nowMs() -> Double { Date().timeIntervalSince(t0) * 1000 }

    private func start() {
        var headers = stream.headers
        if headers["User-Agent"] == nil {
            headers["User-Agent"] = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) " +
                "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
        }
        var playURL = stream.url
        var options: [String: Any] = [:]
        // 和 `VideoPlayerModel.load` 完全一致：只有远端 m3u8 才套本机中转。
        if stream.isHLS {
            let hub = HLSRelay(headers: headers)
            if let local = try? hub.localURL(for: stream.url) {
                relay = hub
                playURL = local
            } else {
                hub.stop()
                options["AVURLAssetHTTPHeaderFieldsKey"] = headers
            }
        } else {
            options["AVURLAssetHTTPHeaderFieldsKey"] = headers
        }

        let playerItem = AVPlayerItem(asset: AVURLAsset(url: playURL, options: options))
        playerItem.preferredForwardBufferDuration = 4
        player.automaticallyWaitsToMinimizeStalling = true
        player.isMuted = true
        player.replaceCurrentItem(with: playerItem)
        item = playerItem

        // 离屏窗口 + AVPlayerLayer：只有这样才会有真实解码出画，
        // 首帧时间才是用户看到的那个数，而不是「时间轴开始走」。
        let layer = AVPlayerLayer(player: player)
        layer.frame = CGRect(x: 0, y: 0, width: 640, height: 360)
        let window = NSWindow(contentRect: layer.frame,
                              styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.contentView = NSView(frame: layer.frame)
        window.contentView?.layer = layer
        window.orderBack(nil)
        self.layer = layer
        self.window = window

        observations.append(playerItem.observe(\.status, options: [.new, .initial]) { [weak self] observed, _ in
            guard let self, observed.status == .readyToPlay, !self.didStart else { return }
            self.readyMs = self.nowMs()
            self.didStart = true
            self.player.play()
            // 起播后再把前向缓冲提到 16 秒（和 App 的缓冲档位一致）。
            observed.preferredForwardBufferDuration = 16
        })
        observations.append(layer.observe(\.isReadyForDisplay, options: [.new]) { [weak self] observed, _ in
            guard let self, observed.isReadyForDisplay, self.firstFrameMs == nil else { return }
            self.firstFrameMs = self.nowMs()
        })

        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.step() }
        }
    }

    private func step() {
        guard !finished, let item else { return }
        let t = item.currentTime().seconds
        if let target = seekTarget, t.isFinite, t > target - 5, t < target + 15 {
            if seekResumeMs == nil { seekResumeMs = nowMs() }
            seekTarget = nil
            seekStartedAt = nil
            skipSeekJump = true
        }
        let advancing = t.isFinite && t > lastTime + 0.02 && !skipSeekJump
        if skipSeekJump {
            lastTime = t
            skipSeekJump = false
        } else if advancing {
            if firstTickMs == nil, t > 0.01 { firstTickMs = nowMs() }
            lastTime = t
            if let began = stallStart {
                stalls.append(Date().timeIntervalSince(began))
                stallStart = nil
            }
        } else if didStart, seekTarget == nil, t >= 0,
                  player.timeControlStatus == .waitingToPlayAtSpecifiedRate, stallStart == nil {
            stallStart = Date()
        }
        if let range = item.loadedTimeRanges.last?.timeRangeValue,
           range.start.seconds.isFinite, range.duration.seconds.isFinite {
            let ahead = range.start.seconds + range.duration.seconds - (t.isFinite ? t : 0)
            if ahead.isFinite, ahead >= 0 {
                aheadSamples.append(ahead)
                minAhead = min(minAhead, ahead)
            }
        }
        if let fraction = seekFraction, seekTarget == nil, seekResumeMs == nil,
           readyMs != nil, t > 8, item.duration.seconds.isFinite, item.duration.seconds > 20 {
            let target = item.duration.seconds * fraction
            seekTarget = target
            seekStartedAt = Date()
            player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                        toleranceBefore: CMTime(seconds: 0.2, preferredTimescale: 600),
                        toleranceAfter: CMTime(seconds: 0.2, preferredTimescale: 600))
        }
        if nowMs() >= seconds * 1000 { finish() }
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        timer?.invalidate()
        timer = nil
        if let began = stallStart { stalls.append(Date().timeIntervalSince(began)) }
        let duration = item?.duration.seconds ?? 0
        result = [
            "hls": stream.isHLS,
            "relay": relay != nil,
            "readyMs": readyMs.map { Int($0) } ?? -1,
            "firstFrameMs": firstFrameMs.map { Int($0) } ?? -1,
            "firstTickMs": firstTickMs.map { Int($0) } ?? -1,
            "seekResumeMs": seekResumeMs.map { Int($0) } ?? -1,
            "stallCount": stalls.count,
            "stallTotalMs": Int(stalls.reduce(0, +) * 1000),
            "minAheadSec": (minAhead.isFinite && minAhead < 1_000_000)
                ? (minAhead * 10).rounded() / 10 : -1,
            "avgAheadSec": aheadSamples.isEmpty ? -1
                : ((aheadSamples.reduce(0, +) / Double(aheadSamples.count)) * 10).rounded() / 10,
            "durationSec": duration.isFinite && duration < 1e9 ? Int(duration) : -1
        ]
        player.pause()
        player.replaceCurrentItem(with: nil)
        layer?.removeFromSuperlayer()
        window?.orderOut(nil)
        relay?.stop()
        relay = nil
        observations.removeAll()
        continuation?.resume(returning: result)
        continuation = nil
    }
}