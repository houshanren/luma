import Foundation

/// 外部地址的媒体分类：纯函数，供联网检索、图片理解与测试共用。
package enum AIWebMediaKind: String, Sendable {
    case page
    case image
    case video
}

package enum AIWebMediaClassifier {
    package static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "gif", "webp", "heic", "heif", "avif", "bmp", "tiff", "svg"
    ]
    package static let videoExtensions: Set<String> = [
        "mp4", "m4v", "mov", "mkv", "webm", "m3u8", "mpd", "ts", "flv", "avi", "wmv"
    ]

    /// 视频站点：页面本身不能直接用 AVPlayer 播，但属于「视频类结果」。
    package static let videoHosts = [
        // 国内
        "bilibili.com", "b23.tv", "douyin.com", "iesdouyin.com", "kuaishou.com",
        "ixigua.com", "haokan.baidu.com", "weishi.qq.com", "xiaohongshu.com",
        "xhslink.com", "weibo.com", "weibo.cn", "iqiyi.com", "youku.com",
        "v.qq.com", "qq.com", "mgtv.com", "sohu.com", "tudou.com", "1905.com",
        "yangshipin.cn", "cctv.com", "le.com", "pptv.com", "acfun.cn", "huya.com",
        "douyu.com", "yy.com", "zhanqi.tv", "pipix.com",
        // 海外
        "youtube.com", "youtu.be", "vimeo.com", "tiktok.com", "dailymotion.com",
        "twitch.tv", "nicovideo.jp", "netflix.com"
    ]

    /// 平台短名：结果卡与提示词用它说明「这条来自哪个站」。
    package static let platforms: [(host: String, name: String)] = [
        ("douyin.com", "douyin"), ("iesdouyin.com", "douyin"),
        ("bilibili.com", "bilibili"), ("b23.tv", "bilibili"), ("acfun.cn", "acfun"),
        ("xiaohongshu.com", "xiaohongshu"), ("xhslink.com", "xiaohongshu"),
        ("kuaishou.com", "kuaishou"), ("ixigua.com", "ixigua"),
        ("haokan.baidu.com", "haokan"), ("weishi.qq.com", "weishi"),
        ("weibo.com", "weibo"), ("weibo.cn", "weibo"),
        ("zhihu.com", "zhihu"), ("mp.weixin.qq.com", "wechat"),
        ("iqiyi.com", "iqiyi"), ("youku.com", "youku"), ("v.qq.com", "tencentvideo"),
        ("mgtv.com", "mgtv"), ("sohu.com", "sohu"), ("tudou.com", "tudou"),
        ("yangshipin.cn", "yangshipin"), ("cctv.com", "cctv"),
        ("youtube.com", "youtube"), ("youtu.be", "youtube"), ("vimeo.com", "vimeo"),
        ("tiktok.com", "tiktok"), ("dailymotion.com", "dailymotion"),
        ("twitch.tv", "twitch"), ("netflix.com", "netflix")
    ]

    package static func kind(of raw: String) -> AIWebMediaKind {
        guard let url = URL(string: raw) else { return .page }
        let ext = url.pathExtension.lowercased()
        if videoExtensions.contains(ext) { return .video }
        if imageExtensions.contains(ext) { return .image }
        let host = (url.host ?? "").lowercased()
        if videoHosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }) {
            return .video
        }
        let query = (url.query ?? "").lowercased()
        if query.contains("format=m3u8") || query.contains(".m3u8") { return .video }
        return .page
    }

    /// 能否直接交给播放器：只有真正的媒体文件 / HLS 清单才算，
    /// B 站、抖音等站点页面需要站点自己的播放器，不能假装可播。
    package static func isDirectPlayable(_ raw: String) -> Bool {
        guard let url = URL(string: raw) else { return false }
        if videoExtensions.contains(url.pathExtension.lowercased()) { return true }
        let query = (url.query ?? "").lowercased()
        return query.contains("format=m3u8") || query.contains(".m3u8")
    }

    /// 平台短名：识别不出来时返回 nil。
    package static func platform(of raw: String) -> String? {
        guard let host = URL(string: raw)?.host?.lowercased() else { return nil }
        for item in platforms where host == item.host || host.hasSuffix("." + item.host) {
            return item.name
        }
        return nil
    }

    /// 从自然语言里推断站点，减少「搜抖音却返回一堆其他站」。
    package static func inferredSite(from query: String) -> String? {
        let lowered = query.lowercased()
        let rules: [(keys: [String], site: String)] = [
            (["抖音", "douyin"], "douyin.com"),
            (["快手", "kuaishou"], "kuaishou.com"),
            (["小红书", "xiaohongshu", "rednote"], "xiaohongshu.com"),
            (["b站", "bilibili", "哔哩哔哩"], "bilibili.com"),
            (["微博", "weibo"], "weibo.com"),
            (["知乎", "zhihu"], "zhihu.com"),
            (["西瓜视频", "ixigua"], "ixigua.com"),
            (["好看视频", "haokan"], "haokan.baidu.com")
        ]
        for rule in rules where rule.keys.contains(where: { lowered.contains($0) }) {
            return rule.site
        }
        return nil
    }
}
