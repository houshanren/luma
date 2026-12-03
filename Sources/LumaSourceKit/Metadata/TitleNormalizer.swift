import Foundation

/// 站点标题的归一化：mac 的 TMDB 补全、iOS 的热门聚合都靠它把「同一部片」认成同一个 key。
///
/// 以前三处各写一份正则，剪枝集合还不一样：
/// - TMDB 查询只剪结尾的 `HD/高清/正片/全集/完结`；
/// - 热门聚合连任意位置的 `4K / 中字 / 国语 / 粤语` 都要剪。
/// 结果同一部片在「热门榜」与「TMDB 匹配」里归一到不同的 key，前者漏并、后者重复匹配。
///
/// 两处调用点现在共用这一份，差异用 `qualityTagsInAnyPosition` 表达。
package enum TitleNormalizer {
    /// 括号补充：「(第2季)」「【高清】」「[国语]」这类整段丢掉。
    private static let bracket = #"[\(（【\[].*?[\)）】\]]"#
    private static let season = #"第[一二三四五六七八九十0-9]+季"#
    private static let year = #"\b(19|20)\d{2}\b"#
    /// TMDB 查询用的温和版本：只剪结尾的画质标记，避免把片名中间的字剪掉。
    private static let trailingQuality = #"(HD|高清|正片|全集|完结)$"#
    /// 聚合比对用的激进版本：画质 / 语言 / 完结标记出现在任何位置都剪。
    private static let anyPositionQuality = #"(hd|bd|4k|高清|超清|正片|全集|已完结|完结|中字|国语|粤语)"#

    /// 比对用的字符集：字母数字 + 汉字，其余（空格、标点、符号）一律丢掉。
    private static let allowed = CharacterSet.alphanumerics
        .union(CharacterSet(charactersIn: "一-龥"))

    /// 剪掉装饰，返回可读的片名。多个空格会被压成一个。
    ///
    /// - Parameter qualityTagsInAnyPosition: `true` 用于「跨源合并同一部片」，
    ///   `false` 用于「拿去查 TMDB」——后者保留片名中间的内容，查询命中率更高。
    package static func cleaned(_ title: String, qualityTagsInAnyPosition: Bool = false) -> String {
        var text = title
        for pattern in [bracket, season, year] {
            text = text.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        if qualityTagsInAnyPosition {
            // 站点常写小写 `hd`，这里统一按不区分大小写剪。
            text = text.replacingOccurrences(of: anyPositionQuality, with: " ",
                                             options: [.regularExpression, .caseInsensitive])
        } else {
            text = text.replacingOccurrences(of: trailingQuality, with: " ",
                                             options: .regularExpression)
        }
        // 连续空格压成一个，避免 `key` 之外的可读用法出现「阿凡达  水之道」。
        text = text.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
    }

    /// 比对键：小写，只留字母数字与汉字。
    package static func key(_ text: String) -> String {
        String(text.lowercased().unicodeScalars.filter { allowed.contains($0) })
    }

    /// 跨源合并用的完整归一：先剪装饰（含任意位置画质标记），再取比对键。
    package static func matchKey(_ title: String) -> String {
        key(cleaned(title, qualityTagsInAnyPosition: true))
    }
}