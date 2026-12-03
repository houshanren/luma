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
        try? await request(path: path, items: items)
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

    /// 搜索打分：精确同名 > 包含 > 年份接近，同分取更热的一条。
    /// 同名重制剧里挑更主流的那一版；`requirePath` 用于只收带海报 / 剧照的条目。
    package static func bestMatch(in results: [[String: Any]],
                                  query: String,
                                  isTV: Bool,
                                  year: Int?,
                                  requirePath: String? = nil) -> [String: Any]? {
        let target = normalizedTitle(query)
        let scored = results.compactMap { item -> (Int, Double, [String: Any])? in
            if let requirePath, (item[requirePath] as? String)?.isEmpty != false { return nil }
            let names = [item["name"], item["original_name"], item["title"], item["original_title"]]
                .compactMap { $0 as? String }
                .map(normalizedTitle)
            var score = 0
            if names.contains(where: { $0 == target }) { score += 100 }
            else if names.contains(where: { $0.contains(target) || target.contains($0) }) { score += 55 }
            else { return nil }
            if let year, let releaseYear = TMDBAPI.year(from: (item[isTV ? "first_air_date" : "release_date"] as? String)) {
                score += abs(releaseYear - year) <= 1 ? 30 : -20
            }
            let popularity = (item["popularity"] as? NSNumber)?.doubleValue ?? 0
            return (score, popularity, item)
        }
        return scored.max { left, right in
            left.0 != right.0 ? left.0 < right.0 : left.1 < right.1
        }?.2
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