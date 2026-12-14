import Foundation
import LumaContentCore
import LumaDomain

/// 央视官方回看（CNTV VOD）。
///
/// 只认 `catchup-source` 会漏掉央视 1–17 / 5+：这些台在源里没有回看模板，
/// 但央视自己提供「按节目查回放」。做法与 Android TV 的 `TvCatchUp.kt` 一致：
/// 1. `api.cntv.cn/epg/epginfo` 按「频道 + 日期」取央视节目单，只有带 `vid` 的档才有回放；
/// 2. `vdn.apps.cntv.cn/api/getHttpVideoInfo.do?pid=<vid>` 换成官方 HLS 地址；
/// 3. 播放这条地址要带 Referer / UA，否则分片回 `NoSuchKey`（黑屏）。
///
/// 放在 `LumaSourceKit`：macOS / iPhone / iPad 共用同一份判断与解析。
/// 边界：`canCatchUp` 只认「已经拉过当天央视节目单」的结果，没拉过就是不可回看——
/// 各端在打开节目单 / 回看页时先调 `vodStarts` 预热，避免界面上亮一堆点进去没片的「可回看」。
package enum TVCNTVCatchUp {

    private static let epgEndpoint = "https://api.cntv.cn/epg/epginfo?serviceId=tvcctv"
    private static let videoEndpoint = "https://vdn.apps.cntv.cn/api/getHttpVideoInfo.do?pid="

    /// 一天里的央视节目：`st` 是开播的 Unix 秒，`vid` 为空表示这档没有官方回放。
    private struct DayProgram {
        var start: Int
        var vid: String
    }

    // MARK: - 判定

    /// 频道对应的央视参数：`cctv1` … `cctv17` / `cctv5plus`；不是央视返回 nil。
    package static func channelKey(name: String, tvgID: String?) -> String? {
        let raw = "\(tvgID ?? "") \(name)".uppercased()
        // 4K / 8K 是另一套信号，央视频道表里没有。
        if raw.range(of: #"CCTV[-_ ]?(4K|8K)"#, options: .regularExpression) != nil { return nil }
        // 5+ 必须先匹配，否则会被当成 5。
        if raw.range(of: #"CCTV[-_ ]?5\+|CCTV5PLUS|体育赛事"#, options: .regularExpression) != nil {
            return "cctv5plus"
        }
        guard let match = raw.range(of: #"CCTV[-_ ]?(\d{1,2})(?![0-9])"#, options: .regularExpression) else {
            return nil
        }
        let digits = raw[match]
            .split(whereSeparator: { !$0.isNumber })
            .first
            .map(String.init) ?? ""
        guard let number = Int(digits) else { return nil }
        // 央视接口里这两台不用数字：9 = cctvjilu（纪录）、14 = cctvchild（少儿）。
        // 传 cctv9 / cctv14 会拿到空节目表或直接 params error。
        switch number {
        case 9: return "cctvjilu"
        case 14: return "cctvchild"
        case 1...17: return "cctv\(number)"
        default: return nil
        }
    }

    /// 这个频道是不是央视（可能具备官方回看）。
    package static func supports(_ channel: TVChannel) -> Bool {
        channelKey(name: channel.name, tvgID: channel.tvgID) != nil
    }

    /// 这档节目现在能不能回看：源声明了回看模板，或央视官方回看里确实有这档的 `vid`。
    /// UI 上的「可回看」角标、双击动作、回看按钮都走这一处。
    package static func canCatchUp(channel: TVChannel,
                                  program: TVEPGProgram,
                                  now: Date = Date()) -> Bool {
        guard program.end <= now else { return false }
        if !(channel.catchUpSource ?? "").isEmpty { return true }
        guard supports(channel) else { return false }
        // 央视 VOD 一般留 7 天，这里与源声明的回看窗口（缺省 3 天）保持一致。
        guard program.start >= now.addingTimeInterval(-Double(channel.effectiveCatchUpDays) * 86_400) else {
            return false
        }
        guard let key = channelKey(name: channel.name, tvgID: channel.tvgID),
              let starts = cachedVodStarts(channelKey: key, day: program.start) else { return false }
        return starts.contains(Int(program.start.timeIntervalSince1970))
    }

    /// 某天确实有官方回放的节目开播时间（Unix 秒）。没拉过这一天返回 nil。
    package static func cachedVodStarts(channelKey: String, day: Date) -> Set<Int>? {
        cache.vodStarts(dayKey(channelKey, day))
    }

    /// 央视 VOD 有防盗链：清单能直连，但 `.ts` 分段不带 Referer 会回 `NoSuchKey`（黑屏）。
    package static func headers() -> [String: String] {
        [
            "Referer": "https://tv.cctv.com/",
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 "
                + "(KHTML, like Gecko) Version/17.0 Safari/605.1.15",
        ]
    }

    // MARK: - 预热与解析

    /// 预热某频道某天的官方回看清单；返回该天有回放的节目开播秒。
    /// 同一天只请求一次，重复调用直接命中内存缓存。
    @discardableResult
    package static func vodStarts(channelKey: String, day: Date) async -> Set<Int> {
        let key = dayKey(channelKey, day)
        if let cached = cache.vodStarts(key) { return cached }
        await dayPrograms(channelKey: channelKey, cacheKey: key, day: dayToken(day))
        return cache.vodStarts(key) ?? []
    }

    /// 取某档节目的官方回看地址；没有 vid 或接口失败返回 nil。
    package static func resolveURL(channelKey: String, start: Date) async -> String? {
        let key = dayKey(channelKey, start)
        let programs = await dayPrograms(channelKey: channelKey, cacheKey: key, day: dayToken(start))
        guard !programs.isEmpty else { return nil }
        let startSeconds = Int(start.timeIntervalSince1970)
        // 两套节目单的起始时间一般完全对齐；个别节目差几分钟，给 10 分钟容差。
        guard let match = programs
            .filter({ !$0.vid.isEmpty && $0.start > 0 })
            .min(by: { abs($0.start - startSeconds) < abs($1.start - startSeconds) }),
              abs(match.start - startSeconds) <= 600,
              let url = await videoURL(vid: match.vid)
        else { return nil }
        return url
    }

    /// 某天央视节目单（带 vid）。同一天重复查只请求一次。
    @discardableResult
    private static func dayPrograms(channelKey: String, cacheKey: String, day: String) async -> [DayProgram] {
        if let cached = cache.programs(cacheKey) { return cached }
        guard let text = try? await fetch("\(epgEndpoint)&c=\(channelKey)&d=\(day)"),
              let data = text.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let channel = root[channelKey] as? [String: Any],
              let list = channel["program"] as? [[String: Any]]
        else { return cache.programs(cacheKey) ?? [] }
        let programs: [DayProgram] = list.compactMap { item in
            guard let start = seconds(item["st"]), let vid = item["vid"] as? String else { return nil }
            return DayProgram(start: start, vid: vid)
        }
        // 即使一条 vid 都没有也要记住「这天查过了」，否则界面会反复重试。
        cache.storePrograms(programs, for: cacheKey)
        return programs
    }

    /// `vid` → 官方 HLS 地址。接口里的 `hls_enc_url` 是打散的码流，第三方播放器解出来花屏，
    /// 真正能播的是未加密的 `hls_url`（官方最高 640×360，850 那档要直接换地址）。
    private static func videoURL(vid: String) async -> String? {
        if let cached = cache.url(vid) { return cached }
        guard let text = try? await fetch(videoEndpoint + vid),
              let data = text.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["ack"] as? String) == "yes",
              let plain = root["hls_url"] as? String, !plain.isEmpty
        else { return nil }
        let url = highVariant(plain)
        cache.storeURL(url, for: vid)
        return url
    }

    /// `…/asp/hls/main/<…>/main.m3u8` → `…/asp/hls/850/<…>/850.m3u8`。
    private static func highVariant(_ url: String) -> String {
        guard url.contains("/hls/main/"), url.contains("/main.m3u8") else { return url }
        return url
            .replacingOccurrences(of: "/hls/main/", with: "/hls/850/")
            .replacingOccurrences(of: "/main.m3u8", with: "/850.m3u8")
    }

    private static func fetch(_ urlString: String) async throws -> String {
        guard let url = URL(string: urlString) else {
            throw SourceError.parse("央视回看地址无效")
        }
        let response = try await HTTPSourceTransport.shared.send(
            HTTPTransportRequest(url: url, timeout: 8),
            profile: .luma,
            retryPolicy: HTTPRetryPolicy(maxRetries: 1, baseDelay: 0.5)
        )
        return response.text ?? ""
    }

    /// `st` 有时是数字、有时是字符串。
    private static func seconds(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        if let text = value as? String { return Int(text) }
        return nil
    }

    /// 缓存键里用「北京时间的自然日」，与央视接口的日期参数一致。
    private static func dayKey(_ channelKey: String, _ date: Date) -> String {
        "\(channelKey)|\(dayToken(date))"
    }

    private static func dayToken(_ date: Date) -> String {
        dayFormatter.string(from: date)
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyyMMdd"
        return formatter
    }()

    // MARK: - 缓存

    private static let cache = Cache()

    /// 节目单与 vid 地址都不大，内存里留一份就够；进程退出即失效。
    /// 用锁而不是 actor：`canCatchUp` 要在 SwiftUI 的 body 里同步读缓存。
    private final class Cache: @unchecked Sendable {
        private let lock = NSLock()
        private var programs: [String: [DayProgram]] = [:]
        private var urls: [String: String] = [:]

        func programs(_ key: String) -> [DayProgram]? {
            lock.lock()
            defer { lock.unlock() }
            return programs[key]
        }

        func storePrograms(_ value: [DayProgram], for key: String) {
            lock.lock()
            programs[key] = value
            lock.unlock()
        }

        func vodStarts(_ key: String) -> Set<Int>? {
            lock.lock()
            defer { lock.unlock() }
            guard let list = programs[key] else { return nil }
            return Set(list.filter { !$0.vid.isEmpty }.map(\.start))
        }

        func url(_ vid: String) -> String? {
            lock.lock()
            defer { lock.unlock() }
            return urls[vid]
        }

        func storeURL(_ value: String, for vid: String) {
            lock.lock()
            urls[vid] = value
            lock.unlock()
        }
    }
}