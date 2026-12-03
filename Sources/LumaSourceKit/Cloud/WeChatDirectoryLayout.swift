import Foundation
import LumaDomain

/// 微信本机目录的展示翻译。
///
/// `xwechat_files` 的物理结构是「账号 / msg/attach/<会话hash>/<yyyy-mm>/Img」，
/// 直接暴露给用户既读不懂也点不准。这里只做两件事，且只作用于微信目录：
/// 1. 隐藏不产生媒体的噪声目录（数据库、临时文件、表情、网页资源等）；
/// 2. 把已知目录与 32 位会话 hash 换成可读名字。
///
/// 只改展示名与可见性，不改 `CloudEntry.path`：索引、收藏、缩略图缓存与播放
/// 仍然按真实路径工作，改名不会造成任何路径漂移。
package enum WeChatDirectoryLayout {

    package static func isWeChat(root: String) -> Bool {
        let lower = root.lowercased()
        return lower.contains("xwechat_files") || lower.contains("com.tencent.xinwechat")
    }

    package static func decorate(_ entries: [CloudEntry], root: String, relativePath: String) -> [CloudEntry] {
        guard isWeChat(root: root) else { return entries }
        let rel = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return entries.compactMap { entry in
            guard entry.isDirectory else { return entry }
            if isHidden(name: entry.name, relativePath: rel) { return nil }
            let display = displayName(for: entry.name, relativePath: rel)
            return display == entry.name ? entry : entry.renamed(display)
        }
    }

    // MARK: - 隐藏规则

    private static func isHidden(name: String, relativePath rel: String) -> Bool {
        let lower = name.lowercased()
        let depth = depth(of: rel)
        if depth == 0 {
            // 多账号公共资源、小程序框架、旧版备份：都不是用户媒体。
            return ["all_users", "wmpf", "backup"].contains(lower)
        }
        if depth <= 1 {
            // 账号根下的运行态目录：抽出的缓存、配置、资源包与性能记录。
            return ["temp", "config", "resource", "apm_record"].contains(lower)
        }
        if isMsgContainer(rel) {
            return lower == "migrate"
        }
        if rel.hasSuffix("/cache") || rel == "cache" {
            // 缓存下只有 Message（聊天缩略图）与 Sns（朋友圈）有用户媒体。
            return ["emoticon", "httpresource", "weappicon", "inputtemp"].contains(lower)
        }
        if rel.hasSuffix("/business") || rel == "business" {
            return ["emoticon", "xweb", "xeditor", "ad", "brand_service_box", "migrate", "inputtemp", "note"]
                .contains(lower)
        }
        return false
    }

    // MARK: - 改名规则

    private static func displayName(for name: String, relativePath rel: String) -> String {
        let lower = name.lowercased()
        let depth = depth(of: rel)

        if depth <= 1 {
            switch lower {
            case "msg": return "聊天"
            case "business": return "收藏与朋友圈"
            case "cache": return "缓存"
            default: return name
            }
        }
        // 会话目录是 32 位 hash，联系人库已加密，只能给出稳定短标识。
        if rel.hasSuffix("attach"), isConversationHash(name) {
            return "会话 " + String(name.prefix(6))
        }
        if isMsgContainer(rel) {
            switch lower {
            case "attach": return "聊天图片"
            case "video": return "聊天视频"
            case "file": return "聊天文件"
            default: break
            }
        }
        switch lower {
        case "message": return "聊天缩略图"
        case "sns": return "朋友圈"
        case "favorite": return "微信收藏"
        case "img": return "图片"
        case "thumb": return "缩略图"
        case "video": return "视频"
        default: return name
        }
    }

    // MARK: - 辅助

    private static func isMsgContainer(_ rel: String) -> Bool {
        // `rel` 为空表示用户直接把账号目录或 msg 目录当根接入，同样按聊天容器处理。
        rel.isEmpty || rel == "msg" || rel.hasSuffix("/msg")
    }

    private static func depth(of rel: String) -> Int {
        rel.isEmpty ? 0 : rel.split(separator: "/").count
    }

    private static func isConversationHash(_ name: String) -> Bool {
        name.count == 32 && name.allSatisfy(\.isHexDigit)
    }
}

extension CloudEntry {
    /// 只替换展示名，保留真实路径与全部远端字段。
    package func renamed(_ name: String) -> CloudEntry {
        CloudEntry(path: path,
                   name: name,
                   isDirectory: isDirectory,
                   size: size,
                   modifiedAt: modifiedAt,
                   contentType: contentType,
                   thumbnailURL: thumbnailURL,
                   remoteID: remoteID,
                   pixelWidth: pixelWidth,
                   pixelHeight: pixelHeight,
                   duration: duration,
                   isRestricted: isRestricted,
                   codecName: codecName)
    }
}
