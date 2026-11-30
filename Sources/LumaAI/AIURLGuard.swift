import Foundation
import Darwin

/// URL 安全闸门：只允许公网 http(s)，拒绝本机、内网、链路本地与凭据注入。
/// 纯函数，便于 L0 断言；真正的抓取仍会在 DNS 解析后再次校验。
package enum AIURLGuard {
    package enum Verdict: Equatable {
        case allowed(URL)
        case rejected(String)

        package var url: URL? {
            if case .allowed(let url) = self { return url }
            return nil
        }

        package var message: String? {
            if case .rejected(let message) = self { return message }
            return nil
        }
    }

    package static func validate(_ raw: String) -> Verdict {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .rejected("URL 不能为空") }
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased() else {
            return .rejected("不是合法的 URL")
        }
        guard scheme == "http" || scheme == "https" else {
            return .rejected("只允许 http / https；不支持 file、data、javascript 等协议")
        }
        guard url.user == nil, url.password == nil else {
            return .rejected("URL 不能包含用户名或密码")
        }
        guard let host = url.host?.lowercased(), !host.isEmpty else {
            return .rejected("URL 缺少主机名")
        }
        guard !isBlockedHost(host) else {
            return .rejected("目标属于本机或内网，已拒绝")
        }
        return .allowed(url)
    }

    /// 抓取前解析 DNS，确认所有地址都是公网；任一地址落进内网就拒绝。
    package static func validateResolved(_ url: URL) -> Verdict {
        if case .allowed = validate(url.absoluteString) {} else {
            return validate(url.absoluteString)
        }
        guard let host = url.host else { return .rejected("URL 缺少主机名") }
        if isIPLiteral(host) {
            return isBlockedHost(host) ? .rejected("目标属于本机或内网，已拒绝") : .allowed(url)
        }
        var hints = addrinfo(ai_flags: AI_ADDRCONFIG,
                             ai_family: AF_UNSPEC,
                             ai_socktype: SOCK_STREAM,
                             ai_protocol: 0,
                             ai_addrlen: 0,
                             ai_canonname: nil,
                             ai_addr: nil,
                             ai_next: nil)
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &result) == 0, let head = result else {
            return .rejected("无法解析主机名")
        }
        defer { freeaddrinfo(head) }
        var pointer: UnsafeMutablePointer<addrinfo>? = head
        var sawAddress = false
        while let current = pointer {
            if let address = current.pointee.ai_addr {
                var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(address, current.pointee.ai_addrlen,
                               &buffer, socklen_t(buffer.count),
                               nil, 0, NI_NUMERICHOST) == 0 {
                    sawAddress = true
                    let ip = String(cString: buffer)
                    if isBlockedHost(ip) {
                        return .rejected("主机解析到内网地址，已拒绝")
                    }
                }
            }
            pointer = current.pointee.ai_next
        }
        guard sawAddress else { return .rejected("无法解析主机名") }
        return .allowed(url)
    }

    package static func isBlockedHost(_ host: String) -> Bool {
        let value = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
        if value.isEmpty { return true }
        if value == "localhost" || value.hasSuffix(".localhost")
            || value.hasSuffix(".local") || value.hasSuffix(".internal")
            || value == "metadata.google.internal" || value == "metadata" {
            return true
        }
        if let v4 = ipv4Bytes(value) { return isBlockedIPv4(v4) }
        if isIPLiteral(value) { return isBlockedIPv6(value) }
        return false
    }

    // MARK: - IP 判定

    private static func isIPLiteral(_ host: String) -> Bool {
        var v4 = in_addr()
        var v6 = in6_addr()
        return inet_pton(AF_INET, host, &v4) == 1 || inet_pton(AF_INET6, host, &v6) == 1
    }

    private static func ipv4Bytes(_ host: String) -> [UInt8]? {
        var addr = in_addr()
        guard inet_pton(AF_INET, host, &addr) == 1 else { return nil }
        let value = UInt32(bigEndian: addr.s_addr)
        return [UInt8((value >> 24) & 0xff),
                UInt8((value >> 16) & 0xff),
                UInt8((value >> 8) & 0xff),
                UInt8(value & 0xff)]
    }

    private static func isBlockedIPv4(_ bytes: [UInt8]) -> Bool {
        guard bytes.count == 4 else { return true }
        let a = bytes[0], b = bytes[1]
        if a == 0 || a == 10 || a == 127 { return true }
        if a == 169 && b == 254 { return true }
        if a == 172 && (16...31).contains(b) { return true }
        if a == 192 && b == 168 { return true }
        if a == 100 && (64...127).contains(b) { return true }   // CGNAT
        if a == 192 && b == 0 { return true }                    // 192.0.0.0/24
        if a == 198 && (18...19).contains(b) { return true }     // 198.18.0.0/15
        if a >= 224 { return true }                              // multicast / reserved
        return false
    }

    private static func isBlockedIPv6(_ host: String) -> Bool {
        var addr = in6_addr()
        guard inet_pton(AF_INET6, host, &addr) == 1 else { return true }
        let bytes = withUnsafeBytes(of: addr) { Array($0) }
        guard bytes.count == 16 else { return true }
        // :: 与 ::1
        if bytes.allSatisfy({ $0 == 0 }) { return true }
        if bytes.prefix(15).allSatisfy({ $0 == 0 }), bytes[15] == 1 { return true }
        // IPv4-mapped ::ffff:a.b.c.d
        if bytes.prefix(10).allSatisfy({ $0 == 0 }),
           bytes[10] == 0xff, bytes[11] == 0xff {
            return isBlockedIPv4(Array(bytes[12..<16]))
        }
        // link-local fe80::/10、unique local fc00::/7、multicast ff00::/8
        if bytes[0] == 0xfe, (bytes[1] & 0xc0) == 0x80 { return true }
        if (bytes[0] & 0xfe) == 0xfc { return true }
        if bytes[0] == 0xff { return true }
        return false
    }
}

/// 重定向闸门：每一跳都重新校验公网地址，最多 5 跳；越界就中止。
/// read_url、联网检索与外部图片下载共用同一份实现。
package final class AIURLRedirectGuard: NSObject, URLSessionTaskDelegate {
    private let lock = NSLock()
    private var redirects = 0

    package override init() {
        super.init()
    }

    package func urlSession(_ session: URLSession,
                            task: URLSessionTask,
                            willPerformHTTPRedirection response: HTTPURLResponse,
                            newRequest request: URLRequest,
                            completionHandler: @escaping (URLRequest?) -> Void) {
        lock.lock()
        redirects += 1
        let count = redirects
        lock.unlock()
        guard count <= 5, let url = request.url else {
            completionHandler(nil)
            return
        }
        switch AIURLGuard.validateResolved(url) {
        case .allowed:
            completionHandler(request)
        case .rejected:
            completionHandler(nil)
        }
    }
}

/// 网页正文抽取：只做确定性的 HTML → 文本与元数据，不执行脚本。
package enum AIHTMLText {
    package static func metadata(from html: String) -> [String: String] {
        var result: [String: String] = [:]
        if let title = firstMatch(in: html,
                                  pattern: "(?is)<title[^>]*>(.*?)</title>") {
            result["title"] = decodeEntities(title)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        for tag in metaTags(in: html) {
            let attributes = parseAttributes(tag)
            guard let content = attributes["content"], !content.isEmpty else { continue }
            switch (attributes["property"] ?? attributes["name"])?.lowercased() {
            case "og:title" where result["title"] == nil:
                result["title"] = content
            case "description", "og:description":
                if result["description"] == nil { result["description"] = content }
            case "og:image", "twitter:image":
                if result["image"] == nil { result["image"] = content }
            case "og:site_name":
                result["site_name"] = content
            default:
                break
            }
        }
        for tag in linkTags(in: html) {
            let attributes = parseAttributes(tag)
            if attributes["rel"]?.lowercased() == "canonical",
               let href = attributes["href"], !href.isEmpty {
                result["canonical"] = href
            }
        }
        return result
    }

    package static func plainText(from html: String) -> String {
        var text = html
        text = removing(pattern: "(?is)<!--.*?-->", from: text)
        for tag in ["script", "style", "noscript", "svg", "template", "iframe", "object"] {
            text = removing(pattern: "(?is)<\(tag)\\b[^>]*>.*?</\(tag)\\s*>", from: text)
        }
        text = replacing(pattern: "(?i)<br\\s*/?>", with: "\n", in: text)
        text = replacing(pattern: "(?i)</(p|div|section|article|header|footer|li|tr|h[1-6])\\s*>",
                         with: "\n", in: text)
        text = replacing(pattern: "(?is)<[^>]+>", with: " ", in: text)
        text = decodeEntities(text)
        let lines = text.split(separator: "\n").map { line -> String in
            line.replacingOccurrences(of: "[ \\t\\x{00A0}]+",
                                      with: " ",
                                      options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var compact: [String] = []
        for line in lines {
            if line.isEmpty {
                if compact.last?.isEmpty == false { compact.append("") }
            } else {
                compact.append(line)
            }
        }
        return compact.joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - 正则与实体

    private static func firstMatch(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges > 1,
              let valueRange = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[valueRange])
    }

    private static func metaTags(in html: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: "(?is)<meta\\b[^>]*>") else { return [] }
        let range = NSRange(html.startIndex..., in: html)
        let matches = regex.matches(in: html, range: range)
        return matches.compactMap { match in
            guard let valueRange = Range(match.range, in: html) else { return nil }
            return String(html[valueRange])
        }
    }

    private static func linkTags(in html: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: "(?is)<link\\b[^>]*>") else { return [] }
        let range = NSRange(html.startIndex..., in: html)
        let matches = regex.matches(in: html, range: range)
        return matches.compactMap { match in
            guard let valueRange = Range(match.range, in: html) else { return nil }
            return String(html[valueRange])
        }
    }

    private static func parseAttributes(_ tag: String) -> [String: String] {
        guard let regex = try? NSRegularExpression(
            pattern: "([a-zA-Z_:][-a-zA-Z0-9_:.]*)\\s*=\\s*[\"']([^\"']*)[\"']"
        ) else { return [:] }
        let range = NSRange(tag.startIndex..., in: tag)
        var result: [String: String] = [:]
        for match in regex.matches(in: tag, range: range) {
            guard match.numberOfRanges == 3,
                  let keyRange = Range(match.range(at: 1), in: tag),
                  let valueRange = Range(match.range(at: 2), in: tag) else { continue }
            result[String(tag[keyRange]).lowercased()] = decodeEntities(String(tag[valueRange]))
        }
        return result
    }

    private static func removing(pattern: String, from text: String) -> String {
        replacing(pattern: pattern, with: "", in: text)
    }

    private static func replacing(pattern: String, with template: String, in text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: template)
    }

    package static func decodeEntities(_ text: String) -> String {
        var value = text
        let named: [String: String] = [
            "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'",
            "&apos;": "'", "&nbsp;": " ", "&mdash;": "—", "&ndash;": "–",
            "&hellip;": "…", "&middot;": "·", "&copy;": "©", "&reg;": "®"
        ]
        for (key, replacement) in named {
            value = value.replacingOccurrences(of: key, with: replacement,
                                               options: .caseInsensitive)
        }
        guard let regex = try? NSRegularExpression(pattern: "&#(x?[0-9a-fA-F]+);") else {
            return value
        }
        let ns = value as NSString
        let matches = regex.matches(in: value, range: NSRange(location: 0, length: ns.length))
        for match in matches.reversed() {
            guard match.numberOfRanges == 2 else { continue }
            let token = ns.substring(with: match.range(at: 1))
            let scalarValue: UInt32?
            if token.lowercased().hasPrefix("x") {
                scalarValue = UInt32(token.dropFirst(), radix: 16)
            } else {
                scalarValue = UInt32(token, radix: 10)
            }
            guard let scalarValue, let scalar = Unicode.Scalar(scalarValue) else { continue }
            value = (value as NSString).replacingCharacters(in: match.range,
                                                            with: String(Character(scalar)))
        }
        return value
    }
}
