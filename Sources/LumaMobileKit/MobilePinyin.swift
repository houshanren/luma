#if os(iOS)
import Foundation

/// 拼音搜索：把频道名转成拼音首字母（「上海卫视」→「shws」），
/// 用户敲首字母也能搜到台；英文与数字原样保留（「CCTV-1」→「cctv1」）。
package enum MobilePinyin {
    /// 台名首字母缓存：每次搜一个字符都会把整份频道表过一遍，不缓存会卡输入。
    private static let cache: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 4000
        return cache
    }()

    /// 拼音首字母：汉字取每个音节的首字母，连续英文 / 数字按原样保留（小写）。
    package static func initials(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if let cached = cache.object(forKey: trimmed as NSString) {
            return cached as String
        }
        var result = ""
        // 连续汉字攒成一段再整体转写：一次 transform 比分字转快得多。
        var buffer = ""
        func flush() {
            guard !buffer.isEmpty else { return }
            let latin = (buffer.applyingTransform(.mandarinToLatin, reverse: false) ?? buffer)
                .applyingTransform(.stripDiacritics, reverse: false) ?? buffer
            // 转写结果是空格分隔的音节：每节取首字母。
            for token in latin.split(whereSeparator: { !$0.isLetter && !$0.isNumber }) {
                if let first = token.first { result.append(first) }
            }
            buffer = ""
        }
        for character in trimmed {
            if character.isASCII {
                flush()
                if character.isLetter || character.isNumber {
                    result.append(Character(character.lowercased()))
                }
            } else if character.isWhitespace || character.isPunctuation || character.isSymbol {
                flush()
            } else {
                buffer.append(character)
            }
        }
        flush()
        let value = result.lowercased()
        cache.setObject(value as NSString, forKey: trimmed as NSString)
        return value
    }

    /// 频道名是否命中查询：先是原文包含（中文 / 英文直接搜），再是拼音首字母包含。
    /// 空查询一律命中。
    package static func matches(_ text: String, query: String) -> Bool {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !keyword.isEmpty else { return true }
        if text.lowercased().contains(keyword) { return true }
        return initials(text).contains(keyword)
    }
}
#endif