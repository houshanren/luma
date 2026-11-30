import Foundation
import CoreFoundation
import LumaAI

/// 一条外部检索结果：网页、可直接播放的视频地址、可直接理解的图片地址，
/// 或抖音 / B 站等站点的视频页面。
struct AIWebSearchItem: Sendable {
    enum Kind: String, Sendable {
        case page
        case image
        case video
    }

    var kind: Kind
    var title: String
    var url: String
    var snippet: String
    var provider: String
    var thumbnail: String?
    var pageURL: String?

    init(kind: Kind,
         title: String,
         url: String,
         snippet: String,
         provider: String,
         thumbnail: String? = nil,
         pageURL: String? = nil) {
        self.kind = kind
        self.title = title
        self.url = url
        self.snippet = snippet
        self.provider = provider
        self.thumbnail = thumbnail
        self.pageURL = pageURL
    }
}

enum AIWebSearchError: LocalizedError {
    case emptyQuery
    case rejected(String)
    case network(String)
    case noResults(String)

    var errorDescription: String? {
        switch self {
        case .emptyQuery: return "联网检索需要 query"
        case .rejected(let message): return message
        case .network(let message): return "联网检索失败：\(message)"
        case .noResults(let message): return "没有检索到结果：\(message)"
        }
    }
}

/// 内置联网检索：面向国内网络，优先 360 / 百度 / 搜狗，Bing 与 DuckDuckGo 只作兜底。
/// 图片走 360 / 百度图片接口；视频走 B 站公开搜索接口、抖音 / 快手公开热榜，
/// 小红书笔记会顺带解析出直链；站点页拿不到直链时如实标注不可直接播放。
/// 只抓公网 http(s)，每一跳都过 `AIURLGuard`；不执行脚本、不发送图库内容。
enum AIWebSearch {
    /// - Parameters:
    ///   - query: 关键词
    ///   - site: 可选站点限定，例如 `douyin.com` / `bilibili.com` / 图床域名
    ///   - media: page / image / video 的集合
    static func search(query: String,
                       site: String? = nil,
                       media: Set<String>,
                       limit: Int) async throws -> [AIWebSearchItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw AIWebSearchError.emptyQuery }
        let capped = min(50, max(1, limit))
        let wanted = media.isEmpty ? Set(["page"]) : media
        var siteFilter = site?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // 用户直接说「抖音 / 快手 / 小红书 / B 站」时自动收窄到对应站点，
        // 否则国内搜索会把同名内容混在一起。
        if siteFilter.isEmpty, let inferred = AIWebMediaClassifier.inferredSite(from: trimmed) {
            siteFilter = inferred
        }
        let scoped = siteFilter.isEmpty ? trimmed : "\(trimmed) site:\(siteFilter)"
        var items: [AIWebSearchItem] = []
        var seen = Set<String>()
        var errors: [String] = []

        func append(_ list: [AIWebSearchItem]) {
            for item in list {
                guard items.count < capped else { return }
                let key = item.kind.rawValue + "|" + item.url
                guard seen.insert(key).inserted else { continue }
                items.append(item)
            }
        }

        // 国内搜索先跑；一个类别失败不影响其他类别。
        if wanted.contains("page") {
            do {
                append(try await pageSearch(query: scoped, limit: capped))
            } catch {
                errors.append(error.localizedDescription)
            }
        }
        if wanted.contains("image") {
            do {
                append(try await imageSearch(query: scoped, limit: capped))
            } catch {
                errors.append(error.localizedDescription)
            }
        }
        if wanted.contains("video") {
            do {
                append(try await videoSearch(query: trimmed,
                                             site: siteFilter,
                                             limit: capped))
            } catch {
                errors.append(error.localizedDescription)
            }
        }
        if items.isEmpty {
            throw AIWebSearchError.noResults(errors.isEmpty ? "「\(trimmed)」" : errors.joined(separator: "；"))
        }
        return items
    }

    // MARK: - 网页

    private static func pageSearch(query: String, limit: Int) async throws -> [AIWebSearchItem] {
        var errors: [String] = []
        for provider in ["360", "baidu", "sogou", "bing", "duckduckgo"] {
            do {
                let html = try await fetch(url: try pageURL(provider: provider, query: query, limit: limit),
                                           accept: provider == "bing"
                                            ? "application/rss+xml,application/xml,text/xml,*/*"
                                            : "text/html,application/xhtml+xml;q=0.9,*/*;q=0.8")
                var items: [AIWebSearchItem]
                if provider == "bing" {
                    items = parseBingRSS(html, limit: limit)
                } else if provider == "duckduckgo" {
                    items = parseDuckDuckGo(html, limit: limit)
                } else {
                    items = parseH3Page(provider: provider, html: html, limit: limit)
                }
                items = await resolvingOpaque(items, limit: min(limit, 8))
                if !items.isEmpty {
                    return Array(items.prefix(limit))
                }
                errors.append("\(provider) 无结果")
            } catch {
                errors.append("\(provider)：\(error.localizedDescription)")
            }
        }
        throw AIWebSearchError.network(errors.joined(separator: "；"))
    }

    private static func pageURL(provider: String, query: String, limit: Int) throws -> URL {
        var components: URLComponents
        switch provider {
        case "baidu":
            components = URLComponents(string: "https://www.baidu.com/s")!
        case "360":
            components = URLComponents(string: "https://www.so.com/s")!
        case "sogou":
            components = URLComponents(string: "https://www.sogou.com/web")!
        case "duckduckgo":
            components = URLComponents(string: "https://html.duckduckgo.com/html/")!
        default:
            components = URLComponents(string: "https://cn.bing.com/search")!
        }
        switch provider {
        case "baidu":
            components.queryItems = [
                URLQueryItem(name: "wd", value: query),
                URLQueryItem(name: "ie", value: "utf-8"),
                URLQueryItem(name: "rn", value: String(min(limit, 50)))
            ]
        case "360":
            components.queryItems = [
                URLQueryItem(name: "q", value: query),
                URLQueryItem(name: "src", value: "srp"),
                URLQueryItem(name: "pn", value: "1")
            ]
        case "sogou":
            components.queryItems = [URLQueryItem(name: "query", value: query)]
        case "bing":
            components.queryItems = [
                URLQueryItem(name: "q", value: query),
                URLQueryItem(name: "format", value: "rss"),
                URLQueryItem(name: "count", value: String(limit)),
                URLQueryItem(name: "setlang", value: "zh-Hans"),
                URLQueryItem(name: "cc", value: "CN")
            ]
        default:
            components.queryItems = [URLQueryItem(name: "q", value: query)]
        }
        guard let url = components.url else { throw AIWebSearchError.network("检索地址不合法") }
        return url
    }

    /// 百度 / 360 / 搜狗的结果页都有一组 `<h3>` 标题，只是 class 不同。
    private static func parseH3Page(provider: String,
                                    html: String,
                                    limit: Int) -> [AIWebSearchItem] {
        let h3Pattern: String
        switch provider {
        case "baidu": h3Pattern = #"(?is)<h3[^>]*class="[^"]*\bt\b[^"]*"[^>]*>(.*?)</h3>"#
        case "sogou": h3Pattern = #"(?is)<h3[^>]*class="[^"]*vr-title[^"]*"[^>]*>(.*?)</h3>"#
        default: h3Pattern = #"(?is)<h3[^>]*class="[^"]*res-title[^"]*"[^>]*>(.*?)</h3>"#
        }
        guard let regex = try? NSRegularExpression(pattern: h3Pattern) else { return [] }
        let ns = html as NSString
        var items: [AIWebSearchItem] = []
        for match in regex.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            guard items.count < limit, match.numberOfRanges > 1 else { continue }
            let block = ns.substring(with: match.range(at: 1))
            guard let anchor = firstAnchor(in: block) else { continue }
            var url = anchor.href
            if provider == "baidu", let real = nearbyRealURL(in: ns, before: match.range.location) {
                url = real
            }
            if url.hasPrefix("//") { url = "https:" + url }
            if url.hasPrefix("/") {
                let base = provider == "sogou" ? "https://www.sogou.com" : "https://www.so.com"
                url = base + url
            }
            url = AIHTMLText.decodeEntities(url)
            guard AIURLGuard.validate(url).url != nil else { continue }
            let title = AIHTMLText.decodeEntities(
                AIHTMLText.plainText(from: anchor.title)
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }
            let snippet = nearbySnippet(in: ns, after: NSMaxRange(match.range))
            let kind = classify(url)
            items.append(AIWebSearchItem(kind: kind,
                                         title: title,
                                         url: url,
                                         snippet: snippet,
                                         provider: provider,
                                         pageURL: url))
        }
        return Array(items.prefix(limit))
    }

    private static func firstAnchor(in block: String) -> (href: String, title: String)? {
        guard let regex = try? NSRegularExpression(
            pattern: #"(?is)<a[^>]+href="([^"]+)"[^>]*>(.*?)</a>"#
        ) else { return nil }
        let range = NSRange(block.startIndex..., in: block)
        guard let match = regex.firstMatch(in: block, range: range),
              match.numberOfRanges == 3,
              let hrefRange = Range(match.range(at: 1), in: block),
              let titleRange = Range(match.range(at: 2), in: block) else { return nil }
        return (String(block[hrefRange]), String(block[titleRange]))
    }

    /// 百度结果块的 `mu="真实地址"` 在标题附近，取最近的这一个。
    private static func nearbyRealURL(in text: NSString, before location: Int) -> String? {
        let start = max(0, location - 2500)
        let window = text.substring(with: NSRange(location: start, length: location - start))
        guard let regex = try? NSRegularExpression(pattern: #"mu="([^"]+)""#) else { return nil }
        let range = NSRange(window.startIndex..., in: window)
        guard let match = regex.matches(in: window, range: range).last,
              match.numberOfRanges == 2,
              let valueRange = Range(match.range(at: 1), in: window) else { return nil }
        let value = AIHTMLText.decodeEntities(String(window[valueRange]))
        return AIURLGuard.validate(value).url == nil ? nil : value
    }

    private static func nearbySnippet(in text: NSString, after location: Int) -> String {
        let end = min(text.length, location + 1800)
        guard end > location else { return "" }
        let window = text.substring(with: NSRange(location: location, length: end - location))
        let patterns = [
            #"(?is)<(?:div|p|span)[^>]*class="[^"]*(?:c-abstract|res-desc|str_info|text-lightgray|fz-mid|content-right)[^"]*"[^>]*>(.*?)</(?:div|p|span)>"#,
            #"(?is)<p[^>]*>(.*?)</p>"#
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(window.startIndex..., in: window)
            guard let match = regex.firstMatch(in: window, range: range),
                  match.numberOfRanges == 2,
                  let valueRange = Range(match.range(at: 1), in: window) else { continue }
            let plain = AIHTMLText.plainText(from: String(window[valueRange]))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !plain.isEmpty { return String(plain.prefix(240)) }
        }
        return ""
    }

    private static func parseBingRSS(_ xml: String, limit: Int) -> [AIWebSearchItem] {
        itemBlocks(in: xml).prefix(limit).compactMap { block in
            let title = element("title", in: block)
            let link = element("link", in: block)
            guard !title.isEmpty, !link.isEmpty,
                  AIURLGuard.validate(link).url != nil else { return nil }
            let snippet = AIHTMLText.plainText(from: element("description", in: block))
            return AIWebSearchItem(kind: classify(link) == .video ? .video : .page,
                                   title: title,
                                   url: link,
                                   snippet: String(snippet.prefix(300)),
                                   provider: "bing",
                                   pageURL: link)
        }
    }

    private static func parseDuckDuckGo(_ html: String, limit: Int) -> [AIWebSearchItem] {
        guard let regex = try? NSRegularExpression(
            pattern: "(?is)<a[^>]*class=\"[^\"]*result__a[^\"]*\"[^>]*href=\"([^\"]+)\"[^>]*>(.*?)</a>"
        ) else { return [] }
        let range = NSRange(html.startIndex..., in: html)
        var results: [AIWebSearchItem] = []
        for match in regex.matches(in: html, range: range) {
            guard results.count < limit, match.numberOfRanges == 3,
                  let hrefRange = Range(match.range(at: 1), in: html),
                  let textRange = Range(match.range(at: 2), in: html) else { continue }
            let href = String(html[hrefRange])
            let title = AIHTMLText.decodeEntities(
                AIHTMLText.plainText(from: String(html[textRange]))
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = resolveDuckDuckGoLink(href),
                  AIURLGuard.validate(url).url != nil else { continue }
            results.append(AIWebSearchItem(kind: classify(url),
                                           title: title.isEmpty ? url : title,
                                           url: url,
                                           snippet: "",
                                           provider: "duckduckgo",
                                           pageURL: url))
        }
        return results
    }

    private static func resolveDuckDuckGoLink(_ raw: String) -> String? {
        let text = raw.hasPrefix("//") ? "https:" + raw : raw
        guard let components = URLComponents(string: text),
              let target = components.queryItems?.first(where: { $0.name == "uddg" })?.value else {
            return text
        }
        return target
    }

    private static func itemBlocks(in xml: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: "(?is)<item\\b[^>]*>(.*?)</item>") else {
            return []
        }
        let range = NSRange(xml.startIndex..., in: xml)
        return regex.matches(in: xml, range: range).compactMap { match in
            guard match.numberOfRanges == 2, let valueRange = Range(match.range(at: 1), in: xml) else {
                return nil
            }
            return String(xml[valueRange])
        }
    }

    private static func element(_ name: String, in block: String) -> String {
        guard let regex = try? NSRegularExpression(
            pattern: "(?is)<\(name)\\b[^>]*>(.*?)</\(name)>"
        ) else { return "" }
        let range = NSRange(block.startIndex..., in: block)
        guard let match = regex.firstMatch(in: block, range: range),
              match.numberOfRanges == 2,
              let valueRange = Range(match.range(at: 1), in: block) else { return "" }
        var value = String(block[valueRange])
        value = value.replacingOccurrences(of: "<![CDATA[", with: "")
            .replacingOccurrences(of: "]]>", with: "")
        return AIHTMLText.decodeEntities(value).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - 图片

    private static func imageSearch(query: String, limit: Int) async throws -> [AIWebSearchItem] {
        var errors: [String] = []
        do {
            let items = try await so360Images(query: query, limit: limit)
            if !items.isEmpty { return items }
        } catch {
            errors.append("360 图片：\(error.localizedDescription)")
        }
        do {
            let items = try await baiduImages(query: query, limit: limit)
            if !items.isEmpty { return items }
        } catch {
            errors.append("百度图片：\(error.localizedDescription)")
        }
        do {
            let items = try await bingMedia(query: query, kind: .image, limit: limit)
            if !items.isEmpty { return items }
        } catch {
            errors.append("Bing 图片：\(error.localizedDescription)")
        }
        throw AIWebSearchError.network(errors.joined(separator: "；"))
    }

    /// 360 图片接口：返回 `list[].img / thumb / title / link`，无需签名。
    private static func so360Images(query: String, limit: Int) async throws -> [AIWebSearchItem] {
        var components = URLComponents(string: "https://image.so.com/j")!
        components.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "pn", value: "0"),
            URLQueryItem(name: "rn", value: String(min(limit, 50))),
            URLQueryItem(name: "src", value: "srp")
        ]
        guard let url = components.url else { throw AIWebSearchError.network("图片检索地址不合法") }
        let text = try await fetch(url: url, accept: "application/json,text/plain,*/*")
        guard let data = text.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["list"] as? [[String: Any]] else {
            throw AIWebSearchError.network("360 图片返回无法解析")
        }
        return list.compactMap { item -> AIWebSearchItem? in
            let image = (item["img"] as? String)
                ?? (item["thumb_bak"] as? String)
                ?? (item["thumb"] as? String)
                ?? (item["link"] as? String)
            guard let image, AIURLGuard.validate(image).url != nil,
                  classify(image) == .image else { return nil }
            let title = AIHTMLText.plainText(from: (item["title"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let page = item["link"] as? String
            return AIWebSearchItem(kind: .image,
                                   title: title.isEmpty ? (URL(string: image)?.host ?? "图片") : title,
                                   url: image,
                                   snippet: (item["source"] as? String) ?? "",
                                   provider: "360",
                                   thumbnail: item["thumb"] as? String,
                                   pageURL: page.flatMap { AIURLGuard.validate($0).url == nil ? nil : $0 })
        }
    }

    /// 百度图片接口：部分网络会触发安全验证，失败就交给下一个源。
    private static func baiduImages(query: String, limit: Int) async throws -> [AIWebSearchItem] {
        var components = URLComponents(string: "https://image.baidu.com/search/acjson")!
        components.queryItems = [
            URLQueryItem(name: "tn", value: "resultjson_com"),
            URLQueryItem(name: "ipn", value: "rj"),
            URLQueryItem(name: "ct", value: "201326592"),
            URLQueryItem(name: "word", value: query),
            URLQueryItem(name: "pn", value: "0"),
            URLQueryItem(name: "rn", value: String(min(limit, 30))),
            URLQueryItem(name: "gsm", value: "1e")
        ]
        guard let url = components.url else { throw AIWebSearchError.network("图片检索地址不合法") }
        let text = try await fetch(url: url, accept: "application/json,text/plain,*/*")
        guard let data = text.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AIWebSearchError.network("百度图片返回无法解析")
        }
        if let flag = root["antiFlag"] as? Int, flag == 1 {
            throw AIWebSearchError.rejected("百度图片触发安全验证")
        }
        guard let list = root["data"] as? [[String: Any]] else {
            throw AIWebSearchError.network("百度图片没有结果列表")
        }
        return list.compactMap { item -> AIWebSearchItem? in
            let image = (item["middleURL"] as? String)
                ?? (item["thumbURL"] as? String)
                ?? (item["hoverURL"] as? String)
            guard let image, AIURLGuard.validate(image).url != nil else { return nil }
            let rawTitle = (item["fromPageTitleEnc"] as? String) ?? ""
            let title = AIHTMLText.decodeEntities(
                AIHTMLText.plainText(from: rawTitle)
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            return AIWebSearchItem(kind: .image,
                                   title: title.isEmpty ? (URL(string: image)?.host ?? "图片") : title,
                                   url: image,
                                   snippet: (item["fromURLHost"] as? String) ?? "",
                                   provider: "baidu",
                                   thumbnail: item["thumbURL"] as? String)
        }
    }

    // MARK: - 视频

    private static func videoSearch(query: String,
                                    site: String,
                                    limit: Int) async throws -> [AIWebSearchItem] {
        var items: [AIWebSearchItem] = []
        var errors: [String] = []

        // 抖音：视频页 / 分享页已由 JS 反爬接管，拿不到 play_addr；
        // 只有热榜接口是公开的，所以给「热榜条目 + 站点页」，由浏览器打开。
        if site.contains("douyin") {
            if let hot = try? await douyinHotSearch(query: query, limit: limit), !hot.isEmpty {
                items.append(contentsOf: hot)
            } else {
                errors.append("抖音热榜无匹配")
            }
        }

        // 快手：视频详情接口要登录 / 验证码，只有热榜 GraphQL 是公开的。
        if site.contains("kuaishou") {
            if let hot = try? await kuaishouHotRank(query: query, limit: limit), !hot.isEmpty {
                items.append(contentsOf: hot)
            } else {
                errors.append("快手热榜无匹配")
            }
        }

        if site.isEmpty || site.contains("bilibili") {
            if let bilibili = try? await bilibiliSearch(query: query, limit: limit), !bilibili.isEmpty {
                items.append(contentsOf: bilibili)
            } else {
                errors.append("B 站无结果")
            }
        }

        if items.count < limit, let bing = try? await bingMedia(query: query,
                                                                kind: .video,
                                                                limit: limit - items.count) {
            items.append(contentsOf: bing)
        }

        // 抖音 / 快手 / 小红书等没有公开搜索接口：用网页搜索 + 视频站点识别兜底。
        // 指定站点时把 site: 一起带上，避免混入其他平台。
        let pageQuery = site.isEmpty ? "\(query) 视频" : "\(query) 视频 site:\(site)"
        if items.count < limit, let pages = try? await pageSearch(query: pageQuery,
                                                                  limit: limit * 2) {
            items.append(contentsOf: pages.filter { $0.kind == .video })
        }

        // 小红书笔记页的 SSR 里有签名直链；能解析的换成直链，解析不了保留页面。
        if items.contains(where: { AIWebMediaClassifier.platform(of: $0.url) == "xiaohongshu" }) {
            items = await AIWebPlayResolver.resolvingNotes(items, limit: min(4, limit))
        }

        var seen = Set<String>()
        let unique = items.filter { seen.insert($0.url).inserted }
        guard !unique.isEmpty else {
            throw AIWebSearchError.noResults(errors.joined(separator: "；"))
        }
        return Array(unique.prefix(limit))
    }

    /// B 站公开搜索接口：无需登录，返回标题、页面地址、封面、UP 主与时长。
    /// 结果页需要站点播放器，不能直接交给 AVPlayer，所以只标成视频结果页。
    private static func bilibiliSearch(query: String, limit: Int) async throws -> [AIWebSearchItem] {
        var components = URLComponents(string: "https://api.bilibili.com/x/web-interface/search/type")!
        components.queryItems = [
            URLQueryItem(name: "search_type", value: "video"),
            URLQueryItem(name: "keyword", value: query),
            URLQueryItem(name: "page", value: "1"),
            URLQueryItem(name: "page_size", value: String(min(limit, 30)))
        ]
        guard let url = components.url else { throw AIWebSearchError.network("B 站检索地址不合法") }
        let text = try await fetch(url: url,
                                   accept: "application/json,text/plain,*/*",
                                   referer: "https://www.bilibili.com/")
        guard let data = text.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AIWebSearchError.network("B 站返回无法解析")
        }
        if let code = root["code"] as? Int, code != 0 {
            throw AIWebSearchError.rejected("B 站返回 \(code)：\((root["message"] as? String) ?? "限流")")
        }
        guard let payload = root["data"] as? [String: Any],
              let list = payload["result"] as? [[String: Any]] else {
            throw AIWebSearchError.network("B 站没有结果列表")
        }
        return list.compactMap { item -> AIWebSearchItem? in
            guard let page = (item["arcurl"] as? String) ?? bilibiliPageURL(item),
                  AIURLGuard.validate(page).url != nil else { return nil }
            let title = AIHTMLText.decodeEntities(
                AIHTMLText.plainText(from: (item["title"] as? String) ?? "")
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return nil }
            var cover = item["pic"] as? String
            if cover?.hasPrefix("//") == true { cover = "https:" + (cover ?? "") }
            var snippets: [String] = []
            if let author = item["author"] as? String, !author.isEmpty { snippets.append("UP：\(author)") }
            if let duration = item["duration"] as? String, !duration.isEmpty { snippets.append("时长 \(duration)") }
            let description = (item["description"] as? String) ?? ""
            if !description.isEmpty, description != "-" { snippets.append(description) }
            return AIWebSearchItem(kind: .video,
                                   title: title,
                                   url: page,
                                   snippet: String(snippets.joined(separator: " · ").prefix(240)),
                                   provider: "bilibili",
                                   thumbnail: cover,
                                   pageURL: page)
        }
    }

    private static func bilibiliPageURL(_ item: [String: Any]) -> String? {
        guard let bvid = item["bvid"] as? String, !bvid.isEmpty else { return nil }
        return "https://www.bilibili.com/video/\(bvid)"
    }

    /// 抖音热榜公开接口：无需签名，返回热搜词、排名、热度与覆盖图。
    ///
    /// 抖音视频页（`/video/<id>`）、分享页（`iesdouyin.com/share/video/<id>/`）
    /// 与 `aweme/v1/web/aweme/detail` 现在都被 JS 反爬接管：分享页的
    /// `_ROUTER_DATA` 只剩页面元数据，`videoInfoRes` / `play_addr` / `url_list`
    /// 一概不下发，`iteminfo` 老接口返回 0 字节。没有 `a_bogus` / `X-Bogus`
    /// 签名就拿不到直链，所以这里如实只给站点页，交给浏览器打开。
    private static func douyinHotSearch(query: String, limit: Int) async throws -> [AIWebSearchItem] {
        guard let url = URL(string: "https://www.douyin.com/aweme/v1/web/hot/search/list/") else {
            throw AIWebSearchError.network("抖音热榜地址不合法")
        }
        let text = try await fetch(url: url,
                                   accept: "application/json,text/plain,*/*",
                                   referer: "https://www.douyin.com/")
        guard let data = text.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = root["data"] as? [String: Any] else {
            throw AIWebSearchError.network("抖音热榜返回无法解析")
        }
        var entries: [[String: Any]] = []
        if let trending = payload["trending_list"] as? [[String: Any]] {
            entries.append(contentsOf: trending)
        }
        if let words = payload["word_list"] as? [[String: Any]] {
            entries.append(contentsOf: words)
        }
        guard !entries.isEmpty else { throw AIWebSearchError.noResults("抖音热榜") }

        // 先按关键词筛；热榜里没有相关词时给出榜单前几条，避免「抖音 + 任意词」永远空手。
        let lowered = query.lowercased()
        let matched = entries.filter { entry in
            let word = ((entry["word"] as? String) ?? "").lowercased()
            return !word.isEmpty && (word.contains(lowered) || lowered.contains(word))
        }
        let chosen = Array((matched.isEmpty ? entries : matched).prefix(limit))

        return chosen.compactMap { entry -> AIWebSearchItem? in
            guard let word = entry["word"] as? String,
                  let groupID = entry["group_id"].flatMap({ "\($0)" }),
                  groupID != "0", groupID != "<null>" else { return nil }
            let page = "https://www.douyin.com/hot/\(groupID)"
            var snippets = ["抖音热榜"]
            if let position = entry["position"] as? Int, position > 0 {
                snippets.append("第 \(position) 名")
            }
            if let hot = entry["hot_value"] as? Int, hot > 0 {
                snippets.append("热度 \(hot)")
            }
            snippets.append("视频页需浏览器打开")
            var cover: String?
            if let dict = entry["word_cover"] as? [String: Any],
               let list = dict["url_list"] as? [String],
               let first = list.first {
                cover = first
            }
            return AIWebSearchItem(kind: .video,
                                   title: word,
                                   url: page,
                                   snippet: snippets.joined(separator: " · "),
                                   provider: "douyin",
                                   thumbnail: cover,
                                   pageURL: page)
        }
    }

    /// 快手热榜 GraphQL：无需登录，返回热词与首批视频 id。
    /// 视频详情（`visionVideoDetail`）需要登录态，匿名请求会落到验证码，所以只给站点页。
    private static func kuaishouHotRank(query: String, limit: Int) async throws -> [AIWebSearchItem] {
        guard let url = URL(string: "https://www.kuaishou.com/graphql") else {
            throw AIWebSearchError.network("快手热榜地址不合法")
        }
        let payload: [String: Any] = [
            "operationName": "visionHotRank",
            "variables": [:],
            "query": "query visionHotRank { visionHotRank { result items { id name hotValue photoIds } } }"
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else {
            throw AIWebSearchError.network("快手热榜请求无法编码")
        }
        let text = try await fetch(url: url,
                                   accept: "application/json,text/plain,*/*",
                                   referer: "https://www.kuaishou.com/",
                                   method: "POST",
                                   body: body,
                                   contentType: "application/json")
        guard let data = text.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payloadObject = root["data"] as? [String: Any],
              let rank = payloadObject["visionHotRank"] as? [String: Any],
              let list = rank["items"] as? [[String: Any]] else {
            throw AIWebSearchError.network("快手热榜返回无法解析")
        }
        guard !list.isEmpty else { throw AIWebSearchError.noResults("快手热榜") }

        let lowered = query.lowercased()
        let matched = list.filter { entry in
            let name = ((entry["name"] as? String) ?? (entry["id"] as? String) ?? "").lowercased()
            return !name.isEmpty && (name.contains(lowered) || lowered.contains(name))
        }
        let chosen = Array((matched.isEmpty ? list : matched).prefix(limit))

        return chosen.compactMap { entry -> AIWebSearchItem? in
            guard let name = (entry["name"] as? String) ?? (entry["id"] as? String),
                  !name.isEmpty else { return nil }
            var page: String
            if let ids = entry["photoIds"] as? [String], let first = ids.first, !first.isEmpty {
                page = "https://www.kuaishou.com/short-video/\(first)"
            } else if let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
                page = "https://www.kuaishou.com/search/video?searchKey=\(encoded)"
            } else {
                return nil
            }
            var snippets = ["快手热榜"]
            if let hot = entry["hotValue"] as? Int, hot > 0 {
                snippets.append("热度 \(hot)")
            }
            snippets.append("视频页需浏览器打开")
            return AIWebSearchItem(kind: .video,
                                   title: name,
                                   url: page,
                                   snippet: snippets.joined(separator: " · "),
                                   provider: "kuaishou",
                                   pageURL: page)
        }
    }

    private static func bingMedia(query: String,
                                  kind: AIWebSearchItem.Kind,
                                  limit: Int) async throws -> [AIWebSearchItem] {
        var components = URLComponents(string: kind == .image
                                       ? "https://cn.bing.com/images/search"
                                       : "https://cn.bing.com/videos/search")!
        components.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "form", value: kind == .image ? "HDRSC2" : "HDRSC3"),
            URLQueryItem(name: "setlang", value: "zh-Hans"),
            URLQueryItem(name: "cc", value: "CN")
        ]
        guard let url = components.url else { throw AIWebSearchError.network("检索地址不合法") }
        let html = try await fetch(url: url, accept: "text/html,application/xhtml+xml;q=0.9,*/*;q=0.8")

        let pairs = mediaPairs(in: html)
        var items: [AIWebSearchItem] = []
        var seen = Set<String>()
        for pair in pairs {
            guard items.count < limit else { break }
            guard classify(pair.url) == kind, AIURLGuard.validate(pair.url).url != nil else { continue }
            guard seen.insert(pair.url).inserted else { continue }
            items.append(AIWebSearchItem(kind: kind,
                                         title: pair.title.isEmpty ? pair.url : pair.title,
                                         url: pair.url,
                                         snippet: "",
                                         provider: "bing",
                                         pageURL: pair.page))
        }
        guard !items.isEmpty else {
            throw AIWebSearchError.noResults(kind == .image ? "图片" : "视频")
        }
        return items
    }

    /// Bing 把结果放在 `m="{...}"` 里，字段名是 murl（媒体）/ purl（来源页）/ t（标题）。
    private static func mediaPairs(in html: String) -> [(url: String, title: String, page: String?)] {
        var results: [(String, String, String?)] = []
        let patterns = [
            #""murl"\s*:\s*"([^"]+)""#,
            #"murl&quot;:&quot;([^&]+)&quot;"#
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(html.startIndex..., in: html)
            for match in regex.matches(in: html, range: range) {
                guard match.numberOfRanges == 2,
                      let valueRange = Range(match.range(at: 1), in: html) else { continue }
                let raw = String(html[valueRange]).replacingOccurrences(of: "\\/", with: "/")
                let url = AIHTMLText.decodeEntities(raw)
                let near = titleAndPageNear(url, in: html)
                results.append((url, near.title, near.page))
            }
        }
        return results
    }

    /// 媒体地址附近通常有 `"t":"标题"` 与 `"purl":"来源页"`。
    private static func titleAndPageNear(_ url: String,
                                         in html: String) -> (title: String, page: String?) {
        guard let urlRange = html.range(of: url) else { return ("", nil) }
        let windowStart = html.index(urlRange.lowerBound,
                                     offsetBy: -700,
                                     limitedBy: html.startIndex) ?? html.startIndex
        let windowEnd = html.index(urlRange.upperBound,
                                   offsetBy: 700,
                                   limitedBy: html.endIndex) ?? html.endIndex
        let window = String(html[windowStart..<windowEnd])
        func value(_ keys: [String]) -> String? {
            for key in keys {
                for pattern in [#""\#(key)"\s*:\s*"([^"]+)""#,
                                #"\#(key)&quot;:&quot;([^&]+)&quot;"#] {
                    guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
                    let range = NSRange(window.startIndex..., in: window)
                    if let match = regex.firstMatch(in: window, range: range),
                       match.numberOfRanges == 2,
                       let valueRange = Range(match.range(at: 1), in: window) {
                        return AIHTMLText.decodeEntities(String(window[valueRange]))
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
            }
            return nil
        }
        return (value(["t"]) ?? "", value(["purl", "p"]))
    }

    // MARK: - 分类

    static func classify(_ raw: String) -> AIWebSearchItem.Kind {
        switch AIWebMediaClassifier.kind(of: raw) {
        case .video: return .video
        case .image: return .image
        case .page: return .page
        }
    }

    // MARK: - 跳转链接解析

    /// 搜索引擎的 `/link?…` 是中间页：可能是 HTTP 跳转，也可能是 JS / meta 跳转。
    private static func resolvingOpaque(_ items: [AIWebSearchItem],
                                        limit: Int) async -> [AIWebSearchItem] {
        let indices = items.indices.filter { isOpaque(items[$0].url) }.prefix(limit)
        guard !indices.isEmpty else { return items }
        var resolved: [Int: String] = [:]
        await withTaskGroup(of: (Int, String?).self) { group in
            for index in indices {
                let raw = items[index].url
                group.addTask { (index, await resolveRedirect(raw)) }
            }
            for await (index, value) in group {
                if let value { resolved[index] = value }
            }
        }
        return items.enumerated().map { index, item in
            guard let value = resolved[index] else { return item }
            var copy = item
            copy.url = value
            copy.kind = classify(value)
            copy.pageURL = value
            return copy
        }
    }

    private static func isOpaque(_ raw: String) -> Bool {
        guard let url = URL(string: raw), let host = url.host?.lowercased() else { return false }
        let engines = ["baidu.com", "so.com", "sogou.com"]
        guard engines.contains(where: { host == $0 || host.hasSuffix("." + $0) }) else {
            return false
        }
        return url.path.contains("/link")
            || url.query?.contains("url=") == true
    }

    private static func resolveRedirect(_ raw: String) async -> String? {
        guard let url = URL(string: raw) else { return nil }
        switch AIURLGuard.validateResolved(url) {
        case .rejected:
            return nil
        case .allowed:
            break
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 6
        configuration.timeoutIntervalForResource = 8
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        let guardDelegate = AIURLRedirectGuard()
        let session = URLSession(configuration: configuration,
                                 delegate: guardDelegate,
                                 delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("bytes=0-16384", forHTTPHeaderField: "Range")
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
                         + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.4 Safari/605.1.15",
                         forHTTPHeaderField: "User-Agent")
        do {
            let (bytes, response) = try await session.bytes(for: request)
            if let final = response.url?.absoluteString,
               final != raw,
               AIURLGuard.validate(final).url != nil {
                return final
            }
            var data = Data()
            for try await byte in bytes {
                data.append(byte)
                if data.count >= 16_384 { break }
            }
            let text = String(decoding: data, as: UTF8.self)
            if let target = redirectTarget(in: text),
               AIURLGuard.validate(target).url != nil {
                return target
            }
            return nil
        } catch {
            return nil
        }
    }

    private static func redirectTarget(in text: String) -> String? {
        let patterns = [
            #"window\.location\.replace\(["']([^"']+)["']\)"#,
            #"location\.href\s*=\s*["']([^"']+)["']"#,
            #"<meta[^>]+http-equiv=["']?refresh["']?[^>]+content=["'][^"']*[Uu][Rr][Ll]=["']?([^"'>\s]+)"#,
            #"\bURL\s*=\s*["']([^"']+)["']"#
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
                continue
            }
            let range = NSRange(text.startIndex..., in: text)
            if let match = regex.firstMatch(in: text, range: range),
               match.numberOfRanges == 2,
               let valueRange = Range(match.range(at: 1), in: text) {
                return AIHTMLText.decodeEntities(String(text[valueRange]))
                    .replacingOccurrences(of: "\\/", with: "/")
            }
        }
        return nil
    }

    // MARK: - HTTP

    static func fetch(url: URL,
                      accept: String,
                      referer: String? = nil,
                      method: String = "GET",
                      body: Data? = nil,
                      contentType: String? = nil) async throws -> String {
        switch AIURLGuard.validateResolved(url) {
        case .rejected(let message):
            throw AIWebSearchError.rejected(message)
        case .allowed:
            break
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 16
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        let guardDelegate = AIURLRedirectGuard()
        let session = URLSession(configuration: configuration,
                                 delegate: guardDelegate,
                                 delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: url)
        request.httpMethod = method
        if let body {
            request.httpBody = body
            if let contentType { request.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        }
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
                         + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.4 Safari/605.1.15 "
                         + "Luma/2.0", forHTTPHeaderField: "User-Agent")
        request.setValue("zh-CN,zh;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if let referer { request.setValue(referer, forHTTPHeaderField: "Referer") }

        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw AIWebSearchError.network("响应不是 HTTP")
            }
            guard (200...299).contains(http.statusCode) else {
                throw AIWebSearchError.network("检索服务返回 \(http.statusCode)")
            }
            var data = Data()
            data.reserveCapacity(256 * 1024)
            let limit = 4 * 1024 * 1024
            for try await byte in bytes {
                data.append(byte)
                if data.count >= limit { break }
            }
            let charset = http.textEncodingName
            return String(data: data, encoding: .utf8)
                ?? charset.flatMap { encoding(named: $0) }
                    .flatMap { String(data: data, encoding: $0) }
                ?? String(decoding: data, as: UTF8.self)
        } catch let error as AIWebSearchError {
            throw error
        } catch {
            throw AIWebSearchError.network(error.localizedDescription)
        }
    }

    private static func encoding(named name: String) -> String.Encoding? {
        switch name.lowercased() {
        case "utf-8", "utf8": return .utf8
        case "gb18030", "gbk", "gb2312":
            return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
            ))
        case "big5":
            return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.big5.rawValue)
            ))
        case "iso-8859-1", "latin1": return .isoLatin1
        default:
            let cf = CFStringConvertIANACharSetNameToEncoding(name as CFString)
            guard cf != kCFStringEncodingInvalidId else { return nil }
            return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
        }
    }
}
