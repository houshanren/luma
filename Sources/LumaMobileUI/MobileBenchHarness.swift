#if DEBUG
import AVFoundation
import Foundation
import LumaDomain
import LumaSourceKit
import PlaybackCore

/// 真机 / 模拟器播放基准：设了 `LUMA_BENCH_URL` 或 `LUMA_BENCH_JSON` 才启动，平时不影响 App。
///
/// 单条模式：
/// - `LUMA_BENCH_URL`：要测的地址（必填）
/// - `LUMA_BENCH_RELAY=1`：走本机 HLS 中转（和 App 里的播放一致）
/// - `LUMA_BENCH_UA`：请求头 UA（可选）
/// - `LUMA_BENCH_SECONDS`：跑多少秒，默认 30
/// - `LUMA_BENCH_SEEK`：在第 8 秒后拖到比例位置（0~1，可选）
/// - `LUMA_BENCH_STARTUP` / `LUMA_BENCH_BUFFER`：起播 / 稳态前向缓冲秒数
///
/// 批量模式（网络资源的地址带时效 token，必须现取现播，所以按 kind 走真实适配器）：
/// - `LUMA_BENCH_JSON`：源文件路径（相对 App 沙盒或绝对路径）
/// - `LUMA_BENCH_KINDS`：只测这些 kind（逗号分隔）
/// - `LUMA_BENCH_LIMIT`：每源取几条，默认 3
public enum MobileBenchHarness {
    private static var runner: BenchRunner?
    private static var batch: BenchBatch?

    public static func startIfRequested() {
        let env = ProcessInfo.processInfo.environment
        if let json = env["LUMA_BENCH_JSON"], !json.isEmpty {
            let job = BenchBatch(path: json, env: env)
            batch = job
            job.start()
            return
        }
        guard let raw = env["LUMA_BENCH_URL"], !raw.isEmpty,
              let url = URL(string: raw) else { return }
        let bench = BenchRunner(url: url, env: env)
        runner = bench
        bench.start()
    }
}

/// 按源文件批量跑：home → detail → stream → 真实播放一遍。
/// 真机没法像 Mac 那样从命令行传一次性地址，所以这里复用 App 里同一套取流适配器。
private final class BenchBatch {
    private let path: String
    private let limit: Int
    private let seconds: Double
    private let seek: Double?
    private let kinds: Set<String>

    init(path: String, env: [String: String]) {
        self.path = path
        self.limit = Int(env["LUMA_BENCH_LIMIT"] ?? "") ?? 3
        self.seconds = Double(env["LUMA_BENCH_SECONDS"] ?? "") ?? 25
        self.seek = Double(env["LUMA_BENCH_SEEK"] ?? "")
        self.kinds = Set((env["LUMA_BENCH_KINDS"] ?? "")
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
    }

    func start() {
        Task.detached(priority: .userInitiated) { [self] in
            await run()
        }
    }

    private func run() async {
        // 真机上没法给出宿主机的绝对路径：给个裸文件名就从 App 的 Documents 里找。
        var path = self.path
        if !FileManager.default.fileExists(atPath: path),
           let doc = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
               .appendingPathComponent((path as NSString).lastPathComponent).path,
           FileManager.default.fileExists(atPath: doc) {
            path = doc
        }
        guard let data = FileManager.default.contents(atPath: path),
              let sources = SourceTransferJSON.items(CatalogSource.self, from: data) else {
            NSLog("[LumaBench] 读不到源文件：%@", path)
            return
        }
        CatalogTrust.sync(sources: sources)
        for source in sources where kinds.isEmpty || kinds.contains(source.kind.rawValue) {
            guard let provider = CatalogProviders.provider(for: source.kind) else { continue }
            let items = (try? await provider.home(source: source))?.items ?? []
            if items.isEmpty {
                emit(["source": source.kind.rawValue, "fail": "empty_list"])
                continue
            }
            for (offset, item) in items.prefix(limit).enumerated() {
                guard !item.isGallery(in: source) else { continue }
                var row: [String: Any] = ["source": source.kind.rawValue,
                                          "item": "item#\(offset + 1)"]
                do {
                    let detail = try await provider.detail(source: source, itemID: item.id)
                    guard let episode = detail.episodes.first else {
                        row["fail"] = "no_episode"
                        emit(row)
                        continue
                    }
                    let stream = try await provider.stream(source: source, episode: episode)
                    row["hls"] = stream.isHLS
                    row["host"] = stream.url.host ?? "-"
                    let bench = BenchRunner(url: stream.url, headers: stream.headers,
                                            env: ProcessInfo.processInfo.environment,
                                            useRelay: stream.isHLS)
                    let result = await bench.run(seconds: seconds, seek: seek)
                    for (key, value) in result where key != "url" { row[key] = value }
                } catch {
                    row["fail"] = "throw"
                    row["error"] = String(describing: error).prefix(160).description
                }
                emit(row)
            }
        }
        NSLog("[LumaBench] 批量完成")
    }

    private func emit(_ row: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return }
        NSLog("[LumaBench] %@", text)
    }
}

private final class BenchRunner {
    private let original: URL
    private let useRelay: Bool
    private var runSeconds: Double
    private var seekFraction: Double?
    private let startupBuffer: Double
    private let targetBuffer: Double
    private var relay: HLSRelay?
    private let player = AVPlayer()
    private var item: AVPlayerItem?
    private var timer: Timer?
    private let t0 = Date()
    private var readyMs: Double?
    private var firstTickMs: Double?
    private var lastTime = 0.0
    private var stallStart: Date?
    private var stalls: [Double] = []
    private var minAhead = Double.greatestFiniteMagnitude
    private var aheadSamples: [Double] = []
    private var seekTarget: Double?
    private var seekStartedAt: Date?
    private var seekDoneMs: Double?
    private var seekResumeMs: Double?
    private var skipSeekJump = false
    private var upgraded = false
    private var didStartPlay = false
    private var finished = false
    private var debugSecond = -1
    private var statusObservation: NSKeyValueObservation?
    private var continuation: CheckedContinuation<[String: Any], Never>?

    init(url: URL, headers givenHeaders: [String: String] = [:],
         env: [String: String], useRelay: Bool? = nil) {
        self.original = url
        self.useRelay = useRelay ?? (env["LUMA_BENCH_RELAY"] == "1")
        self.runSeconds = Double(env["LUMA_BENCH_SECONDS"] ?? "") ?? 30
        self.seekFraction = Double(env["LUMA_BENCH_SEEK"] ?? "")
        self.startupBuffer = Double(env["LUMA_BENCH_STARTUP"] ?? "") ?? 4
        self.targetBuffer = Double(env["LUMA_BENCH_BUFFER"] ?? "") ?? 16
        var headers = givenHeaders
        if let ua = env["LUMA_BENCH_UA"], !ua.isEmpty { headers["User-Agent"] = ua }
        var playURL = url
        var assetOptions: [String: Any] = [:]
        if useRelay ?? (env["LUMA_BENCH_RELAY"] == "1") {
            let hub = HLSRelay(headers: headers)
            if let local = try? hub.localURL(for: url) {
                relay = hub
                playURL = local
            }
        } else if !headers.isEmpty {
            // 直链 mp4（javgg 这类）：AVPlayer 自己带不上 Referer / Origin，只能走资产选项。
            assetOptions["AVURLAssetHTTPHeaderFieldsKey"] = headers
        }
        player.isMuted = true
        player.automaticallyWaitsToMinimizeStalling = true
        let playerItem = AVPlayerItem(asset: AVURLAsset(url: playURL, options: assetOptions))
        playerItem.preferredForwardBufferDuration = startupBuffer
        player.replaceCurrentItem(with: playerItem)
        item = playerItem
        // 观察必须自己持有：不存下来的话它会立刻释放，回调永远不触发
        // （表现就是 item 已经 readyToPlay、缓冲也在涨，但一直不播）。
        statusObservation = playerItem.observe(\.status, options: [.new, .initial]) { [weak self] observed, _ in
            guard let self else { return }
            if observed.status == .readyToPlay, !self.didStartPlay {
                self.readyMs = self.nowMs()
                self.didStartPlay = true
                self.player.play()
            }
        }
    }

    /// 批量模式用：播一遍并等结果（结束后由 finish 唤醒）。
    func run(seconds: Double, seek: Double?) async -> [String: Any] {
        runSeconds = seconds
        seekFraction = seek
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            // Timer 必须挂在主线程的 run loop 上：批量跑在后台 Task 里，直接 start 计时器不会触发。
            DispatchQueue.main.async { self.start() }
        }
    }

    func start() {
        NSLog("[LumaBench] start %@ relay=%d", original.absoluteString, useRelay ? 1 : 0)
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            self?.step()
        }
    }

    private func nowMs() -> Double { Date().timeIntervalSince(t0) * 1000 }

    private func step() {
        guard !finished, let item else { return }
        if ProcessInfo.processInfo.environment["LUMA_BENCH_DEBUG"] == "1",
           Int(nowMs() / 1000) != debugSecond {
            debugSecond = Int(nowMs() / 1000)
            NSLog("[LumaBench] t=%ds player=%d item=%d ctl=%d reason=%@ time=%.2f",
                  debugSecond, player.status.rawValue, item.status.rawValue,
                  player.timeControlStatus.rawValue,
                  player.reasonForWaitingToPlay?.rawValue ?? "-",
                  item.currentTime().seconds)
        }
        let t = item.currentTime().seconds
        if let target = seekTarget, t.isFinite, t > target - 5, t < target + 15 {
            if seekDoneMs == nil {
                seekDoneMs = Date().timeIntervalSince(seekStartedAt ?? Date()) * 1000
            }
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
            if !upgraded, firstTickMs != nil, targetBuffer > startupBuffer {
                upgraded = true
                item.preferredForwardBufferDuration = targetBuffer
            }
            lastTime = t
            if seekDoneMs != nil, seekResumeMs == nil { seekResumeMs = nowMs() }
            if seekTarget == nil, let began = stallStart {
                stalls.append(Date().timeIntervalSince(began))
                stallStart = nil
            }
        } else if didStartPlay, seekTarget == nil, t >= 0,
                  player.timeControlStatus == .waitingToPlayAtSpecifiedRate, stallStart == nil {
            stallStart = Date()
        }
        if let range = item.loadedTimeRanges.last?.timeRangeValue,
           range.start.seconds.isFinite, range.duration.seconds.isFinite {
            let end = range.start.seconds + range.duration.seconds
            let ahead = end - (t.isFinite ? t : 0)
            if ahead.isFinite, ahead >= 0 {
                aheadSamples.append(ahead)
                minAhead = min(minAhead, ahead)
            }
        }
        if let fraction = seekFraction, seekTarget == nil, seekDoneMs == nil,
           readyMs != nil, t > 8, item.duration.seconds.isFinite, item.duration.seconds > 20 {
            let target = item.duration.seconds * fraction
            seekTarget = target
            seekStartedAt = Date()
            player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                        toleranceBefore: CMTime(seconds: 0.1, preferredTimescale: 600),
                        toleranceAfter: CMTime(seconds: 0.1, preferredTimescale: 600))
        }
        if nowMs() >= runSeconds * 1000 { finish() }
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        timer?.invalidate()
        timer = nil
        if let began = stallStart { stalls.append(Date().timeIntervalSince(began)) }
        let payload: [String: Any] = [
            "url": original.absoluteString,
            "relay": useRelay,
            "readyMs": readyMs.map { Int($0) } ?? -1,
            "firstTickMs": firstTickMs.map { Int($0) } ?? -1,
            "seekResumeMs": seekResumeMs.map { Int($0) } ?? seekDoneMs.map { Int($0) } ?? -1,
            "stallCount": stalls.count,
            "stallTotalMs": Int(stalls.reduce(0, +) * 1000),
            "minAheadSec": (minAhead.isFinite && minAhead < 1_000_000) ? (minAhead * 10).rounded() / 10 : -1,
            "avgAheadSec": aheadSamples.isEmpty ? -1 : ((aheadSamples.reduce(0, +) / Double(aheadSamples.count)) * 10).rounded() / 10,
            "durationSec": (item?.duration.seconds.isFinite == true && item!.duration.seconds < 1e9) ? Int(item!.duration.seconds) : -1
        ]
        if let data = try? JSONSerialization.data(withJSONObject: payload),
           let text = String(data: data, encoding: .utf8) {
            NSLog("[LumaBench] result %@", text)
        }
        player.pause()
        player.replaceCurrentItem(with: nil)
        statusObservation?.invalidate()
        statusObservation = nil
        relay?.stop()
        relay = nil
        continuation?.resume(returning: payload)
        continuation = nil
    }
}
#endif