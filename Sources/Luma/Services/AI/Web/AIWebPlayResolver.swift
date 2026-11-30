import Foundation
import LumaAI

/// 站点页 → 可播放直链。
///
/// - 小红书笔记页：SSR 的 `window.__INITIAL_STATE__` 里有
///   `note.noteDetailMap[].note.video.media.stream.h264[].masterUrl`，可以直接交给播放器。
/// - 抖音 / 快手 / B 站等：页面被 JS 反爬或需要签名，不内置逆向；
///   由用户自建的解析服务（`AIConfig.webResolveEndpoint`）返回 `play_url` / `url`。
enum AIWebPlayResolver {
    struct Resolution: Sendable {
        let url: String
        let platform: String
        /// `xiaohongshu`（内置解析）或 `service`（用户自建服务）。
        let via: String
    }

    /// 解析一个站点页；拿不到直链就返回 nil，调用方继续保持「不能直接播」的诚实说法。
    static func resolve(_ raw: String, endpoint: String?) async -> Resolution? {
        if isXiaohongshuNote(raw), let url = await xiaohongshuPlayback(raw) {
            return Resolution(url: url, platform: "xiaohongshu", via: "xiaohongshu")
        }
        guard let endpoint = endpoint?.trimmingCharacters(in: .whitespacesAndNewlines),
              !endpoint.isEmpty,
              let url = await serviceResolve(endpoint, page: raw) else { return nil }
        return Resolution(url: url,
                          platform: AIWebMediaClassifier.platform(of: raw) ?? "web",
                          via: "service")
    }

    /// 批量把小红书笔记结果换成直链；其他结果原样返回。
    static func resolvingNotes(_ items: [AIWebSearchItem], limit: Int) async -> [AIWebSearchItem] {
        let indices = items.indices.filter {
            AIWebMediaClassifier.platform(of: items[$0].url) == "xiaohongshu"
                && !AIWebMediaClassifier.isDirectPlayable(items[$0].url)
        }.prefix(max(0, limit))
        guard !indices.isEmpty else { return items }

        var resolved: [Int: String] = [:]
        await withTaskGroup(of: (Int, String?).self) { group in
            for index in indices {
                let raw = items[index].url
                group.addTask { (index, await xiaohongshuPlayback(raw)) }
            }
            for await (index, value) in group {
                if let value { resolved[index] = value }
            }
        }
        guard !resolved.isEmpty else { return items }

        return items.enumerated().map { index, item in
            guard let value = resolved[index] else { return item }
            var copy = item
            copy.pageURL = item.pageURL ?? item.url
            copy.url = value
            copy.provider = "xiaohongshu"
            copy.snippet = item.snippet.isEmpty ? "可直链播放" : item.snippet + " · 可直链播放"
            return copy
        }
    }

    // MARK: - 小红书

    static func isXiaohongshuNote(_ raw: String) -> Bool {
        guard let url = URL(string: raw), let host = url.host?.lowercased() else { return false }
        guard host == "xiaohongshu.com" || host.hasSuffix(".xiaohongshu.com") else { return false }
        return url.path.hasPrefix("/explore/") || url.path.hasPrefix("/discovery/item/")
    }

    /// 读笔记页 SSR 数据，取 h264 / h265 / av1 的第一个文件地址。
    private static func xiaohongshuPlayback(_ raw: String) async -> String? {
        guard let url = URL(string: raw) else { return nil }
        let html: String
        do {
            html = try await AIWebSearch.fetch(url: url,
                                               accept: "text/html,application/xhtml+xml;q=0.9,*/*;q=0.8",
                                               referer: "https://www.xiaohongshu.com/")
        } catch {
            return nil
        }
        guard let state = initialJSON(html),
              let noteRoot = state["note"] as? [String: Any],
              let map = noteRoot["noteDetailMap"] as? [String: Any] else { return nil }

        for value in map.values {
            guard let entry = value as? [String: Any] else { continue }
            let note = (entry["note"] as? [String: Any]) ?? entry
            guard let video = note["video"] as? [String: Any] else { continue }
            for container in ["media", "mediaV2"] {
                guard let media = video[container] as? [String: Any],
                      let stream = media["stream"] as? [String: Any] else { continue }
                for codec in ["h264", "h265", "av1", "h266"] {
                    guard let list = stream[codec] as? [[String: Any]] else { continue }
                    for item in list {
                        if let url = playableCandidate(item["masterUrl"] as? String) { return url }
                        if let backups = item["backupUrls"] as? [String] {
                            for backup in backups {
                                if let url = playableCandidate(backup) { return url }
                            }
                        }
                        if let url = playableCandidate(item["url"] as? String) { return url }
                    }
                }
            }
        }
        return nil
    }

    /// `xhscdn` 的 CDN 同时支持 https；升级协议避免 ATS 拦截。
    private static func playableCandidate(_ raw: String?) -> String? {
        guard var value = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        if value.hasPrefix("http://") {
            value = "https://" + value.dropFirst("http://".count)
        }
        guard AIURLGuard.validate(value).url != nil,
              AIWebMediaClassifier.isDirectPlayable(value) else { return nil }
        return value
    }

    /// `window.__INITIAL_STATE__ = {...}`；页面里还有 `undefined`，解析前替换成 null。
    private static func initialJSON(_ html: String) -> [String: Any]? {
        guard let regex = try? NSRegularExpression(
            pattern: #"(?s)window\.__INITIAL_STATE__\s*=\s*(\{.*?\})\s*</script>"#
        ) else { return nil }
        let range = NSRange(html.startIndex..., in: html)
        guard let match = regex.firstMatch(in: html, range: range),
              match.numberOfRanges == 2,
              let valueRange = Range(match.range(at: 1), in: html) else { return nil }
        let raw = String(html[valueRange]).replacingOccurrences(of: "undefined", with: "null")
        guard let data = raw.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return object
    }

    // MARK: - 自建解析服务

    /// 约定：`GET <endpoint>?url=<站点页>`，返回 JSON，取第一个可用的直链字段。
    /// 也支持把 `{url}` 占位符写在 endpoint 里。
    private static func serviceResolve(_ endpoint: String, page: String) async -> String? {
        let encodedPage = page.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? page
        var text = endpoint
        if text.contains("{url}") {
            text = text.replacingOccurrences(of: "{url}", with: encodedPage)
        } else {
            let separator = text.contains("?") ? "&" : "?"
            text += separator + "url=" + encodedPage
        }
        guard let target = URL(string: text),
              AIURLGuard.validate(target.absoluteString).url != nil else {
            return nil
        }
        let body: String
        do {
            body = try await AIWebSearch.fetch(url: target,
                                               accept: "application/json,text/plain,*/*")
        } catch {
            return nil
        }
        guard let data = body.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        for candidate in playableFields(in: root) {
            if let value = playableCandidate(candidate) { return value }
        }
        return nil
    }

    /// 常见返回结构：`play_url` / `url` / `video_url`，或包在 `data` / `result` 里。
    private static func playableFields(in root: [String: Any], depth: Int = 0) -> [String] {
        guard depth < 3 else { return [] }
        var values: [String] = []
        for key in ["play_url", "playUrl", "video_url", "videoUrl", "url", "mp4", "masterUrl"] {
            if let value = root[key] as? String { values.append(value) }
        }
        for key in ["data", "result", "video"] {
            if let nested = root[key] as? [String: Any] {
                values.append(contentsOf: playableFields(in: nested, depth: depth + 1))
            }
        }
        return values
    }
}
