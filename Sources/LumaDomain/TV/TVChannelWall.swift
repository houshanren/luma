import Foundation

/// 多源频道墙：并线、分组、排序。
///
/// phone / pad / Kit 三处以前各摊一份「按哪个源先到就先用、同名怎么并、画质高的当正片」，
/// 现在收在这里，界面只负责把 `TVChannel` 包成自己需要的形状。
package enum TVChannelWall {
    /// 频道墙的分组段：界面按它做吸顶标题。
    package struct Section: Identifiable, Hashable {
        package var name: String
        package var channels: [TVChannel]

        package var id: String { name }

        package init(name: String, channels: [TVChannel]) {
            self.name = name
            self.channels = channels
        }
    }

    /// 按 Mac 的频道顺序排：央视 → 中央其他 → 凤凰 → 各省（卫视优先）→ 港澳台 / 海外。
    package static func sorted(_ channels: [TVChannel]) -> [TVChannel] {
        TVChannelOrder.sorted(channels)
    }

    /// 按 Mac 的分组与顺序：央视 → 卫视 → 地方 …，组内按台号 / 省份排序。
    package static func grouped(_ channels: [TVChannel]) -> [Section] {
        var buckets: [String: [TVChannel]] = [:]
        for channel in channels {
            let refined = TVGrouping.refine(channel.group, name: channel.name, region: channel.region)
            let name = TVGrouping.display(refined.isEmpty ? channel.group : refined)
            buckets[name, default: []].append(channel)
        }
        return buckets.keys
            .sorted { lhs, rhs in
                let left = TVGrouping.rank(lhs), right = TVGrouping.rank(rhs)
                return left == right ? lhs < rhs : left < right
            }
            .map { name in
                Section(name: name, channels: sorted(buckets[name] ?? []))
            }
    }

    /// 同名频道并线。
    /// - bestQuality：与 Mac 的「最优源」一致，同名不同画质也并成一条并保留画质最高的；
    ///   关闭时只用「本台线路」的顺序，先到的源优先。
    /// - preferred：优选源，同画质时优先采用它的线路。
    package static func merge(_ lists: [[TVChannel]],
                              preferred: UUID? = nil,
                              bestQuality: Bool = true) -> [TVChannel] {
        var buckets: [String: TVChannel] = [:]
        var order: [String] = []
        for list in lists {
            for channel in list {
                let key = TVChannel.normalizedName(channel.name)
                guard var existing = buckets[key] else {
                    buckets[key] = channel
                    order.append(key)
                    continue
                }
                // 聚合时画质高的当正片，优选源优先；同画质保留先到的。
                let newRank = TVChannelQuality.rank(channel)
                let oldRank = TVChannelQuality.rank(existing)
                let newBetter = bestQuality && (newRank > oldRank
                    || (newRank == oldRank
                        && preferred != nil
                        && channel.playlistID == preferred
                        && existing.playlistID != preferred))
                if newBetter {
                    var adopted = channel
                    adopted.catchUpSource = (channel.catchUpSource?.isEmpty == false
                                             ? channel.catchUpSource : existing.catchUpSource)
                    adopted.catchUpDays = channel.catchUpDays ?? existing.catchUpDays
                    adopted.logoURL = channel.logoURL ?? existing.logoURL
                    adopted.tvgID = channel.tvgID ?? existing.tvgID
                    existing = adopted
                }
                // 回看模板只在 M3U 里声明，优选列表常常没有：从同名频道借过来。
                if (existing.catchUpSource ?? "").isEmpty,
                   let donor = channel.catchUpSource, !donor.isEmpty {
                    existing.catchUpSource = donor
                    existing.catchUpDays = existing.catchUpDays ?? channel.catchUpDays
                }
                if existing.logoURL == nil || existing.logoURL?.isEmpty == true {
                    existing.logoURL = channel.logoURL
                }
                var lines = existing.streamLines
                for url in channel.streamLines where !lines.contains(url) {
                    lines.append(url)
                }
                existing.alternateStreamURLs = Array(lines.dropFirst())
                existing.lineCount = max(lines.count, existing.lineCount)
                buckets[key] = existing
            }
        }
        return sorted(order.compactMap { buckets[$0] })
    }
}