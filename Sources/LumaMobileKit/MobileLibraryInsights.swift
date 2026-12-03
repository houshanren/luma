#if os(iOS)
import Foundation
import LumaDomain

// MARK: - 回忆

/// 一条本机回忆：同一段日子里的照片，导轨上一张卡。
package struct MobileMemory: Identifiable, Hashable {
    package let id: String
    package let title: String
    package let subtitle: String
    package let assets: [MobileLocalAsset]

    package var cover: MobileLocalAsset? { assets.first }
}

/// 从全库元数据里捞「值得再看一次」的日子。
/// 只用日期、收藏与视频时长，不依赖任何识别模型。
package enum MobileMemoryBuilder {
    package static func build(from assets: [MobileLocalAsset],
                      now: Date = Date(),
                      calendar: Calendar = .current) -> [MobileMemory] {
        guard !assets.isEmpty else { return [] }
        let year = calendar.component(.year, from: now)
        let month = calendar.component(.month, from: now)
        let day = calendar.component(.day, from: now)
        var memories: [MobileMemory] = []

        // 往年今天：最近两年有就出两张，再多就是重复。
        for past in stride(from: year - 1, through: max(year - 10, 1970), by: -1) {
            let items = assets.filter { asset in
                let comps = calendar.dateComponents([.year, .month, .day], from: asset.capturedAt)
                return comps.year == past && comps.month == month && comps.day == day
            }
            guard !items.isEmpty else { continue }
            memories.append(MobileMemory(id: "today-\(past)",
                                         title: "\(past) 年的今天",
                                         subtitle: "\(items.count) 张 · 往年今日",
                                         assets: items))
            if memories.count >= 2 { break }
        }

        // 一年前的这个月：往年今天之外，再补一段整月。
        let lastYearMonth = assets.filter { asset in
            let comps = calendar.dateComponents([.year, .month], from: asset.capturedAt)
            return comps.year == year - 1 && comps.month == month
        }
        if !lastYearMonth.isEmpty,
           !memories.contains(where: { Set($0.assets.map(\.id)) == Set(lastYearMonth.map(\.id)) }) {
            memories.append(MobileMemory(id: "month-\(year - 1)-\(month)",
                                         title: "去年 \(month) 月",
                                         subtitle: "\(lastYearMonth.count) 张 · 一年前的这个月",
                                         assets: lastYearMonth))
        }

        // 收藏：用户亲手留下的光。
        let favorites = assets.filter(\.isFavorite)
        if !favorites.isEmpty {
            memories.append(MobileMemory(id: "favorite",
                                         title: "收藏回忆",
                                         subtitle: "\(favorites.count) 张 · 你留下的",
                                         assets: favorites))
        }

        // 一年的影像：视频够多才值得单独成一条。
        let videos = assets.filter {
            $0.isVideo && $0.capturedAt > now.addingTimeInterval(-365 * 24 * 3600)
        }
        if videos.count >= 3 {
            memories.append(MobileMemory(id: "video-year",
                                         title: "一年的影像",
                                         subtitle: "\(videos.count) 段 · 会动的记忆",
                                         assets: videos))
        }

        // 没有往年可回忆时，至少给一段「最近的时光」，导轨不至于空着。
        if memories.isEmpty {
            let recent = assets.filter { $0.capturedAt > now.addingTimeInterval(-30 * 24 * 3600) }
            if !recent.isEmpty {
                memories.append(MobileMemory(id: "recent",
                                             title: "最近的时光",
                                             subtitle: "\(recent.count) 张 · 30 天内",
                                             assets: recent))
            }
        }

        return Array(memories.prefix(4))
    }
}

// MARK: - 体检

/// 体检的一类问题：只做提示，不自动改动任何照片。
package struct MobileHealthIssue: Identifiable, Hashable {
    package enum Kind: String, CaseIterable {
        case duplicates
        case missingDate
        case missingLocation
        case screenshots
        case largeVideos

        package var title: String {
            switch self {
            case .duplicates: return "疑似重复"
            case .missingDate: return "缺拍摄日期"
            case .missingLocation: return "缺拍摄地点"
            case .screenshots: return "截图"
            case .largeVideos: return "大视频"
            }
        }

        package var detail: String {
            switch self {
            case .duplicates: return "同一秒、同尺寸的照片或视频"
            case .missingDate: return "没有写入拍摄时间的条目"
            case .missingLocation: return "照片里没有 GPS 信息"
            case .screenshots: return "系统截图，可考虑单独归档"
            case .largeVideos: return "5 分钟以上，适合回传后清理"
            }
        }

        package var symbol: String {
            switch self {
            case .duplicates: return "square.on.square"
            case .missingDate: return "calendar.badge.exclamationmark"
            case .missingLocation: return "mappin.slash"
            case .screenshots: return "camera.viewfinder"
            case .largeVideos: return "film.stack"
            }
        }
    }

    package let kind: Kind
    package let assets: [MobileLocalAsset]
    /// 重复这类要额外说明「几组」，其余为空。
    package var summary: String?

    package var id: String { kind.rawValue }
}

package enum MobileHealthScanner {
    package static func scan(_ assets: [MobileLocalAsset],
                     calendar: Calendar = .current) -> [MobileHealthIssue] {
        // 同一天同一秒 + 同尺寸 + 同媒体类型，基本就是连拍或重复导入。
        var buckets: [String: [MobileLocalAsset]] = [:]
        for asset in assets {
            let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second],
                                                from: asset.capturedAt)
            let stamp = String(format: "%04d%02d%02d%02d%02d%02d",
                               comps.year ?? 0, comps.month ?? 0, comps.day ?? 0,
                               comps.hour ?? 0, comps.minute ?? 0, comps.second ?? 0)
            let key = "\(stamp)|\(asset.pixelWidth)x\(asset.pixelHeight)|\(asset.isVideo ? "v" : "p")"
            buckets[key, default: []].append(asset)
        }
        let groups = buckets.values.filter { $0.count > 1 }
        let duplicates = groups.flatMap { $0 }
        let missingDate = assets.filter { $0.capturedAt.timeIntervalSince1970 < 86_400 }
        let missingLocation = assets.filter { !$0.isVideo && !$0.isScreenshot && !$0.hasLocation }
        let screenshots = assets.filter(\.isScreenshot)
        let largeVideos = assets.filter { $0.isVideo && $0.durationMs >= 5 * 60 * 1000 }

        return [
            MobileHealthIssue(kind: .duplicates, assets: duplicates,
                              summary: groups.isEmpty ? nil : "\(groups.count) 组"),
            MobileHealthIssue(kind: .missingDate, assets: missingDate, summary: nil),
            MobileHealthIssue(kind: .missingLocation, assets: missingLocation, summary: nil),
            MobileHealthIssue(kind: .screenshots, assets: screenshots, summary: nil),
            MobileHealthIssue(kind: .largeVideos, assets: largeVideos, summary: nil)
        ]
    }
}

#endif
