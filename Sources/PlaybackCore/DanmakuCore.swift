import Foundation

/// 弹幕出现方式：滚动 / 顶部固定 / 底部固定。
/// B 站的 1、2、3 都归为滚动，4 底部、5 顶部；6 逆向按滚动处理，7、8（高级 / 代码弹幕）直接丢弃。
public enum DanmakuMode: String, Codable, Sendable, CaseIterable {
    case scroll
    case top
    case bottom

    public var label: String {
        switch self {
        case .scroll: return "滚动"
        case .top: return "顶部"
        case .bottom: return "底部"
        }
    }
}

/// 弹幕从哪来：旁挂文件优先，其次主机代取的 B 站，最后是用户手动贴的 cid。
public enum DanmakuSource: String, Codable, Sendable {
    case sidecarXML
    case sidecarASS
    case sidecarJSON
    case bilibili
    case manual

    public var label: String {
        switch self {
        case .sidecarXML: return "同名 XML"
        case .sidecarASS: return "同名 ASS"
        case .sidecarJSON: return "同名 JSON"
        case .bilibili: return "B 站"
        case .manual: return "手动导入"
        }
    }
}

/// 一条弹幕：统一成这条模型后，各来源的差异就只剩解析。
public struct DanmakuItem: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    /// 出现在视频第几秒。
    public var time: Double
    public var mode: DanmakuMode
    /// 0xRRGGBB，默认白色。
    public var color: Int
    /// 原始字号（B 站 / ASS 给出时才带），渲染时按相对倍率换算。
    public var fontSize: Double?
    public var text: String
    public var source: DanmakuSource

    public init(id: String? = nil,
                time: Double,
                mode: DanmakuMode = .scroll,
                color: Int = 0xFFFFFF,
                fontSize: Double? = nil,
                text: String,
                source: DanmakuSource = .sidecarXML) {
        self.time = time
        self.mode = mode
        self.color = min(0xFFFFFF, max(0, color))
        self.fontSize = fontSize
        self.text = text
        self.source = source
        self.id = id ?? "\(Int((time * 100).rounded()))-\(source.rawValue)-\(text.hashValue)"
    }
}

// MARK: - 解析

/// 弹幕解析：B 站 XML 为主，另兼容通用 JSON 与「弹幕导出成 ASS」的场景。
public enum DanmakuParser {

    /// 按扩展名分发；扩展名不认识时按内容嗅探。
    public static func parse(data: Data, fileExtension: String) -> [DanmakuItem] {
        let ext = fileExtension.lowercased()
        switch ext {
        case "xml", "x":
            return parseXML(data)
        case "json":
            return parseJSON(data)
        case "ass", "ssa":
            return parseASS(decode(data))
        default:
            return parse(data: data)
        }
    }

    /// 内容嗅探：`<d p=` 走 XML，`[Script Info]` 走 ASS，其余当 JSON。
    public static func parse(data: Data) -> [DanmakuItem] {
        let text = decode(data)
        let head = text.prefix(2048)
        if head.contains("<d ") || head.contains("<i>") { return parseXML(data) }
        if head.contains("[Script Info]") || head.contains("[Events]") { return parseASS(text) }
        return parseJSON(data)
    }

    public static func parseXML(_ data: Data) -> [DanmakuItem] {
        let reader = DanmakuXMLReader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        if parser.parse(), !reader.items.isEmpty || reader.sawElement {
            return reader.items.sorted(by: timeOrder)
        }
        // 个别导出文件的 XML 头不合法（非法字符 / 未转义 &），退回按标签抓。
        return parseXMLByPattern(decode(data))
    }

    /// 兜底：`<d p="...">文本</d>`，允许文本里带转义实体。
    public static func parseXMLByPattern(_ text: String) -> [DanmakuItem] {
        let pattern = #"<d\s+p="([^"]*)"\s*>(.*?)</d>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else {
            return []
        }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        var items: [DanmakuItem] = []
        for match in matches {
            guard match.numberOfRanges >= 3 else { continue }
            let attr = ns.substring(with: match.range(at: 1))
            let body = decodeEntities(ns.substring(with: match.range(at: 2)))
            if let item = makeItem(attributes: attr, text: body, source: .sidecarXML) {
                items.append(item)
            }
        }
        return items.sorted(by: timeOrder)
    }

    /// 通用 JSON：`[{time, text, mode?, color?}]`，也接受 `{ "comments": [...] }`。
    public static func parseJSON(_ data: Data) -> [DanmakuItem] {
        guard let object = try? JSONSerialization.jsonObject(with: data) else { return [] }
        var rows: [[String: Any]] = []
        if let array = object as? [[String: Any]] {
            rows = array
        } else if let dict = object as? [String: Any] {
            for key in ["comments", "danmaku", "items", "list"] {
                if let array = dict[key] as? [[String: Any]] {
                    rows = array
                    break
                }
            }
        }
        var items: [DanmakuItem] = []
        for row in rows {
            // 弹弹play / B 站那套「p + m」格式：p 是 "时间,模式,字号,颜色,…"。
            if let packed = row["p"] as? String,
               let body = (row["m"] as? String ?? row["text"] as? String) {
                let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                let fields = packed.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
                guard let time = Double(fields.first ?? ""), time.isFinite, time >= 0 else { continue }
                let modeRaw = fields.count > 1 ? Int(fields[1]) ?? 1 : 1
                if modeRaw == 7 || modeRaw == 8 { continue }
                let fontSize = fields.count > 2 ? Double(fields[2]) : nil
                let color = fields.count > 3 ? Int(fields[3]) ?? 0xFFFFFF : 0xFFFFFF
                items.append(DanmakuItem(time: time,
                                         mode: mode(from: modeRaw),
                                         color: color,
                                         fontSize: (fontSize ?? 0) > 0 ? fontSize : nil,
                                         text: text,
                                         source: .sidecarJSON))
                continue
            }

            guard let time = number(row["time"] ?? row["t"] ?? row["progress"]), time >= 0 else { continue }
            let text = (row["text"] as? String ?? row["content"] as? String ?? row["m"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let modeRaw = Int(number(row["mode"] ?? row["type"] ?? 1) ?? 1)
            let color = Int(number(row["color"] ?? row["c"] ?? 0xFFFFFF) ?? 0xFFFFFF)
            let fontSize = number(row["size"] ?? row["fontSize"] ?? row["fontsize"]).flatMap { $0 > 0 ? $0 : nil }
            items.append(DanmakuItem(time: time,
                                     mode: mode(from: modeRaw),
                                     color: color,
                                     fontSize: fontSize,
                                     text: text,
                                     source: .sidecarJSON))
        }
        return items.sorted(by: timeOrder)
    }

    /// 弹幕导出的 ASS：复用字幕解析，`\an7-9` 视为顶部、`\an1-3` 视为底部，其余滚动。
    public static func parseASS(_ text: String, source: DanmakuSource = .sidecarASS) -> [DanmakuItem] {
        let cues = SubtitleParser.parse(text: text, fileExtension: "ass")
        return cues.compactMap { cue in
            let body = cue.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty else { return nil }
            let alignment = cue.style?.alignment ?? 0
            let mode: DanmakuMode
            if (7...9).contains(alignment) {
                mode = .top
            } else if (1...3).contains(alignment) {
                mode = .bottom
            } else {
                mode = .scroll
            }
            let color = cue.style?.primaryColor.map(hex(from:)) ?? 0xFFFFFF
            return DanmakuItem(time: cue.start,
                               mode: mode,
                               color: color,
                               fontSize: cue.style?.fontSize,
                               text: body,
                               source: source)
        }
        .sorted(by: timeOrder)
    }

    static func timeOrder(_ a: DanmakuItem, _ b: DanmakuItem) -> Bool {
        if a.time == b.time { return a.id < b.id }
        return a.time < b.time
    }

    // MARK: 内部

    static func makeItem(attributes: String, text: String, source: DanmakuSource) -> DanmakuItem? {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return nil }
        let fields = attributes.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard let time = Double(fields.first ?? ""), time.isFinite, time >= 0 else { return nil }
        let modeRaw = fields.count > 1 ? Int(fields[1]) ?? 1 : 1
        let resolved = mode(from: modeRaw)
        // 7 / 8 是高级弹幕与代码弹幕：位置由脚本决定，按普通弹幕展示只会错位。
        if modeRaw == 7 || modeRaw == 8 { return nil }
        let fontSize = fields.count > 2 ? Double(fields[2]) : nil
        let color = fields.count > 3 ? Int(fields[3]) ?? 0xFFFFFF : 0xFFFFFF
        let identifier = fields.count > 7 ? fields[7] : ""
        return DanmakuItem(id: identifier.isEmpty ? nil : identifier,
                           time: time,
                           mode: resolved,
                           color: color,
                           fontSize: (fontSize ?? 0) > 0 ? fontSize : nil,
                           text: body,
                           source: source)
    }

    static func mode(from raw: Int) -> DanmakuMode {
        switch raw {
        case 4: return .bottom
        case 5: return .top
        default: return .scroll
        }
    }

    static func hex(from color: SubtitleColor) -> Int {
        let r = Int((color.red * 255).rounded())
        let g = Int((color.green * 255).rounded())
        let b = Int((color.blue * 255).rounded())
        return (r << 16) | (g << 8) | b
    }

    static func decode(_ data: Data) -> String {
        if let text = String(data: data, encoding: .utf8) { return text }
        return String(data: data, encoding: .utf8) ?? ""
    }

    static func decodeEntities(_ raw: String) -> String {
        var text = raw
        let pairs = [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'"), ("&amp;", "&")]
        for (escaped, plain) in pairs {
            text = text.replacingOccurrences(of: escaped, with: plain)
        }
        return text
    }

    static func number(_ value: Any?) -> Double? {
        if let double = value as? Double { return double }
        if let int = value as? Int { return Double(int) }
        if let number = value as? NSNumber { return number.doubleValue }
        if let text = value as? String { return Double(text) }
        return nil
    }
}

/// `XMLParser` 的委托：只关心 `<d p="...">`。
private final class DanmakuXMLReader: NSObject, XMLParserDelegate {
    var items: [DanmakuItem] = []
    var sawElement = false
    private var pendingAttributes: String?
    private var pendingText = ""

    func parser(_ parser: XMLParser,
                didStartElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?,
                attributes attributeDict: [String: String]) {
        guard elementName == "d" else { return }
        sawElement = true
        pendingAttributes = attributeDict["p"]
        pendingText = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard pendingAttributes != nil else { return }
        pendingText += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        guard pendingAttributes != nil else { return }
        pendingText += String(data: CDATABlock, encoding: .utf8) ?? ""
    }

    func parser(_ parser: XMLParser,
                didEndElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?) {
        guard elementName == "d", let attributes = pendingAttributes else { return }
        if let item = DanmakuParser.makeItem(attributes: attributes, text: pendingText, source: .sidecarXML) {
            items.append(item)
        }
        pendingAttributes = nil
        pendingText = ""
    }
}

// MARK: - 多源合并

/// 多路弹幕合并：同一秒里同一条内容只留一条，避免「B 站 + 本地导出」重复刷屏。
public enum DanmakuMerge {

    public static func normalized(_ text: String) -> String {
        let scalars = text.lowercased().unicodeScalars.filter {
            CharacterSet.alphanumerics.contains($0)
        }
        return String(String.UnicodeScalarView(scalars))
    }

    /// 按时间排序、按（时间桶 + 归一化文本）去重。sources 靠前的优先保留。
    public static func merge(_ sources: [[DanmakuItem]], window: Double = 1.0) -> [DanmakuItem] {
        let bucket = max(0.2, window)
        var seen = Set<String>()
        var result: [DanmakuItem] = []
        for source in sources {
            for item in source {
                let key = "\(Int((item.time / bucket).rounded(.down)))|\(normalized(item.text))"
                if seen.contains(key) { continue }
                seen.insert(key)
                result.append(item)
            }
        }
        return result.sorted(by: DanmakuParser.timeOrder)
    }
}

// MARK: - 轨道分配

/// 一条弹幕在屏幕上的落位：第几轨、从第几秒开始、持续多久、文本估算宽度。
public struct DanmakuPlacement: Identifiable, Hashable, Sendable {
    public let item: DanmakuItem
    public let lane: Int
    public let duration: Double
    public let width: Double

    public var id: String { "\(item.id)#\(lane)" }
    public var start: Double { item.time }
    public var end: Double { item.time + duration }

    public init(item: DanmakuItem, lane: Int, duration: Double, width: Double) {
        self.item = item
        self.lane = lane
        self.duration = duration
        self.width = width
    }
}

/// 把弹幕排进固定轨道：同轨不重叠，挤不下的直接丢（真实播放器的做法）。
public enum DanmakuLayout {
    public static let defaultFontSize: Double = 25
    /// 一条滚动弹幕横穿屏幕的标准时长（1× 速度）。
    public static let scrollSeconds: Double = 7
    /// 顶部 / 底部固定弹幕停留时长。
    public static let fixedSeconds: Double = 5

    /// 可用轨道数：按显示区域占比算，至少 1 轨。
    public static func laneCount(screenHeight: Double, fontSize: Double = defaultFontSize, area: Double = 1) -> Int {
        let usable = max(screenHeight, 1) * min(1, max(0.15, area))
        let lineHeight = max(fontSize, 8) * 1.45
        return max(1, Int(usable / lineHeight))
    }

    /// 文本宽度估算：中日韩字符按 1 个字宽、ASCII 按 0.55，够排轨用。
    public static func estimatedWidth(_ text: String, fontSize: Double) -> Double {
        var units = 0.0
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x1100...0x115F, 0x2E80...0xA4CF, 0xAC00...0xD7A3,
                 0xF900...0xFAFF, 0xFE30...0xFE6F, 0xFF00...0xFF60, 0xFFE0...0xFFE6:
                units += 1
            default:
                units += 0.55
            }
        }
        return max(fontSize * 0.6, units * fontSize)
    }

    /// 逐条排轨。返回结果已按出现时间排序；重叠挤不下的条目不会出现在结果里。
    public static func plan(_ items: [DanmakuItem],
                            screenWidth: Double,
                            screenHeight: Double,
                            fontSize: Double = defaultFontSize,
                            area: Double = 1,
                            speed: Double = 1) -> [DanmakuPlacement] {
        let width = max(screenWidth, 1)
        let lanes = laneCount(screenHeight: screenHeight, fontSize: fontSize, area: area)
        let pxPerSecond = width / max(0.4, scrollSeconds / max(0.25, speed))
        // 同轨下一条至少要和上一条尾部拉开这么多像素，肉眼才不糊在一起。
        let gap = max(10, fontSize * 0.8)

        var scrollFree = [Double](repeating: 0, count: lanes)
        var topFree = [Double](repeating: 0, count: lanes)
        var bottomFree = [Double](repeating: 0, count: lanes)
        var result: [DanmakuPlacement] = []

        for item in items.sorted(by: DanmakuParser.timeOrder) {
            // 字号统一跟用户设置走：B 站自带的 18 / 25 差异很小，
            // 按条目缩放反而会让同轨高度不一致、撞在一起。
            let textWidth = estimatedWidth(item.text, fontSize: fontSize)

            switch item.mode {
            case .scroll:
                let enterSeconds = (textWidth + gap) / pxPerSecond
                let duration = (width + textWidth) / pxPerSecond
                guard let lane = firstFree(scrollFree, at: item.time) else { continue }
                scrollFree[lane] = item.time + enterSeconds
                result.append(DanmakuPlacement(item: item, lane: lane, duration: duration, width: textWidth))
            case .top, .bottom:
                var free = item.mode == .top ? topFree : bottomFree
                let duration = fixedSeconds / max(0.25, speed)
                guard let lane = firstFree(free, at: item.time) else { continue }
                free[lane] = item.time + duration
                if item.mode == .top { topFree = free } else { bottomFree = free }
                result.append(DanmakuPlacement(item: item, lane: lane, duration: duration, width: textWidth))
            }
        }
        return result
    }

    private static func firstFree(_ free: [Double], at time: Double) -> Int? {
        // 优先挑当前空着的最上面一轨；都占着就丢掉这一条。
        for (index, readyAt) in free.enumerated() where readyAt <= time {
            return index
        }
        return nil
    }
}

// MARK: - 旁挂文件

/// 旁挂弹幕文件查找：和视频同目录、同主文件名。
/// 常见命名是 `电影.xml`，B 站下载器也会写 `电影.danmaku.xml` / `电影.dm.xml`。
public enum DanmakuSidecar {
    public static let extensions = ["xml", "ass", "json"]

    public static func locate(videoPath: String, fileManager: FileManager = .default) -> URL? {
        let video = URL(fileURLWithPath: videoPath)
        let base = video.deletingPathExtension()
        let folder = base.deletingLastPathComponent()
        let name = base.lastPathComponent
        guard !name.isEmpty else { return nil }
        for ext in extensions {
            for candidate in ["\(name).\(ext)", "\(name).danmaku.\(ext)", "\(name).dm.\(ext)"] {
                let url = folder.appendingPathComponent(candidate)
                if fileManager.fileExists(atPath: url.path) { return url }
            }
        }
        return nil
    }
}

// MARK: - 时间窗

/// 按时间排序后的弹幕集合，支持二分查找「当前这一屏要看哪几条」。
public struct DanmakuTimeline: Sendable {
    public let items: [DanmakuItem]

    public init(items: [DanmakuItem]) {
        self.items = items.sorted(by: DanmakuParser.timeOrder)
    }

    public var count: Int { items.count }

    /// 取 `[lower, upper)` 区间内的弹幕。
    public func items(in range: Range<Double>) -> [DanmakuItem] {
        guard !items.isEmpty, range.upperBound > range.lowerBound else { return [] }
        var low = 0
        var high = items.count
        while low < high {
            let mid = (low + high) / 2
            if items[mid].time < range.lowerBound { low = mid + 1 } else { high = mid }
        }
        var result: [DanmakuItem] = []
        var index = low
        while index < items.count, items[index].time < range.upperBound {
            result.append(items[index])
            index += 1
        }
        return result
    }

    /// 当前画面要渲染的弹幕：`lead` 秒内即将进入的 + 已经在屏上的。
    public func items(around time: Double, lead: Double = 0.5, tail: Double = 10) -> [DanmakuItem] {
        items(in: max(0, time - lead)..<(time + max(lead, tail)))
    }
}