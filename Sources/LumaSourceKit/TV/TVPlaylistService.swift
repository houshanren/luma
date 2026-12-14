import Foundation
import LumaContentCore
import LumaDomain

/// 一次 M3U 拉取的结果：频道 + 列表头部声明的 EPG 地址。
package struct TVPlaylistSnapshot {
    package var channels: [TVChannel]
    package var epgURLString: String?

    package init(channels: [TVChannel], epgURLString: String?) {
        self.channels = channels
        self.epgURLString = epgURLString
    }
}

/// 网络电视的加载层：读 M3U → 解析 → 每个频道挑一条最高画质线路。
///
/// 放在 `LumaSourceKit` 而不是各端 App：拉取、解析、分组、地区 / 省份 / 回看字段的推导
/// 只该有一份。macOS 与 iPhone / iPad 都调用这里，避免同一份业务逻辑两端各写一遍后各自腐化。
/// 全程走 `HTTPSourceTransport`，UA / 超时 / 重试与其它源一致。
package enum TVPlaylistService {

    package static func load(for playlist: TVPlaylist) async throws -> TVPlaylistSnapshot {
        let text = try await loadText(for: playlist)
        let snapshot = try snapshot(from: text, playlist: playlist)
        storeText(text, for: playlist)
        return snapshot
    }

    /// 上次成功拉到的播放列表：用来先把频道墙铺出来，再去后台换新。
    /// 缓存放在 Caches 下，系统清缓存时随之丢弃，不影响正确性。
    package static func cachedSnapshot(for playlist: TVPlaylist) -> TVPlaylistSnapshot? {
        guard let text = cachedText(for: playlist) else { return nil }
        return try? snapshot(from: text, playlist: playlist)
    }

    package static func snapshot(from text: String, playlist: TVPlaylist) throws -> TVPlaylistSnapshot {
        let entries = M3UPlaylist.parse(text)
        guard !entries.isEmpty else {
            throw SourceError.parse("播放列表里没有可用频道")
        }

        let channels = M3UPlaylist.bestChannels(from: entries).map { candidate in
            let group = TVGrouping.display(candidate.groupTitle)
            let displayName = TVChannelNames.chinese(name: candidate.name,
                                                     key: candidate.key)
            // 大陆列表里额外标出省份，供频道墙按省份聚合；其他地区留空。
            let province = playlist.region == .mainland
                ? TVProvinces.province(for: displayName, key: candidate.key)
                : nil
            // 不同地区的列表可能收录同一频道：id 带列表前缀，保留各自地区的收录。
            return TVChannel(id: "\(playlist.id.uuidString)#\(candidate.key)",
                             name: displayName,
                             group: TVGrouping.refine(group,
                                                      name: candidate.name,
                                                      region: playlist.region),
                             logoURL: candidate.entry.logoURL,
                             streamURL: candidate.entry.url,
                             headers: candidate.entry.headers,
                             isHLS: candidate.entry.isHLS,
                             qualityLabel: candidate.qualityLabel,
                             playlistID: playlist.id,
                             region: playlist.region,
                             province: province,
                             tvgID: candidate.entry.tvgID,
                             catchUpSource: catchupTemplate(candidate.entry.catchUpSource,
                                                            base: candidate.entry.url),
                             catchUpDays: candidate.entry.catchUpDays,
                             lineCount: candidate.lineCount,
                             alternateStreamURLs: candidate.alternateEntries.map(\.url),
                             channelNumber: candidate.entry.channelNumber,
                             epgShiftMinutes: candidate.entry.epgShiftMinutes)
        }
        return TVPlaylistSnapshot(channels: channels,
                                  epgURLString: absoluteURL(epgURL(in: text),
                                                            base: playlist.urlString))
    }

    /// 拉取播放列表文本：分享包内嵌的直接用文本；本地导入的读图库副本；网络地址走统一传输层。
    static func loadText(for playlist: TVPlaylist) async throws -> String {
        if let inline = playlist.inlinePlaylist,
           !inline.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return inline
        }
        let address = playlist.urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: address), url.isFileURL {
            return try readLocalPlaylist(at: url)
        }
        // 少数本地路径带空格或中文，`URL(string:)` 解析不出来，按文件路径再试一次。
        if address.hasPrefix("/") && !address.lowercased().hasPrefix("http") {
            return try readLocalPlaylist(at: URL(fileURLWithPath: address))
        }
        guard let url = URL(string: address) else {
            throw SourceError.parse("播放列表地址无效：\(playlist.urlString)")
        }
        // `inline://…` 这类只是分享包的占位地址：真正的 M3U 文本应该内嵌在源里。
        // 缺文本时 URLSession 只会报一句 unsupported URL，这里换成能照着做的提示。
        let scheme = url.scheme?.lowercased() ?? ""
        guard scheme == "http" || scheme == "https" else {
            throw SourceError.parse("「\(playlist.name)」没有播放列表文本（\(address)）。"
                + "在 Mac 上重新导入一次分享包，或在本机重新导入。")
        }
        let response = try await HTTPSourceTransport.shared.send(
            HTTPTransportRequest(url: url, timeout: 25),
            profile: .luma,
            retryPolicy: HTTPRetryPolicy(maxRetries: 1, baseDelay: 0.5)
        )
        guard let text = response.text else {
            throw SourceError.parse("播放列表不是文本格式")
        }
        return text
    }

    static func readLocalPlaylist(at url: URL) throws -> String {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw SourceError.parse("读取本地播放列表失败：\(error.localizedDescription)")
        }
        if let text = String(data: data, encoding: .utf8) { return text }
        // 部分国内列表仍是 GBK 系编码，退一步按 Latin1 读出，至少能解析出地址。
        if let text = String(data: data, encoding: .isoLatin1) { return text }
        throw SourceError.parse("播放列表不是文本格式")
    }

    /// M3U 头部常见写法：`#EXTM3U url-tvg="https://…xml"` 或 `x-tvg-url="…"`。
    static func epgURL(in text: String) -> String? {
        let head = String(text.prefix(16_384))
        for key in ["url-tvg", "x-tvg-url"] {
            guard let range = head.range(of: "\(key)=\"", options: .caseInsensitive) else {
                continue
            }
            let rest = head[range.upperBound...]
            guard let end = rest.firstIndex(of: "\"") else { continue }
            let value = String(rest[..<end])
                .split(separator: ",")
                .first
                .map(String.init)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let value, !value.isEmpty { return value }
        }
        return nil
    }

    /// 回看模板：`?playseek=…` 这类查询串要拼在原地址之后，不能按 URL 相对解析，
    /// 否则会把 `id=fhzw` 这类已有查询参数丢掉。
    static func catchupTemplate(_ raw: String?, base: String) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        if raw.hasPrefix("?") {
            let query = String(raw.dropFirst())
            return base.contains("?") ? base + "&" + query : base + "?" + query
        }
        return absoluteURL(raw, base: base)
    }

    static func absoluteURL(_ raw: String?, base: String) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        if raw.lowercased().hasPrefix("http://") || raw.lowercased().hasPrefix("https://") {
            return raw
        }
        guard let baseURL = URL(string: base),
              let resolved = URL(string: raw, relativeTo: baseURL)?.absoluteURL else {
            return raw
        }
        return resolved.absoluteString
    }

    // MARK: - 播放列表文本缓存

    /// 解析一份 1～3 MB 的 M3U 只要几毫秒，真正慢的是网络；
    /// 所以缓存原始文本，下次进来先解析旧文本把频道墙铺出来，再去换新。
    private static func cacheDirectory() -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Luma/TVPlaylists", isDirectory: true)
    }

    private static func cacheFile(for playlist: TVPlaylist) -> URL {
        var value = 5381
        let seed = "\(playlist.id.uuidString)|\(playlist.urlString)|\(playlist.inlinePlaylist?.count ?? 0)"
        for scalar in seed.unicodeScalars {
            value = ((value << 5) &+ value) &+ Int(scalar.value)
        }
        let suffix = String(UInt64(bitPattern: Int64(value)), radix: 16)
        return cacheDirectory()
            .appendingPathComponent("\(playlist.id.uuidString)-\(suffix).m3u")
    }

    static func cachedText(for playlist: TVPlaylist) -> String? {
        guard playlist.inlinePlaylist?.isEmpty ?? true else { return nil }
        return try? String(contentsOf: cacheFile(for: playlist), encoding: .utf8)
    }

    static func storeText(_ text: String, for playlist: TVPlaylist) {
        guard playlist.inlinePlaylist?.isEmpty ?? true else { return }
        let url = cacheFile(for: playlist)
        try? FileManager.default.createDirectory(at: cacheDirectory(),
                                                 withIntermediateDirectories: true)
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }

    /// 清空全部播放列表缓存（设置里的「缓存与清理」用）。
    package static func clearCache() {
        try? FileManager.default.removeItem(at: cacheDirectory())
    }
}