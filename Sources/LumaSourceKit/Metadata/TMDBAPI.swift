import Foundation

/// TMDB 官方 API 的唯一入口：地址、鉴权、请求与标题归一化都在这里。
/// Mac 的 `TMDBClient` 与 iPhone / iPad 的 `MobileTMDB` 都走这一份，
/// `rg "api.themoviedb.org" Sources` 只应命中本文件。
package enum TMDBError: LocalizedError {
    case missingKey
    case invalidBase
    case http(Int, String)
    case decoding

    package var errorDescription: String? {
        switch self {
        case .missingKey: return "请先在设置 › 影院里填写 TMDB API Key"
        case .invalidBase: return "TMDB 接口地址无效，请检查设置里的地址"
        case .http(let status, let message): return "TMDB 请求失败（\(status)）：\(message)"
        case .decoding: return "TMDB 返回内容无法解析"
        }
    }
}

package struct TMDBAPI {
    /// 官方默认地址：改镜像只需要动这里。
    package static let defaultAPIBase = "https://api.themoviedb.org/3"
    /// 图片前缀不含尺寸段，尺寸由 `imageURL(path:size:)` 拼。
    package static let defaultImageBase = "https://image.tmdb.org/t/p"

    package var apiKey: String
    package var apiBase: String
    package var imageBase: String
    package var language: String
    /// 单次请求超时：主机默认 20 秒，客户端可自行调。
    package var timeout: TimeInterval

    package init(apiKey: String,
                 apiBase: String = TMDBAPI.defaultAPIBase,
                 imageBase: String = TMDBAPI.defaultImageBase,
                 language: String = "zh-CN",
                 timeout: TimeInterval = 20) {
        self.apiKey = apiKey
        self.apiBase = apiBase
        self.imageBase = imageBase
        self.language = language
        self.timeout = timeout
    }

    package var trimmedKey: String { apiKey.trimmingCharacters(in: .whitespacesAndNewlines) }

    package var isConfigured: Bool { !trimmedKey.isEmpty }

    /// v3 是普通 Key（query 参数），v4 是 JWT（Bearer 头）。
    private var usesBearer: Bool { trimmedKey.hasPrefix("eyJ") }

    /// 统一构造请求并返回 JSON 对象；HTTP 非 200 抛 `TMDBError.http`。
    package func request(path: String, items: [URLQueryItem]) async throws -> [String: Any] {
        guard !trimmedKey.isEmpty else { throw TMDBError.missingKey }
        let base = apiBase.trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard var components = URLComponents(string: base + path) else {
            throw TMDBError.invalidBase
        }
        var queryItems = items
        if !usesBearer {
            queryItems.append(URLQueryItem(name: "api_key", value: trimmedKey))
        }
        components.queryItems = queryItems
        guard let url = components.url else { throw TMDBError.invalidBase }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: timeout)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if usesBearer {
            request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await Self.session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard status == 200 else {
            let message = (object["status_message"] as? String) ?? "HTTP \(status)"
            throw TMDBError.http(status, message)
        }
        return object
    }

    /// 页面用的宽松版本：任何失败都当没数据，不打断界面。
    package func object(path: String, items: [URLQueryItem]) async -> [String: Any]? {
        do {
            return try await request(path: path, items: items)
        } catch {
            #if DEBUG
            NSLog("[LumaTMDB] %@ 请求失败：%@", path, String(describing: error))
            #endif
            return nil
        }
    }

    package func imageURL(path: String?, size: String) -> String? {
        guard let path, !path.isEmpty else { return nil }
        let base = imageBase.trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !base.isEmpty else { return nil }
        return "\(base)/\(size)\(path)"
    }

    // MARK: - 标题归一化

    /// 站点标题常带「第X季」「2026」「高清」这类尾巴，交给 TMDB 前先剪掉。
    /// 正则与剪枝集合在 `TitleNormalizer`：iOS 的热门聚合用的是同一份。
    package static func cleanedTitle(_ title: String) -> String {
        TitleNormalizer.cleaned(title)
    }

    /// 比对用：去掉空格标点、统一小写，只留字母数字与汉字。
    package static func normalizedTitle(_ text: String) -> String {
        TitleNormalizer.key(text)
    }

    package static func year(from text: String?) -> Int? {
        guard let text, text.count >= 4 else { return nil }
        return Int(text.prefix(4))
    }

    /// 搜索打分：精确同名 > 包含（越接近越像）> 年份吻合，同分取更热的一条。
    /// 同名重制剧里挑更主流的那一版；`requirePath` 用于只收带海报 / 剧照的条目。
    ///
    /// 两条硬规则，避免把剧集资料配到同名的另一部片上：
    /// - 影视类型对不上（要剧集却命中电影）直接跳过；
    /// - 年份差两年以上基本是重制版，扣到出局。
    package static func bestMatch(in results: [[String: Any]],
                                  query: String,
                                  isTV: Bool,
                                  year: Int?,
                                  requirePath: String? = nil) -> [String: Any]? {
        let target = normalizedTitle(query)
        guard !target.isEmpty else { return nil }
        let wantedType = isTV ? "tv" : "movie"

        var best: (score: Double, heat: Double, item: [String: Any])?
        for item in results {
            if let requirePath, (item[requirePath] as? String)?.isEmpty != false { continue }
            if let type = item["media_type"] as? String, type != wantedType { continue }

            let names = [item["name"], item["original_name"], item["title"], item["original_title"]]
                .compactMap { $0 as? String }
                .map(normalizedTitle)
                .filter { !$0.isEmpty }
            guard let similarity = similarity(names: names, target: target) else { continue }

            var score = similarity
            if let year,
               let release = Self.year(from: item[isTV ? "first_air_date" : "release_date"] as? String) {
                switch abs(release - year) {
                case 0: score += 14
                case 1: score -= 4
                case 2: score -= 26
                default: score -= 70
                }
            }
            // 同分时优先「有人看过的」那条：投票数比 popularity 更能代表正主。
            let heat = (item["vote_count"] as? NSNumber)?.doubleValue
                ?? (item["popularity"] as? NSNumber)?.doubleValue ?? 0

            if best == nil || score > best!.score || (score == best!.score && heat > best!.heat) {
                best = (score, heat, item)
            }
        }
        guard let best, best.score > 0 else { return nil }
        return best.item
    }

    /// 片名相似度：完全同名 100；包含关系按长度比例给 55–80 分，
    /// 「谷雨」能命中「谷雨时节」，但压不过真正同名的条目。
    private static func similarity(names: [String], target: String) -> Double? {
        if names.contains(target) { return 100 }
        var best: Double = -1
        for name in names {
            guard !name.isEmpty else { continue }
            guard name.contains(target) || target.contains(name) else { continue }
            let short = Double(min(name.count, target.count))
            let long = Double(max(name.count, target.count))
            best = max(best, 55 + (long > 0 ? short / long : 0) * 25)
        }
        return best > 0 ? best : nil
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 60
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()
}