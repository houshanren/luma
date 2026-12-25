#if os(iOS)
import Foundation
import LumaDomain

/// 换台预热：频道墙铺出来后，先把常看的前几条主线路握一次手。
/// DNS / TLS / 首个分片提前走完，点开频道时起播更快。
///
/// 只在后台串行跑，失败一律静默——预热是锦上添花，不能影响任何界面状态。
package final class MobileTVChannelPrefetch {
    package static let shared = MobileTVChannelPrefetch()

    private struct Job {
        let url: String
        let headers: [String: String]
    }

    /// 同一地址 20 秒内不重复预热：切分组 / 重建清单时会反复调用 warm。
    private let cooldown: TimeInterval = 20
    private let timeout: TimeInterval = 8

    private let lock = NSLock()
    private var pending: [Job] = []
    private var isRunning = false
    /// 最近一次预热的时间：只存 200 条，超出后整表清空重来。
    private var warmedAt: [String: Date] = [:]

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpMaximumConnectionsPerHost = 1
        return URLSession(configuration: config)
    }()

    private init() {}

    /// 预热前 N 个频道的主线路；`channels` 请按当前频道墙的顺序传进来。
    package func warm(channels: [TVChannel], limit: Int = 6) {
        guard limit > 0 else { return }
        let now = Date()
        lock.lock()
        var jobs: [Job] = []
        var seen = Set<String>()
        for channel in channels.prefix(limit) {
            let url = channel.streamURL
            guard !url.isEmpty, seen.insert(url).inserted else { continue }
            if let last = warmedAt[url], now.timeIntervalSince(last) < cooldown { continue }
            warmedAt[url] = now
            jobs.append(Job(url: url, headers: channel.headers))
        }
        if warmedAt.count > 200 { warmedAt.removeAll(keepingCapacity: true) }
        pending.append(contentsOf: jobs)
        let shouldStart = !isRunning && !pending.isEmpty
        lock.unlock()
        if shouldStart { drain() }
    }

    /// 串行取队头：一条跑完再跑下一条，避免一批预热把手机带宽抢光。
    private func drain() {
        lock.lock()
        guard !isRunning, !pending.isEmpty else {
            isRunning = false
            lock.unlock()
            return
        }
        isRunning = true
        let job = pending.removeFirst()
        lock.unlock()
        Task.detached(priority: .utility) { [weak self] in
            await self?.warmUp(job)
            self?.finishCurrent()
        }
    }

    private func finishCurrent() {
        lock.lock()
        isRunning = false
        lock.unlock()
        drain()
    }

    /// 只读一小段数据就断开：连接、DNS 与首个分片已经走过一遍，起播不再从零开始。
    private func warmUp(_ job: Job) async {
        guard let url = URL(string: job.url),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { return }
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.setValue("bytes=0-65535", forHTTPHeaderField: "Range")
        for (key, value) in job.headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse,
                  (200..<400).contains(http.statusCode) else { return }
            var iterator = bytes.makeAsyncIterator()
            // 读到两个字节即可：拿到首包说明链路已经热了，剩下的不再下载。
            _ = try await iterator.next()
            _ = try await iterator.next()
        } catch {
            // 预热失败不提示、不记录：真播放时会走正常的失败与换线逻辑。
        }
    }
}
#endif