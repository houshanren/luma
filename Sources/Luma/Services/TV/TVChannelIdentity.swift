import AppKit
import Foundation
import Vision
import LumaContentCore

/// 台名核对：对着刚抓到的一帧画面做 OCR，判断这条线路播的是不是它宣称的台。
/// 公开 IPTV 列表的台名由各家作者手写，错标很常见（CCTV-8 → 8K 信号、CCTV-5 →
/// 5+ 信号、标称 8K 实际只有 1080p），改不过来，只能在播放前按画面证据核对。
enum TVChannelIdentity {
    /// 需要核对的频道：央视、省级卫视，以及标称 4K / 8K 的频道。
    /// 地方台台标以台名简称滚动字幕为主、OCR 误判多，不做判断，避免误伤。
    static func isCheckable(_ channel: TVChannel) -> Bool {
        if qualityClaim(channel) != nil { return true }
        if cctvExpectation(channel) != nil { return true }
        if satelliteProvince(channel) != nil { return true }
        return false
    }

    /// nil 表示没有发现冲突；否则返回可直接展示的原因。
    static func conflict(channel: TVChannel,
                         ocrText: String,
                         pixelWidth: Int,
                         pixelHeight: Int) -> String? {
        if let minimum = qualityClaim(channel) {
            let shortSide = min(pixelWidth, pixelHeight)
            if shortSide > 0, shortSide < minimum {
                let claim = channel.name.uppercased().contains("8K") ? "8K" : "4K"
                return "标称 \(claim)，实测只有 \(resolutionLabel(shortSide))"
            }
        }
        let text = normalize(ocrText)
        guard !text.isEmpty else { return nil }
        if let expected = cctvExpectation(channel) {
            return cctvConflict(expected, text: text)
        }
        if let province = satelliteProvince(channel) {
            return satelliteConflict(province, text: text)
        }
        return nil
    }

    // MARK: - 画质声明

    /// 台名或画质标记声称的最低短边；4K 要求 ≥1800，8K 要求 ≥3400（真 8K 是 4320p）。
    private static func qualityClaim(_ channel: TVChannel) -> Int? {
        let upper = channel.name.uppercased()
        if upper.contains("8K") { return 3400 }
        if upper.contains("4K") { return 1800 }
        if let label = channel.qualityLabel?.lowercased(), label.hasSuffix("p"),
           let height = Int(label.dropLast()), height >= 2000 {
            return 1800
        }
        return nil
    }

    private static func resolutionLabel(_ shortSide: Int) -> String {
        switch shortSide {
        case 2000...: return "4K"
        case 1000...: return "1080p"
        case 700...: return "720p"
        default: return "\(shortSide)p"
        }
    }

    // MARK: - 央视

    private enum CCTVExpectation: Equatable {
        case number(Int)
        case plus
        case ultra(Int)
    }

    private static let chineseNumbers = ["一", "二", "三", "四", "五", "六", "七", "八",
                                         "九", "十", "十一", "十二", "十三", "十四", "十五",
                                         "十六", "十七", "十八"]

    private static func cctvExpectation(_ channel: TVChannel) -> CCTVExpectation? {
        if let key = channel.tvgID?.uppercased() {
            let compact = key.replacingOccurrences(of: "-", with: "")
                .replacingOccurrences(of: "_", with: "")
                .replacingOccurrences(of: " ", with: "")
            if compact.hasPrefix("CCTV5PLUS") || compact.hasPrefix("CCTV5+") { return .plus }
            if compact.hasPrefix("CCTV4K") { return .ultra(4) }
            if compact.hasPrefix("CCTV8K") { return .ultra(8) }
            if compact.hasPrefix("CCTV"),
               let number = Int(String(compact.dropFirst(4).prefix(while: { $0.isNumber }))) {
                return .number(number)
            }
        }
        let name = channel.name.uppercased()
        guard name.contains("CCTV") || name.contains("央视") else { return nil }
        if name.contains("8K") { return .ultra(8) }
        if name.contains("4K") { return .ultra(4) }
        if name.contains("5+") || name.contains("五套+") || name.contains("体育赛事") {
            return .plus
        }
        if let range = name.range(of: #"CCTV[-— ]?(\d{1,2})"#, options: .regularExpression),
           let number = Int(String(name[range].filter(\.isNumber))) {
            return .number(number)
        }
        for (offset, text) in chineseNumbers.enumerated() where name.contains("央视\(text)套") {
            return .number(offset + 1)
        }
        return nil
    }

    private static func cctvConflict(_ expected: CCTVExpectation, text: String) -> String? {
        let numbers = Set(cctvNumbers(in: text))
        let has4K = text.contains("4K") || text.contains("UHD") || text.contains("3840")
        let has8K = text.contains("8K") || text.contains("7680")
        let hasPlus = text.contains("5+") || text.contains("体育赛事")
        switch expected {
        case .plus:
            if hasPlus { return nil }
            if let other = numbers.first(where: { $0 != 5 }) {
                return "画面是 CCTV-\(other)"
            }
            return nil
        case .ultra(let value):
            if value == 8, has8K { return nil }
            if value == 4, has4K, !has8K { return nil }
            if let other = numbers.sorted().first {
                return "画面是 CCTV-\(other)"
            }
            if has8K { return "画面是 8K 超高清台" }
            if has4K { return "画面是 4K 超高清台" }
            return nil
        case .number(let number):
            // 号码相同但画面上带着 4K / 8K / 5+ 标记，说明播的是对应的高清版，不是本台。
            if number == 5, hasPlus { return "画面是 CCTV-5+（体育赛事）" }
            if number == 4, has4K { return "画面是 CCTV-4K 超高清" }
            if number == 8, has8K { return "画面是 CCTV-8K 超高清" }
            if numbers.contains(number) { return nil }
            if let other = numbers.sorted().first { return "画面是 CCTV-\(other)" }
            return nil
        }
    }

    private static func cctvNumbers(in text: String) -> [Int] {
        var numbers: [Int] = []
        var rest = Substring(text)
        while let range = rest.range(of: #"CCTV[-_— ]?(\d{1,2})(?!\d)"#,
                                     options: .regularExpression) {
            if let number = Int(String(rest[range].filter(\.isNumber))) { numbers.append(number) }
            rest = rest[range.upperBound...]
        }
        return numbers
    }

    // MARK: - 卫视

    /// 台名去掉画质后缀后以「卫视」结尾的，返回省份部分；「凤凰卫视」之类非省级台也算。
    private static func satelliteProvince(_ channel: TVChannel) -> String? {
        var name = channel.name
        for suffix in ["超高清", "高清", "超清", "蓝光", "4K", "8K", "HD", "SD"] where name.hasSuffix(suffix) {
            name = String(name.dropLast(suffix.count))
        }
        name = name.trimmingCharacters(in: .whitespaces)
        guard name.hasSuffix("卫视") else { return nil }
        let province = String(name.dropLast(2)).trimmingCharacters(in: .whitespaces)
        return province.count >= 2 ? province : nil
    }

    private static func satelliteConflict(_ province: String, text: String) -> String? {
        var found: [String] = []
        var rest = Substring(text)
        while let range = rest.range(of: #"([\u4e00-\u9fa5]{2,5})卫视"#,
                                     options: .regularExpression) {
            let token = String(rest[range].dropLast(2))
            found.append(token)
            rest = rest[range.upperBound...]
        }
        guard !found.isEmpty else { return nil }
        if found.contains(where: { isSameStation($0, province) }) { return nil }
        return "画面台标是 \(found[0])卫视"
    }

    /// OCR 常见的单字误读（甘肃 → 甘课、内蒙古 → 内古、陝西 → 陕西）按编辑距离 1 接受。
    private static func isSameStation(_ lhs: String, _ rhs: String) -> Bool {
        if lhs.contains(rhs) || rhs.contains(lhs) { return true }
        let left = Array(lhs), right = Array(rhs)
        guard abs(left.count - right.count) <= 1 else { return false }
        if left.count == right.count {
            return zip(left, right).filter { $0 != $1 }.count <= 1
        }
        let longer = left.count > right.count ? left : right
        let shorter = left.count > right.count ? right : left
        var skipped = false
        var index = 0
        for character in longer {
            if index < shorter.count, character == shorter[index] {
                index += 1
            } else if skipped {
                return false
            } else {
                skipped = true
            }
        }
        return true
    }

    // MARK: - 文本归一化

    /// 繁简与全角空格统一，去掉空格后便于匹配台号。
    private static func normalize(_ text: String) -> String {
        let traditional: [Character: Character] = [
            "陝": "陕", "視": "视", "東": "东", "廣": "广", "電": "电", "臺": "台",
            "瀋": "沈", "遼": "辽", "寧": "宁", "內": "内", "貴": "贵", "雲": "云",
            "龍": "龙", "蘇": "苏"
        ]
        var value = String(text.uppercased().map { traditional[$0] ?? $0 })
        value = value.replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\u{3000}", with: "")
        return value
    }
}

/// 从截帧里认出台标 / 台号：只跑一次、不驻留，结果交给 `TVChannelIdentity` 判断。
enum TVFrameOCR {
    static func text(from image: NSImage) -> String? {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        // 台标多是独立字符，关闭语言纠错，避免把「5+」纠正成别的词。
        request.usesLanguageCorrection = false
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try? handler.perform([request])
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        return lines.isEmpty ? nil : lines.joined(separator: " ")
    }
}
