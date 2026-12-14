import Foundation

/// 节目单与频道的匹配：把 XMLTV 里的 channel id 对到「央视一套（综合）」这类中文台名。
///
/// 这段逻辑以前在 Mac 的 `IPTVBrowserModel+EPG` 和 iPhone 的 `MobileEPG` 里各写一份，
/// 台名归一、CCTV 台号折算、前缀安全判断三处最容易改一处漏一处——现在只留这一份。
/// Mac 侧保留自己的 id 桶索引与缓存（那是性能结构），但键的计算与重叠判定都从这里取。
package enum TVEPGMatching {
    // MARK: - 键

    /// 频道 id / tvg-id 的归一键。
    ///
    /// - 去掉 `@` 之后的语言标注；
    /// - 去掉 iptv-org 那种两位国家后缀（`CCTV1.cn` → `cctv1`）；
    /// - 只留字母与数字，抹平 `CCTV-1` / `CCTV1` 的标点差异。
    package static func key(_ raw: String) -> String {
        var base = raw.split(separator: "@").first.map(String.init) ?? raw
        if let dot = base.lastIndex(of: "."), dot < base.endIndex {
            let suffix = base[base.index(after: dot)...]
            if suffix.count == 2, suffix.allSatisfy({ $0.isLetter }) {
                base = String(base[..<dot])
            }
        }
        return ChineseChannelNames.simplified(base).lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// 台名归一：去空白、连接符、括号说明与画质后缀，方便跨节目单比对。
    package static func nameKey(_ raw: String) -> String {
        var value = ChineseChannelNames.simplified(raw).lowercased()
        value = value.replacingOccurrences(of: #"[（(][^）)]*[）)]"#,
                                           with: "",
                                           options: .regularExpression)
        for token in [" ", "-", "_", "　", "·", "高清", "超清", "标清", "hd", "sd"] {
            value = value.replacingOccurrences(of: token, with: "")
        }
        return ChineseChannelNames.canonical(value)
    }

    /// `short` 是否是 `long` 的前缀，且后面紧跟的是中文而不是字母 / 数字。
    /// 只允许「CCTV1 → CCTV1综合」这种同一台的补全；`CCTV4` 与 `CCTV4K`、
    /// `CCTV5` 与 `CCTV5PLUS` 是不同频道，不能互相吃排期。
    package static func isSafePrefix(_ short: String, of long: String) -> Bool {
        guard long.count > short.count, long.hasPrefix(short) else { return false }
        let next = long[long.index(long.startIndex, offsetBy: short.count)]
        return !next.isASCII
    }

    // MARK: - 去重

    /// 找出与 `program` 明显重叠的已有节目：重叠部分占较短那档的一半以上就算同一档。
    /// 相邻节目首尾相接（重叠 0 秒）不会误判；只有 EPG 数据把同一档拆成多段时才会命中。
    package static func overlappingIndex(of program: TVEPGProgram,
                                        in list: [TVEPGProgram]) -> Int? {
        for (index, other) in list.enumerated() {
            let overlap = min(other.end, program.end)
                .timeIntervalSince(max(other.start, program.start))
            guard overlap >= 30 else { continue }
            let shortest = min(other.duration, program.duration)
            guard shortest > 0, overlap >= shortest * 0.5 else { continue }
            return index
        }
        return nil
    }

    /// 同一档节目在不同节目单里起止常差几分钟：开始时间贴近、时长相当的只留先到的那条。
    package static func dedupe(_ programs: [TVEPGProgram]) -> [TVEPGProgram] {
        var seen = Set<String>()
        var result: [TVEPGProgram] = []
        for program in programs.sorted(by: { $0.start < $1.start }) {
            let key = "\(Int(program.start.timeIntervalSince1970))-\(Int(program.duration))"
            guard seen.insert(key).inserted else { continue }
            if let last = result.last,
               program.start.timeIntervalSince(last.start) < 120,
               program.duration >= last.duration * 0.5 {
                continue
            }
            result.append(program)
        }
        return result
    }

    // MARK: - 匹配

    /// 频道对应的节目：`tvg-id` 能对上就只用它，否则按台名与 XMLTV 的 display-name 互相包含。
    /// 同一时段的节目在多份节目单里会重复，按「开始时间 + 时长」去重。
    package static func programs(for channel: TVChannel, in data: TVEPGData) -> [TVEPGProgram] {
        guard !data.programs.isEmpty else { return [] }
        let ids = channelIDs(for: channel, in: data)
        guard !ids.isEmpty else { return [] }
        let programs = dedupe(data.programs.filter { ids.contains($0.channelID) })
        // 源里声明了 `tvg-shift` 的频道，节目单整体平移：不跟着挪的话，
        // 时间轴上的「正在播」会差一两个小时。
        guard let shift = channel.epgShiftMinutes, shift != 0 else { return programs }
        let offset = TimeInterval(shift * 60)
        return programs.map { program in
            var shifted = program
            shifted.start = program.start.addingTimeInterval(offset)
            shifted.end = program.end.addingTimeInterval(offset)
            return shifted
        }
    }

    /// 频道在节目单里对应的所有 channel id，按可信度排序。
    ///
    /// 手机端展示的是中文台名（`CCTV1` → 「央视一套（综合）」），而 XMLTV 的台名
    /// 常写成「CCTV-1 综合」「CCTV1」，两边直接比字符串永远对不上；
    /// 所以先把双方都折成「CCTV 台号」再比，最后才退回保守的包含匹配。
    package static func channelIDs(for channel: TVChannel, in data: TVEPGData) -> [String] {
        var ids: [String] = []
        func add(_ id: String) {
            guard !ids.contains(id) else { return }
            // 只有节目单里真有排期的频道才值得记：空频道会把结果拖成 0 条。
            guard data.programs.contains(where: { $0.channelID == id }) else { return }
            ids.append(id)
        }

        // 1. tvg-id 本身就是 XMLTV 的 channel id（去掉国家 / 语言后缀后比）。
        if let tvgID = channel.tvgID, !tvgID.isEmpty {
            let compactID = key(tvgID)
            for id in data.channelNames.keys where key(id) == compactID { add(id) }
            add(tvgID)
        }

        // 2. 台名精确同名（忽略空格、画质后缀）。
        let name = nameKey(channel.name)
        for (id, displays) in data.channelNames
        where displays.contains(where: { nameKey($0) == name }) {
            add(id)
        }

        // 3. 折成一样的形式再匹配：央视一套（综合） ↔ CCTV-1 综合 ↔ CCTV1。
        var aliases = aliasKeys(channel.name)
        if let tvgID = channel.tvgID, !tvgID.isEmpty {
            aliases.formUnion(aliasKeys(tvgID))
        }
        if !aliases.isEmpty {
            let matched = data.channelNames.compactMap { id, displays -> (id: String, score: Int)? in
                // 只接受确认属于同一台的 display-name：
                // 「CCTV1」不能去吃「CCTV1 香港」的排期，「凤凰卫视」也不能去吃「凤凰卫视资讯台」。
                let hits = displays.filter {
                    !aliasKeys($0).isDisjoint(with: aliases)
                        && !isSeparateVariant($0, of: channel.name)
                }
                guard !hits.isEmpty else { return nil }
                // 「CCTV1」这类只有台号的条目常常只排了当天，优先用「CCTV-1 综合」这种带说明的完整排期；
                // 同档位再取名字最短的，避免混进「高清 / 地方版」之类。
                func score(_ name: String) -> Int {
                    let bare = (cctvNumber(name).map { "cctv\($0)" } == key(name)) ? 1000 : 0
                    return bare + key(name).count
                }
                let best = hits.map(score).min() ?? Int.max
                return (id, best)
            }.sorted { $0.score < $1.score }
            for candidate in matched {
                let before = ids.count
                add(candidate.id)
                if ids.count > before { break }
            }
        }

        // 4. 兜底：台名互相包含；只在上面全没命中时用，避免「CCTV5」吃掉「CCTV5+」。
        if ids.isEmpty {
            let matched = data.channelNames
                .filter { _, displays in
                    displays.contains {
                        similar($0, channel.name) && !isSeparateVariant($0, of: channel.name)
                    }
                }
                .sorted { lhs, rhs in
                    let left = lhs.value.map { key($0).count }.min() ?? Int.max
                    let right = rhs.value.map { key($0).count }.min() ?? Int.max
                    return left < right
                }
            // 包含匹配本身就有歧义：同时命中多个频道时宁可没有节目单，
            // 也不要把「凤凰卫视资讯台」的排期安到「凤凰卫视」头上。
            if let best = matched.first,
               matched.count == 1
                || (matched[1].value.map { key($0).count }.min() ?? Int.max)
                    > (best.value.map { key($0).count }.min() ?? Int.max) {
                add(best.key)
            }
        }
        return ids
    }

    // MARK: - 子频道排除

    /// 明显是另一个频道的后缀：地区版 / 付费频道 / 独立子台。
    /// 台名前缀相同不代表同一台——`CCTV1` 与 `CCTV1香港`、`凤凰卫视` 与
    /// `凤凰卫视资讯台` 各有各的节目单，混用就是张冠李戴。
    private static let separateChannelMarkers = [
        "香港", "澳门", "美洲", "欧洲", "非洲", "亚洲",
        "plus", "4k", "8k", "uhd",
        "高尔夫", "网球", "风云", "怀旧", "戏曲", "女性", "时装",
        "购物", "证券", "中学生", "发现之旅", "老故事", "新科动漫",
        "资讯", "中文台", "剧场", "测试"
    ]

    /// `display` 是否只是台名前缀相同、实际是另一个频道。
    private static func isSeparateVariant(_ display: String, of channelName: String) -> Bool {
        let displayKey = key(display)
        let baseKey = key(channelName)
        guard displayKey.count > baseKey.count, displayKey.hasPrefix(baseKey) else { return false }
        let extra = String(displayKey.dropFirst(baseKey.count))
        return separateChannelMarkers.contains { extra.contains($0) }
    }

    // MARK: - 台名别名

    /// 一个台名的所有「别名」：规整后的全名 + CCTV 台号。
    private static func aliasKeys(_ raw: String) -> Set<String> {
        var keys: Set<String> = []
        let normalized = nameKey(raw)
        if !normalized.isEmpty { keys.insert(normalized) }
        if let number = cctvNumber(raw) {
            let plus = raw.uppercased().contains("PLUS") || raw.contains("+")
            keys.insert("cctv\(number)" + (plus ? "plus" : ""))
        }
        return keys
    }

    /// 从各种写法的台名里解析 CCTV 台号：CCTV-1 / CCTV1 / 央视一套 / 中央八台。
    private static func cctvNumber(_ raw: String) -> Int? {
        let value = raw.uppercased().replacingOccurrences(of: " ", with: "")
        if let range = value.range(of: #"CCTV[-_－]?(\d{1,2})"#, options: .regularExpression),
           let number = Int(value[range].filter(\.isNumber)) {
            return number
        }
        for prefix in ["央视", "中央"] {
            guard let range = value.range(of: prefix) else { continue }
            var digits: [Int] = []
            for character in value[range.upperBound...] {
                if let digit = character.wholeNumberValue {
                    digits.append(digit)
                } else if let digit = chineseDigits[character] {
                    digits.append(digit)
                } else {
                    break
                }
            }
            guard let first = digits.first else { continue }
            if first == 10 { return 10 + (digits.count > 1 ? digits[1] : 0) }
            if digits.count > 1, first < 10 { return first * 10 + digits[1] }
            return first
        }
        return nil
    }

    private static let chineseDigits: [Character: Int] = [
        "零": 0, "一": 1, "二": 2, "三": 3, "四": 4, "五": 5,
        "六": 6, "七": 7, "八": 8, "九": 9, "十": 10
    ]

    private static func similar(_ lhs: String, _ rhs: String) -> Bool {
        let left = nameKey(lhs)
        let right = nameKey(rhs)
        guard left.count >= 2, right.count >= 2 else { return false }
        return left.contains(right) || right.contains(left)
    }
}