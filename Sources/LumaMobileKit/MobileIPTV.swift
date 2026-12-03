#if os(iOS)
import Foundation
import LumaContentCore
import LumaDomain
import LumaSourceKit

/// 电视直播频道：直接包住共享的 `TVChannel`，这样排序 / EPG / 回看与 mac 用同一套模型。
package struct MobileChannel: Identifiable, Hashable {
    package var tv: TVChannel

    package init(tv: TVChannel) {
        self.tv = tv
    }

    package var id: String { tv.id }
    package var name: String { tv.name }
    package var group: String? { tv.group.isEmpty ? nil : tv.group }
    package var logo: String? { tv.logoURL }
    package var url: String { tv.streamURL }
    package var headers: [String: String] { tv.headers }

    /// 卡片副标题：画质 · 线路数 · 回看点。
    package var subtitle: String {
        var parts: [String] = []
        if let quality = tv.qualityLabel, !quality.isEmpty { parts.append(quality) }
        if tv.lineCount > 1 { parts.append("\(tv.lineCount) 条线路") }
        if tv.catchUpSource?.isEmpty == false { parts.append("可回看 \(tv.effectiveCatchUpDays) 天") }
        return parts.joined(separator: " · ")
    }
}

/// 频道分组：界面按组做吸顶标题。
package struct MobileChannelGroup: Identifiable, Hashable {
    package var name: String
    package var channels: [MobileChannel]
    package var id: String { name }
}

/// 直播源与 mac 共用 `LumaSourceKit/TVPlaylistService`：拉取、解析、地区 / 省份 / 回看推导
/// 只写一份。并线、分组、排序与画质档位在 `LumaDomain/TV/TVChannelWall`，
/// 这里只负责把 `TVChannel` 包成界面要的形状。
package enum MobileIPTVClient {
    package static func channels(for playlist: TVPlaylist) async throws -> [MobileChannel] {
        let snapshot = try await TVPlaylistService.load(for: playlist)
        return snapshot.channels.map { MobileChannel(tv: $0) }
    }

    /// 上次缓存的频道：秒开用，随后再用网络结果替换。
    package static func cachedChannels(for playlist: TVPlaylist) -> [MobileChannel] {
        (TVPlaylistService.cachedSnapshot(for: playlist)?.channels ?? []).map { MobileChannel(tv: $0) }
    }

    /// 多源缓存合并：上次退出时的频道墙布局，打开即复用。
    package static func cachedMerge(playlists: [TVPlaylist],
                            preferred: UUID? = nil,
                            bestQuality: Bool = true) -> [MobileChannel] {
        merge(playlists.map { cachedChannels(for: $0) }.filter { !$0.isEmpty },
              preferred: preferred,
              bestQuality: bestQuality)
    }

    /// 边拉边显示：哪个源先回来就先把它的频道并进墙里，不用等全部源。
    package static func stream(playlists: [TVPlaylist],
                       preferred: UUID? = nil,
                       bestQuality: Bool = true)
        -> AsyncStream<(channels: [MobileChannel], errors: [String])> {
        AsyncStream { continuation in
            let task = Task {
                var lists: [[MobileChannel]] = Array(repeating: [], count: playlists.count)
                var errors: [String] = []
                await withTaskGroup(of: (Int, [MobileChannel]?, String?).self) { group in
                    for (index, playlist) in playlists.enumerated() {
                        group.addTask {
                            do {
                                return (index, try await channels(for: playlist), nil)
                            } catch {
                                return (index, nil, "\(playlist.name)：\(error.localizedDescription)")
                            }
                        }
                    }
                    for await result in group {
                        if Task.isCancelled {
                            group.cancelAll()
                            continuation.finish()
                            return
                        }
                        if let list = result.1 { lists[result.0] = list }
                        if let message = result.2 { errors.append(message) }
                        continuation.yield((merge(lists.filter { !$0.isEmpty },
                                                  preferred: preferred,
                                                  bestQuality: bestQuality),
                                            errors))
                    }
                }
                continuation.finish()
            }
            // 界面换源 / 退出页面时立刻停掉还在跑的拉取，避免旧结果回写到新频道墙。
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// 按 mac 的分组与顺序：央视 → 卫视 → 地方 …，组内按台号 / 省份排序。
    /// 分组与排序在 `TVChannelWall` 里，这里只换成界面要的 `MobileChannelGroup`。
    package static func grouped(_ channels: [MobileChannel]) -> [MobileChannelGroup] {
        TVChannelWall.grouped(channels.map(\.tv)).map { section in
            MobileChannelGroup(name: section.name,
                               channels: section.channels.map { MobileChannel(tv: $0) })
        }
    }

    /// 直播地址经常带请求头（Referer），播放器需要一起带上。
    package static func headers(for channel: MobileChannel) -> [String: String] {
        channel.headers
    }

    /// 按 mac 的频道顺序排：央视 → 中央其他 → 凤凰 → 各省（卫视优先）→ 港澳台 / 海外。
    package static func sorted(_ channels: [MobileChannel]) -> [MobileChannel] {
        TVChannelWall.sorted(channels.map(\.tv)).map { MobileChannel(tv: $0) }
    }

    /// 同名频道并线：规则与 mac 的「最优源」共用 `TVChannelWall.merge`。
    /// - bestQuality：同名不同画质也并成一条并保留画质最高的；
    ///   关闭时只用「本台线路」的顺序，先到的源优先。
    /// - preferred：优选源，同画质时优先采用它的线路。
    package static func merge(_ lists: [[MobileChannel]],
                      preferred: UUID? = nil,
                      bestQuality: Bool = true) -> [MobileChannel] {
        TVChannelWall.merge(lists.map { $0.map(\.tv) },
                            preferred: preferred,
                            bestQuality: bestQuality)
            .map { MobileChannel(tv: $0) }
    }

    /// 源测量：连上拿到第一个字节用了多久。返回毫秒，失败返回 nil。
    package static func probe(urlString: String, headers: [String: String], timeout: TimeInterval = 6) async -> Int? {
        guard let url = URL(string: urlString) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.setValue("bytes=0-4095", forHTTPHeaderField: "Range")
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let start = Date()
        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse,
                  (200..<400).contains(http.statusCode) else { return nil }
            var iterator = bytes.makeAsyncIterator()
            guard try await iterator.next() != nil else { return nil }
            return Int(Date().timeIntervalSince(start) * 1000)
        } catch {
            return nil
        }
    }
}

// MARK: - 节目单

/// XMLTV 节目单：用来排夜航与回看。
/// 台名对齐 / channel id 匹配 / 去重在 `LumaDomain/TV/TVEPGMatching`，与 mac 共用一份。
package enum MobileEPG {
    /// 源声明的节目单地址；没有就 nil（由 `feedURLs` 补公共节目单）。
    package static func epgURL(for playlist: TVPlaylist) -> String? {
        if let value = playlist.epgURLString?.trimmingCharacters(in: .whitespaces), !value.isEmpty {
            return value
        }
        return nil
    }

    /// 一次要拉的节目单：每个源声明的 XMLTV + 公共补充节目单。
    /// 源里常见的 `epg.aptv.app` 之类只覆盖部分频道，或地址本身失效（.gz / 403），
    /// 只拉一份就会出现「明明有节目单却排不出来」；两份合并后按频道各取所长。
    package static func feedURLs(for playlists: [TVPlaylist]) -> [String] {
        var result: [String] = []
        for playlist in playlists {
            guard let url = epgURL(for: playlist), !result.contains(url) else { continue }
            result.append(url)
        }
        let supplement = TVPlaylist.supplementEPGURLString
        if !result.contains(supplement) { result.append(supplement) }
        return result
    }

    /// 多份节目单合并：节目按 id 去重，台名索引按频道累加。
    package static func merge(_ feeds: [TVEPGData]) -> TVEPGData {
        guard feeds.count > 1 else { return feeds.first ?? TVEPGData(programs: [], channelNames: [:]) }
        var programs: [TVEPGProgram] = []
        var names: [String: [String]] = [:]
        var seen = Set<String>()
        for data in feeds {
            for program in data.programs where seen.insert(program.id).inserted {
                programs.append(program)
            }
            for (id, displays) in data.channelNames {
                var merged = names[id] ?? []
                for name in displays where !merged.contains(name) { merged.append(name) }
                names[id] = merged
            }
        }
        programs.sort { $0.start < $1.start }
        return TVEPGData(programs: programs, channelNames: names)
    }

    package static func load(urlString: String) async -> TVEPGData {
        guard let url = URL(string: urlString) else {
            return TVEPGData(programs: [], channelNames: [:])
        }
        do {
            // 公共节目单动辄 9 MB，给足 30 秒；手机在弱网下也能拉完一份。
            let raw = try await MobileHTTP.data(url, headers: [
                "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15",
                "Accept-Encoding": "gzip"
            ], timeout: 30)
            // 有些源直接给 .xml.gz 文件（APTV 的 x-tvg-url 就是），先解压再解析。
            let data = gunzip(raw) ?? raw
            let parsed = XMLTVParser.parse(data) ?? TVEPGData(programs: [], channelNames: [:])
            if !parsed.programs.isEmpty {
                await store(parsed, urlString: urlString)
            }
            return parsed
        } catch {
            return TVEPGData(programs: [], channelNames: [:])
        }
    }

    /// gzip 解压：只处理标准 gzip 头 + raw deflate 的节目单，解不出来就交给调用方退回原文。
    private static func gunzip(_ data: Data) -> Data? {
        guard data.count > 18, data[0] == 0x1F, data[1] == 0x8B else { return nil }
        let flags = data[3]
        var offset = 10
        if flags & 0x04 != 0 { // FEXTRA
            guard data.count > offset + 2 else { return nil }
            let length = Int(data[offset]) | (Int(data[offset + 1]) << 8)
            offset += 2 + length
        }
        for bit in [UInt8(0x08), UInt8(0x10)] where flags & bit != 0 { // FNAME / FCOMMENT
            while offset < data.count, data[offset] != 0 { offset += 1 }
            offset += 1
        }
        if flags & 0x02 != 0 { offset += 2 } // FHCRC
        guard offset < data.count - 8 else { return nil }
        let body = data.subdata(in: offset..<(data.count - 8))
        return (try? (body as NSData).decompressed(using: .zlib)) as Data?
    }

    /// 上次解析好的节目单：XMLTV 动辄几十 MB，解析比网络还慢；
    /// 缓存解析结果后，夜航与回看打开即有节目，网络回来再换新。
    package static func cached(urlString: String) async -> TVEPGData? {
        await cachedSnapshot(urlString: urlString)?.data
    }

    /// 缓存有效期：节目单一般一天更新几次，12 小时足够新。
    package static let cacheMaxAge: TimeInterval = 12 * 3600

    /// 本地快照：节目 + 上次写入时间。
    package struct Snapshot {
        package var data: TVEPGData
        package var savedAt: Date

        package init(data: TVEPGData, savedAt: Date) {
            self.data = data
            self.savedAt = savedAt
        }
    }

    package static func cachedSnapshot(urlString: String) async -> Snapshot? {
        guard let data = await MobileCache.read(.epg, key: cacheKey(urlString)),
              let payload = try? JSONDecoder().decode(CachedEPG.self, from: data) else { return nil }
        return Snapshot(data: TVEPGData(programs: payload.programs, channelNames: payload.channelNames),
                        savedAt: payload.savedAt)
    }

    /// 缓存没过期就直接读本地；过期（或没缓存）才联网，网络失败时退回旧缓存。
    /// 打开节目单不再每次都等一份几十 MB 的 XMLTV。
    package static func refreshIfNeeded(urlString: String,
                                maxAge: TimeInterval = cacheMaxAge) async -> TVEPGData? {
        let snapshot = await cachedSnapshot(urlString: urlString)
        if let snapshot, Date().timeIntervalSince(snapshot.savedAt) < maxAge {
            return snapshot.data
        }
        let fresh = await load(urlString: urlString)
        if !fresh.programs.isEmpty { return fresh }
        return snapshot?.data
    }

    /// 预缓存：启动 App / 进电视页时把各源的节目单刷到本地，
    /// 之后 12 小时内再用到就直接读盘，不再等网络。
    package static func prewarm(playlists: [TVPlaylist]) async {
        let urls = feedURLs(for: playlists)
        guard !urls.isEmpty else { return }
        await withTaskGroup(of: Void.self) { group in
            for url in urls {
                group.addTask {
                    _ = await refreshIfNeeded(urlString: url)
                }
            }
        }
    }

    private static func store(_ data: TVEPGData, urlString: String) async {
        let payload = CachedEPG(programs: data.programs,
                                channelNames: data.channelNames,
                                savedAt: Date())
        guard let encoded = try? JSONEncoder().encode(payload) else { return }
        await MobileCache.write(.epg, key: cacheKey(urlString), data: encoded)
    }

    private static func cacheKey(_ urlString: String) -> String {
        "epg|" + MobileCache.hash(urlString)
    }

    private struct CachedEPG: Codable {
        var programs: [TVEPGProgram]
        var channelNames: [String: [String]]
        var savedAt: Date
    }

    /// 频道对应的节目：`tvg-id` 能对上就只用它，否则按台名与 XMLTV 的 display-name 互相包含。
    /// 同一时段的节目在多份节目单里会重复，按「开始时间 + 时长」去重。
    package static func programs(for channel: TVChannel, in data: TVEPGData) -> [TVEPGProgram] {
        TVEPGMatching.programs(for: channel, in: data)
    }

    /// 频道在节目单里对应的所有 channel id，按可信度排序（实现在 `TVEPGMatching`）。
    package static func channelIDs(for channel: TVChannel, in data: TVEPGData) -> [String] {
        TVEPGMatching.channelIDs(for: channel, in: data)
    }
}
#endif