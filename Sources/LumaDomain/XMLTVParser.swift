import Foundation

/// XMLTV 节目单解析：Mac 的 `TVEPGService` 与 iPhone / iPad 的 `MobileEPG`
/// 原本各写了一份 `XMLParserDelegate`，产出同一个 `TVEPGData`。这里收口成一份。
///
/// 放在 `LumaDomain` 而不是 `LumaContentCore`，是因为 `TVEPGProgram` / `TVEPGData`
/// 就在本模块，且 `LumaContentCore` 不能反向依赖 `LumaDomain`。
package enum XMLTVParser {
    /// 失败（XML 不合法 / 编码无法识别）返回 nil，由调用方决定报错文案。
    package static func parse(_ data: Data) -> TVEPGData? {
        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else { return nil }
        return TVEPGData(programs: delegate.programs, channelNames: delegate.channelNames)
    }

    package static func parse(_ text: String) -> TVEPGData? {
        guard let data = text.data(using: .utf8) else { return nil }
        return parse(data)
    }

    /// 只留 `now ± (days + buffer)` 内的节目，按开播时间排序。
    /// 公共节目单动辄几十 MB，桌面端全量留着没意义；传 `days: nil` 则不过滤。
    package static func filtered(_ data: TVEPGData,
                                 days: Double?,
                                 bufferDays: Double = 0.5,
                                 now: Date = Date()) -> TVEPGData {
        guard let days else { return data }
        let earliest = now.addingTimeInterval(-(days + bufferDays) * 86_400)
        let latest = now.addingTimeInterval((days + bufferDays) * 86_400)
        let programs = data.programs
            .filter { $0.end >= earliest && $0.start <= latest }
            .sorted { $0.start < $1.start }
        return TVEPGData(programs: programs, channelNames: data.channelNames)
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        var programs: [TVEPGProgram] = []
        var channelNames: [String: [String]] = [:]

        private var currentChannelID: String?
        private var currentProgram: TVEPGProgram?
        private var currentText = ""

        func parser(_ parser: XMLParser,
                    didStartElement elementName: String,
                    namespaceURI: String?,
                    qualifiedName qName: String?,
                    attributes attributeDict: [String: String] = [:]) {
            currentText = ""

            switch elementName {
            case "channel":
                currentChannelID = attributeDict["id"]
            case "programme":
                guard let channel = attributeDict["channel"],
                      let start = XMLTVDate.parse(attributeDict["start"]),
                      let end = XMLTVDate.parse(attributeDict["stop"]),
                      end > start else {
                    currentProgram = nil
                    return
                }
                // id 用「频道 + 开播秒」，多份节目单合并时同一节目能自然去重。
                currentProgram = TVEPGProgram(id: "\(channel)#\(start.timeIntervalSince1970)",
                                              channelID: channel,
                                              title: "",
                                              start: start,
                                              end: end)
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard currentProgram != nil || currentChannelID != nil else { return }
            currentText += string
        }

        func parser(_ parser: XMLParser,
                    didEndElement elementName: String,
                    namespaceURI: String?,
                    qualifiedName qName: String?) {
            defer { currentText = "" }

            if elementName == "display-name", let id = currentChannelID {
                let name = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty {
                    var names = channelNames[id] ?? []
                    if !names.contains(name) { names.append(name) }
                    channelNames[id] = names
                }
                return
            }

            guard var program = currentProgram else {
                if elementName == "channel" { currentChannelID = nil }
                return
            }

            let value = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
            switch elementName {
            case "title":
                if program.title.isEmpty { program.title = value }
            case "sub-title":
                if !value.isEmpty { program.subtitle = value }
            case "desc":
                if !value.isEmpty { program.overview = value }
            case "programme":
                if !program.title.isEmpty { programs.append(program) }
                currentProgram = nil
                return
            default:
                break
            }
            currentProgram = program
        }
    }
}

/// XMLTV 时间：`20261201190000 +0800`，也有不带时区或 ISO8601 的写法。
package enum XMLTVDate {
    private static let withZone: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMddHHmmss Z"
        return formatter
    }()

    private static let local: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMddHHmmss"
        formatter.timeZone = .current
        return formatter
    }()

    package static func parse(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.count >= 14 else {
            return ISO8601DateFormatter().date(from: value)
        }
        let digits = String(value.prefix(14))
        guard digits.allSatisfy(\.isNumber) else {
            return ISO8601DateFormatter().date(from: value)
        }
        let zone = value.dropFirst(14).trimmingCharacters(in: .whitespaces)
        if zone.isEmpty {
            return local.date(from: digits)
        }
        if let date = withZone.date(from: "\(digits) \(zone)") { return date }
        return ISO8601DateFormatter().date(from: value)
    }
}